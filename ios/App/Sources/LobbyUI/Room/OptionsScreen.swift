import BarLobby
import SwiftUI

/// Game options (mockup 6), generated from the game's modoptions.lua: one tab per
/// section in BAR's order with how many differ from BAR's defaults, rows by type (bool a
/// checkbox, list a combo box, number a slider with its value, string an edit box),
/// subheaders and gaps in place, lock and unlock lists applied. A changed value turns
/// gold with "BAR default ..." under it. Only the boss edits; Done sends the changes.
struct OptionsScreen: View {
    var model: RoomModel
    var onClose: () -> Void

    @State private var draft: [String: String] = [:]
    @State private var tab: String = "options_main"
    @State private var expanded: Set<String> = []
    @State private var typing: ModOption?
    @State private var typed = ""

    private var host: Bool { model.isBoss }

    var body: some View {
        ZStack {
            BarScreen(background: .room) {
                BarHeader("Game options", sub: "\(model.battle.title), " + (host ? "you are the host" : "only the host can change"), leading: {
                    BarHeaderButton("Back", action: onClose)
                })
                if let data = model.gameData?.modOptions {
                    content(OptionsState(data: data, values: draft))
                } else {
                    Spacer()
                    Text("Loading the game's options").barText(12, .regular, Bar.grey)
                    Spacer()
                }
            }
            if let o = typing { numberEntry(o) }
        }
        .onAppear { draft = model.battle.modOptions }
    }

    @ViewBuilder private func content(_ st: OptionsState) -> some View {
        let sections = st.sections(bots: model.battle.bots)
        BarSegment(selection: $tab, items: sections.map { s in
            (s.key, s.name ?? s.key, st.changed(in: s.key).count)
        })
        .padding(.top, 10)
        .onAppear { if !sections.contains(where: { $0.key == tab }), let f = sections.first { tab = f.key } }
        ScrollView(showsIndicators: false) {
            VStack(alignment: .leading, spacing: 6) {
                if sections.first(where: { $0.key == tab })?.experimental == true {
                    Text("Experimental: these may not work, or not together. Not for ranked games.")
                        .barText(11, .regular, Bar.orange).fixedSize(horizontal: false, vertical: true)
                        .padding(.bottom, 4)
                }
                ForEach(Array(st.rows(in: tab).enumerated()), id: \.offset) { _, o in row(o, st) }
            }
            .padding(14)
        }
        .barPanel(SkinColour(0.08, 0.09, 0.12, 0.8))
        .padding(.top, 8)
        let changed = st.changed().count
        HStack(spacing: 8) {
            if host {
                BarButton(changed == 0 ? "No changes" : "Reset \(changed) change\(changed == 1 ? "" : "s")", kind: .negative,
                          size: 13, height: Bar.primaryTouch) { reset(st) }
                    .disabled(changed == 0)
            }
            BarButton("Done", kind: .link, size: 15, face: .heading, height: Bar.primaryTouch) {
                if host { let d = draft; Task { await model.setOptions(d) } }
                onClose()
            }
        }
        .padding(.vertical, 8)
    }

    // MARK: Rows

    @ViewBuilder private func row(_ o: ModOption, _ st: OptionsState) -> some View {
        switch o.type {
        case .subheader:
            BarSubheading(OptionsState.heading(o)).padding(.top, 6)
        case .separator:
            Color.clear.frame(height: 4)
        case .bool:
            setting(o, st) {
                BarCheckbox(isOn: Binding(get: { OptionsState.truthy(st.value(o)) },
                                          set: { draft[o.key] = $0 ? "1" : "0" }), enabled: host)
            }
        case .list:
            setting(o, st) {
                BarCombo(selection: Binding(get: { st.value(o) }, set: { draft[o.key] = $0 }),
                         options: (o.items ?? []).map { ($0.key, $0.name ?? $0.key) }, enabled: host)
                    .frame(maxWidth: 190)
            }
        case .number:
            VStack(spacing: 0) {
                setting(o, st) {
                    Text(OptionsState.display(o, st.value(o)))
                        .barText(13, .medium, st.isChanged(o) ? Bar.gold : Bar.white)
                        .frame(minWidth: 44, minHeight: Bar.touch, alignment: .trailing)
                        .contentShape(Rectangle())
                        .onTapGesture { if host { typed = st.value(o); typing = o } }
                }
                if let lo = o.min, let hi = o.max, hi > lo {
                    BarSlider(value: Binding(get: { Double(st.value(o)) ?? lo },
                                             set: { draft[o.key] = OptionsState.scriptNumber(OptionsState.snap($0, o), step: o.step) }),
                              in: lo...hi, step: sliderStep(o), enabled: host)
                }
            }
        case .string:
            VStack(alignment: .leading, spacing: 4) {
                setting(o, st) { EmptyView() }
                BarEditBox(o.hint ?? "", text: Binding(get: { st.value(o) }, set: { draft[o.key] = $0 }), size: 11)
                    .disabled(!host)
            }
        default:
            EmptyView()
        }
    }

    /// Title (gold when changed, tap for BAR's description), the control, and the
    /// default under a changed value.
    private func setting<C: View>(_ o: ModOption, _ st: OptionsState, @ViewBuilder control: () -> C) -> some View {
        let changed = st.isChanged(o)
        return VStack(alignment: .leading, spacing: 1) {
            HStack(spacing: 8) {
                Text(OptionsState.title(o)).barText(13, .regular, changed ? Bar.gold : Bar.white)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .contentShape(Rectangle())
                    .onTapGesture {
                        if expanded.contains(o.key) { expanded.remove(o.key) } else { expanded.insert(o.key) }
                    }
                control()
            }
            .frame(minHeight: Bar.touch)
            if changed {
                Text("BAR default " + OptionsState.display(o, st.defaultValue(o))).barText(10.5, .regular, Bar.goldDim)
            }
            if expanded.contains(o.key), let desc = o.desc, !desc.isEmpty {
                Text(desc).barText(10.5, .regular, Bar.grey).fixedSize(horizontal: false, vertical: true)
                    .padding(.bottom, 2)
            }
        }
    }

    /// The option's step, or a round step near a hundredth of the range, so the slider
    /// moves in sensible jumps; the number pad gives any value.
    private func sliderStep(_ o: ModOption) -> Double? {
        guard let lo = o.min, let hi = o.max else { return o.step }
        let rough = (hi - lo) / 100
        let base = pow(10, floor(log10(max(rough, 1e-9))))
        let nice = [1.0, 2, 5, 10].map { $0 * base }.first { $0 >= rough } ?? base * 10
        return max(o.step ?? 0, nice)
    }

    private func reset(_ st: OptionsState) {
        for o in st.changed() { draft[o.key] = st.defaultValue(o) }
    }

    // MARK: Number pad

    private func numberEntry(_ o: ModOption) -> some View {
        BarSheet(OptionsState.title(o), onCancel: { typing = nil }) {
            if let lo = o.min, let hi = o.max {
                Text("\(OptionsState.number(lo, step: o.step)) to \(OptionsState.number(hi, step: o.step))")
                    .barText(11, .regular, Bar.grey)
            }
            BarEditBox("Value", text: $typed, size: 15) { commit(o) }
                .keyboardType(.decimalPad)
            BarButton("Set", kind: .link, size: 14, height: Bar.primaryTouch) { commit(o) }
        }
    }

    private func commit(_ o: ModOption) {
        if let d = Double(typed.replacingOccurrences(of: ",", with: ".").filter { $0.isNumber || $0 == "." || $0 == "-" }) {
            draft[o.key] = OptionsState.scriptNumber(OptionsState.snap(d, o), step: o.step)
        }
        typing = nil
    }
}
