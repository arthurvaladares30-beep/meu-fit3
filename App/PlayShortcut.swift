// Meu Fit3 – app de iPhone para a Galaxy Fit3.
// SPDX-License-Identifier: GPL-3.0-only
import SwiftUI
import UserNotifications

/// Volta a tocar quando o Spotify dormiu. Só o iOS consegue acordar outro app, e quem pode pedir isso
/// a ele com a tela bloqueada é o app Atalhos: um aviso silencioso daqui dispara uma automação de lá.
@MainActor
final class PlayShortcut: ObservableObject {
    static let shared = PlayShortcut()
    static let message = "Tocar música"

    @Published private(set) var enabled = UserDefaults.standard.bool(forKey: "playShortcut.enabled")
    @Published private(set) var refused = false

    func set(_ on: Bool) async {
        var on = on
        if on {
            on = (try? await UNUserNotificationCenter.current().requestAuthorization(options: [.alert])) ?? false
            refused = !on
        }
        enabled = on
        UserDefaults.standard.set(on, forKey: "playShortcut.enabled")
    }

    /// Devolve se o aviso saiu. O iOS não conta se a automação rodou.
    func run() async -> Bool {
        guard enabled else { return false }
        let content = UNMutableNotificationContent()
        content.title = "Meu Fit3"
        content.body = Self.message
        content.interruptionLevel = .passive
        let id = UUID().uuidString
        let center = UNUserNotificationCenter.current()
        do { try await center.add(UNNotificationRequest(identifier: id, content: content, trigger: nil)) } catch { return false }
        Task {
            try? await Task.sleep(for: .seconds(8))
            center.removeDeliveredNotifications(withIdentifiers: [id])
        }
        return true
    }
}

struct PlayShortcutSection: View {
    @ObservedObject private var shortcut = PlayShortcut.shared

    var body: some View {
        Section {
            Toggle("Acordar o Spotify pelo Atalhos", isOn: Binding(get: { shortcut.enabled }, set: { on in Task { await shortcut.set(on) } }))
            if shortcut.refused { ProblemRow(text: "Libere as notificações do Meu Fit3 nos Ajustes do iPhone") }
            if shortcut.enabled {
                GuideStep(1, "No app Atalhos, vá em Automações e toque em +")
                GuideStep(2, "Busque notificação, adicione a opção de receber uma notificação e escolha Meu Fit3")
                GuideStep(3, "No filtro da mensagem, escreva \(PlayShortcut.message)")
                GuideStep(4, "Deixe a automação ligada e desligue o aviso ao executar")
                GuideStep(5, "Busque Reproduzir, adicione Reproduzir/Pausar e troque para Reproduzir")
                Link("Abrir o app Atalhos", destination: URL(string: "shortcuts://")!)
            }
        } header: {
            Text("Tocar depois de muito tempo parado")
        } footer: {
            Text("Depois de um tempo parado, o Spotify dorme e só o iOS o acorda. Com isto ligado, a pulseira volta a tocar mesmo assim. Precisa do iOS 27.")
        }
    }
}
