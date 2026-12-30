import SwiftUI
import UIKit
import UniformTypeIdentifiers

// MARK: - Rubriques
enum SettingsPage: String, Hashable, CaseIterable {
    case pc, odoo, memo, edition, plan2D, plan3D, look, swipes, data, about

    var title: String {
        switch self {
        case .pc: return "Éditer depuis un PC"
        case .odoo: return "Odoo"
        case .memo: return "Emplacements mémorisés"
        case .edition: return "Édition du plan"
        case .plan2D: return "Plan 2D"
        case .plan3D: return "Plan 3D"
        case .look: return "Apparence"
        case .swipes: return "Gestes de balayage"
        case .data: return "Sauvegarde et données"
        case .about: return "À propos"
        }
    }
    var icon: String {
        switch self {
        case .pc: return "desktopcomputer"
        case .odoo: return "link"
        case .memo: return "bookmark.fill"
        case .edition: return "ruler.fill"
        case .plan2D: return "map.fill"
        case .plan3D: return "cube.fill"
        case .look: return "paintbrush.fill"
        case .swipes: return "hand.draw.fill"
        case .data: return "externaldrive.fill"
        case .about: return "info"
        }
    }
    var color: Color {
        switch self {
        case .pc: return Theme.accent
        case .odoo: return Color(red: 0.55, green: 0.30, blue: 0.75)
        case .memo: return .purple
        case .edition: return Theme.highlight
        case .plan2D: return .teal
        case .plan3D: return .indigo
        case .look: return .pink
        case .swipes: return Theme.route
        case .data: return .blue
        case .about: return .gray
        }
    }
    /// Mots trouvés par la recherche : intitulé affiché, puis synonymes.
    var entries: [(String, String)] {
        switch self {
        case .pc: return [("Éditer depuis un PC", "ordinateur wifi usb câble navigateur connexion synchroniser")]
        case .odoo: return [("Connexion Odoo", "stock réel serveur base mot de passe erp")]
        case .memo: return [("Emplacements mémorisés", "banque codes import ranger bacs")]
        case .edition: return [("Grille magnétique", "aimant snap calage"), ("Pas de la grille", "taille"), ("Aimanter aux autres éléments", "alignement"), ("Racks de même dimension", "taille uniforme"), ("Afficher la grille", "quadrillage"), ("Pas de rotation", "angle tourner")]
        case .plan2D: return [("Échelle du plan", "unité cm mètre"), ("Noms des éléments", "libellés étiquettes"), ("Pastilles des pièces", "badges nombre récupérer"), ("Itinéraire animé", "trajet animation")]
        case .plan3D: return [("Qualité de rendu", "photoréaliste metal batterie performance"), ("Ambiance", "jour nuit atelier lumière"), ("Ombres", "lumière"), ("Bacs et accessoires", "cartons"), ("Éclat lumineux", "bloom"), ("Hauteur sous plafond", "mur"), ("Rotation libre", "caméra doigt"), ("Vue CAO", "orthographique projection"), ("Rotation automatique", "caméra")]
        case .look: return [("Thème", "sombre clair système couleur"), ("Transparence de la barre", "opacité onglets"), ("Libellés de la barre", "onglets texte"), ("Retours haptiques", "vibration")]
        case .swipes: return [("Gestes de balayage", "glisser action swipe"), ("Balayage complet", "glisser")]
        case .data: return [("Exporter les données", "sauvegarde json partager copie"), ("Importer une sauvegarde", "restaurer json"), ("Recharger le plan d'exemple", "démo effacer"), ("Rétablir les préférences", "réinitialiser défaut")]
        case .about: return [("Version", "numéro mise à jour build")]
        }
    }
}

// MARK: - Écran principal
struct SettingsView: View {
    @EnvironmentObject var store: Store
    @EnvironmentObject var settings: Settings
    @EnvironmentObject var odoo: Odoo
    @EnvironmentObject var link: PCLink
    @EnvironmentObject var cloud: CloudSync
    @EnvironmentObject var printer: NiimbotPrinter
    @Environment(\.dismiss) var dismiss
    @State private var query = ""
    @State private var showNiimbot = false

    var body: some View {
        NavigationStack {
            Form {
                if query.trimmingCharacters(in: .whitespaces).isEmpty { sections } else { results }
            }
            .premiumList()
            .background(AppBackground())
            .navigationTitle("Réglages")
            .navigationBarTitleDisplayMode(.large)
            .searchable(text: $query, placement: .navigationBarDrawer(displayMode: .always), prompt: "Rechercher un réglage")
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("OK") { dismiss() }.fontWeight(.semibold) } }
            .navigationDestination(for: SettingsPage.self) { p in destination(p) }
            .sheet(isPresented: $showNiimbot) { NiimbotConnectView().presentationDetents([.large]) }
        }
        .preferredColorScheme(settings.colorScheme)
    }

    @ViewBuilder
    private var sections: some View {
        Section { SettingsHeader().listRowInsets(EdgeInsets()).listRowBackground(Color.clear) }
        Section("Connexions") {
            row(.pc, detail: "Modifier le plan au clavier et à la souris", status: link.running ? "Active" : nil, on: link.running)
            NavigationLink { CloudView() } label: {
                SettingsRow(icon: "lock.icloud.fill", color: .blue, title: "Synchronisation en ligne", detail: "Modifier le plan depuis n'importe quel PC", status: cloud.unlocked ? "Active" : nil, on: cloud.unlocked)
            }
            row(.odoo, detail: "Stock réel et consommation", status: odoo.isConfigured ? "Configuré" : "À configurer", on: odoo.isConfigured)
            Button { showNiimbot = true } label: {
                HStack {
                    SettingsRow(icon: "printer.fill", color: .orange, title: "Imprimante Niimbot", detail: "Étiquettes des bacs et des racks", status: printer.connectedName, on: printer.connectedName != nil)
                    Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(.tertiary)
                }
            }
            .buttonStyle(.plain)
        }
        Section("Magasin") {
            row(.memo, detail: "Codes et étagères déjà connus", status: "\(store.bank.count)")
            row(.edition, detail: "Grille, aimantation, rotation", status: settings.snapEnabled ? "Aimantée" : "Libre")
            row(.plan2D, detail: "Échelle, noms, itinéraire", status: "1 u = \(Int(settings.unitCm)) cm")
            row(.plan3D, detail: "Rendu, lumière, caméra", status: ["Standard", "Élevée", "Photo"][min(2, max(0, settings.quality3D))])
        }
        Section("Application") {
            row(.look, detail: "Thème, barre d'onglets, vibrations", status: ["Système", "Sombre", "Clair"][min(2, max(0, settings.appearance))])
            row(.swipes, detail: "Actions en glissant une ligne", status: nil)
        }
        Section {
            row(.data, detail: "Exporter, importer, rétablir", status: nil)
            row(.about, detail: "Version et contenu", status: SettingsInfo.version)
        }
    }

    private func row(_ p: SettingsPage, detail: String, status: String?, on: Bool? = nil) -> some View {
        NavigationLink(value: p) { SettingsRow(icon: p.icon, color: p.color, title: p.title, detail: detail, status: status, on: on) }
    }

    /// Chaque mot tapé doit commencer un mot du texte, sans tenir compte des accents : « ombre » ne trouve pas « nombre ».
    private func matches(_ text: String) -> Bool {
        func words(_ t: String) -> [Substring] {
            t.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: Locale(identifier: "fr_FR")).split { !$0.isLetter && !$0.isNumber }
        }
        let all = words(text), typed = words(query)
        return !typed.isEmpty && typed.allSatisfy { q in all.contains { $0.hasPrefix(q) } }
    }
    private struct Hit: Identifiable { var page: SettingsPage; var title: String; var id: String { page.rawValue + title } }
    private var hits: [Hit] {
        return SettingsPage.allCases.flatMap { p in
            p.entries.filter { e in
                matches("\(p.title) \(e.0) \(e.1)")
            }.map { Hit(page: p, title: $0.0) }
        }
    }
    @ViewBuilder
    private var results: some View {
        let list = hits
        let printerHit = matches("Imprimante Niimbot étiquettes bluetooth B1")
        if list.isEmpty && !printerHit {
            ContentUnavailableView.search(text: query).listRowBackground(Color.clear)
        } else {
            Section("Résultats") {
                if printerHit {
                    Button { showNiimbot = true } label: { SettingsRow(icon: "printer.fill", color: .orange, title: "Imprimante Niimbot", detail: "Connexions") }.buttonStyle(.plain)
                }
                ForEach(list) { h in
                    NavigationLink(value: h.page) { SettingsRow(icon: h.page.icon, color: h.page.color, title: h.title, detail: h.page.title) }
                }
            }
        }
    }

    @ViewBuilder
    private func destination(_ p: SettingsPage) -> some View {
        switch p {
        case .pc: PCLinkView()
        case .odoo: OdooSettingsView()
        case .memo: BankView()
        case .edition: EditionSettings()
        case .plan2D: Plan2DSettings()
        case .plan3D: Plan3DSettings()
        case .look: LookSettings()
        case .swipes: SwipeSettings()
        case .data: DataSettings()
        case .about: AboutSettings()
        }
    }
}

enum SettingsInfo {
    /// Identique à celle indiquée sur GitHub, ex. « 3.8.0 (48) ».
    static var version: String {
        let i = Bundle.main.infoDictionary
        return "\(i?["CFBundleShortVersionString"] as? String ?? "?") (\(i?["CFBundleVersion"] as? String ?? "?"))"
    }
    static var icon: UIImage? {
        let icons = Bundle.main.infoDictionary?["CFBundleIcons"] as? [String: Any]
        let files = (icons?["CFBundlePrimaryIcon"] as? [String: Any])?["CFBundleIconFiles"] as? [String]
        return files?.last.flatMap { UIImage(named: $0) }
    }
}

// MARK: - Composants
struct SettingsRow: View {
    var icon: String
    var color: Color
    var title: String
    var detail: String? = nil
    var status: String? = nil
    var on: Bool? = nil
    var body: some View {
        HStack(spacing: 14) {
            Badge(icon: icon, color: color, size: 34)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.body.weight(.medium)).foregroundStyle(.primary)
                if let d = detail { Text(d).font(.caption).foregroundStyle(.secondary).lineLimit(2) }
            }
            Spacer(minLength: 6)
            if let s = status {
                HStack(spacing: 5) {
                    if let o = on { Circle().fill(o ? Theme.route : Color.secondary.opacity(0.5)).frame(width: 7, height: 7) }
                    Text(s).font(.footnote).foregroundStyle(.secondary).lineLimit(1)
                }
                .layoutPriority(1)
            }
        }
        .padding(.vertical, 5)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }
}

/// Interrupteur avec une phrase qui dit à quoi il sert.
private struct SettingToggle: View {
    var title: String
    var detail: String? = nil
    @Binding var isOn: Bool
    var body: some View {
        Toggle(isOn: $isOn) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                if let d = detail { Text(d).font(.caption).foregroundStyle(.secondary) }
            }
            .padding(.vertical, 2)
        }
        .tint(Theme.route)
        .onChange(of: isOn) { _, _ in Haptics.tick() }
    }
}

/// Choix sous forme de tuiles illustrées.
private struct ChoiceTiles: View {
    struct Choice: Identifiable { var id: Int; var title: String; var icon: String; var colors: [Color] }
    var choices: [Choice]
    @Binding var selection: Int
    var body: some View {
        HStack(spacing: 10) { ForEach(choices) { tile($0) } }.padding(.vertical, 6)
    }
    private func tile(_ c: Choice) -> some View {
        let on = selection == c.id
        return Button {
            Haptics.tick()
            withAnimation(.snappy) { selection = c.id }
        } label: {
            VStack(spacing: 8) {
                Image(systemName: c.icon).font(.system(size: 22, weight: .semibold)).foregroundStyle(.white)
                    .frame(maxWidth: .infinity).frame(height: 62)
                    .background(LinearGradient(colors: c.colors, startPoint: .topLeading, endPoint: .bottomTrailing), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(on ? Theme.accent : Theme.hairline, lineWidth: on ? 3 : 0.8))
                HStack(spacing: 4) {
                    if on { Image(systemName: "checkmark.circle.fill").foregroundStyle(Theme.accent) }
                    Text(c.title).lineLimit(1).minimumScaleFactor(0.75)
                }
                .font(.caption.weight(on ? .bold : .medium))
            }
        }
        .buttonStyle(PressableStyle())
        .accessibilityLabel(c.title)
        .accessibilityAddTraits(on ? .isSelected : [])
    }
}

private struct SettingsHeader: View {
    @EnvironmentObject var store: Store
    var body: some View {
        VStack(spacing: 16) {
            HStack(spacing: 14) {
                if let i = SettingsInfo.icon {
                    Image(uiImage: i).resizable().frame(width: 60, height: 60).clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                } else { Badge(icon: "shippingbox.fill", color: Theme.accent, size: 60) }
                VStack(alignment: .leading, spacing: 3) {
                    Text("Metifab").font(.title2.weight(.bold))
                    Text("Version \(SettingsInfo.version)").font(.footnote).foregroundStyle(.secondary)
                }
                Spacer()
            }
            HStack(spacing: 8) {
                stat(store.allRacks.count, "Racks")
                stat(store.items.count, "À récupérer")
                stat(store.bank.count, "Mémorisés")
                stat(store.floors.count, "Étages")
            }
        }
        .padding(18)
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: Theme.cardRadius, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: Theme.cardRadius, style: .continuous).strokeBorder(Theme.hairline, lineWidth: 0.8))
    }
    private func stat(_ n: Int, _ t: String) -> some View {
        VStack(spacing: 2) {
            Text("\(n)").font(.title3.weight(.bold).monospacedDigit())
            Text(t).font(.caption2).foregroundStyle(.secondary).lineLimit(1).minimumScaleFactor(0.7)
        }
        .frame(maxWidth: .infinity).padding(.vertical, 9)
        .background(Theme.card, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .accessibilityElement(children: .combine)
    }
}

private extension View {
    func settingsPage(_ p: SettingsPage) -> some View {
        self.premiumList().background(AppBackground()).navigationTitle(p.title).navigationBarTitleDisplayMode(.inline)
    }
}

// MARK: - Plan
private struct EditionSettings: View {
    @EnvironmentObject var settings: Settings
    var body: some View {
        Form {
            Section("Aimantation") {
                SettingToggle(title: "Grille magnétique", detail: "Les éléments se calent sur la grille", isOn: $settings.snapEnabled)
                Picker("Pas de la grille", selection: $settings.gridSize) {
                    ForEach([1.0, 2.0, 5.0, 10.0], id: \.self) { v in Text(String(format: "%g m", settings.metres(v)).replacingOccurrences(of: ".", with: ",")).tag(v) }
                }
                .disabled(!settings.snapEnabled)
                SettingToggle(title: "Aimanter aux autres éléments", detail: "Alignement sur les bords voisins, avec repères", isOn: $settings.snapToObjects)
                SettingToggle(title: "Afficher la grille", isOn: $settings.showGrid)
            }
            Section("Racks") {
                SettingToggle(title: "Racks de même dimension", detail: "Modifier la taille d'un rack l'applique à tous", isOn: $settings.uniformRacks)
            }
            Section("Rotation") {
                Picker("Pas de rotation", selection: $settings.rotationStep) {
                    ForEach([15.0, 45.0, 90.0], id: \.self) { v in Text("\(Int(v))°").tag(v) }
                }
                .pickerStyle(.segmented)
            }
        }
        .settingsPage(.edition)
    }
}

private struct Plan2DSettings: View {
    @EnvironmentObject var settings: Settings
    var body: some View {
        Form {
            Section { MiniPlan().frame(height: 170).listRowInsets(EdgeInsets()) }
            Section("Affichage") {
                SettingToggle(title: "Noms des éléments", isOn: $settings.showLabels)
                SettingToggle(title: "Pastilles des pièces", detail: "Nombre de pièces à récupérer sur chaque rack", isOn: $settings.showBadges)
                SettingToggle(title: "Itinéraire animé", isOn: $settings.animateRoute)
                SettingToggle(title: "Afficher la grille", isOn: $settings.showGrid)
            }
            Section {
                Stepper(value: $settings.unitCm, in: 1...100, step: 1) { LabeledContent("Échelle", value: "1 u = \(Int(settings.unitCm)) cm") }
            } footer: { Text("Change toutes les distances et dimensions affichées. À ne modifier que si les mesures du plan sont fausses.") }
        }
        .settingsPage(.plan2D)
    }
}

/// Aperçu du plan 2D : suit les réglages de l'écran.
private struct MiniPlan: View {
    @EnvironmentObject var settings: Settings
    var body: some View {
        TimelineView(.animation(minimumInterval: 1 / 30, paused: !settings.animateRoute)) { t in
            Canvas { c, size in draw(c, size, settings.animateRoute ? t.date.timeIntervalSinceReferenceDate : 0) }
        }
        .background(Theme.floor)
        .accessibilityHidden(true)
    }
    private func draw(_ c: GraphicsContext, _ s: CGSize, _ time: Double) {
        if settings.showGrid {
            var g = Path()
            for x in stride(from: CGFloat(0), through: s.width, by: 17) { g.move(to: CGPoint(x: x, y: 0)); g.addLine(to: CGPoint(x: x, y: s.height)) }
            for y in stride(from: CGFloat(0), through: s.height, by: 17) { g.move(to: CGPoint(x: 0, y: y)); g.addLine(to: CGPoint(x: s.width, y: y)) }
            c.stroke(g, with: .color(.primary.opacity(0.10)), lineWidth: 0.6)
        }
        let w = s.width * 0.20, h: CGFloat = 34, left = s.width * 0.12
        for r in 0..<2 {
            for k in 0..<3 {
                let rect = CGRect(x: left + CGFloat(k) * (w + 3), y: r == 0 ? 26 : s.height - 60, width: w, height: h)
                let target = r == 1 && k == 2
                c.fill(Path(roundedRect: rect, cornerRadius: 5), with: .color(target ? Theme.highlight : Theme.color(for: "rack")))
                if settings.showLabels {
                    c.draw(Text((r == 0 ? "A0" : "B0") + "\(k + 1)").font(.system(size: 12, weight: .bold)).foregroundStyle(.white), at: CGPoint(x: rect.midX, y: rect.midY))
                }
                if settings.showBadges && (k + r) % 2 == 0 {
                    let p = CGPoint(x: rect.maxX - 3, y: rect.minY + 1)
                    c.fill(Path(ellipseIn: CGRect(x: p.x - 9, y: p.y - 9, width: 18, height: 18)), with: .color(Theme.accent))
                    c.draw(Text("\(k + r + 1)").font(.system(size: 10, weight: .heavy)).foregroundStyle(.white), at: p)
                }
            }
        }
        let y = s.height / 2 - 4, end = left + 2 * (w + 3) + w / 2
        var route = Path()
        route.move(to: CGPoint(x: s.width - 18, y: 20)); route.addLine(to: CGPoint(x: s.width - 18, y: y))
        route.addLine(to: CGPoint(x: end, y: y)); route.addLine(to: CGPoint(x: end, y: s.height - 64))
        c.stroke(route, with: .color(Theme.route), style: StrokeStyle(lineWidth: 4, lineCap: .round, lineJoin: .round, dash: [9, 8], dashPhase: -CGFloat(time.truncatingRemainder(dividingBy: 17) * 34)))
    }
}

private struct Plan3DSettings: View {
    @EnvironmentObject var settings: Settings
    private let quality = [
        ChoiceTiles.Choice(id: 0, title: "Standard", icon: "bolt.fill", colors: [.green, .teal]),
        ChoiceTiles.Choice(id: 1, title: "Élevée", icon: "sparkles", colors: [.blue, .indigo]),
        ChoiceTiles.Choice(id: 2, title: "Photo", icon: "camera.aperture", colors: [.purple, .pink])]
    private let ambiance = [
        ChoiceTiles.Choice(id: 0, title: "Atelier", icon: "lightbulb.fill", colors: [Color(red: 0.35, green: 0.40, blue: 0.50), Color(red: 0.18, green: 0.20, blue: 0.28)]),
        ChoiceTiles.Choice(id: 1, title: "Jour", icon: "sun.max.fill", colors: [.cyan, .blue]),
        ChoiceTiles.Choice(id: 2, title: "Nuit", icon: "moon.stars.fill", colors: [Color(red: 0.12, green: 0.12, blue: 0.32), .black])]
    var body: some View {
        Form {
            Section { ChoiceTiles(choices: quality, selection: $settings.quality3D) }
            header: { Text("Qualité de rendu") } footer: { Text("« Standard » économise la batterie. « Photo » donne le rendu le plus réaliste.") }
            Section("Ambiance") { ChoiceTiles(choices: ambiance, selection: $settings.ambiance3D) }
            Section("Décor") {
                SettingToggle(title: "Ombres", isOn: $settings.shadows3D)
                SettingToggle(title: "Bacs et accessoires", detail: "Bacs, étiquettes et objets posés dans les racks", isOn: $settings.props3D)
                SettingToggle(title: "Éclat lumineux", detail: "Halo autour des lampes et des repères", isOn: $settings.bloom3D)
                Picker("Hauteur sous plafond", selection: $settings.ceilingM) {
                    ForEach([2.5, 3, 4, 5, 6], id: \.self) { v in Text(String(format: "%.2f m", v).replacingOccurrences(of: ".", with: ",")).tag(v) }
                }
            }
            Section("Caméra") {
                SettingToggle(title: "Rotation libre", detail: "Tourner autour du plan avec un doigt", isOn: $settings.free3D)
                SettingToggle(title: "Vue CAO", detail: "Projection orthographique, sans perspective", isOn: $settings.ortho3D)
                SettingToggle(title: "Rotation automatique", isOn: $settings.autoOrbit)
            }
        }
        .settingsPage(.plan3D)
    }
}

// MARK: - Application
private struct LookSettings: View {
    @EnvironmentObject var settings: Settings
    private let themes = [
        ChoiceTiles.Choice(id: 0, title: "Système", icon: "circle.lefthalf.filled", colors: [Color(white: 0.65), Color(white: 0.15)]),
        ChoiceTiles.Choice(id: 1, title: "Sombre", icon: "moon.fill", colors: [Color(red: 0.12, green: 0.15, blue: 0.28), Color(red: 0.03, green: 0.04, blue: 0.08)]),
        ChoiceTiles.Choice(id: 2, title: "Clair", icon: "sun.max.fill", colors: [Color(red: 1.0, green: 0.80, blue: 0.40), Color(red: 0.95, green: 0.55, blue: 0.25)])]
    var body: some View {
        Form {
            Section("Thème") { ChoiceTiles(choices: themes, selection: $settings.appearance) }
            Section("Barre d'onglets") {
                BarPreview().listRowInsets(EdgeInsets())
                VStack(alignment: .leading, spacing: 6) {
                    LabeledContent("Transparence", value: "\(Int(((1 - settings.barOpacity) * 100).rounded())) %")
                    Slider(value: Binding(get: { 1 - settings.barOpacity }, set: { settings.barOpacity = 1 - $0 }), in: 0...0.85) { Text("Transparence de la barre") }
                }
                .padding(.vertical, 4)
                SettingToggle(title: "Libellés de la barre", isOn: $settings.barLabels)
            }
            Section("Retours") { SettingToggle(title: "Retours haptiques", detail: "Petites vibrations lors des actions", isOn: $settings.haptics) }
        }
        .settingsPage(.look)
    }
}

private struct BarPreview: View {
    @EnvironmentObject var settings: Settings
    private let items = [("house.fill", "Accueil"), ("qrcode.viewfinder", "Scan"), ("map.fill", "Plan"), ("figure.walk.motion", "Tournée")]
    var body: some View {
        HStack(spacing: 4) {
            ForEach(items.indices, id: \.self) { i in
                VStack(spacing: 4) {
                    Image(systemName: items[i].0).font(.system(size: 17, weight: .semibold))
                    if settings.barLabels { Text(items[i].1).font(.system(size: 10, weight: .semibold)) }
                }
                .foregroundStyle(i == 2 ? Color.white : Color.secondary)
                .frame(maxWidth: .infinity).padding(.vertical, settings.barLabels ? 8 : 12)
                .background { if i == 2 { Capsule().fill(Theme.accent.gradient) } }
            }
        }
        .padding(6)
        .background(Capsule().fill(.ultraThinMaterial).opacity(settings.barOpacity))
        .overlay(Capsule().strokeBorder(Color.primary.opacity(0.14), lineWidth: 0.8))
        .padding(.horizontal, 18).padding(.vertical, 22)
        .background(LinearGradient(colors: [Theme.accent.opacity(0.55), .purple.opacity(0.45), Theme.highlight.opacity(0.45)], startPoint: .topLeading, endPoint: .bottomTrailing))
        .animation(.snappy, value: settings.barLabels)
        .accessibilityHidden(true)
    }
}

private struct SwipeSettings: View {
    @EnvironmentObject var settings: Settings
    var body: some View {
        Form {
            Section {
                VStack(spacing: 10) {
                    preview([settings.swipeLead1, settings.swipeLead2], leading: true)
                    preview([settings.swipeTrail1, settings.swipeTrail2], leading: false)
                }
                .padding(.vertical, 6)
            } header: { Text("Aperçu") } footer: { Text("S'applique aux listes de pièces : stock, rack, tournée et stock réel.") }
            Section("Glisser vers la droite") {
                picker("1re action", $settings.swipeLead1)
                picker("2e action", $settings.swipeLead2)
            }
            Section("Glisser vers la gauche") {
                picker("1re action", $settings.swipeTrail1)
                picker("2e action", $settings.swipeTrail2)
            }
            Section { SettingToggle(title: "Balayage complet", detail: "Glisser jusqu'au bout lance la 1re action", isOn: $settings.fullSwipe) }
        }
        .settingsPage(.swipes)
    }
    private func picker(_ t: String, _ b: Binding<String>) -> some View {
        Picker(t, selection: b) { ForEach(SwipeKind.allCases) { k in Text(k == .none ? "Aucune" : k.short).tag(k.rawValue) } }
    }
    private func preview(_ raw: [String], leading: Bool) -> some View {
        let kinds = raw.compactMap { SwipeKind(rawValue: $0) }.filter { $0 != .none }
        let shown = leading ? kinds : Array(kinds.reversed())      // la 1re action est toujours au bord
        return HStack(spacing: 6) {
            if leading { ForEach(shown.indices, id: \.self) { i in chip(shown[i]) } }
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Vis M6 × 20").font(.subheadline.weight(.medium)).lineLimit(1)
                    Text("6100027").font(.caption.monospaced()).foregroundStyle(.secondary)
                }
                Spacer(minLength: 0)
            }
            .padding(10).frame(maxWidth: .infinity, minHeight: 54)
            .background(Theme.card, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            if !leading { ForEach(shown.indices, id: \.self) { i in chip(shown[i]) } }
        }
        .animation(.snappy, value: raw)
        .accessibilityHidden(true)
    }
    private func chip(_ k: SwipeKind) -> some View {
        VStack(spacing: 3) {
            Image(systemName: k.icon).font(.system(size: 16, weight: .semibold))
            Text(k.short).font(.system(size: 9, weight: .semibold)).lineLimit(1).minimumScaleFactor(0.7)
        }
        .foregroundStyle(.white).padding(.horizontal, 4).frame(width: 68, height: 54)
        .background(k.tint.gradient, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
    }
}

// MARK: - Données
private struct DataSettings: View {
    @EnvironmentObject var store: Store
    @EnvironmentObject var settings: Settings
    @State private var exportFile: URL?
    @State private var showImporter = false
    @State private var pending: URL?
    @State private var message: String?
    @State private var confirmSample = false
    @State private var confirmReset = false

    var body: some View {
        Form {
            Section {
                if let u = exportFile { ShareLink(item: u) { SettingsRow(icon: "square.and.arrow.up", color: Theme.route, title: "Exporter les données", detail: "Plan, bacs, articles et emplacements mémorisés") } }
                Button { showImporter = true } label: { SettingsRow(icon: "square.and.arrow.down", color: Theme.accent, title: "Importer une sauvegarde", detail: "Remplace les données actuelles") }
            } header: { Text("Sauvegarde") } footer: { Text("Gardez une copie hors de l'iPhone, par exemple dans Fichiers ou par e-mail.") }
            Section {
                Button { confirmReset = true } label: { SettingsRow(icon: "arrow.counterclockwise", color: .gray, title: "Rétablir les préférences", detail: "Affichage, gestes et apparence. Vos données ne changent pas.") }
                Button { confirmSample = true } label: { SettingsRow(icon: "exclamationmark.triangle.fill", color: .red, title: "Recharger le plan d'exemple", detail: "Efface votre plan et vos articles") }
            } header: { Text("Réinitialiser") }
        }
        .buttonStyle(.plain)
        .settingsPage(.data)
        .task(id: store.contentRev) { exportFile = store.exportURL() }
        .fileImporter(isPresented: $showImporter, allowedContentTypes: [.json]) { res in
            switch res {
            case .success(let url): pending = url
            case .failure(let e): message = e.localizedDescription
            }
        }
        .alert("Remplacer toutes les données ?", isPresented: Binding(get: { pending != nil }, set: { if !$0 { pending = nil } }), presenting: pending) { url in
            Button("Remplacer", role: .destructive) { load(url) }
            Button("Annuler", role: .cancel) {}
        } message: { url in Text("Le plan, les bacs et les articles seront remplacés par ceux de « \(url.lastPathComponent) ».") }
        .alert("Recharger l'exemple ?", isPresented: $confirmSample) {
            Button("Tout remplacer", role: .destructive) { store.loadSample(); Haptics.success() }
            Button("Annuler", role: .cancel) {}
        } message: { Text("Votre plan et vos articles seront effacés. Exportez-les d'abord si vous voulez les garder.") }
        .alert("Rétablir les préférences ?", isPresented: $confirmReset) {
            Button("Rétablir", role: .destructive) { withAnimation { settings.resetPreferences() }; Haptics.success() }
            Button("Annuler", role: .cancel) {}
        } message: { Text("L'échelle du plan, la taille des racks et les connexions sont conservées.") }
        .alert(message ?? "", isPresented: Binding(get: { message != nil }, set: { if !$0 { message = nil } })) { Button("OK", role: .cancel) {} }
    }

    private func load(_ url: URL) {
        do { try store.importBackup(from: url); Haptics.success(); message = "Sauvegarde importée." } catch { message = error.localizedDescription }
    }
}

private struct AboutSettings: View {
    @EnvironmentObject var store: Store
    var body: some View {
        Form {
            Section { SettingsHeader().listRowInsets(EdgeInsets()).listRowBackground(Color.clear) }
            Section("Contenu") {
                LabeledContent("Racks", value: "\(store.allRacks.count)")
                LabeledContent("Bacs", value: "\(store.bins.count)")
                LabeledContent("Pièces à récupérer", value: "\(store.items.filter { !$0.done }.count)")
                LabeledContent("Emplacements mémorisés", value: "\(store.bank.count)")
            }
            Section {
                LabeledContent("Version", value: SettingsInfo.version).textSelection(.enabled)
            } footer: { Text("Metifab : gestion de magasin, plans 2D et 3D, itinéraires.") }
        }
        .settingsPage(.about)
    }
}
