import Foundation

/// The Simulator plays through the Mac's speakers, which may be a remote desktop's,
/// so Simulator runs are silent unless launched with SOUND=1
/// (`SIMCTL_CHILD_SOUND=1 xcrun simctl launch ...`). Real devices keep their sound.
enum SimAudio {
    static func apply() {
        #if targetEnvironment(simulator)
        let settings = AppPaths.writeDir.appendingPathComponent("springsettings.cfg")
        if ProcessInfo.processInfo.environment["SOUND"] == "1" {
            try? SettingsMerge.set([("Sound", "1")], in: settings)
            AppLog.write("simulator: sound on (SOUND=1)")
        } else {
            // Sound = 0 keeps the engine from opening OpenAL at all; the null driver
            // covers anything that opens it anyway. A file holding only this line is
            // filled from the phone profile at the first join (Engine.swift).
            setenv("ALSOFT_DRIVERS", "null", 1)
            setenv("SDL_AUDIODRIVER", "dummy", 1)
            try? SettingsMerge.set([("Sound", "0")], in: settings)
            AppLog.write("simulator: sound off (SOUND=1 to hear it)")
        }
        #endif
    }
}
