import BarLobby
import SwiftUI

/// Choose map (mockup 4): search, players and size filters, the phone maps toggle, two
/// columns of minimap cards. The selected card shows the start boxes for the room's team
/// count; Use sends it to the autohost. Only maps the server has are listed.
struct MapPicker: View {
    var model: RoomModel
    var onClose: () -> Void

    @State private var filter = MapFilter()
    @State private var selected: String?

    private var all: [GameMap] { model.gameData?.maps.maps ?? [] }
    private var shown: [GameMap] { filter.apply(all) }

    var body: some View {
        BarScreen(background: .maps) {
            BarHeader("Choose map", sub: "\(all.count) maps on the server", leading: {
                BarHeaderButton("Back", action: onClose)
            })
            BarEditBox("Search maps", text: $filter.search).padding(.top, 10)
            filters.padding(.top, 8)
            ScrollView(showsIndicators: false) {
                LazyVGrid(columns: [GridItem(.flexible(), spacing: 8), GridItem(.flexible(), spacing: 8)], spacing: 8) {
                    ForEach(shown) { m in card(m) }
                }
                .padding(.vertical, 8)
                if shown.isEmpty {
                    Text(all.isEmpty ? "Map list not loaded" : "No map matches").barText(12, .regular, Bar.grey)
                        .padding(.top, 30)
                }
            }
            useBar
        }
        .onAppear {
            selected = model.battle.map
            filter.players = nil
            if let cur = model.map, !cur.mobile { filter.phoneOnly = false }
        }
    }

    private var filters: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 5) {
                Text("Players").barText(11.5, .regular, Bar.grey).frame(width: 52, alignment: .leading)
                ForEach([2, 4, 6, 8], id: \.self) { n in
                    chip(n == 8 ? "8+" : "\(n)", on: filter.players == n, width: 40) {
                        filter.players = filter.players == n ? nil : n
                    }
                }
                Spacer(minLength: 4)
                BarCheckbox(isOn: $filter.phoneOnly, size: 20)
                Text("Phone").barText(11.5, .regular, Bar.white)
            }
            HStack(spacing: 5) {
                Text("Size").barText(11.5, .regular, Bar.grey).frame(width: 52, alignment: .leading)
                ForEach(MapFilter.Size.allCases, id: \.self) { s in
                    chip(s.rawValue, on: filter.sizes.contains(s), width: 72) {
                        if filter.sizes.contains(s) { filter.sizes.remove(s) } else { filter.sizes.insert(s) }
                    }
                }
                Spacer(minLength: 0)
            }
        }
    }

    private func chip(_ label: String, on: Bool, width: CGFloat, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(label).barText(12, .medium, on ? Bar.white : Bar.grey).frame(width: width, height: Bar.touch)
        }
        .buttonStyle(.bar(on ? .link : .simple, focused: on, k: 0.8))
    }

    private func card(_ m: GameMap) -> some View {
        let on = selected == m.name
        let boxes = on ? StartBoxes.forTeams(model.teams, map: m) : [:]
        return Button { selected = m.name } label: {
            VStack(alignment: .leading, spacing: 1) {
                Minimap(map: m, url: model.gameData?.url(m.images.thumb), boxes: boxes, numbers: false)
                    .frame(maxWidth: .infinity, minHeight: 0, maxHeight: 150)
                    .frame(height: 150)
                Text(m.titleParts.0).barText(12.5, .medium).lineLimit(1).minimumScaleFactor(0.8).padding(.top, 5)
                Text(m.sizeLine).barText(10.5, .regular, Bar.grey)
                Text(m.mobile ? "Phone map" : m.titleParts.1).barText(10.5, .regular, m.mobile ? Bar.link : Bar.dim)
                    .lineLimit(1)
            }
            .padding(8)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .buttonStyle(.bar(on ? .link : .simple, focused: on, k: 0.9))
    }

    private var useBar: some View {
        let m = all.first { $0.name == selected }
        let same = selected == model.battle.map
        return BarButton(same ? "Keep \(m?.titleParts.0 ?? "this map")" : "Use \(m?.titleParts.0 ?? "map")",
                         kind: .link, size: 15, face: .heading, height: Bar.primaryTouch) {
            if let m, !same { Task { await model.setMap(m) } }
            onClose()
        }
        .disabled(m == nil || !model.isBoss)
        .padding(.vertical, 6)
    }
}
