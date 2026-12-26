// Meu Fit3 – app de iPhone para a Galaxy Fit3.
// SPDX-License-Identifier: GPL-3.0-only
import UserNotifications

/// Dispara uma automação do app Atalhos com um aviso do próprio Meu Fit3. O texto do aviso é o que
/// cada automação procura no filtro.
@MainActor
final class ShortcutTrigger: NSObject, UNUserNotificationCenterDelegate {
    static let shared = ShortcutTrigger()
    private let center = UNUserNotificationCenter.current()

    /// Sem isto, um aviso com o app aberto na tela não sai, e a automação não roda.
    func start() { center.delegate = self }

    func allowed() async -> Bool { (try? await center.requestAuthorization(options: [.alert])) ?? false }

    /// Devolve se o aviso saiu. O iOS não conta se a automação rodou.
    func fire(_ message: String, quiet: Bool) async -> Bool {
        let content = UNMutableNotificationContent()
        content.title = "Meu Fit3"
        content.body = message
        content.interruptionLevel = quiet ? .passive : .active
        let id = UUID().uuidString
        do { try await center.add(UNNotificationRequest(identifier: id, content: content, trigger: nil)) } catch { return false }
        Task {
            try? await Task.sleep(for: .seconds(8))
            center.removeDeliveredNotifications(withIdentifiers: [id])
        }
        return true
    }

    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter,
                                            willPresent notification: UNNotification) async -> UNNotificationPresentationOptions {
        [.banner, .list]
    }
}
