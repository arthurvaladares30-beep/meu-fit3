// Meu Fit3 – app de iPhone para a Galaxy Fit3.
// SPDX-License-Identifier: GPL-3.0-only
import SwiftUI

struct SettingsView: View {
    @EnvironmentObject private var band: BandManager
    @State private var choosingBand = false
    @State private var confirmingForget = false

    var body: some View {
        List {
            Section("Pulseira") {
                if let version = band.softwareVersion { LabeledContent("Versão", value: version) }
                Button("Acertar a hora") { band.syncTime() }.disabled(!band.isReady)
                Button("Limpar os avisos da pulseira") { band.clearNotifications(app: nil) }.disabled(!band.isReady)
                Button("Reconectar") { band.reconnect() }.disabled(!band.hasSavedBand)
                Button("Trocar de pulseira") { choosingBand = true }
                Button("Esquecer esta pulseira", role: .destructive) { confirmingForget = true }.disabled(!band.hasSavedBand)
            }
            Section {
                NavigationLink("Registro técnico", value: Route.log)
            } footer: {
                Text("Se algo falhar, compartilhe o registro. Ele pode conter trechos dos seus avisos.")
            }
            Section {
                Link("Código e créditos", destination: URL(string: "https://github.com/arthurvaladares30-beep/meu-fit3")!)
                LabeledContent("Versão do app", value: AppVersion.text)
            } footer: {
                Text("Software livre, licença GPL-3.0. Sem relação com a Samsung, a Apple ou o Spotify.")
            }
        }
        .textCase(nil)
        .navigationTitle("Ajustes")
        .navigationBarTitleDisplayMode(.inline)
        .sheet(isPresented: $choosingBand) { BandPicker() }
        .confirmationDialog("Esquecer esta pulseira?", isPresented: $confirmingForget, titleVisibility: .visible) {
            Button("Esquecer", role: .destructive) { band.forgetBand() }
        } message: {
            Text("Nada é apagado da pulseira. Você pode conectar de novo depois.")
        }
    }
}

enum AppVersion {
    /// Por exemplo "0.2.0 (16)". O número entre parênteses muda a cada versão publicada.
    static var text: String {
        let info = Bundle.main.infoDictionary
        return "\(info?["CFBundleShortVersionString"] as? String ?? "?") (\(info?["CFBundleVersion"] as? String ?? "?"))"
    }
}

struct LogView: View {
    @EnvironmentObject private var logbook: Logbook

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 4) {
                ForEach(Array(logbook.lines.enumerated()), id: \.offset) { _, line in
                    Text(line).font(.caption.monospaced())
                }
            }
            .textSelection(.enabled)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding()
        }
        .defaultScrollAnchor(.bottom)
        .overlay { if logbook.lines.isEmpty { ContentUnavailableView("Nada registrado ainda", systemImage: "text.alignleft") } }
        .navigationTitle("Registro técnico")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            Button("Limpar") { logbook.clear() }
            ShareLink(item: logbook.text)
        }
    }
}
