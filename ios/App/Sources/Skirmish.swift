import BarLobby
import Foundation

/// An offline game: the player against BARb, with the game server and the AI in this
/// process and nothing on the network (docs/offline.md). The engine hosts the game
/// itself when the start script says `IsHost=1`, and runs BARb from the bundle's
/// `engine/AI/`.
struct Skirmish {
    /// Archive name of the game, as the content holds it.
    var game: String
    var map = "Red Comet Remake 1.8"
    var playerName = "Player"
    /// Armada, Cortex or Legion.
    var side = "Armada"
    var aiSide = "Cortex"
    /// BARb's `profile` option: hard, medium or easy (the game's BARb configs).
    var aiProfile = "hard"
    /// A BARb on the player's side as well, on a team of its own. Test runs use it so
    /// both sides build and fight while nobody plays.
    var allyAI = false
    /// The player watches BARb against BARb, as a spectator: a demo with nobody
    /// playing, and the test that splits the memory of the player's own UI from the
    /// server's and the AIs' (docs/offline.md).
    var watch = false
    /// Income bonus for the player, in percent (the Beginner difficulty gives 25).
    var playerBonus = 0
    /// Game options on top of the phone ones (Legion needs experimentallegionfaction=1).
    var extraModOptions: [String: String] = [:]
    /// Start boxes by ally team, as fractions of the map: the player's side is 0, BARb's
    /// is 1. The player places the commander in box 0 before Ready, as in an online game;
    /// BAR places BARb in box 1.
    var boxes: [Int: StartBox] = StartBoxes.forTeams(2, map: nil)

    /// The map's boxes from the lobby data saved on the phone (lobby-cache/maps.json),
    /// for the test hook, which starts before the async load.
    static func savedBoxes(map: String) -> [Int: StartBox] {
        let url = AppPaths.writeDir.appendingPathComponent("lobby-cache/maps.json")
        let list = (try? Data(contentsOf: url)).flatMap { try? JSONDecoder().decode(MapList.self, from: $0) }
        return StartBoxes.forTeams(2, map: list?.maps.first { $0.name == map })
    }

    /// The game the host lists in the cached manifest, when it is plain BAR. The
    /// manifest's game can be BAR Mobile, whose archive also depends on plain BAR, so
    /// a BAR Mobile name is turned into the BAR one it was built on.
    static func cachedGame() -> String? {
        guard let data = try? Data(contentsOf: AppPaths.cachedManifest),
              let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let game = obj["game"] as? String, !game.isEmpty else { return nil }
        if game.hasPrefix("Beyond All Reason ") { return game }
        // "BAR Mobile 0.24 test-32096-66fbac2" was built on "Beyond All Reason test-32096-66fbac2".
        if let v = game.split(separator: " ").last, v.hasPrefix("test-") {
            return "Beyond All Reason \(v)"
        }
        return nil
    }

    /// Test hook: `-BarSkirmish YES` plays offline instead of joining. `-BarSkirmishMap`,
    /// `-BarSkirmishGame`, `-BarSkirmishSide`, `-BarSkirmishAI` (profile) and
    /// `-BarSkirmishAlly YES` change it; `-BarSkirmishWatch YES` watches BARb against BARb.
    static func fromLaunchArguments(playerName: String) -> Skirmish? {
        let d = UserDefaults.standard
        guard d.bool(forKey: "BarSkirmish") else { return nil }
        guard let game = d.string(forKey: "BarSkirmishGame") ?? cachedGame() else {
            AppLog.write("skirmish: no game named and none in the cached manifest")
            return nil
        }
        var s = Skirmish(game: game)
        if let m = d.string(forKey: "BarSkirmishMap"), !m.isEmpty { s.map = m }
        if let v = d.string(forKey: "BarSkirmishSide"), !v.isEmpty { s.side = v }
        if let v = d.string(forKey: "BarSkirmishAISide"), !v.isEmpty { s.aiSide = v }
        if let v = d.string(forKey: "BarSkirmishAI"), !v.isEmpty { s.aiProfile = v }
        s.allyAI = d.bool(forKey: "BarSkirmishAlly")
        s.watch = d.bool(forKey: "BarSkirmishWatch")
        s.boxes = savedBoxes(map: s.map)
        if !playerName.isEmpty { s.playerName = playerName }
        return s
    }

    /// The host script. HostIP is loopback and HostPort 0, so the server takes no
    /// outside traffic. Start positions are chosen in game (StartPosType 2) in the
    /// map's boxes, as on the host: the player places the commander and presses Ready.
    /// Watching BARb against BARb keeps fixed starts, so it starts once loaded.
    var startScript: String {
        var options: [String: String] = [:]
        for o in Skirmish.phoneModOptions() { options[o.key] = o.value }
        options.merge(extraModOptions) { _, new in new }
        let modOptions = options.keys.sorted().map { "\t\t\($0)=\(options[$0]!);" }.joined(separator: "\n")
        var ais = """
        \t[AI0]
        \t{
        \t\tName=BARb;
        \t\tShortName=BARb;
        \t\tVersion=stable;
        \t\tTeam=1;
        \t\tHost=0;
        \t\t[Options]
        \t\t{
        \t\t\tprofile=\(aiProfile);
        \t\t}
        \t}
        """
        var teams = """
        \t[TEAM0]
        \t{
        \t\tTeamLeader=0;
        \t\tAllyTeam=0;
        \t\tSide=\(side);
        \t\tRGBColor=0.10 0.45 1.00;
        \t\tHandicap=\(watch ? 0 : playerBonus);
        \t}
        \t[TEAM1]
        \t{
        \t\tTeamLeader=0;
        \t\tAllyTeam=1;
        \t\tSide=\(aiSide);
        \t\tRGBColor=1.00 0.20 0.15;
        \t}
        """
        if watch {
            // The spectator leads team 0 for the script's sake; BARb plays it.
            ais += """

            \t[AI1]
            \t{
            \t\tName=BARbBlue;
            \t\tShortName=BARb;
            \t\tVersion=stable;
            \t\tTeam=0;
            \t\tHost=0;
            \t\t[Options]
            \t\t{
            \t\t\tprofile=\(aiProfile);
            \t\t}
            \t}
            """
        } else if allyAI {
            ais += """

            \t[AI1]
            \t{
            \t\tName=BARbAlly;
            \t\tShortName=BARb;
            \t\tVersion=stable;
            \t\tTeam=2;
            \t\tHost=0;
            \t\t[Options]
            \t\t{
            \t\t\tprofile=\(aiProfile);
            \t\t}
            \t}
            """
            teams += """

            \t[TEAM2]
            \t{
            \t\tTeamLeader=0;
            \t\tAllyTeam=0;
            \t\tSide=\(side);
            \t\tRGBColor=0.20 0.80 0.30;
            \t}
            """
        }
        return """
        [GAME]
        {
        \tGameType=\(game);
        \tMapName=\(map);
        \tIsHost=1;
        \tHostIP=127.0.0.1;
        \tHostPort=0;
        \tMyPlayerName=\(playerName);
        \tStartPosType=\(watch ? 0 : 2);
        \t[MODOPTIONS]
        \t{
        \(modOptions)
        \t}
        \t[PLAYER0]
        \t{
        \t\tName=\(playerName);
        \t\tTeam=0;
        \t\tSpectator=\(watch ? 1 : 0);
        \t}
        \(ais)
        \(teams)
        \(allyTeam(0))
        \(allyTeam(1))
        }

        """
    }

    private func allyTeam(_ n: Int) -> String {
        var lines = ["\t[ALLYTEAM\(n)]", "\t{", "\t\tNumAllies=0;"]
        if let b = boxes[n] {
            lines += [String(format: "\t\tStartRectLeft=%.3f;", b.left), String(format: "\t\tStartRectTop=%.3f;", b.top),
                      String(format: "\t\tStartRectRight=%.3f;", b.right), String(format: "\t\tStartRectBottom=%.3f;", b.bottom)]
        }
        return (lines + ["\t}"]).joined(separator: "\n")
    }

    /// The phone game options (config/phone/modoptions.conf, bundled): the host puts
    /// the same into an online game's script.
    static func phoneModOptions() -> [(key: String, value: String)] {
        guard let url = Bundle.main.url(forResource: "modoptions", withExtension: "conf"),
              let text = try? String(contentsOf: url, encoding: .utf8) else { return [("deathmode", "com")] }
        return text.components(separatedBy: "\n").compactMap { line in
            let t = line.trimmingCharacters(in: .whitespaces)
            guard !t.hasPrefix("#"), let eq = t.firstIndex(of: "=") else { return nil }
            return (String(t[..<eq]), String(t[t.index(after: eq)...]))
        }
    }
}
