import SwiftUI
import UIKit

/// Launch and login (mockup docs/img/lobby-1-loading.png): BAR's loading art, the
/// heading logo, and one window at the bottom with the three steps, the download, a tip.
/// On BAR's official lobby the same window holds the server choice, the BAR sign-in, Make
/// an account and the email code (mockups docs/img/lobby-signin-*.png). Holding the logo
/// for two seconds opens the old join screen (debug).
struct LaunchScreen: View {
    @Environment(LobbyApp.self) private var app
    enum Field: Hashable { case name, password, password2, email, code }
    @FocusState private var focus: Field?

    var body: some View {
        @Bindable var flow = app.launch
        ZStack {
            BarBackgroundView(style: .loading)
            // BAR's load screen darkens its lower edge so the panel reads.
            LinearGradient(stops: [.init(color: .clear, location: 0.55),
                                   .init(color: .black.opacity(0.2), location: 0.7),
                                   .init(color: .black.opacity(0.55), location: 0.85),
                                   .init(color: .black.opacity(0.85), location: 1)],
                           startPoint: .top, endPoint: .bottom)
                .ignoresSafeArea()
            // Scrolls only when the forms and the keyboard leave too little room.
            GeometryReader { g in
                ScrollViewReader { proxy in
                    ScrollView(.vertical, showsIndicators: false) {
                        VStack(spacing: 0) {
                            BarArt.image("logo/headinglarge.png")
                                .aspectRatio(1920 / 666, contentMode: .fit)
                                .frame(width: 250)
                                .padding(.top, 34)
                                .onLongPressGesture(minimumDuration: 2) { app.host?.showDebugJoin() }
                            Spacer(minLength: 12)
                            panel(flow)
                        }
                        .padding(.horizontal, Bar.margin)
                        .padding(.bottom, 6)
                        .frame(minHeight: g.size.height)
                    }
                    .scrollBounceBehavior(.basedOnSize)
                    .scrollDismissesKeyboard(.interactively)
                    .onChange(of: focus) { _, f in
                        // Over the keyboard: the field being typed in on Make an account,
                        // otherwise the form's main button with the field above it.
                        guard let f else { return }
                        let register = app.launch.accountScreen == .register
                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) {
                            withAnimation { proxy.scrollTo(register ? AnyHashable(f) : AnyHashable("primary"),
                                                           anchor: register ? .center : .bottom) }
                        }
                    }
                }
            }
        }
        .onAppear { app.launch.start() }
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.didBecomeActiveNotification)) { _ in
            // Back from the Tailscale app or the background after a failure: try again.
            // Not after another device took the name: that waits for Sign in here.
            if app.launch.failure != nil, app.launch.elsewhere == nil { app.launch.retry() }
        }
    }

    @ViewBuilder
    private func panel(_ flow: LaunchFlow) -> some View {
        @Bindable var flow = flow
        let bar = flow.official
        let barBlock = bar && (flow.elsewhere != nil || flow.accountScreen != .none)
        VStack(alignment: .leading, spacing: 0) {
            if flow.chooseServer {
                serverChoice(flow)
            } else {
                if bar {
                    step(flow.server, icon: nil)
                    step(flow.account, icon: nil)
                } else {
                    step(flow.tailscale, icon: nil)
                    step(flow.server, icon: nil)
                }
                step(flow.content, icon: .download)
            }
            if flow.chooseServer {
                EmptyView()
            } else if flow.askName {
                nameBlock(flow)
            } else if bar, flow.elsewhere != nil {
                barElsewhereBlock(flow)
            } else if bar, flow.accountScreen == .signIn {
                signInBlock(flow)
            } else if bar, flow.accountScreen == .register {
                registerBlock(flow)
            } else if bar, flow.accountScreen == .code {
                codeBlock(flow)
            } else if let f = flow.failure {
                failureBlock(f, flow)
            } else if flow.downloading {
                downloadBlock(flow)
            }
            if !flow.tip.isEmpty && !flow.askName && !flow.chooseServer && !barBlock {
                BarLine().padding(.top, 14)
                HStack(alignment: .firstTextBaseline, spacing: 12) {
                    Text("TIP").barText(11, .heading, Bar.gold)
                    Text(flow.tip).barText(11.5, .regular, Color(r: 225, g: 225, b: 225))
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(.top, 14)
            }
        }
        .padding(.horizontal, 18)
        .padding(.top, 14)
        .padding(.bottom, 22)
        .barWindow()
    }

    private func step(_ s: LaunchFlow.Step, icon: BarIconName?) -> some View {
        HStack(spacing: 10) {
            Group {
                switch s.state {
                case .done: BarIcon(.ready(true), size: 18)
                case .failed: BarIcon(.ready(false), size: 18)
                case .working: BarIcon(icon ?? .file("images/connecting.png"), size: 18)
                case .waiting: BarIcon(icon ?? .ready(true), size: 18, alpha: 0.25)
                }
            }
            .frame(width: 18)
            Text(s.title).barText(13, .medium, s.state == .waiting ? Bar.grey : Bar.white)
            Spacer(minLength: 8)
            Text(s.detail).barText(11, .regular, s.state == .failed ? Bar.red : Bar.grey)
                .lineLimit(1).minimumScaleFactor(0.75)
        }
        .frame(height: 27)
    }

    private func downloadBlock(_ flow: LaunchFlow) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text(flow.heading).barText(14, .heading)
                Spacer()
                Text("\(Int(flow.fraction * 100))%").barText(14, .heading)
            }
            BarProgress(fraction: flow.fraction).padding(.top, 6)
            HStack {
                Text(flow.leftLine).barText(11, .regular, Bar.grey)
                Spacer()
                Text(flow.rightLine).barText(11, .regular, Bar.grey).lineLimit(1).minimumScaleFactor(0.8)
            }
            .padding(.top, 8)
        }
        .padding(.top, 14)
    }

    private func failureBlock(_ text: String, _ flow: LaunchFlow) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(text).barText(12, .regular, Bar.red).fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 8) {
                if flow.offerTailscale {
                    BarButton("Open Tailscale", kind: .link, size: 12.5, height: 40) {
                        UIApplication.shared.open(URL(string: "tailscale://")!) { ok in
                            if !ok, let u = URL(string: "https://apps.apple.com/app/tailscale/id1470499037") {
                                UIApplication.shared.open(u)
                            }
                        }
                    }
                }
                if flow.elsewhere != nil {
                    BarButton("Sign in here", kind: .link, focused: true, size: 12.5, height: 40) { flow.signInHere() }
                } else if let n = flow.suggestedName {
                    BarButton("Sign in as \(n)", kind: .link, focused: true, size: 12.5, height: 40) { flow.signIn(as: n) }
                } else {
                    BarButton("Retry", kind: .simple, size: 12.5, height: 40) { flow.retry() }
                }
                if flow.offerChangeName {
                    BarButton("Change name", kind: .simple, size: 12.5, height: 40) { flow.changeName() }
                }
            }
        }
        .padding(.top, 14)
    }

    private func nameBlock(_ flow: LaunchFlow) -> some View {
        @Bindable var flow = flow
        return VStack(alignment: .leading, spacing: 8) {
            Text("Your name").barText(14, .heading)
            Text("What other players see, on phones and PCs. One name per Tailscale login; you can rename it in Settings.")
                .barText(11, .regular, Bar.grey).fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 8) {
                BarEditBox("Name", text: $flow.name) { flow.confirmName() }
                BarButton("Continue", kind: .link, focused: true, size: 13, height: 40) { flow.confirmName() }
                    .frame(width: 104)
            }
            if let e = flow.nameError { Text(e).barText(11, .regular, Bar.red) }
        }
        .padding(.top, 14)
    }
    // MARK: BAR's official lobby (mockups docs/img/lobby-signin-*.png)

    /// Mockup 1: where to play, as two picture cards; BAR's lobby is picked by default.
    private func serverChoice(_ flow: LaunchFlow) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Where do you want to play?").barText(19, .heading).padding(.top, 4)
            serverCard(.official, flow, picture: "backgrounds/loadingscreen_3.jpg", icon: .file("logo/bar-icon.png"),
                       lines: ("Everyone, PC and phone", "Needs a BAR account"))
            serverCard(.own, flow, picture: "backgrounds/loadingscreen_10.jpg", icon: .friend,
                       lines: ("Friends on Tailscale", "No password"))
            BarButton("Continue", kind: .positive, focused: true, size: 17, face: .heading, height: 52) { flow.confirmServer() }
                .padding(.top, 4)
            Text("You can switch later in Settings").barText(12, .regular, Bar.grey)
                .frame(maxWidth: .infinity).padding(.top, 2)
        }
        .padding(.top, 4)
    }

    private func serverCard(_ mode: LobbyServerMode, _ flow: LaunchFlow, picture: String, icon: BarIconName,
                            lines: (String, String)) -> some View {
        let on = flow.serverPick == mode
        return Button { flow.serverPick = mode } label: {
            ZStack(alignment: .bottomLeading) {
                BarArt.image(picture).aspectRatio(contentMode: .fill)
                    .frame(maxWidth: .infinity).frame(height: 184).clipped()
                    .overlay(LinearGradient(colors: [.black.opacity(0.15), .black.opacity(0.92)],
                                            startPoint: .top, endPoint: .bottom))
                    .overlay(Color.black.opacity(on ? 0 : 0.35))
                    .clipShape(RoundedRectangle(cornerRadius: 5))
                HStack(alignment: .center, spacing: 10) {
                    BarIcon(icon, size: 46)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(mode.serverName).barText(19, .heading)
                        Text(lines.0).barText(13.5, .regular, Color(r: 230, g: 230, b: 230))
                        Text(lines.1).barText(13.5, .regular, on ? Color(r: 120, g: 210, b: 255) : Color(r: 200, g: 200, b: 200))
                    }
                }
                .padding(.leading, 10).padding(.bottom, 10)
                if on {
                    BarIcon(.ready(true), size: 26)
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topTrailing)
                        .padding(.top, 8).padding(.trailing, 10)
                }
            }
            .padding(4)
            .frame(height: 192)
        }
        .buttonStyle(.bar(on ? .link : .simple, focused: on, k: 1.0))
        .accessibilityAddTraits(on ? .isSelected : [])
    }

    /// Mockups 2 and 4: name, password, then Sign in. BAR's refusal shows in red under the
    /// password in BAR's own words; a ban has no Sign in button.
    private func signInBlock(_ flow: LaunchFlow) -> some View {
        @Bindable var flow = flow
        let failed = flow.accountError != nil
        return VStack(alignment: .leading, spacing: 0) {
            Text("Sign in to BAR").barText(20, .heading).padding(.top, 14)
            fieldLabel("Name").padding(.top, 8)
            BarField(text: $flow.barName, focused: focus == .name, kind: .name)
                .focused($focus, equals: .name).id(Field.name)
                .submitLabel(.next).onSubmit { focus = .password }
            fieldLabel("Password").padding(.top, 18)
            BarField(text: $flow.barPassword, focused: focus == .password, error: failed && flow.errorIsBARs,
                     kind: .password)
                .focused($focus, equals: .password).id(Field.password)
                .submitLabel(.go).onSubmit { if !flow.banned { flow.submitSignIn() } }
            if let e = flow.accountError {
                errorLine(e, bar: flow.errorIsBARs).padding(.top, 14)
            } else {
                keychainLine.padding(.top, 14)
            }
            if !flow.banned {
                BarButton(flow.accountBusy ? "Signing in..." : "Sign in", kind: .positive, focused: true, size: 17,
                          face: .heading, height: 52) { focus = nil; flow.submitSignIn() }
                    .disabled(flow.accountBusy)
                    .padding(.top, 10)
                    .id("primary")
            }
            if failed && flow.errorIsBARs {
                BarButton("Forgot password", kind: .simple, icon: .file("images/external-website.png"), iconSize: 16,
                          size: 12.5, height: 42) { open(LaunchScreen.forgotPassword) }
                    .padding(.top, 14)
            } else {
                HStack(spacing: 8) {
                    BarButton("Make an account", kind: .simple, size: 12.5, height: 42) { flow.openRegister() }
                    BarButton("Change server", kind: .simple, size: 12.5, height: 42) { flow.changeServer() }
                }
                .padding(.top, 14)
            }
        }
        .onAppear {
            if focus == nil, !LaunchScreen.testNoFocus { focus = flow.barName.isEmpty ? .name : .password }
        }
        .onChange(of: flow.barName) { _, _ in if flow.errorIsBARs { flow.accountError = nil; flow.banned = false } }
    }

    /// Make an account, in the app (no mockup; drawn as mockup 2): name, password twice,
    /// email, then BAR's email code.
    private func registerBlock(_ flow: LaunchFlow) -> some View {
        @Bindable var flow = flow
        return VStack(alignment: .leading, spacing: 0) {
            Text("Make a BAR account").barText(20, .heading).padding(.top, 14)
            Text("One account for BAR on PC and phone. BAR emails you a code to finish.")
                .barText(12, .regular, Bar.grey).fixedSize(horizontal: false, vertical: true).padding(.top, 2)
            fieldLabel("Name", note: "letters, digits, _ [ ], up to 20").padding(.top, 8)
            BarField(text: $flow.barName, focused: focus == .name, kind: .name)
                .focused($focus, equals: .name).id(Field.name)
                .submitLabel(.next).onSubmit { focus = .password }
            fieldLabel("Password").padding(.top, 14)
            BarField(text: $flow.barPassword, focused: focus == .password, kind: .newPassword)
                .focused($focus, equals: .password).id(Field.password)
                .submitLabel(.next).onSubmit { focus = .password2 }
            fieldLabel("Password again").padding(.top, 14)
            BarField(text: $flow.barPassword2, focused: focus == .password2, kind: .newPassword)
                .focused($focus, equals: .password2).id(Field.password2)
                .submitLabel(.next).onSubmit { focus = .email }
            fieldLabel("Email").padding(.top, 14)
            BarField(text: $flow.barEmail, focused: focus == .email, kind: .email)
                .focused($focus, equals: .email).id(Field.email)
                .submitLabel(.go).onSubmit { flow.submitRegister() }
            if let e = flow.accountError {
                errorLine(e, bar: flow.errorIsBARs).padding(.top, 14)
            } else {
                keychainLine.padding(.top, 14)
            }
            BarButton(flow.accountBusy ? "Making it..." : "Make account", kind: .positive, focused: true, size: 17,
                      face: .heading, height: 52) { focus = nil; flow.submitRegister() }
                .disabled(flow.accountBusy)
                .padding(.top, 10)
            BarButton("Back to sign in", kind: .simple, size: 13, height: 42) { focus = nil; flow.closeRegister() }
                .padding(.top, 12)
        }
    }

    /// Mockup 3: the six digit code from BAR's email; entering it accepts BAR's terms.
    private func codeBlock(_ flow: LaunchFlow) -> some View {
        @Bindable var flow = flow
        return VStack(alignment: .leading, spacing: 0) {
            Text("Check your email").barText(20, .heading).padding(.top, 16)
            Text("BAR sent a code to the email on this account.")
                .barText(13.5, .regular, Color(r: 220, g: 220, b: 220)).fixedSize(horizontal: false, vertical: true)
                .padding(.top, 4)
            ZStack {
                // The real field, under the boxes: taps reach it, the boxes draw it.
                TextField("", text: $flow.code)
                    .keyboardType(.numberPad)
                    .textContentType(.oneTimeCode)
                    .foregroundStyle(.clear).tint(.clear)
                    .frame(maxWidth: .infinity).frame(height: 64)
                    .focused($focus, equals: .code)
                    .onChange(of: flow.code) { _, v in
                        let d = String(v.filter(\.isNumber).prefix(6))
                        if d != v { flow.code = d }
                    }
                HStack(spacing: 8) {
                    ForEach(0..<6, id: \.self) { i in codeBox(flow.code, i) }
                }
                .allowsHitTesting(false)
            }
            .padding(.top, 14)
            if let e = flow.accountError {
                errorLine(e, bar: true).padding(.top, 14)
            }
            Button { open(LaunchScreen.terms) } label: {
                HStack(spacing: 8) {
                    BarIcon(.file("images/external-website.png"), size: 16, alpha: 0.9)
                    (Text("The code also accepts ").foregroundStyle(Bar.grey)
                        + Text("BAR's terms").foregroundStyle(Bar.link))
                        .font(.bar(12.5)).modifier(BarTextShadow())
                }
            }
            .buttonStyle(.plain)
            .frame(minHeight: Bar.touch)
            .padding(.top, 10)
            BarButton(flow.accountBusy ? "Checking..." : "Confirm", kind: .positive, focused: true, size: 17,
                      face: .heading, height: 52) { focus = nil; flow.confirmCode() }
                .disabled(flow.code.count != 6 || flow.accountBusy)
                .padding(.top, 8)
                .id("primary")
            BarButton("Cancel", kind: .simple, size: 13, height: 42) { focus = nil; flow.cancelCode() }
                .padding(.top, 12)
        }
        .onAppear { if !LaunchScreen.testNoFocus { focus = .code } }
    }

    private func codeBox(_ code: String, _ i: Int) -> some View {
        let chars = Array(code)
        let current = i == chars.count && focus == .code
        return ZStack {
            BarFieldBackground(focused: current, error: false)
            if i < chars.count {
                Text(String(chars[i])).barText(28, .heading)
            } else if current {
                Rectangle().fill(Bar.focus).frame(width: 2, height: 28)
            }
        }
        .frame(maxWidth: .infinity).frame(height: 64)
    }

    /// Mockup 5: BAR's newest sign-in won elsewhere; nothing retries by itself.
    private func barElsewhereBlock(_ flow: LaunchFlow) -> some View {
        let name = BarAccount.name ?? "Your account"
        return VStack(alignment: .leading, spacing: 0) {
            Text("Signed in somewhere else").barText(20, .heading).padding(.top, 18)
            Text("\(name) just signed in on another device, maybe your PC.")
                .barText(14, .regular, Color(r: 225, g: 225, b: 225)).fixedSize(horizontal: false, vertical: true)
                .padding(.top, 4)
            Text("Signing in here signs that one out.").barText(13, .regular, Bar.orange)
                .fixedSize(horizontal: false, vertical: true).padding(.top, 6)
            BarButton("Sign in here", kind: .link, focused: true, size: 17, face: .heading, height: 52) { flow.signInHere() }
                .padding(.top, 14)
            BarButton("Not now", kind: .simple, size: 13, height: 42) { flow.notNow() }
                .padding(.top, 12)
        }
    }

    private func fieldLabel(_ text: String, note: String? = nil) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text(text).barText(12.5, .regular, Bar.grey)
            if let note { Text(note).barText(11, .regular, Bar.dim) }
        }
        .padding(.bottom, 6)
    }

    private var keychainLine: some View {
        HStack(spacing: 8) {
            BarIcon(.lock, size: 16, alpha: 0.8)
            Text("Kept in this phone's Keychain").barText(12, .regular, Bar.grey)
        }
    }

    /// The refusal in red; "BAR's answer" when the words are BAR's own.
    private func errorLine(_ text: String, bar: Bool) -> some View {
        HStack(alignment: .center, spacing: 8) {
            BarIcon(.ready(false), size: 20)
            Text(text).barText(16, .medium, Color(r: 255, g: 110, b: 110))
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 6)
            if bar { Text("BAR's answer").barText(11, .regular, Bar.dim) }
        }
    }

    private func open(_ url: URL) { UIApplication.shared.open(url) }

    /// Test hook (`-BarTestNoFocus YES`): no field takes focus by itself, so screenshots
    /// show the window without the keyboard.
    static let testNoFocus = UserDefaults.standard.bool(forKey: "BarTestNoFocus")

    static let forgotPassword = URL(string: "https://server4.beyondallreason.info/forgot_password")!
    static let terms = URL(string: "https://www.beyondallreason.info/code-of-conduct")!
}

/// The sign-in forms' big edit box (signin_ui.py field()): the skin's panel and edit box
/// border, blue when focused, red when BAR refused it.
struct BarField: View {
    enum Kind { case name, password, newPassword, email }
    @Binding var text: String
    var focused = false
    var error = false
    var kind: Kind

    var body: some View {
        HStack(spacing: 10) {
            if kind == .password || kind == .newPassword { BarIcon(.key, size: 20, alpha: 0.8) }
            Group {
                switch kind {
                case .password:
                    SecureField("", text: $text).textContentType(.password).font(.bar(18, .medium))
                case .newPassword:
                    SecureField("", text: $text).textContentType(.newPassword).font(.bar(18, .medium))
                case .name:
                    TextField("", text: $text).textContentType(.username).font(.bar(16, .medium))
                case .email:
                    TextField("", text: $text).textContentType(.emailAddress).keyboardType(.emailAddress)
                        .font(.bar(16, .medium))
                }
            }
            .foregroundStyle(Bar.white)
            .tint(Bar.focus)
            .textInputAutocapitalization(.never)
            .autocorrectionDisabled()
        }
        .padding(.horizontal, 14)
        .frame(height: 48)
        .background(BarFieldBackground(focused: focused, error: error))
    }
}

struct BarFieldBackground: View {
    var focused: Bool
    var error: Bool

    var body: some View {
        ZStack {
            NineSlice(.panelBg, k: 1, tint: SkinColour(0.05, 0.05, 0.07, 0.85))
            NineSlice(.editBorder, k: focused || error ? 2 : 1.5,
                      tint: error ? SkinColour(1, 0.35, 0.35, 0.95) : focused ? SkinColour(0.15, 0.65, 1, 1) : SkinColour(0.6, 0.6, 0.6, 0.6))
            if focused || error {
                Rectangle().strokeBorder(error ? Color(r: 255, g: 90, b: 90) : Bar.focus, lineWidth: 1.3)
            }
        }
    }
}
