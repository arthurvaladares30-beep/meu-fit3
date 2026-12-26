import XCTest
@testable import Fit3Kit

final class WristPromptTests: XCTestCase {
    private let zone = TimeZone(identifier: "America/Sao_Paulo")!
    /// 26/12/2026, 12:00 em São Paulo.
    private let now = Date(timeIntervalSince1970: 1_798_297_200)

    func testPerguntaSimples() {
        let prompt = WristPrompt.build(question: "Conte uma curiosidade", now: now, timeZone: zone)
        XCTAssertTrue(prompt.contains("26 de dezembro de 2026, 12:00"), prompt)
        XCTAssertTrue(prompt.hasSuffix("Minha pergunta: Conte uma curiosidade"))
        XCTAssertFalse(prompt.contains("agenda"))
    }

    func testLevaAgendaTempoEConversa() {
        let prompt = WristPrompt.build(question: "Explique melhor", now: now, timeZone: zone, agenda: "nenhum evento",
                                       weather: "sol", previous: ("Oi", "Olá"))
        XCTAssertTrue(prompt.contains("Minha agenda de hoje e amanhã:\nnenhum evento"))
        XCTAssertTrue(prompt.contains("O tempo: sol"))
        XCTAssertTrue(prompt.contains("eu perguntei \"Oi\" e você respondeu \"Olá\""))
    }

    func testAgenda() {
        let hour = 3600.0
        let events = [(title: "Feriado", start: now.addingTimeInterval(-12 * hour), end: now.addingTimeInterval(12 * hour), allDay: true),
                      (title: "Dentista", start: now.addingTimeInterval(3 * hour), end: now.addingTimeInterval(4 * hour), allDay: false),
                      (title: "", start: now.addingTimeInterval(21 * hour), end: now.addingTimeInterval(22 * hour), allDay: false)]
        XCTAssertEqual(WristPrompt.agenda(events, now: now, timeZone: zone),
                       "- hoje, o dia todo: Feriado\n- hoje, 15:00 às 16:00: Dentista\n- amanhã, 09:00 às 10:00: Sem título")
        XCTAssertEqual(WristPrompt.agenda([], now: now, timeZone: zone), "nenhum evento")
    }
}
