// Meu Fit3 – app de iPhone para a Galaxy Fit3.
// SPDX-License-Identifier: GPL-3.0-only
import Fit3Kit
import SwiftUI

/// A Fit3 desenhada com o que está no pulso agora. A tela tem a proporção real, 256 × 402.
struct BandPreview: View {
    let nowPlaying: NowPlaying?
    let connected: Bool

    var body: some View {
        GeometryReader { area in
            let width = area.size.width
            ZStack {
                strap(width: width)
                watch(width: width)
            }
        }
        .aspectRatio(0.5, contentMode: .fit)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(description)
    }

    private var description: String {
        guard connected else { return "Pulseira desconectada" }
        guard let nowPlaying else { return "Pulseira conectada" }
        return "Na pulseira: \(nowPlaying.title), \(nowPlaying.isPlaying ? "tocando" : "pausada")"
    }

    private func strap(width: CGFloat) -> some View {
        LinearGradient(colors: [Color(white: 0.16), Color(white: 0.24), Color(white: 0.16)],
                       startPoint: .leading, endPoint: .trailing)
            .frame(width: width * 0.72)
            .mask {
                LinearGradient(stops: [.init(color: .clear, location: 0), .init(color: .black, location: 0.12),
                                       .init(color: .black, location: 0.88), .init(color: .clear, location: 1)],
                               startPoint: .top, endPoint: .bottom)
            }
    }

    private func watch(width: CGFloat) -> some View {
        let screen = CGSize(width: width * 0.86, height: width * 0.86 * 402 / 256)
        return RoundedRectangle(cornerRadius: width * 0.24, style: .continuous)
            .fill(LinearGradient(colors: [Color(white: 0.82), Color(white: 0.62), Color(white: 0.74)],
                                 startPoint: .topLeading, endPoint: .bottomTrailing))
            .frame(width: width, height: screen.height + width * 0.14)
            .overlay {
                RoundedRectangle(cornerRadius: width * 0.18, style: .continuous)
                    .fill(.black)
                    .frame(width: screen.width, height: screen.height)
                    .overlay { content(width: width).padding(width * 0.1).opacity(connected ? 1 : 0.35) }
            }
    }

    @ViewBuilder private func content(width: CGFloat) -> some View {
        if connected, let nowPlaying {
            VStack(alignment: .leading, spacing: width * 0.03) {
                Text(nowPlaying.title).font(.system(size: width * 0.13, weight: .semibold)).lineLimit(2)
                Text(nowPlaying.artist).font(.system(size: width * 0.1)).foregroundStyle(.white.opacity(0.7)).lineLimit(1)
                Spacer(minLength: 0)
                Image(systemName: nowPlaying.isPlaying ? "pause.fill" : "play.fill")
                    .font(.system(size: width * 0.24))
                    .foregroundStyle(Color("Lume"))
                    .frame(maxWidth: .infinity)
                Spacer(minLength: 0)
            }
            .foregroundStyle(.white)
        } else {
            TimelineView(.everyMinute) { timeline in
                VStack(spacing: 0) {
                    Text(timeline.date, format: .dateTime.hour(.twoDigits(amPM: .omitted)))
                    Text(timeline.date, format: .dateTime.minute(.twoDigits))
                }
                .font(.system(size: width * 0.38, weight: .medium).monospacedDigit())
                .foregroundStyle(connected ? Color("Lume") : .white)
            }
        }
    }
}
