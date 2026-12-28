// Meu Fit3 – app de iPhone para a Galaxy Fit3.
// SPDX-License-Identifier: GPL-3.0-only
import SwiftUI

struct ClaudeView: View {
    @EnvironmentObject private var band: BandManager
    @ObservedObject private var wrist = ClaudeWrist.shared
    @ObservedObject private var music = PlayShortcut.shared
    @State private var new = ""
    @State private var opened: AlertApp?

    var body: some View {
        List {
            Section {
                Toggle("Perguntar pela pulseira", isOn: Binding(get: { wrist.enabled }, set: { on in Task { await wrist.set(on) } }))
                if wrist.refused { ProblemRow(text: "Libere as notificações do Meu Fit3 nos Ajustes do iPhone") }
            } footer: {
                Text("Na pulseira, abra o aviso do Claude, toque em responder e escolha a pergunta. A resposta volta em textos curtos e conta no limite do seu plano do Claude.")
            }
            if wrist.enabled {
                cloud
                questions
                if !wrist.usesCloud { guide }
                test
            }
            duet
        }
        .textCase(nil)
        .navigationTitle("Claude")
        .navigationBarTitleDisplayMode(.inline)
        .sheet(item: $opened) { AlertGuide(app: $0) }
        .task {
            await AlertApp.claude.downloadIcon()
            await AlertApp.duet.downloadIcon()
        }
        .onDisappear { wrist.sendPhrases() }
    }

    private var cloud: some View {
        Section {
            NavigationLink(value: Route.cloud) {
                RowText(title: "Nuvem do Claude", detail: wrist.usesCloud ? "Ligada, responde com o iPhone bloqueado"
                    : "Para responder com o iPhone bloqueado")
            }
        }
    }

    private var questions: some View {
        Section {
            ForEach(wrist.phrases, id: \.self) { Text($0) }
                .onDelete { wrist.phrases.remove(atOffsets: $0) }
                .onMove { wrist.phrases.move(fromOffsets: $0, toOffset: $1) }
            TextField("Nova pergunta", text: $new).onSubmit(add)
            Toggle("Contar a minha agenda e o tempo", isOn: $wrist.sharesDay)
        } header: {
            HStack {
                Text("Perguntas prontas")
                Spacer()
                EditButton().font(.subheadline)
            }
        } footer: {
            Text("Com a agenda ligada, os eventos de hoje e amanhã vão junto com cada pergunta para a sua conta do Claude.")
        }
    }

    private func add() {
        let text = new.trimmingCharacters(in: .whitespacesAndNewlines)
        new = ""
        guard !text.isEmpty, !wrist.phrases.contains(text) else { return }
        wrist.phrases.append(text)
        wrist.sendPhrases()
    }

    private var guide: some View {
        Section {
            if music.enabled {
                ProblemRow(text: "Antes, abra a automação da música e adicione o filtro de mensagem \(PlayShortcut.message). Sem ele, cada pergunta também toca música")
            }
            GuideStep(1, "No app Atalhos, vá em Automações e toque em +")
            GuideStep(2, "Busque notificação, adicione a opção de receber uma notificação e escolha Meu Fit3")
            GuideStep(3, "Toque em Adicionar Filtro, escolha a mensagem e escreva \(ClaudeWrist.message)")
            GuideStep(4, "Deixe a automação ligada e desligue o aviso ao executar")
            GuideStep(5, "Busque Fit3 e adicione Pegar pergunta do Fit3")
            GuideStep(6, "Busque Claude, adicione a ação de perguntar ao Claude e coloque nela o resultado do passo 5")
            GuideStep(7, "Busque Fit3, adicione Responder no Fit3 e coloque nela a resposta do Claude")
            Link("Abrir o app Atalhos", destination: URL(string: "shortcuts://")!)
        } header: {
            Text("Pelo app Atalhos")
        } footer: {
            Text("Só responde com o iPhone desbloqueado. Precisa do iOS 27 e do app do Claude com a sua conta.")
        }
    }

    private var test: some View {
        Section {
            if let first = wrist.phrases.first {
                Button("Testar com \(first)") { Task { await wrist.ask(first) } }.disabled(!band.isReady)
            }
            TimelineView(.periodic(from: .now, by: 3)) { time in
                if case .failed(let text) = wrist.status { ProblemRow(text: text) }
                else if let text = progress(time.date) { Text(text).font(.footnote).foregroundStyle(.secondary) }
            }
        }
    }

    private func progress(_ now: Date) -> String? {
        switch wrist.status {
        case .idle, .failed: return nil
        case .asked where wrist.usesCloud: return "Enviando a pergunta"
        case .picked where wrist.usesCloud: return "O Claude está respondendo"
        case .asked(let date):
            return now.timeIntervalSince(date) < 20 ? "Entregando a pergunta ao Atalhos"
                : "O Atalhos não pegou a pergunta. Confira os passos 1 a 5"
        case .picked(let date):
            return now.timeIntervalSince(date) < 90 ? "O Claude está respondendo"
                : "A resposta não voltou. Confira os passos 6 e 7"
        case .answered(let date): return "Última resposta em \(date.formatted(date: .abbreviated, time: .shortened))"
        }
    }

    private var duet: some View {
        Section {
            Button { opened = .duet } label: {
                HStack(spacing: 12) {
                    AppIcon(name: AlertApp.duet.name)
                    RowText(title: "Avisos no pulso", detail: "Resumo do dia e decisões esperando você").foregroundStyle(.primary)
                    Spacer()
                    Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(.tertiary)
                }
            }
        } header: {
            Text("Claude Duet")
        } footer: {
            Text("O Claude Duet escreve primeiro, e os avisos dele chegam inteiros à pulseira, em partes. Para aprovar ou responder, abra o app dele no iPhone.")
        }
    }
}
