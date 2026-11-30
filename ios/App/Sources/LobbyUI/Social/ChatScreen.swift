import BarLobby
import SwiftUI

/// The Chat tab (mockup docs/img/lobby-8-chat.png): one chip per conversation with its
/// unread count (Room, Party, then direct messages and channels), the messages, one-tap
/// presets and the text field. Lines starting with "!" go to the room as typed, for the
/// autohost, as on PC.
struct ChatScreen: View {
    var model: SocialModel
    /// The conversation shown; the shell sets it when opening Chat on one (openChat).
    @Binding var selection: ChatTarget?
    @State private var text = ""
    @FocusState private var typing: Bool

    var body: some View {
        VStack(spacing: 0) {
            BarHeader("Chat", sub: "Room, party and direct messages")
            if model.threads.isEmpty {
                Spacer()
                Text("No conversations yet. Join a room, make a party, or message a friend from Friends.")
                    .barText(12, .regular, Bar.grey).multilineTextAlignment(.center).padding(.horizontal, 20)
                Spacer()
            } else {
                BarSegment(selection: current, items: model.threads.map { ($0.target, $0.title, $0.unread) },
                           countColour: Color(r: 255, g: 110, b: 110))
                    .padding(.top, 10)
                if let t = shown { conversation(t) }
            }
        }
        .onAppear { syncReading() }
        .onDisappear { model.reading = nil }
        .onChange(of: shown?.target) { syncReading() }
    }

    /// The selected conversation, or the first one when none is chosen or it is gone.
    private var shown: ChatThread? {
        if let s = selection, let t = model.thread(s) { return t }
        return model.threads.first
    }

    private var current: Binding<ChatTarget> {
        Binding(get: { shown?.target ?? .channel("main") }, set: { selection = $0 })
    }

    private func syncReading() {
        model.reading = shown?.target
        if let t = shown?.target { model.markRead(t) }
    }

    @ViewBuilder private func conversation(_ t: ChatThread) -> some View {
        ScrollViewReader { scroll in
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    Spacer(minLength: 0)
                    ForEach(t.messages) { m in MessageLine(message: m, mine: m.from.id == model.me?.id).id(m.id) }
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 10)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .defaultScrollAnchor(.bottom)
            .scrollIndicators(.hidden)
            .barPanel()
            .padding(.top, 10)
            .onChange(of: t.messages.count) {
                if let last = t.messages.last { withAnimation { scroll.scrollTo(last.id, anchor: .bottom) } }
                if model.reading == t.target { model.markRead(t.target) }
            }
        }
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 5) {
                ForEach(SocialModel.presets, id: \.self) { p in
                    Button { send(p, to: t.target) } label: {
                        Text(p).barText(12, .medium).padding(.horizontal, 12).frame(height: 32)
                    }
                    .buttonStyle(.bar(.link, k: 0.8))
                }
            }
            .padding(.horizontal, Bar.margin)
        }
        .padding(.horizontal, -Bar.margin)
        .padding(.top, 8)
        HStack(spacing: 6) {
            BarEditBox(placeholder(t), text: $text, size: 12.5) { send(text, to: t.target) }
                .focused($typing)
                .frame(height: 40)
            Button { send(text, to: t.target) } label: {
                Text("Send").barText(12.5, .medium).frame(width: 66, height: 40)
            }
            .buttonStyle(.bar(.link, focused: true))
            .disabled(text.trimmingCharacters(in: .whitespaces).isEmpty)
        }
        .padding(.top, 8)
        .padding(.bottom, 8)
    }

    private func placeholder(_ t: ChatThread) -> String {
        switch t.target {
        case .battle: return "Message the room"
        case .party: return "Message the party"
        case .channel(let c): return "Message #\(c)"
        case .direct: return "Message \(t.title)"
        }
    }

    private func send(_ s: String, to target: ChatTarget) {
        let line = s.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !line.isEmpty else { return }
        if s == text { text = "" }
        Task { await model.say(line, to: target) }
    }
}

/// One chat line: time, name in its colour, text wrapped after it; system lines in grey.
struct MessageLine: View {
    var message: ChatMessage
    var mine = false

    private static let clock: DateFormatter = {
        let f = DateFormatter(); f.dateFormat = "HH:mm"; return f
    }()

    var body: some View {
        if message.isSystem {
            Text(message.text).barText(11, .regular, Color(r: 150, g: 150, b: 150))
                .padding(.vertical, 4)
        } else {
            HStack(alignment: .firstTextBaseline, spacing: 0) {
                Text(Self.clock.string(from: message.at)).barText(10, .regular, Color(r: 130, g: 130, b: 130))
                    .frame(width: 38, alignment: .leading)
                (Text(message.from.name + "  ").font(.bar(12.5, .medium))
                    .foregroundColor(mine ? Color(r: 130, g: 230, b: 130) : Bar.chatName(message.from.name))
                 + Text(message.isAction ? "* " + message.text : message.text).font(.bar(12.5))
                    .foregroundColor(Bar.white))
                    .modifier(BarTextShadow())
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(.vertical, 4)
        }
    }
}
