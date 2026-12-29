import Foundation

/// Why a room is not playable by touch: the phone's controls are user widgets on BAR's
/// servers, and BAR's widget handler (barwidgets.lua at 2e6272b, L113-140) turns them off
/// or stops them giving orders on these mod options. A spectator always has both, so
/// only playing is blocked (docs/lobby-ui.md, Not playable by touch).
public enum TouchBlock: String, Codable, Sendable, Hashable {
    /// `allowuserwidgets` off: no user widget loads.
    case userWidgetsOff
    /// `allowunitcontrolwidgets` off: user widgets may not give orders.
    case unitControlOff
    /// `teamcolors_anonymous_mode` other than "disabled": BAR turns user widgets off.
    case anonymousColours

    /// The room's mod options as script tags send them (keys lowercased). SPADS sends
    /// every option of the game, bools as 0 and 1; a key the room does not send is BAR's
    /// default, which allows touch.
    public static func check(_ modOptions: [String: String]) -> TouchBlock? {
        if let v = modOptions["allowuserwidgets"], off(v) { return .userWidgetsOff }
        if let v = modOptions["allowunitcontrolwidgets"], off(v) { return .unitControlOff }
        if let v = modOptions["teamcolors_anonymous_mode"]?.trimmingCharacters(in: .whitespaces).lowercased(),
           !v.isEmpty, v != "disabled" { return .anonymousColours }
        return nil
    }

    static func off(_ v: String) -> Bool {
        ["0", "false", "no", "off"].contains(v.trimmingCharacters(in: .whitespaces).lowercased())
    }

    /// One short line for the room list.
    public var short: String { "Not playable by touch" }

    /// Why, in plain words, for the room screen and the blocked Ready.
    public var reason: String {
        switch self {
        case .userWidgetsOff: return "The boss turned off custom widgets, which touch controls need"
        case .unitControlOff: return "The boss turned off unit control widgets, which touch controls need"
        case .anonymousColours: return "Anonymous mode turns off custom widgets, which touch controls need"
        }
    }
}

extension Battle {
    /// Set when this room's options stop the phone's touch controls.
    public var touchBlock: TouchBlock? { TouchBlock.check(modOptions) }
}
