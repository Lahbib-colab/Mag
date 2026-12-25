import Foundation
import CoreGraphics
func b(_ id: String, _ l: String, _ s: Int, _ t: Int = 0, _ r: String = "F02") -> Bin { Bin(id: id, rackId: r, levelId: l, slot: s, stack: t, name: id) }
func show(_ a: [Bin], _ r: String = "F02") -> String { a.filter { $0.rackId == r }.map { "\($0.id)\($0.levelId)\($0.slot)\($0.stack)" }.sorted().joined(separator: " ") }
var bad = 0
func ok(_ g: String, _ e: String, _ n: String) { print(g == e ? "OK " : "ECHEC", n, g == e ? "" : "\(g) attendu \(e)"); if g != e { bad += 1 } }
let base = [b("x", "A", 1), b("y", "C", 0), b("z", "A", 1, 0, "G01")]
ok(show(BinMove.move(base, id: "x", levelId: "B", slot: 0, stack: 0)), "xB00 yC00", "vers une autre etagere")
ok(show(BinMove.move(base, id: "x", levelId: "B", slot: 3, stack: 2)), "xB30 yC00", "ne flotte pas")
ok(show(BinMove.move(base, id: "x", levelId: "C", slot: 0, stack: 1)), "xC01 yC00", "superpose")
ok(show(BinMove.move(base, id: "x", levelId: "C", slot: 0, stack: 0)), "xC00 yC10", "insere et decale")
let row = [b("a", "A", 0), b("b", "A", 1), b("c", "A", 2)]
ok(show(BinMove.move(row, id: "a", levelId: "A", slot: 2, stack: 0)), "aA20 bA00 cA10", "reordonne vers la droite")
ok(show(BinMove.move(row, id: "c", levelId: "A", slot: 0, stack: 0)), "aA10 bA20 cA00", "reordonne vers la gauche")
let full = (0..<5).map { b("p\($0)", "A", $0) } + [b("q", "B", 2)]
ok(show(BinMove.move(full, id: "q", levelId: "A", slot: 4, stack: 0)), "p0A00 p1A10 p2A20 p3A30 p4B20 qA40", "rangee pleine : echange")
ok(show(BinMove.move(row + [b("d", "A", 0, 1)], id: "a", levelId: "B", slot: 0, stack: 0)), "aB00 bA10 cA20 dA00", "le bac du dessus descend")
ok(show(BinMove.move(base, id: "x", levelId: "B", slot: 0, stack: 0), "G01"), "zA10", "autre rack intact")
let pile = [b("a", "A", 0), b("b", "A", 0, 1)]
ok(show(BinMove.move(pile, id: "b", levelId: "A", slot: 0, stack: 0)), "aA01 bA00", "descendre dans la pile")
ok(show(BinMove.move(pile, id: "a", levelId: "A", slot: 0, stack: 1)), "aA01 bA00", "monter dans la pile")
// grille 344 pt : cases de 64,8 pt, écart 5
func c(_ x: CGFloat, _ y: CGFloat, _ r: Int) -> String { let q = BinMove.cell(at: CGPoint(x: x, y: y), width: 344, rows: r, cellH: 62, gap: 5); return "\(q.slot)/\(q.stack)" }
ok(c(30, 30, 2), "0/1", "case haut gauche"); ok(c(30, 100, 2), "0/0", "case bas gauche"); ok(c(67, 30, 1), "0/0", "ecart, cote gauche")
ok(c(69, 30, 1), "1/0", "ecart, cote droit"); ok(c(340, 500, 2), "4/0", "barre orange"); ok(c(-9, -40, 2), "0/1", "titre")
exit(bad == 0 ? 0 : 1)
