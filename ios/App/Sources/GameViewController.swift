import QuartzCore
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
        // Half the native pixels to start with (docs/ios.md, Input); the renderer may change it.
        let scale = max(1, (window?.screen.nativeScale ?? 2) / 2)
        metalLayer.contentsScale = scale
        metalLayer.drawableSize = CGSize(width: bounds.width * scale, height: bounds.height * scale)
    }
}

/// The game screen. Starts the engine and shows its progress from infolog.txt until
/// the renderer takes over the screen.
final class GameViewController: LandscapeViewController {
    private let launch: EngineLaunch
    private let gameView = GameView()
    private let statusLabel = UILabel()
    private let bannerLabel = UILabel()
    private let quitButton = UIButton(type: .system)
    private var timer: Timer?
    private let logReader = InfologReader(url: AppPaths.infolog)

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
        quitButton.setTitle("Close the app", for: .normal)
        quitButton.isHidden = true
        quitButton.addTarget(self, action: #selector(quit), for: .touchUpInside)
        let stack = UIStackView(arrangedSubviews: [statusLabel, bannerLabel, quitButton])
        stack.axis = .vertical
        stack.alignment = .leading
        stack.spacing = 10
        stack.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.leadingAnchor, constant: 16),
            stack.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor, constant: 16),
            stack.trailingAnchor.constraint(lessThanOrEqualTo: view.safeAreaLayoutGuide.trailingAnchor, constant: -16),
        ])
        GameSession.shared.onReturn = { [weak self] away, suspended in
            self?.showReturn(away: away, suspended: suspended)
        }
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        guard timer == nil else { return }
        do {
            try EngineHost.shared.start(launch, layer: Engines.linked.rendersToLayer ? gameView.metalLayer : nil) {
                [weak self] code in self?.engineExited(code)
            }
            GameSession.shared.gameStarted()
        } catch {
            statusLabel.text = "\(error)"
            quitButton.isHidden = false
            return
        }
        refresh()
        timer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in self?.refresh() }
    }

    private func refresh() {
        let s = logReader.read()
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

    private func showReturn(away: TimeInterval, suspended: Bool) {
        bannerLabel.isHidden = false
        bannerLabel.text = suspended
            ? "You were away \(Int(away)) s and iOS paused the app. The host has probably dropped you."
            : "You were away \(Int(away)) s. The game kept running."
    }

    private func engineExited(_ code: Int32) {
        GameSession.shared.gameEnded()
        timer?.invalidate()
        refresh()
        bannerLabel.isHidden = false
        bannerLabel.text = "The game has ended (engine exit \(code)). The engine runs once per launch: "
            + "close the app and open it again to play another."
        quitButton.isHidden = false
    }

    @objc private func quit() { exit(0) }
}

/// Reads the tail of the engine's infolog for the last frame and sync errors.
final class InfologReader {
    struct State {
        var lastFrame: Int?
        var syncErrors = 0
        var lastNotice: String?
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
            if line.contains("Lost connection") || line.contains("connection timeout")
                || line.contains("timed out") || line.contains("ExitSpringProcess") {
                state.lastNotice = String(line.suffix(120))
            }
        }
        return state
    }
}
