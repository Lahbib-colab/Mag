import Foundation
import CoreGraphics

/// Uniformisation et alignement des racks : même dimension, alignés entre eux (lignes, colonnes, écarts réguliers)
/// et plaqués contre les murs voisins.
enum RackLayout {
    struct Size { var L: Double; var S: Double }

    /// Dimension standard : celle réglée dans les préférences, sinon la plus fréquente parmi les racks existants.
    static func standard(in f: Floor, settings: Settings, useStored: Bool = true) -> Size? {
        if useStored && settings.rackL > 0 && settings.rackS > 0 { return Size(L: settings.rackL, S: settings.rackS) }
        let racks = f.zones.filter { $0.isRack }
        guard !racks.isEmpty else { return nil }
        var count: [String: (Int, Size)] = [:]
        for r in racks {
            let L = max(r.w, r.h).rounded(), S = min(r.w, r.h).rounded()
            let k = "\(L)x\(S)"
            count[k] = ((count[k]?.0 ?? 0) + 1, Size(L: L, S: S))
        }
        return count.values.max { $0.0 < $1.0 }?.1
    }

    /// Applique la dimension en conservant l'orientation et le centre de chaque rack.
    static func resized(_ r: Zone, to s: Size) -> Zone {
        var z = r
        let cx = r.x + r.w / 2, cy = r.y + r.h / 2
        if r.w >= r.h { z.w = s.L; z.h = s.S } else { z.w = s.S; z.h = s.L }
        z.x = cx - z.w / 2; z.y = cy - z.h / 2
        return z
    }

    static func uniformSize(floor f: Floor, to s: Size) -> [Zone] {
        f.zones.filter { $0.isRack && !$0.locked }.map { resized($0, to: s) }
    }

    /// Dimension + plaquage aux murs + alignement en lignes/colonnes + écarts réguliers.
    static func tidy(floor f: Floor, size s: Size, grid g: Double, tol: Double) -> [Zone] {
        var racks = f.zones.filter { $0.isRack && !$0.locked && $0.rot == 0 }.map { resized($0, to: s) }
        guard !racks.isEmpty else { return [] }
        let step = g > 0 ? g : 1
        for i in racks.indices { racks[i].x = (racks[i].x / step).rounded() * step; racks[i].y = (racks[i].y / step).rounded() * step }

        // 1. Plaquage contre les murs (parements intérieurs des pièces et murs dessinés)
        let walls = Openings.walls(in: f).map { $0.rect }
        var pinX = [Bool](repeating: false, count: racks.count), pinY = pinX
        for i in racks.indices {
            let r = racks[i]
            var bestX = tol + 0.001, bestY = tol + 0.001
            for w in walls {
                let wx0 = Double(w.minX), wx1 = Double(w.maxX), wy0 = Double(w.minY), wy1 = Double(w.maxY)
                let overlapY = min(r.y + r.h, wy1) - max(r.y, wy0) > 0.5
                let overlapX = min(r.x + r.w, wx1) - max(r.x, wx0) > 0.5
                if overlapY {
                    if abs(r.x - wx1) < bestX { bestX = abs(r.x - wx1); racks[i].x = wx1; pinX[i] = true }
                    if abs(r.x + r.w - wx0) < bestX { bestX = abs(r.x + r.w - wx0); racks[i].x = wx0 - r.w; pinX[i] = true }
                }
                if overlapX {
                    if abs(r.y - wy1) < bestY { bestY = abs(r.y - wy1); racks[i].y = wy1; pinY[i] = true }
                    if abs(r.y + r.h - wy0) < bestY { bestY = abs(r.y + r.h - wy0); racks[i].y = wy0 - r.h; pinY[i] = true }
                }
            }
        }

        // 2. Alignement : mêmes bords haut pour une rangée, mêmes bords gauche pour une colonne
        func cluster(_ key: (Int) -> Double) -> [[Int]] {
            let order = racks.indices.sorted { key($0) < key($1) }
            var groups: [[Int]] = []
            for i in order {
                if let first = groups.last?.first, abs(key(i) - key(first)) <= tol { groups[groups.count - 1].append(i) } else { groups.append([i]) }
            }
            return groups
        }
        for grp in cluster({ racks[$0].y }) where grp.count > 1 {
            let pinned = grp.first(where: { pinY[$0] }).map { racks[$0].y }
            let t = pinned ?? ((grp.map { racks[$0].y }.reduce(0, +) / Double(grp.count)) / step).rounded() * step
            for i in grp { racks[i].y = t; if pinned != nil { pinY[i] = true } }
        }
        for grp in cluster({ racks[$0].x }) where grp.count > 1 {
            let pinned = grp.first(where: { pinX[$0] }).map { racks[$0].x }
            let t = pinned ?? ((grp.map { racks[$0].x }.reduce(0, +) / Double(grp.count)) / step).rounded() * step
            for i in grp { racks[i].x = t; if pinned != nil { pinX[i] = true } }
        }

        // 3. Écarts réguliers dans chaque rangée / colonne
        func equalize(horizontal: Bool) {
            let groups = cluster({ horizontal ? racks[$0].y : racks[$0].x })
            for grp in groups where grp.count >= 3 {
                let sorted = grp.sorted { horizontal ? racks[$0].x < racks[$1].x : racks[$0].y < racks[$1].y }
                func start(_ i: Int) -> Double { horizontal ? racks[i].x : racks[i].y }
                func len(_ i: Int) -> Double { horizontal ? racks[i].w : racks[i].h }
                var gaps: [Double] = []
                for k in 0..<(sorted.count - 1) { gaps.append(start(sorted[k + 1]) - (start(sorted[k]) + len(sorted[k]))) }
                guard gaps.allSatisfy({ $0 >= 0 }), let mn = gaps.min(), let mx = gaps.max(), mx - mn > 0.01, mx - mn <= tol * 3 else { continue }
                let pins = horizontal ? pinX : pinY
                let firstPinned = pins[sorted.first!], lastPinned = pins[sorted.last!]
                var gap = (gaps.sorted()[gaps.count / 2] / step).rounded() * step
                if firstPinned && lastPinned {
                    let total = start(sorted.last!) + len(sorted.last!) - start(sorted.first!) - sorted.reduce(0) { $0 + len($1) }
                    gap = max(0, total / Double(sorted.count - 1))
                }
                if lastPinned && !firstPinned {
                    var pos = start(sorted.last!)
                    for k in stride(from: sorted.count - 2, through: 0, by: -1) {
                        pos -= gap + len(sorted[k])
                        if horizontal { racks[sorted[k]].x = pos } else { racks[sorted[k]].y = pos }
                    }
                } else {
                    var pos = start(sorted.first!) + len(sorted.first!) + gap
                    for k in 1..<sorted.count {
                        if horizontal { racks[sorted[k]].x = pos } else { racks[sorted[k]].y = pos }
                        pos += len(sorted[k]) + gap
                    }
                }
            }
        }
        equalize(horizontal: true)
        equalize(horizontal: false)
        return racks
    }
}

// MARK: - Implantation parfaite : juxtaposés, contre les murs, allées équilibrées
extension RackLayout {
    struct Arrangement {
        var zones: [Zone] = []
        var aisleX: Double? = nil      // allée entre blocs d'une même rangée
        var aisleY: Double? = nil      // allée entre rangées
        var rows = 0
    }

    /// Zone utile : intérieur de la pièce qui contient le plus de racks (parement intérieur des murs), sinon l'étage.
    static func region(for racks: [Zone], in f: Floor) -> CGRect {
        let t = Openings.roomThickness
        let rooms = f.zones.filter { $0.type == "room" }
        let best = rooms.max { a, b in
            func n(_ r: Zone) -> Int { racks.filter { CGRect(x: r.x, y: r.y, width: r.w, height: r.h).contains($0.center) }.count }
            return n(a) < n(b)
        }
        if let r = best, racks.contains(where: { CGRect(x: r.x, y: r.y, width: r.w, height: r.h).contains($0.center) }) {
            return CGRect(x: r.x + t, y: r.y + t, width: r.w - 2 * t, height: r.h - 2 * t)
        }
        return CGRect(x: 0, y: 0, width: f.dimensions.width, height: f.dimensions.height)
    }

    private static func median(_ a: [Double]) -> Double { a.isEmpty ? 0 : a.sorted()[a.count / 2] }

    /// Racks de même dimension, rangés en rangées : racks accolés (aucun jeu, aucun chevauchement), première et dernière
    /// rangées contre les murs, allées de largeur identique.
    static func arrange(floor f: Floor, size s: Size, grid g: Double, tol: Double) -> Arrangement {
        var racks = f.zones.filter { $0.isRack && !$0.locked && $0.rot == 0 }.map { resized($0, to: s) }
        guard !racks.isEmpty else { return Arrangement() }
        let reg = region(for: racks, in: f)
        let minX = Double(reg.minX), maxX = Double(reg.maxX), minY = Double(reg.minY), maxY = Double(reg.maxY)
        let step = g > 0 ? g : 1
        func snapG(_ v: Double) -> Double { (v / 0.1).rounded() * 0.1 }       // précision 1 cm

        // Rangées : mêmes bords hauts (à la tolérance près)
        let order = racks.indices.sorted { racks[$0].y < racks[$1].y }
        var rows: [[Int]] = []
        for i in order {
            if let first = rows.last?.first, abs(racks[i].y - racks[first].y) <= max(tol, 0.4 * s.S) { rows[rows.count - 1].append(i) } else { rows.append([i]) }
        }
        let blockTol = max(tol, 0.5 * s.S)
        var aisleXs: [Double] = []

        // --- Axe X : dans chaque rangée, blocs de racks accolés
        for row in rows {
            let sorted = row.sorted { racks[$0].x < racks[$1].x }
            var blocks: [[Int]] = [[sorted[0]]]
            var gaps: [Double] = []
            for k in 1..<sorted.count {
                let prev = racks[sorted[k - 1]], cur = racks[sorted[k]]
                let gap = cur.x - (prev.x + prev.w)
                if gap <= blockTol { blocks[blocks.count - 1].append(sorted[k]) } else { blocks.append([sorted[k]]); gaps.append(gap) }
            }
            func width(_ b: [Int]) -> Double { b.reduce(0) { $0 + racks[$1].w } }
            let firstStart = racks[blocks.first!.first!].x
            let lastEnd = racks[blocks.last!.last!].x + racks[blocks.last!.last!].w
            let pinL = abs(firstStart - minX) <= tol * 2, pinR = abs(lastEnd - maxX) <= tol * 2
            var aisle = snapG(median(gaps))
            var start = firstStart
            let total = blocks.reduce(0) { $0 + width($1) }
            if blocks.count >= 2 && pinL && pinR { aisle = snapG((maxX - minX - total) / Double(blocks.count - 1)); start = minX }
            else if pinL { start = minX }
            else if pinR { start = maxX - total - aisle * Double(blocks.count - 1) }
            else { start = snapG((start / step).rounded() * step) }
            if blocks.count >= 2 { aisleXs.append(aisle) }
            var x = start
            for b in blocks {
                for i in b { racks[i].x = x; x += racks[i].w }
                x += aisle
            }
        }

        // --- Axe Y : rangées empilées, première/dernière contre les murs, allées égales
        func thickness(_ row: [Int]) -> Double { row.map { racks[$0].h }.max() ?? 0 }
        let tops = rows.map { racks[$0.first!].y }
        var aislesY: [Double] = []
        for k in 1..<max(1, rows.count) { aislesY.append(tops[k] - (tops[k - 1] + thickness(rows[k - 1]))) }
        let firstTop = tops.first!
        let lastEnd = tops.last! + thickness(rows.last!)
        let pinT = abs(firstTop - minY) <= tol * 2, pinB = abs(lastEnd - maxY) <= tol * 2
        let totalT = rows.reduce(0) { $0 + thickness($1) }
        var aisleY = max(0, snapG(median(aislesY.filter { $0 >= 0 })))
        var y0 = firstTop
        if rows.count >= 2 && pinT && pinB { aisleY = max(0, snapG((maxY - minY - totalT) / Double(rows.count - 1))); y0 = minY }
        else if pinT { y0 = minY }
        else if pinB { y0 = maxY - totalT - aisleY * Double(rows.count - 1) }
        else { y0 = snapG((y0 / step).rounded() * step) }
        var y = y0
        for row in rows {
            for i in row { racks[i].y = y }
            y += thickness(row) + aisleY
        }
        // une seule rangée contre un mur sans autre rangée : plaquer si proche
        if rows.count == 1 {
            let r = rows[0]; let t = thickness(r)
            if abs(racks[r[0]].y - minY) <= tol * 2 { for i in r { racks[i].y = minY } }
            else if abs(racks[r[0]].y + t - maxY) <= tol * 2 { for i in r { racks[i].y = maxY - racks[i].h } }
        }
        return Arrangement(zones: racks, aisleX: aisleXs.isEmpty ? nil : median(aisleXs), aisleY: rows.count >= 2 ? aisleY : nil, rows: rows.count)
    }
}

// MARK: - Anti-chevauchement
extension Snap {
    /// Repousse un rack hors des autres racks, des murs et des parois de la pièce : les racks restent juxtaposés, jamais superposés.
    static func separate(_ z0: Zone, others: [Zone]) -> Zone {
        var z = z0
        let t = Openings.roomThickness
        let obstacles = others.filter { $0.id != z.id && ($0.isRack || $0.type == "wall") && $0.rot == 0 }
        for _ in 0..<4 {
            var moved = false
            for o in obstacles where overlaps(z, o) {
                let dx = min(z.x + z.w - o.x, o.x + o.w - z.x), dy = min(z.y + z.h - o.y, o.y + o.h - z.y)
                if dx <= dy { z.x = z.center.x < o.center.x ? o.x - z.w : o.x + o.w }
                else { z.y = z.center.y < o.center.y ? o.y - z.h : o.y + o.h }
                moved = true
            }
            if !moved { break }
        }
        for room in others where room.type == "room" && room.rot == 0 {
            let r = CGRect(x: room.x, y: room.y, width: room.w, height: room.h)
            if r.contains(z0.center) {
                z.x = min(max(z.x, room.x + t), room.x + room.w - t - z.w)
                z.y = min(max(z.y, room.y + t), room.y + room.h - t - z.h)
            }
        }
        return z
    }
}

// MARK: - Dimension réelle (1800 × 600 mm) en gardant l'implantation
extension RackLayout {
    static func real(unitCm: Double) -> Size { Size(L: 180 / max(1, unitCm), S: 60 / max(1, unitCm)) }

    private final class Cell {
        let z: Zone, turned: Bool
        var pos: [Double], len: [Double], new: [Double], out: [Double] = [0, 0]
        init(_ z: Zone, _ s: Size) {
            self.z = z
            turned = abs(abs(z.rot.truncatingRemainder(dividingBy: 180)) - 90) < 1
            let w = turned ? z.h : z.w, h = turned ? z.w : z.h
            len = [w, h]
            pos = [z.x + z.w / 2 - w / 2, z.y + z.h / 2 - h / 2]
            new = w >= h ? [s.L, s.S] : [s.S, s.L]
        }
        func mid(_ a: Int) -> Double { pos[a] + len[a] / 2 }
        func end(_ a: Int) -> Double { pos[a] + len[a] }
        func gap(_ o: Cell, _ a: Int) -> Double { max(pos[a] - o.end(a), o.pos[a] - end(a)) }
    }

    /// Racks accolés : toujours accolés. Écarts, orientation et appui contre les murs conservés ; chaque bloc garde sa place.
    static func rescaled(floor f: Floor, to s: Size) -> [Zone] {
        let racks = f.zones.filter { $0.isRack }
        guard !racks.isEmpty else { return [] }
        let cells = racks.map { Cell($0, s) }
        let reg = region(for: racks, in: f)
        let lo: [Double] = [Double(reg.minX), Double(reg.minY)], hi: [Double] = [Double(reg.maxX), Double(reg.maxY)]
        var used = [Bool](repeating: false, count: cells.count)
        for i0 in cells.indices where !used[i0] {
            used[i0] = true
            var group: [Cell] = [cells[i0]]
            var k = 0
            while k < group.count {
                for j in cells.indices where !used[j] && group[k].gap(cells[j], 0) <= 5 && group[k].gap(cells[j], 1) <= 5 {
                    used[j] = true; group.append(cells[j])
                }
                k += 1
            }
            for a in 0...1 { pack(group, axis: a, lo: lo[a], hi: hi[a]) }
        }
        return cells.map { c in
            var z = c.z
            z.w = c.turned ? c.new[1] : c.new[0]; z.h = c.turned ? c.new[0] : c.new[1]
            z.x = c.out[0] + c.new[0] / 2 - z.w / 2; z.y = c.out[1] + c.new[1] / 2 - z.h / 2
            return z
        }
    }

    private static func pack(_ group: [Cell], axis a: Int, lo: Double, hi: Double) {
        var cols: [[Cell]] = []
        for c in group.sorted(by: { $0.mid(a) < $1.mid(a) }) {
            if let first = cols.last?.first, c.mid(a) - first.mid(a) <= 0.4 * min(c.len[a], first.len[a]) { cols[cols.count - 1].append(c) }
            else { cols.append([c]) }
        }
        func start(_ c: [Cell]) -> Double { c.map { $0.pos[a] }.min() ?? 0 }
        func end(_ c: [Cell]) -> Double { c.map { $0.end(a) }.max() ?? 0 }
        func width(_ c: [Cell]) -> Double { c.map { $0.new[a] }.max() ?? 0 }
        var gaps: [Double] = []
        for i in 1..<max(1, cols.count) { let d = start(cols[i]) - end(cols[i - 1]); gaps.append(d < 1 ? 0 : d) }
        let s0 = start(group), e0 = end(group)
        let total: Double = cols.reduce(0.0) { $0 + width($1) } + gaps.reduce(0.0, +)
        var o = (s0 + e0) / 2 - total / 2
        if abs(s0 - lo) <= 3 { o = lo } else if abs(e0 - hi) <= 3 { o = hi - total }
        o = (o * 10).rounded() / 10
        for (i, col) in cols.enumerated() {
            let w = width(col)
            for c in col { c.out[a] = o + (w - c.new[a]) / 2 }
            o += w + (i < gaps.count ? gaps[i] : 0)
        }
    }

    static func needsRealSize(_ floors: [Floor], unitCm: Double) -> Bool {
        let s = real(unitCm: unitCm)
        return floors.contains { f in f.zones.contains { $0.isRack && (abs(max($0.w, $0.h) - s.L) > 0.05 || abs(min($0.w, $0.h) - s.S) > 0.05) } }
    }

    /// Tous les racks de tous les étages à 1800 × 600 mm (annulable depuis l'édition du plan).
    static func applyRealSize(store: Store, settings: Settings) {
        let s = real(unitCm: settings.unitCm)
        store.checkpoint()
        settings.rackL = s.L; settings.rackS = s.S
        for f in store.floors { for z in rescaled(floor: f, to: s) { store.updateZone(z, floorId: f.id) } }
        Haptics.success()
    }
}
