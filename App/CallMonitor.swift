// Meu Fit3 – app de iPhone para a Galaxy Fit3.
// SPDX-License-Identifier: GPL-3.0-only
// Adaptado de Lun0105/bringing_fit3_into_IOS (GPL-3.0).
import CallKit
import Foundation

/// Faz a pulseira tocar junto com o iPhone. O iOS não diz aos apps quem está ligando, e só avisa
/// das chamadas com o app em execução (veja `KeepAlive`).
final class CallMonitor: NSObject, CXCallObserverDelegate {
    static let shared = CallMonitor()

    private let observer = CXCallObserver()
    private var ringing: UUID?

    var enabled: Bool { UserDefaults.standard.object(forKey: "calls.enabled") as? Bool ?? true }

    func start() { observer.setDelegate(self, queue: .main) }

    func callObserver(_ callObserver: CXCallObserver, callChanged call: CXCall) {
        if !call.isOutgoing && !call.hasConnected && !call.hasEnded {
            guard enabled, ringing == nil else { return }
            ringing = call.uuid
            BandManager.shared.startRinging(name: "Chamada no iPhone")
            return
        }
        guard call.uuid == ringing, call.hasConnected || call.hasEnded else { return }
        ringing = nil
        BandManager.shared.endCall(answered: call.hasConnected)
    }
}
