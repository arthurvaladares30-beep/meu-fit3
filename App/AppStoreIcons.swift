// Meu Fit3 – app de iPhone para a Galaxy Fit3.
// SPDX-License-Identifier: GPL-3.0-only
// Adaptado de Lun0105/bringing_fit3_into_IOS (GPL-3.0).
import UIKit

/// Baixa o ícone de um app pela busca pública da App Store, direto neste iPhone. Nenhum ícone de
/// outro app vem dentro do Meu Fit3.
enum AppStoreIcons {
    struct App: Identifiable, Equatable {
        let id: Int
        let name: String
        let seller: String
        let artwork: URL
    }

    enum Failure: LocalizedError {
        case notFound
        case unreadable

        var errorDescription: String? {
            switch self {
            case .notFound: return "Não achei este app na App Store"
            case .unreadable: return "Não consegui ler o ícone"
            }
        }
    }

    private static var country: String {
        Locale.current.region?.identifier.lowercased() ?? "br"
    }

    static func search(_ term: String) async throws -> [App] {
        var parts = URLComponents(string: "https://itunes.apple.com/search")!
        parts.queryItems = [
            URLQueryItem(name: "term", value: term),
            URLQueryItem(name: "entity", value: "software"),
            URLQueryItem(name: "country", value: country),
            URLQueryItem(name: "limit", value: "10"),
        ]
        return try await fetch(parts)
    }

    static func lookup(bundleId: String) async throws -> App? {
        var parts = URLComponents(string: "https://itunes.apple.com/lookup")!
        parts.queryItems = [
            URLQueryItem(name: "bundleId", value: bundleId),
            URLQueryItem(name: "country", value: country),
        ]
        return try await fetch(parts).first
    }

    /// O app conhecido pelo seu código, ou o primeiro resultado da busca pelo nome.
    static func icon(name: String, bundleId: String?) async throws -> UIImage {
        if let bundleId, let app = try await lookup(bundleId: bundleId) { return try await icon(for: app) }
        guard let app = try await search(name).first else { throw Failure.notFound }
        return try await icon(for: app)
    }

    static func icon(for app: App) async throws -> UIImage {
        let (data, response) = try await URLSession.shared.data(from: app.artwork)
        guard (response as? HTTPURLResponse)?.statusCode == 200, let image = UIImage(data: data) else {
            throw Failure.unreadable
        }
        return framed(image)
    }

    /// A App Store manda um quadrado cheio. A pulseira recebe os cantos arredondados, com preto fora.
    static func framed(_ image: UIImage, side: CGFloat = 224) -> UIImage {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        let rect = CGRect(x: 0, y: 0, width: side, height: side)
        return UIGraphicsImageRenderer(size: rect.size, format: format).image { _ in
            UIColor.black.setFill()
            UIRectFill(rect)
            UIBezierPath(roundedRect: rect, cornerRadius: side * 0.2237).addClip()
            image.draw(in: rect)
        }
    }

    private struct Reply: Decodable {
        struct Item: Decodable {
            let trackId: Int
            let trackName: String
            let sellerName: String?
            let artworkUrl512: String?
            let artworkUrl100: String?
        }
        let results: [Item]
    }

    private static func fetch(_ parts: URLComponents) async throws -> [App] {
        guard let url = parts.url else { throw Failure.notFound }
        let (data, response) = try await URLSession.shared.data(from: url)
        guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw Failure.notFound }
        return try JSONDecoder().decode(Reply.self, from: data).results.compactMap { item in
            guard let link = item.artworkUrl512 ?? item.artworkUrl100, let artwork = URL(string: link) else { return nil }
            return App(id: item.trackId, name: item.trackName, seller: item.sellerName ?? "", artwork: artwork)
        }
    }
}
