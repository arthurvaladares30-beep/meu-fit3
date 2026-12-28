// Meu Fit3 – app de iPhone para a Galaxy Fit3.
// SPDX-License-Identifier: GPL-3.0-only
import Fit3Kit
import SwiftUI

/// Liga a tarefa do Claude na nuvem, que responde sem abrir o app dele e com o iPhone bloqueado.
struct CloudView: View {
    @ObservedObject private var wrist = ClaudeWrist.shared

    /// O fim do endereço faz o iPhone abrir no Safari, e não no app do Claude, que não mostra o código.
    private static let tasks = URL(string: "https://claude.ai/code/routines#no_universal_links")!
    private static let github = URL(string: "https://github.com/settings/personal-access-tokens/new?name=Meu+Fit3&description=Ler+as+respostas+do+Claude+para+a+pulseira&expires_in=366&contents=read")!

    var body: some View {
        List {
            if wrist.usesCloud { connected } else { setup }
        }
        .textCase(nil)
        .navigationTitle("Nuvem do Claude")
        .navigationBarTitleDisplayMode(.inline)
    }

    private var connected: some View {
        Section {
            Label("Ligada", systemImage: "checkmark.circle.fill").foregroundStyle(.green)
            Button("Desligar a nuvem", role: .destructive) { wrist.leaveCloud() }
        } footer: {
            Text("Cada pergunta abre uma tarefa na sua conta do Claude e conta no limite do seu plano, com até 30 por hora. Só a última resposta fica guardada, no seu repositório privado \(CloudClaude.repository).")
        }
    }

    @ViewBuilder private var setup: some View {
        Section {
            GuideStep(1, "Abra a página do GitHub e entre na sua conta")
            GuideStep(2, "Em Repository access, marque Only select repositories e escolha \(CloudClaude.repository)")
            GuideStep(3, "No fim da página, toque em Generate token e copie o código")
            GuideStep(4, "Volte aqui e toque em Colar")
            Link("Abrir o GitHub", destination: Self.github)
            KeyRow(title: "Acesso às respostas", done: wrist.cloud.owner != nil)
        } header: {
            Text("Primeiro, o GitHub")
        } footer: {
            Text("Esse acesso só lê as respostas e vale por 1 ano.")
        }
        Section {
            GuideStep(1, "Abra as tarefas no Safari e entre em Perguntas do Fit3")
            GuideStep(2, "No menu ao lado do nome, toque em Editar (Edit)")
            GuideStep(3, "Em Gatilho (Trigger), toque em + e escolha API")
            GuideStep(4, "Toque em Gerar token (Generate token) e copie o código")
            GuideStep(5, "Volte aqui e toque em Colar")
            Link("Abrir as tarefas do Claude", destination: Self.tasks)
            KeyRow(title: "Código da tarefa", done: wrist.cloud.fireToken != nil)
            if wrist.cloud.owner != nil, wrist.cloud.fireURL == nil {
                ProblemRow(text: "Falta o endereço. Na mesma tela do código, copie o endereço (Fire URL) e cole aqui também")
            }
        } header: {
            Text("Depois, o Claude")
        }
        Section {
            HStack {
                Text(wrist.checking ? "Conferindo" : "Colar o código copiado")
                Spacer()
                if wrist.checking { ProgressView() } else {
                    PasteButton(payloadType: String.self) { texts in
                        Task { @MainActor in await wrist.paste(texts.joined(separator: "\n")) }
                    }
                    .labelStyle(.titleAndIcon)
                    .buttonBorderShape(.capsule)
                }
            }
            if let problem = wrist.cloudProblem { ProblemRow(text: problem) }
        } footer: {
            Text("Os códigos ficam só nas Chaves deste iPhone. Não mande para ninguém, nem em conversa com o Claude.")
        }
    }
}

private struct KeyRow: View {
    let title: String
    let done: Bool

    var body: some View {
        HStack {
            Text(title)
            Spacer()
            Label(done ? "Pronto" : "Falta", systemImage: done ? "checkmark.circle.fill" : "circle")
                .font(.subheadline)
                .foregroundStyle(done ? .green : .secondary)
        }
    }
}
