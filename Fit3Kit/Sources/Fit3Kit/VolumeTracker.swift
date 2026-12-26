// Meu Fit3 – app de iPhone para a Galaxy Fit3.
// SPDX-License-Identifier: GPL-3.0-only
import Foundation

/// Decide o próximo volume a partir do botão tocado na pulseira.
///
/// O iPhone leva um instante para contar o volume novo. Em toques seguidos vale o último pedido,
/// senão o segundo toque repetiria o primeiro.
public struct VolumeTracker {
    public let steps: Int
    private var wanted: Int?
    private var wantedAt = Date.distantPast
    private var beforeMute: Int?

    public init(steps: Int) { self.steps = steps }

    /// nil = pedido sem sentido: não mexer no volume.
    public mutating func target(for command: BandMedia.Volume, reading: Int, at now: Date = Date()) -> Int? {
        var current = reading
        if let wanted, now.timeIntervalSince(wantedAt) < 2 { current = wanted }
        let target: Int
        switch command.action {
        case .up: target = min(current + 1, steps)
        case .down: target = max(current - 1, 0)
        case .set:
            guard let value = command.value, (0...steps).contains(value) else { return nil }
            target = value
        case .muteOn:
            if current > 0 { beforeMute = current }
            target = 0
        case .muteOff:
            target = current > 0 ? current : beforeMute ?? max(1, steps / 4)
        }
        wanted = target
        wantedAt = now
        return target
    }

    /// O iPhone respondeu (ou desistimos): o próximo toque parte do volume de verdade.
    public mutating func settle() { wanted = nil }
}
