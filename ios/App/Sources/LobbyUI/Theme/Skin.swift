import SwiftUI
import UIKit

// Chili's drawing: a skin image cut into nine slices (corners kept, edges and middle
// stretched) and multiplied by the control's colour. Tile sizes and colours are the
// skin's (armada blues/skin.lua); `k` is how big a source pixel draws, in the mockups'
// pixels (3 per point), exactly as lobby_ui.py's nine() and tint().

/// A skin image with its nine slice tile sizes (left, top, right, bottom, source pixels).
struct SkinPart: Hashable {
    var file: String
    var tiles: (CGFloat, CGFloat, CGFloat, CGFloat)

    static func == (a: SkinPart, b: SkinPart) -> Bool { a.file == b.file && a.tiles == b.tiles }
    func hash(into h: inout Hasher) { h.combine(file) }

    static let mainWindow = SkinPart(file: "tech_mainwindow_cool.png", tiles: (64, 256, 64, 256))
    static let mainWindowSmall = SkinPart(file: "tech_mainwindow_cool_small.png", tiles: (76, 40, 76, 40))
    static let panelBg = SkinPart(file: "panel2_bg.png", tiles: (14, 14, 14, 14))
    static let panelBorder = SkinPart(file: "panel2_border.png", tiles: (2, 2, 2, 2))
    static let editBorder = SkinPart(file: "editbox_border.png", tiles: (2, 2, 2, 2))
    static let checkOn = SkinPart(file: "tech_checkbox_checked.png", tiles: (3, 3, 3, 3))
    static let checkOff = SkinPart(file: "tech_checkbox_unchecked.png", tiles: (3, 3, 3, 3))
    static let progressEmpty = SkinPart(file: "tech_progressbar_empty.png", tiles: (10, 10, 10, 10))
    static let progressFull = SkinPart(file: "tech_progressbar_full.png", tiles: (10, 10, 10, 10))
    static let combo = SkinPart(file: "combobox_ctrl.png", tiles: (22, 22, 48, 22))
    static let comboWindow = SkinPart(file: "combobox_wnd.png", tiles: (2, 2, 2, 2))
    static let track = SkinPart(file: "trackbar.png", tiles: (10, 14, 10, 14))
    static let line = SkinPart(file: "tech_line.png", tiles: (0, 0, 0, 0))
    static let lineVertical = SkinPart(file: "tech_line_vert.png", tiles: (0, 0, 0, 0))
    static let startBox = SkinPart(file: "tech_startboxwindow.png", tiles: (2, 2, 2, 2))

    /// A skin file's tile sizes, for the stand-in drawn when the art is not there yet.
    static func tiles(of file: String) -> (CGFloat, CGFloat, CGFloat, CGFloat) {
        let known: [SkinPart] = [.mainWindow, .mainWindowSmall, .panelBg, .panelBorder, .editBorder, .checkOn, .checkOff,
                                 .progressEmpty, .progressFull, .combo, .comboWindow, .track, .line, .lineVertical, .startBox]
        if let p = known.first(where: { $0.file == file }) { return p.tiles }
        if file.hasPrefix("tech_button_small2") { return (22, 22, 22, 22) }
        if file.hasPrefix("tech_button") { return (20, 20, 20, 20) }
        return (4, 4, 4, 4)
    }
}

/// RGBA 0 to 1, as skin.lua writes colours.
struct SkinColour: Hashable {
    var r: Double, g: Double, b: Double, a: Double
    init(_ r: Double, _ g: Double, _ b: Double, _ a: Double = 1) { self.r = r; self.g = g; self.b = b; self.a = a }
    static let white = SkinColour(1, 1, 1, 1)
}

final class SliceCache {
    static let shared = SliceCache()
    private var pieces: [SkinPart: [CGImage?]] = [:]
    private var sizes: [SkinPart: CGSize] = [:]
    private let lock = NSLock()

    /// Drops the cut images: the art changed (fetched on first launch).
    func clear() {
        lock.lock(); defer { lock.unlock() }
        pieces = [:]
        sizes = [:]
    }

    func get(_ p: SkinPart) -> ([CGImage?], CGSize)? {
        lock.lock(); defer { lock.unlock() }
        if let c = pieces[p], let s = sizes[p] { return (c, s) }
        guard let cg = BarArt.uiImage("skin/" + p.file)?.cgImage else { return nil }
        let sw = CGFloat(cg.width), sh = CGFloat(cg.height)
        let (l, t, r, b) = p.tiles
        let xs = [0, l, sw - r, sw], ys = [0, t, sh - b, sh]
        var out: [CGImage?] = []
        for j in 0..<3 {
            for i in 0..<3 {
                let rect = CGRect(x: xs[i], y: ys[j], width: xs[i + 1] - xs[i], height: ys[j + 1] - ys[j])
                out.append(rect.width > 0 && rect.height > 0 ? cg.cropping(to: rect) : nil)
            }
        }
        pieces[p] = out
        sizes[p] = CGSize(width: sw, height: sh)
        return (out, sizes[p]!)
    }
}

/// One skin image drawn as Chili draws it into the space it is given.
struct NineSlice: View {
    var part: SkinPart
    /// Mockup scale: a source pixel draws k mockup pixels (3 per point).
    var k: CGFloat = 1
    var tint: SkinColour = .white

    init(_ part: SkinPart, k: CGFloat = 1, tint: SkinColour = .white) {
        self.part = part; self.k = k; self.tint = tint
    }

    @Environment(\.displayScale) private var scale

    var body: some View {
        Canvas { ctx, size in
            guard let (pieces, _) = SliceCache.shared.get(part) else { return }
            let s = scale
            let w = (size.width * s).rounded(), h = (size.height * s).rounded()
            let (l, t, r, b) = part.tiles
            let u = k * s / 3
            var kl = l * u, kt = t * u, kr = r * u, kb = b * u
            let f = min(1, w / max(kl + kr, 1), h / max(kt + kb, 1))
            kl = (kl * f).rounded(); kt = (kt * f).rounded(); kr = (kr * f).rounded(); kb = (kb * f).rounded()
            let xs = [0, kl, w - kr, w].map { $0 / s }, ys = [0, kt, h - kb, h].map { $0 / s }
            for j in 0..<3 {
                for i in 0..<3 {
                    guard let p = pieces[j * 3 + i] else { continue }
                    let rect = CGRect(x: xs[i], y: ys[j], width: xs[i + 1] - xs[i], height: ys[j + 1] - ys[j])
                    guard rect.width > 0, rect.height > 0 else { continue }
                    ctx.draw(Image(decorative: p, scale: 1), in: rect)
                }
            }
        }
        .colorMultiply(Color(.sRGB, red: tint.r, green: tint.g, blue: tint.b, opacity: 1))
        .opacity(tint.a)
        .allowsHitTesting(false)
    }
}

// MARK: - Windows and panels

extension View {
    /// skin.main_window (tech_mainwindow_cool) behind this view, or main_window_small.
    func barWindow(small: Bool = false) -> some View {
        background(small ? NineSlice(.mainWindowSmall, k: 0.75) : NineSlice(.mainWindow, k: 0.42))
    }

    /// skin.overlay_panel / scrollpanel: dark panel with a faint border (chat, option lists).
    func barPanel(_ tint: SkinColour = SkinColour(0.1, 0.1, 0.1, 0.7)) -> some View {
        background(ZStack {
            NineSlice(.panelBg, k: 1, tint: tint)
            NineSlice(.panelBorder, k: 1.5, tint: SkinColour(1, 1, 1, 0.25))
        })
    }

    /// A button's skin behind a view that is not a Button (list rows, cards, chips).
    func barButtonBackground(_ kind: BarButtonKind = .simple, focused: Bool = false, k: CGFloat? = nil) -> some View {
        background(BarButtonSkin(kind: kind, focused: focused, k: k))
    }
}

// MARK: - Buttons

/// The skin's button classes, as Chobby uses them (lobby_ui.py BUTTONS).
enum BarButtonKind: Hashable {
    /// skin.button: grey, plain.
    case button
    /// Bright, with the blue caps: actions (Invite, Join, Change map, Done).
    case link
    /// Dark: most buttons, list rows, unselected tabs.
    case simple
    /// Red: Ignore, Reset.
    case negative
    /// Green: Accept, Ready, Add.
    case positive
    /// Dark and plain: the selected tab, chip or row (with focused: the blue frame).
    case `default`
    /// Yellow.
    case ready

    struct Spec {
        var bk: String, fg: String, tiles: (CGFloat, CGFloat, CGFloat, CGFloat)
        var background: SkinColour, border: SkinColour, focus: SkinColour
        var k: CGFloat
    }

    var spec: Spec {
        let dark = "tech_button_dark_small_bk.png", alt = "tech_button_bright_small_alt_fg.png"
        let t: (CGFloat, CGFloat, CGFloat, CGFloat) = (20, 20, 20, 20)
        switch self {
        case .button:
            return Spec(bk: "tech_button_small2_bk.png", fg: "tech_button_small2_fg.png", tiles: (22, 22, 22, 22),
                        background: SkinColour(0.55, 0.55, 0.55, 0.935), border: SkinColour(1, 1, 1, 0),
                        focus: SkinColour(0.15, 0.65, 0.85, 0.9), k: 1.0)
        case .link:
            return Spec(bk: "tech_button_bright_small_bk.png", fg: "tech_button_bright_small_fg.png", tiles: t,
                        background: SkinColour(0.75, 0.75, 0.75, 0.65), border: SkinColour(0.5, 0.5, 0.5, 0.15),
                        focus: SkinColour(0.15, 0.58, 0.90, 0.9), k: 1.15)
        case .simple:
            return Spec(bk: dark, fg: "tech_button_dark_small_fg.png", tiles: t,
                        background: SkinColour(0.70, 0.70, 0.75, 0.65), border: SkinColour(0.40, 0.40, 0.50, 0.15),
                        focus: SkinColour(0.05, 0.58, 1.0, 0.8), k: 1.15)
        case .negative:
            return Spec(bk: dark, fg: alt, tiles: t,
                        background: SkinColour(1.0, 0.45, 0.55, 0.95), border: SkinColour(1.0, 0.0, 0.0, 0.67),
                        focus: SkinColour(1.0, 0.1, 0.1, 1.0), k: 1.15)
        case .positive:
            return Spec(bk: dark, fg: alt, tiles: t,
                        background: SkinColour(0.45, 1.0, 0.55, 0.75), border: SkinColour(0.0, 1.0, 0.0, 0.67),
                        focus: SkinColour(0.1, 1.0, 0.1, 1.0), k: 1.15)
        case .default:
            return Spec(bk: dark, fg: alt, tiles: t,
                        background: SkinColour(0.20, 0.20, 0.2, 0.65), border: SkinColour(0.40, 0.40, 0.50, 0.15),
                        focus: SkinColour(0.05, 0.55, 1.0, 0.8), k: 1.15)
        case .ready:
            return Spec(bk: dark, fg: alt, tiles: t,
                        background: SkinColour(0.85, 0.8, 0.55, 0.75), border: SkinColour(0.8, 0.8, 0.0, 0.67),
                        focus: SkinColour(1.0, 1.0, 0.1, 1.0), k: 1.15)
        }
    }
}

/// A button's two layers: the background image tinted, then the frame tinted by the
/// border colour, or the focus colour when focused.
struct BarButtonSkin: View {
    var kind: BarButtonKind
    var focused = false
    var k: CGFloat? = nil
    var pressed = false

    var body: some View {
        let s = kind.spec
        let kk = k ?? s.k
        ZStack {
            NineSlice(SkinPart(file: s.bk, tiles: s.tiles), k: kk, tint: s.background)
            NineSlice(SkinPart(file: s.fg, tiles: s.tiles), k: kk, tint: focused || pressed ? s.focus : s.border)
            if pressed { Color.white.opacity(0.08) }
        }
    }
}

/// `Button { } label: { }.buttonStyle(.bar(.link))`: any label on a skin button.
struct BarButtonStyle: ButtonStyle {
    var kind: BarButtonKind = .simple
    var focused = false
    var k: CGFloat? = nil
    @Environment(\.isEnabled) private var enabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .background(BarButtonSkin(kind: kind, focused: focused, k: k, pressed: configuration.isPressed))
            .opacity(enabled ? 1 : 0.45)
            .contentShape(Rectangle())
    }
}

extension ButtonStyle where Self == BarButtonStyle {
    static func bar(_ kind: BarButtonKind = .simple, focused: Bool = false, k: CGFloat? = nil) -> BarButtonStyle {
        BarButtonStyle(kind: kind, focused: focused, k: k)
    }
}
