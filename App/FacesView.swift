// Meu Fit3 – app de iPhone para a Galaxy Fit3.
// SPDX-License-Identifier: GPL-3.0-only
import Fit3Kit
import SwiftUI

/// Troca entre os mostradores que já estão na pulseira.
@MainActor
final class FaceControl: ObservableObject {
    static let shared = FaceControl()

    @Published private(set) var faces: [BandFace] = []
    @Published private(set) var changing: String?
    private let band = BandManager.shared

    func start() {
        band.listeners[SapService.watchface] = { message in
            MainActor.assumeIsolated { FaceControl.shared.handle(message) }
        }
    }

    func load() { band.send(to: SapService.watchface, BandFaces.listRequest) }

    func select(_ face: BandFace) {
        changing = face.id
        band.send(to: SapService.watchface, BandFaces.select(face))
        Task {
            try? await Task.sleep(for: .seconds(6))
            if changing == face.id {
                changing = nil
                load()
            }
        }
    }

    private func handle(_ message: [UInt8]) {
        if let list = BandFaces.parseList(message) {
            faces = list
            changing = nil
        } else if BandFaces.isSelectionReply(message) {
            load()
        }
    }

    #if DEBUG
    func showDemo() {
        faces = [22, 35, 80].map { BandFace(number: $0, wireId: UInt8($0), style: 0, isCurrent: $0 == 80) }
    }
    #endif
}

struct FacesView: View {
    @EnvironmentObject private var band: BandManager
    @ObservedObject private var control = FaceControl.shared

    var body: some View {
        List {
            Section {
                if control.faces.isEmpty {
                    Text(band.isReady ? "Nenhum mostrador recebido ainda" : "Conecte a pulseira para ver os mostradores")
                        .foregroundStyle(.secondary)
                }
                ForEach(control.faces) { face in
                    Button { control.select(face) } label: { row(face) }
                        .disabled(!band.isReady || face.isCurrent || !face.isSelectable || control.changing != nil)
                }
            } footer: {
                Text("Toque em um e veja no pulso. A pulseira informa só o número de cada mostrador. Instalar novos não dá pelo iPhone, porque usa um tipo de Bluetooth que o iOS não abre para apps.")
            }
            Section {
                Button("Atualizar a lista") { control.load() }.disabled(!band.isReady)
            }
        }
        .navigationTitle("Mostradores")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear { if band.isReady { control.load() } }
    }

    private func row(_ face: BandFace) -> some View {
        HStack {
            Text(title(face)).foregroundStyle(.primary)
            Spacer()
            if control.changing == face.id {
                ProgressView()
            } else if face.isCurrent {
                Image(systemName: "checkmark").foregroundStyle(Color.accentColor).accessibilityLabel("Em uso")
            }
        }
    }

    private func title(_ face: BandFace) -> String {
        let repeated = control.faces.filter { $0.number == face.number }.count > 1
        return "Mostrador \(face.number)" + (repeated ? ", estilo \(Int(face.style) + 1)" : "")
    }
}
