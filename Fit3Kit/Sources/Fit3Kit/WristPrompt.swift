// Meu Fit3 – app de iPhone para a Galaxy Fit3.
// SPDX-License-Identifier: GPL-3.0-only
import Foundation

/// A pergunta escolhida na pulseira, com o que o Claude precisa saber para responder numa tela pequena.
public enum WristPrompt {
    public static func build(question: String, now: Date, timeZone: TimeZone = .current, agenda: String? = nil,
                             weather: String? = nil, previous: (question: String, answer: String)? = nil) -> String {
        let format = DateFormatter()
        format.locale = Locale(identifier: "pt_BR")
        format.timeZone = timeZone
        format.dateFormat = "EEEE, d 'de' MMMM 'de' yyyy, HH:mm"
        var lines = [
            "Responda em português do Brasil para uma pulseira de tela pequena: até 300 caracteres, direto, sem formatação, sem emoji e sem pergunta no fim.",
            "Agora é \(format.string(from: now)).",
        ]
        if let agenda { lines.append("Minha agenda de hoje e amanhã:\n\(agenda)") }
        if let weather { lines.append("O tempo: \(weather)") }
        if let previous { lines.append("Antes eu perguntei \"\(previous.question)\" e você respondeu \"\(previous.answer)\".") }
        lines.append("Minha pergunta: \(question)")
        return lines.joined(separator: "\n")
    }

    /// Uma linha por evento. Sem eventos, diz que está livre.
    public static func agenda(_ events: [(title: String, start: Date, end: Date, allDay: Bool)], now: Date,
                              timeZone: TimeZone = .current) -> String {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        let clock = DateFormatter()
        clock.locale = Locale(identifier: "pt_BR")
        clock.timeZone = timeZone
        clock.dateFormat = "HH:mm"
        let lines = events.prefix(20).map { event -> String in
            let day = calendar.isDate(event.start, inSameDayAs: now) || event.start < now ? "hoje" : "amanhã"
            let title = event.title.isEmpty ? "Sem título" : event.title
            return event.allDay ? "- \(day), o dia todo: \(title)"
                : "- \(day), \(clock.string(from: event.start)) às \(clock.string(from: event.end)): \(title)"
        }
        return lines.isEmpty ? "nenhum evento" : lines.joined(separator: "\n")
    }

    public static func weather(city: String, _ f: WeatherForecast, now: Date) -> String {
        func degrees(_ value: Double) -> String { "\(Int(value.rounded()))°" }
        var parts = ["em \(city), agora \(degrees(f.current.temperature_2m)) com sensação de \(degrees(f.current.apparent_temperature))"]
        let seconds = Int(now.timeIntervalSince1970)
        if let today = f.daily.time.lastIndex(where: { $0 <= seconds }),
           f.daily.temperature_2m_min.indices.contains(today), f.daily.temperature_2m_max.indices.contains(today),
           let low = f.daily.temperature_2m_min[today], let high = f.daily.temperature_2m_max[today] {
            parts.append("hoje de \(degrees(low)) a \(degrees(high))")
        }
        let rain = zip(f.hourly.time, f.hourly.precipitation_probability)
            .filter { $0.0 >= seconds && $0.0 < seconds + 12 * 3600 }.compactMap(\.1).max()
        if let rain { parts.append("chance de chuva de até \(Int(rain.rounded()))% nas próximas 12 horas") }
        return parts.joined(separator: ", ")
    }
}
