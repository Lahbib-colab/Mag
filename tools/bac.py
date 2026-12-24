"""Modèle paramétrique du bac gris 400×300 (mm) : STL + maillage embarqué dans l'app iOS.
Repère : x = largeur 300 (face étiquette), y = hauteur, z = profondeur 400."""
import sys, base64, numpy as np, trimesh
from manifold3d import Manifold, CrossSection, JoinType
W, D, T = 300.0, 400.0, 3.0

def rr(w, d, r):
    return CrossSection.square((w - 2*r, d - 2*r), True).offset(r, JoinType.Round, 2.0, 24)
def slab(w, d, r, y0, y1):                      # plaque arrondie entre deux hauteurs
    return rr(w, d, r).extrude(y1 - y0).translate((0, 0, y0))
def box(x0, x1, y0, y1, z0, z1):                # (x, profondeur, hauteur)
    return Manifold.cube((x1-x0, y1-y0, z1-z0)).translate((x0, y0, z0))
def slot(w, h, r, zc, depth, yc):               # prisme arrondi traversant une face
    return rr(w, h, r).extrude(depth).translate((0, 0, -depth/2)).rotate((90, 0, 0)).translate((0, yc, zc))

def crate(H):
    ins = 5.0; bw, bd = W - 2*ins, D - 2*ins     # paroi en retrait du rebord
    k = H / 105.0
    rim = H - 9*max(k, .8)
    rib0 = H - 26*k
    m = slab(bw - 8, bd - 8, 12, 0, 6)                                 # pied d'emboîtement
    m += slab(bw, bd, 14, 4, H - 1)                                    # corps
    m += slab(W - 2, D - 2, 17, 4, 8)                                  # nervure basse
    m += slab(W - 1, D - 1, 17.5, rib0, rib0 + 3)                      # nervure haute
    m += slab(W, D, 18, rim, H)                                        # rebord
    for x in (-116, -78, 78, 116):
        for s in (-1, 1):
            a, b = sorted((s*(bd/2 - 2), s*(D/2 - 1))); m += box(x-1.5, x+1.5, a, b, 5, rim + 1)
    for y in (-157, -68, 68, 157):
        for s in (-1, 1):
            a, b = sorted((s*(bw/2 - 2), s*(W/2 - 1))); m += box(a, b, y-1.5, y+1.5, 5, rim + 1)
    hz, hh = H - 33*k, 23*k                                            # poignée
    for s in (-1, 1):
        m += slot(112, hh + 8, min(11, (hh+8)/2 - .5), hz, 6, s*(D/2 - 4))
        y0, y1 = 8, hz - hh/2 - 2                                      # porte-étiquette
        a, b = sorted((s*(bd/2 - 2), s*(D/2 - 1.5)))
        m += box(-68, 68, a, b, y0, y1)
        a, b = sorted((s*(D/2 - 3), s*(D/2 + 5)))
        m -= box(-64, 64, a, b, y0 + 3, y1 + .01)
    m -= slab(bw - 2*T, bd - 2*T, 11, T + 3, H + 5)                    # intérieur
    for s in (-1, 1):
        m -= slot(104, hh, min(8, hh/2 - .5), hz, 40, s*(D/2 - 4))
    for x in (-95, 95):                                                # encoches du rebord
        for s in (-1, 1):
            m -= box(x-11, x+11, s*(D/2-5)-2, s*(D/2-5)+2, H-4, H+1)
    for y in (-130, 130):
        for s in (-1, 1):
            m -= box(s*(W/2-5)-2, s*(W/2-5)+2, y-11, y+11, H-4, H+1)
    label = (128, y1 - y0 - 3, (y0 + 3 + y1)/2, D/2 - 3)               # largeur, hauteur, centre, profondeur
    return m, label

def far(H):                                      # version légère pour les bacs vus de loin
    sq = lambda w, d, y0, y1: box(-w/2, w/2, -d/2, d/2, y0, y1)
    return sq(W-10, D-10, 0, H) + sq(W, D, H-9, H) - sq(W-16, D-16, 6, H+5)

def tm(m):
    g = m.to_mesh(); return trimesh.Trimesh(g.vert_properties[:, :3], g.tri_verts, process=True)

def pack(t):
    P = t.vertices[:, [0, 2, 1]].copy(); P[:, 2] *= -1                 # z haut -> y haut
    F = t.faces; fn = np.cross(P[F[:,1]]-P[F[:,0]], P[F[:,2]]-P[F[:,0]]); ar = np.linalg.norm(fn, axis=1); fu = fn/np.maximum(ar, 1e-9)[:, None]
    inc = [[] for _ in P]
    for i, f in enumerate(F):
        for v in f: inc[v].append(i)
    vm, V, I = {}, [], []
    for i, f in enumerate(F):                                          # normales lissées sous 35°
        if ar[i] < 1e-6: continue
        for v in f:
            n = sum(fn[j] for j in inc[v] if fu[j] @ fu[i] > .82); n = n/np.linalg.norm(n)
            q = tuple(np.round(P[v]*100).astype(int)) + tuple(np.round(n*32000).astype(int))
            if q not in vm: vm[q] = len(V); V.append(q)
            I.append(vm[q])
    assert len(V) < 65536
    raw = np.array(V, '<i2').tobytes(); idx = np.array(I, '<u2').tobytes()
    print("verts", len(V), "tris", len(I)//3, "ko", (len(raw)+len(idx))//1024)
    return V, I, base64.b64encode(raw).decode(), base64.b64encode(idx).decode()

if __name__ == "__main__":
    out, swift = sys.argv[1], sys.argv[2]
    s, _ = crate(75.0); t = tm(s)
    print("STL étanche:", t.is_watertight, "dims", t.extents, "tris", len(t.faces), "volume utile ~L", (284*384*(75-6))/1e6)
    t.export(out)
    a, label = crate(105.0); t = tm(a); print("app étanche:", t.is_watertight, len(t.faces), label)
    V, I, v64, i64 = pack(t); _, _, fv, fi = pack(tm(far(105.0)))
    open(swift, 'w').write("// Généré par tools/bac.py — ne pas modifier à la main.\nenum CrateData {\n"
      f"    static let width = 300.0, height = 105.0, depth = 400.0\n    static let labelW = {label[0]:.3f}, labelH = {label[1]:.3f}, labelY = {label[2]:.3f}, labelZ = {label[3]:.3f}\n"
      f"    /// Int16 ×6 par sommet : position (1/100 mm) + normale (1/32000).\n    static let vertices = \"{v64}\"\n    /// UInt16 par index.\n    static let indices = \"{i64}\"\n    static let farVertices = \"{fv}\"\n    static let farIndices = \"{fi}\"\n}}\n")
