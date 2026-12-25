// Meu Fit3 – app de iPhone para a Galaxy Fit3.
// SPDX-License-Identifier: GPL-3.0-only
// Adaptado de Lun0105/bringing_fit3_into_IOS (GPL-3.0).
import UIKit
import Combine

/// O nome e o ícone de cada app na pulseira. Cada app ganha um número próprio, e a pulseira junta
/// os avisos por ele. Sem ícone baixado, usa um círculo com a primeira letra. Só na fila principal.
final class NotificationIconStore: ObservableObject {
    static let shared = NotificationIconStore()

    struct Identity: Equatable {
        let name: String
        let appId: Int
        let packageName: String
        var category: String?
        var iconURL: String { "APP_ICON_\(appId)" }
    }

    /// Quando chegou o último aviso de cada app, pelo app Atalhos.
    @Published private(set) var received: [String: Date]
    /// Muda quando um ícone muda, para a tela redesenhar.
    @Published private(set) var revision = 0

    /// Chamado quando um ícone muda, para a pulseira pedir de novo.
    var iconDidChange: ((String) -> Void)?

    private let defaults = UserDefaults.standard
    private var appIds: [String: Int]
    private var pictures: [Int: UIImage] = [:]

    private var directory: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("icons", isDirectory: true)
    }

    private init() {
        received = defaults.dictionary(forKey: "notify.received") as? [String: Date] ?? [:]
        appIds = defaults.dictionary(forKey: "icons.appIds") as? [String: Int] ?? [:]
    }

    // MARK: Apps

    static func clean(_ name: String?) -> String? {
        let trimmed = (name ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : String(trimmed.prefix(40))
    }

    func markReceived(_ name: String) {
        guard let name = Self.clean(name) else { return }
        received[name.lowercased()] = Date()
        defaults.set(received, forKey: "notify.received")
    }

    func lastReceived(_ name: String) -> Date? { received[name.lowercased()] }

    /// Apps da Apple e os avisos do próprio Meu Fit3: ícone desenhado aqui.
    private struct BuiltIn {
        let name: String, appId: Int, packageName: String, symbol: String, color: UInt32
        var category: String?
        var identity: Identity { Identity(name: name, appId: appId, packageName: packageName, category: category) }
    }

    private static let builtIns = [
        BuiltIn(name: "Mensagens", appId: 20, packageName: "com.apple.MobileSMS", symbol: "message.fill", color: 0x34C759, category: "msg"),
        BuiltIn(name: "Mail", appId: 21, packageName: "com.apple.mobilemail", symbol: "envelope.fill", color: 0x1E88E5, category: "email"),
        BuiltIn(name: "iPhone", appId: 22, packageName: "com.meufit3.outro", symbol: "bell.fill", color: 0x8E8E93),
        BuiltIn(name: "Meu Fit3", appId: 23, packageName: "com.meufit3.app", symbol: "applewatch", color: 0x4E7A3A),
    ]

    func identity(name raw: String) -> Identity {
        let name = Self.clean(raw) ?? "iPhone"
        let key = name.lowercased()
        if let known = Self.builtIns.first(where: { $0.name.lowercased() == key }) { return known.identity }
        if let id = appIds[key] { return other(name, id) }
        let id = max(100, (appIds.values.max() ?? 99) + 1)
        appIds[key] = id
        defaults.set(appIds, forKey: "icons.appIds")
        return other(name, id)
    }

    private func other(_ name: String, _ id: Int) -> Identity {
        Identity(name: name, appId: id, packageName: "com.meufit3.app\(id)")
    }

    /// O app do ícone que a pulseira pediu ("APP_ICON_<número>").
    func identity(forURL url: String) -> Identity? {
        guard url.hasPrefix("APP_ICON_"), let id = Int(url.dropFirst(9)) else { return nil }
        if let known = Self.builtIns.first(where: { $0.appId == id }) { return known.identity }
        return appIds.first { $0.value == id }.map { other($0.key, id) }
    }

    // MARK: Ícones

    private func pictureURL(_ appId: Int) -> URL { directory.appendingPathComponent("\(appId).png") }

    func picture(for identity: Identity) -> UIImage? {
        if let hit = pictures[identity.appId] { return hit }
        guard let data = try? Data(contentsOf: pictureURL(identity.appId)), let image = UIImage(data: data) else { return nil }
        pictures[identity.appId] = image
        return image
    }

    /// Guarda um ícone (recortado no quadrado do meio), ou apaga com nil.
    func setPicture(_ image: UIImage?, for identity: Identity) {
        let url = pictureURL(identity.appId)
        if let image {
            let side: CGFloat = 224
            let format = UIGraphicsImageRendererFormat()
            format.scale = 1
            let square = UIGraphicsImageRenderer(size: CGSize(width: side, height: side), format: format).image { _ in
                let scale = max(side / image.size.width, side / image.size.height)
                let size = CGSize(width: image.size.width * scale, height: image.size.height * scale)
                image.draw(in: CGRect(x: (side - size.width) / 2, y: (side - size.height) / 2,
                                      width: size.width, height: size.height))
            }
            try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            try? square.pngData()?.write(to: url, options: .atomic)
            pictures[identity.appId] = square
        } else {
            try? FileManager.default.removeItem(at: url)
            pictures[identity.appId] = nil
        }
        revision += 1
        iconDidChange?(identity.iconURL)
    }

    /// O ícone como aparece na pulseira.
    func icon(for identity: Identity, size: CGFloat) -> UIImage {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = false
        let picture = picture(for: identity)
        return UIGraphicsImageRenderer(size: CGSize(width: size, height: size), format: format).image { _ in
            let rect = CGRect(x: 0, y: 0, width: size, height: size)
            UIColor.black.setFill()
            UIRectFill(rect)
            if let picture {
                picture.draw(in: rect)
                return
            }
            if let known = Self.builtIns.first(where: { $0.appId == identity.appId }) {
                Self.draw(known, in: rect)
                return
            }
            Self.color(for: identity.name).setFill()
            UIBezierPath(ovalIn: rect).fill()
            let letter = identity.name.first.map { String($0).uppercased() } ?? "?"
            let font = UIFont.systemFont(ofSize: size * 0.5, weight: .bold)
            let text = NSAttributedString(string: letter, attributes: [.font: font, .foregroundColor: UIColor.white])
            let box = text.size()
            text.draw(at: CGPoint(x: (size - box.width) / 2, y: (size - box.height) / 2))
        }
    }

    /// O ícone em pontos RGBA (8 bits cada, sem alfa pré-multiplicado), de cima para baixo.
    func rgba(for identity: Identity, size: Int) -> [UInt8] {
        var pixels = [UInt8](repeating: 0, count: size * size * 4)
        guard let image = icon(for: identity, size: CGFloat(size)).cgImage,
              let space = CGColorSpace(name: CGColorSpace.sRGB) else { return pixels }
        pixels.withUnsafeMutableBytes { buffer in
            guard let context = CGContext(data: buffer.baseAddress, width: size, height: size, bitsPerComponent: 8,
                                          bytesPerRow: size * 4, space: space,
                                          bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return }
            context.draw(image, in: CGRect(x: 0, y: 0, width: size, height: size))
        }
        for i in stride(from: 0, to: pixels.count, by: 4) {
            let a = Int(pixels[i + 3])
            guard a > 0, a < 255 else { continue }
            for c in 0..<3 { pixels[i + c] = UInt8(min(255, Int(pixels[i + c]) * 255 / a)) }
        }
        return pixels
    }

    // MARK: Desenho

    /// Símbolo branco num quadrado arredondado, como os ícones do iOS.
    private static func draw(_ app: BuiltIn, in rect: CGRect) {
        let side = rect.width
        rgb(app.color).setFill()
        UIBezierPath(roundedRect: rect, cornerRadius: side * 0.2237).fill()
        let configuration = UIImage.SymbolConfiguration(pointSize: side * 0.5, weight: .semibold)
        guard let image = UIImage(systemName: app.symbol, withConfiguration: configuration)?
            .withTintColor(.white, renderingMode: .alwaysOriginal) else { return }
        let scale = min(side * 0.6 / image.size.width, side * 0.6 / image.size.height)
        let size = CGSize(width: image.size.width * scale, height: image.size.height * scale)
        image.draw(in: CGRect(x: rect.midX - size.width / 2, y: rect.midY - size.height / 2,
                              width: size.width, height: size.height))
    }

    private static let palette: [UInt32] = [0x257DE0, 0xC93B3C, 0xB8531C, 0x6A4CE2, 0x0B7F68, 0xB12C74, 0x8A6D3B]

    static func color(for name: String) -> UIColor {
        // Uma conta estável: `hashValue` muda a cada abertura do app.
        let hash = name.unicodeScalars.reduce(UInt32(5381)) { ($0 &* 33) &+ $1.value }
        return rgb(palette[Int(hash % UInt32(palette.count))])
    }

    private static func rgb(_ value: UInt32) -> UIColor {
        UIColor(red: CGFloat((value >> 16) & 0xff) / 255, green: CGFloat((value >> 8) & 0xff) / 255,
                blue: CGFloat(value & 0xff) / 255, alpha: 1)
    }
}
