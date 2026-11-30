import SwiftUI
import UIKit

/// Why the game screen can no longer play: shown over the game with a way out, so a
/// player whose link to the host has gone is never left on a screen that ignores them.
/// docs/ios-app.md, Lost connection.
enum LostReason: Equatable {
    /// The engine gave up on the host: its own timeout, or (iOS engines with Recoil
    /// `net-0002`) the host kept sending but stopped acknowledging anything we sent.
    case disconnected
    /// As above, after iOS had suspended the app for longer than the host waits.
    case awayTooLong(seconds: Int)
    /// The host ended our part in the game (kick, timeout on its side, shut down).
    case removed(String)
    /// The lobby says this room's game is over while we still sit in it: the game on
    /// screen is stale (the host never drops a silent player before the start).
    case gameOver

    var title: String {
        switch self {
        case .disconnected, .removed: return "Disconnected from the game"
        case .awayTooLong: return "You were away too long"
        case .gameOver: return "This game has ended"
        }
    }

    var detail: String {
        switch self {
        case .disconnected:
            return "The connection to the host was lost."
        case .awayTooLong(let s):
            return "BAR was paused for \(s / 60 > 0 ? "\(s / 60) min \(s % 60) s" : "\(s) s"), and the host stopped hearing from you."
        case .removed(let why):
            return why.isEmpty ? "The host removed you from the game." : "The host said: \(why)"
        case .gameOver:
            return "The room's game is no longer running."
        }
    }

    /// Joining the same game again makes sense: the host may still run it.
    var canRejoin: Bool { self != .gameOver }
}

/// Before the start, Rejoin is not offered: the host drops the old connection when the
/// new one comes in, and BAR ends a game whose player leaves before the start (seen on a
/// test host, run `netlost-a`). The room starts a new one instead.


struct LostGameView: View {
    var reason: LostReason
    /// The game had started (a sim frame was seen): Rejoin can work.
    var started: Bool
    var busy: Bool
    var rejoin: () -> Void
    var leave: () -> Void

    var body: some View {
        ZStack {
            Color.black.opacity(0.55).ignoresSafeArea()
            VStack(spacing: 14) {
                Text(reason.title.uppercased()).barText(17, .heading, Bar.gold)
                    .multilineTextAlignment(.center)
                Text(reason.detail + (started || reason == .gameOver ? "" : " The game had not started, so the room can start it again."))
                    .barText(13.5, .regular)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
                if busy {
                    Text("Leaving the game…").barText(12.5, .medium, Bar.grey)
                        .frame(height: Bar.primaryTouch)
                } else {
                    HStack(spacing: 12) {
                        if reason.canRejoin && started {
                            Button(action: rejoin) {
                                Text("Rejoin").barText(14, .medium)
                                    .frame(maxWidth: .infinity, minHeight: Bar.primaryTouch)
                            }
                            .buttonStyle(.bar(.positive))
                        }
                        Button(action: leave) {
                            Text("Back to lobby").barText(14, .medium)
                                .frame(maxWidth: .infinity, minHeight: Bar.primaryTouch)
                        }
                        .buttonStyle(.bar(reason.canRejoin && started ? .button : .positive))
                    }
                }
            }
            .padding(.horizontal, 26).padding(.vertical, 22)
            .frame(maxWidth: 420)
            .barWindow()
            .padding(.horizontal, 24)
        }
        .preferredColorScheme(.dark)
    }
}
