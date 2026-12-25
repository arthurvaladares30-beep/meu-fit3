// Meu Fit3 – app de iPhone para a Galaxy Fit3.
// SPDX-License-Identifier: GPL-3.0-only
import AVFoundation
import Fit3Kit
import MediaPlayer
import UIKit

/// Volume do iPhone pelos botões da pulseira. O iOS não tem um jeito oficial: usamos o controle
/// deslizante do sistema, que responde com o app aberto e pode ser ignorado em segundo plano.
@MainActor
enum PhoneVolume {
    static let steps = 16
    private static var beforeMute = 8
    private static let view = MPVolumeView(frame: CGRect(x: -2000, y: -2000, width: 1, height: 1))

    static var level: Int { Int((AVAudioSession.sharedInstance().outputVolume * Float(steps)).rounded()) }

    static var headset: Bool {
        let kinds: [AVAudioSession.Port] = [.headphones, .bluetoothA2DP, .bluetoothLE, .bluetoothHFP]
        return AVAudioSession.sharedInstance().currentRoute.outputs.contains { kinds.contains($0.portType) }
    }

    /// O controle só funciona dentro de uma janela.
    static func attach() {
        guard view.superview == nil else { return }
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        scenes.flatMap(\.windows).first?.addSubview(view)
    }

    static func apply(_ command: BandMedia.Volume) {
        let current = level
        let target: Int
        switch command.action {
        case .up: target = current + 1
        case .down: target = current - 1
        case .set: target = command.value ?? current
        case .muteOn:
            beforeMute = max(current, 1)
            target = 0
        case .muteOff: target = beforeMute
        }
        attach()
        let value = Float(min(max(target, 0), steps)) / Float(steps)
        view.subviews.compactMap { $0 as? UISlider }.first?.value = value
    }
}
