import BarContent
import SwiftUI

/// "Preparing textures": the phone converting a new game's or map's textures
/// (PhoneTextures), drawn like a room's download so it reads as the download's last
/// step. Nothing when idle.
struct TexturePanel: View {
    var textures = PhoneTextures.shared

    var body: some View {
        if let p = textures.progress {
            VStack(spacing: 6) {
                HStack(alignment: .firstTextBaseline) {
                    Text(p.job == "BAR's textures" ? "Preparing the game's textures" : "Preparing the map's textures")
                        .barText(12.5, .heading, Bar.gold).lineLimit(1)
                    Spacer(minLength: 0)
                    Text("\(Int(p.fraction * 100))%").barText(11.5, .medium)
                }
                BarProgress(fraction: p.fraction, height: 14)
                HStack(spacing: 8) {
                    Text(p.job == "BAR's textures" ? "\(p.done.formatted()) of \(p.total.formatted()), once per BAR update"
                                                  : "\(p.job): \(p.done) of \(p.total)")
                        .barText(10.5, .regular, Bar.grey).lineLimit(1).minimumScaleFactor(0.8)
                    Spacer(minLength: 0)
                }
            }
            .padding(.horizontal, 12).padding(.vertical, 10)
            .barWindow(small: true)
            .padding(.top, 6)
            .transition(.opacity)
        }
    }
}
