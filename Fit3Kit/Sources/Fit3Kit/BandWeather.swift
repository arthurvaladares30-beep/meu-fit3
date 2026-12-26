// Meu Fit3 – app de iPhone para a Galaxy Fit3.
// SPDX-License-Identifier: GPL-3.0-only
// Adaptado de Fit3WeatherCodec.kt, de yuriyurin/Fit3-App (GPL-3.0-only).
//
// Clima (serviço 5). A pulseira pede com 00 (abriu a tela) ou 01 (atualizar) e recebe tudo num pacote.
import Foundation

public struct WeatherCity: Codable, Equatable, Identifiable {
    public var id: Int
    public var name: String
    public var admin1: String?
    public var country: String?
    public var latitude: Double
    public var longitude: Double
    public var timezone: String?

    public var label: String { [name, admin1, country].compactMap { $0 }.joined(separator: ", ") }

    /// O lugar onde o iPhone está. As coordenadas vão arredondadas para cerca de 1 km: basta para o clima.
    public static func nearby(latitude: Double, longitude: Double, name: String?, admin1: String?, country: String?,
                              timezone: String?) -> WeatherCity {
        func round(_ value: Double) -> Double { (value * 100).rounded() / 100 }
        return WeatherCity(id: 0, name: name ?? "Perto de você", admin1: admin1, country: country,
                           latitude: round(latitude), longitude: round(longitude), timezone: timezone)
    }

    /// Menos de uns 5 km de diferença não muda a previsão.
    public func isClose(to other: WeatherCity) -> Bool {
        let north = (latitude - other.latitude) * 111
        let east = (longitude - other.longitude) * 111 * cos(latitude * .pi / 180)
        return (north * north + east * east).squareRoot() < 5
    }
}

/// Resposta do Open-Meteo, com `past_days=1`: o primeiro dia da lista é ontem.
public struct WeatherForecast: Codable, Equatable {
    public struct Current: Codable, Equatable {
        public var time: Int
        public var temperature_2m: Double
        public var relative_humidity_2m: Double
        public var apparent_temperature: Double
        public var is_day: Int
        public var weather_code: Int
        public var wind_speed_10m: Double
    }

    public struct Hourly: Codable, Equatable {
        public var time: [Int]
        public var temperature_2m: [Double?]
        public var precipitation_probability: [Double?]
        public var weather_code: [Int?]
        public var is_day: [Int?]
    }

    public struct Daily: Codable, Equatable {
        public var time: [Int]
        public var temperature_2m_max: [Double?]
        public var temperature_2m_min: [Double?]
        public var weather_code: [Int?]
        public var sunrise: [Int?]
        public var sunset: [Int?]
        public var uv_index_max: [Double?]
    }

    public var current: Current
    public var hourly: Hourly
    public var daily: Daily
}

public enum BandWeather {
    public static func isRequest(_ m: [UInt8]) -> Bool { m.first == 0x00 || m.first == 0x01 }

    public static func searchURL(_ text: String) -> URL? {
        var parts = URLComponents(string: "https://geocoding-api.open-meteo.com/v1/search")
        parts?.queryItems = [URLQueryItem(name: "name", value: text), URLQueryItem(name: "count", value: "8"),
                             URLQueryItem(name: "language", value: "pt")]
        return parts?.url
    }

    public static func forecastURL(_ city: WeatherCity) -> URL? {
        var parts = URLComponents(string: "https://api.open-meteo.com/v1/forecast")
        let query: [(String, String)] = [
            ("latitude", "\(city.latitude)"),
            ("longitude", "\(city.longitude)"),
            ("current", "temperature_2m,relative_humidity_2m,apparent_temperature,is_day,weather_code,wind_speed_10m"),
            ("hourly", "temperature_2m,precipitation_probability,weather_code,is_day"),
            ("daily", "temperature_2m_max,temperature_2m_min,weather_code,sunrise,sunset,uv_index_max"),
            ("timezone", city.timezone ?? "auto"),
            ("timeformat", "unixtime"),
            ("past_days", "1"),
            ("forecast_days", "7")
        ]
        parts?.queryItems = query.map { URLQueryItem(name: $0.0, value: $0.1) }
        return parts?.url
    }

    public static func packet(city: WeatherCity, forecast f: WeatherForecast, updatedAt: Date) -> [UInt8] {
        var w = Writer()
        let today = 1
        w.one(8, 0)
        w.one(6, 0)  // Celsius
        w.one(9, 0)
        w.one(10, 1)
        w.one(7, 1)
        w.one(11, 1) // uma cidade
        w.one(12, 0)
        w.one(18, 1)
        w.text(13, city.name)
        w.text(14, city.admin1 ?? "")
        w.text(15, city.country ?? "")
        w.one(16, icon(f.current.weather_code))
        w.time(19, Int(updatedAt.timeIntervalSince1970))
        w.word(20, f.current.temperature_2m)
        w.word(21, value(f.daily.temperature_2m_max, today))
        w.word(22, value(f.daily.temperature_2m_min, today))
        w.word(23, f.current.apparent_temperature)
        w.word(24, value(f.daily.temperature_2m_max, 0))
        w.word(25, value(f.daily.temperature_2m_min, 0))
        w.time(26, value(f.daily.sunrise, today))
        w.time(27, value(f.daily.sunset, today))
        w.text(28, city.timezone ?? "")
        w.one(17, f.current.is_day == 1 ? 1 : 0)

        let hours = f.hourly.time.indices.filter { f.hourly.time[$0] >= f.current.time - 3600 }.prefix(24)
        w.one(29, hours.count)
        for (n, i) in hours.enumerated() {
            w.one(30, n)
            w.one(34, value(f.hourly.is_day, i) == 1 ? 1 : 0)
            w.time(31, f.hourly.time[i])
            w.one(32, icon(value(f.hourly.weather_code, i)))
            w.word(33, value(f.hourly.temperature_2m, i))
            w.one(35, Int(min(max(value(f.hourly.precipitation_probability, i), 0), 100)))
        }

        let days = f.daily.time.indices.dropFirst().prefix(6)
        w.one(36, days.count)
        for (n, i) in days.enumerated() {
            let code = icon(value(f.daily.weather_code, i))
            w.one(37, n)
            w.time(38, f.daily.time[i])
            w.one(39, code)
            w.one(40, code)
            w.one(41, code)
            w.word(42, value(f.daily.temperature_2m_max, i))
            w.word(43, value(f.daily.temperature_2m_min, i))
        }
        for id in UInt8(44)...49 { w.word(id, 0) } // qualidade do ar, sem dados
        let uv = value(f.daily.uv_index_max, today)
        w.word(50, uv)
        w.text(51, uvLabel(uv))
        w.word(52, f.current.wind_speed_10m)
        w.text(53, "")
        w.word(54, f.current.relative_humidity_2m)
        return [0xc1, UInt8(w.count >> 8), UInt8(w.count & 0xff)] + w.bytes
    }

    /// Código do tempo (WMO) para o ícone da Samsung.
    static func icon(_ wmo: Int) -> Int {
        switch wmo {
        case 0: return 0
        case 1, 2: return 1
        case 45, 48: return 3
        case 51, 53, 55, 56, 57, 61, 63, 80, 81: return 5
        case 65, 82: return 21
        case 66, 67: return 16
        case 71, 73, 75, 77, 85, 86: return 13
        case 95, 96, 99: return 8
        default: return 2
        }
    }

    static func uvLabel(_ index: Double) -> String {
        if index < 3 { return "Baixo" }
        if index < 6 { return "Moderado" }
        if index < 8 { return "Alto" }
        return index < 11 ? "Muito alto" : "Extremo"
    }

    private static func value(_ list: [Double?], _ i: Int) -> Double { list.indices.contains(i) ? list[i] ?? 0 : 0 }
    private static func value(_ list: [Int?], _ i: Int) -> Int { list.indices.contains(i) ? list[i] ?? 0 : 0 }

    private struct Writer {
        var bytes: [UInt8] = []
        var count = 0

        mutating func one(_ id: UInt8, _ v: Int) {
            bytes += [id, UInt8(truncatingIfNeeded: v)]
            count += 1
        }

        /// Medidas vão com o byte menor na frente; horários, ao contrário.
        mutating func word(_ id: UInt8, _ v: Double) {
            bytes.append(id)
            bytes += LE.u16(Int(v.rounded()) & 0xffff)
            count += 1
        }

        mutating func time(_ id: UInt8, _ seconds: Int) {
            bytes.append(id)
            bytes += LE.u32(UInt32(truncatingIfNeeded: seconds)).reversed()
            count += 1
        }

        mutating func text(_ id: UInt8, _ s: String) {
            let encoded = utf8Prefix(s, maxBytes: 40)
            bytes += [id, UInt8(encoded.count)]
            bytes += encoded
            count += 1
        }
    }
}
