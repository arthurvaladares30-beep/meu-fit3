import XCTest
@testable import Fit3Kit
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

@MainActor
final class CloudClaudeTests: XCTestCase {
    private let url = "https://api.anthropic.com/v1/claude_code/routines/trig_01ABCDEFGHJKLMNOP/fire"
    private let task = "sk-ant-oat01-" + String(repeating: "aB3_", count: 10)
    private let github = "github_pat_" + String(repeating: "Zz9_", count: 10)
    private var clock = Date(timeIntervalSince1970: 1_798_297_200)
    private var requests: [URLRequest] = []

    private var keys: CloudKeys { CloudKeys(fireURL: URL(string: url), fireToken: task, githubToken: github, owner: "dono") }

    /// Responde na ordem da lista e repete a última. `nil` é uma queda da rede.
    private func client(_ replies: [(Int, String)?]) -> CloudClaude {
        CloudClaude(transport: { request in
            self.requests.append(request)
            guard let reply = replies[min(self.requests.count, replies.count) - 1] else { throw URLError(.networkConnectionLost) }
            return (Data(reply.1.utf8), HTTPURLResponse(url: request.url!, statusCode: reply.0, httpVersion: nil, headerFields: nil)!)
        }, pause: { self.clock.addTimeInterval($0) }, now: { self.clock })
    }

    private func problem(_ work: () async throws -> Void) async -> CloudProblem? {
        do { try await work(); return nil } catch { return error as? CloudProblem }
    }

    func testAchaOsCodigosNoMeioDoTexto() {
        var keys = CloudKeys()
        XCTAssertTrue(keys.absorb("curl -X POST \(url) \\\n  -H \"Authorization: Bearer \(task)\" \\"))
        XCTAssertEqual(keys.fireURL?.absoluteString, url)
        XCTAssertEqual(keys.fireToken, task)
        XCTAssertFalse(keys.isComplete)
        XCTAssertTrue(keys.absorb(" \(github)\n"))
        XCTAssertEqual(keys.githubToken, github)
        keys.owner = "dono"
        XCTAssertTrue(keys.isComplete)
    }

    func testNaoAceitaOutrosCodigos() {
        var keys = CloudKeys()
        for text in ["", "oi", "sk-ant-api03-" + String(repeating: "a", count: 40), "ghp_" + String(repeating: "a", count: 36),
                     "sk-ant-oat01-xxxxx", "https://exemplo.com/v1/claude_code/routines/trig_01ABCDEFGHJKLMNOP/fire"] {
            XCTAssertFalse(keys.absorb(text), text)
        }
        XCTAssertEqual(keys, CloudKeys())
    }

    func testTrocarOAcessoPedeParaConferirDeNovo() {
        var keys = self.keys
        XCTAssertTrue(keys.absorb("github_pat_" + String(repeating: "b", count: 30)))
        XCTAssertNil(keys.owner)
        XCTAssertFalse(keys.isComplete)
    }

    func testEntregaAPergunta() async throws {
        try await client([(200, "{}")]).ask(id: "ab12", prompt: "Vai chover?", keys: keys)
        let request = try XCTUnwrap(requests.first)
        XCTAssertEqual(requests.count, 1)
        XCTAssertEqual(request.httpMethod, "POST")
        XCTAssertEqual(request.url?.absoluteString, url)
        XCTAssertEqual(request.value(forHTTPHeaderField: "Authorization"), "Bearer \(task)")
        XCTAssertNotNil(request.value(forHTTPHeaderField: "anthropic-version"))
        let body = try JSONDecoder().decode([String: String].self, from: XCTUnwrap(request.httpBody))
        XCTAssertEqual(body, ["text": "ID: ab12\nVai chover?"])
    }

    func testExplicaCadaErroSemRepetir() async {
        for (code, expected) in [(401, CloudProblem.task), (400, .task), (404, .task), (429, .limit), (500, .server), (503, .server)] {
            requests = []
            let client = self.client([(code, "{}")])
            let found = await problem { try await client.ask(id: "a", prompt: "b", keys: self.keys) }
            XCTAssertEqual(found, expected, "\(code)")
            XCTAssertEqual(requests.count, 1)
        }
        let offline = client([nil])
        let found = await problem { try await offline.ask(id: "a", prompt: "b", keys: self.keys) }
        XCTAssertEqual(found, .offline)
        let empty = await problem { try await offline.ask(id: "a", prompt: "b", keys: CloudKeys()) }
        XCTAssertEqual(empty, .notReady)
    }

    func testEsperaARespostaCerta() async throws {
        let client = self.client([(404, "{}"), (200, "velha\nOutra resposta"), nil, (200, "ab12\nLeve guarda-chuva.\n")])
        let text = try await client.answer(id: "ab12", keys: keys, until: clock.addingTimeInterval(60))
        XCTAssertEqual(text, "Leve guarda-chuva.")
        XCTAssertEqual(requests.count, 4)
        XCTAssertEqual(requests[0].url?.absoluteString, "https://api.github.com/repos/dono/fit3-respostas/contents/resposta.txt?ref=resposta")
        XCTAssertEqual(requests[0].value(forHTTPHeaderField: "Authorization"), "Bearer \(github)")
    }

    /// O iOS congelou o app e o prazo venceu: a resposta que já chegou ainda vale.
    func testOlhaMaisUmaVezDepoisDoPrazo() async throws {
        let text = try await client([(200, "ab12\nOi")]).answer(id: "ab12", keys: keys, until: clock.addingTimeInterval(-300))
        XCTAssertEqual(text, "Oi")
    }

    func testDesisteNoPrazo() async {
        let client = self.client([(200, "velha\nOutra")])
        let found = await problem { _ = try await client.answer(id: "ab12", keys: self.keys, until: self.clock.addingTimeInterval(6)) }
        XCTAssertEqual(found, .timeout)
        XCTAssertLessThan(requests.count, 9)
    }

    func testAcessoVencidoParaNaHora() async {
        let client = self.client([(401, "{}")])
        let found = await problem { _ = try await client.answer(id: "ab12", keys: self.keys, until: self.clock.addingTimeInterval(60)) }
        XCTAssertEqual(found, .github)
        XCTAssertEqual(requests.count, 1)
    }

    func testDescobreODonoEATarefa() async throws {
        let readme = "# fit3-respostas\n\nEndereço da tarefa: \(url)\n"
        var found = try await client([(200, #"{"login":"dono","id":1}"#), (200, readme)]).connect(githubToken: github)
        XCTAssertEqual(found, CloudKeys(fireURL: URL(string: url), githubToken: github, owner: "dono"))
        XCTAssertFalse(found.isComplete)
        XCTAssertTrue(found.absorb(task))
        XCTAssertTrue(found.isComplete)
        XCTAssertEqual(requests[1].url?.path, "/repos/dono/fit3-respostas/contents/README.md")
        requests = []
        let blocked = client([(200, #"{"login":"dono"}"#), (404, "{}")])
        let refused = await problem { _ = try await blocked.connect(githubToken: self.github) }
        XCTAssertEqual(refused, .github)
    }

    func testRespostaVaziaNaoVale() {
        XCTAssertNil(CloudClaude.parse(Data("ab12\n\n".utf8), id: "ab12"))
        XCTAssertNil(CloudClaude.parse(Data("ab12".utf8), id: "ab12"))
        XCTAssertNil(CloudClaude.parse(Data("ab123\nOi".utf8), id: "ab12"))
        XCTAssertEqual(CloudClaude.parse(Data("ab12\nUm\nDois".utf8), id: "ab12"), "Um\nDois")
    }
}
