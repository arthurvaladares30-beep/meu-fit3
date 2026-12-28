// Meu Fit3 – app de iPhone para a Galaxy Fit3.
// SPDX-License-Identifier: GPL-3.0-only
import Fit3Kit
import SwiftUI

enum Route: String, Hashable { case spotify, alerts, claude, cloud, faces, agenda, weather, settings, log }

struct HomeView: View {
    @EnvironmentObject private var band: BandManager
    @EnvironmentObject private var music: MusicController
    @EnvironmentObject private var icons: NotificationIconStore
    @ObservedObject private var weather = WeatherSync.shared
    @ObservedObject private var finder = PhoneFinder.shared
    @ObservedObject private var wrist = ClaudeWrist.shared
    @AppStorage("calls.enabled") private var callsEnabled = true
    @State private var keepAlive = KeepAlive.shared.enabled
    @State private var choosingBand = false
    @State private var path: [Route] = []

    var body: some View {
        NavigationStack(path: $path) {
            List {
                Section {
                    header
                    if !band.hasSavedBand && band.phase != .ready {
                        Button("Conectar pulseira") { choosingBand = true }
                            .buttonStyle(MainButton())
                            .disabled(band.phase == .bluetoothOff || band.phase == .unauthorized)
                            .listRowInsets(EdgeInsets())
                            .listRowBackground(Color.clear)
                    }
                }
                musicSection
                alertsSection
                bandSection
                callsSection
            }
            .textCase(nil)
            .navigationTitle("Meu Fit3")
            .toolbar {
                NavigationLink(value: Route.settings) { Label("Ajustes", systemImage: "gearshape") }
            }
            .navigationDestination(for: Route.self) { route in
                switch route {
                case .spotify: SpotifyView()
                case .alerts: AlertsView()
                case .claude: ClaudeView()
                case .cloud: CloudView()
                case .faces: FacesView()
                case .agenda: AgendaView()
                case .weather: WeatherView()
                case .settings: SettingsView()
                case .log: LogView()
                }
            }
            .sheet(isPresented: $choosingBand) { BandPicker() }
            .alert("A pulseira está procurando o iPhone", isPresented: Binding(get: { finder.ringing }, set: { _ in })) {
                Button("Achei") { finder.found() }
            }
        }
        #if DEBUG
        .onAppear {
            switch Demo.screen {
            case "login", "conta": path = [.spotify]
            case "avisos": path = [.alerts]
            case "claude", "nuvem": path = [.claude]
            case "ligar": path = [.claude, .cloud]
            case "agenda": path = [.agenda]
            case "mostradores": path = [.faces]
            case "clima": path = [.weather]
            case "ajustes": path = [.settings]
            case "pulseira": choosingBand = true
            default: break
            }
        }
        #endif
    }

    private var header: some View {
        HStack(spacing: 20) {
            BandPreview(nowPlaying: music.nowPlaying, connected: band.isReady)
                .frame(width: 104)
            VStack(alignment: .leading, spacing: 6) {
                Text(band.bandName ?? "Galaxy Fit3").font(.title3.weight(.semibold))
                status(band.phase.label, statusSymbol).foregroundStyle(statusColor)
                if let battery = band.battery {
                    status("\(battery.percent)% de bateria", battery.charging ? "battery.100.bolt" : batterySymbol(battery.percent))
                        .foregroundStyle(.secondary)
                }
                if let help = statusHelp {
                    Text(help).font(.footnote).foregroundStyle(.secondary)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.vertical, 8)
        .listRowBackground(Color.clear)
        .listRowInsets(EdgeInsets(top: 0, leading: 4, bottom: 12, trailing: 4))
        .listRowSeparator(.hidden)
    }

    /// Um `Label` dentro da lista ganha o recuo das linhas e sai do alinhamento do nome.
    private func status(_ text: String, _ symbol: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            Image(systemName: symbol).accessibilityHidden(true)
            Text(text)
        }
        .font(.subheadline)
    }

    private func batterySymbol(_ percent: Int) -> String {
        switch percent {
        case ..<13: return "battery.0"
        case ..<38: return "battery.25"
        case ..<63: return "battery.50"
        case ..<88: return "battery.75"
        default: return "battery.100"
        }
    }

    private var statusSymbol: String {
        switch band.phase {
        case .ready: return "checkmark.circle.fill"
        case .bluetoothOff, .unauthorized: return "exclamationmark.triangle.fill"
        case .noBand: return "circle.dashed"
        default: return "arrow.triangle.2.circlepath"
        }
    }

    private var statusColor: Color {
        switch band.phase {
        case .ready: return .accentColor
        case .bluetoothOff, .unauthorized: return .orange
        default: return .secondary
        }
    }

    private var statusHelp: String? {
        switch band.phase {
        case .bluetoothOff: return "Ligue o Bluetooth do iPhone"
        case .unauthorized: return "Libere em Ajustes > Apps > Meu Fit3 > Bluetooth"
        case .connecting: return "Deixe a pulseira perto e feche o painel do Bluefy"
        default: return nil
        }
    }

    // MARK: Música

    private var musicSection: some View {
        Section {
            if music.isLoggedIn {
                if let playing = music.nowPlaying { PlayerRow(playing: playing) }
                if let problem = music.problem { ProblemRow(text: problem) }
                NavigationLink("Conta do Spotify", value: Route.spotify)
            } else {
                NavigationLink(value: Route.spotify) {
                    RowText(title: "Entrar no Spotify", detail: "Para tocar, pausar e trocar de música pela pulseira")
                }
                if let problem = music.problem { ProblemRow(text: problem) }
            }
        } header: {
            Text("Música")
        }
    }

    // MARK: Avisos

    private var alertsSection: some View {
        Section {
            NavigationLink(value: Route.alerts) {
                RowText(title: "Escolher os apps", detail: alertsSummary)
            }
            NavigationLink(value: Route.claude) {
                RowText(title: "Claude", detail: wrist.enabled ? "Perguntas pela pulseira ligadas" : "Perguntar pela pulseira e avisos do Claude Duet")
            }
            TestAlertButton(app: "Meu Fit3", title: "", message: "A pulseira está recebendo os avisos do iPhone")
        } header: {
            Text("Avisos")
        }
    }

    private var alertsSummary: String {
        let active = AlertApp.all.filter { icons.lastReceived($0.name) != nil }.map(\.name)
        if active.isEmpty { return "WhatsApp, Instagram, Mensagens e outros" }
        return active.prefix(3).joined(separator: ", ") + (active.count > 3 ? " e mais \(active.count - 3)" : "")
    }

    // MARK: Na pulseira

    private var bandSection: some View {
        Section {
            NavigationLink(value: Route.faces) {
                RowText(title: "Mostradores", detail: "Trocar a tela e ver o catálogo")
            }
            NavigationLink(value: Route.agenda) {
                RowText(title: "Agenda", detail: "Eventos do iPhone e do Google Agenda")
            }
            NavigationLink(value: Route.weather) {
                RowText(title: "Clima", detail: weather.city?.name ?? "Escolher a cidade")
            }
            Button(finder.callingBand ? "Parar de procurar" : "Achar a pulseira") {
                if finder.callingBand { finder.stopCallingBand() } else { finder.callBand() }
            }
            .disabled(!band.isReady)
        } header: {
            Text("Na pulseira")
        }
    }

    // MARK: Chamadas

    private var callsSection: some View {
        Section {
            Toggle("Vibrar quando ligarem", isOn: $callsEnabled)
            Toggle("Vibrar com o app em segundo plano", isOn: Binding(
                get: { keepAlive },
                set: { keepAlive = $0; KeepAlive.shared.enabled = $0 }))
                .disabled(!callsEnabled)
        } header: {
            Text("Chamadas")
        } footer: {
            Text("O iOS não informa quem está ligando. A segunda opção mantém o Meu Fit3 acordado e gasta um pouco mais de bateria. Não feche o app no seletor de apps: a pulseira para de receber tudo.")
        }
    }
}

// MARK: - Peças

struct RowText: View {
    let title: String
    let detail: String

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title)
            Text(detail).font(.footnote).foregroundStyle(.secondary)
        }
    }
}

struct ProblemRow: View {
    let text: String

    var body: some View {
        Label(text, systemImage: "exclamationmark.triangle.fill")
            .font(.subheadline)
            .foregroundStyle(.orange)
    }
}

struct MainButton: ButtonStyle {
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.body.weight(.semibold))
            .frame(maxWidth: .infinity, minHeight: 50)
            .foregroundStyle(isEnabled ? Color("OnAccent") : Color.secondary)
            .background(isEnabled ? Color.accentColor : Color(.secondarySystemGroupedBackground),
                        in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            .opacity(configuration.isPressed ? 0.8 : 1)
    }
}

struct PlayerRow: View {
    @EnvironmentObject private var music: MusicController
    let playing: NowPlaying

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text(playing.title).font(.headline).lineLimit(1)
                Text(playing.artist).font(.subheadline).foregroundStyle(.secondary).lineLimit(1)
            }
            HStack {
                control("Anterior", "backward.fill", .previous)
                Spacer()
                control(playing.isPlaying ? "Pausar" : "Tocar", playing.isPlaying ? "pause.fill" : "play.fill", .playPause)
                Spacer()
                control("Próxima", "forward.fill", .next)
            }
            .padding(.horizontal, 24)
        }
        .padding(.vertical, 6)
    }

    private func control(_ label: String, _ symbol: String, _ action: BandMedia.RemoteAction) -> some View {
        Button { music.act(action) } label: {
            Image(systemName: symbol)
                .font(.title2)
                .frame(width: 56, height: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(.borderless)
        .accessibilityLabel(label)
    }
}

/// Envia um aviso de teste e mostra o que a pulseira respondeu.
struct TestAlertButton: View {
    @EnvironmentObject private var band: BandManager
    let app: String
    let title: String
    let message: String
    @State private var result: BandManager.Delivery?
    @State private var sending = false

    var body: some View {
        Button {
            sending = true
            result = nil
            Task {
                result = await band.deliver(OutgoingNotification(app: app, title: title, body: message))
                sending = false
            }
        } label: {
            HStack {
                Text("Enviar um teste")
                Spacer()
                if sending { ProgressView() }
            }
        }
        .disabled(!band.isReady || sending)
        if let result { Text(result.label).font(.footnote).foregroundStyle(.secondary) }
    }
}

struct BandPicker: View {
    @EnvironmentObject private var band: BandManager
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List {
                Section {
                    ForEach(band.discovered) { found in
                        Button {
                            band.choose(found)
                            dismiss()
                        } label: {
                            HStack {
                                Text(found.name).foregroundStyle(.primary)
                                Spacer()
                                Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(.tertiary)
                            }
                        }
                    }
                    if band.discovered.isEmpty {
                        HStack(spacing: 12) {
                            ProgressView()
                            Text("Procurando a pulseira").foregroundStyle(.secondary)
                        }
                    }
                } footer: {
                    Text("A Fit3 fala com um app por vez. Se ela não aparecer, feche o painel do Bluefy e desligue o Bluetooth do celular em que ela era usada. Se o iPhone pedir para parear, aceite.")
                }
            }
            .navigationTitle("Conectar pulseira")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancelar") { dismiss() } }
            }
            .onAppear { band.startScan() }
            .onDisappear { band.stopScan() }
        }
    }
}
