import SwiftUI

/// Banque de mobilier et d'équipements : dimensions par défaut (1 unité = 10 cm), hauteur 3D, icône et couleur.
struct FurnitureKind: Identifiable, Hashable {
    var id: String { type }
    let type: String
    let name: String
    let category: String
    let icon: String
    let w: Double
    let h: Double
    let height: Double
    let r: Double, g: Double, b: Double
    var color: Color { Color(red: r, green: g, blue: b) }
}

enum Furniture {
    static let categories = ["Stockage", "Cartons", "Atelier", "Manutention", "Bâtiment", "Sécurité"]

    static let all: [FurnitureKind] = [
        // Stockage
        .init(type: "rack", name: "Rack", category: "Stockage", icon: "books.vertical.fill", w: 6, h: 18, height: 32, r: 0.22, g: 0.30, b: 0.46),
        .init(type: "shelving", name: "Étagère légère", category: "Stockage", icon: "tray.2.fill", w: 12, h: 5, height: 20, r: 0.90, g: 0.52, b: 0.15),
        .init(type: "cabinet", name: "Armoire", category: "Stockage", icon: "cabinet.fill", w: 12, h: 5, height: 20, r: 0.55, g: 0.58, b: 0.62),
        .init(type: "opencabinet", name: "Armoire ouverte", category: "Stockage", icon: "cabinet", w: 12.8, h: 11, height: 20, r: 0.20, g: 0.38, b: 0.58),
        .init(type: "locker", name: "Casiers / vestiaire", category: "Stockage", icon: "lock.rectangle.stack.fill", w: 24, h: 4, height: 18, r: 0.25, g: 0.42, b: 0.65),
        .init(type: "bin", name: "Benne / bac", category: "Stockage", icon: "shippingbox.fill", w: 12, h: 8, height: 8, r: 0.15, g: 0.45, b: 0.75),
        .init(type: "pallet", name: "Palette", category: "Stockage", icon: "square.stack.3d.up.fill", w: 12, h: 8, height: 1.44, r: 0.70, g: 0.55, b: 0.34),
        .init(type: "floorzone", name: "Zone de stockage au sol", category: "Stockage", icon: "square.dashed", w: 40, h: 30, height: 1, r: 0.95, g: 0.80, b: 0.15),
        .init(type: "drum", name: "Fût 200 L", category: "Stockage", icon: "cylinder.fill", w: 6, h: 6, height: 8.8, r: 0.10, g: 0.28, b: 0.58),
        // Cartons
        .init(type: "carton", name: "Carton", category: "Cartons", icon: "shippingbox.fill", w: 6, h: 4, height: 4, r: 0.76, g: 0.59, b: 0.39),
        .init(type: "cartonopen", name: "Carton ouvert", category: "Cartons", icon: "shippingbox", w: 6, h: 4, height: 4, r: 0.76, g: 0.59, b: 0.39),
        .init(type: "cartonstack", name: "Pile de cartons", category: "Cartons", icon: "square.stack.3d.up.fill", w: 12, h: 8, height: 12, r: 0.72, g: 0.55, b: 0.35),
        .init(type: "palletload", name: "Palette de cartons filmée", category: "Cartons", icon: "shippingbox.and.arrow.backward.fill", w: 12, h: 8, height: 14.4, r: 0.68, g: 0.52, b: 0.34),
        .init(type: "strapped", name: "Cartons cerclés empilés", category: "Cartons", icon: "shippingbox.circle.fill", w: 12, h: 8, height: 11.6, r: 0.66, g: 0.52, b: 0.32),
        .init(type: "flatpack", name: "Cartons à plat cerclés", category: "Cartons", icon: "square.3.layers.3d", w: 12, h: 8, height: 10, r: 0.70, g: 0.55, b: 0.36),
        // Atelier
        .init(type: "bench", name: "Établi", category: "Atelier", icon: "hammer.fill", w: 20, h: 8, height: 9, r: 0.55, g: 0.42, b: 0.30),
        .init(type: "table", name: "Table", category: "Atelier", icon: "table.furniture.fill", w: 16, h: 8, height: 7.4, r: 0.60, g: 0.45, b: 0.30),
        .init(type: "desk", name: "Bureau", category: "Atelier", icon: "desktopcomputer", w: 14, h: 7, height: 7.4, r: 0.55, g: 0.45, b: 0.35),
        .init(type: "machine", name: "Machine-outil", category: "Atelier", icon: "gearshape.2.fill", w: 30, h: 20, height: 18, r: 0.30, g: 0.42, b: 0.55),
        .init(type: "compressor", name: "Compresseur", category: "Atelier", icon: "wind", w: 16, h: 10, height: 12, r: 0.78, g: 0.14, b: 0.12),
        .init(type: "electrical", name: "Armoire électrique", category: "Atelier", icon: "bolt.fill", w: 8, h: 3, height: 20, r: 0.65, g: 0.68, b: 0.72),
        // Manutention
        .init(type: "cart", name: "Chariot", category: "Manutention", icon: "cart.fill", w: 6, h: 10, height: 10, r: 0.30, g: 0.34, b: 0.40),
        .init(type: "bincart", name: "Chariot à bacs", category: "Manutention", icon: "tray.full.fill", w: 14, h: 6, height: 14, r: 0.16, g: 0.32, b: 0.55),
        .init(type: "palletjack", name: "Transpalette", category: "Manutention", icon: "arrow.up.square.fill", w: 5.5, h: 15.5, height: 12.3, r: 0.80, g: 0.15, b: 0.10),
        .init(type: "forklift", name: "Chariot élévateur", category: "Manutention", icon: "box.truck.fill", w: 11, h: 25, height: 21, r: 0.95, g: 0.55, b: 0.08),
        .init(type: "stepladder", name: "Escabeau", category: "Manutention", icon: "figure.stairs", w: 5.4, h: 9.5, height: 16, r: 0.85, g: 0.68, b: 0.12),
        // Bâtiment
        .init(type: "wall", name: "Mur", category: "Bâtiment", icon: "rectangle.split.1x2.fill", w: 80, h: 2, height: 40, r: 0.55, g: 0.58, b: 0.66),
        .init(type: "door", name: "Porte", category: "Bâtiment", icon: "door.left.hand.open", w: 10, h: 2, height: 20.4, r: 0.70, g: 0.50, b: 0.28),
        .init(type: "doubledoor", name: "Porte double", category: "Bâtiment", icon: "rectangle.split.2x1", w: 18, h: 2, height: 20.4, r: 0.70, g: 0.50, b: 0.28),
        .init(type: "window", name: "Fenêtre", category: "Bâtiment", icon: "window.vertical.closed", w: 15, h: 2, height: 18, r: 0.55, g: 0.80, b: 0.90),
        .init(type: "dockdoor", name: "Porte de quai", category: "Bâtiment", icon: "rectangle.portrait.arrowtriangle.2.outward", w: 25, h: 2, height: 28, r: 0.80, g: 0.55, b: 0.25),
        .init(type: "stairs", name: "Escalier", category: "Bâtiment", icon: "stairs", w: 14, h: 67, height: 40, r: 0.45, g: 0.62, b: 0.80),
        .init(type: "lift", name: "Monte-charge", category: "Bâtiment", icon: "arrow.up.arrow.down.square.fill", w: 20, h: 20, height: 40, r: 0.50, g: 0.55, b: 0.70),
        .init(type: "pillar", name: "Pilier", category: "Bâtiment", icon: "square.fill", w: 4, h: 4, height: 40, r: 0.62, g: 0.62, b: 0.64),
        .init(type: "barrier", name: "Barrière de sécurité", category: "Bâtiment", icon: "rectangle.split.3x1.fill", w: 40, h: 2, height: 10, r: 0.95, g: 0.78, b: 0.10),
        // Sécurité
        .init(type: "extinguisher", name: "Extincteur", category: "Sécurité", icon: "flame.fill", w: 2, h: 2, height: 6, r: 0.85, g: 0.12, b: 0.10),
    ]

    private static let byType: [String: FurnitureKind] = Dictionary(uniqueKeysWithValues: all.map { ($0.type, $0) })
    static func kind(_ type: String) -> FurnitureKind? { byType[type] }
    static func kinds(in category: String) -> [FurnitureKind] { all.filter { $0.category == category } }

    /// Éléments pleins que le calcul d'itinéraire doit contourner.
    static let solid: Set<String> = ["rack", "wall", "bench", "cabinet", "shelving", "locker", "machine", "compressor", "electrical", "pillar", "table", "desk", "barrier", "bin", "cartonstack", "palletload", "drum", "opencabinet", "strapped", "flatpack"]
}
