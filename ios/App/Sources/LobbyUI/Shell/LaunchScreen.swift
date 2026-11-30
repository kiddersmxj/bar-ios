import SwiftUI
import UIKit

/// Launch and login (mockup docs/img/lobby-1-loading.png): BAR's loading art, the
/// heading logo, and one window at the bottom with the three steps, the download, a tip.
/// Holding the logo for two seconds opens the old join screen (debug).
struct LaunchScreen: View {
    @Environment(LobbyApp.self) private var app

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
        VStack(alignment: .leading, spacing: 0) {
            step(flow.tailscale, icon: nil)
            step(flow.server, icon: nil)
            step(flow.content, icon: .download)
            if flow.askName {
                nameBlock(flow)
            } else if let f = flow.failure {
                failureBlock(f, flow)
            } else if flow.downloading {
                downloadBlock(flow)
            }
            if !flow.tip.isEmpty && !flow.askName {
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
}
