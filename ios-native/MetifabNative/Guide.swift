import SwiftUI

// MARK: - Vue de face d'un rack avec le niveau ciblé
struct RackElevationView: View {
    var rack: Zone
    var levelId: String?
    var counts: [String: Int] = [:]          // id de niveau -> nombre de pièces
    var pulse: Bool = true

    var body: some View {
        TimelineView(.animation(minimumInterval: 1 / 30, paused: !pulse)) { tl in
            let t = tl.date.timeIntervalSinceReferenceDate
            Canvas { ctx, size in
                let n = max(1, rack.levels.count)
                let post: CGFloat = 5
                let top: CGFloat = 4, bottom: CGFloat = 8
                let usable = size.height - top - bottom
                let lh = usable / CGFloat(n)
                let x0 = post, x1 = size.width - post
                let glow = 0.5 + 0.5 * sin(t * 4)
                // fond
                ctx.fill(Path(roundedRect: CGRect(x: 0, y: top - 2, width: size.width, height: usable + 4), cornerRadius: 4), with: .color(Color.primary.opacity(0.04)))
                // alvéole ciblée
                if let lid = levelId, let idx = rack.levels.firstIndex(where: { $0.id == lid }) {
                    let y = top + usable - CGFloat(idx + 1) * lh
                    let r = CGRect(x: x0, y: y + 1, width: x1 - x0, height: lh - 1)
                    ctx.fill(Path(roundedRect: r, cornerRadius: 3), with: .color(Theme.highlight.opacity(0.25 + 0.30 * glow)))
                    ctx.stroke(Path(roundedRect: r, cornerRadius: 3), with: .color(Theme.highlight), lineWidth: 2)
                }
                // cartons
                for (i, lv) in rack.levels.enumerated() {
                    let y = top + usable - CGFloat(i + 1) * lh
                    let c = counts[lv.id] ?? 0
                    if c > 0 {
                        let shown = min(c, 3)
                        let slot = (x1 - x0 - 8) / CGFloat(shown)
                        for k in 0..<shown {
                            let bh = lh * (0.45 + 0.25 * CGFloat((k * 7 + i * 3) % 3) / 2)
                            let r = CGRect(x: x0 + 4 + CGFloat(k) * slot + 2, y: y + lh - bh - 2, width: slot - 4, height: bh)
                            ctx.fill(Path(roundedRect: r, cornerRadius: 2), with: .color(Color(red: 0.76, green: 0.60, blue: 0.38).opacity(0.9)))
                        }
                    }
                }
                // montants et lisses
                let steel = Color(red: 0.22, green: 0.40, blue: 0.85)
                ctx.fill(Path(CGRect(x: 0, y: top - 2, width: post, height: usable + 4 + 4)), with: .color(steel))
                ctx.fill(Path(CGRect(x: size.width - post, y: top - 2, width: post, height: usable + 4 + 4)), with: .color(steel))
                for i in 0..<n {      // pas de lisse au sommet, comme le vrai rack
                    if i < rack.levels.count, rack.levels[i].open { continue }      // étagère démontée
                    let y = top + usable - CGFloat(i) * lh
                    let hot = rack.levels.firstIndex(where: { $0.id == levelId }).map { $0 == i || $0 + 1 == i } ?? false
                    ctx.fill(Path(CGRect(x: x0, y: y - 1.5, width: x1 - x0, height: 3)), with: .color(hot ? Theme.highlight : Color(red: 0.96, green: 0.46, blue: 0.10)))
                }
                // libellés des niveaux
                for (i, lv) in rack.levels.enumerated() where i == 0 || !lv.open {
                    let y = top + usable - CGFloat(i) * lh - lh / 2
                    let on = lv.id == levelId
                    ctx.draw(Text(String(lv.label.suffix(max(1, lv.label.count - rack.id.count)))).font(.system(size: on ? 13 : 10, weight: .bold)).foregroundStyle(on ? Color.primary : Color.primary.opacity(0.55)),
                             at: CGPoint(x: size.width / 2, y: y - (counts[lv.id] ?? 0 > 0 ? 0 : 0)))
                }
            }
        }
    }
}

struct RackElevationCard: View {
    @EnvironmentObject var store: Store
    @EnvironmentObject var nav: Nav
    var body: some View {
        if let zid = nav.highlightZoneId, let f = store.zone(zid), f.zone.isStorage, let lid = nav.highlightLevelId,
           let lv = f.zone.levels.first(where: { $0.id == lid }) {
            let counts = Dictionary(grouping: store.items.filter { !$0.done }.compactMap { it -> String? in
                guard let m = store.match(it.loc), m.zone.id == zid else { return nil }
                return m.level?.id
            }, by: { $0 }).mapValues { $0.count }
            let idx = f.zone.levels.firstIndex(where: { $0.id == lid }) ?? 0
            HStack(spacing: 14) {
                RackElevationView(rack: f.zone, levelId: lid, counts: counts)
                    .frame(width: 64, height: min(108, CGFloat(max(3, f.zone.levels.count)) * 20 + 10))
                VStack(alignment: .leading, spacing: 6) {
                    Label("Étagère à viser", systemImage: "scope").font(.caption.weight(.semibold)).foregroundStyle(Theme.highlight)
                    Text(lv.label).font(.system(.title, design: .rounded, weight: .bold)).foregroundStyle(.primary)
                    Text("\(f.zone.storageWord) \(f.zone.label) · niveau \(idx + 1) sur \(f.zone.levels.count)")
                        .font(.footnote).foregroundStyle(.secondary)
                    Text(heightHint(idx: idx, n: f.zone.levels.count)).font(.footnote.weight(.medium)).foregroundStyle(.primary.opacity(0.85))
                }
                Spacer(minLength: 0)
            }
            .padding(10).glass(20).padding(.horizontal, Theme.gap)
        }
    }
    private func heightHint(idx: Int, n: Int) -> String {
        if n <= 1 { return "Une seule étagère" }
        if idx == 0 { return "Tout en bas — à hauteur de pied" }
        if idx == n - 1 { return "Tout en haut — prévoir l'escabeau" }
        if Double(idx) / Double(n - 1) < 0.5 { return "Bas de rack — sous la taille" }
        return "Haut de rack — au-dessus des épaules"
    }
}

// MARK: - Guidage pas à pas
struct GuideCard: View {
    @EnvironmentObject var store: Store
    @EnvironmentObject var nav: Nav
    @EnvironmentObject var settings: Settings

    var body: some View {
        let steps = nav.guideSteps
        if !steps.isEmpty {
            let i = min(nav.guideIndex, steps.count - 1)
            let s = steps[i]
            let total = steps.reduce(0) { $0 + $1.meters }
            let remaining = steps[i...].reduce(0) { $0 + $1.meters }
            HStack(spacing: 12) {
                Image(systemName: s.icon).font(.system(size: 22, weight: .bold)).foregroundStyle(.white)
                    .frame(width: 46, height: 46).background(Theme.route.gradient, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                VStack(alignment: .leading, spacing: 2) {
                    Text(s.text).font(.subheadline.weight(.semibold)).lineLimit(2).fixedSize(horizontal: false, vertical: true)
                    Text("Étape \(i + 1)/\(steps.count) · reste ≈ \(fmt(remaining)) sur \(fmt(total)) · ~\(minutes(remaining))")
                        .font(.caption2).foregroundStyle(.secondary)
                }
                Spacer(minLength: 4)
                Button { move(-1, steps) } label: { Image(systemName: "chevron.left") }.disabled(i == 0)
                Button { move(1, steps) } label: { Image(systemName: "chevron.right") }.disabled(i >= steps.count - 1)
            }
            .buttonStyle(.bordered).controlSize(.small)
            .padding(10).glass(20).padding(.horizontal, Theme.gap)
        }
    }
    private func fmt(_ m: Double) -> String { m < 10 ? String(format: "%.1f m", m) : "\(Int(m.rounded())) m" }
    private func minutes(_ m: Double) -> String {
        let sec = max(5, Int((m / 1.2).rounded()))
        return sec < 90 ? "\(sec) s" : "\(Int((Double(sec) / 60).rounded())) min"
    }
    private func move(_ d: Int, _ steps: [Router.Step]) {
        Haptics.tick()
        let n = min(max(0, nav.guideIndex + d), steps.count - 1)
        nav.guideIndex = n
        if nav.legs.indices.contains(steps[n].legIndex) { store.activeFloorId = nav.legs[steps[n].legIndex].floorId }
    }
}

// MARK: - Recherche rapide : article ou rack -> surbrillance + niveau + itinéraire
struct QuickFindSheet: View {
    @EnvironmentObject var store: Store
    @EnvironmentObject var nav: Nav
    @Environment(\.dismiss) var dismiss
    @State private var q = ""

    private var hits: [Item] {
        let t = q.trimmingCharacters(in: .whitespaces).lowercased()
        guard !t.isEmpty else { return Array(store.items.filter { !$0.done }.prefix(12)) }
        return store.items.filter { $0.designation.lowercased().contains(t) || $0.code.lowercased().contains(t) || $0.loc.lowercased().contains(t) }.prefix(40).map { $0 }
    }

    var body: some View {
        NavigationStack {
            List {
                ForEach(hits) { it in
                    let m = store.match(it.loc)
                    VStack(alignment: .leading, spacing: 8) {
                        HStack {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(it.designation).font(.headline).lineLimit(2)
                                Text("\(it.code) · qté \(String(format: "%g", it.qty))").font(.caption).foregroundStyle(.secondary)
                            }
                            Spacer()
                            Text(it.loc).font(.headline.monospaced()).foregroundStyle(m == nil ? .orange : Theme.highlight)
                        }
                        if let m = m {
                            HStack {
                                Button { Haptics.tap(); nav.legs = []; nav.show(zone: m.zone, label: "\(it.loc) · \(it.designation)", levelId: m.level?.id, on: .plan2D, store: store, floorId: m.floor.id); dismiss() } label: { Label("Voir", systemImage: "scope") }
                                Button { Haptics.tap(); nav.route(to: m, label: "\(it.loc) · \(it.designation)", store: store); dismiss() } label: { Label("Itinéraire", systemImage: "figure.walk") }
                                    .buttonStyle(.borderedProminent).tint(Theme.route)
                            }.buttonStyle(.bordered).controlSize(.small)
                        } else {
                            Text("Emplacement absent du plan").font(.caption).foregroundStyle(.orange)
                        }
                    }.padding(.vertical, 4)
                }
            }
            .scrollContentBackground(.hidden).background(AppBackground())
            .searchable(text: $q, placement: .navigationBarDrawer(displayMode: .always), prompt: "Article, code ou emplacement")
            .navigationTitle("Trouver").navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Fermer") { dismiss() } } }
        }
    }
}

// MARK: - Panneau de navigation unique (cible + niveau + consignes + tournée)
struct NavPanel: View {
    @EnvironmentObject var store: Store
    @EnvironmentObject var nav: Nav
    @State private var collapsed = false
    var compact = false          // paysage : une seule barre basse

    private var visible: Bool { !nav.legs.isEmpty || nav.highlightZoneId != nil || nav.tourActive }

    var body: some View {
        if visible {
            Group { if compact { bar } else { card } }.transition(.move(edge: .bottom).combined(with: .opacity))
        }
    }

    private var bar: some View {
        let steps = nav.guideSteps
        let i = min(nav.guideIndex, max(0, steps.count - 1))
        let title = nav.currentStop?.item.designation ?? nav.highlightLabel ?? "Cible"
        return HStack(spacing: 12) {
            if !steps.isEmpty {
                Image(systemName: steps[i].icon).font(.system(size: 16, weight: .bold)).foregroundStyle(.white)
                    .frame(width: 42, height: 42).background(Theme.route.gradient, in: RoundedRectangle(cornerRadius: 13, style: .continuous))
            }
            VStack(alignment: .leading, spacing: 2) {
                Text(steps.isEmpty ? title : steps[i].text).font(.subheadline.weight(.semibold)).lineLimit(1).minimumScaleFactor(0.8)
                Text(steps.isEmpty ? "Destination" : "\(i + 1)/\(steps.count) · reste \(dist(steps[i...].reduce(0) { $0 + $1.meters })) · \(title)")
                    .font(.caption).foregroundStyle(.secondary).lineLimit(1)
            }
            Spacer(minLength: 4)
            if !steps.isEmpty {
                stepButton("chevron.left", enabled: i > 0) { move(-1, steps) }
                stepButton("chevron.right", enabled: i < steps.count - 1) { move(1, steps) }
            } else if let z = nav.highlightZoneId, let f = store.zone(z) {
                Button { Haptics.tap(); nav.route(to: ZoneMatch(zone: f.zone, floor: f.floor, level: f.zone.levels.first(where: { $0.id == nav.highlightLevelId })), label: nav.highlightLabel ?? f.zone.label, store: store, tab: .plan) } label: {
                    Label("Itinéraire", systemImage: "figure.walk").font(.footnote.weight(.semibold))
                }.buttonStyle(.borderedProminent).tint(Theme.route)
            }
            if nav.currentStop != nil {
                Button { Haptics.success(); nav.completeStop(store: store) } label: { Image(systemName: "checkmark").font(.system(size: 15, weight: .bold)).foregroundStyle(.white).frame(width: 40, height: 40).background(Theme.route, in: Circle()) }
                    .buttonStyle(.plain).accessibilityLabel("Pièce récupérée")
                Button { Haptics.tap(); nav.skipStop(store: store) } label: { Image(systemName: "forward.fill").font(.system(size: 13, weight: .bold)).frame(width: 40, height: 40).background(Color.primary.opacity(0.10), in: Circle()) }
                    .buttonStyle(.plain).accessibilityLabel("Passer cette pièce")
            }
            Button { Haptics.tap(); if nav.tourActive { nav.endTour() } else { nav.clearRoute() } } label: { Image(systemName: "xmark").font(.footnote.weight(.bold)).frame(width: 32, height: 40) }
                .buttonStyle(.plain).foregroundStyle(.secondary).accessibilityLabel("Fermer le guidage")
        }
        .padding(.leading, 10).padding(.trailing, 8).padding(.vertical, 8)
        .glass(24)
        .frame(maxWidth: nav.currentStop != nil ? 520 : 440)
        .padding(.bottom, 10)
    }

    private var rackInfo: (zone: Zone, level: Level)? {
        guard let zid = nav.highlightZoneId, let f = store.zone(zid), f.zone.isStorage, let lid = nav.highlightLevelId,
              let lv = f.zone.levels.first(where: { $0.id == lid }) else { return nil }
        return (f.zone, lv)
    }

    private func counts(_ z: Zone) -> [String: Int] {
        Dictionary(grouping: store.items.filter { !$0.done }.compactMap { it -> String? in
            guard let m = store.match(it.loc), m.zone.id == z.id else { return nil }
            return m.level?.id
        }, by: { $0 }).mapValues { $0.count }
    }

    private var card: some View {
        let steps = nav.guideSteps
        let stop = nav.currentStop
        return HStack(alignment: .top, spacing: 14) {
            if let r = rackInfo, !collapsed {
                VStack(spacing: 4) {
                    RackElevationView(rack: r.zone, levelId: r.level.id, counts: counts(r.zone))
                        .frame(width: 54, height: min(96, CGFloat(max(3, r.zone.levels.count)) * 18 + 10))
                    Text(r.level.label).font(.system(size: 12, weight: .heavy, design: .rounded)).foregroundStyle(Theme.highlight)
                }
            }
            VStack(alignment: .leading, spacing: 12) {
                header(stop: stop)
                if !collapsed, let r = rackInfo {
                    Text("\(r.zone.storageWord) \(r.zone.label) · niveau \((r.zone.levels.firstIndex(where: { $0.id == r.level.id }) ?? 0) + 1)/\(r.zone.levels.count) · \(hint(r))")
                        .font(.caption).foregroundStyle(.secondary).lineLimit(1)
                }
                if !steps.isEmpty { stepRow(steps) }
                else if let z = nav.highlightZoneId, let f = store.zone(z) {
                    Button { Haptics.tap(); nav.route(to: ZoneMatch(zone: f.zone, floor: f.floor, level: f.zone.levels.first(where: { $0.id == nav.highlightLevelId })), label: nav.highlightLabel ?? f.zone.label, store: store, tab: .plan) } label: {
                        Label("Itinéraire jusqu'ici", systemImage: "figure.walk").font(.subheadline.weight(.semibold)).frame(maxWidth: .infinity)
                    }.buttonStyle(.borderedProminent).tint(Theme.route).controlSize(.small)
                }
                if !collapsed, stop != nil { tourButtons }
            }
        }
        .padding(16)
        .glass(26)
        .padding(.horizontal, Theme.margin)
        .animation(.snappy, value: collapsed)
    }

    private func hint(_ r: (zone: Zone, level: Level)) -> String {
        let n = r.zone.levels.count, idx = r.zone.levels.firstIndex(where: { $0.id == r.level.id }) ?? 0
        if n <= 1 { return r.zone.isFlatbed ? "sur le plateau" : "étagère unique" }
        if idx == 0 { return "tout en bas" }
        if idx == n - 1 { return "tout en haut" }
        return Double(idx) / Double(n - 1) < 0.5 ? "plutôt en bas" : "plutôt en haut"
    }

    private func header(stop: Router.Stop?) -> some View {
        HStack(spacing: 8) {
            VStack(alignment: .leading, spacing: 1) {
                if let s = stop {
                    Text("ARRÊT \(nav.tourIndex + 1)/\(nav.tourStops.count)").font(.system(size: 10, weight: .bold)).tracking(0.6).foregroundStyle(Theme.route)
                    Text(s.item.designation).font(.headline).lineLimit(1)
                } else {
                    Text("DESTINATION").font(.system(size: 10, weight: .bold)).tracking(0.6).foregroundStyle(Theme.highlight)
                    Text(nav.highlightLabel ?? "Cible").font(.headline).lineLimit(1)
                }
            }
            Spacer(minLength: 4)
            if rackInfo != nil || nav.tourActive {
                Button { Haptics.tick(); collapsed.toggle() } label: { Image(systemName: collapsed ? "chevron.up" : "chevron.down").font(.footnote.weight(.bold)) }
                    .buttonStyle(.plain).foregroundStyle(.secondary).frame(width: 28, height: 28)
            }
            Button { Haptics.tap(); if nav.tourActive { nav.endTour() } else { nav.clearRoute() } } label: { Image(systemName: "xmark").font(.footnote.weight(.bold)) }
                .buttonStyle(.plain).foregroundStyle(.secondary).frame(width: 28, height: 28)
        }
    }

    private func stepRow(_ steps: [Router.Step]) -> some View {
        let i = min(nav.guideIndex, steps.count - 1)
        let s = steps[i]
        let remaining = steps[i...].reduce(0) { $0 + $1.meters }
        return HStack(spacing: 14) {
            Image(systemName: s.icon).font(.system(size: 17, weight: .bold)).foregroundStyle(.white)
                .frame(width: 46, height: 46).background(Theme.route.gradient, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            VStack(alignment: .leading, spacing: 1) {
                Text(s.text).font(.subheadline.weight(.semibold)).lineLimit(2).fixedSize(horizontal: false, vertical: true)
                Text("\(i + 1)/\(steps.count) · reste \(dist(remaining))").font(.caption).foregroundStyle(.secondary)
            }
            Spacer(minLength: 2)
            HStack(spacing: 8) {
                stepButton("chevron.left", enabled: i > 0) { move(-1, steps) }
                stepButton("chevron.right", enabled: i < steps.count - 1) { move(1, steps) }
            }
        }
    }

    private func stepButton(_ icon: String, enabled: Bool, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: icon).font(.system(size: 14, weight: .bold)).frame(width: 40, height: 40)
                .background(Color.primary.opacity(enabled ? 0.10 : 0.04), in: Circle())
        }.buttonStyle(.plain).disabled(!enabled).foregroundStyle(enabled ? Color.primary : Color.secondary.opacity(0.5))
    }

    private var tourButtons: some View {
        HStack(spacing: 8) {
            Button { Haptics.success(); nav.completeStop(store: store) } label: { Label("Récupérée", systemImage: "checkmark").font(.footnote.weight(.semibold)).frame(maxWidth: .infinity) }
                .buttonStyle(.borderedProminent).tint(Theme.route)
            Button { Haptics.tap(); nav.skipStop(store: store) } label: { Text("Passer").font(.footnote.weight(.semibold)) }.buttonStyle(.bordered)
        }.controlSize(.small)
    }

    private func dist(_ m: Double) -> String { m < 10 ? String(format: "%.1f m", m) : "\(Int(m.rounded())) m" }
    private func move(_ d: Int, _ steps: [Router.Step]) {
        Haptics.tick()
        let n = min(max(0, nav.guideIndex + d), steps.count - 1)
        nav.guideIndex = n
        if nav.legs.indices.contains(steps[n].legIndex) { store.activeFloorId = nav.legs[steps[n].legIndex].floorId }
    }
}
