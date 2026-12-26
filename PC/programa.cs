// Meu Fit3 – programa do computador que envia mostradores para a Galaxy Fit3.
// SPDX-License-Identifier: GPL-3.0-only
// Programa do PC para o Meu Fit3: recebe do iPhone, pelo Wi-Fi de casa, qual mostrador instalar, baixa do
// acervo público e envia para a pulseira por Bluetooth. Só aceita número de mostrador, nada mais.
using System; using System.Collections.Generic; using System.Drawing; using System.IO; using System.Net; using System.Net.Sockets; using System.Runtime.InteropServices; using System.Text; using System.Text.RegularExpressions; using System.Threading; using System.Windows.Forms;
static class Programa {
  const string Acervo = "https://pedrodesanti.github.io/fit3-archive/stock/"; const string Tipo = "_meufit3._tcp";
  static readonly string Pasta = Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData), "MeuFit3");
  static Label estado; static TextBox historia; static Form janela; static readonly object vez = new object(); static bool simulado; static IntPtr registro;
  [DllImport("dnssd.dll")] static extern int DNSServiceRegister(out IntPtr r, uint flags, uint iface, byte[] nome, string tipo, string dominio, string host, ushort porta, ushort txtLen, byte[] txt, IntPtr cb, IntPtr ctx);
  [DllImport("dnssd.dll")] static extern void DNSServiceRefDeallocate(IntPtr r);
  [STAThread] static void Main(string[] a) {
    bool unico; using (var m = new Mutex(true, "MeuFit3NoPC", out unico)) {
      if (!unico) { MessageBox.Show("O Meu Fit3 já está aberto neste computador.", "Meu Fit3"); return; }
      simulado = a.Length > 0 && a[0] == "teste"; Directory.CreateDirectory(Pasta);
      ServicePointManager.SecurityProtocol |= SecurityProtocolType.Tls12;
      Application.EnableVisualStyles(); Montar();
      Enviar.Avisa = Conta;
      new Thread(Atender) { IsBackground = true }.Start();
      Application.Run(janela); if (registro != IntPtr.Zero) DNSServiceRefDeallocate(registro);
    }
  }
  static void Montar() {
    janela = new Form { Text = "Meu Fit3 no computador", ClientSize = new Size(460, 300), FormBorderStyle = FormBorderStyle.FixedSingle, MaximizeBox = false, StartPosition = FormStartPosition.CenterScreen, BackColor = Color.White, Font = new Font("Segoe UI", 10f) };
    estado = new Label { Left = 20, Top = 18, Width = 420, Height = 56, Font = new Font("Segoe UI", 13f), Text = "Preparando" };
    var dica = new Label { Left = 20, Top = 76, Width = 420, Height = 44, ForeColor = Color.FromArgb(90, 90, 90), Text = "Deixe esta janela aberta e a pulseira por perto. No iPhone, escolha o mostrador no Meu Fit3." };
    historia = new TextBox { Left = 20, Top = 128, Width = 420, Height = 152, Multiline = true, ReadOnly = true, ScrollBars = ScrollBars.Vertical, BackColor = Color.White, BorderStyle = BorderStyle.FixedSingle, TabStop = false };
    janela.Controls.AddRange(new Control[] { estado, dica, historia });
  }
  static void NaTela(Action f) { try { if (janela.IsHandleCreated) janela.BeginInvoke(f); } catch (InvalidOperationException) { } }
  static void Mostra(string t) { NaTela(() => estado.Text = t); Conta(t); }
  static void Conta(string t) { string l = DateTime.Now.ToString("HH:mm:ss") + "  " + t; NaTela(() => historia.AppendText(l + "\r\n")); try { File.AppendAllText(Path.Combine(Pasta, "registro.txt"), DateTime.Now.ToString("dd/MM ") + l + "\r\n"); } catch (IOException) { } }
  static void Atender() {
    while (!janela.IsHandleCreated) Thread.Sleep(50);
    TcpListener l;
    try { l = new TcpListener(simulado ? IPAddress.Loopback : IPAddress.Any, simulado ? 5397 : 5398); l.Start(); } catch (SocketException e) { Mostra("Não deu para abrir a conexão: " + e.Message); return; }
    ushort p = (ushort)((IPEndPoint)l.LocalEndpoint).Port;
    int erro = simulado ? 0 : DNSServiceRegister(out registro, 0, 0, null, Tipo, null, null, (ushort)IPAddress.HostToNetworkOrder((short)p), 0, null, IntPtr.Zero, IntPtr.Zero);
    Mostra("Pronto. Esperando o iPhone"); Conta("Endereço deste computador: " + Endereco());
    if (erro != 0) Conta("A busca automática não funcionou (" + erro + "). No iPhone, digite o endereço acima");
    while (true) { var c = l.AcceptTcpClient(); new Thread(() => { try { using (c) Conversa(c); } catch (Exception e) { Conta("Conversa interrompida: " + e.GetBaseException().Message); } }) { IsBackground = true }.Start(); }
  }
  // O endereço no Wi-Fi de casa. Só consulta a rota: nada é enviado.
  static string Endereco() { try { using (var u = new Socket(AddressFamily.InterNetwork, SocketType.Dgram, ProtocolType.Udp)) { u.Connect("192.0.2.1", 9); return ((IPEndPoint)u.LocalEndPoint).Address.ToString(); } } catch (SocketException) { return "sem rede"; } }
  // Uma linha do iPhone, "INSTALAR 92", e linhas de resposta: TAMANHO n, PROGRESSO n, ENTREGUE ou ERRO texto.
  static void Conversa(TcpClient c) {
    c.ReceiveTimeout = 15000; c.SendTimeout = 10000; var s = c.GetStream(); var linha = new StringBuilder();
    for (int b; linha.Length < 40 && (b = s.ReadByte()) >= 0 && b != '\n';) linha.Append((char)b);
    var m = Regex.Match(linha.ToString().Trim(), @"^INSTALAR (\d{1,5})$"); if (!m.Success) return;
    int n = int.Parse(m.Groups[1].Value); bool caiu = false;
    Action<string> diz = t => { try { var b = Encoding.UTF8.GetBytes(t + "\n"); lock (s) s.Write(b, 0, b.Length); } catch (IOException) { caiu = true; } catch (ObjectDisposedException) { caiu = true; } };
    if (!Monitor.TryEnter(vez)) { diz("ERRO O computador já está enviando outro mostrador"); return; }
    try {
      string nome = "SM-R390_" + n.ToString("00000") + "_256x402.bin", arq = Path.Combine(Pasta, nome), ende = Path.Combine(Pasta, "pulseira.txt");
      Mostra("Baixando o mostrador " + n);
      try { if (!File.Exists(arq)) { using (var w = new WebClient()) w.DownloadFile(Acervo + nome, arq + ".parte"); File.Move(arq + ".parte", arq); } }
      catch (WebException) { Mostra("Não deu para baixar o mostrador " + n); diz("ERRO O computador não conseguiu baixar este mostrador"); return; }
      if (!simulado && !File.Exists(ende)) { Mostra("Falta achar a pulseira"); diz("ERRO O computador ainda não conhece a sua pulseira"); return; }
      diz("TAMANHO " + new FileInfo(arq).Length); Mostra("Combinando com a pulseira");
      Enviar.Progresso = p => { diz("PROGRESSO " + p); NaTela(() => estado.Text = "Enviando para a pulseira: " + p + "%"); };
      Func<bool> parar = () => { diz("ESPERANDO"); try { if (c.Client.Poll(0, SelectMode.SelectRead) && c.Client.Available == 0) caiu = true; } catch (SocketException) { caiu = true; } catch (ObjectDisposedException) { caiu = true; } return caiu; };
      int r;
      if (simulado) { using (var t = new TcpClient("127.0.0.1", 5399)) { parar(); Enviar.Transferir(t.GetStream(), t.GetStream(), nome, File.ReadAllBytes(arq)); r = 0; } }
      else r = Enviar.Mandar(Convert.ToUInt64(File.ReadAllText(ende).Trim(), 16), arq, 300, parar).GetAwaiter().GetResult();
      if (r == 0) { diz("ENTREGUE"); Mostra("Mostrador " + n + " enviado"); }
      else if (caiu) Mostra("O iPhone cancelou"); else { diz("ERRO A pulseira não abriu a recepção para o computador"); Mostra("A pulseira não abriu a recepção"); }
    } catch (Exception e) { diz("ERRO O envio parou no meio. Tente de novo"); Mostra("O envio parou: " + e.GetBaseException().Message.Trim()); }
    finally { Enviar.Progresso = p => { }; Monitor.Exit(vez); }
  }
}

