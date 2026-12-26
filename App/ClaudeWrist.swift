// Meu Fit3 – app de iPhone para a Galaxy Fit3.
// SPDX-License-Identifier: GPL-3.0-only
import AppIntents
import Fit3Kit
import Foundation

/// Pergunta ao Claude pela pulseira. Ela mostra um aviso com frases prontas; a escolhida vai para uma
/// automação do app Atalhos, que passa pelo app do Claude e devolve a resposta em avisos curtos.
@MainActor
final class ClaudeWrist: ObservableObject {
    static let shared = ClaudeWrist()
    /// O nome dos avisos na pulseira.
    static let app = "Claude"
    /// O texto que a automação procura no filtro.
    static let message = "Pergunta do pulso"
    static let starters = ["Resumo do meu dia", "Meu próximo compromisso", "Vou precisar de guarda-chuva?", "Explique melhor",
                           "Uma ideia para o jantar", "Conte uma curiosidade"]

    enum Status: Equatable { case idle, asked(Date), picked(Date), answered(Date) }

    @Published private(set) var enabled: Bool
    @Published private(set) var refused = false
    @Published private(set) var status: Status = .idle
    @Published var phrases: [String] { didSet { defaults.set(phrases, forKey: "claude.phrases") } }
    /// Junta a agenda e o tempo a cada pergunta.
    @Published var sharesDay: Bool { didSet { defaults.set(sharesDay, forKey: "claude.sharesDay") } }

    private let defaults = UserDefaults.standard
    private let band = BandManager.shared
    private let log = Logbook.shared
    private let background = BackgroundTime()

    private init() {
        enabled = defaults.bool(forKey: "claude.enabled")
        phrases = defaults.stringArray(forKey: "claude.phrases") ?? Self.starters
        sharesDay = defaults.object(forKey: "claude.sharesDay") as? Bool ?? true
        if let date = defaults.object(forKey: "claude.statusDate") as? Date {
            switch defaults.string(forKey: "claude.status") {
            case "asked": status = .asked(date)
            case "picked": status = .picked(date)
            case "answered": status = .answered(date)
            default: break
            }
        }
    }

    func start() {
        band.readyActions.append { MainActor.assumeIsolated { ClaudeWrist.shared.bandReady() } }
        band.onReply = { text in MainActor.assumeIsolated { ClaudeWrist.shared.replied(text) } }
        band.onNotificationsRemoved = { MainActor.assumeIsolated { ClaudeWrist.shared.restoreMenu() } }
    }

    func set(_ on: Bool) async {
        var on = on
        if on {
            on = await ShortcutTrigger.shared.allowed()
            refused = !on
        }
        enabled = on
        defaults.set(on, forKey: "claude.enabled")
        if on { bandReady() } else { band.clearNotifications(app: Self.app) }
    }

    // MARK: Na pulseira

    private func bandReady() {
        sendPhrases()
        showMenu()
    }

    func sendPhrases() {
        guard enabled, band.isReady else { return }
        band.send(to: SapService.quickMessages, QuickMessages.enable(true))
        band.send(to: SapService.quickMessages, QuickMessages.set(phrases))
    }

    /// O aviso que fica na lista da pulseira para começar uma pergunta.
    private func showMenu() {
        guard enabled, band.isReady, !band.hasNotification(app: Self.app) else { return }
        band.enqueue(OutgoingNotification(app: Self.app, title: "", body: "Toque em responder e escolha a pergunta",
                                          canReply: true, popup: false))
    }

    private func restoreMenu() {
        guard enabled else { return }
        background.extend()
        Task {
            try? await Task.sleep(for: .seconds(3))
            showMenu()
        }
    }

    // MARK: A pergunta

    private func replied(_ text: String) {
        guard enabled else { return }
        background.extend()
        Task { await ask(text) }
    }

    func ask(_ text: String) async {
        defaults.set(text, forKey: "claude.question")
        move(to: .asked(Date()), "asked")
        let sent = await ShortcutTrigger.shared.fire(Self.message, quiet: false)
        log.add(sent ? "Claude: pergunta entregue ao Atalhos" : "Claude: o iOS não deixou avisar o Atalhos")
        if !sent { refused = true }
    }

    /// Para o app Atalhos. Uma pergunta vale por 5 minutos e só sai uma vez.
    func takeQuestion() -> String? {
        guard case .asked(let date) = status, Date().timeIntervalSince(date) < 300,
              let question = defaults.string(forKey: "claude.question") else { return nil }
        move(to: .picked(Date()), "picked")
        log.add("Claude: o Atalhos pegou a pergunta")
        let now = Date()
        var weather: String?
        if sharesDay, let city = WeatherSync.shared.city, let forecast = WeatherSync.shared.forecast {
            weather = WristPrompt.weather(city: city.name, forecast, now: now)
        }
        var previous: (question: String, answer: String)?
        if let old = defaults.string(forKey: "claude.lastQuestion"), let answer = defaults.string(forKey: "claude.lastAnswer") {
            previous = (old, answer)
        }
        return WristPrompt.build(question: question, now: now, agenda: sharesDay ? AgendaSync.shared.nextTwoDays(now) : nil,
                                 weather: weather, previous: previous)
    }

    func answer(_ text: String) async -> BandManager.Delivery {
        move(to: .answered(Date()), "answered")
        let clean = text.trimmingCharacters(in: .whitespacesAndNewlines)
        defaults.set(defaults.string(forKey: "claude.question"), forKey: "claude.lastQuestion")
        defaults.set(String(clean.prefix(1000)), forKey: "claude.lastAnswer")
        log.add("Claude: a resposta chegou, \(clean.count) letras")
        band.clearNotifications(app: Self.app)
        return await Self.show(clean.isEmpty ? "O Claude não respondeu. Tente de novo" : clean, app: Self.app, canReply: enabled)
    }

    /// Um texto longo em vários avisos. A primeira parte sai por último, para ficar no alto da lista.
    static func show(_ text: String, app: String, canReply: Bool) async -> BandManager.Delivery {
        let parts = WristText.parts(text, limit: 5)
        guard let first = parts.first else { return .shown }
        for part in parts.dropFirst().reversed() {
            BandManager.shared.enqueue(OutgoingNotification(app: app, title: "", body: part, canReply: canReply, popup: false))
        }
        return await BandManager.shared.deliver(OutgoingNotification(app: app, title: "", body: first, canReply: canReply))
    }

    private func move(to new: Status, _ name: String) {
        status = new
        defaults.set(name, forKey: "claude.status")
        defaults.set(Date(), forKey: "claude.statusDate")
    }

    #if DEBUG
    func showDemo() {
        enabled = true
        status = .answered(Date())
    }
    #endif
}

struct WristQuestionIntent: AppIntent {
    static var title: LocalizedStringResource = "Pegar pergunta do Fit3"
    static var description = IntentDescription("Devolve a pergunta escolhida na pulseira, pronta para o Claude.")
    static var openAppWhenRun = false

    enum Problem: Error, CustomLocalizedStringResourceConvertible {
        case noQuestion
        var localizedStringResource: LocalizedStringResource { "Nenhuma pergunta esperando. Escolha uma na pulseira primeiro" }
    }

    @MainActor
    func perform() async throws -> some IntentResult & ReturnsValue<String> {
        guard let prompt = ClaudeWrist.shared.takeQuestion() else { throw Problem.noQuestion }
        return .result(value: prompt)
    }
}

struct WristAnswerIntent: AppIntent {
    static var title: LocalizedStringResource = "Responder no Fit3"
    static var description = IntentDescription("Mostra na pulseira a resposta do Claude, dividida em textos curtos.")
    static var openAppWhenRun = false

    @Parameter(title: "Resposta")
    var text: String

    static var parameterSummary: some ParameterSummary { Summary("Responder \(\.$text) no Fit3") }

    @MainActor
    func perform() async throws -> some IntentResult & ReturnsValue<String> {
        .result(value: await ClaudeWrist.shared.answer(text).label)
    }
}
