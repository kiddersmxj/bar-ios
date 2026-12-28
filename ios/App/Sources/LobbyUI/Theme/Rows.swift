import SwiftUI
import UIKit

// List rows and chips as the mockups draw them.

/// A list row on the simple button skin (rooms, friends, requests). Content is laid out
/// by the caller; the row only gives the skin, padding and a tap.
struct BarListRow<Content: View>: View {
    var kind: BarButtonKind = .simple
    var focused = false
    var height: CGFloat? = nil
    var action: (() -> Void)?
    var content: Content

    init(kind: BarButtonKind = .simple, focused: Bool = false, height: CGFloat? = nil,
         action: (() -> Void)? = nil, @ViewBuilder content: () -> Content) {
        self.kind = kind; self.focused = focused; self.height = height; self.action = action
        self.content = content()
    }

    var body: some View {
        let inner = HStack(spacing: 0) { content }
            .padding(.horizontal, 10)
            .frame(maxWidth: .infinity, minHeight: height ?? 42, maxHeight: height, alignment: .leading)
        if let action {
            Button(action: action) { inner }.buttonStyle(.bar(kind, focused: focused, k: 1.0))
        } else {
            inner.barButtonBackground(kind, focused: focused, k: 1.0)
        }
    }
}

/// Rank picture with the presence icon at its lower right (friends list, chips).
struct RankPresenceIcon: View {
    var rank: Int
    var presence: BarPresence?
    var size: CGFloat = 22
    var alpha: Double = 1

    var body: some View {
        BarIcon(.rank(rank), size: size, alpha: alpha)
            .overlay(alignment: .bottomTrailing) {
                if let presence { BarIcon(.status(presence), size: size * 0.55).offset(x: size * 0.25, y: size * 0.2) }
            }
    }
}

/// One line of a team list, as Chobby's battle room draws a user (mockup 3): team colour
/// bar, rank or robot, name, crown for the boss, "(you)", "PC", the bot's profile on a
/// second line, drag grip, faction picture, ready tick or cross.
struct PlayerRow: View {
    var name: String
    var rank: Int = 1
    /// Faction by factions.json side index.
    var side: Int? = 0
    /// nil: no ready mark (bots, spectators).
    var ready: Bool? = nil
    var boss = false
    /// A bot's profile line ("Hard | Balanced"); the row shows the robot icon.
    var bot: String? = nil
    var teamColour: Color? = nil
    var you = false
    var pc = false
    /// Lacks the room's game or map (Chobby's download mark).
    var unsynced = false
    /// Spectators: dimmed.
    var dim = false
    /// Held for a drag: focus frame and shadow.
    var lifted = false
    var showHandle = true
    var height: CGFloat = Bar.rowHeight

    var body: some View {
        let a = dim ? 0.45 : 1.0
        HStack(spacing: 0) {
            BarIcon(bot != nil ? .robot : .rank(rank), size: 20, alpha: a)
                .padding(.leading, 8)
            VStack(alignment: .leading, spacing: -1) {
                HStack(spacing: 6) {
                    Text(name).barText(13, .medium, Bar.white.opacity(a)).lineLimit(1)
                    if you { Text("(you)").barText(10.5, .regular, Bar.grey) }
                    if boss { BarIcon(.boss, size: 16, alpha: a) }
                    if pc { Text("PC").barText(9.5, .medium, Bar.pc) }
                    if unsynced { BarIcon(.download, size: 15, alpha: a).accessibilityLabel("Downloading the game") }
                }
                if let bot { Text(bot).barText(10, .regular, Bar.grey).lineLimit(1) }
            }
            .padding(.leading, 6)
            Spacer(minLength: 4)
            if showHandle { DragHandle().padding(.trailing, 12) }
            if let side { BarIcon(.faction(side), size: 20, alpha: a) }
            if let ready {
                BarIcon(.ready(ready), size: 22, alpha: a).padding(.leading, 6)
            }
        }
        .padding(.trailing, 8)
        .frame(height: height)
        .overlay(alignment: .leading) {
            if let teamColour {
                Rectangle().fill(teamColour).frame(width: 2.5).padding(.vertical, 6).padding(.leading, 3)
            }
        }
        // Ready players' rows light green (the skin's positive class); your own row
        // carries the focus frame, green when ready, blue when not.
        .barButtonBackground(lifted ? .default : ready == true ? .positive : .simple, focused: lifted || you, k: 0.9)
        .shadow(color: lifted ? Color.black.opacity(0.67) : Color.clear, radius: lifted ? 4 : 0, y: lifted ? 2 : 0)
    }
}

/// Drag grip: the skin's own vertical tech lines.
struct DragHandle: View {
    var body: some View {
        HStack(spacing: 1.8) {
            ForEach(0..<3, id: \.self) { _ in NineSlice(.lineVertical, k: 1).frame(width: 1.2, height: 14) }
        }
    }
}

/// Where a dragged row would land: Chobby's startbox frame in the focus blue.
struct DropSlot: View {
    var label = "Drop to move here"
    var height: CGFloat = Bar.rowHeight
    var body: some View {
        Text(label).barText(11.5, .medium, Color(r: 140, g: 200, b: 255))
            .frame(maxWidth: .infinity).frame(height: height)
            .background(NineSlice(.startBox, k: 2, tint: SkinColour(0.15, 0.65, 1.0, 0.9)))
    }
}

/// A friend chip (Home, Friends online): rank with presence, name.
struct FriendChip: View {
    var name: String
    var rank: Int
    var presence: BarPresence
    var action: () -> Void = {}

    var body: some View {
        Button(action: action) {
            HStack(spacing: 8) {
                RankPresenceIcon(rank: rank, presence: presence, size: 20)
                Text(name).barText(12.5, .medium).lineLimit(1)
            }
            .padding(.leading, 7).padding(.trailing, 14)
            .frame(height: 38)
        }
        .buttonStyle(.bar(.simple, k: 0.85))
    }
}

/// Team colour square after a team heading.
struct TeamSquare: View {
    var allyTeam: Int
    var body: some View { Rectangle().fill(Bar.team(allyTeam)).frame(width: 8, height: 8) }
}
