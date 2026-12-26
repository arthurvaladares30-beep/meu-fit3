// Meu Fit3 – app de iPhone para a Galaxy Fit3.
// SPDX-License-Identifier: GPL-3.0-only
//
// Agenda (serviço 8). O formato foi estudado no plugin oficial, para o iPhone poder falar com a pulseira.
// O iPhone manda 07 ("mudou"); a pulseira pede a semana com 0e (com detalhes) ou 07 (sem), informando a
// última sincronização; o iPhone responde com d0 ou c8 em um ou mais pacotes.
import Foundation

public struct BandEvent: Equatable {
    public var id: Int64
    public var title: String
    /// Eventos de dia todo começam e terminam à meia-noite UTC, com o fim no dia seguinte ao último.
    public var start: Date
    public var end: Date
    public var isAllDay: Bool
    public var timeZone: TimeZone
    /// ARGB. Zero é "sem cor".
    public var color: UInt32
    public var isDeclined: Bool
    public var notes: String
    public var location: String
    public var calendarName: String
    /// Minutos antes do começo.
    public var reminders: [Int32]

    public init(id: Int64, title: String, start: Date, end: Date, isAllDay: Bool = false,
                timeZone: TimeZone = .current, color: UInt32 = 0, isDeclined: Bool = false, notes: String = "",
                location: String = "", calendarName: String = "", reminders: [Int32] = []) {
        self.id = id
        self.title = title
        self.start = start
        self.end = end
        self.isAllDay = isAllDay
        self.timeZone = timeZone
        self.color = color
        self.isDeclined = isDeclined
        self.notes = notes
        self.location = location
        self.calendarName = calendarName
        self.reminders = reminders
    }
}

public enum BandCalendar {
    public enum Request: Equatable {
        case next, upcoming, settings, holidays
        /// `lastSync` em milissegundos; zero quando a pulseira nunca recebeu a agenda.
        case week(lastSync: Int64, detailed: Bool)
        case detail(id: Int64, start: Int64)
    }

    /// Avisa que a agenda mudou. A pulseira responde pedindo a semana.
    public static let changed: [UInt8] = [0x07]
    static let maxMessage = 980
    static let maxText = 100
    static let maxEvents = 70

    public static func request(_ m: [UInt8]) -> Request? {
        guard let first = m.first, first & 0x40 == 0 else { return nil }
        func long(_ offset: Int) -> Int64? {
            guard offset + 8 <= m.count else { return nil }
            var value: UInt64 = 0
            for byte in m[offset..<(offset + 8)].reversed() { value = value << 8 | UInt64(byte) }
            return Int64(bitPattern: value)
        }
        /// A pulseira manda alguns tempos em segundos.
        func millis(_ v: Int64) -> Int64 { v > 0 && v < 1_000_000_000_000 ? v * 1000 : v }
        switch first & 0x3f {
        case 0: return .next
        case 1: return .upcoming
        case 7, 14: return .week(lastSync: millis(long(2) ?? 0), detailed: first & 0x3f == 14)
        case 9:
            guard let id = long(2), let start = long(11) else { return nil }
            return .detail(id: id, start: millis(start))
        case 12: return .settings
        case 13: return .holidays
        default: return nil
        }
    }

    // MARK: Respostas

    /// A semana inteira, dividida em pacotes que a pulseira aceita.
    public static func week(_ events: [BandEvent], detailed: Bool, sequence: UInt8, updatedAt: Int64,
                            timeZone: TimeZone = .current, now: Date = Date()) -> [[UInt8]] {
        var packets: [[BandEvent]] = [[]]
        var size = 30
        for event in events.prefix(maxEvents) {
            let extra = entry(event, index: 0, detailed: detailed, timeZone: timeZone, now: now).count + 4
            if size + extra > maxMessage, !packets[packets.count - 1].isEmpty {
                if packets.count == (detailed ? 16 : 11) { break }
                packets.append([])
                size = 30
            }
            packets[packets.count - 1].append(event)
            size += extra
        }
        return packets.enumerated().map { index, list in
            var out: [UInt8] = [detailed ? 0xd0 : 0xc8, 6, 33, sequence, 34, UInt8(packets.count), 35, UInt8(index),
                                16, UInt8(list.count)]
            out += zoneField(timeZone, at: now)
            out += [17] + LE.i64(updatedAt)
            for (i, event) in list.enumerated() {
                out += entry(event, index: i, detailed: detailed, timeZone: timeZone, now: now)
            }
            return out
        }
    }

    public static func detail(_ event: BandEvent, timeZone: TimeZone = .current, now: Date = Date()) -> [UInt8] {
        var out: [UInt8] = [0xc9, 16]
        out += identifier(event)
        out += info(event, timeZone: timeZone, now: now)
        out += status(event)
        out += details(event)
        return out
    }

    /// O próximo compromisso, para a tela inicial da agenda.
    public static func next(_ events: [BandEvent], timeZone: TimeZone = .current, now: Date = Date()) -> [UInt8] {
        guard let first = events.first else { return [0x43] }
        var out: [UInt8] = [0xc0, 9, 0]
        out += LE.u16(events.count)
        out += zoneField(timeZone, at: now)
        out += info(first, timeZone: timeZone, now: now)
        return out
    }

    public static func upcoming(_ events: [BandEvent], timeZone: TimeZone = .current, now: Date = Date()) -> [UInt8] {
        guard !events.isEmpty else { return [0x43] }
        var entries: [[UInt8]] = []
        var size = 11
        for event in events.prefix(10) {
            var bytes: [UInt8] = [1, UInt8(entries.count)]
            bytes += info(event, timeZone: timeZone, now: now)
            bytes += status(event)
            if size + bytes.count > maxMessage { break }
            size += bytes.count
            entries.append(bytes)
        }
        var out: [UInt8] = [0xc1, 3, 0]
        out += LE.u16(events.count)
        out += zoneField(timeZone, at: now)
        out += [16, UInt8(entries.count)]
        for bytes in entries { out += bytes }
        return out
    }

    /// `firstWeekday`: 1 é domingo, 2 é segunda.
    public static func settings(firstWeekday: Int, timeZone: TimeZone = .current, now: Date = Date()) -> [UInt8] {
        var out: [UInt8] = [0x4c, 39, UInt8(firstWeekday)]
        out += zoneField(timeZone, at: now)
        out += text(40, name(of: timeZone, at: now))
        return out
    }

    public static let noHolidays: [UInt8] = [0xcd, 36, 0, 0, 0, 0]

    // MARK: Campos

    private static func entry(_ e: BandEvent, index: Int, detailed: Bool, timeZone: TimeZone, now: Date) -> [UInt8] {
        var out: [UInt8] = [1, UInt8(index)]
        out += identifier(e)
        out += info(e, timeZone: timeZone, now: now)
        out += status(e)
        if detailed { out += details(e) }
        return out
    }

    private static func identifier(_ e: BandEvent) -> [UInt8] { [18] + LE.i64(e.id) }

    private static func info(_ e: BandEvent, timeZone: TimeZone, now: Date) -> [UInt8] {
        var out: [UInt8] = [2, e.color == 0 ? 0 : 1, 3]
        out += LE.u32(e.color)
        out += text(4, e.title)
        out += [5, kind(e, timeZone: timeZone, now: now)]
        out += [6] + LE.i64(Int64(e.start.timeIntervalSince1970))
        out += [7] + offset(e.timeZone, at: e.start)
        out += [8] + LE.i64(Int64(e.end.timeIntervalSince1970))
        return out
    }

    /// 0 no mesmo dia, 1 dia todo, 2 começa hoje, 3 termina hoje, 4 outro período de vários dias.
    private static func kind(_ e: BandEvent, timeZone: TimeZone, now: Date) -> UInt8 {
        if e.isAllDay { return 1 }
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        if calendar.isDate(e.start, inSameDayAs: e.end) { return 0 }
        if calendar.isDate(e.start, inSameDayAs: now) { return 2 }
        return calendar.isDate(e.end, inSameDayAs: now) ? 3 : 4
    }

    private static func status(_ e: BandEvent) -> [UInt8] { [14, e.isDeclined ? 1 : 0] }

    private static func details(_ e: BandEvent) -> [UInt8] {
        var out = text(19, e.notes)
        out += text(20, e.location)
        out += text(21, name(of: e.timeZone, at: e.start))
        out += text(22, e.calendarName)
        let reminders = e.reminders.prefix(5)
        // Sem lembretes, a contagem e a lista vão só com o número do campo, como no app oficial.
        guard !reminders.isEmpty else { return out + [23, 0, 24, 25] }
        out += [23, 1, 24, UInt8(reminders.count), 25]
        for minutes in reminders { out += LE.i32(minutes) }
        return out
    }

    private static func text(_ id: UInt8, _ value: String) -> [UInt8] {
        let bytes = utf8Prefix(value, maxBytes: maxText)
        return [id, UInt8(bytes.count)] + bytes
    }

    private static func zoneField(_ zone: TimeZone, at date: Date) -> [UInt8] { [9] + offset(zone, at: date) }

    private static func offset(_ zone: TimeZone, at date: Date) -> [UInt8] {
        let seconds = zone.secondsFromGMT(for: date)
        return [seconds < 0 ? 1 : 0] + LE.u16(abs(seconds))
    }

    private static func name(of zone: TimeZone, at date: Date) -> String {
        zone.localizedName(for: zone.isDaylightSavingTime(for: date) ? .daylightSaving : .standard,
                           locale: Locale(identifier: "pt_BR")) ?? zone.identifier
    }
}
