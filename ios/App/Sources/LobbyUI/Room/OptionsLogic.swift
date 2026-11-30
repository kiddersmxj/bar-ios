import BarLobby
import Foundation

// Game options generated from the game's modoptions.lua (modoptions.json), as BAR's
// lobbies show them: sections in BAR's order, rows by type, lock and unlock lists, and
// what differs from BAR's defaults (docs/lobby-design.md, Game options).

struct OptionsState {
    let data: ModOptions
    /// The room's script tags: only what differs from the defaults.
    var values: [String: String]

    /// Sections BAR's lobbies hide outside dev mode, besides those marked hidden.
    static let devSections: Set<String> = ["dev", "mapmetadata", "options_cheats", "modes"]
    /// Shown only while that AI is in the room.
    static let pveSections: [String: String] = ["raptor_defense_options": "RaptorsAI",
                                                "scav_defense_options": "ScavengersAI"]

    /// Tabs in BAR's order (by weight, highest first; unweighted after), the PvE tabs
    /// only when their AI is present, Cheats only when one is set.
    func sections(bots: [BattleBot]) -> [ModOptionSection] {
        let present = Set(bots.map(\.shortName))
        let shown = data.sections.filter { s in
            // Cheats only when the room already has one set, so every change is reachable.
            (s.key == "options_cheats" ? !changed(in: s.key).isEmpty : !s.hidden && !Self.devSections.contains(s.key))
                && (Self.pveSections[s.key].map(present.contains) ?? true)
                && data.options.contains { $0.section == s.key && $0.visible && $0.isSetting }
        }
        return shown.enumerated().sorted { a, b in
            let wa = a.element.weight ?? -.infinity, wb = b.element.weight ?? -.infinity
            return wa != wb ? wa > wb : a.offset < b.offset
        }.map(\.element)
    }

    func value(_ o: ModOption) -> String { values[o.key] ?? o.def?.scriptValue ?? "" }
    func defaultValue(_ o: ModOption) -> String { o.def?.scriptValue ?? "" }

    func isChanged(_ o: ModOption) -> Bool {
        guard o.isSetting, let v = values[o.key] else { return false }
        let d = defaultValue(o)
        if o.type == .number, let a = Double(v), let b = Double(d) { return abs(a - b) > 1e-9 }
        if o.type == .bool { return Self.truthy(v) != Self.truthy(d) }
        return v != d
    }

    static func truthy(_ s: String) -> Bool { s == "1" || s.lowercased() == "true" }

    func changed(in section: String? = nil) -> [ModOption] {
        data.options.filter { $0.isSetting && (section == nil || $0.section == section) && isChanged($0) }
    }

    /// Keys a lock or unlock list hides right now. A bool shows its `unlock` list when on
    /// and its `lock` list when off; a list shows the chosen item's `unlock` and hides its
    /// `lock` and every other item's `unlock`. A hidden controller hides what it controls.
    func hiddenKeys() -> Set<String> {
        var hidden = Set<String>()
        var changed = true
        while changed {
            changed = false
            for o in data.options where o.isSetting && o.visible {
                let hide: [String]
                if hidden.contains(o.key) {
                    let all = (o.lock ?? []) + (o.unlock ?? []) + (o.items ?? []).flatMap { ($0.lock ?? []) + ($0.unlock ?? []) }
                    hide = all
                } else if o.type == .bool {
                    hide = Self.truthy(value(o)) ? (o.lock ?? []) : (o.unlock ?? [])
                } else if o.type == .list, let items = o.items {
                    let chosen = items.first { $0.key == value(o) }
                    let shown = Set(chosen?.unlock ?? [])
                    hide = (chosen?.lock ?? []) + items.flatMap { $0.unlock ?? [] }.filter { !shown.contains($0) }
                } else { continue }
                for k in hide where k != o.key && !hidden.contains(k) { hidden.insert(k); changed = true }
            }
        }
        return hidden
    }

    /// The rows of one tab: visible entries not hidden by a lock, layout kept in place,
    /// no separator at the top or twice in a row.
    func rows(in section: String) -> [ModOption] {
        let hidden = hiddenKeys()
        var out: [ModOption] = []
        for o in data.visible(in: section) where !hidden.contains(o.key) {
            if o.type == .unknown { continue }
            if o.type == .separator, out.isEmpty || out.last?.type == .separator { continue }
            if o.type == .subheader, (o.name ?? "").isEmpty { continue }
            out.append(o)
        }
        while out.last?.type == .separator || out.last?.type == .subheader { out.removeLast() }
        return out
    }

    /// The tags to send for a new value: the value, or an empty reset to the default.
    mutating func set(_ o: ModOption, _ v: String) { values[o.key] = v }

    /// A label for a value, as the row shows it.
    static func display(_ o: ModOption, _ v: String) -> String {
        switch o.type {
        case .bool: return truthy(v) ? "On" : "Off"
        case .list: return o.items?.first { $0.key == v }?.name ?? v
        case .number:
            guard let d = Double(v) else { return v }
            return number(d, step: o.step)
        default: return v.isEmpty ? "None" : v
        }
    }

    static func number(_ d: Double, step: Double?) -> String {
        let decimals = step.map { s -> Int in
            guard s > 0, s < 1 else { return 0 }
            return min(4, Int((-log10(s)).rounded(.up)))
        } ?? (d == d.rounded() ? 0 : 2)
        let f = NumberFormatter()
        f.numberStyle = .decimal
        f.usesGroupingSeparator = abs(d) >= 10000
        f.minimumFractionDigits = 0
        f.maximumFractionDigits = decimals
        return f.string(from: NSNumber(value: d)) ?? String(d)
    }

    /// A number as the start script writes it: no grouping, a point, the step's decimals.
    static func scriptNumber(_ d: Double, step: Double?) -> String {
        let decimals = step.map { s -> Int in s > 0 && s < 1 ? min(4, Int((-log10(s)).rounded(.up))) : 0 } ?? 2
        var t = String(format: "%.\(decimals)f", locale: Locale(identifier: "en_US_POSIX"), d)
        if t.contains(".") { while t.hasSuffix("0") { t.removeLast() }; if t.hasSuffix(".") { t.removeLast() } }
        return t
    }

    /// BAR's names start subheadings with "-- "; the screen draws its own heading.
    static func heading(_ o: ModOption) -> String {
        var s = o.name ?? ""
        while s.hasPrefix("-") || s.hasPrefix(" ") { s.removeFirst() }
        return s
    }

    /// The value snapped to the option's range and step.
    static func snap(_ d: Double, _ o: ModOption) -> Double {
        var v = d
        if let lo = o.min { v = max(lo, v) }
        if let hi = o.max { v = min(hi, v) }
        if let s = o.step, s > 0 { v = ((v - (o.min ?? 0)) / s).rounded() * s + (o.min ?? 0) }
        return v
    }

    /// The text option names carry invisible padding in BAR (the lobby aligns columns
    /// with it); dropped for the phone.
    static func title(_ o: ModOption) -> String {
        (o.name ?? o.key).unicodeScalars.filter { !($0.properties.isWhitespace && $0 != " ") && $0.value != 0xFFFD }
            .reduce(into: "") { $0.unicodeScalars.append($1) }
            .trimmingCharacters(in: .whitespaces)
    }
}

// MARK: Maps

/// The map picker's filters (Chobby's map list): search, players, size, phone copies.
struct MapFilter: Equatable {
    enum Size: String, CaseIterable { case small = "Small", medium = "Medium", large = "Large" }
    var search = ""
    /// Maps that hold at least this many players.
    var players: Int?
    var sizes: Set<Size> = []
    /// BAR Mobile copies only: the maps the phones are tested on.
    var phoneOnly = true

    static func size(_ m: GameMap) -> Size {
        let area = m.size.x * m.size.z
        return area < 144 ? .small : area <= 400 ? .medium : .large
    }

    func apply(_ maps: [GameMap]) -> [GameMap] {
        let q = search.trimmingCharacters(in: .whitespaces).lowercased()
        return maps.filter { m in
            (q.isEmpty || m.name.lowercased().contains(q))
                && (players.map { m.maxPlayers >= $0 } ?? true)
                && (sizes.isEmpty || sizes.contains(Self.size(m)))
                && (!phoneOnly || m.mobile)
        }.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    /// A map's name without the version and Mobile suffix, for the Use button.
    static func shortName(_ m: GameMap) -> String {
        var words = m.name.split(separator: " ").map(String.init)
        while let w = words.last, w == "Mobile" || w.first?.isNumber == true || w.hasPrefix("V") && w.dropFirst().allSatisfy({ $0.isNumber || $0 == "." }) {
            words.removeLast()
        }
        return words.isEmpty ? m.name : words.joined(separator: " ")
    }
}
