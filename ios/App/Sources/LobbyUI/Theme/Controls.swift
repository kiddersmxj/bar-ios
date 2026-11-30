import SwiftUI
import UIKit

// The skin's controls, sized as the mockups draw them.

/// A skin button with a text label and an optional icon before it (lobby_ui.py button()).
struct BarButton: View {
    var title: String?
    var kind: BarButtonKind = .simple
    var icon: BarIconName? = nil
    var iconSize: CGFloat? = nil
    var focused = false
    var size: CGFloat = 13
    var face: BarFace = .medium
    var colour: Color = Bar.white
    var k: CGFloat? = nil
    var height: CGFloat? = nil
    var action: () -> Void

    init(_ title: String?, kind: BarButtonKind = .simple, icon: BarIconName? = nil, iconSize: CGFloat? = nil,
         focused: Bool = false, size: CGFloat = 13, face: BarFace = .medium, colour: Color = Bar.white,
         k: CGFloat? = nil, height: CGFloat? = nil, action: @escaping () -> Void) {
        self.title = title; self.kind = kind; self.icon = icon; self.iconSize = iconSize
        self.focused = focused; self.size = size; self.face = face; self.colour = colour
        self.k = k; self.height = height; self.action = action
    }

    var body: some View {
        let h = height ?? 32
        Button(action: action) {
            HStack(spacing: 6) {
                if let icon { BarIcon(icon, size: iconSize ?? h * 0.55) }
                if let title { Text(title).barText(size, face, colour).lineLimit(1).minimumScaleFactor(0.7) }
            }
            .padding(.horizontal, 8)
            .frame(maxWidth: .infinity)
            .frame(height: max(h, Bar.touch))
        }
        .buttonStyle(.bar(kind, focused: focused, k: k))
    }
}

/// Section heading: Exo 2, upper case, with a grey note after it ("Rooms  3 open").
struct BarHeading<Trailing: View>: View {
    var title: String
    var extra: String?
    var trailing: Trailing

    init(_ title: String, extra: String? = nil, @ViewBuilder trailing: () -> Trailing) {
        self.title = title; self.extra = extra; self.trailing = trailing()
    }

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text(title.uppercased()).barText(12.5, .heading, Bar.heading)
            if let extra { Text(extra).barText(11, .regular, Bar.grey) }
            Spacer(minLength: 0)
            trailing
        }
        .padding(.horizontal, 2)
    }
}

extension BarHeading where Trailing == EmptyView {
    init(_ title: String, extra: String? = nil) { self.init(title, extra: extra) { EmptyView() } }
}

/// Small heading inside a panel (GAMEPLAY, RESOURCES).
struct BarSubheading: View {
    var title: String
    init(_ title: String) { self.title = title }
    var body: some View {
        Text(title.uppercased()).barText(11, .heading, Bar.subheading)
            .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// skin.checkbox: the edit box frame and the tech checkbox image, 22 pt.
struct BarCheckbox: View {
    @Binding var isOn: Bool
    var size: CGFloat = 22
    var enabled = true

    var body: some View {
        ZStack {
            NineSlice(.editBorder, k: 1.5, tint: SkinColour(0.8, 0.8, 0.8, 0.9))
            NineSlice(isOn ? .checkOn : .checkOff, k: size * 3 / 128)
        }
        .frame(width: size, height: size)
        .frame(minWidth: Bar.touch, minHeight: Bar.touch)
        .contentShape(Rectangle())
        .onTapGesture { if enabled { isOn.toggle() } }
        .accessibilityAddTraits(.isButton)
    }
}

/// skin.progressbar: empty track, blue fill.
struct BarProgress: View {
    var fraction: Double
    var height: CGFloat = 20
    /// The filled part's colour: the skin's blue, or green for a vote's yes count.
    var tint = SkinColour(0.15, 0.65, 1.0, 1.0)

    var body: some View {
        GeometryReader { g in
            ZStack(alignment: .leading) {
                NineSlice(.progressEmpty, k: 1, tint: SkinColour(0, 0, 0, 0.5))
                if fraction > 0 {
                    NineSlice(.progressFull, k: 1, tint: tint)
                        .frame(width: g.size.width * min(1, fraction))
                }
            }
        }
        .frame(height: height)
    }
}

/// skin.trackbar: a slider. Drag anywhere on it; the thumb is the skin's.
struct BarSlider: View {
    @Binding var value: Double
    var range: ClosedRange<Double>
    var step: Double? = nil
    var enabled = true

    init(value: Binding<Double>, in range: ClosedRange<Double>, step: Double? = nil, enabled: Bool = true) {
        _value = value; self.range = range; self.step = step; self.enabled = enabled
    }

    var body: some View {
        GeometryReader { g in
            let w = g.size.width
            let frac = (value - range.lowerBound) / max(range.upperBound - range.lowerBound, 1e-9)
            ZStack(alignment: .leading) {
                NineSlice(.track, k: 0.6).frame(height: 16)
                BarArt.image("skin/trackbar_thumb.png").frame(width: 8, height: 22)
                    .offset(x: 4 + (w - 8) * min(max(frac, 0), 1) - 4)
            }
            .frame(maxHeight: .infinity)
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 0).onChanged { d in
                guard enabled else { return }
                var v = range.lowerBound + Double(min(max((d.location.x - 4) / max(w - 8, 1), 0), 1))
                    * (range.upperBound - range.lowerBound)
                if let step, step > 0 { v = (v / step).rounded() * step }
                value = min(max(v, range.lowerBound), range.upperBound)
            })
        }
        .frame(height: Bar.touch)
    }
}

/// skin.combobox: the closed box with its arrow; tapping opens a menu of the options.
struct BarCombo<T: Hashable>: View {
    @Binding var selection: T
    var options: [(T, String)]
    var enabled = true
    var size: CGFloat = 11.5

    init(selection: Binding<T>, options: [(T, String)], enabled: Bool = true, size: CGFloat = 11.5) {
        _selection = selection; self.options = options; self.enabled = enabled; self.size = size
    }

    var body: some View {
        Menu {
            ForEach(options.indices, id: \.self) { i in
                Button(options[i].1) { selection = options[i].0 }
            }
        } label: {
            HStack {
                Text(options.first { $0.0 == selection }?.1 ?? "").barText(size).lineLimit(1)
                Spacer(minLength: 4)
                BarIcon(.file("skin/combobox_ctrl_arrow.png"), size: 10)
            }
            .padding(.leading, 10).padding(.trailing, 10)
            .frame(minHeight: 26)
            .background(NineSlice(.combo, k: 0.9, tint: SkinColour(1, 1, 1, 0.7)))
        }
        .disabled(!enabled)
    }
}

/// skin.editbox: dark field with the edit box frame.
struct BarEditBox: View {
    var hint: String
    @Binding var text: String
    var size: CGFloat = 12
    var submit: (() -> Void)? = nil

    init(_ hint: String, text: Binding<String>, size: CGFloat = 12, submit: (() -> Void)? = nil) {
        self.hint = hint; _text = text; self.size = size; self.submit = submit
    }

    var body: some View {
        TextField("", text: $text, prompt: Text(hint).foregroundStyle(Color.white.opacity(0.67)))
            .font(.bar(size))
            .foregroundStyle(Bar.white)
            .tint(Bar.focus)
            .textInputAutocapitalization(.never)
            .autocorrectionDisabled()
            .onSubmit { submit?() }
            .padding(.horizontal, 10)
            .frame(minHeight: 34)
            .background(ZStack {
                NineSlice(.panelBg, k: 1, tint: SkinColour(0.1, 0.1, 0.1, 0.7))
                NineSlice(.editBorder, k: 1.5, tint: SkinColour(0.6, 0.6, 0.6, 0.6))
            })
    }
}

/// skin's tech_line: a thin separator.
struct BarLine: View {
    var body: some View { NineSlice(.line, k: 1).frame(height: 1.3) }
}

/// Red unread count (tab bar, chat tabs).
struct BarBadge: View {
    var count: Int
    init(_ count: Int) { self.count = count }
    var body: some View {
        Text(count > 99 ? "99+" : "\(count)").barText(9.5, .medium, Bar.white, shadow: false)
            .padding(.horizontal, count > 9 ? 4 : 0)
            .frame(minWidth: 16, minHeight: 16)
            .background(Capsule().fill(Bar.badge))
    }
}

/// A row of chip tabs (Game options sections, Chat conversations, filters): 'default'
/// and focused when selected, 'simple' otherwise; a count after the label (gold or red).
struct BarSegment<T: Hashable>: View {
    @Binding var selection: T
    var items: [(T, String, Int)]
    var countColour: Color = Bar.gold
    var height: CGFloat = 32
    var scrolls = true

    init(selection: Binding<T>, items: [(T, String, Int)], countColour: Color = Bar.gold,
         height: CGFloat = 32, scrolls: Bool = true) {
        _selection = selection; self.items = items; self.countColour = countColour
        self.height = height; self.scrolls = scrolls
    }

    var body: some View {
        let row = HStack(spacing: 4) {
            ForEach(items.indices, id: \.self) { i in
                let (v, label, n) = items[i]
                let on = v == selection
                Button { selection = v } label: {
                    HStack(spacing: 6) {
                        Text(label).barText(12, .medium, on ? Bar.white : Bar.grey)
                        if n > 0 { Text("\(n)").barText(11, .medium, countColour) }
                    }
                    .padding(.horizontal, 11)
                    .frame(height: height)
                }
                .buttonStyle(.bar(on ? .default : .simple, focused: on, k: 0.85))
            }
        }
        if scrolls {
            ScrollView(.horizontal, showsIndicators: false) { row.padding(.horizontal, Bar.margin) }
                .padding(.horizontal, -Bar.margin)
        } else {
            row
        }
    }
}
