import CoreText
import SwiftUI
import UIKit

// BAR lobby skin for SwiftUI: Chobby's Armada Blues, as the lobby mockups drew it. Every
// lobby screen builds from these pieces and nothing else: no system list styles, no grey
// translucent boxes. Detail and the rules: docs/lobby.md.
//
// API at a glance (all sizes in points; the mockups' numbers carry over one to one):
//
//   Metrics      Bar.margin (14), Bar.rowHeight (34), Bar.touch (30) / Bar.primaryTouch (44)
//   Colours      Bar.white, .grey, .dim, .gold, .green, .red, .orange, .focus, .link,
//                .heading, .subheading, Bar.team(i), Bar.chatName(i)
//   Fonts        Font.bar(size, .regular | .medium | .heading)   Poppins, Poppins Medium, Exo 2
//   Text         Text("x").barText(13, .medium, Bar.grey)        font, colour and Chobby's shadow
//   Art          BarArt.image("images/ready.png"), BarIcon(.rank(6), size: 22), BarIcon(.status(.online))
//                BarIcon(.faction(side)), BarIcon(.robot), BarIcon(.boss), BarIcon(.ready(true))
//   Skin         NineSlice(.buttonDarkBk, k: 1.15, tint: ...)  the raw Chili nine slice
//                .barWindow(small:)  .barPanel()  .barButtonBackground(.simple, focused:, k:)
//   Controls     BarButton("Ready", kind: .positive, icon: .ready(true), focused: true) { }
//                Button { } label: { ... }.buttonStyle(.bar(.simple, k: 0.9))
//                BarCheckbox(isOn:), BarSlider(value:, in:, step:), BarProgress(fraction),
//                BarCombo(selection:, options:), BarEditBox("Search maps", text:), BarLine(),
//                BarHeading("Rooms", extra: "3 open"), BarBadge(2), BarSegment (chip tabs)
//   Chrome       BarScreen(background: .lobby) { ... }  full-bleed BAR loading art, dimmed
//                BarHeader(title:, sub:, leading:, trailing:)   top bar window
//                BarTabBar(selection:, badges:)                 bottom tabs (Play, Rooms, Friends, Chat)
//                BarSheet(title:, onCancel:) { ... }            the add-bot style dialog
//   Rows         PlayerRow(...)  BarListRow { ... }  FriendChip(...)  RankPresenceIcon(...)  DragHandle()  DropSlot()
//
// Screens get the app through @EnvironmentObject LobbyApp (LobbyUI/Shell/LobbyApp.swift).

/// Colours and metrics from the skin and Chobby's configuration.
enum Bar {
    static let margin: CGFloat = 14
    static let rowHeight: CGFloat = 34
    static let rowGap: CGFloat = 4
    /// Smallest touch target, and the one for primary actions (docs/lobby.md).
    static let touch: CGFloat = 30
    static let primaryTouch: CGFloat = 44

    static let white = Color.white
    /// Chobby's dim text {0.5 .. 0.65}.
    static let grey = Color(r: 160, g: 160, b: 160)
    /// Third line of a row ("boss ollie, unranked"), offline names.
    static let dim = Color(r: 150, g: 150, b: 150)
    /// BAR highlight: changed options, TIP.
    static let gold = Color(r: 255, g: 215, b: 100)
    /// Under a changed option: "BAR default 2000".
    static let goldDim = Color(r: 170, g: 150, b: 100)
    static let green = Color(r: 100, g: 230, b: 100)
    static let red = Color(r: 255, g: 90, b: 90)
    /// Warnings and running games: "Phones may slow this", "in game 14:02".
    static let orange = Color(r: 255, g: 180, b: 90)
    /// skin.general.focusColor {0.15, 0.65, 1.0}.
    static let focus = Color(r: 38, g: 166, b: 255)
    /// Text links: "Create room", "Certified".
    static let link = Color(r: 120, g: 190, b: 255)
    /// "PC" next to a name.
    static let pc = Color(r: 150, g: 200, b: 255, a: 230)
    /// Section headings (Exo 2, upper case).
    static let heading = Color(r: 255, g: 255, b: 255, a: 235)
    /// Small headings inside a panel: GAMEPLAY, RESOURCES.
    static let subheading = Color(r: 150, g: 170, b: 200)
    /// Unread badges.
    static let badge = Color(r: 220, g: 40, b: 40)

    /// BAR team colours, by ally team.
    static func team(_ i: Int) -> Color { teamColours[((i % 4) + 4) % 4] }
    static let teamColours = [Color(r: 0, g: 145, b: 255), Color(r: 255, g: 60, b: 40),
                              Color(r: 40, g: 210, b: 60), Color(r: 255, g: 200, b: 0)]
    /// Name colours in chat, by a stable hash of the name.
    static func chatName(_ name: String) -> Color {
        let cols = [Color(r: 130, g: 190, b: 255), Color(r: 255, g: 140, b: 110), Color(r: 130, g: 230, b: 130),
                    Color(r: 230, g: 190, b: 110), Color(r: 200, g: 150, b: 255), Color(r: 110, g: 220, b: 220)]
        let h = name.unicodeScalars.reduce(UInt32(5381)) { ($0 &* 33) &+ $1.value }
        return cols[Int(h % UInt32(cols.count))]
    }
}

extension Color {
    init(r: Double, g: Double, b: Double, a: Double = 255) {
        self.init(.sRGB, red: r / 255, green: g / 255, blue: b / 255, opacity: a / 255)
    }
}

// MARK: - Fonts

enum BarFace {
    /// Poppins Regular, Chobby's font.
    case regular
    /// Poppins Medium: names, button labels, tab labels.
    case medium
    /// Exo 2 Semi Bold, BAR's heading face: titles, section headings, big buttons.
    case heading

    var postScriptName: String {
        switch self {
        case .regular: return "Poppins-Regular"
        case .medium: return "Poppins-Medium"
        case .heading: return "Exo2-SemiBold"
        }
    }
}

extension Font {
    /// The lobby's fonts at a fixed size (the skin is drawn to fixed sizes, like Chobby).
    static func bar(_ size: CGFloat, _ face: BarFace = .regular) -> Font {
        .custom(face.postScriptName, fixedSize: size)
    }
}

extension UIFont {
    static func bar(_ size: CGFloat, _ face: BarFace = .regular) -> UIFont {
        UIFont(name: face.postScriptName, size: size) ?? .systemFont(ofSize: size)
    }
}

/// Chobby draws its fonts with a shadow: 2 px down and right at 3 px per point, blurred.
struct BarTextShadow: ViewModifier {
    var on = true
    func body(content: Content) -> some View {
        if on {
            content.shadow(color: .black.opacity(0.78), radius: 0.6, x: 0.67, y: 0.67)
        } else {
            content
        }
    }
}

extension View {
    /// Font, colour and shadow in one: `Text("ollie").barText(13, .medium)`.
    func barText(_ size: CGFloat, _ face: BarFace = .regular, _ colour: Color = Bar.white,
                 shadow: Bool = true) -> some View {
        font(.bar(size, face)).foregroundStyle(colour).modifier(BarTextShadow(on: shadow))
    }
}

// MARK: - Art

/// The lobby's art, `Bar.app/Lobby/<path>` (Resources/Lobby, made by
/// scripts/lobby-assets.py; sources.tsv there says where each file came from). A build
/// made with BAR_ART_AT_RUNTIME carries only the fonts and tips there and fetches the art
/// on first launch into Application Support (RuntimeArt); until then each image is a
/// plain stand-in (ArtFallback).
enum BarArt {
    static let root = Bundle.main.resourceURL!.appendingPathComponent("Lobby", isDirectory: true)
    private static let cache = NSCache<NSString, UIImage>()
    private static let lock = NSLock()
    nonisolated(unsafe) private static var fetched: URL?
    nonisolated(unsafe) private static var standIns: [String: UIImage] = [:]

    /// Where the art is read from after the bundle: the fetched art's directory.
    static func useFetched(_ dir: URL?) {
        lock.lock()
        fetched = dir
        standIns = [:]
        lock.unlock()
        cache.removeAllObjects()
        SliceCache.shared.clear()
    }

    /// The file for an art path: the bundle's, else the fetched copy, else nil.
    static func url(_ path: String) -> URL? {
        let b = root.appendingPathComponent(path)
        if FileManager.default.fileExists(atPath: b.path) { return b }
        lock.lock(); let f = fetched; lock.unlock()
        if let f {
            let u = f.appendingPathComponent(path)
            if FileManager.default.fileExists(atPath: u.path) { return u }
        }
        return nil
    }

    /// The image for an art path, or its stand-in when the art is not there.
    static func uiImage(_ path: String) -> UIImage? {
        if let i = cache.object(forKey: path as NSString) { return i }
        if let u = url(path), let i = UIImage(contentsOfFile: u.path) {
            cache.setObject(i, forKey: path as NSString)
            return i
        }
        lock.lock(); defer { lock.unlock() }
        if let s = standIns[path] { return s }
        if !RuntimeArt.enabled { AppLog.write("lobby art missing: \(path)") }
        let s = ArtFallback.image(path)
        standIns[path] = s
        return s
    }

    /// A resizable SwiftUI image of an art file, or of its stand-in.
    static func image(_ path: String) -> Image {
        uiImage(path).map { Image(uiImage: $0).resizable() } ?? Image(uiImage: UIImage()).resizable()
    }

    private static var fontsDone = false
    /// Registers Poppins and Exo 2 for this process. Called once at launch.
    static func registerFonts() {
        guard !fontsDone else { return }
        fontsDone = true
        for f in ["poppins-regular.otf", "poppins-medium.otf", "exo2-semibold.otf", "exo2-regular.otf"] {
            var err: Unmanaged<CFError>?
            if !CTFontManagerRegisterFontsForURL(root.appendingPathComponent("fonts/" + f) as CFURL, .process, &err) {
                AppLog.write("lobby font \(f): \(err?.takeRetainedValue().localizedDescription ?? "not registered")")
            }
        }
    }
}

/// Chobby's icons, by meaning.
enum BarIconName: Hashable {
    /// Chobby's rank pictures, ranks/<n>.png, 1 to 21. BAR's rank r (User.rank, 0 to 7) is r + 1.
    case rank(Int)
    case robot, friend, boss, settings, partyInvite, download, link, lock, key, spectating
    case status(BarPresence)
    /// ready.png (green tick) or unready.png (red cross).
    case ready(Bool)
    /// By factions.json's side index (Armada 0, Cortex 1, Random 2, Legion 3).
    case faction(Int)
    /// By name: armada, cortex, legion, random.
    case factionNamed(String)
    case raptors, scavengers
    /// Chobby's tab and list pictures.
    case battle, runningBattle
    /// A packaged file, for anything else in Resources/Lobby.
    case file(String)

    var path: String {
        switch self {
        case .rank(let n): return "ranks/\(min(max(n, 1), 21)).png"
        case .robot: return "ranks/robot.png"
        case .friend: return "ranks/friend.png"
        case .boss: return "images/boss-icon.png"
        case .settings: return "images/settings.png"
        case .partyInvite: return "images/partyinvite.png"
        case .download: return "images/download.png"
        case .link: return "images/link.png"
        case .lock: return "images/lock.png"
        case .key: return "images/key.png"
        case .spectating: return "images/spectating.png"
        case .status(let p): return p.path
        case .ready(let r): return r ? "images/ready.png" : "images/unready.png"
        case .faction(let side): return "sidepics/\(BarIconName.factions[min(max(side, 0), 3)]).png"
        case .factionNamed(let n): return "sidepics/\(n.lowercased()).png"
        case .raptors: return "images/gametype_raptors.png"
        case .scavengers: return "images/gametype_scavengers.png"
        case .battle: return "images/battle.png"
        case .runningBattle: return "images/runningbattle.png"
        case .file(let p): return p
        }
    }
    /// factions.json order.
    static let factions = ["armada", "cortex", "random", "legion"]
}

/// Chobby's presence icons (docs/lobby.md).
enum BarPresence: Hashable {
    case online, inRoom, playing, away, offline, spectating
    var path: String {
        switch self {
        case .online: return "images/online.png"
        case .inRoom: return "images/battle.png"
        case .playing: return "images/ingame.png"
        case .away: return "images/away.png"
        case .offline: return "images/offline.png"
        case .spectating: return "images/spectating.png"
        }
    }
}

/// One of Chobby's icons at a size, optionally dimmed (offline rows, spectators).
struct BarIcon: View {
    var name: BarIconName
    var size: CGFloat = 20
    var height: CGFloat? = nil
    var alpha: Double = 1
    init(_ name: BarIconName, size: CGFloat = 20, height: CGFloat? = nil, alpha: Double = 1) {
        self.name = name; self.size = size; self.height = height; self.alpha = alpha
    }
    var body: some View {
        BarArt.image(name.path).interpolation(.high).frame(width: size, height: height ?? size).opacity(alpha)
    }
}
