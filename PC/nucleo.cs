// Meu Fit3 – programa do computador que envia mostradores para a Galaxy Fit3.
// SPDX-License-Identifier: GPL-3.0-only
// Envia um mostrador para a Galaxy Fit3 por Bluetooth clássico, depois que o Meu Fit3 combinou a chegada.
using System; using System.Collections.Generic; using System.IO; using System.Linq; using System.Text; using System.Threading; using System.Threading.Tasks;
using Windows.Devices.Bluetooth; using Windows.Devices.Bluetooth.Advertisement; using Windows.Devices.Bluetooth.Rfcomm; using Windows.Networking.Sockets; using Windows.Storage.Streams; using Windows.Foundation;
public static class Enviar {
  const int Bloco = 39600;
  static readonly Guid Servico = new Guid("db764ac8-4b08-7f25-aafe-59d03c27bae3");
  public static Task<T> Tarefa<T>(IAsyncOperation<T> o) {
    var t = new TaskCompletionSource<T>();
    o.Completed = (x, e) => { if (e == AsyncStatus.Completed) t.TrySetResult(x.GetResults()); else if (e == AsyncStatus.Error) t.TrySetException(x.ErrorCode); else t.TrySetCanceled(); };
    return t.Task;
  }
  public static Task Tarefa(IAsyncAction o) {
    var t = new TaskCompletionSource<int>();
    o.Completed = (x, e) => { if (e == AsyncStatus.Completed) t.TrySetResult(0); else if (e == AsyncStatus.Error) t.TrySetException(x.ErrorCode); else t.TrySetCanceled(); };
    return t.Task;
  }
  public static Action<string> Avisa = t => { }; public static Action<int> Progresso = p => { };
  static void Diz(string t) { Avisa(t); }
  // Só escuta os anúncios; guarda o endereço num arquivo e mostra mascarado.
  public static int Procurar(int segundos, string arquivo) {
    var achada = new ManualResetEvent(false); ulong endereco = 0; string nome = "", tipo = "";
    var w = new BluetoothLEAdvertisementWatcher(); w.ScanningMode = BluetoothLEScanningMode.Active;
    w.Received += (s, e) => {
      string n = e.Advertisement.LocalName ?? "", l = n.ToLowerInvariant();
      if (!(l.Contains("fit3") || l.Contains("galaxy fit") || l.Contains("r390"))) return;
      endereco = e.BluetoothAddress; nome = n; tipo = (endereco >> 46) == 3 ? "pode ser aleatorio" : "publico"; achada.Set();
    };
    w.Start(); bool ok = achada.WaitOne(segundos * 1000); w.Stop();
    if (!ok) { Diz("pulseira nao encontrada em " + segundos + " s"); return 1; }
    File.WriteAllText(arquivo, endereco.ToString("X12"));
    string h = endereco.ToString("X12"); Diz("achada: " + nome.Split('(')[0].Trim() + " " + h.Substring(0, 4) + "..." + h.Substring(10) + " (" + tipo + ")"); return 0;
  }
  // A pulseira só abre a recepção quando o iPhone pede: tenta até ela atender.
  public static async Task<int> Mandar(ulong endereco, string arquivo, int segundos, Func<bool> parar = null) {
    byte[] dados = File.ReadAllBytes(arquivo); var fim = DateTime.Now.AddSeconds(segundos); string antes = "";
    while (DateTime.Now < fim && (parar == null || !parar())) {
      string agora;
      try {
        using (var d = await Tarefa(BluetoothDevice.FromBluetoothAddressAsync(endereco))) {
          if (d == null) agora = "o Windows nao abriu o aparelho";
          else {
            var r = await Tarefa(d.GetRfcommServicesForIdAsync(RfcommServiceId.FromUuid(Servico), BluetoothCacheMode.Uncached));
            if (r.Error != BluetoothError.Success) agora = "sem resposta: " + r.Error;
            else if (r.Services.Count == 0) agora = "respondeu, mas a recepcao esta fechada";
            else {
              Diz("recepcao aberta, conectando");
              using (var s = new StreamSocket()) {
                await Tarefa(s.ConnectAsync(r.Services[0].ConnectionHostName, r.Services[0].ConnectionServiceName, SocketProtectionLevel.BluetoothEncryptionAllowNullAuthentication));
                var f = new Fluxo(s); Transferir(f, f, Path.GetFileName(arquivo), dados);
              }
              return 0;
            }
          }
        }
      } catch (Exception e) { agora = "falhou: " + e.GetBaseException().Message.Trim(); }
      if (agora != antes) { Diz(agora); antes = agora; }
      await Task.Delay(1500);
    }
    Diz("desisti depois de " + segundos + " s"); return 1;
  }
  public static void Transferir(Stream le, Stream escreve, string nome, byte[] dados) {
    Comando(le, escreve, Encoding.ASCII.GetBytes("30"), "300");
    Comando(le, escreve, Encoding.ASCII.GetBytes("33bin,/user/wf/" + nome + "," + dados.Length), "330");
    int blocos = Math.Max(1, (dados.Length + Bloco - 1) / Bloco), marca = 0;
    for (int i = 0; i < blocos; i++) {
      int n = Math.Min(Bloco, dados.Length - i * Bloco); var b = new byte[n + 4];
      Array.Copy(dados, i * Bloco, b, 0, n); uint c = Crc(dados, i * Bloco, n);
      for (int k = 0; k < 4; k++) b[n + k] = (byte)(c >> (8 * k));
      int vezes = 0;
      while (Comando(le, escreve, b, "310", "311") == "311") if (++vezes > 10) throw new IOException("bloco " + i + " recusado 10 vezes");
      int p = (i + 1) * 100 / blocos; Progresso(p); if (p / 10 > marca) { marca = p / 10; Diz("enviado " + p + "%"); }
    }
    Comando(le, escreve, Encoding.ASCII.GetBytes("32"), "320"); Thread.Sleep(250);
    Comando(le, escreve, Encoding.ASCII.GetBytes("34"), "340"); Diz("arquivo entregue");
  }
  static string Comando(Stream le, Stream escreve, byte[] manda, params string[] espera) {
    escreve.Write(manda, 0, manda.Length); escreve.Flush();
    string visto = ""; var buf = new byte[256]; var fim = DateTime.Now.AddSeconds(20);
    while (true) {
      var t = le.ReadAsync(buf, 0, buf.Length); if (!t.Wait(Math.Max(1, (int)(fim - DateTime.Now).TotalMilliseconds))) throw new IOException("a pulseira parou de responder, esperava " + espera[0]);
      if (t.Result <= 0) throw new IOException("a pulseira fechou, esperava " + espera[0]);
      visto += Encoding.ASCII.GetString(buf, 0, t.Result);
      foreach (var e in espera) if (visto.Contains(e)) return e;
      if (visto.Contains("error") || visto.Length > 64) throw new IOException("resposta inesperada: " + visto.Trim());
    }
  }
  static uint Crc(byte[] d, int o, int n) { uint c = 0xffffffff; for (int i = o; i < o + n; i++) { c ^= d[i]; for (int k = 0; k < 8; k++) c = (c & 1) != 0 ? (c >> 1) ^ 0xedb88320 : c >> 1; } return ~c; }
}

// O soquete do Windows visto como um Stream comum.
class Fluxo : Stream {
  readonly DataReader le; readonly DataWriter escreve;
  public Fluxo(StreamSocket s) { le = new DataReader(s.InputStream); le.InputStreamOptions = InputStreamOptions.Partial; escreve = new DataWriter(s.OutputStream); }
  public override async Task<int> ReadAsync(byte[] b, int o, int n, CancellationToken c) {
    uint q = await Enviar.Tarefa(le.LoadAsync((uint)n)); var x = new byte[q]; le.ReadBytes(x); Array.Copy(x, 0, b, o, (int)q); return (int)q;
  }
  public override int Read(byte[] b, int o, int n) { return ReadAsync(b, o, n, CancellationToken.None).GetAwaiter().GetResult(); }
  public override void Write(byte[] b, int o, int n) { var x = new byte[n]; Array.Copy(b, o, x, 0, n); escreve.WriteBytes(x); Enviar.Tarefa(escreve.StoreAsync()).GetAwaiter().GetResult(); }
  public override void Flush() { }
  public override bool CanRead { get { return true; } } public override bool CanWrite { get { return true; } } public override bool CanSeek { get { return false; } }
  public override long Length { get { throw new NotSupportedException(); } } public override long Position { get { throw new NotSupportedException(); } set { throw new NotSupportedException(); } }
  public override long Seek(long o, SeekOrigin w) { throw new NotSupportedException(); } public override void SetLength(long v) { throw new NotSupportedException(); }
}


