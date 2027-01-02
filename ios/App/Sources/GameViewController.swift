import BarLobby
import QuartzCore
import SwiftUI
import UIKit

/// Full screen view backed by a CAMetalLayer. The graphical engine draws into
/// `metalLayer` (Zink presenting to Metal, docs/graphics.md); the headless engine
/// leaves it black.
final class GameView: UIView {
    override class var layerClass: AnyClass { CAMetalLayer.self }
    var metalLayer: CAMetalLayer { layer as! CAMetalLayer }

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .black
        isMultipleTouchEnabled = true
        metalLayer.pixelFormat = .bgra8Unorm
        metalLayer.framebufferOnly = true
    }
    required init?(coder: NSCoder) { fatalError() }

    override func layoutSubviews() {
        super.layoutSubviews()
        // The graphical engine sets the layer's scale from its RenderScale setting
        // (BarDisplay.m); the size is fixed once it has started.
        guard !Engines.linked.rendersToLayer else { return }
        let scale = max(1, (window?.screen.nativeScale ?? 2) / 2)
        metalLayer.contentsScale = scale
        metalLayer.drawableSize = CGSize(width: bounds.width * scale, height: bounds.height * scale)
    }

    // Touches go to the engine as SDL finger (and first finger mouse) events.
    private func forward(_ touches: Set<UITouch>, _ phase: Int32) {
        guard Engines.linked.rendersToLayer else { return }
        for t in touches {
            let p = t.location(in: self)
            let force = t.maximumPossibleForce > 0 ? Double(t.force / t.maximumPossibleForce) : 1
            bar_display_touch(phase, Unmanaged.passUnretained(t).toOpaque(), Double(p.x), Double(p.y), force)
        }
    }
    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) { forward(touches, Int32(BAR_TOUCH_DOWN)) }
    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent?) { forward(touches, Int32(BAR_TOUCH_MOVE)) }
    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent?) { forward(touches, Int32(BAR_TOUCH_UP)) }
    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent?) { forward(touches, Int32(BAR_TOUCH_CANCEL)) }
}

/// The game screen. Starts the engine and shows its progress from infolog.txt until
/// the renderer takes over the screen.
final class GameViewController: ShellViewController {
    private let launch: EngineLaunch
    private let gameView = GameView()
    private let statusLabel = UILabel()
    private let bannerLabel = UILabel()
    private let quitButton = UIButton(type: .system)
    private var timer: Timer?
    // Loading: the status lines at the top left. Once the engine draws, the one fps line
    // and any banner move to the bottom centre, in the home indicator's band, where the
    // HUD has nothing (docs/touch.md).
    private var loadingPlace: [NSLayoutConstraint] = []
    private var gamePlace: [NSLayoutConstraint] = []
    private var bannerHide: DispatchWorkItem?
    private let logReader = InfologReader(url: AppPaths.infolog)
    // Lost connection (docs/building.md): the BAR window over the game, and what to do
    // once the engine has returned.
    private var lost: LostReason?
    private var lostHost: UIHostingController<LostGameView>?
    private var quitSentAt: Date?
    /// The lobby room this game came from (nil for the join screen), and since when the
    /// lobby has said that room's game is over.
    private var lobbyBattle: BattleID?
    private var roomOverSince: Date?

    init(launch: EngineLaunch) {
        self.launch = launch
        super.init(nibName: nil, bundle: nil)
    }
    required init?(coder: NSCoder) { fatalError() }

    override func loadView() { view = gameView }

    override func viewDidLoad() {
        super.viewDidLoad()
        statusLabel.numberOfLines = 0
        statusLabel.font = .monospacedDigitSystemFont(ofSize: 14, weight: .regular)
        statusLabel.textColor = .white
        bannerLabel.numberOfLines = 0
        bannerLabel.font = .systemFont(ofSize: 15, weight: .semibold)
        bannerLabel.textColor = .systemOrange
        bannerLabel.isHidden = true
        quitButton.setTitle("Back", for: .normal)
        quitButton.isHidden = true
        quitButton.addTarget(self, action: #selector(quit), for: .touchUpInside)
        let stack = UIStackView(arrangedSubviews: [statusLabel, bannerLabel, quitButton])
        stack.axis = .vertical
        stack.alignment = .leading
        stack.spacing = 10
        stack.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(stack)
        loadingPlace = [
            stack.leadingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.leadingAnchor, constant: 16),
            stack.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor, constant: 16),
            stack.trailingAnchor.constraint(lessThanOrEqualTo: view.safeAreaLayoutGuide.trailingAnchor, constant: -16),
        ]
        gamePlace = [
            stack.centerXAnchor.constraint(equalTo: view.centerXAnchor),
            stack.bottomAnchor.constraint(equalTo: view.bottomAnchor, constant: -2),
            stack.widthAnchor.constraint(lessThanOrEqualTo: view.safeAreaLayoutGuide.widthAnchor, multiplier: 0.5),
        ]
        NSLayoutConstraint.activate(loadingPlace)
        GameSession.shared.onReturn = { [weak self] away, suspended in
            self?.showReturn(away: away, suspended: suspended)
        }
        EngineReturns.shared.onReturn = { [weak self] in
            self?.checkReturn()
        }
    }

    override var orientations: UIInterfaceOrientationMask { .landscape }

    // The engine takes the layer's size and the safe area once, at start, and keeps
    // them. So it starts only after the scene has turned to landscape (the lobby before
    // this screen is portrait), or after `rotationWait` if it never does.
    private var startPending = true
    private var appearedAt: Date?
    private static let rotationWait: TimeInterval = 3

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        appearedAt = Date()
        Orientation.request(orientations, for: self)
        startWhenLandscape()
        // In case no layout pass follows the turn (or there is no turn at all).
        Timer.scheduledTimer(withTimeInterval: 0.25, repeats: true) { [weak self] t in
            guard let self, self.startPending else { t.invalidate(); return }
            self.startWhenLandscape()
        }
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        startWhenLandscape()
    }

    private var isLandscape: Bool {
        guard let scene = view.window?.windowScene else { return false }
        return scene.interfaceOrientation.isLandscape && view.bounds.width > view.bounds.height
    }

    private func startWhenLandscape() {
        guard startPending, let appearedAt else { return }
        let waited = Date().timeIntervalSince(appearedAt)
        guard isLandscape || waited >= GameViewController.rotationWait else { return }
        startPending = false
        // One more turn of the main loop, so the safe area has settled after the rotation.
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            let o = self.view.window?.windowScene?.interfaceOrientation.name ?? "no scene"
            AppLog.write(String(format: "game screen %.0fx%.0f pt, %@, after %.1f s%@",
                                self.view.bounds.width, self.view.bounds.height, o, waited,
                                self.isLandscape ? "" : " (did not turn to landscape)"))
            self.startEngine()
        }
    }

    private func startEngine() {
        guard timer == nil else { return }
        do {
            try EngineHost.shared.start(launch, layer: Engines.linked.rendersToLayer ? gameView.metalLayer : nil,
                                        safeArea: view.safeAreaInsets) {
                [weak self] code in self?.engineExited(code)
            }
            GameSession.shared.gameStarted(offline: EngineHost.shared.offline)
            // An offline game belongs to no room, even when the player sits in one.
            lobbyBattle = LobbyRootViewController.debugJoin || launch.skirmish != nil ? nil : LobbyApp.shared.battle?.id
        } catch {
            statusLabel.text = "\(error)"
            quitButton.isHidden = false
            return
        }
        refresh()
        timer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in self?.refresh() }
        scheduleTestTaps()
        scheduleTestQuit()
    }

    /// Test hook: `-BarQuitAfter S` asks the engine to quit S seconds after it starts,
    /// as the window's close button would (an SDL quit event). The way out of a game in
    /// unattended test runs of more than one game.
    private func scheduleTestQuit() {
        let after = UserDefaults.standard.double(forKey: "BarQuitAfter")
        guard after > 0 else { return }
        let run = EngineHost.shared.runs
        DispatchQueue.main.asyncAfter(deadline: .now() + after) {
            guard EngineHost.shared.running, EngineHost.shared.runs == run else { return }
            AppLog.write("test quit after \(Int(after)) s")
            bar_display_quit()
        }
    }

    /// Test hook: `-BarTestTaps "AT:X,Y ..."` taps at X,Y points AT seconds after the
    /// game screen appears, through the same path as a finger (the Simulator has no
    /// tap command). Used by test scripts. More forms, for the touch tests:
    /// `AT:X,Y~S` holds S seconds before the lift, `AT:X,Y>X2,Y2` drags to X2,Y2 in
    /// 0.6 s and lifts 0.15 s later, and a trailing `!` ends either with a system
    /// cancel (BAR_TOUCH_CANCEL) instead of the lift.
    private func scheduleTestTaps() {
        guard let spec = UserDefaults.standard.string(forKey: "BarTestTaps") else { return }
        func point(_ s: Substring) -> (Double, Double)? {
            let xy = s.split(separator: ",").compactMap { Double($0) }
            return xy.count == 2 ? (xy[0], xy[1]) : nil
        }
        for item in spec.split(separator: " ") {
            let parts = item.split(separator: ":")
            guard parts.count == 2, let at = Double(parts[0]) else { continue }
            var body = parts[1]
            let cancel = body.hasSuffix("!")
            if cancel { body = body.dropLast() }
            var holdFor = 0.08
            var to: (Double, Double)?
            if let i = body.firstIndex(of: "~") {
                holdFor = Double(body[body.index(after: i)...]) ?? 0.8
                body = body[..<i]
            } else if let i = body.firstIndex(of: ">") {
                to = point(body[body.index(after: i)...])
                body = body[..<i]
            }
            guard let from = point(body) else { continue }
            let key = UnsafeMutableRawPointer.allocate(byteCount: 1, alignment: 1)
            let end = Int32(cancel ? BAR_TOUCH_CANCEL : BAR_TOUCH_UP)
            DispatchQueue.main.asyncAfter(deadline: .now() + at) {
                AppLog.write("test touch \(item)")
                bar_display_touch(Int32(BAR_TOUCH_DOWN), key, from.0, from.1, 1)
            }
            var last = from, lastAt = at + holdFor
            if let to = to {
                for i in 1...12 {
                    let k = Double(i) / 12
                    let p = (from.0 + (to.0 - from.0) * k, from.1 + (to.1 - from.1) * k)
                    DispatchQueue.main.asyncAfter(deadline: .now() + at + 0.05 * Double(i)) {
                        bar_display_touch(Int32(BAR_TOUCH_MOVE), key, p.0, p.1, 1)
                    }
                }
                last = to
                lastAt = at + 0.75
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + lastAt) {
                bar_display_touch(end, key, last.0, last.1, 0)
            }
        }
    }

    private var lastFrames: Int32 = 0
    private var lastTick = Date()
    private var fpsLogAt = Date()

    private func refresh() {
        let s = logReader.read()
        checkLost(s)
        checkReturn()
        if Engines.linked.rendersToLayer {
            // Once the engine draws, one small line so the game stays visible.
            let n = bar_display_frames(), now = Date()
            let fps = Double(n - lastFrames) / max(0.001, now.timeIntervalSince(lastTick))
            lastFrames = n; lastTick = now
            if n > 0 {
                if gamePlace.first?.isActive == false {
                    NSLayoutConstraint.deactivate(loadingPlace)
                    NSLayoutConstraint.activate(gamePlace)
                    statusLabel.textAlignment = .center
                    bannerLabel.textAlignment = .center
                }
                // The line drew over BAR's pregame panels (the faction picker), so in game it is
                // hidden unless asked for (-BarShowStats YES); app.log keeps the numbers.
                statusLabel.isHidden = !UserDefaults.standard.bool(forKey: "BarShowStats")
                statusLabel.font = .monospacedDigitSystemFont(ofSize: 10, weight: .regular)
                statusLabel.text = String(format: "%.0f fps, frame %d, sync errors %d", fps, s.lastFrame ?? 0, s.syncErrors)
                if now.timeIntervalSince(fpsLogAt) >= 5 {
                    fpsLogAt = now
                    AppLog.write(String(format: "fps %.1f frame %d sync errors %d, memory %d MB, available %d MB, thermal %@",
                                        fps, s.lastFrame ?? 0, s.syncErrors,
                                        AppInfo.footprintMB(), AppInfo.availableMemoryMB(),
                                        AppInfo.thermalState()))
                }
                return
            }
        }
        var lines = ["\(launch.playerName) at \(launch.host):\(launch.port), \(Engines.linked.name)"]
        if let f = s.lastFrame {
            lines.append(String(format: "frame %d, %d:%02d game time", f, f / 1800, f / 30 % 60))
        } else {
            lines.append("connecting")
        }
        lines.append("sync errors \(s.syncErrors)")
        if let last = s.lastNotice { lines.append(last) }
        statusLabel.text = lines.joined(separator: "\n")
    }

    /// A return from the background waiting for the engine's own account of it.
    private var pendingReturn: (away: Int, suspended: Bool, at: Date, seen: Int)?

    private func showReturn(away: TimeInterval, suspended: Bool) {
        // A system sheet (a permission prompt) or the game screen's own start also
        // passes through the background for well under a second: nothing to report.
        guard suspended || away >= 2 else { return }
        // The engine resumes once the app is active and reports what the host sent
        // while it waited (Recoil net-0004); checkReturn words the banner from that.
        pendingReturn = (Int(away), suspended, Date(), EngineReturns.shared.count)
    }

    private func banner(_ text: String) {
        bannerLabel.isHidden = false
        bannerHide?.cancel()
        let hide = DispatchWorkItem { [weak self] in self?.bannerLabel.isHidden = true }
        bannerHide = hide
        DispatchQueue.main.asyncAfter(deadline: .now() + 8, execute: hide)
        bannerLabel.text = text
    }

    /// When the engine reports a return, and once a second: say what really happened
    /// while the app was away.
    /// The host kept us only if it was still sending when the engine resumed. A host
    /// silent for 10 s or more has dropped us (or the link is gone), and the game on
    /// screen can do nothing more, so the lost notice offers the way back to the
    /// room and its Rejoin.
    private var returnsLogged = 0

    private func checkReturn() {
        let e = EngineReturns.shared
        if e.count > returnsLogged, let w = e.last {
            returnsLogged = e.count
            AppLog.write("engine back after \(w.away) s hidden\(w.place.note), \(w.packets) packets from the host waiting, host silent \(w.silent) s")
        }
        guard let r = pendingReturn, lost == nil else { return }
        if e.count > r.seen, let w = e.last {
            pendingReturn = nil
            if w.place == .starting {
                // Before the game: nothing of it to catch up, and the host sends
                // nothing regular to judge the link by.
                banner("You were away \(r.away) s. The game is still starting.")
                return
            }
            if w.silent >= 10 {
                showLost(r.suspended ? .awayTooLong(seconds: r.away) : .hostSilent(seconds: w.silent))
                return
            }
            // About one packet per game frame, GAME_SPEED (30) a second.
            let behind = w.packets / 30
            let lag = behind >= 90 ? "\(behind / 60) min" : "\(behind) s"
            banner(w.place == .loading
                ? "You were away \(r.away) s. The host kept you; loading goes on."
                : r.suspended
                ? "You were away \(r.away) s and iOS paused the app, but the host kept you. Catching up \(lag) of game."
                : "You were away \(r.away) s. The game went on and the host kept you. Catching up \(lag) of game.")
        } else if Date().timeIntervalSince(r.at) > 8 {
            // No account from the engine (it was not yet in the game, or is still busy).
            pendingReturn = nil
            banner(r.suspended
                ? "You were away \(r.away) s and iOS paused the app. The host may have dropped you."
                : "You were away \(r.away) s.")
        }
    }

    // MARK: Lost connection

    /// Once a second: has the link to the host gone, or has the room's game ended under
    /// us? Then the game on screen can do nothing more, so say so and offer the way out.
    private func checkLost(_ s: InfologReader.State) {
        if let q = quitSentAt, Date().timeIntervalSince(q) > 5, EngineHost.shared.running {
            // The engine has not taken the first quit (it may have been busy): again.
            AppLog.write("lost game: engine still running, quit again")
            quitSentAt = Date()
            bar_display_quit()
        }
        guard lost == nil, EngineHost.shared.running else { return }
        var reason: LostReason?
        if let why = s.removed {
            reason = .removed(why)
        } else if s.lostConnection {
            if let r = GameSession.shared.lastReturn, r.suspended, Date().timeIntervalSince(r.at) < 60 {
                reason = .awayTooLong(seconds: r.away)
            } else {
                reason = .disconnected
            }
        } else if let id = lobbyBattle {
            // The lobby keeps the room's state while we play. Its game over for our room
            // (the battle no longer in game) for 5 s running means ours is stale. A room
            // we are not shown in (a sign in again after a suspension) proves nothing.
            if let b = LobbyApp.shared.battle, b.id == id, !b.inGame {
                if roomOverSince == nil { roomOverSince = Date() }
                if Date().timeIntervalSince(roomOverSince!) >= 5 { reason = .gameOver }
            } else {
                roomOverSince = nil
            }
        }
        if let reason { showLost(reason) }
    }

    private func showLost(_ reason: LostReason) {
        lost = reason
        AppLog.write("lost game: \(reason.title), \(reason.detail)")
        BarArt.registerFonts()
        let host = UIHostingController(rootView: lostView(busy: false))
        host.view.backgroundColor = .clear
        addChild(host)
        host.view.frame = view.bounds
        host.view.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        view.addSubview(host.view)
        host.didMove(toParent: self)
        lostHost = host
        // Test hook, as the Simulator takes no taps: `-BarLostAuto lobby` (or `rejoin`)
        // presses Back 8 s after the notice shows; `rejoin` then presses the room's Rejoin
        // (engineExited). Only the first time, so a game lost again waits for a person.
        if let a = UserDefaults.standard.string(forKey: "BarLostAuto"), !GameViewController.lostAutoUsed {
            GameViewController.lostAutoUsed = true
            DispatchQueue.main.asyncAfter(deadline: .now() + 8) { [weak self] in
                AppLog.write("test: lost game, pressing back")
                self?.testRejoin = a == "rejoin"
                self?.endLostGame()
            }
        }
    }
    private static var lostAutoUsed = false
    private var testRejoin = false

    private func lostView(busy: Bool) -> LostGameView {
        LostGameView(reason: lost ?? .disconnected, toRoom: lobbyBattle != nil, busy: busy,
                     leave: { [weak self] in self?.endLostGame() })
    }

    /// Ends the engine cleanly (an SDL quit, as Leave game), so the next game can start
    /// in this process; engineExited then goes back to the room, as PC BAR goes back to
    /// Chobby's room. The room's own Rejoin takes the player back in.
    private func endLostGame() {
        guard quitSentAt == nil else { return }
        AppLog.write("lost game: back to the room, ending the engine")
        lostHost?.rootView = lostView(busy: true)
        quitSentAt = Date()
        bar_display_quit()
    }

    /// The engine has returned (Leave game in the game menu, or the game ended): back to
    /// the lobby (or the join screen), where the next game can start.
    private func engineExited(_ code: Int32) {
        bannerHide?.cancel()
        GameSession.shared.gameEnded()
        GameSession.shared.onReturn = nil
        timer?.invalidate()
        timer = nil
        swap(to: LobbyRootViewController.afterGame(code))
        if testRejoin {
            // -BarLostAuto rejoin: the room's Rejoin, as a person would press it.
            DispatchQueue.main.asyncAfter(deadline: .now() + 5) {
                AppLog.write("test: pressing the room's Rejoin")
                LobbyApp.shared.handle(.test("rejoin"))
            }
        }
    }

    /// Only shown when the engine could not start (the start script could not be written,
    /// or a game is still running).
    @objc private func quit() {
        swap(to: LobbyRootViewController.afterGame(EngineHost.shared.exitCode ?? 1))
    }
}

/// Reads the tail of the engine's infolog for the last frame and sync errors.
final class InfologReader {
    struct State {
        var lastFrame: Int?
        var syncErrors = 0
        var lastNotice: String?
        /// The engine gave up on the host (`GameEnd` with a timeout, its own or the one
        /// way link check of Recoil `net-0002`).
        var lostConnection = false
        /// The host's reason for removing us, when it sent one.
        var removed: String?
    }
    private let url: URL
    private var offset: UInt64 = 0
    private var state = State()
    private var carry = ""

    init(url: URL) {
        self.url = url
        // A previous run's log is replaced by the engine; skip nothing, it truncates on start.
    }

    func read() -> State {
        guard let h = try? FileHandle(forReadingFrom: url) else { return state }
        defer { try? h.close() }
        let size = (try? h.seekToEnd()) ?? 0
        if size < offset { offset = 0; state = State(); carry = "" }
        try? h.seek(toOffset: offset)
        guard let data = try? h.readToEnd(), !data.isEmpty else { return state }
        offset += UInt64(data.count)
        let text = carry + String(decoding: data, as: UTF8.self)
        var lines = text.components(separatedBy: "\n")
        carry = lines.removeLast()
        for line in lines {
            if let r = line.range(of: "[f=") {
                let digits = line[r.upperBound...].prefix { $0.isNumber || $0 == "-" }
                if let f = Int(digits), f >= 0 { state.lastFrame = f }
            }
            if line.contains("Sync error for") { state.syncErrors += 1 }
            if line.contains("lost connection to server; terminating game") { state.lostConnection = true }
            // The host's quit message, logged as it came (Game::ClientReadNet, NETMSG_QUIT).
            for why in ["Kicked from the battle", "User timeout"] where line.hasSuffix("] " + why) {
                state.removed = why
            }
            if line.contains("Lost connection") || line.contains("connection timeout")
                || line.contains("timed out") || line.contains("ExitSpringProcess") {
                state.lastNotice = String(line.suffix(120))
            }
        }
        return state
    }
}

/// The engine's account of each return from the background, as it resumes (Recoil
/// net-0004 calls bar_engine_shown when a wait while hidden ends). Its infolog line
/// says the same but reaches the file in blocks, minutes late.
final class EngineReturns {
    static let shared = EngineReturns()

    enum Place: Int32 {
        case game = 0, loading = 1, starting = 2
        var note: String { self == .game ? "" : self == .loading ? " (loading)" : " (starting)" }
    }
    struct Return {
        let place: Place
        /// Seconds waited, packets from the host waiting, seconds since the host last sent.
        let away: Int, packets: Int, silent: Int
    }

    /// Main thread only.
    private(set) var count = 0
    private(set) var last: Return?
    var onReturn: (() -> Void)?

    fileprivate func add(_ r: Return) {
        count += 1
        last = r
        onReturn?()
    }
}

@_cdecl("bar_engine_shown")
func barEngineShown(_ place: Int32, _ away: Int32, _ packets: UInt32, _ silent: Int32) {
    let r = EngineReturns.Return(place: EngineReturns.Place(rawValue: place) ?? .game,
                                 away: Int(away), packets: Int(packets), silent: Int(silent))
    DispatchQueue.main.async { EngineReturns.shared.add(r) }
}
