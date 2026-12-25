// Meu Fit3 – app de iPhone para a Galaxy Fit3.
// SPDX-License-Identifier: GPL-3.0-only
//
// Agente de música (serviço 9). Mensagens portadas de Vinizera-ai/samsung-app-for-ios e de
// Fit3MediaCodec.kt em yuriyurin/Fit3-App (os dois GPL-3.0).
import Foundation

public enum BandMedia {
    /// Pedidos da pulseira para o celular.
    public enum Request: Int {
        case mediaChanged = 1, metadata = 2, playbackState = 3, remoteControl = 4, capability = 5
        case volumeInfo = 6, volumeControl = 7, appInfo = 8, queue = 9, skipToItem = 16
    }

    public enum Playback: UInt8 { case stopped = 1, paused = 2, playing = 3 }
    public enum RemoteAction: UInt8 { case stop = 1, playPause = 2, previous = 3, next = 4 }
    public enum VolumeAction: UInt8 { case set = 1, up = 2, down = 3, muteOn = 4, muteOff = 5 }

    public struct Remote: Equatable {
        public let action: RemoteAction
        /// Um toque gera "solto" e "pressionado": só aja no pressionado.
        public let pressed: Bool
    }

    public struct Volume: Equatable {
        public let action: VolumeAction
        public let value: Int?
    }

    // MARK: Leitura

    public static func request(_ m: [UInt8]) -> Request? {
        guard let h = SAHeader(m), h.type == SAHeader.request else { return nil }
        return Request(rawValue: h.id)
    }

    public static func parseRemote(_ m: [UInt8]) -> Remote? {
        guard request(m) == .remoteControl else { return nil }
        var action: RemoteAction?
        var key: UInt8 = 2
        var i = 1
        while i + 1 < m.count {
            if m[i] == 1 { action = RemoteAction(rawValue: m[i + 1]) }
            if m[i] == 2 { key = m[i + 1] }
            i += 2
        }
        return action.map { Remote(action: $0, pressed: key == 2) }
    }

    public static func parseVolume(_ m: [UInt8]) -> Volume? {
        guard request(m) == .volumeControl, m.count >= 3, m[1] == 1,
              let action = VolumeAction(rawValue: m[2]) else { return nil }
        var value: Int?
        var i = 3
        while i + 1 < m.count {
            if m[i] == 2 { // valor opcional: int32, ou 1 byte em pacotes curtos
                value = LE.readI32(m, i + 1).map(Int.init) ?? Int(m[i + 1])
                break
            }
            i += 2
        }
        return Volume(action: action, value: value)
    }

    /// Tela de música da pulseira: 0 fechada, 1 visível, 2 sempre ligada.
    public static func screenState(_ m: [UInt8]) -> UInt8? {
        guard request(m) == .mediaChanged, m.count >= 3, m[1] == 1, m[2] <= 2 else { return nil }
        return m[2]
    }

    public static func requestedAppId(_ m: [UInt8]) -> String? {
        guard let h = SAHeader(m), h.type == SAHeader.request else { return nil }
        let offset = h.format == SAHeader.variable ? 2 : 1
        guard m.count >= offset + 2, m[offset] == 1 else { return nil }
        let end = offset + 2 + Int(m[offset + 1])
        guard end <= m.count else { return nil }
        return String(decoding: m[(offset + 2)..<end], as: UTF8.self)
    }

    // MARK: Respostas

    // As respostas "fixas" deste agente também levam o número de parâmetros.
    private static func fixed(_ id: Int, _ params: [[UInt8]]) -> [UInt8] {
        [SAHeader.byte(format: SAHeader.fixed, type: SAHeader.response, id: id), UInt8(params.count)] + params.flatMap { $0 }
    }

    private static func variable(_ id: Int, _ params: [[UInt8]]) -> [UInt8] {
        [SAHeader.byte(format: SAHeader.variable, type: SAHeader.response, id: id), UInt8(params.count)] + params.flatMap { $0 }
    }

    public static func capability(maxVolume: Int, warningVolume: Int) -> [UInt8] {
        fixed(20, [SAParam.int(1, Int32(maxVolume)), SAParam.int(2, Int32(warningVolume))])
    }

    public static func volumeInfo(_ volume: Int, headset: Bool) -> [UInt8] {
        fixed(21, [SAParam.int(1, Int32(volume)), SAParam.byte(2, headset ? 2 : 1)])
    }

    public static func mediaChanged(screenState: UInt8) -> [UInt8] {
        fixed(23, [SAParam.byte(1, Int(screenState))])
    }

    /// Anuncia o player ativo ("" = nenhum). Vem antes da faixa, senão a pulseira a ignora.
    public static func appCount(appId: String) -> [UInt8] {
        variable(24, [SAParam.byte(1, appId.isEmpty ? 0 : 1), SAParam.string(2, appId)])
    }

    public static func metadata(title: String, artist: String, durationMs: Int64, appId: String) -> [UInt8] {
        variable(17, [
            SAParam.long(1, durationMs),
            SAParam.string(2, title, maxBytes: 100),
            SAParam.string(3, artist, maxBytes: 100),
            SAParam.string(4, ""), // capa: só vai por Bluetooth clássico, que o iOS não libera para apps
            SAParam.string(5, appId),
        ])
    }

    public static func playbackState(_ state: Playback, positionMs: Int64, appId: String) -> [UInt8] {
        variable(18, [
            SAParam.byte(1, Int(state.rawValue)),
            SAParam.long(2, positionMs),
            SAParam.long(4, -1),
            SAParam.string(3, appId),
        ])
    }

    public static func appInfo(appId: String, title: String) -> [UInt8] {
        variable(22, [SAParam.string(1, appId), SAParam.string(2, title, maxBytes: 100), SAParam.string(3, "")])
    }

    public static func emptyQueue(appId: String, title: String) -> [UInt8] {
        variable(25, [SAParam.string(1, appId), SAParam.string(2, title, maxBytes: 100),
                      SAParam.int(3, 0), SAParam.string(4, "")])
    }
}
