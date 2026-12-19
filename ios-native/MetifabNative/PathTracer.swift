import SwiftUI
import SceneKit
import Metal
import simd

// MARK: - Rendu photo par lancer de rayons (Metal ray tracing, path tracing progressif)

struct PTMaterial {
    var albedo: SIMD4<Float>      // rgb linéaire, a = 1
    var emission: SIMD4<Float>
    var mr: SIMD4<Float>          // x métal, y rugosité, z opacité
}

struct PTParams {
    var camPos = SIMD4<Float>(0, 0, 0, 0), camRight = SIMD4<Float>(0, 0, 0, 0), camUp = SIMD4<Float>(0, 0, 0, 0), camFwd = SIMD4<Float>(0, 0, 0, 0)
    var sunDir = SIMD4<Float>(0, 1, 0, 0), sunColor = SIMD4<Float>(0, 0, 0, 0), skyTop = SIMD4<Float>(0, 0, 0, 0), skyBottom = SIMD4<Float>(0, 0, 0, 0)
    var tanHalf: Float = 0.4, aspect: Float = 1, orthoScale: Float = 1, sunCosMax: Float = 0.999
    var width: UInt32 = 0, height: UInt32 = 0, frame: UInt32 = 0, ortho: UInt32 = 0
    var tris: UInt32 = 0, pad0: UInt32 = 0, pad1: UInt32 = 0, pad2: UInt32 = 0
}

/// Géométrie + caméra + éclairage extraits de la scène SceneKit (photographie de l'état courant).
struct PTCapture: Identifiable {
    let id = UUID()
    var positions: [Float] = []          // x,y,z par sommet
    var indices: [UInt32] = []
    var triMaterial: [UInt32] = []
    var materials: [PTMaterial] = []
    var params = PTParams()
    var width = 0, height = 0
}

enum PTExtract {
    private static func rgba(_ c: Any?) -> SIMD4<Float>? {
        if let u = c as? UIColor {
            var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
            u.getRed(&r, green: &g, blue: &b, alpha: &a)
            return SIMD4<Float>(Float(r), Float(g), Float(b), Float(a))
        }
        if let img = c as? UIImage, let cg = img.cgImage {
            var px = [UInt8](repeating: 0, count: 4)
            let cs = CGColorSpaceCreateDeviceRGB()
            let ok: Bool = px.withUnsafeMutableBytes { raw in
                guard let ctx = CGContext(data: raw.baseAddress, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4, space: cs,
                                          bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return false }
                ctx.interpolationQuality = .medium
                ctx.draw(cg, in: CGRect(x: 0, y: 0, width: 1, height: 1))
                return true
            }
            if ok { return SIMD4<Float>(Float(px[0]) / 255, Float(px[1]) / 255, Float(px[2]) / 255, 1) }
        }
        return nil
    }

    private static func num(_ c: Any?, _ def: Float) -> Float {
        if let n = c as? NSNumber { return n.floatValue }
        if let d = c as? Double { return Float(d) }
        if let f = c as? CGFloat { return Float(f) }
        return def
    }

    private static func lin(_ x: Float) -> Float { pow(max(0, min(1, x)), 2.2) }

    private static func material(_ m: SCNMaterial) -> PTMaterial {
        let d = rgba(m.diffuse.contents) ?? SIMD4<Float>(0.6, 0.6, 0.6, 1)
        let alpha = d.w * Float(m.transparency)
        var e = SIMD4<Float>(0, 0, 0, 0)
        if let ec = rgba(m.emission.contents) {
            let k = Float(m.emission.intensity) * 3
            e = SIMD4<Float>(lin(ec.x) * k, lin(ec.y) * k, lin(ec.z) * k, 0)
        }
        let metal = num(m.metalness.contents, 0), rough = num(m.roughness.contents, 0.6)
        return PTMaterial(albedo: SIMD4<Float>(lin(d.x), lin(d.y), lin(d.z), 1), emission: e,
                          mr: SIMD4<Float>(min(1, max(0, metal)), min(1, max(0.02, rough)), alpha, 0))
    }

    /// Photographie la scène : triangles en coordonnées monde, matériaux, caméra, soleil.
    static func capture(view v: SCNView, ambiance: Int) -> PTCapture? {
        guard let sc = v.scene, let pov = v.pointOfView, let cam = pov.camera else { return nil }
        var cap = PTCapture()
        var matIndex: [ObjectIdentifier: UInt32] = [:]
        let fallback = PTMaterial(albedo: SIMD4<Float>(0.5, 0.5, 0.5, 1), emission: .zero, mr: SIMD4<Float>(0, 0.7, 1, 0))

        func register(_ m: SCNMaterial?) -> UInt32 {
            guard let m = m else {
                cap.materials.append(fallback); return UInt32(cap.materials.count - 1)
            }
            if let i = matIndex[ObjectIdentifier(m)] { return i }
            cap.materials.append(material(m))
            let i = UInt32(cap.materials.count - 1)
            matIndex[ObjectIdentifier(m)] = i
            return i
        }

        func visit(_ n: SCNNode) {
            if n.isHidden || n.opacity < 0.01 || n.name == "selbox" { return }
            if let g = n.geometry, !(g is SCNText),
               !((g is SCNPlane) && !(n.constraints ?? []).isEmpty),
               let vs = g.sources(for: .vertex).first, vs.bytesPerComponent == 4, vs.componentsPerVector >= 3 {
                let w = n.simdWorldTransform
                let base = UInt32(cap.positions.count / 3)
                let stride = vs.dataStride, off = vs.dataOffset, count = vs.vectorCount
                vs.data.withUnsafeBytes { (raw: UnsafeRawBufferPointer) in
                    for i in 0..<count {
                        let o = off + i * stride
                        let x = raw.loadUnaligned(fromByteOffset: o, as: Float.self)
                        let y = raw.loadUnaligned(fromByteOffset: o + 4, as: Float.self)
                        let z = raw.loadUnaligned(fromByteOffset: o + 8, as: Float.self)
                        let p = w * SIMD4<Float>(x, y, z, 1)
                        cap.positions.append(p.x); cap.positions.append(p.y); cap.positions.append(p.z)
                    }
                }
                for (ei, el) in g.elements.enumerated() {
                    let mats = g.materials
                    let mi = register(mats.isEmpty ? nil : mats[ei % mats.count])
                    let bpi = el.bytesPerIndex
                    let prim = el.primitiveCount
                    el.data.withUnsafeBytes { (raw: UnsafeRawBufferPointer) in
                        func at(_ k: Int) -> UInt32 {
                            if bpi == 2 { return UInt32(raw.loadUnaligned(fromByteOffset: k * 2, as: UInt16.self)) }
                            if bpi == 4 { return raw.loadUnaligned(fromByteOffset: k * 4, as: UInt32.self) }
                            return UInt32(raw.loadUnaligned(fromByteOffset: k, as: UInt8.self))
                        }
                        switch el.primitiveType {
                        case .triangles:
                            for t in 0..<prim {
                                cap.indices.append(base + at(t * 3)); cap.indices.append(base + at(t * 3 + 1)); cap.indices.append(base + at(t * 3 + 2))
                                cap.triMaterial.append(mi)
                            }
                        case .triangleStrip:
                            if prim > 0 {
                                for t in 0..<prim {
                                    cap.indices.append(base + at(t)); cap.indices.append(base + at(t + 1)); cap.indices.append(base + at(t + 2))
                                    cap.triMaterial.append(mi)
                                }
                            }
                        default: break
                        }
                    }
                }
            }
            for c in n.childNodes { visit(c) }
        }
        visit(sc.rootNode)
        guard !cap.indices.isEmpty else { return nil }

        // Caméra
        let m = pov.simdWorldTransform
        let ar = Float(max(0.2, v.bounds.width / max(1, v.bounds.height)))
        let longSide: Float = 1100
        let wpx = ar >= 1 ? longSide : (longSide * ar).rounded()
        let hpx = ar >= 1 ? (longSide / ar).rounded() : longSide
        cap.width = Int(wpx); cap.height = Int(hpx)
        var p = PTParams()
        p.camPos = SIMD4<Float>(m.columns.3.x, m.columns.3.y, m.columns.3.z, 0)
        p.camRight = SIMD4<Float>(simd_normalize(SIMD3<Float>(m.columns.0.x, m.columns.0.y, m.columns.0.z)), 0)
        p.camUp = SIMD4<Float>(simd_normalize(SIMD3<Float>(m.columns.1.x, m.columns.1.y, m.columns.1.z)), 0)
        p.camFwd = SIMD4<Float>(-simd_normalize(SIMD3<Float>(m.columns.2.x, m.columns.2.y, m.columns.2.z)), 0)
        var tanHalf = Float(tan(cam.fieldOfView * .pi / 360))
        if cam.projectionDirection == .horizontal { tanHalf /= ar }
        p.tanHalf = tanHalf; p.aspect = ar
        p.ortho = cam.usesOrthographicProjection ? 1 : 0
        p.orthoScale = Float(cam.orthographicScale)
        p.width = UInt32(cap.width); p.height = UInt32(cap.height)
        p.tris = UInt32(cap.triMaterial.count)

        // Soleil + ciel selon l'ambiance
        var toSun = SIMD3<Float>(0.4, 0.8, 0.45)
        if let sun = sc.rootNode.childNodes(passingTest: { n, _ in n.light?.type == .directional }).first {
            let f = sun.simdWorldFront
            toSun = -simd_normalize(SIMD3<Float>(f.x, f.y, f.z))
        }
        p.sunDir = SIMD4<Float>(simd_normalize(toSun), 0)
        p.sunCosMax = cos(0.045)
        switch ambiance {
        case 1:
            p.sunColor = SIMD4<Float>(1.0, 0.93, 0.80, 0) * 3.6
            p.skyTop = SIMD4<Float>(0.22, 0.42, 0.95, 0); p.skyBottom = SIMD4<Float>(0.85, 0.92, 1.0, 0)
        case 2:
            p.sunColor = SIMD4<Float>(0.45, 0.55, 1.0, 0) * 0.18
            p.skyTop = SIMD4<Float>(0.004, 0.008, 0.03, 0); p.skyBottom = SIMD4<Float>(0.03, 0.04, 0.08, 0)
        default:
            p.sunColor = SIMD4<Float>(1.0, 0.95, 0.86, 0) * 2.6
            p.skyTop = SIMD4<Float>(0.28, 0.38, 0.58, 0); p.skyBottom = SIMD4<Float>(0.70, 0.76, 0.88, 0)
        }
        cap.params = p
        return cap
    }
}

// MARK: - Moteur Metal

enum PTError: LocalizedError {
    case unsupported, noScene, shader(String), gpu(String)
    var errorDescription: String? {
        switch self {
        case .unsupported: return "Cet appareil ne gère pas le lancer de rayons Metal."
        case .noScene: return "Scène vide : rien à rendre."
        case .shader(let s): return "Compilation du shader Metal : " + s
        case .gpu(let s): return "Erreur GPU : " + s
        }
    }
}

final class PathTracer {
    private let device: MTLDevice
    private let queue: MTLCommandQueue
    private let pipeline: MTLComputePipelineState
    private let accel: MTLAccelerationStructure
    private let posBuf: MTLBuffer, idxBuf: MTLBuffer, triMatBuf: MTLBuffer, matBuf: MTLBuffer
    private let accumBuf: MTLBuffer, outBuf: MTLBuffer
    private var params: PTParams
    let width: Int, height: Int

    init(_ cap: PTCapture) throws {
        guard let dev = MTLCreateSystemDefaultDevice(), dev.supportsRaytracing else { throw PTError.unsupported }
        guard !cap.indices.isEmpty, let q = dev.makeCommandQueue() else { throw PTError.noScene }
        device = dev; queue = q
        width = cap.width; height = cap.height
        params = cap.params

        let opts = MTLCompileOptions()
        opts.languageVersion = .version3_0
        let lib: MTLLibrary
        do { lib = try dev.makeLibrary(source: PathTracer.shader, options: opts) } catch { throw PTError.shader("\(error)") }
        guard let fn = lib.makeFunction(name: "trace") else { throw PTError.shader("fonction introuvable") }
        do { pipeline = try dev.makeComputePipelineState(function: fn) } catch { throw PTError.shader("\(error)") }

        func buf<T>(_ a: [T]) throws -> MTLBuffer {
            guard let b = a.withUnsafeBytes({ dev.makeBuffer(bytes: $0.baseAddress!, length: $0.count, options: .storageModeShared) }) else { throw PTError.gpu("mémoire insuffisante") }
            return b
        }
        posBuf = try buf(cap.positions); idxBuf = try buf(cap.indices); triMatBuf = try buf(cap.triMaterial); matBuf = try buf(cap.materials)
        guard let ab = dev.makeBuffer(length: width * height * 16, options: .storageModePrivate),
              let ob = dev.makeBuffer(length: width * height * 4, options: .storageModeShared) else { throw PTError.gpu("mémoire insuffisante") }
        accumBuf = ab; outBuf = ob

        // Structure d'accélération (BVH) construite par le GPU
        let geo = MTLAccelerationStructureTriangleGeometryDescriptor()
        geo.vertexBuffer = posBuf; geo.vertexStride = 12; geo.vertexFormat = .float3
        geo.indexBuffer = idxBuf; geo.indexType = .uint32
        geo.triangleCount = cap.indices.count / 3
        geo.opaque = true
        let desc = MTLPrimitiveAccelerationStructureDescriptor()
        desc.geometryDescriptors = [geo]
        let sizes = dev.accelerationStructureSizes(descriptor: desc)
        guard let a = dev.makeAccelerationStructure(size: sizes.accelerationStructureSize),
              let scratch = dev.makeBuffer(length: max(16, sizes.buildScratchBufferSize), options: .storageModePrivate),
              let cb = q.makeCommandBuffer(), let enc = cb.makeAccelerationStructureCommandEncoder() else { throw PTError.gpu("structure d'accélération") }
        enc.build(accelerationStructure: a, descriptor: desc, scratchBuffer: scratch, scratchBufferOffset: 0)
        enc.endEncoding()
        cb.commit(); cb.waitUntilCompleted()
        if let e = cb.error { throw PTError.gpu("\(e.localizedDescription)") }
        accel = a
    }

    /// Calcule `count` passages supplémentaires (1 échantillon par pixel chacun) à partir du passage `start`.
    func render(from start: Int, count: Int) throws {
        for i in 0..<count {
            guard let cb = queue.makeCommandBuffer(), let enc = cb.makeComputeCommandEncoder() else { throw PTError.gpu("commande") }
            params.frame = UInt32(start + i)
            enc.setComputePipelineState(pipeline)
            enc.setBytes(&params, length: MemoryLayout<PTParams>.stride, index: 0)
            enc.setAccelerationStructure(accel, bufferIndex: 1)
            enc.setBuffer(posBuf, offset: 0, index: 2); enc.setBuffer(idxBuf, offset: 0, index: 3)
            enc.setBuffer(triMatBuf, offset: 0, index: 4); enc.setBuffer(matBuf, offset: 0, index: 5)
            enc.setBuffer(accumBuf, offset: 0, index: 6); enc.setBuffer(outBuf, offset: 0, index: 7)
            enc.useResource(accel, usage: .read)
            enc.dispatchThreads(MTLSize(width: width, height: height, depth: 1), threadsPerThreadgroup: MTLSize(width: 8, height: 8, depth: 1))
            enc.endEncoding()
            cb.commit(); cb.waitUntilCompleted()
            if let e = cb.error { throw PTError.gpu(e.localizedDescription) }
        }
    }

    func image() -> UIImage? {
        let data = Data(bytes: outBuf.contents(), count: width * height * 4)
        guard let prov = CGDataProvider(data: data as CFData),
              let cg = CGImage(width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: width * 4,
                               space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.noneSkipLast.rawValue),
                               provider: prov, decode: nil, shouldInterpolate: true, intent: .defaultIntent) else { return nil }
        return UIImage(cgImage: cg)
    }

    static let shader = """
    #include <metal_stdlib>
    #include <metal_raytracing>
    using namespace metal;
    using namespace metal::raytracing;

    struct Params {
        float4 camPos; float4 camRight; float4 camUp; float4 camFwd;
        float4 sunDir; float4 sunColor; float4 skyTop; float4 skyBottom;
        float tanHalf; float aspect; float orthoScale; float sunCosMax;
        uint width; uint height; uint frame; uint ortho;
        uint tris; uint pad0; uint pad1; uint pad2;
    };
    struct Mat { float4 albedo; float4 emission; float4 mr; };

    inline uint pcg(uint v) {
        uint s = v * 747796405u + 2891336453u;
        uint w = ((s >> ((s >> 28u) + 4u)) ^ s) * 277803737u;
        return (w >> 22u) ^ w;
    }
    inline float rnd(thread uint &st) { st = pcg(st); return float(st) * 2.3283064e-10f; }
    inline void basis(float3 n, thread float3 &t, thread float3 &b) {
        float3 a = (fabs(n.x) > 0.9f) ? float3(0.0f, 1.0f, 0.0f) : float3(1.0f, 0.0f, 0.0f);
        t = normalize(cross(a, n));
        b = cross(n, t);
    }
    inline float3 cosDir(float3 n, thread uint &st) {
        float r1 = rnd(st);
        float r2 = rnd(st);
        float phi = 6.2831853f * r1;
        float r = sqrt(r2);
        float3 t; float3 b;
        basis(n, t, b);
        return normalize(t * (r * cos(phi)) + b * (r * sin(phi)) + n * sqrt(max(0.0f, 1.0f - r2)));
    }
    inline float3 skyColor(float3 d, constant Params &P) {
        float t = clamp(d.y, 0.0f, 1.0f);
        float3 c = mix(P.skyBottom.xyz, P.skyTop.xyz, sqrt(t));
        if (d.y < 0.0f) { c = P.skyBottom.xyz * 0.5f; }
        return c;
    }

    kernel void trace(constant Params &P [[buffer(0)]],
                      primitive_acceleration_structure accel [[buffer(1)]],
                      device const packed_float3 *pos [[buffer(2)]],
                      device const uint *idx [[buffer(3)]],
                      device const uint *triMat [[buffer(4)]],
                      device const Mat *mats [[buffer(5)]],
                      device float4 *accum [[buffer(6)]],
                      device uchar4 *outImg [[buffer(7)]],
                      uint2 gid [[thread_position_in_grid]])
    {
        if (gid.x >= P.width || gid.y >= P.height) { return; }
        uint pix = gid.y * P.width + gid.x;
        uint st = pcg(pix * 9781u + P.frame * 6271u + 1u);

        float2 uv = (float2(gid) + float2(rnd(st), rnd(st))) / float2(float(P.width), float(P.height));
        float2 ndc = float2(uv.x * 2.0f - 1.0f, 1.0f - uv.y * 2.0f);
        float3 org;
        float3 dir;
        if (P.ortho != 0u) {
            org = P.camPos.xyz + P.camRight.xyz * (ndc.x * P.aspect * P.orthoScale) + P.camUp.xyz * (ndc.y * P.orthoScale);
            dir = P.camFwd.xyz;
        } else {
            org = P.camPos.xyz;
            dir = normalize(P.camFwd.xyz + P.camRight.xyz * (ndc.x * P.aspect * P.tanHalf) + P.camUp.xyz * (ndc.y * P.tanHalf));
        }

        intersector<triangle_data> inter;
        intersector<triangle_data> shadowInter;
        shadowInter.accept_any_intersection(true);

        float3 thr = float3(1.0f);
        float3 L = float3(0.0f);
        for (uint b = 0u; b < 8u; b++) {
            ray r(org, dir, 0.002f, 1.0e6f);
            intersection_result<triangle_data> hit = inter.intersect(r, accel);
            if (hit.type == intersection_type::none) {
                L += thr * skyColor(dir, P);
                break;
            }
            uint tri = hit.primitive_id;
            float3 p0 = float3(pos[idx[tri * 3u]]);
            float3 p1 = float3(pos[idx[tri * 3u + 1u]]);
            float3 p2 = float3(pos[idx[tri * 3u + 2u]]);
            float3 cr = cross(p1 - p0, p2 - p0);
            float len = length(cr);
            float3 hp = org + dir * hit.distance;
            if (len < 1.0e-9f) { org = hp + dir * 0.01f; continue; }
            float3 n = cr / len;
            if (dot(n, dir) > 0.0f) { n = -n; }

            Mat m = mats[triMat[tri]];
            float3 albedo = m.albedo.xyz;
            L += thr * m.emission.xyz;

            if (m.mr.z < 0.9f) {
                float cs = clamp(dot(-dir, n), 0.0f, 1.0f);
                float F = 0.04f + 0.96f * pow(1.0f - cs, 5.0f);
                if (rnd(st) < F) { dir = reflect(dir, n); org = hp + n * 0.01f; }
                else { thr *= mix(float3(1.0f), albedo, 0.5f); org = hp + dir * 0.01f; }
                continue;
            }

            if (rnd(st) < m.mr.x) {
                float3 rd = reflect(dir, n);
                float3 nd = normalize(mix(rd, cosDir(n, st), m.mr.y * m.mr.y));
                if (dot(nd, n) <= 0.0f) { nd = rd; }
                dir = nd;
                thr *= albedo;
                org = hp + n * 0.01f;
            } else {
                float3 sd = P.sunDir.xyz;
                float3 t; float3 bb;
                basis(sd, t, bb);
                float cosT = mix(1.0f, P.sunCosMax, rnd(st));
                float sinT = sqrt(max(0.0f, 1.0f - cosT * cosT));
                float phi = 6.2831853f * rnd(st);
                float3 ld = normalize(t * (sinT * cos(phi)) + bb * (sinT * sin(phi)) + sd * cosT);
                float nl = dot(n, ld);
                if (nl > 0.0f) {
                    ray sr(hp + n * 0.01f, ld, 0.002f, 1.0e6f);
                    intersection_result<triangle_data> sh = shadowInter.intersect(sr, accel);
                    if (sh.type == intersection_type::none) { L += thr * albedo * P.sunColor.xyz * nl; }
                }
                thr *= albedo;
                dir = cosDir(n, st);
                org = hp + n * 0.01f;
            }

            if (b > 2u) {
                float q = max(thr.x, max(thr.y, thr.z));
                if (q < 1.0e-4f || rnd(st) > q) { break; }
                thr /= q;
            }
        }

        if (isnan(L.x) || isnan(L.y) || isnan(L.z)) { L = float3(0.0f); }
        L = min(L, float3(20.0f));
        float4 prev = (P.frame == 0u) ? float4(0.0f) : accum[pix];
        float4 acc = prev + float4(L, 1.0f);
        accum[pix] = acc;
        float3 c = acc.xyz / acc.w;
        c = (c * (2.51f * c + 0.03f)) / (c * (2.43f * c + 0.59f) + 0.14f);
        c = pow(clamp(c, 0.0f, 1.0f), float3(1.0f / 2.2f));
        outImg[pix] = uchar4(uchar(c.x * 255.0f), uchar(c.y * 255.0f), uchar(c.z * 255.0f), uchar(255));
    }
    """
}

// MARK: - Écran de rendu

struct PathTraceSheet: View {
    let capture: PTCapture
    @Environment(\.dismiss) private var dismiss
    @State private var image: UIImage?
    @State private var passes = 0
    @State private var error: String?
    @State private var share: SnapshotItem?
    private let target = 512

    var body: some View {
        NavigationStack {
            ZStack {
                Color.black.ignoresSafeArea()
                if let image = image {
                    Image(uiImage: image).resizable().scaledToFit()
                } else if let e = error {
                    ScrollView { Text(e).font(.footnote.monospaced()).foregroundStyle(.white).padding() }
                } else {
                    VStack(spacing: 12) { ProgressView().tint(.white); Text("Préparation du lancer de rayons…").foregroundStyle(.white.opacity(0.8)).font(.footnote) }
                }
            }
            .navigationTitle("Rendu photo")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) { Button("Fermer") { dismiss() } }
                ToolbarItem(placement: .topBarTrailing) {
                    Button { if let i = image { share = SnapshotItem(image: i) } } label: { Image(systemName: "square.and.arrow.up") }.disabled(image == nil)
                }
                ToolbarItem(placement: .bottomBar) {
                    VStack(spacing: 2) {
                        ProgressView(value: Double(passes), total: Double(target)).tint(Theme.accent)
                        Text(passes >= target ? "Terminé · \(passes) échantillons par pixel" : "Calcul · \(passes) / \(target) échantillons par pixel").font(.caption2).foregroundStyle(.secondary)
                    }.frame(maxWidth: .infinity)
                }
            }
            .sheet(item: $share) { ActivitySheet(items: [$0.image]) }
        }
        .task { await run() }
    }

    private func run() async {
        let cap = capture, goal = target
        let result: Result<PathTracer, Error> = await Task.detached(priority: .userInitiated) {
            do { return .success(try PathTracer(cap)) } catch { return .failure(error) }
        }.value
        switch result {
        case .failure(let e): error = (e as? LocalizedError)?.errorDescription ?? "\(e)"
        case .success(let pt):
            var done = 0
            while done < goal && !Task.isCancelled {
                let step = done < 8 ? 1 : 4
                let ok: Bool = await Task.detached(priority: .userInitiated) {
                    do { try pt.render(from: done, count: step); return true } catch { return false }
                }.value
                if !ok { error = "Erreur GPU pendant le calcul."; break }
                done += step
                passes = done
                image = pt.image()
            }
        }
    }
}
