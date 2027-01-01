import Foundation

/// The touch engine's settings for each touch path (Recoil touch-v2, docs/touch-controls.md,
/// Engine side). On the user widget path the engine turns a finger on BAR's interface
/// (where LuaUI says IsAbove, and anywhere in the pregame) into the mouse, and caps the
/// config BAR's LuaIntro forces, since no overlay replaces BAR's `springconfig.lua` there.
/// The Touch overlay and the own server game keep both off: their game widgets emulate the
/// clicks and the overlay carries the config copy. The cursor is never drawn on iOS, so
/// `TouchHideCursor` is not set.
public enum TouchEngineConfig {
    /// `springsettings.cfg` keys and values for a launch.
    public static func settings(userWidgets: Bool) -> [(key: String, value: String)] {
        let on = userWidgets ? "1" : "0"
        return [(key: "TouchToMouse", value: on), (key: "TouchConfigCaps", value: on)]
    }
}
