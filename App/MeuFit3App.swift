// Meu Fit3 – app de iPhone para a Galaxy Fit3.
// SPDX-License-Identifier: GPL-3.0-only
import SwiftUI

@main
struct MeuFit3App: App {
    @Environment(\.scenePhase) private var scenePhase

    init() {
        // Cria tudo já na abertura: em segundo plano (Bluetooth ou Atalhos) nenhuma tela é montada.
        _ = MusicController.shared
        AgendaSync.shared.start()
        FaceControl.shared.start()
        FaceInstaller.shared.start()
        WeatherSync.shared.start()
        PhoneFinder.shared.start()
        ShortcutTrigger.shared.start()
        ClaudeWrist.shared.start()
        CallMonitor.shared.start()
        KeepAlive.shared.startIfEnabled()
        #if DEBUG
        Demo.applyIfRequested()
        #endif
    }

    var body: some Scene {
        WindowGroup {
            HomeView()
                .environmentObject(BandManager.shared)
                .environmentObject(MusicController.shared)
                .environmentObject(NotificationIconStore.shared)
                .environmentObject(Logbook.shared)
                .onAppear { PhoneVolume.attach() }
        }
        .onChange(of: scenePhase) { _, phase in
            #if DEBUG
            if Demo.screen != nil { return }
            #endif
            MusicController.shared.appBecame(open: phase == .active)
            if phase == .active {
                AgendaSync.shared.checkForChanges()
                WeatherSync.shared.appOpened()
            }
            if phase == .background { AgendaSync.shared.scheduleRefresh() }
        }
        .backgroundTask(.appRefresh(AgendaSync.refreshTask)) {
            await AgendaSync.shared.refreshInBackground()
        }
    }
}

#if DEBUG
/// Telas com dados de exemplo para as capturas no simulador: `-demo pronto`, `-demo musica`…
@MainActor
enum Demo {
    static var screen: String? { UserDefaults.standard.string(forKey: "demo") }

    static func applyIfRequested() {
        guard let screen, screen != "inicio" else { return }
        BandManager.shared.showDemo()
        MusicController.shared.showDemo(loggedIn: screen != "login")
        FaceControl.shared.showDemo()
        if screen == "claude" || screen == "nuvem" { ClaudeWrist.shared.showDemo(cloud: screen == "nuvem") }
    }
}
#endif
