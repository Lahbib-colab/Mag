import SwiftUI

@main
struct MetifabNativeApp: App {
    @StateObject private var store = Store()
    @StateObject private var nav = Nav()
    @StateObject private var settings = Settings()
    @StateObject private var odoo = Odoo()
    @StateObject private var printer = NiimbotPrinter()
    @StateObject private var link = PCLink()
    @Environment(\.scenePhase) private var phase

    var body: some Scene {
        WindowGroup {
            Group { if ProcessInfo.processInfo.environment["CAP"] == "1" { SettingsView() } else if ProcessInfo.processInfo.environment["CAP_BINS"] == "1" { NavigationStack { BinManagerView(zoneId: "A02") } } else { RootView() } }
                .environmentObject(store)
                .environmentObject(nav)
                .environmentObject(settings)
                .environmentObject(odoo)
                .environmentObject(printer)
                .environmentObject(link)
                .overlay { capLabels() }
                .onAppear { capHook(); if let t = ProcessInfo.processInfo.environment["CAP_TAB"], let n = Int(t), let a = AppTab(rawValue: n) { nav.current = a; if ProcessInfo.processInfo.environment["CAP_3D"] == "1" { nav.planMode = .d3 } }; if ProcessInfo.processInfo.environment["CAP_ROUTE"] == "1" { for (i, c) in ["6100027", "6100089", "6100291", "6100500", "6100600", "6100700"].enumerated() { store.addItem(designation: "Pièce \(c)", code: c, loc: i < 4 ? "A02C" : (i == 4 ? "A02D" : "A02A"), qty: 3) }; DispatchQueue.main.asyncAfter(deadline: .now() + 2) { store.setShelf(rack: "A02", levelId: "B", open: true); store.placePallet(rack: "A02", levelId: "A"); for k in 2...(ProcessInfo.processInfo.environment["CAP_PAL"] == "3" ? 3 : 2) { if let p = store.placePallet(rack: "A02", levelId: "A"), k == 2 { store.newItem(designation: "Pièce 2", code: "6100801", qty: 1, inBin: p.id) } }; for b in store.bins(inRack: "A02") where b.levelId == "C" && b.slot % 2 == 0 { store.setKind(b.id, "carton") }; let L = ProcessInfo.processInfo.environment["CAP_LOC"] ?? "A02C"; if let m = store.match(L) { nav.route(to: m, label: L == "A02A" ? "A02A · Pièce 6100700" : "A02C · Pièce 6100089", store: store, tab: ProcessInfo.processInfo.environment["CAP_3D"] == "1" ? .plan3D : .plan2D) } } } }
                .onChange(of: phase) { _, p in if p != .inactive { link.scene(active: p == .active) } }
                .preferredColorScheme(settings.colorScheme)
                .tint(Theme.accent)
        }
    }
}

import PDFKit
struct CapPDF: UIViewRepresentable {
    let url: URL
    func makeUIView(context: Context) -> PDFView { let v = PDFView(); v.document = PDFDocument(url: url); v.autoScales = true; return v }
    func updateUIView(_ v: PDFView, context: Context) {}
}
extension MetifabNativeApp {
    @MainActor @ViewBuilder func capLabels() -> some View {
        if let m = ProcessInfo.processInfo.environment["CAP_LABELS"] {
            let items = (0..<8).map { Item(id: $0, designation: $0 % 2 == 0 ? "Vis à tête cylindrique six pans creux M8 x 40 inox" : "Joint torique", code: "6100278\($0)", loc: "F02C") }
            let cols = m.hasPrefix("3") ? 3 : 2
            if m.hasSuffix("p"), let u = LabelsPDF.make(items: items, columns: cols) { CapPDF(url: u).ignoresSafeArea() }
            else { LabelsSheet(visible: items, cols: cols).environmentObject(store).background(Color.black) }
        }
    }
    func capHook() {
        let e = ProcessInfo.processInfo.environment
        if e["CAP_LAND"] == "1" { for d in [0.5, 2.0] { DispatchQueue.main.asyncAfter(deadline: .now() + d) {
            for s in UIApplication.shared.connectedScenes { (s as? UIWindowScene)?.requestGeometryUpdate(.iOS(interfaceOrientations: .landscapeRight)) { print("GEO", $0) } }
        } } }
        if e["CAP_SAMPLE"] == "1" { store.loadSample() }
        guard let o = e["CAP_OBJ"] else { return }
        let sets: [String: [(String, Double, Double, Double)]] = [
            "bcart": [("bincart", 2, 8, 0)], "cab": [("opencabinet", 2, 2, 0)], "pal": [("pallet", 3, 5, 0)], "cart": [("cart", 6, 4, 0)], "face2": [("bincart", 2, 8, 0)], "face": [("opencabinet", 2, 2, 0)]]
        var zs = [Zone(id: "_p", type: "floorzone", x: 0, y: 0, w: 1, h: 1)]
        for (i, z) in (sets[o] ?? []).enumerated() { let k = Furniture.kind(z.0)!; zs.append(Zone(id: "o\(i)", label: k.name, type: z.0, x: z.1, y: z.2, w: k.w, h: k.h, rot: z.3)) }
        store.floors = [Floor(id: "cap", name: "Objets", zones: zs, width: 18, height: 18)]; store.activeFloorId = "cap"
        let id = "ARM1"; store.floors[0].zones[1].id = id; store.floors[0].zones[1].label = id
        store.floors[0].zones[1].levels = store.floors[0].zones[1].levels.map { Level(id: $0.id, label: id + $0.id) }
        store.items = []; store.bins = []; store.binRacks = []
        let lv = store.floors[0].zones[1].levels
        for i in 0..<(lv.count == 1 ? 8 : 11) { store.addItem(designation: "Article \(i)", code: "VIS-\(100 + i)", loc: id + lv[(i * 2 / 3) % lv.count].id) }
        if o.hasPrefix("face") { DispatchQueue.main.asyncAfter(deadline: .now() + 6) { if let m = store.match(store.items[1].loc) { nav.show(zone: m.zone, label: "\(store.items[1].loc) · \(store.items[1].designation)", levelId: m.level?.id, on: .plan3D, store: store, floorId: "cap") } } }
    }
}
enum AppTab: Int { case home, scan, locations, plan, route, plan2D, plan3D }
enum PlanMode: Int { case d2, d3 }

/// État de navigation partagé : onglet, cible, itinéraire affiché et tournée guidée en cours.
final class Nav: ObservableObject {
    @Published var current: AppTab = .home
    @Published var planMode: PlanMode = .d2
    @Published var locationsMode = 1
    @Published var highlightZoneId: String?
    @Published var highlightLabel: String?
    @Published var highlightLevelId: String?
    @Published var legs: [RouteLeg] = [] { didSet { guideIndex = 0; routeStartedAt = Date() } }
    var routeStartedAt = Date()
    @Published var guideIndex = 0
    @Published var startOverride: RoutePosition?
    @Published var quickFind = false
    /// Immersion plein écran en cours (masque barre d'onglets, titres et cartes).
    @Published var immersive = false
    var hideChrome: Bool { immersive && (current == .plan || current == .plan2D || current == .plan3D) }
    @Published var barHeight: CGFloat = 76

    /// Point de départ des itinéraires : position choisie sur le plan, sinon entrée de l'étage actif.
    func startPosition(store: Store, fallback: Floor? = nil) -> RoutePosition? {
        if let o = startOverride, store.floors.contains(where: { $0.id == o.floorId }) { return o }
        guard let f = store.activeFloor ?? fallback else { return nil }
        return RoutePosition(floorId: f.id, point: Router.entrance(of: f))
    }

    /// Calcule et affiche l'itinéraire vers un emplacement, avec le niveau d'étagère en surbrillance.
    func route(to m: ZoneMatch, label: String, store: Store, tab: AppTab = .plan2D, from floor: Floor? = nil) {
        var startPos = startPosition(store: store, fallback: m.floor)
        if startOverride == nil, let f = floor { startPos = RoutePosition(floorId: f.id, point: Router.entrance(of: f)) }
        guard let start = startPos else { return }
        legs = Router.legs(floors: store.floors, from: start, toZone: m.zone, onFloor: m.floor.id, label: label)
        highlightZoneId = m.zone.id; highlightLabel = label; highlightLevelId = m.level?.id
        store.activeFloorId = legs.first?.floorId ?? m.floor.id
        self.tab = tab
    }

    var guideSteps: [Router.Step] {
        let arrival: String? = {
            guard let l = highlightLabel else { return nil }
            return "Arrivée : \(l)"
        }()
        return legs.isEmpty ? [] : Router.steps(legs: legs, unitCm: UserDefaults.standard.object(forKey: "unitCm") as? Double ?? 10, arrival: arrival)
    }

    // Tournée guidée
    @Published var tourStops: [Router.Stop] = []
    @Published var tourIndex = 0
    @Published var tourFinished = false
    private var tourPos: RoutePosition?

    /// `.plan2D` / `.plan3D` sont des raccourcis vers l'onglet unique « Plan ».
    var tab: AppTab {
        get { current }
        set {
            switch newValue {
            case .plan2D: planMode = .d2; current = .plan
            case .plan3D: planMode = .d3; current = .plan
            default: current = newValue
            }
        }
    }

    func show(zone: Zone, label: String? = nil, levelId: String? = nil, on tab: AppTab = .plan2D, store: Store, floorId: String) {
        store.activeFloorId = floorId
        highlightLevelId = levelId
        highlightZoneId = zone.id
        highlightLabel = label ?? zone.label
        self.tab = tab
    }

    func clearRoute() { legs = []; highlightZoneId = nil; highlightLabel = nil; highlightLevelId = nil }

    // MARK: Tournée guidée
    var tourActive: Bool { !tourStops.isEmpty && tourIndex < tourStops.count }
    var currentStop: Router.Stop? { tourActive ? tourStops[tourIndex] : nil }

    @discardableResult
    func startTour(store: Store) -> Bool {
        guard let sf = store.activeFloor else { return false }
        let stops: [Router.Stop] = store.items.filter { !$0.done }.compactMap { it in
            guard let m = store.match(it.loc) else { return nil }
            return Router.Stop(item: it, zone: m.zone, floorId: m.floor.id, levelLabel: m.level?.label, levelId: m.level?.id)
        }
        guard !stops.isEmpty else { return false }
        let start = startPosition(store: store, fallback: sf) ?? RoutePosition(floorId: sf.id, point: Router.entrance(of: sf))
        tourStops = Router.order(stops: stops, floors: store.floors, start: start)
        tourIndex = 0; tourFinished = false; tourPos = start
        focusCurrent(store: store)
        return true
    }

    func completeStop(store: Store) {
        guard let s = currentStop else { return }
        if let it = store.items.first(where: { $0.id == s.item.id }), !it.done { store.toggleDone(it) }
        advance(from: s, store: store)
    }

    func skipStop(store: Store) {
        guard let s = currentStop else { return }
        advance(from: s, store: store)
    }

    private func advance(from s: Router.Stop, store: Store) {
        tourPos = RoutePosition(floorId: s.floorId, point: s.zone.center)
        tourIndex += 1
        if tourIndex >= tourStops.count { endTour(finished: true) } else { focusCurrent(store: store) }
    }

    func endTour(finished: Bool = false) {
        tourStops = []; tourIndex = 0; tourPos = nil; tourFinished = finished
        clearRoute()
    }

    private func focusCurrent(store: Store) {
        guard let s = currentStop, let pos = tourPos else { return }
        let label = "\(s.item.loc) — \(s.item.designation)"
        legs = Router.legs(floors: store.floors, from: pos, toZone: s.zone, onFloor: s.floorId, label: label)
        highlightZoneId = s.zone.id
        highlightLabel = label
        highlightLevelId = s.levelId
        store.activeFloorId = legs.first?.floorId ?? s.floorId
    }
}

enum Haptics {
    static var enabled = true
    static func tap() { if enabled { UIImpactFeedbackGenerator(style: .light).impactOccurred() } }
    static func tick() { if enabled { UISelectionFeedbackGenerator().selectionChanged() } }
    static func success() { if enabled { UINotificationFeedbackGenerator().notificationOccurred(.success) } }
}

struct BarHeightKey: PreferenceKey {
    static var defaultValue: CGFloat = 76
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) { value = nextValue() }
}

struct FloatingTabBar: View {
    @EnvironmentObject var nav: Nav
    @EnvironmentObject var settings: Settings
    @Namespace private var ns
    var rail = false          // paysage : barre verticale à gauche, sous le pouce
    private let items: [(AppTab, String, String)] = [
        (.home, "Accueil", "house.fill"), (.scan, "Scan", "qrcode.viewfinder"), (.locations, "Stock", "square.grid.3x3.square"),
        (.plan, "Plan", "map.fill"), (.route, "Tournée", "figure.walk.motion")]
    var body: some View {
        let stack = rail ? AnyLayout(VStackLayout(spacing: 2)) : AnyLayout(HStackLayout(spacing: 4))
        stack {
            ForEach(items, id: \.0.rawValue) { item in
                let on = nav.current == item.0
                Button {
                    if !on { Haptics.tick(); withAnimation(.spring(response: 0.38, dampingFraction: 0.78)) { nav.current = item.0 } }
                } label: {
                    VStack(spacing: rail ? 3 : 4) {
                        Image(systemName: item.2).font(.system(size: rail ? 18 : 20, weight: .semibold)).symbolVariant(on ? .fill : .none)
                        if settings.barLabels { Text(item.1).font(.system(size: rail ? 10 : 10.5, weight: .semibold)).lineLimit(1).minimumScaleFactor(0.8) }
                    }
                    .foregroundStyle(on ? Color.white : Color.secondary)
                    .frame(maxWidth: .infinity).frame(maxHeight: rail ? 58 : nil).padding(.vertical, rail ? 0 : (settings.barLabels ? 10 : 14))
                    .background {
                        if on {
                            RoundedRectangle(cornerRadius: rail ? 20 : 40, style: .continuous).fill(Theme.accent.gradient)
                                .shadow(color: Theme.accent.opacity(0.45), radius: 10, y: 4)
                                .matchedGeometryEffect(id: "tabpill", in: ns)
                        }
                    }
                    .contentShape(Capsule())
                }.buttonStyle(PressableStyle())
            }
        }
        .padding(rail ? 5 : 7)
        .frame(width: rail ? FloatingTabBar.railWidth : nil)
        .background(RoundedRectangle(cornerRadius: rail ? 25 : 50, style: .continuous).fill(.ultraThinMaterial).opacity(settings.barOpacity))
        .overlay(RoundedRectangle(cornerRadius: rail ? 25 : 50, style: .continuous).strokeBorder(Color.primary.opacity(0.14 * settings.barOpacity), lineWidth: 0.8))
        .shadow(color: .black.opacity(0.22 * settings.barOpacity), radius: 22, y: 10)
        .padding(.horizontal, rail ? 0 : 20).padding(.vertical, rail ? 8 : 0).padding(.bottom, rail ? 0 : 6)
        .background(GeometryReader { g in Color.clear.preference(key: BarHeightKey.self, value: rail ? 0 : g.size.height) })
    }
    static let railWidth: CGFloat = 68
}

struct RootView: View {
    @EnvironmentObject var nav: Nav
    @State private var barHeight: CGFloat = 76
    @State private var visited: Set<AppTab> = [.home]
    @Environment(\.verticalSizeClass) private var vSize
    private var land: Bool { vSize == .compact }        // iPhone en paysage
    private let order: [AppTab] = [.home, .scan, .locations, .plan, .route]

    var body: some View {
        ZStack(alignment: land ? .leading : .bottom) {
            AppBackground()
            ZStack {
                ForEach(order, id: \.rawValue) { t in
                    // Le scan ne tourne que lorsqu'il est affiché ; les autres onglets gardent leur état.
                    if t == nav.current || (visited.contains(t) && t != .scan) {
                        page(t)
                            // Les pages à liste réservent la barre ; le plan gère son propre espace (voir PlanTabView).
                            .contentMargins(.bottom, (t == .plan || t == .scan) ? 0 : barHeight + 6, for: .scrollContent)
                            .padding(.leading, land && t != .scan && !nav.hideChrome ? FloatingTabBar.railWidth + 4 : 0)
                            .opacity(t == nav.current ? 1 : 0)
                            .allowsHitTesting(t == nav.current)
                            .accessibilityHidden(t != nav.current)
                    }
                }
            }
            FloatingTabBar(rail: land)
                .opacity(nav.hideChrome ? 0 : 1).offset(x: nav.hideChrome && land ? -180 : 0, y: nav.hideChrome && !land ? 160 : 0).allowsHitTesting(!nav.hideChrome)
                .animation(.snappy(duration: 0.35), value: nav.hideChrome)
        }
        .onPreferenceChange(BarHeightKey.self) { barHeight = $0; nav.barHeight = $0 }
        .onChange(of: nav.current) { _, t in visited.insert(t) }
    }

    @ViewBuilder private func page(_ t: AppTab) -> some View {
        switch t {
        case .home: HomeView()
        case .scan: ScanView()
        case .locations: LocationsView()
        case .plan, .plan2D, .plan3D: PlanTabView()
        case .route: RouteView()
        }
    }
}

// MARK: - Design : verre, fond, couleurs
enum Theme {
    static let accent = Color(red: 0.36, green: 0.64, blue: 1.0)
    static func dyn(_ dark: UIColor, _ light: UIColor) -> Color { Color(UIColor { $0.userInterfaceStyle == .dark ? dark : light }) }
    static let bg = dyn(UIColor(red: 0.03, green: 0.035, blue: 0.055, alpha: 1), UIColor(red: 0.945, green: 0.953, blue: 0.972, alpha: 1))
    static let floor = dyn(UIColor(red: 0.09, green: 0.10, blue: 0.14, alpha: 1), UIColor(red: 0.90, green: 0.92, blue: 0.96, alpha: 1))
    static let card = Color.primary.opacity(0.06)
    static let hairline = Color.primary.opacity(0.10)
    // Espacements harmonisés
    static let pad: CGFloat = 14
    static let gap: CGFloat = 10
    static let route = Color(red: 0.20, green: 0.85, blue: 0.55)
    static let highlight = Color(red: 1.0, green: 0.55, blue: 0.10)
    static let warn = Color(red: 0.95, green: 0.62, blue: 0.18)

    static func color(for type: String) -> Color {
        switch type {
        case "rack": return Color(red: 0.22, green: 0.30, blue: 0.46)
        case "room", "wall": return Color(red: 0.55, green: 0.58, blue: 0.66)
        case "door", "doubledoor": return Color(red: 0.70, green: 0.50, blue: 0.28)
        case "dockdoor": return Color(red: 0.80, green: 0.55, blue: 0.25)
        case "stairs": return Color(red: 0.45, green: 0.62, blue: 0.80)
        case "lift": return Color(red: 0.50, green: 0.55, blue: 0.70)
        case "bench": return Color(red: 0.55, green: 0.42, blue: 0.30)
        case "window": return Color(red: 0.55, green: 0.80, blue: 0.90)
        default: return Furniture.kind(type)?.color ?? Color(red: 0.40, green: 0.42, blue: 0.50)
        }
    }

    /// Couleur d'un rack selon son contenu : à récupérer (bleu vif), stock faible (orange), tout récupéré (vert).
    static func rackColor(todo: Int, done: Int, low: Int) -> Color {
        if low > 0 { return Color(red: 0.85, green: 0.55, blue: 0.15) }
        if todo > 0 { return Color(red: 0.25, green: 0.50, blue: 0.95) }
        if done > 0 { return Color(red: 0.20, green: 0.62, blue: 0.40) }
        return color(for: "rack")
    }
}

struct AppBackground: View {
    @Environment(\.colorScheme) private var scheme
    @Environment(\.verticalSizeClass) private var vSize
    var body: some View {
        let k = scheme == .dark ? 1.0 : 0.55
        ZStack {
            Theme.bg
            if vSize == .compact {
                // Paysage : dégradé vertical seul, pour qu'aucune couture n'apparaisse entre la barre et la page
                LinearGradient(colors: [Theme.accent.opacity(0.13 * k), .clear], startPoint: .top, endPoint: .bottom)
            } else {
                RadialGradient(colors: [Theme.accent.opacity(0.20 * k), .clear], center: .topLeading, startRadius: 10, endRadius: 460)
                RadialGradient(colors: [Color(red: 0.55, green: 0.35, blue: 0.95).opacity(0.12 * k), .clear], center: .bottomTrailing, startRadius: 10, endRadius: 480)
            }
        }
        .ignoresSafeArea()
    }
}

struct GlassModifier: ViewModifier {
    var radius: CGFloat
    @ViewBuilder
    func body(content: Content) -> some View {
        #if compiler(>=6.2)
        if #available(iOS 26.0, *) {
            content.glassEffect(.regular, in: RoundedRectangle(cornerRadius: radius, style: .continuous))
        } else {
            fallback(content)
        }
        #else
        fallback(content)
        #endif
    }
    private func fallback(_ c: Content) -> some View {
        c.background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: radius, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: radius, style: .continuous).strokeBorder(Color.primary.opacity(0.12), lineWidth: 0.8))
            .shadow(color: .black.opacity(0.18), radius: 14, y: 6)
    }
}

extension View {
    /// Surface « verre liquide » (Liquid Glass sur iOS 26+, matériau givré avant).
    func glass(_ radius: CGFloat = 22) -> some View { modifier(GlassModifier(radius: radius)) }
}

struct IconTile: View {
    var systemName: String
    var color: Color
    var body: some View {
        Image(systemName: systemName)
            .font(.system(size: 16, weight: .semibold))
            .foregroundStyle(.white)
            .frame(width: 34, height: 34)
            .background(LinearGradient(colors: [color, color.opacity(0.65)], startPoint: .topLeading, endPoint: .bottomTrailing),
                        in: RoundedRectangle(cornerRadius: 10, style: .continuous))
    }
}

// MARK: - Carte de tournée guidée (affichée sur l'accueil et sur le plan)
struct TourCard: View {
    @EnvironmentObject var store: Store
    @EnvironmentObject var nav: Nav

    var body: some View {
        if let s = nav.currentStop {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Label("Arrêt \(nav.tourIndex + 1) / \(nav.tourStops.count)", systemImage: "figure.walk.motion")
                        .font(.caption.weight(.semibold)).foregroundStyle(Theme.route)
                    Spacer()
                    Button { nav.endTour() } label: { Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary) }
                }
                ProgressView(value: Double(nav.tourIndex), total: Double(max(1, nav.tourStops.count))).tint(Theme.route)
                HStack(alignment: .firstTextBaseline) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(s.item.designation).font(.headline).lineLimit(2)
                        Text("\(s.item.code) · \(store.floor(s.floorId)?.name ?? "")").font(.caption).foregroundStyle(.secondary)
                    }
                    Spacer()
                    Text(s.item.loc).font(.system(.title2, design: .rounded, weight: .bold)).foregroundStyle(Theme.highlight)
                }
                HStack(spacing: 10) {
                    Button { Haptics.success(); nav.completeStop(store: store) } label: {
                        Label("Récupérée", systemImage: "checkmark").frame(maxWidth: .infinity)
                    }.buttonStyle(.borderedProminent).tint(Theme.route)
                    Button { Haptics.tap(); nav.skipStop(store: store) } label: { Text("Passer") }
                        .buttonStyle(.bordered)
                }
            }
            .padding(12)
            .glass(20)
        }
    }
}
