// Meu Fit3 – app de iPhone para a Galaxy Fit3.
// SPDX-License-Identifier: GPL-3.0-only
import Fit3Kit
import UIKit

/// O catálogo de mostradores e as imagens, vindos da internet e guardados para abrir rápido depois.
@MainActor
final class FaceStore: ObservableObject {
    static let shared = FaceStore()

    @Published private(set) var faces: [CatalogFace] = []
    @Published private(set) var loading = false
    @Published private(set) var problem: String?

    private var pictures: [Int: Task<UIImage?, Never>] = [:]
    private var freshList = false
    private let folder: URL
    private let network: URLSession

    private init() {
        folder = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0].appendingPathComponent("mostradores")
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let settings = URLSessionConfiguration.ephemeral
        settings.timeoutIntervalForRequest = 20
        settings.httpMaximumConnectionsPerHost = 4
        network = URLSession(configuration: settings)
        if let saved = try? Data(contentsOf: listFile) { faces = (try? FaceCatalog.parse(saved)) ?? [] }
    }

    private var listFile: URL { folder.appendingPathComponent("catalogo.json") }

    func name(_ number: Int) -> String? { faces.first { $0.number == number }?.name }

    /// A lista é buscada de novo a cada abertura do app, para trazer mostradores novos.
    func load() async {
        guard !loading, !freshList else { return }
        loading = true
        problem = nil
        defer { loading = false }
        do {
            let (data, response) = try await network.data(from: FaceCatalog.listURL)
            guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw URLError(.badServerResponse) }
            faces = try FaceCatalog.parse(data)
            freshList = true
            try? data.write(to: listFile)
        } catch {
            problem = faces.isEmpty ? "Não deu para buscar o catálogo. Confira a internet" : nil
        }
    }

    /// A imagem do mostrador. Uma que falhou é buscada de novo na próxima vez.
    func picture(_ face: CatalogFace) async -> UIImage? {
        if let running = pictures[face.number] { return await running.value }
        let file = folder.appendingPathComponent("\(face.number).png")
        let task = Task<UIImage?, Never> { [network] in
            if let saved = UIImage(contentsOfFile: file.path) { return saved }
            guard let (head, _) = try? await Self.bytes(face.fileURL, 0..<FaceFile.headBytes, network),
                  let range = FaceFile.pictureRange(head: head),
                  let (body, _) = try? await Self.bytes(face.fileURL, range, network),
                  let image = FaceFile.picture(body).flatMap(Self.image) else { return nil }
            try? image.pngData()?.write(to: file)
            return image
        }
        pictures[face.number] = task
        let image = await task.value
        if image == nil { pictures[face.number] = nil }
        return image
    }

    /// O tamanho do arquivo inteiro, que a pulseira quer saber antes de receber.
    func size(_ face: CatalogFace) async throws -> Int {
        let (_, total) = try await Self.bytes(face.fileURL, 0..<1, network)
        guard total > 0 else { throw URLError(.badServerResponse) }
        return total
    }

    /// Só um pedaço do arquivo: ele tem uns 2 MB, e a imagem, 0,1 MB.
    private nonisolated static func bytes(_ url: URL, _ range: Range<Int>, _ network: URLSession) async throws -> ([UInt8], Int) {
        var request = URLRequest(url: url)
        request.setValue("bytes=\(range.lowerBound)-\(range.upperBound - 1)", forHTTPHeaderField: "Range")
        request.setValue("identity", forHTTPHeaderField: "Accept-Encoding")
        let (data, response) = try await network.data(for: request)
        guard let http = response as? HTTPURLResponse, http.statusCode == 206 else { throw URLError(.badServerResponse) }
        let total = http.value(forHTTPHeaderField: "Content-Range")?.split(separator: "/").last.flatMap { Int($0) } ?? 0
        return ([UInt8](data), total)
    }

    private nonisolated static func image(_ picture: FacePicture) -> UIImage? {
        guard let provider = CGDataProvider(data: Data(picture.rgba) as CFData),
              let image = CGImage(width: picture.width, height: picture.height, bitsPerComponent: 8, bitsPerPixel: 32,
                                  bytesPerRow: picture.width * 4, space: CGColorSpaceCreateDeviceRGB(),
                                  bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.noneSkipLast.rawValue),
                                  provider: provider, decode: nil, shouldInterpolate: true, intent: .defaultIntent)
        else { return nil }
        return UIImage(cgImage: image)
    }
}
