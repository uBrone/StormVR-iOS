import CoreVideo
import Foundation
import Metal
import MetalKit
import simd

/// O que o renderizador precisa a cada quadro (lido na thread principal; deve ser barato).
public struct VRFrameInput {
    public var eyeToScene: simd_float3x3 = matrix_identity_float3x3     // olho GL → cena (x dir., y frente, z cima)
    public var head = SIMD3<Float>(repeating: 0)                          // posição da cabeça na cena (6DoF)
    public var handValid: [Bool] = [false, false]                         // 0 = esquerda, 1 = direita
    public var handPinch: [Bool] = [false, false]
    public var handPts: [[Float]] = [[], []]                              // 21 × (x, y, z) na cena
    public var cursor: [SIMD2<Float>?] = [nil, nil]                       // ponto (s, z) de cada mão na tela
    public init() {}
}

/// Renderizador VR (porte do `VrRenderer.kt` para Metal):
/// - `.room`: Sala VR — dois olhos (IPD, FOV, deslocamento das imagens), chão, telona plana/curva com o vídeo do
///   Moonlight (YCbCr do VideoToolbox lido direto como textura, sem cópia), mãos 3D, cursor; lente (k1/k2) num
///   segundo passe, a MESMA fórmula do driver;
/// - `.fullscreen`: só o vídeo ocupando a tela (`drawFullscreen`). É o modo do SteamVR: a imagem já vem do driver com
///   os dois olhos e a lente aplicados — aqui não se distorce nem se gira de novo.
public final class VRRenderer: NSObject, MTKViewDelegate {
    public enum Mode { case room, fullscreen }

    public var mode: Mode = .room
    public var stereo = true
    public var optics = VROptics()
    public var screen = VRScreen()
    public var fullscreenFill = false
    /// Pixels por milímetro da tela (para o deslocamento das imagens em mm).
    public var pixelsPerMm: Float = 326 / 25.4
    public var inputProvider: () -> VRFrameInput = { VRFrameInput() }
    public private(set) var fps = 0.0
    public private(set) var framesDrawn: UInt64 = 0
    public private(set) var videoFrames: UInt64 = 0
    public private(set) var lastGpuMs = 0.0

    private let device: MTLDevice
    private let queue: MTLCommandQueue
    private let colorPS: MTLRenderPipelineState
    private let linePS: MTLRenderPipelineState
    private let videoPS: MTLRenderPipelineState
    private let spherePS: MTLRenderPipelineState
    private let fsPS: MTLRenderPipelineState
    private let lensPS: MTLRenderPipelineState
    private let depthOn: MTLDepthStencilState
    private let depthOff: MTLDepthStencilState
    private var textureCache: CVMetalTextureCache?
    private let roomLines: MTLBuffer
    private let roomLineCount: Int
    private let sphere: MTLBuffer
    private let sphereCount: Int
    private var screenMesh: MTLBuffer?
    private var screenMeshKey: VRScreen?
    private var screenMeshCount = 0
    private var lensColor: MTLTexture?
    private var lensDepth: MTLTexture?

    private let videoLock = NSLock()
    private var pendingVideo: CVPixelBuffer?
    private var currentY: CVMetalTexture?
    private var currentC: CVMetalTexture?
    private var videoAspect: Float = 16.0 / 9.0
    private var fpsCount = 0
    private var fpsT = ProcessInfo.processInfo.systemUptime

    static let bones: [(Int, Int)] = [(0, 1), (1, 2), (2, 3), (3, 4), (0, 5), (5, 6), (6, 7), (7, 8), (5, 9), (9, 10), (10, 11),
                                      (11, 12), (9, 13), (13, 14), (14, 15), (15, 16), (13, 17), (17, 18), (18, 19), (19, 20), (0, 17)]

    public init?(view: MTKView) {
        guard let dev = view.device ?? MTLCreateSystemDefaultDevice(), let q = dev.makeCommandQueue() else { return nil }
        view.device = dev
        view.colorPixelFormat = .bgra8Unorm
        view.depthStencilPixelFormat = .depth32Float
        view.clearColor = MTLClearColor(red: 0, green: 0, blue: 0, alpha: 1)
        view.preferredFramesPerSecond = 60
        guard let lib = try? dev.makeLibrary(source: VRShaders.source, options: nil) else { return nil }
        func pipe(_ v: String, _ f: String, depth: Bool, blend: Bool = false) -> MTLRenderPipelineState? {
            let d = MTLRenderPipelineDescriptor()
            d.vertexFunction = lib.makeFunction(name: v); d.fragmentFunction = lib.makeFunction(name: f)
            d.colorAttachments[0].pixelFormat = .bgra8Unorm
            if blend {
                d.colorAttachments[0].isBlendingEnabled = true
                d.colorAttachments[0].sourceRGBBlendFactor = .sourceAlpha
                d.colorAttachments[0].destinationRGBBlendFactor = .oneMinusSourceAlpha
            }
            d.depthAttachmentPixelFormat = depth ? .depth32Float : .invalid
            return try? dev.makeRenderPipelineState(descriptor: d)
        }
        guard let c = pipe("vr_color_v", "vr_color_f", depth: true, blend: true),
              let l = pipe("vr_color_v", "vr_color_f", depth: true, blend: true),
              let v = pipe("vr_video_v", "vr_video_f", depth: true),
              let s = pipe("vr_sphere_v", "vr_color_f", depth: true, blend: true),
              let fs = pipe("vr_fs_v", "vr_video_f", depth: true),
              let lens = pipe("vr_fs_v", "vr_lens_f", depth: true) else { return nil }
        let dOn = MTLDepthStencilDescriptor(); dOn.depthCompareFunction = .less; dOn.isDepthWriteEnabled = true
        let dOff = MTLDepthStencilDescriptor(); dOff.depthCompareFunction = .always; dOff.isDepthWriteEnabled = false
        guard let don = dev.makeDepthStencilState(descriptor: dOn), let doff = dev.makeDepthStencilState(descriptor: dOff) else { return nil }
        let room = Self.buildRoom()
        let sph = Self.buildSphere()
        guard let rb = dev.makeBuffer(bytes: room, length: room.count * 4, options: .storageModeShared),
              let sb = dev.makeBuffer(bytes: sph, length: sph.count * 4, options: .storageModeShared) else { return nil }
        device = dev; queue = q
        colorPS = c; linePS = l; videoPS = v; spherePS = s; fsPS = fs; lensPS = lens
        depthOn = don; depthOff = doff
        roomLines = rb; roomLineCount = room.count / 7
        sphere = sb; sphereCount = sph.count / 3
        super.init()
        CVMetalTextureCacheCreate(nil, nil, dev, nil, &textureCache)
        view.delegate = self
    }

    /// Imagem decodificada mais recente (thread qualquer). Guarda só a última: sem fila de vídeo.
    public func setVideo(_ pb: CVPixelBuffer) {
        videoLock.lock(); pendingVideo = pb; videoLock.unlock()
    }

    public func mtkView(_ view: MTKView, drawableSizeWillChange size: CGSize) { lensColor = nil; lensDepth = nil }

    private func takeVideo() {
        videoLock.lock(); let pb = pendingVideo; pendingVideo = nil; videoLock.unlock()
        guard let pb = pb, let cache = textureCache, CVPixelBufferGetPlaneCount(pb) == 2 else { return }
        func tex(_ plane: Int, _ fmt: MTLPixelFormat) -> CVMetalTexture? {
            var t: CVMetalTexture?
            CVMetalTextureCacheCreateTextureFromImage(nil, cache, pb, nil, fmt, CVPixelBufferGetWidthOfPlane(pb, plane),
                                                      CVPixelBufferGetHeightOfPlane(pb, plane), plane, &t)
            return t
        }
        guard let y = tex(0, .r8Unorm), let c = tex(1, .rg8Unorm) else { return }
        currentY = y; currentC = c
        videoAspect = Float(CVPixelBufferGetWidth(pb)) / Float(max(CVPixelBufferGetHeight(pb), 1))
        videoFrames &+= 1
    }

    public func draw(in view: MTKView) {
        let t0 = ProcessInfo.processInfo.systemUptime
        takeVideo()
        guard let rpd = view.currentRenderPassDescriptor, let drawable = view.currentDrawable,
              let cb = queue.makeCommandBuffer() else { return }
        let size = view.drawableSize
        let W = Float(size.width), H = Float(size.height)
        let keepY = currentY, keepC = currentC                  // vivos até a GPU terminar
        let yTex = keepY.flatMap { CVMetalTextureGetTexture($0) }, cTex = keepC.flatMap { CVMetalTextureGetTexture($0) }

        if mode == .fullscreen {
            guard let enc = cb.makeRenderCommandEncoder(descriptor: rpd) else { return }
            var sc = SIMD2<Float>(1, 1)
            if !fullscreenFill && W > 0 && H > 0 {
                let sa = W / H
                if sa > videoAspect { sc.x = videoAspect / sa } else { sc.y = sa / videoAspect }
            }
            enc.setRenderPipelineState(fsPS); enc.setDepthStencilState(depthOff)
            enc.setVertexBytes(&sc, length: 8, index: 0)
            bindVideo(enc, yTex, cTex)
            enc.drawPrimitives(type: .triangleStrip, vertexStart: 0, vertexCount: 4)
            enc.endEncoding()
        } else {
            let input = inputProvider()
            let lens = stereo && optics.lensActive
            let target: MTLRenderPassDescriptor
            if lens, let lt = lensTargets(Int(size.width), Int(size.height)) {
                let (c, d) = lt
                let p = MTLRenderPassDescriptor()
                p.colorAttachments[0].texture = c; p.colorAttachments[0].loadAction = .clear; p.colorAttachments[0].storeAction = .store
                p.colorAttachments[0].clearColor = MTLClearColor(red: 0, green: 0, blue: 0, alpha: 1)
                p.depthAttachment.texture = d; p.depthAttachment.loadAction = .clear; p.depthAttachment.storeAction = .dontCare
                p.depthAttachment.clearDepth = 1
                target = p
            } else { target = rpd }
            guard let enc = cb.makeRenderCommandEncoder(descriptor: target) else { return }
            if stereo {
                let w = W / 2
                let off = lens ? 0 : optics.sepOffFrac(screenWidthPx: W, pixelsPerMm: pixelsPerMm) * W
                for eye in 0..<2 {
                    let x = eye == 0 ? -off : w + off
                    enc.setViewport(MTLViewport(originX: Double(x), originY: 0, width: Double(w), height: Double(H), znear: 0, zfar: 1))
                    enc.setScissorRect(MTLScissorRect(x: eye == 0 ? 0 : Int(w), y: 0, width: Int(w), height: Int(H)))
                    drawScene(enc, input, eye: eye, aspect: w / H, fov: optics.fovDeg, yTex, cTex)
                }
            } else {
                enc.setViewport(MTLViewport(originX: 0, originY: 0, width: Double(W), height: Double(H), znear: 0, zfar: 1))
                drawScene(enc, input, eye: -1, aspect: W / H, fov: 75, yTex, cTex)
            }
            enc.endEncoding()
            if lens, let src = lensColor, let enc2 = cb.makeRenderCommandEncoder(descriptor: rpd) {
                var k = SIMD4<Float>(optics.k1, optics.k2, (W / 2) / H, optics.sepOffFrac(screenWidthPx: W, pixelsPerMm: pixelsPerMm) * 2)
                var one = SIMD2<Float>(1, 1)
                enc2.setRenderPipelineState(lensPS); enc2.setDepthStencilState(depthOff)
                enc2.setVertexBytes(&one, length: 8, index: 0)
                enc2.setFragmentTexture(src, index: 0)
                enc2.setFragmentBytes(&k, length: 16, index: 0)
                enc2.drawPrimitives(type: .triangleStrip, vertexStart: 0, vertexCount: 4)
                enc2.endEncoding()
            }
        }
        cb.addCompletedHandler { [weak self] b in
            _ = keepY; _ = keepC
            let ms = (b.gpuEndTime - b.gpuStartTime) * 1000
            if ms > 0 { DispatchQueue.main.async { self?.lastGpuMs = ms } }
        }
        cb.present(drawable)
        cb.commit()
        framesDrawn &+= 1
        fpsCount += 1
        if t0 - fpsT >= 1 { fps = Double(fpsCount) / (t0 - fpsT); fpsCount = 0; fpsT = t0 }
    }

    private func bindVideo(_ enc: MTLRenderCommandEncoder, _ y: MTLTexture?, _ c: MTLTexture?) {
        var has: Float = (y != nil && c != nil) ? 1 : 0
        if let y = y, let c = c { enc.setFragmentTexture(y, index: 0); enc.setFragmentTexture(c, index: 1) }
        enc.setFragmentBytes(&has, length: 4, index: 0)
    }

    private func lensTargets(_ w: Int, _ h: Int) -> (MTLTexture, MTLTexture)? {
        if let c = lensColor, let d = lensDepth, c.width == w, c.height == h { return (c, d) }
        guard w > 1, h > 1 else { return nil }
        let cd = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm, width: w, height: h, mipmapped: false)
        cd.usage = [.renderTarget, .shaderRead]; cd.storageMode = .private
        let dd = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .depth32Float, width: w, height: h, mipmapped: false)
        dd.usage = .renderTarget; dd.storageMode = .private
        lensColor = device.makeTexture(descriptor: cd); lensDepth = device.makeTexture(descriptor: dd)
        guard let c = lensColor, let d = lensDepth else { return nil }
        return (c, d)
    }

    private func drawScene(_ enc: MTLRenderCommandEncoder, _ input: VRFrameInput, eye: Int, aspect: Float, fov: Float,
                           _ yTex: MTLTexture?, _ cTex: MTLTexture?) {
        let shift = eye < 0 ? 0 : VRMath.eyeShift(ipdMm: optics.ipdMm, eye: eye)
        var vp = VRMath.perspective(fovYDeg: fov, aspect: aspect) * VRMath.view(eyeToScene: input.eyeToScene, head: input.head, shift: shift)
        enc.setDepthStencilState(depthOn)
        // chão e referências
        enc.setRenderPipelineState(linePS)
        enc.setVertexBuffer(roomLines, offset: 0, index: 0)
        enc.setVertexBytes(&vp, length: 64, index: 1)
        enc.drawPrimitives(type: .line, vertexStart: 0, vertexCount: roomLineCount)
        // telona
        if screenMeshKey != screen || screenMesh == nil {
            let m = screen.mesh()
            screenMesh = device.makeBuffer(bytes: m, length: m.count * 4, options: .storageModeShared)
            screenMeshCount = m.count / 5; screenMeshKey = screen
        }
        if let mesh = screenMesh {
            enc.setRenderPipelineState(videoPS)
            enc.setVertexBuffer(mesh, offset: 0, index: 0)
            enc.setVertexBytes(&vp, length: 64, index: 1)
            bindVideo(enc, yTex, cTex)
            enc.drawPrimitives(type: .triangleStrip, vertexStart: 0, vertexCount: screenMeshCount)
        }
        // mãos: articulações (esferas) e ossos (linhas); cursor na tela
        var spheres: [SIMD4<Float>] = [], colors: [SIMD4<Float>] = [], lines: [Float] = []
        for h in 0..<2 where input.handValid[h] && input.handPts[h].count >= 63 {
            let p = input.handPts[h]
            let col: SIMD4<Float> = input.handPinch[h] ? SIMD4(0.3, 1, 0.5, 1) : (h == 0 ? SIMD4(0.35, 0.6, 1, 1) : SIMD4(1, 0.6, 0.25, 1))
            for j in 0..<21 {
                spheres.append(SIMD4(p[j * 3], p[j * 3 + 1], p[j * 3 + 2], j == 0 ? 0.014 : 0.008)); colors.append(col)
            }
            for (a, b) in Self.bones {
                lines += [p[a * 3], p[a * 3 + 1], p[a * 3 + 2], col.x, col.y, col.z, 0.9]
                lines += [p[b * 3], p[b * 3 + 1], p[b * 3 + 2], col.x, col.y, col.z, 0.9]
            }
            if let c = input.cursor[h] {
                let q = screen.point(s: c.x, z: c.y, depth: 0.02)
                spheres.append(SIMD4(q.x, q.y, q.z, 0.03))
                colors.append(input.handPinch[h] ? SIMD4(0.3, 1, 0.5, 1) : SIMD4(1, 1, 1, 0.9))
            }
        }
        if !lines.isEmpty {
            enc.setRenderPipelineState(linePS)
            enc.setVertexBytes(lines, length: lines.count * 4, index: 0)
            enc.setVertexBytes(&vp, length: 64, index: 1)
            enc.drawPrimitives(type: .line, vertexStart: 0, vertexCount: lines.count / 7)
        }
        if !spheres.isEmpty {
            enc.setRenderPipelineState(spherePS)
            enc.setVertexBuffer(sphere, offset: 0, index: 0)
            enc.setVertexBytes(&vp, length: 64, index: 1)
            enc.setVertexBytes(spheres, length: spheres.count * 16, index: 2)
            enc.setVertexBytes(colors, length: colors.count * 16, index: 3)
            enc.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: sphereCount, instanceCount: spheres.count)
        }
    }

    /// Chão em grade (1,6 m abaixo dos olhos) e um contorno de sala de 10 × 10 m. Vértices: posição + cor RGBA.
    static func buildRoom() -> [Float] {
        var v: [Float] = []
        let floorZ: Float = -1.6
        func line(_ a: SIMD3<Float>, _ b: SIMD3<Float>, _ c: SIMD4<Float>) {
            v += [a.x, a.y, a.z, c.x, c.y, c.z, c.w, b.x, b.y, b.z, c.x, c.y, c.z, c.w]
        }
        let g = SIMD4<Float>(0.25, 0.3, 0.45, 0.8)
        for i in -10...10 {
            let f = Float(i) * 0.5
            line(SIMD3(f, -5, floorZ), SIMD3(f, 5, floorZ), g)
            line(SIMD3(-5, f, floorZ), SIMD3(5, f, floorZ), g)
        }
        let w = SIMD4<Float>(0.35, 0.3, 0.6, 0.8)
        for (x, y) in [(-5, -5), (5, -5), (5, 5), (-5, 5)] as [(Float, Float)] {
            line(SIMD3(x, y, floorZ), SIMD3(x, y, floorZ + 3), w)
        }
        let c: [(Float, Float)] = [(-5, -5), (5, -5), (5, 5), (-5, 5), (-5, -5)]
        for i in 0..<4 { line(SIMD3(c[i].0, c[i].1, floorZ + 3), SIMD3(c[i + 1].0, c[i + 1].1, floorZ + 3), w) }
        return v
    }

    /// Esfera unitária de baixa resolução (lista de triângulos, só posições).
    static func buildSphere(lat: Int = 6, lon: Int = 10) -> [Float] {
        func p(_ i: Int, _ j: Int) -> SIMD3<Float> {
            let th = Float(i) / Float(lat) * .pi, ph = Float(j) / Float(lon) * 2 * .pi
            return SIMD3(sin(th) * cos(ph), sin(th) * sin(ph), cos(th))
        }
        var v: [Float] = []
        for i in 0..<lat { for j in 0..<lon {
            let a = p(i, j), b = p(i + 1, j), c = p(i + 1, j + 1), d = p(i, j + 1)
            for q in [a, b, c, a, c, d] { v += [q.x, q.y, q.z] }
        } }
        return v
    }
}

enum VRShaders {
    static let source = """
    #include <metal_stdlib>
    using namespace metal;
    struct VOut { float4 pos [[position]]; float4 c; float2 uv; };

    vertex VOut vr_color_v(const device float* v [[buffer(0)]], constant float4x4& vp [[buffer(1)]], uint id [[vertex_id]]) {
        VOut o; uint b = id * 7;
        o.pos = vp * float4(v[b], v[b + 1], v[b + 2], 1.0);
        o.c = float4(v[b + 3], v[b + 4], v[b + 5], v[b + 6]); o.uv = float2(0); return o;
    }
    fragment float4 vr_color_f(VOut i [[stage_in]]) { return i.c; }

    vertex VOut vr_sphere_v(const device float* v [[buffer(0)]], constant float4x4& vp [[buffer(1)]],
                            const device float4* inst [[buffer(2)]], const device float4* col [[buffer(3)]],
                            uint id [[vertex_id]], uint iid [[instance_id]]) {
        VOut o; float3 n = float3(v[id * 3], v[id * 3 + 1], v[id * 3 + 2]);
        float4 s = inst[iid];
        o.pos = vp * float4(s.xyz + n * s.w, 1.0);
        float l = 0.55 + 0.45 * max(n.z, 0.0);
        o.c = float4(col[iid].rgb * l, col[iid].a); o.uv = float2(0); return o;
    }

    vertex VOut vr_video_v(const device float* v [[buffer(0)]], constant float4x4& vp [[buffer(1)]], uint id [[vertex_id]]) {
        VOut o; uint b = id * 5;
        o.pos = vp * float4(v[b], v[b + 1], v[b + 2], 1.0);
        o.uv = float2(v[b + 3], v[b + 4]); o.c = float4(1); return o;
    }

    // YCbCr 4:2:0 (faixa de vídeo, BT.709: o stream é pedido em Rec. 709 limitado) → RGB.
    fragment float4 vr_video_f(VOut i [[stage_in]], texture2d<float> ty [[texture(0)]], texture2d<float> tc [[texture(1)]],
                               constant float& has [[buffer(0)]]) {
        if (has < 0.5) return float4(0.06, 0.06, 0.09, 1.0);
        constexpr sampler s(filter::linear, address::clamp_to_edge);
        float y = (ty.sample(s, i.uv).r - 16.0 / 255.0) * (255.0 / 219.0);
        float2 c = (tc.sample(s, i.uv).rg - 128.0 / 255.0) * (255.0 / 224.0);
        float3 rgb = float3(y + 1.5748 * c.y, y - 0.1873 * c.x - 0.4681 * c.y, y + 1.8556 * c.x);
        return float4(saturate(rgb), 1.0);
    }

    // Quadrado de tela cheia; uv com origem no canto superior esquerdo.
    vertex VOut vr_fs_v(uint id [[vertex_id]], constant float2& scale [[buffer(0)]]) {
        float2 p = float2((id & 1) ? 1.0 : -1.0, (id & 2) ? -1.0 : 1.0);
        VOut o; o.pos = float4(p * scale, 0.0, 1.0); o.uv = float2(p.x * 0.5 + 0.5, 0.5 - p.y * 0.5); o.c = float4(1); return o;
    }

    // Lente: mesma conta do LENS_FS do Android e do ComputeDistortion do driver. k = (k1, k2, aspecto do olho, sep).
    fragment float4 vr_lens_f(VOut i [[stage_in]], texture2d<float> t [[texture(0)]], constant float4& k [[buffer(0)]]) {
        constexpr sampler s(filter::linear, address::clamp_to_edge);
        float eye = step(0.5, i.uv.x);
        float2 e = float2((i.uv.x - eye * 0.5) * 2.0, i.uv.y);
        e.x = e.x + (eye < 0.5 ? k.w : -k.w);
        float2 p = (e - 0.5) * 2.0;
        p.x = p.x * k.z;
        float r2 = dot(p, p);
        float sc = 1.0 + k.x * r2 + k.y * r2 * r2;
        float2 q = 0.5 + (e - 0.5) * sc;
        if (q.x < 0.0 || q.x > 1.0 || q.y < 0.0 || q.y > 1.0) return float4(0, 0, 0, 1);
        return t.sample(s, float2(q.x * 0.5 + eye * 0.5, q.y));
    }
    """
}
