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
// --- emplacements mémorisés
let json = """
{"floors":[{"id":"r","name":"R","zones":[
 {"id":"F02","type":"rack","levels":[{"id":"A","label":"F02A"},{"id":"B","label":"F02B"}]},
 {"id":"F021","type":"rack","levels":[{"id":"A","label":"F021A"}]},
 {"id":"G01","type":"rack","levels":[{"id":"A","label":"G01A"}]}]}],
 "items":[{"id":1,"designation":"Vis","code":"V1","loc":"F02A","qty":7,"done":false},{"id":2,"designation":"Joint","code":"J","loc":"—","qty":2},{"id":3,"designation":"Range","code":"OK","loc":"G01A","binId":"g"}],
 "bins":[{"id":"g","rackId":"G01","levelId":"A","slot":2,"stack":0,"name":"Mes joints"},{"id":"e","rackId":"G01","levelId":"A","slot":0,"stack":0,"name":"Bac 1"}],"binRacks":["G01"],
 "bank":[{"code":"v1","designation":"Vis","loc":"F02B"},{"code":"M1","designation":"Ecrou","loc":"f02a"},{"code":"J","designation":"Joint","loc":"F02B"},{"code":"N","designation":"","loc":"F021A"},
  {"code":"X","designation":"x","loc":"Z99A"},{"code":"Y","designation":"y","loc":"F02"},{"code":"W","designation":"w","loc":""},{"code":"G9","designation":"g","loc":"G01A"}],"idCounter":4}
"""
var file = try! JSONDecoder().decode(StoreFile.self, from: Data(json.utf8))
var c0 = 0
let (f1, r1) = Memo.arrange(file, newId: { c0 += 1; return "n\(c0)" })
ok("\(r1.placed) \(r1.racks) \(r1.noShelf) \(r1.unknown)", "5 3 1 1", "bilan")
func where_(_ f: StoreFile, _ code: String) -> String {
    let e = Memo.entries(items: f.items, bank: f.bank).first { Memo.key($0.code) == Memo.key(code) }!
    let b = f.bins.first { $0.id == e.binId }
    return "\(e.item == nil ? "memo" : "liste") \(e.loc) " + (b.map { "\($0.rackId)\($0.levelId)\($0.slot)\($0.stack)" } ?? "-")
}
ok(where_(f1, "V1"), "liste F02A F02A10", "l'emplacement de la liste prime"); ok(where_(f1, "M1"), "memo F02A F02A00", "code memorise range")
ok(where_(f1, "J"), "liste F02B F02B00", "article sans emplacement : memoire"); ok(where_(f1, "N"), "memo F021A F021A00", "rack au nom proche")
ok(where_(f1, "G9"), "memo G01A G01A00", "bac vide reutilise"); ok(where_(f1, "OK"), "liste G01A G01A20", "deja range : intact")
ok("\(f1.items.count) \(f1.items[0].qty) \(f1.items[0].done) \(f1.binRacks.sorted())", "3 7.0 false [\"F02\", \"F021\", \"G01\"]", "liste et quantites intactes")
ok("\(Memo.arrange(f1).result.placed)", "0", "relance sans effet")
let back = try! JSONDecoder().decode(StoreFile.self, from: JSONEncoder().encode(f1))
ok(where_(back, "M1") + where_(back, "V1"), where_(f1, "M1") + where_(f1, "V1"), "enregistre puis relu")
file.bank = (1...40).map { BankEntry(code: "C\($0)", designation: "", loc: "F02B") }; file.items = []; file.bins = []
let (f2, r2) = Memo.arrange(file)
let load = Dictionary(grouping: f2.bank, by: { $0.binId }).values.map { $0.count }
ok("\(r2.placed) \(f2.bins.count) \(load.min()!)-\(load.max()!) \(Set(f2.bins.map { "\($0.slot)/\($0.stack)" }).count)", "40 15 2-3 15", "etagere pleine : bacs partages")
ok("\(Memo.arrange(f2).result.placed)", "0", "rien en double")
ok("\(Memo.pending(file, rackId: "G01").result.placed)", "0", "limite a un rack")
// --- mise a jour automatique des racks
func sf(_ zones: [Zone], _ locs: [String], w: Double = 200, h: Double = 200) -> StoreFile {
    var f = StoreFile(items: [], floors: [Floor(id: "r", name: "R", zones: zones, width: w, height: h)], activeFloorId: "r", idCounter: 1)
    f.bank = locs.enumerated().map { BankEntry(code: "K\($0.offset)", designation: "", loc: $0.element) }
    return f
}
let room = Zone(id: "_p", type: "room", x: 0, y: 0, w: 200, h: 200)
func rk(_ id: String, _ x: Double, _ y: Double) -> Zone { Zone(id: id, x: x, y: y, w: 6, h: 18) }
let loc = RackLocator([rk("F01", 0, 0), rk("F1", 0, 0), rk("G02", 0, 0)])
func hit(_ s: String) -> String { loc.find(s).map { $0.rack.id + "/" + ($0.level?.id ?? "-") } ?? "nil" }
ok(hit("f01c"), "F01/C", "emplacement exact"); ok(hit("G2B"), "G02/B", "G2B = G02B"); ok(hit("F10A"), "nil", "F10 n'est pas F1"); ok(hit("G02"), "G02/-", "sans etagere"); ok(hit("Etabli"), "nil", "texte libre")
let plan = sf([room, rk("F01", 50, 20), rk("F02", 50, 38), Zone(id: "T", type: "table", x: 48, y: 74, w: 10, h: 8)], ["F03A", "F03C", "F04B", "F02G", "F2A", "H1D", "Etabli", ""])
ok(Memo.missing(plan).map { $0.id + ($0.isNew ? "" : "+") + $0.shelves.joined() }.joined(separator: " "), "F02+G F03AC F04B H01D", "racks et etageres manquants")
let made = Memo.createMissing(plan, unitCm: 10), zs = made.floors[0].zones.filter { $0.isRack }
func at(_ id: String) -> String { zs.first { $0.id == id }.map { "\(Int($0.x)),\(Int($0.y))" } ?? "absent" }
ok(at("F03"), "50,56", "F03 au bout de la rangee"); ok(at("F04"), "50,2", "F04 de l'autre cote de l'obstacle")
ok(zs.first { $0.id == "F02" }!.levels.map { $0.label }.last!, "F02G", "etagere ajoutee"); ok("\(Memo.missing(made).count)", "0", "plus rien ne manque")
let rects = made.floors[0].zones.filter { $0.type != "room" }.map(Memo.foot)
var over = 0; for i in rects.indices { for j in rects.indices where j > i && rects[i].insetBy(dx: 0.3, dy: 0.3).intersects(rects[j]) { over += 1 } }
ok("\(over) \(rects.allSatisfy { CGRect(x: 0, y: 0, width: 200, height: 200).contains($0) })", "0 true", "aucun chevauchement, dans la piece")
let (full2, rr) = Memo.arrange(made, auto: true)
ok("\(rr.placed) \(rr.unknown)", "6 1", "tous les emplacements connus ranges"); ok(where_(full2, "K4").hasPrefix("memo F02A") ? "oui" : where_(full2, "K4"), "oui", "F2A devient F02A")
var out = full2; let ki = out.bank.firstIndex { $0.code == "K0" }!; out.bank[ki].binId = ""
ok("\(Memo.arrange(out, auto: true).result.placed) \(Memo.arrange(out).result.placed)", "0 1", "sorti a la main : respecte")
let tiny = Memo.createMissing(sf([Zone(id: "_p", type: "room", x: 0, y: 0, w: 30, h: 30)], (1...6).map { "A0\($0)B" }, w: 30, h: 30), unitCm: 10).floors[0].zones.filter { $0.isRack }.map(Memo.foot)
var ov2 = 0; for i in tiny.indices { for j in tiny.indices where j > i && tiny[i].insetBy(dx: 0.3, dy: 0.3).intersects(tiny[j]) { ov2 += 1 } }
ok("\(tiny.count) \(ov2)", "6 0", "piece trop petite : a cote, sans chevauchement")
// Palettes, cartons et étagères démontées
func mk_(_ id: String, _ l: String, _ s: Int, _ k: String? = nil) -> Bin { Bin(id: id, rackId: "R", levelId: l, slot: s, stack: 0, name: id, kind: k) }
let pal = [mk_("p", "A", 0, "pallet"), mk_("x", "B", 1), mk_("c", "B", 2, "carton")]
func pos(_ a: [Bin], _ id: String) -> String { a.first { $0.id == id }.map { "\($0.levelId)\($0.slot)\($0.stack)" } ?? "-" }
ok(pos(BinMove.move(pal, id: "x", levelId: "A", slot: 3, stack: 0), "x"), "B10", "rien a cote d'une palette")
ok(pos(BinMove.move(pal, id: "p", levelId: "B", slot: 0, stack: 0), "p"), "A00", "palette refusee sur un niveau occupe")
ok(pos(BinMove.move(pal, id: "p", levelId: "C", slot: 4, stack: 2), "p"), "C00", "palette sur un niveau vide")
ok(pos(BinMove.move(pal, id: "x", levelId: "B", slot: 2, stack: 1), "x"), "B21", "bac sur un carton")
let two = [mk_("p", "A", 0, "pallet"), mk_("q", "A", 1, "pallet"), mk_("r", "C", 0, "pallet"), mk_("x", "B", 1)]
func rowA(_ a: [Bin]) -> String { a.filter { $0.levelId == "A" }.sorted { $0.slot < $1.slot }.map { $0.id }.joined() }
ok(rowA(BinMove.move(two, id: "p", levelId: "A", slot: 1, stack: 0)), "qp", "palettes interverties")
let three = BinMove.move(two, id: "r", levelId: "A", slot: 1, stack: 0)
ok(rowA(three), "prq", "palette inseree entre deux")
ok(rowA(BinMove.move(three + [mk_("s", "D", 0, "pallet")], id: "s", levelId: "A", slot: 0, stack: 0)), "prq", "trois palettes au plus")
ok(pos(BinMove.move(three, id: "p", levelId: "C", slot: 0, stack: 0), "r"), "A00", "les palettes restantes se resserrent")
ok(rowA(BinMove.move(two, id: "x", levelId: "A", slot: 4, stack: 0)), "pq", "pas de bac entre les palettes")
var pf = sf([room, rk("F01", 50, 20)], ["F01A", "F01A", "F01B"])
pf.bins = [Bin(id: "P", rackId: "F01", levelId: "A", slot: 0, stack: 0, name: "Palette", kind: "pallet")]
pf.floors[0].zones[1].levels[0].open = true; pf.floors[0].zones[1].levels[1].open = true
let pr = Memo.arrange(pf, auto: true).file
ok("\(pr.bank.filter { $0.binId == "P" }.count) \(pr.bins.count)", "2 2", "articles du niveau ranges sur la palette")
ok("\(pr.floors[0].zones[1].levels[0].open) \(pr.floors[0].zones[1].levels[1].open)", "true false", "etagere remise si un article la designe")
let rt = try! JSONDecoder().decode(Level.self, from: JSONEncoder().encode(Level(id: "A", label: "F01A", open: true)))
ok("\(rt.open)", "true", "etagere demontee sauvegardee")
// Armoires, chariots et palettes : mêmes emplacements que les racks
func st_(_ id: String, _ t: String, _ x: Double) -> Zone { Zone(id: id, type: t, x: x, y: 150, w: 12, h: 8) }
let sp = sf([room, rk("F01", 50, 20), st_("ARM1", "opencabinet", 10), st_("CHA1", "cart", 30), st_("PAL1", "pallet", 60), st_("CHB1", "bincart", 80)], ["ARM1C", "CHA1", "PAL1A", "PAL1A", "CHB1B", "CHA1D", "F01A"])
let spd = try! JSONDecoder().decode(StoreFile.self, from: JSONEncoder().encode(sp))
ok(spd.floors[0].zones.dropFirst().map { "\($0.levels.count)" }.joined(), "55113", "niveaux par defaut")
let sr = Memo.arrange(spd, auto: true)
ok("\(sr.result.placed) \(sr.result.noShelf)", "6 1", "articles ranges partout, etage inconnu ignore")
func inz(_ f: StoreFile, _ z: String) -> String { f.bins.filter { $0.rackId == z }.sorted { $0.slot < $1.slot }.map { "\($0.levelId)\($0.slot)\($0.kind ?? "bac")" }.joined(separator: " ") }
ok(inz(sr.file, "ARM1"), "C0bac", "bac dans l'armoire"); ok(inz(sr.file, "PAL1"), "A0carton A1carton", "cartons sur la palette"); ok(inz(sr.file, "CHA1"), "A0carton", "carton sur le chariot")
ok(Memo.missing(spd).map { $0.id }.joined(), "", "pas d'etage ajoute a un chariot")
let rn = Memo.rename(sr.file, from: "ARM1", to: "J07")
ok("\(rn.bank.filter { $0.loc == "J07C" }.count) \(inz(rn, "J07")) \(rn.floors[0].zones.first { $0.id == "J07" }?.levels.last?.label ?? "-") \(rn.binRacks.contains("J07"))", "1 C0bac J07E true", "renommer : articles, bacs et etageres suivent")
ok("\(rn.bank.filter { $0.loc.hasPrefix("PAL1") }.count) \(Memo.arrange(rn, auto: true).result.placed)", "2 0", "les autres emplacements ne bougent pas")
exit(bad == 0 ? 0 : 1)
