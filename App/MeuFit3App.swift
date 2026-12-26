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
        WeatherSync.shared.start()
        PhoneFinder.shared.start()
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
        // Depois do CoreBluetooth avisar que o simulador não tem Bluetooth.
        DispatchQueue.main.asyncAfter(deadline: .now() + 1) {
            BandManager.shared.showDemo()
            MusicController.shared.showDemo(loggedIn: screen != "login")
            FaceControl.shared.showDemo()
        }
    }
}
#endif
