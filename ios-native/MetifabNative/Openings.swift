import CoreGraphics

/// Un mur « hôte » : mur dessiné ou côté de la pièce (mur virtuel).
struct WallSeg: Hashable {
    var id: String
    var rect: CGRect
    var horizontal: Bool { rect.width >= rect.height }
    var length: Double { Double(max(rect.width, rect.height)) }
}

/// Ouvertures (portes, fenêtres, portes de quai) portées par les murs, comme dans les logiciels d'architecture 3D.
/// L'ouverture s'accroche au mur le plus proche, prend son épaisseur et son orientation, coulisse le long du mur
/// et perce réellement la paroi en 3D. L'hébergement est géométrique : aucune donnée supplémentaire à stocker.
enum Openings {
    static let types: Set<String> = ["door", "doubledoor", "window", "dockdoor", "lift"]
    static func isDoor(_ t: String) -> Bool { t == "door" || t == "doubledoor" }
    /// Le monte-charge est encastré : il découpe le mur sur toute sa hauteur et occupe l'emplacement.
    static func isRecessed(_ z: Zone) -> Bool { z.type == "lift" }
    static let roomThickness = 2.5

    static func isOpening(_ z: Zone) -> Bool { types.contains(z.type) }

    /// Tous les murs d'un étage : murs dessinés + 4 côtés de chaque pièce.
    static func walls(in f: Floor) -> [WallSeg] {
        var out: [WallSeg] = []
        let t = roomThickness
        for z in f.zones where z.rot == 0 {
            if z.type == "wall" {
                out.append(WallSeg(id: z.id, rect: CGRect(x: z.x, y: z.y, width: z.w, height: z.h)))
            } else if z.type == "room" {
                out.append(WallSeg(id: z.id + ":top", rect: CGRect(x: z.x, y: z.y, width: z.w, height: t)))
                out.append(WallSeg(id: z.id + ":bottom", rect: CGRect(x: z.x, y: z.y + z.h - t, width: z.w, height: t)))
                out.append(WallSeg(id: z.id + ":left", rect: CGRect(x: z.x, y: z.y, width: t, height: z.h)))
                out.append(WallSeg(id: z.id + ":right", rect: CGRect(x: z.x + z.w - t, y: z.y, width: t, height: z.h)))
            }
        }
        return out
    }

    /// Mur qui porte l'ouverture (centre dans l'épaisseur du mur, même orientation).
    static func host(for o: Zone, in walls: [WallSeg]) -> WallSeg? {
        guard isOpening(o), o.rot == 0 else { return nil }
        if isRecessed(o) {
            let rect = CGRect(x: o.x, y: o.y, width: o.w, height: o.h)
            var bestR: (WallSeg, Double)?
            for w in walls {
                let i = w.rect.intersection(rect)
                guard !i.isNull, i.width > 0.2, i.height > 0.2 else { continue }
                let a = Double(i.width * i.height)
                if bestR == nil || a > bestR!.1 { bestR = (w, a) }
            }
            return bestR?.0
        }
        let horiz = o.w >= o.h
        let cx = Double(o.center.x), cy = Double(o.center.y)
        var best: (WallSeg, Double)?
        for w in walls where w.horizontal == horiz {
            let r = w.rect
            let along = horiz ? cx : cy, lo = Double(horiz ? r.minX : r.minY), hi = Double(horiz ? r.maxX : r.maxY)
            let perp = horiz ? abs(cy - Double(r.midY)) : abs(cx - Double(r.midX))
            let half = Double(horiz ? r.height : r.width) / 2
            guard along >= lo - 0.5, along <= hi + 0.5, perp <= half + 1.5 else { continue }
            if best == nil || perp < best!.1 { best = (w, perp) }
        }
        return best?.0
    }

    /// Ouvertures portées par un mur.
    static func hosted(by wall: WallSeg, in f: Floor) -> [Zone] {
        f.zones.filter { isOpening($0) && host(for: $0, in: [wall]) != nil }
    }

    /// Mur le plus proche d'un point (distance au rectangle ≤ maxDist).
    static func nearest(to p: CGPoint, in walls: [WallSeg], maxDist: Double) -> WallSeg? {
        var best: (WallSeg, Double)?
        for w in walls {
            let dx = max(Double(w.rect.minX - p.x), 0, Double(p.x - w.rect.maxX))
            let dy = max(Double(w.rect.minY - p.y), 0, Double(p.y - w.rect.maxY))
            let d = hypot(dx, dy)
            if d <= maxDist, best == nil || d < best!.1 { best = (w, d) }
        }
        return best?.0
    }

    /// Place l'ouverture dans le mur : épaisseur et orientation du mur, centre ramené sur l'axe du mur,
    /// position le long du mur éventuellement calée sur un pas, sans chevaucher les autres ouvertures.
    static func attach(_ o: Zone, to w: WallSeg, centerAlong: Double, step: Double?, others: [Zone], in floor: Floor? = nil) -> Zone {
        var z = o
        z.rot = 0
        let r = w.rect, horiz = w.horizontal
        let recessed = isRecessed(o)
        let len = recessed ? max(2, min(horiz ? o.w : o.h, w.length - 2)) : max(2, min(max(o.w, o.h), w.length - 2))
        let lo = Double(horiz ? r.minX : r.minY) + 1, hi = Double(horiz ? r.maxX : r.maxY) - 1
        var start = centerAlong - len / 2
        if let s = step, s > 0 { start = (start / s).rounded() * s }
        start = min(max(start, lo), max(lo, hi - len))

        var taken: [(Double, Double)] = []
        for t in others where t.id != o.id && isOpening(t) && host(for: t, in: [w]) != nil {
            let a = horiz ? t.x : t.y, l = horiz ? t.w : t.h
            taken.append((a, a + l))
        }
        func free(_ s: Double) -> Bool { !taken.contains { s < $0.1 + 0.4 && s + len > $0.0 - 0.4 } }
        if !free(start) {
            var cands: [Double] = []
            for t in taken { cands.append(t.1 + 0.5); cands.append(t.0 - 0.5 - len) }
            let valid = cands.filter { $0 >= lo && $0 + len <= hi && free($0) }
            if let b = valid.min(by: { abs($0 - start) < abs($1 - start) }) { start = b }
        }
        if recessed {
            // Encastré : face avant à fleur du parement intérieur, caisson dans l'épaisseur du mur et au-delà.
            let c = interior(of: w, in: floor)
            if horiz {
                z.x = start; z.w = len
                z.y = c.y > Double(r.midY) ? Double(r.maxY) - o.h : Double(r.minY)
            } else {
                z.y = start; z.h = len
                z.x = c.x > Double(r.midX) ? Double(r.maxX) - o.w : Double(r.minX)
            }
            return z
        }
        if horiz { z.x = start; z.w = len; z.y = Double(r.minY); z.h = Double(r.height) }
        else { z.y = start; z.h = len; z.x = Double(r.minX); z.w = Double(r.width) }
        return z
    }

    /// Coordonnée d'un point le long d'un mur.
    static func along(_ p: CGPoint, _ w: WallSeg) -> Double { Double(w.horizontal ? p.x : p.y) }

    /// Point situé du côté intérieur d'un mur (centre de la pièce, sinon de l'étage).
    static func interior(of w: WallSeg, in f: Floor?) -> CGPoint {
        guard let f = f else { return CGPoint(x: w.rect.midX + 1, y: w.rect.midY + 1) }
        let mid = CGPoint(x: w.rect.midX, y: w.rect.midY)
        let rooms = f.zones.filter { $0.type == "room" }
        if let room = rooms.first(where: { CGRect(x: $0.x - 3, y: $0.y - 3, width: $0.w + 6, height: $0.h + 6).contains(mid) }) ?? rooms.first { return room.center }
        return CGPoint(x: f.dimensions.width / 2, y: f.dimensions.height / 2)
    }

    /// Nom lisible d'un mur pour les menus.
    static func name(of w: WallSeg, in f: Floor) -> String {
        for (suf, n) in [("top", "haut"), ("bottom", "bas"), ("left", "gauche"), ("right", "droite")] where w.id.hasSuffix(":" + suf) {
            return "Pièce · mur " + n
        }
        let label = f.zones.first(where: { $0.id == w.id })?.label ?? w.id
        return "Mur \(label) (" + (w.horizontal ? "horizontal" : "vertical") + ")"
    }

    /// Déplace une ouverture sur un autre mur (au milieu, première place libre).
    static func move(_ o: Zone, to w: WallSeg, in f: Floor) -> Zone {
        let c = CGPoint(x: w.rect.midX, y: w.rect.midY)
        return attach(o, to: w, centerAlong: along(c, w), step: nil, others: f.zones, in: f)
    }
}
