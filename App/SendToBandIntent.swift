// Meu Fit3 – app de iPhone para a Galaxy Fit3.
// SPDX-License-Identifier: GPL-3.0-only
import AppIntents

/// Ação do app Atalhos. No iOS 27, use com o gatilho "ao receber uma notificação de…".
struct SendToBandIntent: AppIntent {
    static var title: LocalizedStringResource = "Mostrar no Fit3"
    static var description = IntentDescription("Mostra um aviso na pulseira Galaxy Fit3.")
    static var openAppWhenRun = false

    @Parameter(title: "App", description: "Nome do app, por exemplo WhatsApp. A pulseira separa os avisos por ele.")
    var app: String

    @Parameter(title: "Título", description: "Quem mandou. Pode ficar vazio.")
    var sender: String?

    @Parameter(title: "Mensagem")
    var message: String?

    static var parameterSummary: some ParameterSummary {
        Summary("Mostrar \(\.$message) de \(\.$sender) no Fit3") {
            \.$app
        }
    }

    @MainActor
    func perform() async throws -> some IntentResult & ReturnsValue<String> {
        NotificationIconStore.shared.markReceived(app)
        // Os avisos do Claude Duet, como o resumo do dia, são longos: vão em partes.
        if NotificationIconStore.clean(app)?.lowercased() == AlertApp.duet.name.lowercased() {
            let text = [sender, message].compactMap { $0 }.filter { !$0.isEmpty && $0 != app }.joined(separator: ": ")
            return .result(value: await ClaudeWrist.show(text, app: app, canReply: false).label)
        }
        let result = await BandManager.shared.deliver(
            OutgoingNotification(app: app, title: sender ?? "", body: message ?? ""))
        return .result(value: result.label)
    }
}

/// Para usar com "ao abrir o WhatsApp": quem já leu no celular não precisa do aviso no pulso.
struct ClearBandIntent: AppIntent {
    static var title: LocalizedStringResource = "Limpar avisos do Fit3"
    static var description = IntentDescription("Tira da pulseira os avisos de um app, ou todos se o nome ficar vazio.")
    static var openAppWhenRun = false

    @Parameter(title: "App", description: "O mesmo nome usado em Mostrar no Fit3.")
    var app: String?

    static var parameterSummary: some ParameterSummary {
        Summary("Limpar do Fit3 os avisos de \(\.$app)")
    }

    @MainActor
    func perform() async throws -> some IntentResult {
        BandManager.shared.clearNotifications(app: app)
        return .result()
    }
}
