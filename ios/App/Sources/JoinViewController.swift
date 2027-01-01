import UIKit

/// Screen 2: where the host is and who we are. Join writes the start script and
/// starts the engine (Engine.swift).
final class JoinViewController: ShellViewController, UITextFieldDelegate {
    private let game: GameInfo
    private let hostField = UITextField()
    private let portField = UITextField()
    private let nameField = UITextField()
    private let joinButton = UIButton(type: .system)
    private let errorLabel = UILabel()
    /// "Invite from max": shown when a tapped invite filled in the host and port.
    private let inviteLabel = UILabel()
    /// Graphics quality: Auto (the tier the app picks, named in the title), Low, Medium, High.
    private let qualityControl = UISegmentedControl()
    /// Set when this screen follows a game: the engine's exit code.
    private let ended: Int32?
    /// An offline game waits for its textures on a phone without BC (PhoneTextures).
    private var preparing = false

    init(game: GameInfo, ended: Int32? = nil) {
        self.game = game
        self.ended = ended
        super.init(nibName: nil, bundle: nil)
    }
    required init?(coder: NSCoder) { fatalError() }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .black

        let title = label("Join a game", size: 26, weight: .bold)
        let info = label("\(game.game)\nHost map: \(game.map)", size: 14, color: .lightGray)
        info.numberOfLines = 0

        configure(hostField, placeholder: "Host", text: Settings.host, keyboard: .URL)
        configure(portField, placeholder: "Port", text: String(Settings.port), keyboard: .numberPad)
        configure(nameField, placeholder: "Player name", text: Settings.playerName, keyboard: .asciiCapable)
        // Portrait (ShellViewController): fields take the screen's width, the port a fixed 90.
        portField.widthAnchor.constraint(equalToConstant: 90).isActive = true
        let hostRow = UIStackView(arrangedSubviews: [hostField, portField])
        hostRow.spacing = 10

        let auto = Quality.autoTier()
        for (i, t) in (["Auto (\(auto.title))"] + QualityTier.allCases.map(\.title)).enumerated() {
            qualityControl.insertSegment(withTitle: t, at: i, animated: false)
        }
        qualityControl.selectedSegmentIndex = Quality.choice.flatMap { QualityTier.allCases.firstIndex(of: $0) }.map { $0 + 1 } ?? 0
        qualityControl.overrideUserInterfaceStyle = .dark
        let qualityRow = UIStackView(arrangedSubviews: [label("Graphics", size: 15, color: .lightGray), qualityControl])
        qualityRow.axis = .vertical
        qualityRow.spacing = 6

        joinButton.setTitle("Join", for: .normal)
        joinButton.titleLabel?.font = .systemFont(ofSize: 22, weight: .semibold)
        joinButton.addTarget(self, action: #selector(join), for: .touchUpInside)

        errorLabel.textColor = .systemRed
        errorLabel.font = .systemFont(ofSize: 14)
        let warning = label("Keep the app open while you play. In the background your game stops "
                            + "after about 30 seconds, and the host can drop you.", size: 13, color: .systemOrange)
        warning.numberOfLines = 0

        // After a game: Join starts the next one (EngineHost runs one game at a time).
        if let ended {
            title.text = ended == 0 ? "Game over" : "The game stopped"
            joinButton.setTitle("Join again", for: .normal)
            errorLabel.textColor = .white
            errorLabel.numberOfLines = 0
            errorLabel.textAlignment = .center
            errorLabel.text = ended == 0 ? nil : "Engine exit code \(ended)."
        }

        inviteLabel.font = .systemFont(ofSize: 15, weight: .semibold)
        inviteLabel.textColor = .systemGreen
        inviteLabel.textAlignment = .center
        inviteLabel.isHidden = true

        let stack = UIStackView(arrangedSubviews: [title, inviteLabel, info, hostRow, nameField, qualityRow, joinButton, errorLabel, warning])
        stack.axis = .vertical
        stack.alignment = .fill
        stack.spacing = 12
        stack.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(stack)
        let guide = view.safeAreaLayoutGuide
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: guide.leadingAnchor, constant: 20),
            stack.trailingAnchor.constraint(equalTo: guide.trailingAnchor, constant: -20),
            stack.topAnchor.constraint(equalTo: guide.topAnchor, constant: 24),
        ])
        view.addGestureRecognizer(UITapGestureRecognizer(target: view, action: #selector(UIView.endEditing(_:))))
        NotificationCenter.default.addObserver(self, selector: #selector(applyInvite),
                                               name: Push.inviteArrived, object: nil)
        applyInvite()
    }

    /// A tapped invite fills in its host and port. The player still taps Join.
    @objc private func applyInvite() {
        guard let invite = PushInvite.pending else { return }
        inviteLabel.isHidden = false
        hostField.text = invite.host
        portField.text = String(invite.port)
        inviteLabel.text = "Invite from \(invite.from), room \(invite.room). Tap Join."
        errorLabel.text = nil
        PushInvite.pending = nil
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        GameSession.askForNotifications()
        // Test hook: -BarAutoJoin joins at once; after a game, -BarRepeat N joins again,
        // BarRepeatDelay seconds (default 20) later, until N games have run in this launch.
        guard Settings.autoJoin, !EngineHost.shared.running else { return }
        let runs = EngineHost.shared.runs
        if runs == 0 {
            join()
        } else if runs < Settings.repeatGames {
            AppLog.write("repeat: game \(runs + 1) of \(Settings.repeatGames) in \(Int(Settings.repeatDelay)) s")
            DispatchQueue.main.asyncAfter(deadline: .now() + Settings.repeatDelay) { [weak self] in
                guard let self, self.view.window != nil else { return }
                self.join()
            }
        }
    }

    func textFieldShouldReturn(_ textField: UITextField) -> Bool {
        textField.resignFirstResponder()
        return true
    }

    @objc private func join() {
        view.endEditing(true)
        guard !EngineHost.shared.running else { return }
        // An offline game (-BarSkirmish YES) joins no host: loopback stands in for it.
        let skirmish = UserDefaults.standard.bool(forKey: "BarSkirmish")
        var host = hostField.text?.trimmingCharacters(in: .whitespaces) ?? ""
        if skirmish && host.isEmpty { host = "127.0.0.1" }
        let name = nameField.text?.trimmingCharacters(in: .whitespaces) ?? ""
        guard !host.isEmpty, host.allSatisfy({ $0.isLetter || $0.isNumber || ".-:".contains($0) }) else {
            errorLabel.text = "Host must be a name or an address"; return
        }
        guard let port = Int(portField.text ?? ""), (1...65535).contains(port) else {
            errorLabel.text = "Port must be a number from 1 to 65535"; return
        }
        // The name goes into the start script; keep to what a script value can hold.
        guard !name.isEmpty, name.count <= 32,
              name.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber || "_-[]".contains($0)) }) else {
            errorLabel.text = "Name: letters, digits, _ - [ ], up to 32"; return
        }
        if skirmish && PhoneTextures.shared.needed && !preparing {
            // The game's and map's textures first, as the skirmish screen does; quick
            // when they are done already.
            preparing = true
            joinButton.isEnabled = false
            errorLabel.text = "Preparing textures"
            let d = UserDefaults.standard.string(forKey: "BarSkirmishMap") ?? ""
            let map = d.isEmpty ? Skirmish(game: "").map : d
            Task { @MainActor [weak self] in
                await PhoneTextures.shared.prepare(map: map)
                guard let self else { return }
                self.joinButton.isEnabled = true
                self.errorLabel.text = nil
                self.join()
                self.preparing = false
            }
            return
        }
        if !skirmish { Settings.host = host }
        Settings.port = port
        Settings.playerName = name
        Push.shared.sendToLobby()
        let q = qualityControl.selectedSegmentIndex
        Quality.choice = q > 0 ? QualityTier.allCases[q - 1] : nil
        swap(to: GameViewController(launch: EngineLaunch(host: host, port: port, playerName: name)))
    }

    private func label(_ text: String, size: CGFloat, weight: UIFont.Weight = .regular,
                       color: UIColor = .white) -> UILabel {
        let l = UILabel()
        l.text = text
        l.font = .systemFont(ofSize: size, weight: weight)
        l.textColor = color
        l.textAlignment = .center
        return l
    }

    private func configure(_ f: UITextField, placeholder: String, text: String, keyboard: UIKeyboardType) {
        f.placeholder = placeholder
        f.text = text
        f.keyboardType = keyboard
        f.autocapitalizationType = .none
        f.autocorrectionType = .no
        f.spellCheckingType = .no
        f.borderStyle = .roundedRect
        f.returnKeyType = .done
        f.delegate = self
        f.overrideUserInterfaceStyle = .dark
    }
}
