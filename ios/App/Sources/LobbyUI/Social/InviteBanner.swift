import BarLobby
import SwiftUI

/// The in-app invite banner: the newest waiting invite at the top of any lobby screen,
/// with Join and Decline (docs/lobby-design.md, Invites). When the app is in the
/// background the same invite arrives as a notification instead (SocialPush).
struct InviteBanner: View {
    var model: SocialModel

    var body: some View {
        if let inv = model.invites.last {
            HStack(spacing: 10) {
                BarIcon(inv.follow || { if case .party = inv.target { return true }; return false }()
                        ? .partyInvite : .battle, size: 26)
                VStack(alignment: .leading, spacing: 1) {
                    Text(SocialModel.headline(inv)).barText(12.5, .medium).lineLimit(2).minimumScaleFactor(0.85)
                    if let d = inv.detail { Text(d).barText(10.5, .regular, Bar.grey).lineLimit(1) }
                    if model.invites.count > 1 {
                        Text("\(model.invites.count - 1) more waiting").barText(9.5, .regular, Bar.dim)
                    }
                }
                Spacer(minLength: 0)
                VStack(spacing: 4) {
                    BarButton("Join", kind: .link, focused: true, size: 11.5, height: 30) {
                        Task { await model.answer(inv, accept: true) }
                    }
                    BarButton("Decline", size: 11, height: 30) {
                        Task { await model.answer(inv, accept: false) }
                    }
                }
                .frame(width: 76)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 10)
            .barWindow(small: true)
            .padding(.horizontal, Bar.margin - 4)
            .padding(.top, 4)
            .transition(.move(edge: .top).combined(with: .opacity))
            .id(inv.id)
        }
    }
}

/// A short error line from the social model, over the bottom of the screen.
struct SocialErrorLine: View {
    @Bindable var model: SocialModel
    var body: some View {
        if let e = model.error {
            Text(e).barText(11.5, .medium, Bar.orange)
                .padding(.horizontal, 12).frame(minHeight: 34)
                .barPanel()
                .onTapGesture { model.error = nil }
                .task(id: e) {
                    try? await Task.sleep(nanoseconds: 4_000_000_000)
                    if model.error == e { model.error = nil }
                }
        }
    }
}

extension View {
    /// The invite banner over the top of a lobby screen, inside the safe area.
    func inviteBanner(_ model: SocialModel) -> some View {
        overlay(alignment: .top) { InviteBanner(model: model).animation(.easeOut(duration: 0.2), value: model.invites.last?.id) }
    }
}
