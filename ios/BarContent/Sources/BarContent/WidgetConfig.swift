import Foundation

/// BAR's widget handler config (`LuaUI/Config/BYAR.lua`, written by `tableSave` in
/// luaui/barwidgets.lua): `order` holds each widget's place, 0 for one switched off.
/// The app edits it as text, one entry at a time, leaving the rest as BAR wrote it.
public enum WidgetConfig {
    /// Drops `["<name>"] = 0,` (or `<name> = 0,`) from the `order` table for each named
    /// widget, so BAR starts it as its own default says again. Entries with any other
    /// value, other widgets' entries and everything outside `order` are left alone.
    /// Returns the new text and the names it turned back on.
    public static func reenable(_ text: String, widgets: [String]) -> (text: String, reenabled: [String]) {
        var lines = text.components(separatedBy: "\n")
        // The top level `order`: a widget's own saved data may hold a key of that name too,
        // deeper in.
        func indent(_ s: String) -> Int { s.prefix { $0 == " " || $0 == "\t" }.count }
        let starts = lines.indices.filter { matches(lines[$0], #"^\s*(\[\s*"order"\s*\]|order)\s*=\s*\{\s*$"#) }
        guard let start = starts.min(by: { indent(lines[$0]) < indent(lines[$1]) }),
              let end = lines[(start + 1)...].firstIndex(where: {
                  indent($0) == indent(lines[start]) && matches($0, #"^\s*\}\s*,?\s*$"#)
              }) else {
            return (text, [])
        }
        var block = Array(lines[(start + 1)..<end])
        var done: [String] = []
        for name in widgets {
            let q = NSRegularExpression.escapedPattern(for: name)
            let bare = matches(name, #"^[A-Za-z_][A-Za-z0-9_]*$"#)
            let key = bare ? #"(\[\s*"\#(q)"\s*\]|\#(q))"# : #"\[\s*"\#(q)"\s*\]"#
            let before = block.count
            block.removeAll { matches($0, #"^\s*\#(key)\s*=\s*0\s*,?\s*$"#) }
            if block.count != before { done.append(name) }
        }
        guard !done.isEmpty else { return (text, []) }
        lines.replaceSubrange((start + 1)..<end, with: block)
        return (lines.joined(separator: "\n"), done)
    }

    static func matches(_ s: String, _ pattern: String) -> Bool {
        s.range(of: pattern, options: .regularExpression) != nil
    }
}
