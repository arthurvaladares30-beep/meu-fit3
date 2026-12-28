// Meu Fit3 – app de iPhone para a Galaxy Fit3.
// SPDX-License-Identifier: GPL-3.0-only
import AppIntents
import BackgroundTasks
import CryptoKit
import EventKit
import Fit3Kit
import SwiftUI

/// Mantém o app Calendário da pulseira igual ao do iPhone, que também recebe os eventos do Google Agenda.
@MainActor
final class AgendaSync: ObservableObject {
    static let shared = AgendaSync()
    /// O mesmo nome está em BGTaskSchedulerPermittedIdentifiers, no project.yml.
    nonisolated static let refreshTask = "meufit3.agenda"

    @Published private(set) var allowed = EKEventStore.authorizationStatus(for: .event) == .fullAccess
    @Published private(set) var lastSent: Date?
    @Published private(set) var lastCount = 0
    @Published private(set) var waiting = false

    private let store = EKEventStore()
    private let band = BandManager.shared
    private let defaults = UserDefaults.standard
    private var pending: Task<Void, Never>?
    private var attempt = 0
    private let background = BackgroundTime()
    private var lastCheck = Date.distantPast

    private init() {
        lastSent = defaults.object(forKey: "agenda.lastSent") as? Date
        lastCount = defaults.integer(forKey: "agenda.lastCount")
    }

    func start() {
        band.listeners[SapService.calendar] = { message in
            MainActor.assumeIsolated { AgendaSync.shared.handle(message) }
        }
        band.readyActions.append { MainActor.assumeIsolated { AgendaSync.shared.announce() } }
        band.activityActions.append { MainActor.assumeIsolated { AgendaSync.shared.checkNowAndThen() } }
        NotificationCenter.default.addObserver(forName: .EKEventStoreChanged, object: store, queue: .main) { _ in
            MainActor.assumeIsolated { AgendaSync.shared.announceSoon() }
        }
    }

    func refreshPermission() { allowed = EKEventStore.authorizationStatus(for: .event) == .fullAccess }

    func requestAccess() async {
        _ = try? await store.requestFullAccessToEvents()
        refreshPermission()
        if allowed { sync() }
    }

    /// Manda tudo de novo, mesmo sem mudança. Devolve `false` se não dá para mandar agora.
    @discardableResult
    func sync() -> Bool {
        refreshPermission()
        guard allowed, band.isReady else { return false }
        store.refreshSourcesIfNecessary()
        defaults.removeObject(forKey: "agenda.digest")
        waiting = true
        attempt += 1
        let current = attempt
        reply(BandCalendar.changed)
        Task {
            try? await Task.sleep(for: .seconds(15))
            if attempt == current { waiting = false }
        }
        return true
    }

    /// Várias mudanças costumam chegar juntas.
    private func announceSoon() {
        pending?.cancel()
        pending = Task {
            try? await Task.sleep(for: .seconds(2))
            if !Task.isCancelled { announce() }
        }
    }

    private func announce() {
        refreshPermission()
        if allowed { reply(BandCalendar.changed) }
    }

    private func reply(_ message: [UInt8]) { band.send(to: SapService.calendar, message) }

    // MARK: Conferir sozinho

    /// Só chama a pulseira se a agenda mudou desde o último envio.
    func checkForChanges() {
        guard band.isReady else { return }
        lastCheck = Date()
        refreshPermission()
        guard allowed else { return }
        // Pede ao iPhone para buscar no Google. O que chegar depois avisa por EKEventStoreChanged.
        store.refreshSourcesIfNecessary()
        if digest(of: week()) != defaults.string(forKey: "agenda.digest") { reply(BandCalendar.changed) }
    }

    /// Cada sinal da pulseira acorda o app por alguns segundos, mesmo em segundo plano.
    private func checkNowAndThen() {
        guard Date().timeIntervalSince(lastCheck) > 15 * 60, band.isReady else { return }
        background.extend()
        checkForChanges()
    }

    /// Pede ao iPhone para abrir o app em segundo plano de vez em quando. Quem escolhe a hora é o iOS.
    func scheduleRefresh() {
        guard allowed else { return }
        let request = BGAppRefreshTaskRequest(identifier: Self.refreshTask)
        request.earliestBeginDate = Date().addingTimeInterval(30 * 60)
        try? BGTaskScheduler.shared.submit(request)
    }

    /// O iOS dá cerca de 30 segundos.
    func refreshInBackground() async {
        scheduleRefresh()
        for _ in 0..<12 where !band.isReady { try? await Task.sleep(for: .seconds(1)) }
        guard band.isReady else { return }
        checkForChanges()
        try? await Task.sleep(for: .seconds(8)) // tempo de o iPhone buscar e a pulseira receber
    }

    // MARK: Pedidos da pulseira

    private func handle(_ message: [UInt8]) {
        guard let request = BandCalendar.request(message) else { return }
        refreshPermission()
        switch request {
        case .settings:
            reply(BandCalendar.settings(firstWeekday: Calendar.current.firstWeekday))
        case .holidays:
            reply(BandCalendar.noHolidays)
        case .next, .upcoming:
            reply(BandCalendar.noData)
        case .week(let lastSync, let detailed) where allowed:
            sendWeek(lastSync: lastSync, detailed: detailed)
        case .detail(let id, let start) where allowed:
            let found = week().first { $0.id == id && Int64($0.start.timeIntervalSince1970) == start / 1000 }
            if let found { reply(BandCalendar.detail(found)) }
        default:
            break
        }
    }

    private func sendWeek(lastSync: Int64, detailed: Bool) {
        let events = week()
        let now = Int64(Date().timeIntervalSince1970 * 1000)
        var updatedAt = Int64(defaults.double(forKey: "agenda.updatedAt"))
        let digest = self.digest(of: events)
        if digest != defaults.string(forKey: "agenda.digest") || updatedAt == 0 {
            updatedAt = now
            defaults.set(digest, forKey: "agenda.digest")
            defaults.set(Double(updatedAt), forKey: "agenda.updatedAt")
        }
        waiting = false
        // A pulseira já tem esta versão. Uma data no futuro não vale.
        if lastSync <= now, lastSync >= updatedAt { return }
        let sequence = UInt8(truncatingIfNeeded: defaults.integer(forKey: "agenda.sequence") + 1)
        defaults.set(Int(sequence), forKey: "agenda.sequence")
        for packet in BandCalendar.week(events, detailed: detailed, sequence: sequence, updatedAt: updatedAt) {
            reply(packet)
        }
        lastSent = Date()
        lastCount = events.count
        defaults.set(lastSent, forKey: "agenda.lastSent")
        defaults.set(lastCount, forKey: "agenda.lastCount")
    }

    /// O dia entra na conta porque "começa hoje" e "termina hoje" mudam à meia-noite.
    private func digest(of events: [BandEvent]) -> String {
        let content = BandCalendar.week(events, detailed: true, sequence: 0, updatedAt: 0).flatMap { $0 }
        let day = Calendar.current.startOfDay(for: Date()).timeIntervalSince1970
        return SHA256.hash(data: Data(content) + Data("\(day)".utf8)).map { String(format: "%02x", $0) }.joined()
    }

    // MARK: Calendário do iPhone

    /// De ontem até daqui a 7 dias, como o app oficial: dia todo primeiro, depois por horário.
    /// Hoje e amanhã em texto, para o Claude. Nada se o Calendário não foi liberado.
    func nextTwoDays(_ now: Date) -> String? {
        refreshPermission()
        guard allowed else { return nil }
        let end = Calendar.current.startOfDay(for: now).addingTimeInterval(2 * 86_400)
        let events = store.events(matching: store.predicateForEvents(withStart: now, end: end, calendars: nil))
            .filter { $0.status != .canceled }
            .sorted { ($0.startDate ?? now) < ($1.startDate ?? now) }
        return WristPrompt.agenda(events.map { (title: $0.title ?? "", start: $0.startDate ?? now, end: $0.endDate ?? now, allDay: $0.isAllDay) }, now: now)
    }

    private func week() -> [BandEvent] {
        let today = Calendar.current.startOfDay(for: Date())
        return events(from: today.addingTimeInterval(-86_400), to: today.addingTimeInterval(7 * 86_400))
            .sorted { ($0.isAllDay ? 0 : 1, $0.start, $0.title) < ($1.isAllDay ? 0 : 1, $1.start, $1.title) }
    }

    private func events(from start: Date, to end: Date) -> [BandEvent] {
        store.events(matching: store.predicateForEvents(withStart: start, end: end, calendars: nil))
            .filter { $0.status != .canceled }
            .map(Self.convert)
    }

    private static func convert(_ e: EKEvent) -> BandEvent {
        var start = e.startDate ?? Date()
        var end = e.endDate ?? start
        if e.isAllDay {
            // No iPhone, dia todo vai da meia-noite local às 23:59 do último dia.
            start = utcMidnight(start)
            end = max(utcMidnight(end), start).addingTimeInterval(86_400)
        }
        let declined = e.attendees?.first { $0.isCurrentUser }?.participantStatus == .declined
        let reminders = (e.alarms ?? []).filter { $0.absoluteDate == nil && $0.relativeOffset <= 0 }
            .map { Int32(-$0.relativeOffset / 60) }
        return BandEvent(id: identifier(e.calendarItemIdentifier), title: e.title ?? "", start: start, end: end,
                         isAllDay: e.isAllDay, timeZone: e.isAllDay ? TimeZone(secondsFromGMT: 0)! : e.timeZone ?? .current,
                         color: argb(e.calendar?.cgColor), isDeclined: declined, notes: e.notes ?? "",
                         location: e.location ?? "", calendarName: e.calendar?.title ?? "", reminders: reminders)
    }

    private static func utcMidnight(_ date: Date) -> Date {
        var utc = Calendar(identifier: .gregorian)
        utc.timeZone = TimeZone(secondsFromGMT: 0)!
        let day = Calendar(identifier: .gregorian).dateComponents([.year, .month, .day], from: date)
        return utc.date(from: day) ?? date
    }

    /// A pulseira quer um número; o iPhone usa texto. FNV-1a, sempre o mesmo para o mesmo evento.
    private static func identifier(_ text: String) -> Int64 {
        let hash = text.utf8.reduce(UInt32(2_166_136_261)) { ($0 ^ UInt32($1)) &* 16_777_619 }
        return Int64(max(1, hash & 0x7fff_ffff))
    }

    private static func argb(_ color: CGColor?) -> UInt32 {
        guard let color else { return 0 }
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0
        guard UIColor(cgColor: color).getRed(&r, green: &g, blue: &b, alpha: nil) else { return 0 }
        func byte(_ v: CGFloat) -> UInt32 { UInt32(min(max(v, 0), 1) * 255) }
        let rgb: UInt32 = (byte(r) << 16) | (byte(g) << 8) | byte(b)
        return 0xff00_0000 | rgb
    }
}

/// Para o app Atalhos, por exemplo todo dia de manhã.
struct SyncAgendaIntent: AppIntent {
    static var title: LocalizedStringResource = "Atualizar agenda do Fit3"
    static var description = IntentDescription("Manda os eventos do Calendário do iPhone para o app Calendário da pulseira.")
    static var openAppWhenRun = false

    @MainActor
    func perform() async throws -> some IntentResult & ReturnsValue<String> {
        guard AgendaSync.shared.sync() else {
            return .result(value: "Confira se a pulseira está conectada e se o Meu Fit3 pode ler o Calendário")
        }
        try? await Task.sleep(for: .seconds(4)) // tempo de a pulseira pedir e receber a semana
        return .result(value: AgendaSync.shared.waiting ? "A pulseira ainda não respondeu" : "Agenda atualizada")
    }
}

struct AgendaView: View {
    @EnvironmentObject private var band: BandManager
    @ObservedObject private var agenda = AgendaSync.shared
    @State private var asked = false

    var body: some View {
        List {
            Section {
                GuideStep(1, "Em Ajustes > Apps > Calendário > Contas do Calendário, adicione a sua conta do Google")
                GuideStep(2, "Nessa conta, deixe Calendários ligado")
                GuideStep(3, "Abra o app Calendário e confira se os eventos aparecem")
            } header: {
                Text("Trazer o Google Agenda")
            } footer: {
                Text("Vêm só os eventos. As tarefas do Google não passam para o Calendário do iPhone. Para elas, use a automação do app Google Agenda, em Avisos.")
            }
            Section {
                if agenda.allowed {
                    Button { agenda.sync() } label: {
                        HStack {
                            Text("Atualizar agora")
                            Spacer()
                            if agenda.waiting { ProgressView() }
                        }
                    }
                    .disabled(!band.isReady || agenda.waiting)
                    if let date = agenda.lastSent {
                        Text("\(agenda.lastCount) eventos enviados em \(date.formatted(date: .abbreviated, time: .shortened))")
                            .font(.footnote).foregroundStyle(.secondary)
                    }
                } else if asked {
                    ProblemRow(text: "Libere em Ajustes > Apps > Meu Fit3 > Calendários, com acesso total")
                } else {
                    Button("Liberar o Calendário") {
                        Task {
                            await agenda.requestAccess()
                            asked = true
                        }
                    }
                }
            } header: {
                Text("Mandar para a pulseira")
            } footer: {
                Text("Os eventos dos próximos 7 dias vão para o app Calendário da pulseira. O app confere mudanças sozinho de tempos em tempos, também em segundo plano. Para mandar na hora, toque em Atualizar agora. Esta parte é nova e ainda está em teste.")
            }
        }
        .textCase(nil)
        .navigationTitle("Agenda")
        .navigationBarTitleDisplayMode(.inline)
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.didBecomeActiveNotification)) { _ in
            agenda.refreshPermission()
        }
    }
}
