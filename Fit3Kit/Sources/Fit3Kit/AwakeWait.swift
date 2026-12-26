// Meu Fit3 – app de iPhone para a Galaxy Fit3.
// SPDX-License-Identifier: GPL-3.0-only
import Foundation

/// Conta um prazo só com o app acordado, em passos de até 1 segundo.
///
/// O iOS congela o app em segundo plano, mas o relógio segue. Ao acordar, um prazo comum já venceu antes
/// de a resposta da pulseira, que ficou na fila, ser entregue. Um passo que demorou demais não conta.
public enum AwakeWait {
    public static func step(_ remaining: TimeInterval) -> TimeInterval { min(remaining, 1) }

    /// O que ainda falta depois de um passo que levou `took` segundos. Zero ou menos: venceu.
    public static func remaining(_ before: TimeInterval, step: TimeInterval, took: TimeInterval) -> TimeInterval {
        took > step + 2 ? max(before, 3) : before - step
    }
}
