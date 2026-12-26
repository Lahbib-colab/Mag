import Foundation
import CoreGraphics
import simd
var bad = 0
func ok(_ c: Bool, _ n: String) { print(c ? "OK " : "ECHEC", n); if !c { bad += 1 } }
func near(_ a: SIMD2<Float>, _ b: SIMD2<Float>, _ e: Float = 0.002) -> Bool { simd_distance(a, b) < e }
typealias M = ARPlanMath
let truth = M.Pose(theta: 0.7, t: SIMD2(3, -2), scale: 0.1)
let p = CGPoint(x: 42, y: 17), back = truth.toPlan(truth.toAR(p))
ok(hypot(back.x - p.x, back.y - p.y) < 0.01, "aller-retour plan / AR")
let v = truth.matrix(floorY: -1.4) * SIMD4<Float>(42, 0, 17, 1)
ok(near(SIMD2(v.x, v.z), truth.toAR(p)) && abs(v.y + 1.4) < 0.001, "matrice SceneKit identique au calcul")
// Départ : point + direction
let d = SIMD2<Float>(0, 1)
let s = M.pose(plan: p, planDir: d, ar: truth.toAR(p), arDir: truth.toAR(CGPoint(x: 42, y: 27)) - truth.toAR(p), scale: 0.1)
ok(abs(M.wrap(s.theta - truth.theta)) < 0.001 && near(s.t, truth.t), "recalage au depart")
// Rack 1800 x 600 vu de l'allee du bas : gauche/droite de l'utilisateur
let f = M.face(x: 100, y: 50, w: 18, h: 6, rot: 0, toward: CGPoint(x: 109, y: 90))
ok(abs(f.leftFoot.x - 100) < 0.01 && abs(f.leftFoot.y - 56) < 0.01 && abs(f.rightFoot.x - 118) < 0.01, "pieds du rack, allee du bas")
let g = M.face(x: 100, y: 50, w: 18, h: 6, rot: 0, toward: CGPoint(x: 109, y: 0))
ok(abs(g.leftFoot.x - 118) < 0.01 && abs(g.leftFoot.y - 50) < 0.01, "pieds inverses, allee du haut")
let r = M.face(x: 100, y: 50, w: 18, h: 6, rot: 90, toward: CGPoint(x: 0, y: 53))
ok(abs(r.front.x - 106) < 0.01 && abs(r.leftFoot.y - 44) < 0.01, "rack pivote de 90 degres")
let two = M.pose(planA: f.leftFoot, planB: f.rightFoot, arA: truth.toAR(f.leftFoot), arB: truth.toAR(f.rightFoot), scale: 0.1)
ok(abs(M.wrap(two.pose.theta - truth.theta)) < 0.001 && near(two.pose.t, truth.t) && abs(two.measured - 1.8) < 0.01 && abs(two.expected - 1.8) < 0.01, "recalage sur deux pieds")
// Tracé en U : l'avancement ne saute pas dans l'allee voisine
let t = M.Track([CGPoint(x: 0, y: 0), CGPoint(x: 0, y: 100), CGPoint(x: 20, y: 100), CGPoint(x: 20, y: 0)])
ok(abs(t.total - 220) < 0.01 && abs(t.point(at: 110).x - 10) < 0.01, "longueur et point du trace")
ok(abs(t.project(CGPoint(x: 11, y: 40), near: 38).along - 40) < 0.01, "reste dans son allee")
ok(abs(t.project(CGPoint(x: 21, y: 40), near: nil).along - 180) < 0.01, "premiere position libre")
exit(bad == 0 ? 0 : 1)
