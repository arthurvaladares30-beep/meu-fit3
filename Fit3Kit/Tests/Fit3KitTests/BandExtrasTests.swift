// SPDX-License-Identifier: GPL-3.0-only
// A lista de mostradores vem dos testes de yuriyurin/Fit3-App, tirada de uma pulseira real.
import XCTest
@testable import Fit3Kit

final class BandExtrasTests: XCTestCase {
    private let entry = "18080450050130060e77665f6e616d652d303030383000080209000a020b010c00"

    func testFaceList() throws {
        let message = try XCTUnwrap([UInt8](hex: "c00050010a02010301" + entry))
        let faces = try XCTUnwrap(BandFaces.parseList(message))
        XCTAssertEqual(faces, [BandFace(number: 80, wireId: 80, style: 2, isCurrent: true)])
        XCTAssertTrue(faces[0].isSelectable)
        XCTAssertEqual(BandFaces.select(faces[0]).hex, "0304501d02")
        XCTAssertNil(BandFaces.parseList(message + [0]))
        XCTAssertNil(BandFaces.parseList(Array(message.dropLast())))
        XCTAssertNil(BandFaces.parseList([]))
    }

    func testFaceSelectionReply() {
        XCTAssertTrue(BandFaces.isSelectionReply([0x43, 4, 22, 0x1d, 3]))
        XCTAssertFalse(BandFaces.isSelectionReply([0x42, 4, 22, 0x1d, 3]))
    }

    func testFindPhone() {
        XCTAssertEqual(FindPhone.request([0x00]), .start)
        XCTAssertEqual(FindPhone.request([0x01]), .stop)
        XCTAssertNil(FindPhone.request([0x42, 0, 0]))
        XCTAssertEqual(FindPhone.reply(to: .start, ok: true).hex, "4000000300000000")
        XCTAssertEqual(FindPhone.reply(to: .stop, ok: false).hex, "4100010300000000")
    }

    func testFindBand() {
        XCTAssertEqual(FindBand.start.hex, "0301b40200")
        XCTAssertEqual(FindBand.stop.hex, "040300")
        XCTAssertTrue(FindBand.isStopped([0x04, 3, 1]))
        XCTAssertTrue(FindBand.isStopped([0x44, 0, 0]))
        XCTAssertFalse(FindBand.isStopped([0x43, 0, 0]))
        XCTAssertFalse(FindBand.isStopped([]))
    }

    func testNearbyCityHidesTheExactPlace() {
        let here = WeatherCity.nearby(latitude: -23.561414, longitude: -46.655881, name: "São Paulo", admin1: "SP",
                                      country: "Brasil", timezone: "America/Sao_Paulo")
        XCTAssertEqual(here.latitude, -23.56)
        XCTAssertEqual(here.longitude, -46.66)
        XCTAssertEqual(here.label, "São Paulo, SP, Brasil")
        XCTAssertEqual(WeatherCity.nearby(latitude: 0, longitude: 0, name: nil, admin1: nil, country: nil, timezone: nil).name,
                       "Perto de você")
        var other = here
        other.latitude += 0.02
        XCTAssertTrue(here.isClose(to: other))
        other.longitude += 0.5
        XCTAssertFalse(here.isClose(to: other))
    }

    func testWeatherPacket() throws {
        let start = 1_700_000_000
        let hours = (0..<48).map { start - 86_400 + $0 * 3600 }
        let days = (0..<8).map { start + ($0 - 1) * 86_400 }
        let forecast = WeatherForecast(
            current: .init(time: start, temperature_2m: -3, relative_humidity_2m: 80, apparent_temperature: -7,
                           is_day: 0, weather_code: 71, wind_speed_10m: 12),
            hourly: .init(time: hours, temperature_2m: hours.map { _ in 21.4 },
                          precipitation_probability: hours.map { _ in nil }, weather_code: hours.map { _ in 61 },
                          is_day: hours.map { _ in 1 }),
            daily: .init(time: days, temperature_2m_max: days.map { _ in 30 }, temperature_2m_min: days.map { _ in 18 },
                         weather_code: days.map { _ in 3 }, sunrise: days, sunset: days, uv_index_max: days.map { _ in 9 }))
        let city = WeatherCity(id: 1, name: "São Paulo", admin1: "São Paulo", country: "Brasil",
                               latitude: -23.5, longitude: -46.6, timezone: "America/Sao_Paulo")
        let bytes = BandWeather.packet(city: city, forecast: forecast, updatedAt: Date(timeIntervalSince1970: 1_700_000_000))
        XCTAssertEqual(bytes[0], 0xc1)
        // 23 campos gerais, 24 horas de 6, 6 dias de 7, os dois contadores e os 11 do fim.
        XCTAssertEqual(Int(bytes[1]) << 8 | Int(bytes[2]), 23 + 1 + 24 * 6 + 1 + 6 * 7 + 11)
        XCTAssertLessThanOrEqual(bytes.count, 980)
        XCTAssertTrue(bytes.hex.contains("136553f10014fdff")) // horário e -3 °C
        XCTAssertTrue(bytes.hex.contains([UInt8]("São Paulo".utf8).hex))
        let back = try JSONDecoder().decode(WeatherForecast.self, from: JSONEncoder().encode(forecast))
        XCTAssertEqual(back, forecast)
    }
}
