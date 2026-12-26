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
        if let status = FaceTransfer.installStatus(message) {
            FaceInstaller.shared.handleInstall(status: status)
        } else if let list = BandFaces.parseList(message) {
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
    @ObservedObject private var store = FaceStore.shared
    @State private var text = ""
    @State private var opened: CatalogFace?

    private let columns = [GridItem(.adaptive(minimum: 100, maximum: 160), spacing: 12, alignment: .top)]

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 32) {
                if text.isEmpty { onBand }
                catalogue
            }
            .padding(16)
        }
        .background(Color(.systemGroupedBackground))
        .navigationTitle("Mostradores")
        .navigationBarTitleDisplayMode(.inline)
        .searchable(text: $text, prompt: "Nome ou número")
        .sheet(item: $opened) { FaceSheet(face: $0) }
        .refreshable { control.load() }
        .task {
            if band.isReady { control.load() }
            await store.load()
        }
    }

    // MARK: Na pulseira

    @ViewBuilder private var onBand: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Na pulseira").font(.headline)
            if control.faces.isEmpty {
                Text(band.isReady ? "Nenhum mostrador recebido ainda. Puxe a tela para baixo para atualizar"
                     : "Conecte a pulseira para ver os mostradores dela")
                    .font(.subheadline).foregroundStyle(.secondary)
            } else {
                Text("Toque em um e veja no pulso").font(.subheadline).foregroundStyle(.secondary)
                LazyVGrid(columns: columns, spacing: 16) {
                    ForEach(control.faces) { face in
                        Button { control.select(face) } label: {
                            FaceCell(face: catalogFace(face.number), title: title(face), isCurrent: face.isCurrent,
                                     isWorking: control.changing == face.id)
                        }
                        .buttonStyle(.plain)
                        .disabled(!band.isReady || face.isCurrent || !face.isSelectable || control.changing != nil)
                    }
                }
            }
        }
    }

    // MARK: Catálogo

    private var catalogue: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(text.isEmpty ? "Catálogo da Samsung" : "Resultado").font(.headline)
            if let problem = store.problem {
                ProblemRow(text: problem)
                Button("Tentar de novo") { Task { await store.load() } }
            } else if store.faces.isEmpty {
                ProgressView()
            } else if shown.isEmpty {
                Text("Nenhum mostrador com esse nome").font(.subheadline).foregroundStyle(.secondary)
            }
            LazyVGrid(columns: columns, spacing: 16) {
                ForEach(shown) { face in
                    Button { opened = face } label: { FaceCell(face: face, title: face.name) }.buttonStyle(.plain)
                }
            }
        }
    }

    /// Sem busca, os que já estão na pulseira não se repetem embaixo.
    private var shown: [CatalogFace] {
        let mine = Set(control.faces.map(\.number))
        return FaceCatalog.search(store.faces, text).filter { !text.isEmpty || !mine.contains($0.number) }
    }

    private func catalogFace(_ number: Int) -> CatalogFace {
        store.faces.first { $0.number == number } ?? CatalogFace(number: number, name: "Mostrador \(number)")
    }

    private func title(_ face: BandFace) -> String {
        let repeated = control.faces.filter { $0.number == face.number }.count > 1
        return catalogFace(face.number).name + (repeated ? ", estilo \(Int(face.style) + 1)" : "")
    }
}

/// Uma imagem do catálogo com o nome embaixo.
private struct FaceCell: View {
    let face: CatalogFace
    let title: String
    var isCurrent = false
    var isWorking = false

    var body: some View {
        VStack(spacing: 8) {
            FacePictureView(face: face)
                .overlay {
                    if isWorking { ProgressView().padding(12).background(.regularMaterial, in: Circle()) }
                }
                .overlay {
                    RoundedRectangle(cornerRadius: 20, style: .continuous)
                        .strokeBorder(isCurrent ? Color.accentColor : Color.primary.opacity(0.08), lineWidth: isCurrent ? 3 : 1)
                }
            Text(title).font(.footnote).multilineTextAlignment(.center).lineLimit(2)
            if isCurrent { Text("Em uso").font(.caption).foregroundStyle(Color.accentColor) }
        }
        .frame(maxWidth: .infinity)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(isCurrent ? .isSelected : [])
    }
}

private struct FacePictureView: View {
    let face: CatalogFace
    @State private var picture: UIImage?
    @State private var failed = false

    var body: some View {
        ZStack {
            Color.black
            if let picture {
                Image(uiImage: picture).resizable()
            } else if failed {
                Text("Sem imagem").font(.caption).foregroundStyle(.white.opacity(0.7))
            }
        }
        .aspectRatio(178 / 280, contentMode: .fit)
        .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
        .task(id: face.number) {
            let new = await FaceStore.shared.picture(face)
            picture = new
            failed = new == nil
        }
        .accessibilityHidden(true)
    }
}

/// Um mostrador do catálogo em detalhe: usar, se já estiver na pulseira, ou pedir a instalação.
private struct FaceSheet: View {
    @EnvironmentObject private var band: BandManager
    @ObservedObject private var control = FaceControl.shared
    @ObservedObject private var installer = FaceInstaller.shared
    @Environment(\.dismiss) private var dismiss
    let face: CatalogFace

    private var mine: BandFace? { control.faces.first { $0.number == face.number } }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    FacePictureView(face: face).frame(maxWidth: 180).frame(maxWidth: .infinity)
                }
                .listRowBackground(Color.clear)
                if let mine { use(mine) } else { bring }
            }
            .navigationTitle(face.name)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Fechar") { dismiss() } } }
        }
    }

    private func use(_ mine: BandFace) -> some View {
        Section {
            Button(mine.isCurrent ? "Em uso" : "Usar na pulseira") { control.select(mine) }
                .disabled(!band.isReady || mine.isCurrent || !mine.isSelectable || control.changing != nil)
        }
    }

    @ViewBuilder private var bring: some View {
        Section {
            if installer.face == face {
                switch installer.step {
                case .idle: EmptyView()
                case .preparing: HStack { Text("Combinando com a pulseira"); Spacer(); ProgressView() }
                case .waitingForComputer: HStack { Text("Esperando o computador enviar"); Spacer(); ProgressView() }
                case .done: Label("Instalado na pulseira", systemImage: "checkmark")
                case .failed(let reason): ProblemRow(text: reason)
                }
            }
            if installer.isBusy {
                Button("Cancelar", role: .destructive) { installer.cancel() }
            } else {
                Button("Instalar com ajuda do computador") { installer.install(face) }.disabled(!band.isReady)
            }
        } header: {
            Text("Ainda não está na pulseira")
        } footer: {
            Text("Em teste. O iPhone combina a instalação, mas o arquivo precisa sair de um computador por perto, porque o iOS não abre para apps o Bluetooth que a pulseira usa para receber arquivos.")
        }
        .textCase(nil)
    }
}
