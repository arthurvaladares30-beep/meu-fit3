# Meu Fit3 no computador

Envia para a Galaxy Fit3 o mostrador escolhido no app do iPhone. Precisa de Windows 10 ou 11 com Bluetooth, no mesmo
Wi-Fi do iPhone e perto da pulseira.

1. Clique com o botão direito em `compilar.ps1` e escolha **Executar com o PowerShell**. Ele gera `MeuFit3-PC.exe` com o
   compilador que já vem no Windows.
2. O endereço Bluetooth da pulseira fica em `%LOCALAPPDATA%\MeuFit3\pulseira.txt`, só com os 12 caracteres. Ele ainda
   não é procurado sozinho.
3. Abra o programa e deixe a janela aberta. No iPhone, escolha o mostrador e toque em **Instalar na pulseira**.

O programa escuta na porta 5398 e só aceita o número de um mostrador. O arquivo vem do mesmo acervo público que o app
usa, e nenhum arquivo da Samsung fica neste repositório.
