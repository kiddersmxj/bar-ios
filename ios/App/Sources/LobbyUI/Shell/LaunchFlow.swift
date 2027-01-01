import BarContent
import BarLobby
import Foundation
import Observation
import UIKit

/// The launch steps under BAR's loading art: the server (reached), the account
/// (signed in by name on an own lobby; on BAR's official lobby the BAR account: sign in,
/// make an account, the email code) and the game content. Replaces the
/// old content screen; the sync itself is BarContent's, as before (docs/building.md,
/// docs/content.md, docs/lobby.md).
@MainActor @Observable
final class LaunchFlow {
    enum State: Equatable { case waiting, working, done, failed }

    struct Step: Equatable {
        var title: String
        var detail: String = ""
        var state: State = .waiting
    }

    /// A build without BAR's art fetches it first (RuntimeArt); shown only then.
    var art = Step(title: "BAR's art")
    let showArt = RuntimeArt.needed
    /// The art fetch failed: offer to go on with the plain stand-ins.
    var artFailed = false
    private var artSkipped = false
    var server = Step(title: "Server")
    var account = Step(title: "Account")
    var content = Step(title: "Game content")

    /// While downloading: the block with the bar.
    var downloading = false
    var fraction: Double = 0
    var heading = "Checking game content"
    var leftLine = ""
    var rightLine = ""

    /// Set when a step failed: the line to show and what can be done.
    var failure: String?
    /// The lobby refused the name: offer the name prompt again.
    var offerChangeName = false
    /// The login already has this name (the lobby said so): offer to sign in as it.
    var suggestedName: String?
    /// Another device signed in with our name (newest sign-in wins). Nothing retries by
    /// itself until the player taps Sign in here, or the two devices would fight.
    var elsewhere: String?
    /// First launch: the name prompt shows in the panel before signing in.
    var askName = false
    var name = Settings.playerName
    var nameError: String?

    // BAR's official lobby (docs/lobby.md).

    /// First launch, or Change server: the server choice fills the window.
    var chooseServer = false
    var serverPick: LobbyServerMode = .official
    enum AccountScreen: Equatable { case none, signIn, register, code }
    var accountScreen: AccountScreen = .none
    var barName = BarAccount.name ?? ""
    var barPassword = ""
    var barPassword2 = ""
    var barEmail = ""
    var code = ""
    /// BAR's answer (DENIED, REGISTRATIONDENIED, a wrong code) or our own check, under
    /// the form. A ban hides Sign in.
    var accountError: String?
    /// The error is BAR's answer, not our own check.
    var errorIsBARs = false
    var banned = false
    var accountBusy = false

    /// Signing in with a BAR account: the official lobby, not stood in for by LocalLobby.
    var official: Bool { Settings.lobbyServer == .official && LobbyApp.shared.service is SpringLobby }

    let tip: String = LaunchFlow.randomTip()

    private var task: Task<Void, Never>?
    private var backgroundTask: UIBackgroundTaskIdentifier = .invalid
    private var spaceChecked = false
    private var startedAt = Date()
    private var running = false

    static let nameKey = "BarNameConfirmed"

    /// Test hooks, as the Simulator takes no taps: `-BarTestBarName`, `-BarTestBarPassword`
    /// and `-BarTestBarEmail` fill the forms, `-BarTestBarScreen register` opens Make an
    /// account, `-BarTestBarCode 481` fills the code, `-BarTestBarSubmit YES` presses the
    /// form's button once, `-BarTestForgetAccount YES` empties the Keychain's name and
    /// password at launch.
    private let testSubmit = UserDefaults.standard.bool(forKey: "BarTestBarSubmit")
    private var testSubmitted = false

    init() {
        let d = UserDefaults.standard
        if d.bool(forKey: "BarTestForgetAccount") {
            BarAccount.forgetAll()
            barName = ""
        }
        if let n = d.string(forKey: "BarTestBarName") { barName = n }
        if let p = d.string(forKey: "BarTestBarPassword") { barPassword = p; barPassword2 = p }
        if let e = d.string(forKey: "BarTestBarEmail") { barEmail = e }
    }

    func start() {
        guard !running, elsewhere == nil else { return }
        running = true
        failure = nil
        task?.cancel()
        task = Task { await run() }
    }

    func retry() {
        running = false
        artFailed = false
        for s in [\LaunchFlow.art, \LaunchFlow.server, \LaunchFlow.account, \LaunchFlow.content] where self[keyPath: s].state == .failed {
            self[keyPath: s].state = .waiting
        }
        start()
    }

    /// From the offline home: every step again, the content sync included.
    func retryOnline() {
        task?.cancel()
        running = false
        failure = nil
        for s in [\LaunchFlow.server, \LaunchFlow.account, \LaunchFlow.content] {
            self[keyPath: s].state = .waiting
            self[keyPath: s].detail = ""
        }
        start()
    }

    /// The lobby dropped us: the name was signed in on another device.
    func signedInElsewhere(_ device: String) {
        task?.cancel()
        running = false
        elsewhere = device
        askName = false
        if official {
            // Its own block, and nothing retries by itself.
            account.state = .failed
            account.detail = BarAccount.name ?? ""
            accountScreen = .none
            failure = nil
            AppLog.write("launch: BAR account signed in on \(device)")
            return
        }
        account.state = .failed
        account.detail = "Signed in on \(device)"
        failure = "Your name \(Settings.playerName) is signed in on \(device)."
        offerChangeName = true
        suggestedName = nil
        AppLog.write("launch: signed in on \(device)")
    }

    /// Skirmish on the phone instead of signing in: the offline home (docs/content.md).
    func playOffline() {
        task?.cancel()
        running = false
        failure = nil
        accountScreen = .none
        AppLog.write("launch: play offline")
        LobbyApp.shared.enterOffline()
    }

    /// Sign in here: take the name back from the other device.
    func signInHere() {
        elsewhere = nil
        retry()
    }

    /// BAR's Not now: leave the other session be; play on the phone if the game is here,
    /// else the sign-in form, so nothing signs in until the player asks.
    func notNow() {
        elsewhere = nil
        if OfflinePlay.available {
            LobbyApp.shared.enterOffline()
        } else {
            barName = BarAccount.name ?? barName
            barPassword = BarAccount.password ?? ""
            account.state = .working
            account.detail = "sign in"
            accountScreen = .signIn
        }
    }

    /// Back to the name prompt after a refusal.
    func changeName() {
        task?.cancel()
        running = false
        elsewhere = nil
        failure = nil
        offerChangeName = false
        suggestedName = nil
        account.state = .waiting
        account.detail = ""
        name = Settings.playerName
        nameError = nil
        askName = true
    }

    /// The lobby said this login already has a name: use it.
    func signIn(as n: String) {
        Settings.playerName = n
        name = n
        suggestedName = nil
        retry()
    }

    /// The name prompt's Continue.
    func confirmName() {
        let n = name.trimmingCharacters(in: .whitespaces)
        guard LocalLobby.validName(n) else {
            nameError = LocalLobby.nameRule
            return
        }
        Settings.playerName = n
        UserDefaults.standard.set(true, forKey: LaunchFlow.nameKey)
        nameError = nil
        askName = false
        running = false
        start()
    }

    private func run() async {
        let app = LobbyApp.shared
        // Before anything else: BAR's art, in a build that fetches it (RuntimeArt).
        if showArt, art.state != .done, !artSkipped {
            guard await fetchArt() else { return }
        }
        // 0. First launch: which server. Test launches keep the own lobby.
        if !Settings.serverChosen && !Settings.autoJoin && !Settings.useLocalLobby {
            if !chooseServer {
                serverPick = UserDefaults.standard.bool(forKey: LaunchFlow.nameKey) ? .own : .official
            }
            chooseServer = true
            running = false
            return
        }
        // Test hook: `-BarTestOffline YES` goes to the offline home, as Play offline.
        if UserDefaults.standard.bool(forKey: "BarTestOffline") && OfflinePlay.available {
            playOffline()
            return
        }
        if official {
            await runOfficial()
            return
        }
        // 1. Server: reached through the content server when there is one; the sign-in
        // below finds out otherwise.
        if server.state != .done {
            server.state = .working
            server.detail = "Reaching \(Settings.lobbyHost)"
            if let url = Settings.contentURL, let why = await LaunchFlow.probe(url) {
                server.state = .failed
                server.detail = "Not reachable"
                // The whole game is on the phone: play offline (docs/content.md).
                if OfflinePlay.contentReady {
                    server.detail = "Offline"
                    content.state = .done
                    content.detail = GameInfo.load().summary
                    running = false
                    AppLog.write("launch: can't reach \(url.host ?? "the server") (\(why)), the game is on the phone: offline")
                    PhoneTextures.shared.start()
                    LobbyApp.shared.enterOffline()
                    return
                }
                fail("Can't reach \(url.host ?? "the server"): \(why). "
                     + "The first start needs the network to download the game; after that it plays offline too.")
                return
            }
            server.state = .done
            server.detail = Settings.lobbyHost
        }
        // First launch: the name PC players will see.
        if !UserDefaults.standard.bool(forKey: LaunchFlow.nameKey) && !Settings.autoJoin {
            askName = true
            running = false
            return
        }
        // 2. Account: sign in by name. The server decides who may use which name.
        var me = app.me
        if account.state != .done {
            account.state = .working
            account.detail = Settings.playerName
            // The social model listens from before sign-in, so it sees the first friends list.
            app.social.start()
            do {
                let name = Settings.playerName.isEmpty ? "player" : Settings.playerName
                me = try await app.service.signIn(name: name, password: "")
                account.state = .done
                if let u = me {
                    app.me = u
                    account.detail = u.name + (u.login.map { " (\($0))" } ?? "")
                }
            } catch {
                account.state = .failed
                let said = (error as? LobbyError)?.description ?? error.localizedDescription
                fail("The lobby said: \(said)")
                // A refused name will not work by retrying: offer another one.
                if error is LobbyError {
                    offerChangeName = true
                    suggestedName = LaunchFlow.existingName(in: said)
                }
                return
            }
        }
        await finish(me: me)
    }

    /// 3. Game content, then the lobby. Test hook: -BarSkipContent YES (lobby
    /// screenshots without 2 GB).
    private func finish(me: User?) async {
        let app = LobbyApp.shared
        if UserDefaults.standard.bool(forKey: "BarSkipContent") {
            content.state = .done
            content.detail = "Skipped (test)"
        }
        if content.state != .done {
            guard await sync() else { return }
        }
        running = false
        PhoneTextures.shared.start()
        if UserDefaults.standard.bool(forKey: "BarLaunchHold") { return }
        if Settings.autoJoin {
            // Autojoin test runs join straight from the old join screen.
            app.host?.showDebugJoin()
            return
        }
        if let me { app.enterLobby(me: me) }
    }

    // MARK: BAR's official lobby

    /// The server choice's Continue: a new lobby for the pick, and the steps again.
    func confirmServer() {
        chooseServer = false
        LobbyApp.shared.switchServer(to: serverPick)
    }

    /// The sign-in form's Change server.
    func changeServer() {
        task?.cancel()
        running = false
        serverPick = Settings.lobbyServer
        accountScreen = .none
        accountError = nil
        chooseServer = true
    }

    /// A new lobby (server switched, signed out): every step but the content again.
    func serverSwitched() {
        task?.cancel()
        running = false
        failure = nil
        offerChangeName = false
        suggestedName = nil
        elsewhere = nil
        askName = false
        chooseServer = false
        accountScreen = .none
        accountError = nil
        banned = false
        barName = BarAccount.name ?? barName
        for s in [\LaunchFlow.server, \LaunchFlow.account] {
            self[keyPath: s].state = .waiting
            self[keyPath: s].detail = ""
        }
        start()
    }

    /// Server, Account, Game content. The game content comes from the build's
    /// content server when it has one; without one, each room's game and map come from
    /// BAR's mirrors (OfficialFiles).
    private func runOfficial() async {
        server.state = .done
        server.detail = LobbyServerMode.official.serverName
        if content.state != .done, !UserDefaults.standard.bool(forKey: "BarSkipContent"),
           let url = Settings.contentURL, let why = await LaunchFlow.probe(url) {
            if OfflinePlay.contentReady {
                content.state = .done
                content.detail = GameInfo.load().summary
                AppLog.write("launch: can't reach \(url.host ?? "the content server") (\(why)), the game is on the phone")
            } else {
                content.state = .failed
                content.detail = "Not reachable"
                fail("Can't reach \(url.host ?? "the content server"): \(why). "
                     + "The first start downloads the game from it.")
                return
            }
        }
        if account.state != .done {
            guard let saved = BarAccount.saved else {
                showSignIn()
                return
            }
            guard let me = await signInBar(saved.name, saved.password) else { return }
            await finish(me: me)
            return
        }
        await finish(me: LobbyApp.shared.me)
    }

    private func showSignIn() {
        running = false
        account.state = .working
        account.detail = "sign in"
        if barName.isEmpty { barName = BarAccount.name ?? "" }
        let wantsRegister = UserDefaults.standard.string(forKey: "BarTestBarScreen") == "register"
        accountScreen = wantsRegister && !testSubmitted ? .register : .signIn
        if accountScreen == .register { account.detail = "new account" }
        if testSubmit, !testSubmitted {
            testSubmitted = true
            if accountScreen == .register { submitRegister() } else { submitSignIn() }
        }
    }

    /// The form's Sign in.
    func submitSignIn() {
        let n = barName.trimmingCharacters(in: .whitespaces)
        guard !n.isEmpty else { accountError = "Enter your BAR name"; errorIsBARs = false; return }
        guard !barPassword.isEmpty else { accountError = "Enter your password"; errorIsBARs = false; return }
        accountError = nil
        banned = false
        let pw = barPassword
        task?.cancel()
        task = Task {
            guard let me = await signInBar(n, pw) else { return }
            await finish(me: me)
        }
    }

    /// Make an account (in the app, in place of a website link): the form, then the code.
    func openRegister() {
        accountError = nil
        banned = false
        barPassword2 = ""
        account.detail = "new account"
        accountScreen = .register
    }

    func closeRegister() {
        accountError = nil
        account.detail = "sign in"
        accountScreen = .signIn
    }

    /// Make account: REGISTER, then sign in, which asks for the email code.
    func submitRegister() {
        let n = barName.trimmingCharacters(in: .whitespaces)
        let email = barEmail.trimmingCharacters(in: .whitespaces)
        banned = false
        guard SpringLobby.validBarName(n) else { accountError = SpringLobby.barNameRule; errorIsBARs = false; return }
        guard !barPassword.isEmpty else { accountError = "Choose a password"; errorIsBARs = false; return }
        guard barPassword == barPassword2 else { accountError = "The passwords are not the same"; errorIsBARs = false; return }
        guard email.contains("@"), email.contains("."), !email.contains(" ") else { accountError = "Enter your email address"; errorIsBARs = false; return }
        guard let lobby = LobbyApp.shared.service as? SpringLobby else { accountError = "Not on this lobby"; errorIsBARs = false; return }
        accountError = nil
        let pw = barPassword
        task?.cancel()
        task = Task {
            accountBusy = true
            do {
                try await lobby.register(name: n, password: pw, email: email)
            } catch LobbyError.denied(let why) {
                accountBusy = false
                accountError = why
                errorIsBARs = true
                AppLog.write("launch: BAR refused the new account \(n): \(why)")
                return
            } catch {
                accountBusy = false
                errorIsBARs = false
                accountError = "Can't reach BAR's lobby: \((error as? LobbyError)?.description ?? error.localizedDescription)"
                return
            }
            AppLog.write("launch: BAR account \(n) made")
            BarAccount.name = n
            BarAccount.password = pw
            guard let me = await signInBar(n, pw) else { return }
            await finish(me: me)
        }
    }

    /// The email code's Confirm. A wrong code keeps the line for another try.
    func confirmCode() {
        guard code.count == 6, let lobby = LobbyApp.shared.service as? SpringLobby else { return }
        let c = code
        task?.cancel()
        task = Task {
            accountBusy = true
            do {
                let me = try await lobby.confirmAgreement(code: c)
                accountBusy = false
                signedIn(me)
                await finish(me: me)
            } catch LobbyError.denied(let why) {
                accountBusy = false
                accountError = why
                errorIsBARs = true
                code = ""
            } catch {
                accountBusy = false
                accountScreen = .none
                account.state = .failed
                account.detail = "not signed in"
                fail("BAR's lobby said: \((error as? LobbyError)?.description ?? error.localizedDescription)")
            }
        }
    }

    /// The email code's Cancel: back to the sign-in form, line closed.
    func cancelCode() {
        task?.cancel()
        let svc = LobbyApp.shared.service
        Task { await svc.signOut() }
        code = ""
        accountError = nil
        account.state = .working
        account.detail = "sign in"
        accountScreen = .signIn
    }

    /// Signs in to BAR; nil when the window now shows a form, the code or a failure.
    private func signInBar(_ name: String, _ password: String) async -> User? {
        let app = LobbyApp.shared
        let svc = app.service
        accountBusy = true
        defer { accountBusy = false }
        account.state = .working
        account.detail = name
        app.social.start()
        // BAR's login queue: say so while it lasts.
        let events = svc.events()
        let watch = Task {
            for await e in events {
                if case .loginQueued = e { account.detail = "\(name), in BAR's queue" }
            }
        }
        defer { watch.cancel() }
        do {
            let me = try await svc.signIn(name: name, password: password)
            BarAccount.name = name
            BarAccount.password = password
            signedIn(me)
            return me
        } catch LobbyError.emailCodeNeeded {
            // The password is right: keep it. The line stays open for the code.
            BarAccount.name = name
            BarAccount.password = password
            account.detail = "\(name), not verified"
            accountError = nil
            code = UserDefaults.standard.string(forKey: "BarTestBarCode") ?? ""
            accountScreen = .code
            AppLog.write("launch: BAR wants the email code for \(name)")
            if testSubmit, code.count == 6 { confirmCode() }
            return nil
        } catch LobbyError.denied(let why) {
            // Never retried by itself: BAR allows 4 tries a minute.
            BarAccount.name = name
            BarAccount.forgetPassword()
            barName = name
            account.state = .failed
            account.detail = "not signed in"
            accountError = why
            errorIsBARs = true
            banned = LaunchFlow.isBan(why)
            accountScreen = .signIn
            AppLog.write("launch: BAR refused \(name): \(why)")
            return nil
        } catch is CancellationError {
            return nil
        } catch {
            let said = (error as? LobbyError)?.description ?? error.localizedDescription
            server.state = .failed
            server.detail = "Not reachable"
            if BarAccount.saved == nil {
                // Typed in the form: say so under it, the form stays.
                account.state = .working
                account.detail = "sign in"
                accountError = "Can't reach BAR's lobby"
                errorIsBARs = false
                banned = false
                accountScreen = .signIn
                AppLog.write("launch: can't reach BAR's lobby: \(said)")
                return nil
            }
            accountScreen = .none
            account.state = .waiting
            account.detail = ""
            fail("Can't reach BAR's lobby: \(said)")
            return nil
        }
    }

    private func signedIn(_ me: User) {
        account.state = .done
        account.detail = me.name
        accountScreen = .none
        accountError = nil
        LobbyApp.shared.me = me
    }

    /// DENIED for a banned or suspended account: no Sign in button, only BAR's words.
    nonisolated static func isBan(_ reason: String) -> Bool {
        let r = reason.lowercased()
        return r.contains("banned") || r.contains("suspended")
    }

    /// "Your login already has the name 'x'. ..." (an own lobby's refusal) gives x.
    nonisolated static func existingName(in refusal: String) -> String? {
        guard let r = refusal.range(of: "already has the name '") else { return nil }
        let rest = refusal[r.upperBound...]
        guard let end = rest.firstIndex(of: "'") else { return nil }
        let n = String(rest[..<end])
        return LocalLobby.validName(n) ? n : nil
    }

    private func fail(_ text: String) {
        failure = text
        offerChangeName = false
        suggestedName = nil
        running = false
        AppLog.write("launch: \(text)")
    }

    // MARK: BAR's art

    /// Go on without BAR's art: the plain stand-ins until a later launch fetches it.
    func skipArt() {
        artSkipped = true
        artFailed = false
        failure = nil
        art.detail = "Plain look for now"
        running = false
        AppLog.write("launch: on without BAR's art")
        start()
    }

    /// Fetches BAR's lobby art from BAR's public sources (the build's art manifest).
    private func fetchArt() async -> Bool {
        art.state = .working
        art.detail = "Starting"
        guard let store = RuntimeArt.store() else {
            art.state = .failed
            art.detail = "No manifest"
            artFailed = true
            fail("This build's art list is missing or damaged, so BAR's art cannot be fetched.")
            return false
        }
        if RuntimeArt.refused {
            art.state = .failed
            art.detail = "Refused"
            artFailed = true
            fail("Simulator: BAR's art is not fetched from BAR's servers without -BarAllowLiveLobby YES or -BarArtSource.")
            return false
        }
        heading = "Getting BAR's art"
        fraction = 0
        leftLine = ""
        rightLine = ""
        downloading = true
        startedAt = Date()
        do {
            try await store.fetch { p in
                Task { @MainActor [weak self] in self?.showArt(p) }
            }
            downloading = false
            art.state = .done
            art.detail = "\(store.manifest.items.count) files"
            AppLog.write(String(format: "lobby art fetched: %d files in %.1f s", store.manifest.items.count,
                                Date().timeIntervalSince(startedAt)))
            BarArt.useFetched(store.directory)
            LobbyApp.shared.artVersion += 1
            return true
        } catch is CancellationError {
            downloading = false
            return false
        } catch {
            downloading = false
            art.state = .failed
            art.detail = "Not fetched"
            artFailed = true
            AppLog.write("lobby art fetch failed: \(error)")
            fail("Could not get BAR's art: \(LobbyArt.reason(error)). The app works without it; Retry fetches what is missing.")
            // Test hook: `-BarTestArtContinue YES` presses Continue, for the stand-ins' screens.
            if UserDefaults.standard.bool(forKey: "BarTestArtContinue") {
                Task { @MainActor in self.skipArt() }
            }
            return false
        }
    }

    private func showArt(_ p: LobbyArt.Progress) {
        guard downloading, failure == nil else { return }
        art.detail = "\(p.done) of \(p.total)"
        fraction = p.fraction
        leftLine = "\(p.done) of \(p.total) files"
        rightLine = String(format: "%.1f MB", Double(p.bytes) / 1e6)
    }

    // MARK: Content

    private func sync() async -> Bool {
        guard let manifest = Settings.contentURL else {
            // No content server: rooms fetch their game and map from BAR's mirrors.
            content.state = .done
            content.detail = OfflinePlay.contentReady ? GameInfo.load().summary : "From BAR's mirrors"
            return true
        }
        content.state = .working
        content.detail = "Checking"
        spaceChecked = false
        startedAt = Date()
        beginBackgroundTask()
        defer { endBackgroundTask() }
        let cfg = SyncConfiguration(manifestURL: manifest, contentDirectory: AppPaths.contentDir)
        let syncer = ContentSync(configuration: cfg)
        do {
            let report = try await syncer.sync { p in
                Task { @MainActor [weak self] in self?.show(p) }
            }
            AppLog.write("content \(report.upToDate ? "up to date" : "synced"): manifest \(report.manifestID.prefix(12)), "
                + "\(report.downloadedFiles) files \(report.downloadedBytes) bytes downloaded, \(report.deletedFiles) deleted, "
                + String(format: "%.1f s", report.seconds) + (report.manifestFromCache ? ", cached manifest" : ""))
            downloading = false
            content.state = .done
            content.detail = GameInfo.load().summary
            // The lobby data and minimaps, kept for the skirmish screen offline.
            Task { await OfflinePlay.warmCache() }
            return true
        } catch is CancellationError {
            return false
        } catch {
            if failure != nil { return false }   // already stopped for space
            content.state = .failed
            if LaunchFlow.isOutOfSpace(error) {
                noSpace(need: LaunchFlow.spareBytes, free: LaunchFlow.freeBytes())
            } else {
                AppLog.write("content sync failed: \(error)")
                fail("Could not get the game content: \(error.localizedDescription). Downloaded files are kept; Retry carries on.")
            }
            return false
        }
    }

    private func show(_ p: SyncProgress) {
        guard failure == nil else { return }
        if p.phase == .downloading, p.bytesTotal > 0, !spaceChecked {
            spaceChecked = true
            let need = p.bytesTotal - p.bytesDone + LaunchFlow.spareBytes
            if let free = LaunchFlow.freeBytes(), free < need {
                task?.cancel()
                content.state = .failed
                noSpace(need: need, free: free)
                return
            }
        }
        switch p.phase {
        case .manifest: content.detail = "Fetching the file list"
        case .checking, .verifying: content.detail = "Checking files"
        case .downloading: content.detail = "Downloading"
        case .deleting: content.detail = "Removing old files"
        case .done: content.detail = "Up to date"
        }
        guard p.phase == .downloading, p.bytesTotal > 0 else { return }
        downloading = true
        heading = "Downloading game content"
        fraction = Double(p.bytesDone) / Double(p.bytesTotal)
        leftLine = String(format: "%@ of %@", LaunchFlow.size(p.bytesDone), LaunchFlow.size(p.bytesTotal))
        var right = "\(LaunchFlow.group(p.filesDone)) of \(LaunchFlow.group(p.filesTotal)) files"
        let t = Date().timeIntervalSince(startedAt)
        if fraction > 0.02, t > 5 {
            let left = t / fraction - t
            right += left < 90 ? ", under 2 min left" : ", \(Int(left / 60)) min left"
        }
        if p.filesFailed > 0 { right += ", \(p.filesFailed) failed" }
        rightLine = right
    }

    /// Room kept free beyond the download: the engine's cache, shaders and logs.
    nonisolated static let spareBytes: Int64 = 300_000_000

    nonisolated static func freeBytes() -> Int64? {
        let v = try? AppPaths.writeDir.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey])
        return v?.volumeAvailableCapacityForImportantUsage
    }

    private func noSpace(need: Int64, free: Int64?) {
        let freeText = free.map { String(format: "%.1f GB", Double($0) / 1e9) } ?? "too little"
        AppLog.write("content sync stopped: not enough space, need \(need) bytes, free \(free ?? -1)")
        fail(String(format: "Not enough space: the game needs %.1f GB more and %@ is free. ", Double(need) / 1e9, freeText)
             + "Free some space (Settings, General, iPhone Storage), then Retry.")
    }

    nonisolated private static func isOutOfSpace(_ error: Error) -> Bool {
        let e = error as NSError
        return (e.domain == NSCocoaErrorDomain && e.code == NSFileWriteOutOfSpaceError)
            || (e.domain == NSPOSIXErrorDomain && e.code == Int(ENOSPC))
            || (e.userInfo[NSUnderlyingErrorKey] as? Error).map(isOutOfSpace) ?? false
    }

    private func beginBackgroundTask() {
        // A quick app switch should not cost the sync; iOS gives about 30 s.
        guard backgroundTask == .invalid else { return }
        backgroundTask = UIApplication.shared.beginBackgroundTask(withName: "content sync") { [weak self] in
            Task { @MainActor in self?.endBackgroundTask() }
        }
    }

    private func endBackgroundTask() {
        if backgroundTask != .invalid {
            UIApplication.shared.endBackgroundTask(backgroundTask)
            backgroundTask = .invalid
        }
    }

    // MARK: Helpers

    /// nil when the content host answers over HTTP; otherwise why not.
    static func probe(_ url: URL) async -> String? {
        var req = URLRequest(url: url)
        req.httpMethod = "HEAD"
        req.timeoutInterval = 8
        do {
            _ = try await URLSession.shared.data(for: req)
            return nil
        } catch let e as URLError {
            switch e.code {
            case .notConnectedToInternet: return "no network"
            case .timedOut: return "no answer"
            case .cannotFindHost, .dnsLookupFailed: return "name not found"
            case .cannotConnectToHost: return "connection refused"
            default: return e.localizedDescription
            }
        } catch {
            return error.localizedDescription
        }
    }

    /// "1.32 GB", "640 MB".
    nonisolated static func size(_ b: Int64) -> String {
        b >= 1_000_000_000 ? String(format: "%.2f GB", Double(b) / 1e9) : String(format: "%.0f MB", Double(b) / 1e6)
    }

    /// 3112 as "3 112", as BAR's lobby writes it.
    nonisolated static func group(_ n: Int) -> String {
        let s = String(n)
        guard s.count > 3 else { return s }
        var out = ""
        for (i, c) in s.enumerated() {
            if i > 0, (s.count - i) % 3 == 0 { out.append(" ") }
            out.append(c)
        }
        return out
    }

    static func randomTip() -> String {
        guard let data = try? Data(contentsOf: BarArt.root.appendingPathComponent("text/tips.json")),
              let tips = try? JSONDecoder().decode([String: String].self, from: data),
              let t = tips.values.randomElement() else { return "" }
        return t.replacingOccurrences(of: "\n", with: " ")
    }
}

/// Game and map names from the manifest BarContent cached, for display.
struct GameInfo {
    var game = "?"
    var map = "?"
    var engine = "?"
    var maps = 0

    /// "BAR test-32096, 6 maps".
    var summary: String {
        let g = game.replacingOccurrences(of: "Beyond All Reason ", with: "BAR ")
        return maps > 0 ? "\(g), \(maps) maps" : g
    }

    static func load() -> GameInfo {
        struct F: Decodable { var path: String? }
        struct M: Decodable { var game: String?; var map: String?; var engine: String?; var files: [F]? }
        guard let data = try? Data(contentsOf: AppPaths.cachedManifest),
              let m = try? JSONDecoder().decode(M.self, from: data) else { return GameInfo() }
        let maps = m.files?.filter { ($0.path ?? "").hasPrefix("maps/") && !($0.path ?? "").hasSuffix(".gz") }.count ?? 0
        return GameInfo(game: m.game ?? "?", map: m.map ?? "?", engine: m.engine ?? "?", maps: maps)
    }
}
