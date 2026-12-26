// Meu Fit3 – app de iPhone para a Galaxy Fit3.
// SPDX-License-Identifier: GPL-3.0-only
import AVFoundation
import Fit3Kit
import MediaPlayer
import UIKit

/// Volume do iPhone pelos botões da pulseira. O iOS não tem um jeito oficial: usamos o controle
/// deslizante do sistema e conferimos se o volume mudou de verdade.
@MainActor
enum PhoneVolume {
    static let steps = 16
    private static var tracker = VolumeTracker(steps: steps)
    private static var ticket = 0
    private static let view: MPVolumeView = {
        let view = MPVolumeView(frame: CGRect(x: -2000, y: -2000, width: 200, height: 40))
        view.isUserInteractionEnabled = false
        view.accessibilityElementsHidden = true
        return view
    }()

    /// Só é confiável com o som do app ativo: antes de ler, chame `KeepAlive.wake()`.
    static var level: Int { Int((AVAudioSession.sharedInstance().outputVolume * Float(steps)).rounded()) }

    static var headset: Bool {
        let kinds: [AVAudioSession.Port] = [.headphones, .bluetoothA2DP, .bluetoothLE, .bluetoothHFP]
        return AVAudioSession.sharedInstance().currentRoute.outputs.contains { kinds.contains($0.portType) }
    }

    /// O controle só funciona dentro de uma janela.
    static func attach() {
        guard view.window == nil else { return }
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        scenes.flatMap(\.windows).first?.addSubview(view)
        view.layoutIfNeeded()
    }

    private static func findSlider(in view: UIView) -> UISlider? {
        if let slider = view as? UISlider { return slider }
        for child in view.subviews {
            if let slider = findSlider(in: child) { return slider }
        }
        return nil
    }

    /// false = outro toque chegou no meio e cuida do resto.
    static func apply(_ command: BandMedia.Volume) async -> Bool {
        KeepAlive.shared.wake()
        attach()
        ticket += 1
        let mine = ticket
        let before = level
        guard let target = tracker.target(for: command, reading: before) else {
            Logbook.shared.add("Volume: pedido estranho da pulseira (\(command.action) \(command.value ?? -1))")
            return true
        }
        let started = UIApplication.shared.applicationState == .active ? "app aberto" : "segundo plano"
        // O controle recém-criado pode ignorar o primeiro valor: tenta de novo até o volume mudar.
        for attempt in 1...3 {
            if let slider = findSlider(in: view) {
                slider.setValue(Float(target) / Float(steps), animated: false)
                slider.sendActions(for: .touchUpInside)
            }
            for _ in 0..<5 {
                try? await Task.sleep(nanoseconds: 70_000_000)
                guard mine == ticket else { return false }
                if level == target {
                    tracker.settle()
                    Logbook.shared.add("Volume: \(before) para \(target) (\(started), tentativa \(attempt))")
                    return true
                }
            }
        }
        tracker.settle()
        let control = findSlider(in: view) == nil ? "sem controle" : view.window == nil ? "sem janela" : "ignorado"
        Logbook.shared.add("Volume: o iPhone não mudou de \(before) para \(target), ficou em \(level) (\(started), \(control))")
        return true
    }
}
