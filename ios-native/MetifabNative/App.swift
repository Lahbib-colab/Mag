import SwiftUI

@main
struct MetifabNativeApp: App {
    @StateObject private var store = Store()
    @StateObject private var nav = Nav()

    var body: some Scene {
        WindowGroup {
            RootView()
                .environmentObject(store)
                .environmentObject(nav)
                .preferredColorScheme(.dark)
                .tint(Theme.accent)
        }
    }
}

enum AppTab: Int { case scan, locations, plan2D, plan3D, route }

/// État de navigation partagé : onglet courant, cible mise en évidence, itinéraire affiché.
final class Nav: ObservableObject {
    @Published var tab: AppTab = .scan
    @Published var highlightZoneId: String?
    @Published var highlightLabel: String?
    @Published var legs: [RouteLeg] = []

    func show(zone: Zone, label: String? = nil, on tab: AppTab = .plan2D, store: Store, floorId: String) {
        store.activeFloorId = floorId
        highlightZoneId = zone.id
        highlightLabel = label ?? zone.label
        self.tab = tab
    }
    func clearRoute() { legs = []; highlightZoneId = nil; highlightLabel = nil }
}

struct RootView: View {
    @EnvironmentObject var nav: Nav
    var body: some View {
        TabView(selection: $nav.tab) {
            ScanView().tabItem { Label("Scan", systemImage: "qrcode.viewfinder") }.tag(AppTab.scan)
            LocationsView().tabItem { Label("Emplacements", systemImage: "square.grid.3x3.square") }.tag(AppTab.locations)
            Plan2DView().tabItem { Label("Plan 2D", systemImage: "map") }.tag(AppTab.plan2D)
            Plan3DView().tabItem { Label("Plan 3D", systemImage: "cube") }.tag(AppTab.plan3D)
            RouteView().tabItem { Label("Itinéraire", systemImage: "point.topleft.down.curvedto.point.bottomright.up") }.tag(AppTab.route)
        }
    }
}

enum Theme {
    static let accent = Color(red: 0.31, green: 0.62, blue: 1.0)
    static let bg = Color(red: 0.03, green: 0.03, blue: 0.05)
    static let floor = Color(red: 0.10, green: 0.11, blue: 0.15)
    static let route = Color(red: 0.20, green: 0.85, blue: 0.55)
    static let highlight = Color(red: 1.0, green: 0.55, blue: 0.10)

    static func color(for type: String) -> Color {
        switch type {
        case "rack": return Color(red: 0.22, green: 0.30, blue: 0.46)
        case "room", "wall": return Color(red: 0.55, green: 0.58, blue: 0.66)
        case "door": return Color(red: 0.70, green: 0.50, blue: 0.28)
        case "dockdoor": return Color(red: 0.80, green: 0.55, blue: 0.25)
        case "stairs": return Color(red: 0.45, green: 0.62, blue: 0.80)
        case "lift": return Color(red: 0.50, green: 0.55, blue: 0.70)
        case "bench": return Color(red: 0.55, green: 0.42, blue: 0.30)
        case "window": return Color(red: 0.55, green: 0.80, blue: 0.90)
        default: return Color(red: 0.40, green: 0.42, blue: 0.50)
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
