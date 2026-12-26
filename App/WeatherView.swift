// Meu Fit3 – app de iPhone para a Galaxy Fit3.
// SPDX-License-Identifier: GPL-3.0-only
import Fit3Kit
import SwiftUI

/// Busca a previsão no Open-Meteo e manda para a tela de clima da pulseira.
@MainActor
final class WeatherSync: ObservableObject {
    static let shared = WeatherSync()

    @Published private(set) var city: WeatherCity?
    @Published private(set) var forecast: WeatherForecast?
    @Published private(set) var updatedAt: Date?
    @Published private(set) var loading = false
    @Published private(set) var problem: String?
    /// A cidade acompanha o lugar onde o iPhone está.
    @Published private(set) var followsLocation = UserDefaults.standard.bool(forKey: "weather.followsLocation")
    @Published private(set) var locating = false

    private let location = WeatherLocation()
    private var locatedAt = Date.distantPast
    private let band = BandManager.shared
    private let background = BackgroundTime()
    private let defaults = UserDefaults.standard

    private init() {
        city = read("weather.city")
        forecast = read("weather.forecast")
        updatedAt = defaults.object(forKey: "weather.updatedAt") as? Date
    }

    func start() {
        band.listeners[SapService.weather] = { message in
            guard BandWeather.isRequest(message) else { return }
            MainActor.assumeIsolated { WeatherSync.shared.refresh() }
        }
        band.readyActions.append { MainActor.assumeIsolated { WeatherSync.shared.refresh() } }
    }

    /// Manda o que já tem e busca de novo depois de meia hora, ou na hora com `force`.
    func refresh(force: Bool = false) {
        guard let city else { return }
        background.extend()
        send()
        let age = updatedAt.map { Date().timeIntervalSince($0) } ?? .infinity
        guard !loading, force || age > 1800 || age < 0 else { return }
        loading = true
        problem = nil
        Task {
            defer { loading = false }
            do {
                let new: WeatherForecast = try await fetch(BandWeather.forecastURL(city))
                guard self.city == city else { return }
                forecast = new
                updatedAt = Date()
                write(new, "weather.forecast")
                defaults.set(updatedAt, forKey: "weather.updatedAt")
                send()
            } catch {
                problem = "Não deu para buscar a previsão. Confira a internet"
            }
        }
    }

    func choose(_ new: WeatherCity) {
        follow(false)
        move(to: new)
    }

    func useMyLocation() {
        follow(true)
        locate()
    }

    /// Com o app aberto, confere de tempos em tempos se a cidade mudou. Fechado, vale a última.
    func appOpened() {
        if followsLocation, Date().timeIntervalSince(locatedAt) > 600 { locate() }
    }

    private func follow(_ on: Bool) {
        followsLocation = on
        defaults.set(on, forKey: "weather.followsLocation")
    }

    private func locate() {
        guard !locating else { return }
        locating = true
        problem = nil
        Task {
            defer { locating = false }
            do {
                let here = try await location.find()
                guard followsLocation else { return }
                locatedAt = Date()
                if let city, city.id == here.id, city.isClose(to: here) { refresh() } else { move(to: here) }
            } catch WeatherLocation.Failure.denied {
                follow(false)
                problem = "Libere a Localização do Meu Fit3 nos Ajustes do iPhone"
            } catch {
                problem = "O iPhone não achou a sua localização. Tente perto de uma janela"
            }
        }
    }

    private func move(to new: WeatherCity) {
        city = new
        forecast = nil
        updatedAt = nil
        loading = false
        write(new, "weather.city")
        defaults.removeObject(forKey: "weather.forecast")
        defaults.removeObject(forKey: "weather.updatedAt")
        refresh(force: true)
    }

    func search(_ text: String) async throws -> [WeatherCity] {
        struct Answer: Codable { var results: [WeatherCity]? }
        let answer: Answer = try await fetch(BandWeather.searchURL(text))
        return answer.results ?? []
    }

    private func send() {
        guard let city, let forecast, let updatedAt else { return }
        band.send(to: SapService.weather, BandWeather.packet(city: city, forecast: forecast, updatedAt: updatedAt))
    }

    private func fetch<T: Decodable>(_ url: URL?) async throws -> T {
        guard let url else { throw URLError(.badURL) }
        let (data, response) = try await URLSession.shared.data(from: url)
        guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw URLError(.badServerResponse) }
        return try JSONDecoder().decode(T.self, from: data)
    }

    private func read<T: Decodable>(_ key: String) -> T? {
        defaults.data(forKey: key).flatMap { try? JSONDecoder().decode(T.self, from: $0) }
    }

    private func write<T: Encodable>(_ value: T, _ key: String) {
        defaults.set(try? JSONEncoder().encode(value), forKey: key)
    }
}

struct WeatherView: View {
    @EnvironmentObject private var band: BandManager
    @ObservedObject private var weather = WeatherSync.shared
    @State private var text = ""
    @State private var results: [WeatherCity] = []
    @State private var message: String?

    var body: some View {
        List {
            if let city = weather.city {
                Section {
                    LabeledContent {
                        Text(weather.forecast.map { "\(Int($0.current.temperature_2m.rounded())) °C" } ?? "")
                    } label: {
                        Label(city.name, systemImage: weather.followsLocation ? "location.fill" : "mappin")
                    }
                    Button { weather.refresh(force: true) } label: {
                        HStack {
                            Text("Atualizar agora")
                            Spacer()
                            if weather.loading { ProgressView() }
                        }
                    }
                    .disabled(weather.loading)
                } header: {
                    Text("Na pulseira")
                } footer: {
                    if let date = weather.updatedAt {
                        Text("Previsão de \(date.formatted(date: .abbreviated, time: .shortened)). Ela se renova quando a pulseira conecta ou quando você abre o clima no pulso.")
                    }
                }
            }
            Section {
                if let problem = weather.problem { ProblemRow(text: problem) }
                Button { weather.useMyLocation() } label: {
                    HStack {
                        Label(weather.followsLocation ? "Usando a minha localização" : "Usar a minha localização", systemImage: "location")
                        Spacer()
                        if weather.locating { ProgressView() }
                    }
                }
                .disabled(weather.locating)
            } footer: {
                Text("A cidade se atualiza quando você abre o app. A posição vai arredondada, com cerca de 1 km de folga, só para o [Open-Meteo](https://open-meteo.com) dar a previsão.")
            }
            Section {
                TextField("Nome da cidade", text: $text)
                    .submitLabel(.search)
                    .autocorrectionDisabled()
                    .onSubmit { search() }
                Button("Buscar") { search() }.disabled(text.trimmingCharacters(in: .whitespaces).count < 2)
                ForEach(results) { city in
                    Button(city.label) {
                        weather.choose(city)
                        results = []
                        text = ""
                    }
                }
                if let message { Text(message).font(.footnote).foregroundStyle(.secondary) }
            } header: {
                Text("Ou escolher a cidade")
            } footer: {
                Text("Escolher uma cidade aqui para de usar a localização.")
            }
        }
        .textCase(nil)
        .navigationTitle("Clima")
        .navigationBarTitleDisplayMode(.inline)
    }

    private func search() {
        let name = text.trimmingCharacters(in: .whitespaces)
        guard name.count >= 2 else { return }
        message = nil
        Task {
            do {
                results = try await weather.search(name)
                if results.isEmpty { message = "Nenhuma cidade com esse nome" }
            } catch {
                message = "Não deu para buscar. Confira a internet"
            }
        }
    }
}
