# Meu Fit3

App de iPhone para a pulseira Samsung Galaxy Fit3 (SM-R390), em português.

- **Música:** tocar, pausar, avançar e voltar no Spotify pela pulseira, com o nome da faixa no pulso.
- **Avisos:** WhatsApp, Instagram, Mensagens e outros aparecem na pulseira, pelo app Atalhos (iOS 27).
- **Chamadas:** a pulseira vibra quando o iPhone toca. O iOS não informa quem está ligando.

Precisa de iOS 17 ou mais novo. Os avisos de outros apps precisam do iOS 27, e a música, do Spotify Premium.

> Versão inicial. A conexão, os avisos e as chamadas vêm de um projeto testado com uma pulseira real.
> O controle do Spotify passou só por testes automáticos.

## Instalar pelo Windows

O app não está na App Store. Você instala com o seu Apple ID gratuito, e ele vale por **7 dias**. Depois
é só instalar de novo por cima: nada se perde.

1. No PC, instale o **iTunes** e o **iCloud** pelos links da página do [Sideloadly](https://sideloadly.io),
   que são as versões do site da Apple. As da Microsoft Store não servem.
2. Instale o **Sideloadly** pela mesma página.
3. Baixe o **MeuFit3.ipa** em [Releases](../../releases/latest).
4. Ligue o iPhone no cabo, desbloqueie e toque em **Confiar**.
5. No Sideloadly, arraste o `MeuFit3.ipa`, escreva o seu Apple ID e clique em **Start**. A senha você digita
   na janela do próprio programa.
6. No iPhone, vá em **Ajustes > Geral > VPN e Gerenciamento de Dispositivo**, toque no seu Apple ID e em **Confiar**.
7. Em **Ajustes > Privacidade e Segurança > Modo de Desenvolvedor**, ligue a chave. O iPhone reinicia.

## Conectar a pulseira

1. Feche qualquer outro app ou site que use a pulseira. Ela fala com um por vez.
2. Abra o Meu Fit3, toque em **Conectar pulseira** e escolha a sua. Aceite o pareamento.
3. Toque em **Enviar um teste**. O aviso deve aparecer no pulso.

Se ela não aparecer na lista, desligue o Bluetooth do celular em que era usada. Restaurar a pulseira de fábrica
também resolve, mas **apaga os dados e os mostradores dela**.

## Ligar o Spotify

O Spotify pede uma chave própria para cada pessoa. É grátis, feita uma vez, e o app mostra os passos em
**Música > Entrar no Spotify**:

1. Abra o [painel do Spotify](https://developer.spotify.com/dashboard), entre e crie um app com a opção **Web API**.
2. Em **Redirect URIs**, cole `meufit3://callback`.
3. Copie o **Client ID** para o Meu Fit3 e toque em **Entrar no Spotify**.

Não use o Client Secret. O login fica só nas Chaves do seu iPhone e precisa ser refeito a cada 6 meses.

## Levar os avisos para a pulseira

O iOS não deixa um app ler os avisos dos outros. No iOS 27, o app **Atalhos** faz essa ponte, com uma
automação para cada app:

1. Em **Atalhos > Automação**, toque em **+** e escolha o gatilho de quando chega uma notificação. Selecione o app.
2. Deixe a automação rodar sozinha.
3. Adicione a ação **Mostrar no Fit3**.
4. Em **Título** e **Mensagem**, use a variável **Notificação** com a propriedade de mesmo nome. A variável
   *Entrada do Atalho* chega vazia.
5. Em **App**, escreva o nome, por exemplo `WhatsApp`.

## Limites

- Se você fechar o app no seletor de apps, a pulseira para de receber avisos e comandos até ele ser aberto de novo.
- Com o app em segundo plano, a faixa no pulso se atualiza quando você abre ou usa a tela de música. O iOS não deixa
  o app acompanhar o Spotify o tempo todo.
- O volume pela pulseira é experimental e pode funcionar só com o app aberto.
- Capas de álbum e mostradores novos usam um tipo de Bluetooth que o iPhone não abre para apps.
- O iOS não deixa apps recusarem chamadas.

## Compilar

Cada mudança é compilada e testada num Mac do GitHub ([build.yml](.github/workflows/build.yml)). Num Mac:
`brew install xcodegen && xcodegen generate`, e abra o `MeuFit3.xcodeproj`. Os testes do núcleo rodam com
`cd Fit3Kit && swift test`.

## Créditos e licença

GPL-3.0. Este app existe graças a:

- [Lun0105/bringing_fit3_into_IOS](https://github.com/Lun0105/bringing_fit3_into_IOS): conexão, avisos, ícones e chamadas
- [Vinizera-ai/samsung-app-for-ios](https://github.com/Vinizera-ai/samsung-app-for-ios): mensagens de música
- [yuriyurin/Fit3-App](https://github.com/yuriyurin/Fit3-App): comportamento do player da pulseira
- [GokulArumugam/Fit3Bridge](https://github.com/GokulArumugam/Fit3Bridge): estudo do protocolo

Projeto independente, sem relação com a Samsung, a Apple ou o Spotify.
