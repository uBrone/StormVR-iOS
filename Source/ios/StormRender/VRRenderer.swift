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
    public var handRatio: [Float] = [1, 1]
    public var handPts: [[Float]] = [[], []]                              // 21 × (x, y, z) na cena
    public init() {}
}

/// Renderizador VR (porte do `VrRenderer.kt` para Metal):
/// - `.room`: Sala VR — dois olhos (IPD, FOV, deslocamento das imagens), sala ou passthrough, telona plana/curva com o
///   vídeo do Moonlight (YCbCr do VideoToolbox lido direto como textura, sem cópia), moldura, cantos, barra de mover,
///   barra de ferramentas, teclado, lasers, cursores e mãos 3D; lente (k1/k2) num segundo passe, a MESMA fórmula do
///   driver;
/// - `.fullscreen`: só o vídeo ocupando a tela (`drawFullscreen`). É o modo do SteamVR: a imagem já vem do driver com
///   os dois olhos e a lente aplicados — aqui não se distorce nem se gira de novo.
public final class VRRenderer: NSObject, MTKViewDelegate {
    public enum Mode { case room, fullscreen }

    public var mode: Mode = .room
    public var stereo = true
    public var optics = VROptics()
    public var fullscreenFill = false
    /// Conteúdo 3D lado a lado: olho esquerdo = metade esquerda do vídeo (`sbs`).
    public var sbs = false
    /// Passthrough: a imagem da câmera no lugar da sala (a mesma nos dois olhos: não é estéreo real).
    public var passthrough = false
    /// Suavização da bolinha da pinça (0 = cola no meio dos dedos, 1 = bem suave; `st.pinchSmooth`).
    public var pinchSmooth: Float = 0.5
    private var ballS = [SIMD3<Float>](repeating: .zero, count: 2), ballInit = [false, false]
    private var lastBall: Double = 0
    /// Pixels por milímetro da tela (para o deslocamento das imagens em mm).
    public var pixelsPerMm: Float = 326 / 25.4
    public let room: VRRoomController
    public var inputProvider: () -> VRFrameInput = { VRFrameInput() }
    /// Linhas do painel de diagnóstico acima da tela (aparece com o Menu aberto).
    public var statusLines: (String, String) = ("", "")
    public private(set) var fps = 0.0
    public private(set) var framesDrawn: UInt64 = 0
    public private(set) var videoFrames: UInt64 = 0
    public private(set) var cameraFrames: UInt64 = 0
    public private(set) var lastGpuMs = 0.0
    public private(set) var lastInput = VRFrameInput()

    private let device: MTLDevice
    private let queue: MTLCommandQueue
    private let colorPS: MTLRenderPipelineState
    private let spherePS: MTLRenderPipelineState
    private let surfColorPS: MTLRenderPipelineState
    private let surfVideoPS: MTLRenderPipelineState
    private let surfTexPS: MTLRenderPipelineState
    private let quadColorPS: MTLRenderPipelineState
    private let quadTexPS: MTLRenderPipelineState
    private let fsPS: MTLRenderPipelineState
    private let fsTexPS: MTLRenderPipelineState
    private let bgPS: MTLRenderPipelineState
    private let lensPS: MTLRenderPipelineState
    private let depthOn: MTLDepthStencilState
    private let depthOff: MTLDepthStencilState
    private var textureCache: CVMetalTextureCache?
    private let roomLines: MTLBuffer
    private let roomLineCount: Int
    private let sphere: MTLBuffer
    private let sphereCount: Int
    private var lensColor: MTLTexture?
    private var lensDepth: MTLTexture?
    private let painter: VRPanelPainter

    private let videoLock = NSLock()
    private var pendingVideo: CVPixelBuffer?
    private var pendingCamera: (CVPixelBuffer, Bool, Float, SIMD2<Float>)?
    private var currentY: CVMetalTexture?, currentC: CVMetalTexture?
    private var camY: CVMetalTexture?, camC: CVMetalTexture?
    private var camFlip = false
    private var camAspect: Float = 4.0 / 3.0
    /// Distância focal vertical da câmera em pixels da imagem (intrínsecos); 0 = desconhecida.
    private var camFy: Float = 0, camH: Float = 0
    /// Centro óptico (cx, cy) em pixels da imagem; negativo = desconhecido (usa o meio).
    private var camC0 = SIMD2<Float>(-1, -1)
    private var videoAspect: Float = 16.0 / 9.0
    private var fpsCount = 0
    private var fpsT = ProcessInfo.processInfo.systemUptime
    private var curEye = -1

    static let segs = 48
    static let bones: [(Int, Int)] = [(0, 1), (1, 2), (2, 3), (3, 4), (0, 5), (5, 6), (6, 7), (7, 8), (5, 9), (9, 10), (10, 11),
                                      (11, 12), (9, 13), (13, 14), (14, 15), (15, 16), (13, 17), (17, 18), (18, 19), (19, 20), (0, 17)]

    /// Uniformes de um retângulo SOBRE A SUPERFÍCIE da telona (`drawSurf`): curva + órbita/giro feitas no shader.
    struct SurfU {
        var vp: simd_float4x4
        var a: simd_float3x3
        var b: SIMD4<Float>
        var rect: SIMD4<Float>          // s0, z0, w, h (centro e tamanho)
        var org: SIMD4<Float>           // wx, distância, K, profundidade
        var color: SIMD4<Float>
        var uvt: SIMD4<Float>           // escala u, deslocamento u
    }
    /// Uniformes de um quadrilátero plano no mundo (`basis` + `quadRoom`).
    struct QuadU {
        var vp: simd_float4x4
        var c: SIMD4<Float>
        var ax: SIMD4<Float>            // meia-largura (vetor)
        var ay: SIMD4<Float>            // meia-altura (vetor)
        var color: SIMD4<Float>
    }

    public init?(view: MTKView, room: VRRoomController) {
        guard let dev = view.device ?? MTLCreateSystemDefaultDevice(), let q = dev.makeCommandQueue() else { return nil }
        view.device = dev
        view.colorPixelFormat = .bgra8Unorm
        view.depthStencilPixelFormat = .depth32Float
        view.clearColor = MTLClearColor(red: 0, green: 0, blue: 0, alpha: 1)
        view.preferredFramesPerSecond = 60
        guard let lib = try? dev.makeLibrary(source: VRShaders.source, options: nil) else { return nil }
        enum Blend { case none, alpha, premul }
        func pipe(_ v: String, _ f: String, blend: Blend = .alpha) -> MTLRenderPipelineState? {
            let d = MTLRenderPipelineDescriptor()
            d.vertexFunction = lib.makeFunction(name: v); d.fragmentFunction = lib.makeFunction(name: f)
            d.colorAttachments[0].pixelFormat = .bgra8Unorm
            if blend != .none {
                d.colorAttachments[0].isBlendingEnabled = true
                d.colorAttachments[0].sourceRGBBlendFactor = blend == .premul ? .one : .sourceAlpha
                d.colorAttachments[0].destinationRGBBlendFactor = .oneMinusSourceAlpha
                d.colorAttachments[0].sourceAlphaBlendFactor = .one
                d.colorAttachments[0].destinationAlphaBlendFactor = .oneMinusSourceAlpha
            }
            d.depthAttachmentPixelFormat = .depth32Float
            return try? dev.makeRenderPipelineState(descriptor: d)
        }
        guard let c = pipe("vr_color_v", "vr_color_f"),
              let s = pipe("vr_sphere_v", "vr_color_f"),
              let sc = pipe("vr_surf_v", "vr_ucolor_f"),
              let sv = pipe("vr_surf_v", "vr_video_f", blend: .none),
              let st = pipe("vr_surf_v", "vr_tex_f", blend: .premul),
              let qc = pipe("vr_quad_v", "vr_ucolor_f"),
              let qt = pipe("vr_quad_v", "vr_tex_f", blend: .premul),
              let fs = pipe("vr_fs_v", "vr_video_f", blend: .none),
              let fst = pipe("vr_rect_v", "vr_tex_f", blend: .premul),
              let bg = pipe("vr_fs_v", "vr_video_f", blend: .none),
              let lens = pipe("vr_fs_v", "vr_lens_f", blend: .none) else { return nil }
        let dOn = MTLDepthStencilDescriptor(); dOn.depthCompareFunction = .lessEqual; dOn.isDepthWriteEnabled = true
        let dOff = MTLDepthStencilDescriptor(); dOff.depthCompareFunction = .always; dOff.isDepthWriteEnabled = false
        guard let don = dev.makeDepthStencilState(descriptor: dOn), let doff = dev.makeDepthStencilState(descriptor: dOff) else { return nil }
        let roomV = Self.buildRoom()
        let sph = Self.buildSphere()
        guard let rb = dev.makeBuffer(bytes: roomV, length: roomV.count * 4, options: .storageModeShared),
              let sb = dev.makeBuffer(bytes: sph, length: sph.count * 4, options: .storageModeShared) else { return nil }
        device = dev; queue = q
        colorPS = c; spherePS = s; surfColorPS = sc; surfVideoPS = sv; surfTexPS = st; quadColorPS = qc; quadTexPS = qt
        fsPS = fs; fsTexPS = fst; bgPS = bg; lensPS = lens
        depthOn = don; depthOff = doff
        roomLines = rb; roomLineCount = roomV.count / 7
        sphere = sb; sphereCount = sph.count / 3
        self.room = room
        painter = VRPanelPainter(device: dev)
        super.init()
        CVMetalTextureCacheCreate(nil, nil, dev, nil, &textureCache)
        view.delegate = self
    }

    private var tvOverlay: MTLTexture?
    private var tvOverlayRect: CGRect?
    /// Camada sobre o conteúdo da telona (o "■ Encerrar sessão" do MoonlightPane), em pixels da telona (1600 × 900);
    /// `nil` tira. Thread principal. `draw` recebe um contexto do tamanho de `rect`, origem em cima, fundo transparente.
    public func setTvOverlay(_ rect: CGRect?, draw: ((CGContext) -> Void)? = nil) {
        guard let r = rect, let d = draw else { tvOverlayRect = nil; return }
        tvOverlay = painter.paint(w: Int(r.width.rounded()), h: Int(r.height.rounded()), old: tvOverlay, d)
        tvOverlayRect = r
    }

    /// Imagem decodificada mais recente (thread qualquer). Guarda só a última: sem fila de vídeo.
    public func setVideo(_ pb: CVPixelBuffer) {
        videoLock.lock(); pendingVideo = pb; videoLock.unlock()
    }

    /// Quadro da câmera para o passthrough (thread qualquer); `flip180` quando a câmera está de cabeça para baixo;
    /// `fy` = distância focal vertical em pixels (intrínsecos), para desenhar a cena com a projeção real da câmera.
    /// `center` = centro óptico (cx, cy) em pixels da imagem, para a projeção ficar inteira como a do ARCore.
    public func setCamera(_ pb: CVPixelBuffer, flip180: Bool, fy: Float = 0, center: SIMD2<Float> = SIMD2(-1, -1)) {
        videoLock.lock(); pendingCamera = (pb, flip180, fy, center); videoLock.unlock()
    }

    /// Onde o centro óptico da câmera aparece no olho (NDC), com o mesmo corte e giro do fundo (`vr_fs_v`: a imagem
    /// preenche o olho com escala `sx`/`sy` e é girada 180° quando `flip`). A projeção da cena é deslocada para lá,
    /// como `frame.camera.getProjectionMatrix` do ARCore inclui o centro óptico.
    static func cameraCenterNdc(imageW: Float, imageH: Float, cx: Float, cy: Float, eyeAspect: Float, flip: Bool) -> SIMD2<Float> {
        guard imageW > 0, imageH > 0, eyeAspect > 0, cx >= 0, cy >= 0 else { return .zero }
        let camAspect = imageW / imageH
        var sx: Float = 1, sy: Float = 1
        if camAspect > eyeAspect { sx = camAspect / eyeAspect } else { sy = eyeAspect / camAspect }
        let f: Float = flip ? -1 : 1
        return SIMD2((cx / imageW - 0.5) * 2 * f * sx, -(cy / imageH - 0.5) * 2 * f * sy)
    }

    /// FOV vertical (graus) da parte da câmera que aparece num olho de proporção `aspect`, com o mesmo corte de
    /// "preencher o olho" do fundo. No modo câmera a cena usa este FOV, como o Android usa
    /// `frame.camera.getProjectionMatrix` (VrRenderer.updateAr): a telona fica parada sobre o mundo real.
    static func cameraFovDeg(imageW: Float, imageH: Float, fy: Float, eyeAspect: Float) -> Float? {
        guard fy > 0, imageW > 0, imageH > 0, eyeAspect > 0 else { return nil }
        let visibleH = imageW / imageH > eyeAspect ? imageH : imageW / eyeAspect
        return 2 * atan(visibleH / 2 / fy) * 180 / .pi
    }

    private func sceneFov(_ fallback: Float, aspect: Float) -> Float {
        guard passthrough, camY != nil else { return fallback }
        return Self.cameraFovDeg(imageW: camAspect * camH, imageH: camH, fy: camFy, eyeAspect: aspect) ?? fallback
    }

    public func mtkView(_ view: MTKView, drawableSizeWillChange size: CGSize) { lensColor = nil; lensDepth = nil }

    private func planes(_ pb: CVPixelBuffer) -> (CVMetalTexture, CVMetalTexture)? {
        guard let cache = textureCache, CVPixelBufferGetPlaneCount(pb) == 2 else { return nil }
        func tex(_ plane: Int, _ fmt: MTLPixelFormat) -> CVMetalTexture? {
            var t: CVMetalTexture?
            CVMetalTextureCacheCreateTextureFromImage(nil, cache, pb, nil, fmt, CVPixelBufferGetWidthOfPlane(pb, plane),
                                                      CVPixelBufferGetHeightOfPlane(pb, plane), plane, &t)
            return t
        }
        guard let y = tex(0, .r8Unorm), let c = tex(1, .rg8Unorm) else { return nil }
        return (y, c)
    }

    private func takeFrames() {
        videoLock.lock(); let pb = pendingVideo, cam = pendingCamera; pendingVideo = nil; pendingCamera = nil; videoLock.unlock()
        if let pb = pb, let p = planes(pb) {
            currentY = p.0; currentC = p.1
            videoAspect = Float(CVPixelBufferGetWidth(pb)) / Float(max(CVPixelBufferGetHeight(pb), 1))
            videoFrames &+= 1
        }
        if let cam = cam, let p = planes(cam.0) {
            camY = p.0; camC = p.1; camFlip = cam.1; camFy = cam.2; camC0 = cam.3
            camH = Float(CVPixelBufferGetHeight(cam.0))
            camAspect = Float(CVPixelBufferGetWidth(cam.0)) / Float(max(CVPixelBufferGetHeight(cam.0), 1))
            cameraFrames &+= 1
        }
    }

    public func draw(in view: MTKView) {
        let t0 = ProcessInfo.processInfo.systemUptime
        takeFrames()
        guard let rpd = view.currentRenderPassDescriptor, let drawable = view.currentDrawable,
              let cb = queue.makeCommandBuffer() else { return }
        let size = view.drawableSize
        let W = Float(size.width), H = Float(size.height)
        let keep: [CVMetalTexture?] = [currentY, currentC, camY, camC]          // vivos até a GPU terminar
        let yTex = currentY.flatMap { CVMetalTextureGetTexture($0) }, cTex = currentC.flatMap { CVMetalTextureGetTexture($0) }

        if mode == .fullscreen {
            guard let enc = cb.makeRenderCommandEncoder(descriptor: rpd) else { return }
            var sc = SIMD4<Float>(1, 1, 1, 0)
            if !fullscreenFill && W > 0 && H > 0 {
                let sa = W / H
                if sa > videoAspect { sc.x = videoAspect / sa } else { sc.y = sa / videoAspect }
            }
            enc.setRenderPipelineState(fsPS); enc.setDepthStencilState(depthOff)
            enc.setVertexBytes(&sc, length: 16, index: 0)
            bindVideo(enc, yTex, cTex)
            enc.drawPrimitives(type: .triangleStrip, vertexStart: 0, vertexCount: 4)
            // a tela cheia mostra a telona inteira: a camada (■ Encerrar sessão) vai junto, no mesmo lugar da imagem
            if let t = tvOverlay, let r = tvOverlayRect {
                let u = Float(r.midX) / VRScreen.texW, v = Float(r.midY) / VRScreen.texH
                var rc = SIMD4<Float>((u * 2 - 1) * sc.x, (1 - 2 * v) * sc.y, Float(r.width) / VRScreen.texW * sc.x, Float(r.height) / VRScreen.texH * sc.y)
                enc.setRenderPipelineState(fsTexPS)
                enc.setVertexBytes(&rc, length: 16, index: 0)
                enc.setFragmentTexture(t, index: 2)
                enc.drawPrimitives(type: .triangleStrip, vertexStart: 0, vertexCount: 4)
            }
            enc.endEncoding()
        } else {
            let input = inputProvider()
            lastInput = input
            painter.update(room: room, status: statusLines)
            let lens = stereo && optics.lensActive
            let target: MTLRenderPassDescriptor
            if lens, let lt = lensTargets(Int(size.width), Int(size.height)) {
                let p = MTLRenderPassDescriptor()
                p.colorAttachments[0].texture = lt.0; p.colorAttachments[0].loadAction = .clear; p.colorAttachments[0].storeAction = .store
                p.colorAttachments[0].clearColor = MTLClearColor(red: 0, green: 0, blue: 0, alpha: 1)
                p.depthAttachment.texture = lt.1; p.depthAttachment.loadAction = .clear; p.depthAttachment.storeAction = .dontCare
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
                    curEye = eye
                    drawScene(enc, input, eye: eye, aspect: w / H, fov: sceneFov(optics.fovDeg, aspect: w / H), yTex, cTex)
                }
            } else {
                enc.setViewport(MTLViewport(originX: 0, originY: 0, width: Double(W), height: Double(H), znear: 0, zfar: 1))
                curEye = -1
                drawScene(enc, input, eye: -1, aspect: W / H, fov: sceneFov(75, aspect: W / H), yTex, cTex)
            }
            enc.endEncoding()
            if lens, let src = lensColor, let enc2 = cb.makeRenderCommandEncoder(descriptor: rpd) {
                var k = SIMD4<Float>(optics.k1, optics.k2, (W / 2) / H, optics.sepOffFrac(screenWidthPx: W, pixelsPerMm: pixelsPerMm) * 2)
                var one = SIMD4<Float>(1, 1, 1, 0)
                enc2.setRenderPipelineState(lensPS); enc2.setDepthStencilState(depthOff)
                enc2.setVertexBytes(&one, length: 16, index: 0)
                enc2.setFragmentTexture(src, index: 0)
                enc2.setFragmentBytes(&k, length: 16, index: 0)
                enc2.drawPrimitives(type: .triangleStrip, vertexStart: 0, vertexCount: 4)
                enc2.endEncoding()
            }
        }
        cb.addCompletedHandler { [weak self] b in
            _ = keep
            let ms = (b.gpuEndTime - b.gpuStartTime) * 1000
            if ms > 0 { DispatchQueue.main.async { self?.lastGpuMs = ms } }
        }
        cb.present(drawable)
        cb.commit()
        framesDrawn &+= 1
        fpsCount += 1
        if t0 - fpsT >= 1 { fps = Double(fpsCount) / (t0 - fpsT); fpsCount = 0; fpsT = t0 }
    }

    private func bindVideo(_ enc: MTLRenderCommandEncoder, _ y: MTLTexture?, _ c: MTLTexture?, fullRange: Bool = false) {
        var has: Float = (y != nil && c != nil) ? (fullRange ? 2 : 1) : 0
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

    // MARK: cena

    private var vp = matrix_identity_float4x4
    private var xfA = matrix_identity_float3x3
    private var xfB = SIMD4<Float>(repeating: 0)

    private func drawSurf(_ enc: MTLRenderCommandEncoder, _ ps: MTLRenderPipelineState, s0: Float, z0: Float, w: Float, h: Float,
                          depth: Float, color: SIMD4<Float> = SIMD4(1, 1, 1, 1), uvt: SIMD4<Float> = SIMD4(1, 0, 0, 0)) {
        let sc = room.screen
        var u = SurfU(vp: vp, a: xfA, b: xfB, rect: SIMD4(s0, z0, w, h), org: SIMD4(sc.wx, sc.distance, sc.curveK, depth),
                      color: color, uvt: uvt)
        enc.setRenderPipelineState(ps)
        enc.setVertexBytes(&u, length: MemoryLayout<SurfU>.stride, index: 1)
        enc.setFragmentBytes(&u, length: MemoryLayout<SurfU>.stride, index: 1)
        enc.drawPrimitives(type: .triangleStrip, vertexStart: 0, vertexCount: (Self.segs + 1) * 2)
    }

    private func drawQuad(_ enc: MTLRenderCommandEncoder, _ ps: MTLRenderPipelineState, c: SIMD3<Float>, ax: SIMD3<Float>, ay: SIMD3<Float>,
                          color: SIMD4<Float>) {
        var u = QuadU(vp: vp, c: SIMD4(c, 1), ax: SIMD4(ax, 0), ay: SIMD4(ay, 0), color: color)
        enc.setRenderPipelineState(ps)
        enc.setVertexBytes(&u, length: MemoryLayout<QuadU>.stride, index: 1)
        enc.setFragmentBytes(&u, length: MemoryLayout<QuadU>.stride, index: 1)
        enc.drawPrimitives(type: .triangleStrip, vertexStart: 0, vertexCount: 4)
    }

    /// Feixe (dois quadriláteros cruzados), como `drawBeam`.
    private func drawBeam(_ enc: MTLRenderCommandEncoder, _ o: SIMD3<Float>, _ t: SIMD3<Float>, width w: Float, color: SIMD4<Float>) {
        let d0 = t - o, len = simd_length(d0)
        guard len > 1e-4 else { return }
        let d = d0 / len
        var a = SIMD3<Float>(d.y, -d.x, 0)
        let al = simd_length(a)
        a = al < 1e-4 ? SIMD3(1, 0, 0) : a / al
        let b = simd_cross(d, a)
        let m = (o + t) / 2
        drawQuad(enc, quadColorPS, c: m, ax: a * w / 2, ay: d * len / 2, color: color)
        drawQuad(enc, quadColorPS, c: m, ax: b * w / 2, ay: d * len / 2, color: color)
    }

    private func drawScene(_ enc: MTLRenderCommandEncoder, _ input: VRFrameInput, eye: Int, aspect: Float, fov: Float,
                           _ yTex: MTLTexture?, _ cTex: MTLTexture?) {
        let shift = eye < 0 ? 0 : VRMath.eyeShift(ipdMm: optics.ipdMm, eye: eye)
        var proj = VRMath.perspective(fovYDeg: fov, aspect: aspect)
        if passthrough, camY != nil, camFy > 0 {                     // modo câmera: projeção com o centro óptico real
            let o = Self.cameraCenterNdc(imageW: camAspect * camH, imageH: camH, cx: camC0.x, cy: camC0.y, eyeAspect: aspect, flip: camFlip)
            proj.columns.2.x -= o.x; proj.columns.2.y -= o.y             // x_ndc = (f/a · x)/(−z) + o.x
        }
        vp = proj * VRMath.view(eyeToScene: input.eyeToScene, head: input.head, shift: shift)
        let sc = room.screen
        let xf = sc.transform
        xfA = xf.a; xfB = SIMD4(xf.b, 0)

        // fundo: câmera (passthrough) ou sala
        if passthrough, let cy = camY.flatMap({ CVMetalTextureGetTexture($0) }), let cc = camC.flatMap({ CVMetalTextureGetTexture($0) }) {
            var s = SIMD4<Float>(1, 1, camFlip ? -1 : 1, 0)
            if camAspect > aspect { s.x = camAspect / aspect } else { s.y = aspect / camAspect }      // preencher o olho
            enc.setRenderPipelineState(bgPS); enc.setDepthStencilState(depthOff)
            enc.setVertexBytes(&s, length: 16, index: 0)
            bindVideo(enc, cy, cc, fullRange: true)
            enc.drawPrimitives(type: .triangleStrip, vertexStart: 0, vertexCount: 4)
        } else {
            enc.setDepthStencilState(depthOn)
            enc.setRenderPipelineState(colorPS)
            enc.setVertexBuffer(roomLines, offset: 0, index: 0)
            enc.setVertexBytes(&vp, length: 64, index: 1)
            enc.drawPrimitives(type: .line, vertexStart: 0, vertexCount: roomLineCount)
        }
        enc.setDepthStencilState(depthOn)

        // telona: moldura + conteúdo
        let g = sc.win
        let hidden = room.screenHidden
        if !hidden {
            drawSurf(enc, surfColorPS, s0: g.cx, z0: g.cz, w: g.w + 0.08, h: g.h + 0.08, depth: -0.012, color: SIMD4(0.05, 0.05, 0.07, 1))
            let uvt: SIMD4<Float> = sbs && eye >= 0 ? SIMD4(0.5, 0.5 * Float(eye), 0, 0) : SIMD4(1, 0, 0, 0)
            bindVideo(enc, yTex, cTex)
            drawSurf(enc, surfVideoPS, s0: g.cx, z0: g.cz, w: g.w, h: g.h, depth: 0, uvt: uvt)
            if let t = tvOverlay, let r = tvOverlayRect {
                enc.setFragmentTexture(t, index: 2)
                let fx = Float(r.midX) / VRScreen.texW - 0.5, fz = Float(r.midY) / VRScreen.texH - 0.5
                drawSurf(enc, surfTexPS, s0: g.cx + fx * g.w, z0: g.cz - fz * g.h, w: Float(r.width) / VRScreen.texW * g.w,
                         h: Float(r.height) / VRScreen.texH * g.h, depth: 0.001)
            }
        }
        // cantos de redimensionar e barra de mover
        let L = room.lasers
        let hovers = L.map { $0.hover }
        let near = !hidden && (room.menuOpen || hovers.contains(.win) || hovers.contains(.corner) || hovers.contains(.bar))
        let cHandle = SIMD4<Float>(0.62, 0.42, 1, 0.85), cHot = SIMD4<Float>(0.85, 0.7, 1, 1)
        if near {
            let hs = sc.handle
            for c in 0..<4 {
                let hot = L.contains { $0.hover == .corner && $0.hoverIdx == c }
                let sx: Float = c % 2 == 0 ? -1 : 1, sz: Float = c < 2 ? 1 : -1
                let cs = g.cx + sx * g.w / 2, cz = g.cz + sz * g.h / 2
                let t = hs * (hot ? 0.42 : 0.30), l = hs * 1.7
                drawSurf(enc, surfColorPS, s0: cs + sx * (t - l) / 2, z0: cz + sz * t / 2, w: l + t, h: t, depth: 0.006, color: hot ? cHot : cHandle)
                drawSurf(enc, surfColorPS, s0: cs + sx * t / 2, z0: cz + sz * (t - l) / 2, w: t, h: l + t, depth: 0.006, color: hot ? cHot : cHandle)
            }
        }
        if !hidden {
            let b = sc.bar
            drawSurf(enc, surfColorPS, s0: b.cx, z0: b.cz, w: b.w, h: b.h, depth: 0.006, color: hovers.contains(.bar) ? cHot : cHandle)
        }
        // barra de ferramentas e painel de diagnóstico
        if let t = painter.toolbar {
            enc.setFragmentTexture(t, index: 2)
            let tb = sc.tb
            drawSurf(enc, surfTexPS, s0: tb.cx, z0: tb.cz, w: tb.w, h: tb.h, depth: 0.002)
        }
        if room.menuOpen && !hidden, let st = painter.status {
            enc.setFragmentTexture(st, index: 2)
            let sw = min(g.w, 3.2), sh = sw * 120 / 1400
            drawSurf(enc, surfTexPS, s0: sc.wx, z0: g.cz + g.h / 2 + sh / 2 + 0.05, w: sw, h: sh, depth: 0.002)
        }
        // teclado (plano no mundo, acompanha a órbita escolhida)
        if room.kbVisible, let kt = painter.keyboard {
            let k = room.kbGeom, r = room.kbRot
            enc.setFragmentTexture(kt, index: 2)
            drawQuad(enc, quadTexPS, c: SIMD3(k.cx, k.cy, k.cz), ax: r.columns.0 * k.w / 2, ay: r.columns.2 * k.h / 2, color: SIMD4(1, 1, 1, 1))
        }
        // lasers e pontos de mira
        let cL = SIMD4<Float>(0.35, 0.6, 1, 0.9), cR = SIMD4<Float>(1, 0.55, 0.25, 0.9), cP = SIMD4<Float>(0.3, 1, 0.5, 1)
        for i in 0..<2 {
            let l = L[i]
            let active = l.fromHand || (room.gazeOn && i == 1) || l.hover != .none
            guard active else { continue }
            let color = l.pressed ? cP : (i == 0 ? cL : cR)
            if !l.fromHand { drawBeam(enc, l.origin, l.hit, width: l.pressed ? 0.012 : 0.006, color: color) }
            let ds: Float = l.fromHand ? (l.pressed ? 0.05 : 0.03) : (l.pressed ? 0.07 : 0.045)
            if l.hover == .keyboard || l.hover == .kbBar {
                let r = room.kbRot
                drawQuad(enc, quadColorPS, c: l.hit - r.columns.1 * 0.01, ax: r.columns.0 * ds * 0.3, ay: r.columns.2 * ds * 0.3, color: color)
            } else if l.hover != .none || l.fromHand {
                drawSurf(enc, surfColorPS, s0: l.ax, z0: l.az, w: ds, h: ds, depth: 0.012, color: color)
            }
        }
        // mãos
        var spheres: [SIMD4<Float>] = [], colors: [SIMD4<Float>] = [], lines: [Float] = []
        for h in 0..<2 where !(input.handValid[h] && input.handPts[h].count >= 63) { ballInit[h] = false }   // mão perdida: a bolinha recomeça
        for h in 0..<2 where input.handValid[h] && input.handPts[h].count >= 63 {
            let p = input.handPts[h]
            let col: SIMD4<Float> = h == 0 ? SIMD4(0.35, 0.6, 1, 1) : SIMD4(1, 0.6, 0.25, 1)
            for j in 1..<21 where !(input.handPinch[h] && (j == 4 || j == 8)) {
                spheres.append(SIMD4(p[j * 3], p[j * 3 + 1], p[j * 3 + 2], 0.008)); colors.append(col)
            }
            for (a, b) in Self.bones {
                lines += [p[a * 3], p[a * 3 + 1], p[a * 3 + 2], col.x, col.y, col.z, 0.9]
                lines += [p[b * 3], p[b * 3 + 1], p[b * 3 + 2], col.x, col.y, col.z, 0.9]
            }
            if input.handPinch[h] {                                       // pontas verdes pinçando
                for j in [4, 8] { spheres.append(SIMD4(p[j * 3], p[j * 3 + 1], p[j * 3 + 2], 0.011)); colors.append(cP) }
            }
            if room.handLasers {                                          // bolinha entre os dedos: branca → verde ao fechar
                let t: Float = input.handPinch[h] ? 1 : min(max((0.95 - input.handRatio[h]) / (0.95 - 0.40), 0), 1)
                let target = SIMD3((p[12] + p[24]) / 2, (p[13] + p[25]) / 2, (p[14] + p[26]) / 2)
                // suavização da bolinha (VrRenderer: tau = pinchSmooth · 0,18 s)
                let bnow = ProcessInfo.processInfo.systemUptime
                let bdt: Float = lastBall == 0 || bnow - lastBall > 0.2 ? 0.016 : min(max(Float(bnow - lastBall), 0.001), 0.1)
                if h == 1 || !input.handValid[1] { lastBall = bnow }
                let tau = pinchSmooth * 0.18
                let ba: Float = tau < 0.003 || !ballInit[h] ? 1 : 1 - exp(-bdt / tau)
                if !ballInit[h] { ballS[h] = target; ballInit[h] = true } else { ballS[h] += (target - ballS[h]) * ba }
                let b = ballS[h]
                spheres.append(SIMD4(b.x, b.y, b.z, 0.0058 + 0.0014 * t)); colors.append(SIMD4(1 - 0.7 * t, 1, 1 - 0.45 * t, 1))
            }
        }
        if !lines.isEmpty {
            enc.setRenderPipelineState(colorPS)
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
    struct SurfU { float4x4 vp; float3x3 a; float4 b; float4 rect; float4 org; float4 color; float4 uvt; };
    struct QuadU { float4x4 vp; float4 c; float4 ax; float4 ay; float4 color; };

    vertex VOut vr_color_v(const device float* v [[buffer(0)]], constant float4x4& vp [[buffer(1)]], uint id [[vertex_id]]) {
        VOut o; uint b = id * 7;
        o.pos = vp * float4(v[b], v[b + 1], v[b + 2], 1.0);
        o.c = float4(v[b + 3], v[b + 4], v[b + 5], v[b + 6]); o.uv = float2(0); return o;
    }
    fragment float4 vr_color_f(VOut i [[stage_in]]) { return i.c; }
    fragment float4 vr_ucolor_f(VOut i [[stage_in]]) { return i.c; }

    vertex VOut vr_sphere_v(const device float* v [[buffer(0)]], constant float4x4& vp [[buffer(1)]],
                            const device float4* inst [[buffer(2)]], const device float4* col [[buffer(3)]],
                            uint id [[vertex_id]], uint iid [[instance_id]]) {
        VOut o; float3 n = float3(v[id * 3], v[id * 3 + 1], v[id * 3 + 2]);
        float4 s = inst[iid];
        o.pos = vp * float4(s.xyz + n * s.w, 1.0);
        float l = 0.55 + 0.45 * max(n.z, 0.0);
        o.c = float4(col[iid].rgb * l, col[iid].a); o.uv = float2(0); return o;
    }

    // Retângulo sobre a superfície da telona (VrRenderer.SURF_VS): curva K, profundidade, órbita/giro (a, b).
    vertex VOut vr_surf_v(uint id [[vertex_id]], constant SurfU& u [[buffer(1)]]) {
        const float segs = 48.0;
        float col = float(id / 2), row = float(id % 2);
        float uu = col / segs, vv = row;
        float s = u.rect.x + (uu - 0.5) * u.rect.z;
        float z = u.rect.y + (0.5 - vv) * u.rect.w;
        float wx = u.org.x, dist = u.org.y, k = u.org.z, depth = u.org.w;
        float3 p;
        if (k < 1e-4) { p = float3(s, dist - depth, z); }
        else {
            float phi = (s - wx) * k;
            p = float3(wx + sin(phi) / k - sin(phi) * depth, dist - (1.0 - cos(phi)) / k - cos(phi) * depth, z);
        }
        p = u.a * p + u.b.xyz;
        VOut o; o.pos = u.vp * float4(p, 1.0); o.uv = float2(uu * u.uvt.x + u.uvt.y, vv); o.c = u.color; return o;
    }

    // Quadrilátero plano: centro + meio-eixos.
    vertex VOut vr_quad_v(uint id [[vertex_id]], constant QuadU& u [[buffer(1)]]) {
        float sx = (id & 1) ? 1.0 : -1.0, sy = (id & 2) ? -1.0 : 1.0;
        float3 p = u.c.xyz + u.ax.xyz * sx + u.ay.xyz * sy;
        VOut o; o.pos = u.vp * float4(p, 1.0); o.uv = float2(sx * 0.5 + 0.5, 0.5 - sy * 0.5); o.c = u.color; return o;
    }

    // Textura RGBA pré-multiplicada (painéis desenhados com Core Graphics).
    fragment float4 vr_tex_f(VOut i [[stage_in]], texture2d<float> t [[texture(2)]]) {
        constexpr sampler s(filter::linear, address::clamp_to_edge);
        return t.sample(s, i.uv) * i.c.a;
    }

    // YCbCr 4:2:0 (faixa de vídeo, BT.709: o stream é pedido em Rec. 709 limitado) → RGB.
    fragment float4 vr_video_f(VOut i [[stage_in]], texture2d<float> ty [[texture(0)]], texture2d<float> tc [[texture(1)]],
                               constant float& has [[buffer(0)]]) {
        if (has < 0.5) return float4(0.06, 0.06, 0.09, 1.0);
        if (i.uv.x < 0.0 || i.uv.x > 1.0 || i.uv.y < 0.0 || i.uv.y > 1.0) return float4(0, 0, 0, 1);
        constexpr sampler s(filter::linear, address::clamp_to_edge);
        if (has > 1.5) {            // câmera: faixa completa, BT.601
            float y = ty.sample(s, i.uv).r;
            float2 c = tc.sample(s, i.uv).rg - 0.5;
            return float4(saturate(float3(y + 1.402 * c.y, y - 0.344136 * c.x - 0.714136 * c.y, y + 1.772 * c.x)), 1.0);
        }
        float y = (ty.sample(s, i.uv).r - 16.0 / 255.0) * (255.0 / 219.0);
        float2 c = (tc.sample(s, i.uv).rg - 128.0 / 255.0) * (255.0 / 224.0);
        float3 rgb = float3(y + 1.5748 * c.y, y - 0.1873 * c.x - 0.4681 * c.y, y + 1.8556 * c.x);
        return float4(saturate(rgb), 1.0);
    }

    // Quadrado de tela cheia; uv com origem no canto superior esquerdo. scale.xy = tamanho; scale.z = −1 gira 180°.
    vertex VOut vr_fs_v(uint id [[vertex_id]], constant float4& scale [[buffer(0)]]) {
        float2 p = float2((id & 1) ? 1.0 : -1.0, (id & 2) ? -1.0 : 1.0);
        float2 q = p * scale.z;
        VOut o; o.pos = float4(p * scale.xy, 0.999, 1.0); o.uv = float2(q.x * 0.5 + 0.5, 0.5 - q.y * 0.5); o.c = float4(1); return o;
    }

    // Retângulo na tela (r.xy = centro, r.zw = meia largura/altura, em NDC); uv com origem em cima à esquerda.
    vertex VOut vr_rect_v(uint id [[vertex_id]], constant float4& r [[buffer(0)]]) {
        float2 p = float2((id & 1) ? 1.0 : -1.0, (id & 2) ? -1.0 : 1.0);
        VOut o; o.pos = float4(r.xy + p * r.zw, 0.5, 1.0); o.uv = float2(p.x * 0.5 + 0.5, 0.5 - p.y * 0.5); o.c = float4(1); return o;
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
