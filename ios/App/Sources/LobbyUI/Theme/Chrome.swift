import SwiftUI
import UIKit

// Screen furniture: the loading-art background, the top bar, the bottom tabs, dialogs.
// Layout follows the mockups: backgrounds to the edges, everything else inside the safe
// area (59 pt top, 34 pt bottom on the iPhone 15), side margin 14 pt.

/// BAR's loading pictures (portrait strips made by scripts/lobby-assets.py).
enum BarBackground: Hashable {
    /// The launch screen: a different picture each launch, barely dimmed.
    case loading
    /// Home, Friends, Chat (mockups: loadingscreen_10, dim 0.42).
    case lobby
    /// Room, options, dialogs (loadingscreen_10, dim 0.38 and 0.35).
    case room
    /// Map picker (loadingscreen_8, dim 0.35).
    case maps
    /// Any of the packaged pictures, at a dim (1 = as is, 0 = black).
    case picture(Int, dim: Double)

    static let pictures = [1, 2, 3, 5, 7, 8, 10, 11]
    /// Chosen once per launch for the loading screen.
    static let launchPicture = pictures.randomElement() ?? 1

    var picture: (Int, Double) {
        switch self {
        case .loading: return (BarBackground.launchPicture, 0.92)
        case .lobby: return (10, 0.42)
        case .room: return (10, 0.38)
        case .maps: return (8, 0.35)
        case .picture(let n, let d): return (n, d)
        }
    }
}

struct BarBackgroundView: View {
    var style: BarBackground
    var body: some View {
        let (n, dim) = style.picture
        GeometryReader { g in
            BarArt.image("backgrounds/loadingscreen_\(n).jpg")
                .aspectRatio(contentMode: .fill)
                .frame(width: g.size.width, height: g.size.height)
                .clipped()
                .overlay(Color.black.opacity(1 - dim))
        }
        .ignoresSafeArea()
    }
}

/// A lobby screen: background art to the edges, content in the safe area with the side
/// margin. `BarScreen(background: .lobby) { BarHeader(...); ScrollView { ... } }`.
struct BarScreen<Content: View>: View {
    var background: BarBackground
    var content: Content

    init(background: BarBackground = .lobby, @ViewBuilder content: () -> Content) {
        self.background = background; self.content = content()
    }

    var body: some View {
        ZStack {
            BarBackgroundView(style: background)
            VStack(spacing: 0) { content }
                .padding(.horizontal, Bar.margin)
        }
    }
}

/// Top bar under the island: a small main window, title in Exo 2, a grey line under it,
/// optional buttons either side (Leave, Back, Options, the settings gear). With only one
/// side, pass it by label (`leading:` or `trailing:`): one unlabelled closure is ambiguous.
struct BarHeader<Leading: View, Trailing: View>: View {
    var title: String
    var sub: String?
    var leading: Leading
    var trailing: Trailing

    init(_ title: String, sub: String? = nil, @ViewBuilder leading: () -> Leading,
         @ViewBuilder trailing: () -> Trailing) {
        self.title = title; self.sub = sub; self.leading = leading(); self.trailing = trailing()
    }

    var body: some View {
        HStack(spacing: 10) {
            leading
            VStack(alignment: .leading, spacing: 0) {
                Text(title).barText(17, .heading).lineLimit(1).minimumScaleFactor(0.7)
                if let sub { Text(sub).barText(10.5, .regular, Bar.grey).lineLimit(1).minimumScaleFactor(0.8) }
            }
            Spacer(minLength: 0)
            trailing
        }
        .padding(.horizontal, 10)
        .frame(height: 46)
        .barWindow(small: true)
        .padding(.horizontal, -4)
        .padding(.top, 4)
    }
}

extension BarHeader where Leading == EmptyView {
    init(_ title: String, sub: String? = nil, @ViewBuilder trailing: () -> Trailing) {
        self.init(title, sub: sub, leading: { EmptyView() }, trailing: trailing)
    }
}

extension BarHeader where Trailing == EmptyView {
    init(_ title: String, sub: String? = nil, @ViewBuilder leading: () -> Leading) {
        self.init(title, sub: sub, leading: leading, trailing: { EmptyView() })
    }
}

extension BarHeader where Leading == EmptyView, Trailing == EmptyView {
    init(_ title: String, sub: String? = nil) {
        self.init(title, sub: sub, leading: { EmptyView() }, trailing: { EmptyView() })
    }
}

/// The small header button (Leave, Back, Options): simple skin, 30 pt tall.
struct BarHeaderButton: View {
    var title: String
    var kind: BarButtonKind = .simple
    var action: () -> Void
    init(_ title: String, kind: BarButtonKind = .simple, action: @escaping () -> Void) {
        self.title = title; self.kind = kind; self.action = action
    }
    var body: some View {
        Button(action: action) {
            Text(title).barText(12, .medium).padding(.horizontal, 14).frame(height: 30)
        }
        .buttonStyle(.bar(kind))
    }
}

/// The app's bottom tabs.
enum LobbyTab: String, CaseIterable, Hashable {
    case play = "Play", rooms = "Rooms", friends = "Friends", chat = "Chat"
    var icon: BarIconName {
        switch self {
        case .play: return .battle
        case .rooms: return .runningBattle
        case .friends: return .friend
        case .chat: return .link
        }
    }
}

/// Bottom tabs: Chobby's left menu buttons laid along the bottom, in a small window.
struct BarTabBar: View {
    @Binding var selection: LobbyTab
    var badges: [LobbyTab: Int] = [:]

    var body: some View {
        HStack(spacing: 4) {
            ForEach(LobbyTab.allCases, id: \.self) { t in
                let on = t == selection
                Button { selection = t } label: {
                    VStack(spacing: 2) {
                        BarIcon(t.icon, size: 20, alpha: on ? 1 : 0.7)
                        Text(t.rawValue).barText(10.5, .medium, on ? Bar.white : Bar.grey)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .overlay(alignment: .top) {
                        if let n = badges[t], n > 0 { BarBadge(n).offset(x: 20, y: 2) }
                    }
                }
                .buttonStyle(.bar(on ? .default : .simple, focused: on))
            }
        }
        .padding(.horizontal, 6)
        .padding(.vertical, 7)
        .frame(height: 58)
        .barWindow(small: true)
        .padding(.horizontal, -4)
        .padding(.bottom, 0)
    }
}

/// A dialog over a dimmed screen (the add-bot window, mockup 5): main window, title,
/// Cancel at the top right.
struct BarSheet<Content: View>: View {
    var title: String
    var onCancel: () -> Void
    var content: Content

    init(_ title: String, onCancel: @escaping () -> Void, @ViewBuilder content: () -> Content) {
        self.title = title; self.onCancel = onCancel; self.content = content()
    }

    var body: some View {
        ZStack {
            Color.black.opacity(0.55).ignoresSafeArea().onTapGesture(perform: onCancel)
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Text(title).barText(17, .heading)
                    Spacer()
                    BarButton("Cancel", size: 11.5, k: 0.85, height: 30, action: onCancel).frame(width: 72)
                }
                content
            }
            .padding(14)
            .barWindow()
            .padding(.horizontal, Bar.margin - 6)
        }
    }
}
