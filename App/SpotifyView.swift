// Meu Fit3 – app de iPhone para a Galaxy Fit3.
// SPDX-License-Identifier: GPL-3.0-only
import AuthenticationServices
import Fit3Kit
import SwiftUI

struct SpotifyView: View {
    @EnvironmentObject private var music: MusicController
    @Environment(\.webAuthenticationSession) private var webAuthentication
    @State private var clientID = ""
    @State private var working = false
    @State private var copied = false

    var body: some View {
        List {
            if music.isLoggedIn {
                account
                PlayShortcutSection()
            } else {
                setup
            }
        }
        .textCase(nil)
        .navigationTitle("Spotify")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear { if clientID.isEmpty { clientID = music.clientID } }
    }

    private var account: some View {
        Section {
            if let problem = music.problem { ProblemRow(text: problem) }
            if let end = music.loginEndsAt {
                LabeledContent("Entrar de novo até", value: end.formatted(date: .abbreviated, time: .omitted))
            }
            Button("Sair do Spotify", role: .destructive) { music.logOut() }
        } footer: {
            Text("O Spotify pede para entrar de novo a cada 6 meses. Na pulseira, abra a tela de música para tocar, pausar e trocar de faixa.")
        }
    }

    @ViewBuilder private var setup: some View {
        Section {
            Text("O Spotify pede uma chave sua, criada uma única vez. A chave é grátis, mas a sua conta precisa ser Premium.")
        }
        Section {
            Link("Abrir o painel do Spotify", destination: URL(string: "https://developer.spotify.com/dashboard")!)
            Text("Entre na sua conta, aceite os termos e toque em Create app. O nome pode ser Meu Fit3.")
            Text("Marque a opção Web API e salve.")
        } header: {
            Text("1. Criar a chave")
        }
        Section {
            Button {
                UIPasteboard.general.string = SpotifyLogin.redirectURI
                copied = true
            } label: {
                HStack {
                    Text(SpotifyLogin.redirectURI).font(.body.monospaced()).foregroundStyle(.primary)
                    Spacer()
                    Text(copied ? "Copiado" : "Copiar")
                }
            }
        } header: {
            Text("2. Colar em Redirect URIs")
        } footer: {
            Text("Precisa ficar exatamente assim no painel. Toque em Add depois de colar.")
        }
        Section {
            TextField("Client ID", text: $clientID)
                .font(.body.monospaced())
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
            if let problem = music.problem { ProblemRow(text: problem) }
            Button {
                working = true
                Task {
                    await music.logIn(clientID: clientID) { url in
                        try await webAuthentication.authenticate(using: url, callbackURLScheme: SpotifyLogin.callbackScheme)
                    }
                    working = false
                }
            } label: {
                if working { ProgressView() } else { Text("Entrar no Spotify") }
            }
            .buttonStyle(MainButton())
            .disabled(clientID.isEmpty || working)
            .listRowInsets(EdgeInsets())
        } header: {
            Text("3. Colar o Client ID")
        } footer: {
            Text("Copie o Client ID na página da chave. Não use o Client Secret: o Meu Fit3 não precisa dele. A senha você digita na página do próprio Spotify.")
        }
    }
}
