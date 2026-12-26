// Meu Fit3 – app de iPhone para a Galaxy Fit3.
// SPDX-License-Identifier: GPL-3.0-only
import SwiftUI

struct AlertApp: Identifiable, Hashable {
    let name: String
    var bundleId: String?
    var id: String { name }

    static let claude = AlertApp(name: "Claude", bundleId: "com.anthropic.claude")
    static let duet = AlertApp(name: "Claude Duet", bundleId: "com.anthropic.aibo")

    static let all = [
        AlertApp(name: "WhatsApp", bundleId: "net.whatsapp.WhatsApp"),
        AlertApp(name: "WhatsApp Business", bundleId: "net.whatsapp.WhatsAppSMB"),
        AlertApp(name: "Mensagens"),
        duet,
        AlertApp(name: "Instagram", bundleId: "com.burbn.instagram"),
        AlertApp(name: "Gmail", bundleId: "com.google.Gmail"),
        AlertApp(name: "Mail"),
        AlertApp(name: "Google Agenda", bundleId: "com.google.calendar"),
        AlertApp(name: "Telegram", bundleId: "ph.telegra.Telegraph"),
        AlertApp(name: "Messenger", bundleId: "com.facebook.Messenger"),
        AlertApp(name: "Outlook", bundleId: "com.microsoft.Office.Outlook"),
        AlertApp(name: "Discord", bundleId: "com.hammerandchisel.discord"),
        AlertApp(name: "TikTok", bundleId: "com.zhiliaoapp.musically"),
        AlertApp(name: "iFood", bundleId: "br.com.brainweb.ifood"),
    ]
}

struct AlertsView: View {
    @EnvironmentObject private var icons: NotificationIconStore
    @State private var otherApp = ""
    @State private var opened: AlertApp?

    var body: some View {
        List {
            Section {
                ForEach(AlertApp.all) { app in
                    Button { opened = app } label: {
                        HStack(spacing: 12) {
                            AppIcon(name: app.name)
                            RowText(title: app.name, detail: status(app.name)).foregroundStyle(.primary)
                            Spacer()
                            Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(.tertiary)
                        }
                    }
                }
            } footer: {
                Text("O iOS não deixa um app ler os avisos dos outros. Quem leva cada aviso até aqui é uma automação do app Atalhos, que você cria uma vez por app.")
            }
            Section("Outro app") {
                TextField("Nome do app", text: $otherApp).autocorrectionDisabled()
                Button("Continuar") { opened = AlertApp(name: otherApp.trimmingCharacters(in: .whitespacesAndNewlines)) }
                    .disabled(NotificationIconStore.clean(otherApp) == nil)
            }
        }
        .textCase(nil)
        .navigationTitle("Avisos")
        .navigationBarTitleDisplayMode(.inline)
        .sheet(item: $opened) { AlertGuide(app: $0) }
        #if DEBUG
        .onAppear { if Demo.screen == "avisos", UserDefaults.standard.bool(forKey: "guia") { opened = AlertApp.all[0] } }
        #endif
    }

    private func status(_ name: String) -> String {
        guard let date = icons.lastReceived(name) else { return "Desligado" }
        return "Último aviso em \(date.formatted(date: .abbreviated, time: .shortened))"
    }
}

struct AppIcon: View {
    @EnvironmentObject private var icons: NotificationIconStore
    let name: String
    var size: CGFloat = 32

    var body: some View {
        let _ = icons.revision
        Image(uiImage: icons.icon(for: icons.identity(name: name), size: size * 3))
            .resizable()
            .frame(width: size, height: size)
            .clipShape(RoundedRectangle(cornerRadius: size * 0.2237, style: .continuous))
            .accessibilityHidden(true)
    }
}

/// Um passo numerado.
struct GuideStep: View {
    let number: Int
    let text: String

    init(_ number: Int, _ text: String) {
        self.number = number
        self.text = text
    }

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            Text("\(number)").font(.body.monospacedDigit().weight(.semibold)).foregroundStyle(Color.accentColor).frame(width: 16)
            Text(text)
        }
        .accessibilityElement(children: .combine)
    }
}

/// Passo a passo da automação de um app.
struct AlertGuide: View {
    @EnvironmentObject private var icons: NotificationIconStore
    @Environment(\.dismiss) private var dismiss
    let app: AlertApp

    var body: some View {
        NavigationStack {
            List {
                Section {
                    GuideStep(1, "Abra o app Atalhos, vá em Automações e toque em +")
                    GuideStep(2, "Na busca, digite notificação e adicione a opção da categoria Automação que fala em receber uma notificação. Escolha \(app.name)")
                    GuideStep(3, "Deixe a automação ligada e desligue o aviso ao executar")
                    GuideStep(4, "Busque Fit3 e adicione Mostrar no Fit3")
                    GuideStep(5, "Em Título, escolha a variável Notificação. Toque nela de novo e troque para Título")
                    GuideStep(6, "Em Mensagem, faça o mesmo e troque para Mensagem")
                    GuideStep(7, "Em App, escreva \(app.name)")
                } header: {
                    Text("No app Atalhos")
                } footer: {
                    Text("Precisa do iOS 27. Não use a variável Entrada do Atalho: o aviso chega vazio. Os nomes dos menus podem mudar um pouco conforme a versão.")
                }
                Section {
                    Link("Abrir o app Atalhos", destination: URL(string: "shortcuts://")!)
                    TestAlertButton(app: app.name, title: "Ana", message: "Chego em 10 minutos")
                } footer: {
                    Text("O teste mostra como um aviso de \(app.name) fica na pulseira.")
                }
                Section {
                    Text("Para o aviso sair do pulso quando você ler no iPhone, crie outro atalho: automação de quando \(app.name) é aberto, ação Limpar avisos do Fit3, com o mesmo nome.")
                        .font(.subheadline)
                } header: {
                    Text("Opcional")
                }
            }
            .textCase(nil)
            .navigationTitle(app.name)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Pronto") { dismiss() } } }
            .task { await app.downloadIcon() }
        }
    }
}

extension AlertApp {
    /// Sem internet, fica o círculo com a letra: não vale um erro na tela.
    @MainActor
    func downloadIcon() async {
        let icons = NotificationIconStore.shared
        let identity = icons.identity(name: name)
        guard identity.appId >= 100, icons.picture(for: identity) == nil,
              let image = try? await AppStoreIcons.icon(name: name, bundleId: bundleId) else { return }
        icons.setPicture(image, for: identity)
    }
}
