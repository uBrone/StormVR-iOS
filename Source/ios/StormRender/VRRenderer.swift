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
    /// Modo leve (`st.lite`): a sala em cores lisas, sem padrões procedurais.
    public var lite = false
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
    private let handPS: MTLRenderPipelineState
    private let surfColorPS: MTLRenderPipelineState
    private let surfVideoPS: MTLRenderPipelineState
    private let surfTexPS: MTLRenderPipelineState
    private let quadColorPS: MTLRenderPipelineState
    private let quadTexPS: MTLRenderPipelineState
    private let fsPS: MTLRenderPipelineState
    private let fsTexPS: MTLRenderPipelineState
    private let bgPS: MTLRenderPipelineState
    private let bgRealPS: MTLRenderPipelineState        // passthrough em tamanho real (só no repo privado)
    private let lensPS: MTLRenderPipelineState
    private let depthOn: MTLDepthStencilState
    private let depthOff: MTLDepthStencilState
    private var textureCache: CVMetalTextureCache?
    private let roomPS: MTLRenderPipelineState
    private let handSphere: MTLBuffer, handSphereCount: Int
    private let handCyl: MTLBuffer, handCylCount: Int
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
              let s = pipe("vr_hand_v", "vr_hand_f"),
              let rm = pipe("vr_room_v", "vr_room_f"),
              let sc = pipe("vr_surf_v", "vr_ucolor_f"),
              let sv = pipe("vr_surf_v", "vr_video_f", blend: .none),
              let st = pipe("vr_surf_v", "vr_tex_f", blend: .premul),
              let qc = pipe("vr_quad_v", "vr_ucolor_f"),
              let qt = pipe("vr_quad_v", "vr_tex_f", blend: .premul),
              let fs = pipe("vr_fs_v", "vr_video_f", blend: .none),
              let fst = pipe("vr_rect_v", "vr_tex_f", blend: .premul),
              let bg = pipe("vr_fs_v", "vr_video_f", blend: .none),
              let bgr = pipe("vr_cam_v", "vr_video_f", blend: .none),
              let lens = pipe("vr_fs_v", "vr_lens_f", blend: .none) else { return nil }
        let dOn = MTLDepthStencilDescriptor(); dOn.depthCompareFunction = .lessEqual; dOn.isDepthWriteEnabled = true
        let dOff = MTLDepthStencilDescriptor(); dOff.depthCompareFunction = .always; dOff.isDepthWriteEnabled = false
        guard let don = dev.makeDepthStencilState(descriptor: dOn), let doff = dev.makeDepthStencilState(descriptor: dOff) else { return nil }
        let sph = Self.buildSphere(), cyl = Self.buildCylinder()
        guard let sb = dev.makeBuffer(bytes: sph, length: sph.count * 4, options: .storageModeShared),
              let cb = dev.makeBuffer(bytes: cyl, length: cyl.count * 4, options: .storageModeShared) else { return nil }
        device = dev; queue = q
        colorPS = c; handPS = s; surfColorPS = sc; surfVideoPS = sv; surfTexPS = st; quadColorPS = qc; quadTexPS = qt
        fsPS = fs; fsTexPS = fst; bgPS = bg; bgRealPS = bgr; lensPS = lens
        depthOn = don; depthOff = doff
        roomPS = rm
        handSphere = sb; handSphereCount = sph.count / 6
        handCyl = cb; handCylCount = cyl.count / 6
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

    /// **Só no repo privado (divergência pedida pelo usuário, não vai ao fork):** no óculos, a câmera aparece no tamanho
    /// que o olho vê o mundo. O original estica a imagem até preencher o olho e troca o FOV da cena pelo da câmera, o que
    /// amplia tudo ~2× através da lente. Aqui a cena fica com o FOV da lente (aba Lente) e a câmera vira um retângulo
    /// com o tamanho angular real dela (`fy` em pixels, pixels quadrados), posicionado pelo centro óptico.
    /// Devolve (centro x, centro y, meia largura, meia altura) em NDC do olho.
    static func cameraRealRectNdc(imageW: Float, imageH: Float, fy: Float, cx: Float, cy: Float,
                                  fovYDeg: Float, eyeAspect: Float, flip: Bool) -> SIMD4<Float>? {
        guard fy > 0, imageW > 0, imageH > 0, fovYDeg > 1, eyeAspect > 0 else { return nil }
        let ty = tan(fovYDeg * .pi / 360), tx = ty * eyeAspect      // tangente da borda do olho
        let ccx = cx >= 0 ? cx : imageW / 2, ccy = cy >= 0 ? cy : imageH / 2
        let f: Float = flip ? -1 : 1
        let midX = (imageW / 2 - ccx) / fy * f, midY = -(imageH / 2 - ccy) / fy * f   // centro da imagem, em tangente
        return SIMD4(midX / tx, midY / ty, imageW / 2 / fy / tx, imageH / 2 / fy / ty)
    }

    /// Passthrough em tamanho real: vale na visão dos dois olhos (óculos), não na imagem única.
    public var passthroughRealScale = true

    private func sceneFov(_ fallback: Float, aspect: Float, stereoEye: Bool = false) -> Float {
        guard passthrough, camY != nil else { return fallback }
        if stereoEye && passthroughRealScale { return fallback }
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
                    drawScene(enc, input, eye: eye, aspect: w / H, fov: sceneFov(optics.fovDeg, aspect: w / H, stereoEye: true), yTex, cTex)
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
        let realScale = passthroughRealScale && eye >= 0
        if passthrough, camY != nil, camFy > 0, !realScale {         // modo câmera: projeção com o centro óptico real
            let o = Self.cameraCenterNdc(imageW: camAspect * camH, imageH: camH, cx: camC0.x, cy: camC0.y, eyeAspect: aspect, flip: camFlip)
            proj.columns.2.x -= o.x; proj.columns.2.y -= o.y             // x_ndc = (f/a · x)/(−z) + o.x
        }
        vp = proj * VRMath.view(eyeToScene: input.eyeToScene, head: input.head, shift: shift)
        let sc = room.screen
        let xf = sc.transform
        xfA = xf.a; xfB = SIMD4(xf.b, 0)

        // fundo: câmera (passthrough) ou sala
        if passthrough, let cy = camY.flatMap({ CVMetalTextureGetTexture($0) }), let cc = camC.flatMap({ CVMetalTextureGetTexture($0) }) {
            if realScale, var r = Self.cameraRealRectNdc(imageW: camAspect * camH, imageH: camH, fy: camFy, cx: camC0.x, cy: camC0.y,
                                                          fovYDeg: fov, eyeAspect: aspect, flip: camFlip) {
                var flip: Float = camFlip ? -1 : 1                            // tamanho real (repo privado)
                enc.setRenderPipelineState(bgRealPS); enc.setDepthStencilState(depthOff)
                enc.setVertexBytes(&r, length: 16, index: 0)
                enc.setVertexBytes(&flip, length: 4, index: 1)
            } else {
                var s = SIMD4<Float>(1, 1, camFlip ? -1 : 1, 0)
                if camAspect > aspect { s.x = camAspect / aspect } else { s.y = aspect / camAspect }      // preencher o olho
                enc.setRenderPipelineState(bgPS); enc.setDepthStencilState(depthOff)
                enc.setVertexBytes(&s, length: 16, index: 0)
            }
            bindVideo(enc, cy, cc, fullRange: true)
            enc.drawPrimitives(type: .triangleStrip, vertexStart: 0, vertexCount: 4)
        } else {
            enc.setDepthStencilState(depthOn)
            drawRoom(enc, sc)
        }
        enc.setDepthStencilState(depthOn)

        // telona: moldura + conteúdo
        let g = sc.win
        let hidden = room.screenHidden
        if !hidden {
            drawSurf(enc, surfColorPS, s0: g.cx, z0: g.cz, w: g.w + 0.08, h: g.h + 0.08, depth: -0.012, color: SIMD4(0.02, 0.02, 0.03, 1))   // cFrame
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
        let cHandle = SIMD4<Float>(0.85, 0.85, 0.92, 0.55), cHot = SIMD4<Float>(0.3, 0.65, 1, 1)     // cHandle, cHandleHot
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
        if room.handsOn && room.menuOpen && !hidden, let st = painter.status {   // diagnóstico das mãos: só com elas ligadas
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
        drawHands(enc, input)                                    // VrRenderer: drawHands() antes de drawLasers()
        // lasers e pontos de mira
        // VrRenderer: cLaserL, cLaserR, cPressed (branco ao apertar) e cWand (cabo do controle)
        let cL = SIMD4<Float>(0.2, 0.6, 1, 1), cR = SIMD4<Float>(1, 0.35, 0.2, 1), cP = SIMD4<Float>(1, 1, 1, 1)
        let cWand = SIMD4<Float>(0.25, 0.25, 0.28, 1)
        for i in 0..<2 {
            let l = L[i]                                         // VrRenderer.drawLasers: os dois lasers, sempre
            let color = l.pressed ? cP : (i == 0 ? cL : cR)
            if !l.fromHand {
                drawBeam(enc, l.origin, l.hit, width: l.pressed ? 0.012 : 0.006, color: color)
                let d = l.hit - l.origin, dl = simd_length(d)
                if dl > 1e-4 { drawBeam(enc, l.origin - d / dl * 0.18, l.origin, width: 0.03, color: cWand) }   // cabo de 18 cm
            }
            let ds: Float = l.fromHand ? (l.pressed ? 0.05 : 0.03) : (l.pressed ? 0.07 : 0.045)
            if l.hover == .keyboard || l.hover == .kbBar {
                let r = room.kbRot
                drawQuad(enc, quadColorPS, c: l.hit - r.columns.1 * 0.01, ax: r.columns.0 * ds * 0.3, ay: r.columns.2 * ds * 0.3, color: color)
            } else {
                drawSurf(enc, surfColorPS, s0: l.ax, z0: l.az, w: ds, h: ds, depth: 0.012, color: color)
            }
        }
    }

    // ---------- mãos (VrRenderer.drawHands) ----------
    /// Raio de cada articulação (VrRenderer `jointR`, já × 0,88: "dedos mais finos e elegantes").
    public static let jointR: [Float] = ([
        0.012,
        0.0125, 0.0112, 0.0100, 0.0090,
        0.0112, 0.0100, 0.0088, 0.0078,
        0.0112, 0.0100, 0.0088, 0.0078,
        0.0105, 0.0094, 0.0083, 0.0074,
        0.0098, 0.0088, 0.0078, 0.0069
    ] as [Float]).map { $0 * 0.88 }
    /// Ossos dos dedos (afinando) e ossos da palma (11,5 mm), como `bones` e `palmBones`.
    public static let bones: [Int] = [0, 1, 1, 2, 2, 3, 3, 4,
                                      0, 5, 5, 6, 6, 7, 7, 8,
                                      9, 10, 10, 11, 11, 12,
                                      13, 14, 14, 15, 15, 16,
                                      17, 18, 18, 19, 19, 20]
    public static let palmBones: [Int] = [5, 9, 9, 13, 13, 17, 0, 17]
    static let palmIdx: [Int] = [0, 1, 5, 0, 5, 9, 0, 9, 13, 0, 13, 17]
    static let cHandL = SIMD4<Float>(0.55, 0.82, 1.00, 1)     // azul-gelo suave
    static let cHandR = SIMD4<Float>(1.00, 0.70, 0.62, 1)     // coral suave
    static let cPinch = SIMD4<Float>(0.30, 1.00, 0.55, 1)

    /// Uniformes do HAND_VS/HAND_FS: uVP e uEye (posição da cabeça na cena).
    struct HandU { var vp: simd_float4x4; var eye: SIMD4<Float> }
    /// Uma peça da mão: uModel, uColor e uTaper (em `p.x`).
    struct HandInst { var model: simd_float4x4; var color: SIMD4<Float>; var p: SIMD4<Float> }

    /// `drawSphere`: escala r e translada.
    static func sphereModel(_ c: SIMD3<Float>, _ r: Float) -> simd_float4x4 {
        simd_float4x4(columns: (SIMD4(r, 0, 0, 0), SIMD4(0, r, 0, 0), SIMD4(0, 0, r, 0), SIMD4(c, 1)))
    }

    /// `drawBone`: cilindro de a até b, raio r0 no começo (o afinamento r1/r0 vai no uTaper). nil se o osso for nulo.
    public static func boneModel(_ a: SIMD3<Float>, _ b: SIMD3<Float>, r0: Float) -> simd_float4x4? {
        let d = b - a
        let len = simd_length(d)
        if len < 1e-4 { return nil }
        let z = d / len
        var x = SIMD3<Float>(-z.y, z.x, 0)
        let xl = (x.x * x.x + x.y * x.y).squareRoot()
        if xl < 1e-3 { x = SIMD3(1, 0, 0) } else { x /= xl }
        let y = SIMD3<Float>(z.y * x.z - z.z * x.y, z.z * x.x - z.x * x.z, z.x * x.y - z.y * x.x)
        return simd_float4x4(columns: (SIMD4(x * r0, 0), SIMD4(y * r0, 0), SIMD4(z * len, 0), SIMD4(a, 1)))
    }

    /// Palma com espessura: duas camadas deslocadas 7,5 mm ao longo da normal (posição + normal, 24 vértices).
    public static func palmMesh(_ p: [Float]) -> [Float] {
        var v: [Float] = []
        v.reserveCapacity(24 * 6)
        for layer in 0..<2 {
            let sgn: Float = layer == 0 ? 1 : -1
            for q in stride(from: 0, to: palmIdx.count, by: 3) {
                let ia = palmIdx[q] * 3, ib = palmIdx[q + 1] * 3, ic = palmIdx[q + 2] * 3
                let u = SIMD3(p[ib] - p[ia], p[ib + 1] - p[ia + 1], p[ib + 2] - p[ia + 2])
                let w = SIMD3(p[ic] - p[ia], p[ic + 1] - p[ia + 1], p[ic + 2] - p[ia + 2])
                var n = SIMD3<Float>(u.y * w.z - u.z * w.y, u.z * w.x - u.x * w.z, u.x * w.y - u.y * w.x)
                n /= max(simd_length(n), 1e-6)
                let off = 0.0075 * sgn
                for i3 in [ia, ib, ic] {
                    v += [p[i3] + n.x * off, p[i3 + 1] + n.y * off, p[i3 + 2] + n.z * off, n.x * sgn, n.y * sgn, n.z * sgn]
                }
            }
        }
        return v
    }

    private func drawHandMesh(_ enc: MTLRenderCommandEncoder, _ mesh: MTLBuffer, _ count: Int, _ inst: [HandInst]) {
        guard !inst.isEmpty else { return }
        enc.setVertexBuffer(mesh, offset: 0, index: 0)
        enc.setVertexBytes(inst, length: inst.count * MemoryLayout<HandInst>.stride, index: 2)
        enc.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: count, instanceCount: inst.count)
    }

    private func drawHands(_ enc: MTLRenderCommandEncoder, _ input: VRFrameInput) {
        let ok = (0..<2).map { input.handValid[$0] && input.handPts[$0].count >= 63 }
        for h in 0..<2 where !ok[h] { ballInit[h] = false }                // mão perdida: a bolinha recomeça
        if !ok[0] && !ok[1] { return }
        var u = HandU(vp: vp, eye: SIMD4(input.head, 1))
        enc.setRenderPipelineState(handPS)
        enc.setVertexBytes(&u, length: MemoryLayout<HandU>.stride, index: 1)
        enc.setFragmentBytes(&u, length: MemoryLayout<HandU>.stride, index: 1)
        let jr = Self.jointR
        for h in 0..<2 where ok[h] {
            let p = input.handPts[h]
            func pt(_ i: Int) -> SIMD3<Float> { SIMD3(p[i * 3], p[i * 3 + 1], p[i * 3 + 2]) }
            let base = h == 0 ? Self.cHandL : Self.cHandR
            let pinch = input.handPinch[h]

            // palma com espessura
            let palm = Self.palmMesh(p)
            let one = [HandInst(model: matrix_identity_float4x4, color: base, p: SIMD4(1, 0, 0, 0))]
            enc.setVertexBytes(palm, length: palm.count * 4, index: 0)
            enc.setVertexBytes(one, length: MemoryLayout<HandInst>.stride, index: 2)
            enc.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: palm.count / 6)

            // ossos dos dedos (afinando) e ossos da palma (mais grossos)
            var cyl: [HandInst] = []
            for b in stride(from: 0, to: Self.bones.count, by: 2) {
                let a0 = Self.bones[b], b0 = Self.bones[b + 1]
                if let m = Self.boneModel(pt(a0), pt(b0), r0: jr[a0]) { cyl.append(HandInst(model: m, color: base, p: SIMD4(jr[b0] / jr[a0], 0, 0, 0))) }
            }
            for b in stride(from: 0, to: Self.palmBones.count, by: 2) {
                if let m = Self.boneModel(pt(Self.palmBones[b]), pt(Self.palmBones[b + 1]), r0: 0.0115) {
                    cyl.append(HandInst(model: m, color: base, p: SIMD4(1, 0, 0, 0)))
                }
            }
            drawHandMesh(enc, handCyl, handCylCount, cyl)

            // articulações (arredondam as dobras), pontas verdes pinçando e a bolinha da pinça
            var sph: [HandInst] = []
            for i in 1..<21 {
                if pinch && (i == 4 || i == 8) { continue }
                if i == 12 || i == 16 || i == 20 { continue }                // pontas já arredondadas pelo afinamento do osso
                sph.append(HandInst(model: Self.sphereModel(pt(i), jr[i] * 1.06), color: base, p: SIMD4(1, 0, 0, 0)))
            }
            if pinch {
                sph.append(HandInst(model: Self.sphereModel(pt(4), jr[4] * 1.25), color: Self.cPinch, p: SIMD4(1, 0, 0, 0)))
                sph.append(HandInst(model: Self.sphereModel(pt(8), jr[8] * 1.25), color: Self.cPinch, p: SIMD4(1, 0, 0, 0)))
            }
            if room.handLasers {                                          // bolinha = cursor, no meio da pinça real
                let target = (pt(4) + pt(8)) / 2
                // suavização da bolinha (tau = pinchSmooth · 0,18 s)
                let bnow = ProcessInfo.processInfo.systemUptime
                let bdt: Float = lastBall == 0 || bnow - lastBall > 0.2 ? 0.016 : min(max(Float(bnow - lastBall), 0.001), 0.1)
                if h == 1 || !ok[1] { lastBall = bnow }
                let tau = pinchSmooth * 0.18
                let ba: Float = tau < 0.003 || !ballInit[h] ? 1 : 1 - exp(-bdt / tau)
                if !ballInit[h] { ballS[h] = target; ballInit[h] = true } else { ballS[h] += (target - ballS[h]) * ba }
                // a bolinha vai de branca a verde conforme a pinça se fecha
                let t: Float = pinch ? 1 : min(max((0.95 - input.handRatio[h]) / (0.95 - 0.40), 0), 1)
                sph.append(HandInst(model: Self.sphereModel(ballS[h], 0.0058 + 0.0014 * t), color: SIMD4(1 - 0.7 * t, 1, 1 - 0.45 * t, 1), p: SIMD4(1, 0, 0, 0)))
            }
            drawHandMesh(enc, handSphere, handSphereCount, sph)
        }
    }

    // ---------- sala (VrRenderer.drawRoom) ----------
    static let floorZ: Float = -2, ceilZ: Float = 3
    static let cWood = SIMD4<Float>(1, 1, 1, 1)
    static let cWall = SIMD4<Float>(0.17, 0.19, 0.30, 1)
    static let cWall2 = SIMD4<Float>(0.22, 0.17, 0.26, 1)
    static let cWhite = SIMD4<Float>(1, 1, 1, 1)
    static let cGlow = SIMD4<Float>(0.25, 0.55, 1, 0.45)
    static let cDark = SIMD4<Float>(0.06, 0.06, 0.08, 1)
    static let cWindowFrame = SIMD4<Float>(0.03, 0.03, 0.04, 1)
    static let cSofa = SIMD4<Float>(0.30, 0.13, 0.14, 1)
    static let cSpeaker = SIMD4<Float>(0.10, 0.10, 0.12, 1)
    static let cConsole = SIMD4<Float>(0.20, 0.12, 0.08, 1)
    static let cLampHead = SIMD4<Float>(1, 0.85, 0.55, 1)
    static let cPole = SIMD4<Float>(0.12, 0.12, 0.14, 1)

    /// Uniformes do ROOM_VS/ROOM_FS: uVP, uModel, uColor, (uMode, uLite, uScale) e uLight.
    struct RoomU { var vp: simd_float4x4; var model: simd_float4x4; var color: SIMD4<Float>; var p: SIMD4<Float>; var light: SIMD4<Float> }

    /// `basis`: eixos u e v escalados (su, sv), normal n e origem t. O quad vai de −0,5 a 0,5.
    public static func basis(_ u: SIMD3<Float>, _ v: SIMD3<Float>, _ n: SIMD3<Float>, _ t: SIMD3<Float>, _ su: Float, _ sv: Float) -> simd_float4x4 {
        simd_float4x4(columns: (SIMD4(u * su, 0), SIMD4(v * sv, 0), SIMD4(n, 0), SIMD4(t, 1)))
    }

    private var roomLight = SIMD4<Float>(0, 2.5, 0.5, 1.7)

    private func quadRoom(_ enc: MTLRenderCommandEncoder, _ m: simd_float4x4, _ c: SIMD4<Float>, _ mode: Float, _ sx: Float, _ sy: Float) {
        var u = RoomU(vp: vp, model: m, color: c, p: SIMD4(mode, lite ? 1 : 0, sx, sy), light: roomLight)
        enc.setRenderPipelineState(roomPS)
        enc.setVertexBytes(&u, length: MemoryLayout<RoomU>.stride, index: 1)
        enc.setFragmentBytes(&u, length: MemoryLayout<RoomU>.stride, index: 1)
        enc.drawPrimitives(type: .triangleStrip, vertexStart: 0, vertexCount: 4)
    }

    private static func shade(_ c: SIMD4<Float>, _ f: Float) -> SIMD4<Float> { SIMD4(c.x * f, c.y * f, c.z * f, c.w) }

    /// Caixa com 5 faces (sem fundo).
    private func box(_ enc: MTLRenderCommandEncoder, _ cx: Float, _ cy: Float, _ cz: Float, _ sx: Float, _ sy: Float, _ sz: Float,
                     _ c: SIMD4<Float>, _ mode: Float = 0) {
        let X = SIMD3<Float>(1, 0, 0), Y = SIMD3<Float>(0, 1, 0), Z = SIMD3<Float>(0, 0, 1)
        quadRoom(enc, Self.basis(X, Y, Z, SIMD3(cx, cy, cz + sz / 2), sx, sy), Self.shade(c, 1.0), mode, sx, sy)
        quadRoom(enc, Self.basis(X, Z, -Y, SIMD3(cx, cy - sy / 2, cz), sx, sz), Self.shade(c, 0.8), mode, sx, sz)
        quadRoom(enc, Self.basis(X, Z, Y, SIMD3(cx, cy + sy / 2, cz), sx, sz), Self.shade(c, 0.55), mode, sx, sz)
        quadRoom(enc, Self.basis(Y, Z, X, SIMD3(cx - sx / 2, cy, cz), sy, sz), Self.shade(c, 0.65), mode, sy, sz)
        quadRoom(enc, Self.basis(Y, Z, -X, SIMD3(cx + sx / 2, cy, cz), sy, sz), Self.shade(c, 0.65), mode, sy, sz)
    }

    private func drawRoom(_ enc: MTLRenderCommandEncoder, _ sc: VRScreen) {
        roomLight = SIMD4(sc.wx, sc.distance - 0.5, sc.wz, 1.7)          // luz da tela iluminando a sala
        let fz = Self.floorZ, cz = Self.ceilZ
        let midZ = (fz + cz) / 2, hZ = cz - fz
        let X = SIMD3<Float>(1, 0, 0), Y = SIMD3<Float>(0, 1, 0), Z = SIMD3<Float>(0, 0, 1)
        // piso de madeira + tapete
        quadRoom(enc, Self.basis(X, Y, Z, SIMD3(0, 0, fz), 10, 10), Self.cWood, 1, 10, 10)
        quadRoom(enc, Self.basis(X, Y, Z, SIMD3(0, 0.3, fz + 0.006), 5.4, 4.2), Self.cWhite, 5, 5.4, 4.2)
        // teto com luminárias embutidas
        quadRoom(enc, Self.basis(X, Y, -Z, SIMD3(0, 0, cz), 10, 10), Self.cDark, 3, 10, 10)
        // paredes (ripadas, rodapé e luz de teto)
        quadRoom(enc, Self.basis(X, Z, -Y, SIMD3(0, 5, midZ), 10, hZ), Self.cWall, 2, 10, hZ)
        quadRoom(enc, Self.basis(X, Z, Y, SIMD3(0, -5, midZ), 10, hZ), Self.cWall, 2, 10, hZ)
        quadRoom(enc, Self.basis(Y, Z, -X, SIMD3(5, 0, midZ), 10, hZ), Self.cWall2, 2, 10, hZ)
        quadRoom(enc, Self.basis(Y, Z, X, SIMD3(-5, 0, midZ), 10, hZ), Self.cWall2, 2, 10, hZ)
        // brilho ambiente atrás da tela
        quadRoom(enc, Self.basis(X, Z, -Y, SIMD3(sc.wx, 4.97, sc.wz), 9.5, 5.0), Self.cGlow, 4, 1, 1)
        // janela noturna (parede leste) e estante (parede oeste)
        quadRoom(enc, Self.basis(Y, Z, -X, SIMD3(4.985, 0.4, 0.7), 5.0, 2.7), Self.cWindowFrame, 8, 1, 1)
        quadRoom(enc, Self.basis(Y, Z, -X, SIMD3(4.97, 0.4, 0.7), 4.8, 2.5), Self.cWhite, 6, 4.8, 2.5)
        quadRoom(enc, Self.basis(Y, Z, X, SIMD3(-4.97, 0.2, 0.4), 7.0, 3.6), Self.cWhite, 7, 7.0, 3.6)
        // móveis
        box(enc, 0, 4.55, fz, 5.2, 0.7, 0.75, Self.cConsole)               // rack da TV
        box(enc, -3.4, 4.5, fz, 0.55, 0.5, 2.3, Self.cSpeaker)             // caixas de som
        box(enc, 3.4, 4.5, fz, 0.55, 0.5, 2.3, Self.cSpeaker)
        box(enc, 0, -3.7, fz, 3.2, 1.0, 0.55, Self.cSofa)                  // sofá atrás
        box(enc, 0, -4.15, fz + 0.55, 3.2, 0.25, 0.75, Self.cSofa)
        box(enc, -1.55, -3.7, fz + 0.55, 0.25, 1.0, 0.3, Self.cSofa)
        box(enc, 1.55, -3.7, fz + 0.55, 0.25, 1.0, 0.3, Self.cSofa)
        // abajures de piso
        for sx: Float in [-4.3, 4.3] {
            box(enc, sx, 3.6, fz, 0.07, 0.07, 2.1, Self.cPole)
            box(enc, sx, 3.6, fz + 2.1, 0.38, 0.38, 0.38, Self.cLampHead, 8)
        }
    }

    /// Esfera unitária leve (VrRenderer `buildSphere`: 6 × 8), posição + normal por vértice.
    public static func buildSphere(lat: Int = 6, lon: Int = 8) -> [Float] {
        func p(_ i: Int, _ j: Int) -> SIMD3<Float> {
            let th = Float.pi * Float(i) / Float(lat), ph = 2 * Float.pi * Float(j) / Float(lon)
            return SIMD3(sin(th) * cos(ph), sin(th) * sin(ph), cos(th))
        }
        var v: [Float] = []
        for i in 0..<lat { for j in 0..<lon {
            let p00 = p(i, j), p10 = p(i + 1, j), p01 = p(i, j + 1), p11 = p(i + 1, j + 1)
            for q in [p00, p10, p01, p10, p11, p01] { v += [q.x, q.y, q.z, q.x, q.y, q.z] }
        } }
        return v
    }

    /// Cilindro unitário de 8 lados, de z = 0 a z = 1 (VrRenderer `buildCylinder`), posição + normal por vértice.
    public static func buildCylinder(sides: Int = 8) -> [Float] {
        var v: [Float] = []
        func put(_ c: Float, _ s: Float, _ z: Float) { v += [c, s, z, c, s, 0] }
        for i in 0..<sides {
            let t0 = 2 * Float.pi * Float(i) / Float(sides), t1 = 2 * Float.pi * Float(i + 1) / Float(sides)
            let c0 = cos(t0), s0 = sin(t0), c1 = cos(t1), s1 = sin(t1)
            put(c0, s0, 0); put(c1, s1, 0); put(c0, s0, 1)
            put(c1, s1, 0); put(c1, s1, 1); put(c0, s0, 1)
        }
        return v
    }
}

public enum VRShaders {
    public static let source = """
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

    // Sala (VrRenderer.ROOM_VS / ROOM_FS): quad de −0,5 a 0,5 com uModel; padrões procedurais por modo.
    struct RoomU { float4x4 vp; float4x4 model; float4 color; float4 p; float4 light; };
    struct ROut { float4 pos [[position]]; float2 vPos; float3 w; };
    vertex ROut vr_room_v(uint id [[vertex_id]], constant RoomU& u [[buffer(1)]]) {
        float2 q = float2((id & 1) ? 0.5 : -0.5, (id & 2) ? 0.5 : -0.5);
        float4 w = u.model * float4(q, 0.0, 1.0);
        ROut o; o.vPos = q; o.w = w.xyz; o.pos = u.vp * w; return o;
    }
    inline float rhash(float2 p) { return fract(sin(dot(p, float2(127.1, 311.7))) * 43758.5453); }
    fragment float4 vr_room_f(ROut i [[stage_in]], constant RoomU& u [[buffer(1)]]) {
        float2 vPos = i.vPos; float3 vW = i.w;
        float2 m = (vPos + 0.5) * u.p.zw;
        float3 col = u.color.rgb;
        float alpha = u.color.a;
        int mode = int(u.p.x + 0.5);
        if (mode == 8) return u.color;
        if (mode == 4) {                                   // brilho radial (ambilight)
            float r = length(vPos * 2.0);
            float a = pow(clamp(1.0 - r, 0.0, 1.0), 2.0) * u.color.a;
            return float4(u.color.rgb, a);
        }
        if (u.p.y > 0.5) {                                 // modo leve: cores lisas, sem padrões procedurais
            float3 b = u.color.rgb;
            if (mode == 1) b = float3(0.30, 0.18, 0.10);
            else if (mode == 5) b = float3(0.16, 0.20, 0.38);
            else if (mode == 6) return float4(0.04, 0.06, 0.16, 1.0);
            else if (mode == 7) b = float3(0.22, 0.14, 0.09);
            else if (mode == 3) b = float3(0.07, 0.07, 0.09);
            float3 dv0 = vW - u.light.xyz;
            float lt = u.light.w / (1.0 + 0.18 * dot(dv0, dv0));
            return float4(b * (0.42 + lt * float3(0.75, 0.90, 1.10)), alpha);
        }
        if (mode == 6) {                                   // janela noturna com cidade
            float3 sky = mix(float3(0.10, 0.12, 0.30), float3(0.01, 0.02, 0.08), vPos.y + 0.5);
            float stars = step(0.993, rhash(floor(m * 45.0))) * step(0.0, vPos.y);
            sky += float3(stars);
            float col_i = floor(m.x * 3.0);
            float bh = -0.5 + 0.12 + 0.32 * rhash(float2(col_i, 3.0));
            if (vPos.y < bh) {
                float2 cell = floor(m * float2(14.0, 9.0));
                float2 f = fract(m * float2(14.0, 9.0));
                float lit = step(0.55, rhash(cell)) * step(0.2, f.x) * step(f.x, 0.8) * step(0.25, f.y) * step(f.y, 0.75);
                sky = float3(0.015, 0.015, 0.04) + lit * float3(1.0, 0.82, 0.45);
            }
            float d = abs(fract(vPos.x * 3.0) - 0.5);
            if (d > 0.485 || abs(vPos.y) < 0.012) sky = float3(0.02);
            return float4(sky, 1.0);
        }
        if (mode == 1) {                                   // piso de madeira
            float pw = 0.2;
            float pi_ = floor(m.x / pw);
            float off = rhash(float2(pi_, 1.0)) * 1.7;
            float seg = floor((m.y + off) / 1.6);
            float h = rhash(float2(pi_, seg));
            col = mix(float3(0.20, 0.11, 0.06), float3(0.38, 0.23, 0.12), h);
            float grain = 0.5 + 0.5 * sin(m.x * 60.0 + h * 20.0 + sin(m.y * 4.0 + h * 9.0) * 2.0);
            col *= 0.88 + 0.22 * grain;
            float seam = step(fract(m.x / pw), 0.02);
            float joint = step(fract((m.y + off) / 1.6), 0.005);
            col *= 1.0 - 0.55 * max(seam, joint);
        } else if (mode == 5) {                            // tapete
            float2 q = abs(vPos) * 2.0;
            float edge = max(q.x, q.y);
            float border = step(0.90, edge);
            float border2 = step(0.82, edge) - border;
            col = mix(float3(0.10, 0.15, 0.32), float3(0.30, 0.12, 0.15), border2);
            float dm = q.x + q.y;
            float pat = step(0.5, fract(dm * 4.0));
            col = mix(col, col * 1.45, pat * (1.0 - border - border2));
            col = mix(col, float3(0.78, 0.62, 0.36), border);
        } else if (mode == 3) {                            // teto com luminárias
            float2 f = fract(m / 2.5);
            float inside = step(0.3, f.x) * step(f.x, 0.7) * step(0.3, f.y) * step(f.y, 0.7);
            if (inside > 0.5) return float4(1.0, 0.93, 0.80, 1.0);
            col = float3(0.05, 0.05, 0.07);
        } else if (mode == 2) {                            // parede ripada + rodapé + luz de teto
            float f = fract(m.x / 0.16);
            float slat = smoothstep(0.0, 0.2, f) * smoothstep(1.0, 0.8, f);
            col *= 0.55 + 0.6 * slat;
            if (vW.z < -1.8) col = float3(0.05, 0.05, 0.07);
            if (vW.z > 2.86) {
                float wv = 0.65 + 0.35 * sin(vW.x * 1.2 + vW.y * 1.2);
                return float4(float3(0.30, 0.50, 1.0) * wv, 1.0);
            }
        } else if (mode == 7) {                            // estante com livros
            float rows = 6.0;
            float ry = (vPos.y + 0.5) * rows;
            float row = floor(ry);
            float fy = fract(ry);
            float bx = m.x * 7.0;
            float bi = floor(bx);
            float bw = fract(bx);
            float h = rhash(float2(bi, row));
            float3 book = 0.30 + 0.65 * float3(rhash(float2(bi, row + 1.0)), rhash(float2(bi, row + 2.0)), rhash(float2(bi, row + 3.0)));
            float bookH = 0.50 + 0.42 * h;
            col = float3(0.04, 0.03, 0.025);
            if (fy > 0.07 && fy < 0.07 + bookH * 0.9 && bw > 0.08 && bw < 0.92) col = book;
            if (fy < 0.07) col = float3(0.30, 0.19, 0.10);
        }
        // luz da tela iluminando a sala
        float3 dv = vW - u.light.xyz;
        float lit = u.light.w / (1.0 + 0.18 * dot(dv, dv));
        col = col * (0.42 + lit * float3(0.75, 0.90, 1.10));
        return float4(col, alpha);
    }

    // Mãos (VrRenderer.HAND_VS / HAND_FS): uModel por instância, uTaper afina o osso em direção à ponta, luz + contorno.
    struct HandU { float4x4 vp; float4 eye; };
    struct HandInst { float4x4 model; float4 color; float4 p; };
    struct HOut { float4 pos [[position]]; float3 n; float3 w; float4 c; };
    vertex HOut vr_hand_v(const device float* v [[buffer(0)]], constant HandU& u [[buffer(1)]],
                          const device HandInst* inst [[buffer(2)]], uint id [[vertex_id]], uint iid [[instance_id]]) {
        uint b = id * 6;
        float3 a = float3(v[b], v[b + 1], v[b + 2]);
        float3 nr = float3(v[b + 3], v[b + 4], v[b + 5]);
        HandInst I = inst[iid];
        float k = mix(1.0, I.p.x, clamp(a.z, 0.0, 1.0));
        float4 w = I.model * float4(a.xy * k, a.z, 1.0);
        HOut o; o.w = w.xyz; o.n = (I.model * float4(nr, 0.0)).xyz; o.pos = u.vp * w; o.c = I.color; return o;
    }
    fragment float4 vr_hand_f(HOut i [[stage_in]], constant HandU& u [[buffer(1)]]) {
        float3 n = normalize(i.n);
        float3 v = normalize(u.eye.xyz - i.w);
        if (dot(n, v) < 0.0) n = -n;
        float3 l = normalize(float3(0.3, -0.5, 0.8));
        float diff = 0.42 + 0.58 * max(dot(n, l), 0.0);
        float rim = pow(1.0 - clamp(dot(n, v), 0.0, 1.0), 2.5);
        float3 col = i.c.rgb * diff + float3(0.35, 0.70, 1.0) * rim * 0.65;
        return float4(col, i.c.a);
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

    // Câmera em tamanho real (repo privado): retângulo r (centro, meia largura/altura em NDC); flip = −1 gira 180°.
    vertex VOut vr_cam_v(uint id [[vertex_id]], constant float4& r [[buffer(0)]], constant float& flip [[buffer(1)]]) {
        float2 p = float2((id & 1) ? 1.0 : -1.0, (id & 2) ? -1.0 : 1.0);
        float2 q = p * flip;
        VOut o; o.pos = float4(r.xy + p * r.zw, 0.999, 1.0); o.uv = float2(q.x * 0.5 + 0.5, 0.5 - q.y * 0.5); o.c = float4(1); return o;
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
