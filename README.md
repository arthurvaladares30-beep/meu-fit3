# Meu Fit3

App de iPhone para a pulseira Samsung Galaxy Fit3 (SM-R390), em português.

- **Música:** tocar, pausar, avançar e voltar no Spotify pela pulseira, com o nome da faixa no pulso.
- **Avisos:** WhatsApp, Instagram, Mensagens e outros aparecem na pulseira, pelo app Atalhos (iOS 27).
- **Agenda:** os eventos do iPhone e do Google Agenda no app Calendário da pulseira (em teste).
- **Claude:** pergunta pela pulseira com frases prontas e recebe a resposta nela. Vai por uma tarefa na nuvem do Claude,
  que responde com o iPhone bloqueado (em teste), ou pelo app Atalhos e o app do Claude. Os avisos do Claude Duet chegam
  em partes curtas.
- **Mostradores:** troca entre os que já estão na pulseira e mostra o catálogo da Samsung com imagens, lido da internet.
- **Clima:** a previsão de onde você está ou da cidade que escolher, do [Open-Meteo](https://open-meteo.com) (em teste).
- **Achar:** a pulseira toca o iPhone, e o iPhone toca a pulseira (em teste).
- **Chamadas:** a pulseira vibra quando o iPhone toca. O iOS não informa quem está ligando.

Precisa de iOS 17 ou mais novo. Os avisos de outros apps precisam do iOS 27, e a música, do Spotify Premium.

> Versão inicial. A conexão, os avisos e as chamadas vêm de um projeto testado com uma pulseira real.
> O controle do Spotify passou só por testes automáticos.

## Instalar pelo Windows

O app não está na App Store. Você instala com o seu Apple ID gratuito, e ele vale por **7 dias**. Depois
é só instalar de novo por cima: nada se perde. A versão instalada aparece no app, em **Ajustes** (a engrenagem).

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

1. Em **Atalhos > Automações**, toque em **+**. Abre um atalho novo.
2. Na busca de ações, digite `notificação` e adicione a opção da categoria **Automação** que fala em receber uma
   notificação. Escolha o app.
3. Deixe a automação ligada e desligue o aviso ao executar.
4. Busque `Fit3` e adicione a ação **Mostrar no Fit3**.
5. Em **Título**, escolha a variável **Notificação**, toque nela de novo e troque para *Título*. Em **Mensagem**, faça
   o mesmo com *Mensagem*. A variável *Entrada do Atalho* chega vazia.
6. Em **App**, escreva o nome, por exemplo `WhatsApp`.

No iOS 26 ou mais antigo, esse gatilho só existe para SMS, iMessage e e-mail.

## Limites

- Se você fechar o app no seletor de apps, a pulseira para de receber avisos e comandos até ele ser aberto de novo.
- Com o app em segundo plano, a faixa no pulso se atualiza quando você abre ou usa a tela de música. O iOS não deixa
  o app acompanhar o Spotify o tempo todo.
- A agenda vai do Calendário do iPhone para a pulseira: ao conectar, ao abrir o app e de tempos em tempos em segundo
  plano, na hora que o iOS deixar. As tarefas do Google não passam para o Calendário do iPhone.
- O volume pela pulseira é experimental e pode funcionar só com o app aberto.
- Capas de álbum e mostradores novos usam um tipo de Bluetooth que o iPhone não abre para apps. Para instalar um
  mostrador, um computador com Windows por perto envia o arquivo: o programa está em [`PC`](PC).
- Com a música pausada e o iPhone bloqueado, o iOS pode pôr o Spotify para dormir. Aí só o app Atalhos o acorda: ligue
  **Acordar o Spotify pelo Atalhos** em **Música**.
- O iOS não deixa apps recusarem chamadas.

## Compilar

Cada mudança é compilada e testada num Mac do GitHub ([build.yml](.github/workflows/build.yml)). Num Mac:
`bash .github/projeto.sh`, e abra o `MeuFit3.xcodeproj`. Os testes do núcleo rodam com
`cd Fit3Kit && swift test`.

## Créditos e licença

GPL-3.0. Este app existe graças a:

- [Lun0105/bringing_fit3_into_IOS](https://github.com/Lun0105/bringing_fit3_into_IOS): conexão, avisos, ícones e chamadas
- [Vinizera-ai/samsung-app-for-ios](https://github.com/Vinizera-ai/samsung-app-for-ios): mensagens de música
- [yuriyurin/Fit3-App](https://github.com/yuriyurin/Fit3-App): comportamento do player, clima e mostradores
- [GokulArumugam/Fit3Bridge](https://github.com/GokulArumugam/Fit3Bridge): estudo do protocolo

Projeto independente, sem relação com a Samsung, a Apple ou o Spotify.
