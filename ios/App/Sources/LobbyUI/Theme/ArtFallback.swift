// SPDX-License-Identifier: GPL-2.0-or-later
import UIKit

// Plain stand-ins for BAR's lobby art, drawn in code, for a build that fetches the art on
// first launch and has none yet (offline, or the fetch failed; docs/lobby.md). They keep
// the Armada Blues look with its colours, the bundled fonts and system symbols: dark navy
// windows with a blue edge, blue-grey button faces the skin's tints colour as usual,
// gradients for the pictures. None of it is BAR's art.
enum ArtFallback {
    // Armada Blues, from the skin's colours.
    static let navyTop = UIColor(red: 22 / 255, green: 40 / 255, blue: 66 / 255, alpha: 1)
    static let navyBottom = UIColor(red: 5 / 255, green: 10 / 255, blue: 20 / 255, alpha: 1)
    static let window = UIColor(red: 14 / 255, green: 24 / 255, blue: 40 / 255, alpha: 0.94)
    static let edge = UIColor(red: 70 / 255, green: 120 / 255, blue: 180 / 255, alpha: 1)
    static let face = UIColor(red: 120 / 255, green: 150 / 255, blue: 190 / 255, alpha: 1)
    static let faceLow = UIColor(red: 70 / 255, green: 95 / 255, blue: 130 / 255, alpha: 1)
    static let frame = UIColor(red: 215 / 255, green: 230 / 255, blue: 255 / 255, alpha: 1)
    static let focus = UIColor(red: 38 / 255, green: 166 / 255, blue: 255 / 255, alpha: 1)
    static let green = UIColor(red: 100 / 255, green: 230 / 255, blue: 100 / 255, alpha: 1)
    static let red = UIColor(red: 255 / 255, green: 90 / 255, blue: 90 / 255, alpha: 1)
    static let orange = UIColor(red: 255 / 255, green: 180 / 255, blue: 90 / 255, alpha: 1)
    static let gold = UIColor(red: 255 / 255, green: 215 / 255, blue: 100 / 255, alpha: 1)
    static let grey = UIColor(red: 150 / 255, green: 170 / 255, blue: 200 / 255, alpha: 1)

    /// The stand-in for an art path.
    static func image(_ path: String) -> UIImage {
        let name = (path as NSString).lastPathComponent
        if path.hasPrefix("skin/") { return skin(name) }
        if path.hasSuffix(".jpg") {
            return gradient(path.hasPrefix("backgrounds/") ? CGSize(width: 90, height: 160) : CGSize(width: 120, height: 80))
        }
        if path == "logo/headinglarge.png" { return heading() }
        if path.hasPrefix("logo/") { return mark() }
        let (symbol, colour) = symbolFor(path)
        return self.symbol(symbol, colour)
    }

    private static func render(_ size: CGSize, opaque: Bool = false, _ draw: (CGContext) -> Void) -> UIImage {
        let f = UIGraphicsImageRendererFormat()
        f.scale = 1
        f.opaque = opaque
        return UIGraphicsImageRenderer(size: size, format: f).image { draw($0.cgContext) }
    }

    /// A picture's place: the navy gradient.
    static func gradient(_ size: CGSize) -> UIImage {
        render(size, opaque: true) { c in
            let g = CGGradient(colorsSpace: nil, colors: [navyTop.cgColor, navyBottom.cgColor] as CFArray, locations: [0, 1])!
            c.drawLinearGradient(g, start: .zero, end: CGPoint(x: size.width * 0.3, y: size.height), options: [])
        }
    }

    /// The game's name in Exo 2 where BAR's heading logo would be.
    static func heading() -> UIImage {
        let size = CGSize(width: 960, height: 333)
        return render(size) { _ in
            let p = NSMutableParagraphStyle()
            p.alignment = .center
            let shadow = NSShadow()
            shadow.shadowColor = UIColor.black.withAlphaComponent(0.8)
            shadow.shadowOffset = CGSize(width: 0, height: 4)
            shadow.shadowBlurRadius = 8
            let line = { (text: String, size: CGFloat, colour: UIColor, y: CGFloat) in
                NSAttributedString(string: text, attributes: [.font: UIFont.bar(size, .heading), .foregroundColor: colour,
                                                              .paragraphStyle: p, .kern: size * 0.08, .shadow: shadow])
                    .draw(in: CGRect(x: 0, y: y, width: 960, height: size * 1.4))
            }
            line("BEYOND", 96, .white, 40)
            line("ALL REASON", 96, frame, 160)
        }
    }

    /// A plain ring and dot for a logo's place.
    static func mark() -> UIImage {
        render(CGSize(width: 96, height: 96)) { c in
            c.setStrokeColor(focus.cgColor)
            c.setLineWidth(8)
            c.strokeEllipse(in: CGRect(x: 10, y: 10, width: 76, height: 76))
            c.setFillColor(frame.cgColor)
            c.fillEllipse(in: CGRect(x: 36, y: 36, width: 24, height: 24))
        }
    }

    /// A system symbol, in a colour, on a clear square.
    static func symbol(_ name: String, _ colour: UIColor) -> UIImage {
        let cfg = UIImage.SymbolConfiguration(pointSize: 44, weight: .semibold)
        guard let s = UIImage(systemName: name, withConfiguration: cfg)?.withTintColor(colour, renderingMode: .alwaysOriginal) else {
            return mark()
        }
        return render(CGSize(width: 64, height: 64)) { _ in
            let f = min(56 / s.size.width, 56 / s.size.height, 1)
            let w = s.size.width * f, h = s.size.height * f
            s.draw(in: CGRect(x: (64 - w) / 2, y: (64 - h) / 2, width: w, height: h))
        }
    }

    static func symbolFor(_ path: String) -> (String, UIColor) {
        let n = ((path as NSString).lastPathComponent as NSString).deletingPathExtension
        switch n {
        case "online": return ("circle.fill", green)
        case "away": return ("moon.fill", orange)
        case "offline": return ("circle", grey)
        case "ingame", "playing", "runningbattle": return ("play.circle.fill", focus)
        case "battle": return ("square.grid.2x2.fill", face)
        case "spectating": return ("eye.fill", grey)
        case "ready": return ("checkmark.circle.fill", green)
        case "unready": return ("xmark.circle.fill", red)
        case "boss-icon": return ("crown.fill", gold)
        case "partyinvite": return ("envelope.fill", frame)
        case "settings": return ("gearshape.fill", frame)
        case "download", "downloadnotready": return ("arrow.down.circle.fill", frame)
        case "downloadready": return ("checkmark.circle", green)
        case "link", "external-website": return ("arrow.up.right.square", frame)
        case "lock": return ("lock.fill", frame)
        case "key": return ("key.fill", frame)
        case "connecting": return ("arrow.triangle.2.circlepath", focus)
        case "mute": return ("speaker.slash.fill", grey)
        case "ignored", "blocked": return ("nosign", red)
        case "solo": return ("person.fill", frame)
        case "minimapnotfound": return ("map", grey)
        case "robot": return ("cpu", face)
        case "friend": return ("person.2.fill", focus)
        case "player": return ("person.fill", frame)
        case "moderator": return ("shield.fill", gold)
        case "armada": return ("shield.lefthalf.filled", UIColor(red: 0, green: 145 / 255, blue: 1, alpha: 1))
        case "cortex": return ("shield.lefthalf.filled", red)
        case "legion": return ("shield.lefthalf.filled", green)
        case "random": return ("questionmark.circle.fill", frame)
        case "gametype_raptors": return ("ant.fill", orange)
        case "gametype_scavengers": return ("gearshape.2.fill", grey)
        default:
            if path.hasPrefix("ranks/") { return ("chevron.up.circle.fill", gold) }
            if n.hasPrefix("startboxsplit") { return ("square.split.2x1", frame) }
            return ("circle.fill", grey)
        }
    }

    // MARK: Skin

    /// A skin image's stand-in, sized past its nine slice tiles so the slices cut cleanly.
    static func skin(_ file: String) -> UIImage {
        let tiles = SkinPart.tiles(of: file)
        let w = max(tiles.0 + tiles.2 + 8, 24), h = max(tiles.1 + tiles.3 + 8, 24)
        let size = CGSize(width: w, height: h)
        let r = CGRect(origin: .zero, size: size)
        let corner = max(2, min(min(tiles.0, tiles.1), 24) * 0.35)
        switch file {
        case "tech_mainwindow_cool.png", "tech_mainwindow_cool_small.png", "tech_overlaywindow.png":
            // The window: dark navy, a blue edge, a brighter line along the top.
            return render(size) { c in
                let path = UIBezierPath(roundedRect: r.insetBy(dx: 2, dy: 2), cornerRadius: corner)
                c.setFillColor(window.cgColor)
                c.addPath(path.cgPath); c.fillPath()
                c.setStrokeColor(edge.cgColor); c.setLineWidth(3)
                c.addPath(path.cgPath); c.strokePath()
                c.setFillColor(focus.withAlphaComponent(0.8).cgColor)
                c.fill(CGRect(x: tiles.0 * 0.5, y: 2, width: w - tiles.0, height: 3))
            }
        case "tech_line.png":
            return render(CGSize(width: 24, height: 3)) { c in c.setFillColor(edge.cgColor); c.fill(CGRect(x: 0, y: 1, width: 24, height: 1)) }
        case "tech_line_vert.png":
            return render(CGSize(width: 3, height: 24)) { c in c.setFillColor(edge.cgColor); c.fill(CGRect(x: 1, y: 0, width: 1, height: 24)) }
        case "tech_progressbar_full.png", "tech_checkbox_checked.png":
            return render(size) { c in
                let path = UIBezierPath(roundedRect: r.insetBy(dx: 1, dy: 1), cornerRadius: corner)
                c.setFillColor(focus.cgColor); c.addPath(path.cgPath); c.fillPath()
                c.setStrokeColor(frame.cgColor); c.setLineWidth(1); c.addPath(path.cgPath); c.strokePath()
            }
        case "trackbar_thumb.png", "tech_scrollbar_knob.png":
            return render(CGSize(width: 8, height: 22)) { c in
                c.setFillColor(frame.cgColor)
                c.addPath(UIBezierPath(roundedRect: CGRect(x: 0, y: 0, width: 8, height: 22), cornerRadius: 3).cgPath); c.fillPath()
            }
        case "combobox_ctrl_arrow.png":
            return symbol("chevron.down", frame)
        case "star_on.png":
            return symbol("star.fill", gold)
        case "star_off.png":
            return symbol("star", grey)
        default:
            if file.contains("_fg") || file.contains("border") || file == "combobox_wnd.png" || file == "tech_startboxwindow.png"
                || file == "tech_checkbox_unchecked.png" {
                // A frame: the skin's tint colours it.
                return render(size) { c in
                    c.setStrokeColor(frame.cgColor); c.setLineWidth(max(1, min(tiles.0, tiles.1) * 0.12))
                    c.addPath(UIBezierPath(roundedRect: r.insetBy(dx: 1, dy: 1), cornerRadius: corner).cgPath); c.strokePath()
                }
            }
            // A face: a blue-grey gradient the skin's tint colours.
            return render(size) { c in
                c.addPath(UIBezierPath(roundedRect: r.insetBy(dx: 1, dy: 1), cornerRadius: corner).cgPath)
                c.clip()
                let g = CGGradient(colorsSpace: nil, colors: [face.cgColor, faceLow.cgColor] as CFArray, locations: [0, 1])!
                c.drawLinearGradient(g, start: .zero, end: CGPoint(x: 0, y: h), options: [])
            }
        }
    }
}
