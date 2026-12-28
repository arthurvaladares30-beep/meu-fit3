// Meu Fit3 – app de iPhone para a Galaxy Fit3.
// SPDX-License-Identifier: GPL-3.0-only
import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// O que a pessoa copia uma vez: o endereço e o código da tarefa dela no Claude, e um acesso de leitura
/// ao repositório privado onde a resposta fica guardada.
public struct CloudKeys: Codable, Equatable, Sendable {
    public var fireURL: URL?
    public var fireToken: String?
    public var githubToken: String?
    /// O dono do repositório, descoberto pelo próprio acesso.
    public var owner: String?

    public init(fireURL: URL? = nil, fireToken: String? = nil, githubToken: String? = nil, owner: String? = nil) {
        self.fireURL = fireURL
        self.fireToken = fireToken
        self.githubToken = githubToken
        self.owner = owner
    }

    public var isComplete: Bool { fireURL != nil && fireToken != nil && githubToken != nil && owner != nil }

    /// Acha no texto copiado o que servir, em qualquer ordem e mesmo no meio de um exemplo de comando.
    /// Devolve se achou alguma coisa.
    public mutating func absorb(_ text: String) -> Bool {
        var found = false
        if let url = Self.first(#"https://api\.anthropic\.com/v1/claude_code/routines/trig_[A-Za-z0-9]{8,}/fire"#, in: text) {
            fireURL = URL(string: url)
            found = true
        }
        if let token = Self.first(#"sk-ant-oat[0-9]{2}-[A-Za-z0-9_-]{20,}"#, in: text) {
            fireToken = token
            found = true
        }
        if let token = Self.first(#"github_pat_[A-Za-z0-9_]{20,}"#, in: text) {
            githubToken = token
            owner = nil
            found = true
        }
        return found
    }

    private static func first(_ pattern: String, in text: String) -> String? {
        text.range(of: pattern, options: .regularExpression).map { String(text[$0]) }
    }
}

public enum CloudProblem: Error, Equatable, Sendable {
    case notReady, task, limit, github, offline, server, timeout

    /// Curto, porque também aparece na pulseira.
    public var text: String {
        switch self {
        case .notReady: return "Falta ligar a nuvem. Abra Claude no Meu Fit3"
        case .task: return "A tarefa do Claude não aceitou o código. Abra Claude no Meu Fit3"
        case .limit: return "Muitas perguntas nesta hora. Tente mais tarde"
        case .github: return "O acesso ao GitHub não vale mais. Abra Claude no Meu Fit3"
        case .offline: return "O iPhone está sem internet"
        case .server: return "O Claude não atendeu agora. Tente de novo"
        case .timeout: return "A resposta demorou demais. Tente de novo"
        }
    }
}

/// Pergunta ao Claude sem passar pelo app dele: dispara uma tarefa na nuvem do Claude e busca a resposta
/// que ela guarda num repositório privado.
@MainActor
public final class CloudClaude {
    public typealias Transport = (URLRequest) async throws -> (Data, HTTPURLResponse)
    public static let repository = "fit3-respostas"

    private let transport: Transport
    private let pause: (TimeInterval) async throws -> Void
    private let now: () -> Date

    public init(transport: @escaping Transport,
                pause: @escaping (TimeInterval) async throws -> Void = { try await Task.sleep(nanoseconds: UInt64($0 * 1_000_000_000)) },
                now: @escaping () -> Date = Date.init) {
        self.transport = transport
        self.pause = pause
        self.now = now
    }

    /// Entrega a pergunta. Cada envio abre uma tarefa nova, então nunca repete sozinho.
    public func ask(id: String, prompt: String, keys: CloudKeys) async throws {
        guard keys.isComplete, let url = keys.fireURL, let token = keys.fireToken else { throw CloudProblem.notReady }
        var request = URLRequest(url: url, timeoutInterval: 15)
        request.httpMethod = "POST"
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        request.setValue("2026-10-21", forHTTPHeaderField: "anthropic-version")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONEncoder().encode(["text": "ID: \(id)\n\(prompt)"])
        switch try await send(request).1.statusCode {
        case 200..<300: return
        case 400, 401, 403, 404: throw CloudProblem.task
        case 429: throw CloudProblem.limit
        default: throw CloudProblem.server
        }
    }

    /// Busca a resposta até ela chegar. O iOS pode congelar o app no meio: por isso sempre olha mais uma
    /// vez antes de desistir, e uma queda da rede não encerra a espera.
    public func answer(id: String, keys: CloudKeys, until deadline: Date) async throws -> String {
        guard let request = Self.file("resposta.txt", branch: "resposta", keys: keys) else { throw CloudProblem.notReady }
        while true {
            try Task.checkCancellation()
            let late = now() > deadline
            do {
                let (data, response) = try await send(request)
                if response.statusCode == 200, let text = Self.parse(data, id: id) { return text }
                if response.statusCode == 401 { throw CloudProblem.github }
            } catch CloudProblem.offline {
                if late { throw CloudProblem.offline }
            }
            if late { throw CloudProblem.timeout }
            try await pause(1.2)
        }
    }

    /// Confere o acesso ao GitHub e lê no repositório o endereço da tarefa, para a pessoa não ter que copiar.
    public func connect(githubToken: String) async throws -> CloudKeys {
        let (data, response) = try await send(Self.github("user", token: githubToken))
        struct User: Decodable { let login: String }
        guard response.statusCode == 200, let user = try? JSONDecoder().decode(User.self, from: data) else { throw CloudProblem.github }
        var keys = CloudKeys(githubToken: githubToken, owner: user.login)
        guard let file = Self.file("README.md", branch: "main", keys: keys) else { throw CloudProblem.github }
        let (readme, reply) = try await send(file)
        guard reply.statusCode == 200 else { throw CloudProblem.github }
        var written = CloudKeys()
        _ = written.absorb(String(decoding: readme, as: UTF8.self))
        keys.fireURL = written.fireURL
        return keys
    }

    /// A primeira linha é o número da pergunta. O resto é a resposta.
    nonisolated static func parse(_ data: Data, id: String) -> String? {
        let text = String(decoding: data, as: UTF8.self)
        guard let line = text.firstIndex(of: "\n"), text[..<line] == id else { return nil }
        let answer = text[line...].trimmingCharacters(in: .whitespacesAndNewlines)
        return answer.isEmpty ? nil : answer
    }

    private static func file(_ name: String, branch: String, keys: CloudKeys) -> URLRequest? {
        guard let owner = keys.owner, let token = keys.githubToken else { return nil }
        return github("repos/\(owner)/\(repository)/contents/\(name)?ref=\(branch)", token: token)
    }

    private static func github(_ path: String, token: String) -> URLRequest {
        var request = URLRequest(url: URL(string: "https://api.github.com/\(path)")!, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 10)
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        request.setValue(path == "user" ? "application/vnd.github+json" : "application/vnd.github.raw+json", forHTTPHeaderField: "Accept")
        return request
    }

    private func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        do { return try await transport(request) } catch is CancellationError { throw CancellationError() } catch {
            if Task.isCancelled { throw CancellationError() }
            throw CloudProblem.offline
        }
    }
}
