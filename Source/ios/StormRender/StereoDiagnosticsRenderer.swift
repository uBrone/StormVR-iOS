import Foundation
import Metal
import MetalKit
import simd

/// Pose da cabeça para o desenho, nos eixos do SteamVR (x direita, y cima, −z frente), em metros a partir do CHÃO.
public struct RenderHeadPose: Equatable {
    public var orientation: simd_quatf
    public var position: SIMD3<Float>
    public init(orientation: simd_quatf, position: SIMD3<Float>) { self.orientation = orientation; self.position = position }
}

/// Renderizador estéreo MÍNIMO, só para diagnosticar o rastreamento (Fase 4). Não é o pipeline VR (Fase 7): sem
/// correção de lente, sem timewarp, sem vídeo.
///
/// Cena fixa no mundo (mesmos eixos do SteamVR, chão em y = 0, cabeça em y = altura + posição):
/// - grade no chão a cada 0,5 m, com as linhas x = 0 e z = 0 mais claras;
/// - eixos na origem do chão: vermelho = +x (direita), verde = +y (cima), azul = −z (FRENTE);
/// - cubos de 30 cm na altura dos olhos, a 2 m: AZUL na frente, VERMELHO à direita, AMARELO à esquerda,
///   MAGENTA atrás; um cubo VERDE alto acima da frente.
/// Depois de recentralizar olhando para a frente, o cubo azul fica no centro e o vermelho à direita. Se aparecer
/// trocado ou girando ao contrário do movimento, algum eixo está invertido.
public final class StereoDiagnosticsRenderer: NSObject, MTKViewDelegate {
    public static let shaderSource = """
    #include <metal_stdlib>
    using namespace metal;
    struct Vtx { packed_float3 p; packed_float4 c; };
    struct Out { float4 pos [[position]]; float4 c; };
    vertex Out storm_v(const device Vtx* v [[buffer(0)]], constant float4x4& mvp [[buffer(1)]], uint id [[vertex_id]]) {
        Out o; o.pos = mvp * float4(float3(v[id].p), 1.0); o.c = float4(v[id].c); return o;
    }
    fragment float4 storm_f(Out i [[stage_in]]) { return i.c; }
    """

    /// Distância entre os olhos (m). Padrão do driver (`ipd` 0,063, driver.cpp).
    public var ipd: Float = 0.063
    /// Campo de visão vertical de cada olho (graus).
    public var fovYDegrees: Float = 80
    /// Altura da cabeça quando a posição é zero (m). Padrão do driver: `user_height` 1,65.
    public var userHeight: Float = 1.65
    /// Pose atual (lida a cada quadro na thread principal; deve ser barata).
    public var poseProvider: () -> RenderHeadPose? = { nil }
    public private(set) var framesDrawn: UInt64 = 0

    private let device: MTLDevice
    private let queue: MTLCommandQueue
    private let pipeline: MTLRenderPipelineState
    private let depth: MTLDepthStencilState
    private let lines: MTLBuffer
    private let lineCount: Int
    private let tris: MTLBuffer
    private let triCount: Int

    public init?(view: MTKView) {
        guard let dev = view.device ?? MTLCreateSystemDefaultDevice(), let q = dev.makeCommandQueue() else { return nil }
        view.device = dev
        view.colorPixelFormat = .bgra8Unorm
        view.depthStencilPixelFormat = .depth32Float
        view.clearColor = MTLClearColor(red: 0.04, green: 0.05, blue: 0.08, alpha: 1)
        view.preferredFramesPerSecond = 60
        guard let lib = try? dev.makeLibrary(source: Self.shaderSource, options: nil),
              let vf = lib.makeFunction(name: "storm_v"), let ff = lib.makeFunction(name: "storm_f") else { return nil }
        let pd = MTLRenderPipelineDescriptor()
        pd.vertexFunction = vf; pd.fragmentFunction = ff
        pd.colorAttachments[0].pixelFormat = view.colorPixelFormat
        pd.depthAttachmentPixelFormat = view.depthStencilPixelFormat
        guard let ps = try? dev.makeRenderPipelineState(descriptor: pd) else { return nil }
        let dd = MTLDepthStencilDescriptor()
        dd.depthCompareFunction = .less; dd.isDepthWriteEnabled = true
        guard let ds = dev.makeDepthStencilState(descriptor: dd) else { return nil }
        let scene = Self.buildScene()
        guard let lb = dev.makeBuffer(bytes: scene.lines, length: scene.lines.count * 4, options: .storageModeShared),
              let tb = dev.makeBuffer(bytes: scene.tris, length: scene.tris.count * 4, options: .storageModeShared) else { return nil }
        device = dev; queue = q; pipeline = ps; depth = ds
        lines = lb; lineCount = scene.lines.count / 7
        tris = tb; triCount = scene.tris.count / 7
        super.init()
        view.delegate = self
    }

    public func mtkView(_ view: MTKView, drawableSizeWillChange size: CGSize) {}

    public func draw(in view: MTKView) {
        guard let rpd = view.currentRenderPassDescriptor, let drawable = view.currentDrawable,
              let cb = queue.makeCommandBuffer(), let enc = cb.makeRenderCommandEncoder(descriptor: rpd) else { return }
        let pose = poseProvider() ?? RenderHeadPose(orientation: simd_quatf(ix: 0, iy: 0, iz: 0, r: 1), position: .zero)
        let w = Double(view.drawableSize.width), h = Double(view.drawableSize.height)
        enc.setRenderPipelineState(pipeline)
        enc.setDepthStencilState(depth)
        let eyeW = w / 2
        let proj = Self.perspective(fovY: fovYDegrees * .pi / 180, aspect: Float(eyeW / max(h, 1)), near: 0.05, far: 50)
        for eye in 0..<2 {
            enc.setViewport(MTLViewport(originX: Double(eye) * eyeW, originY: 0, width: eyeW, height: h, znear: 0, zfar: 1))
            let offset = (eye == 0 ? -0.5 : 0.5) * ipd
            var mvp = proj * Self.view(pose: pose, eyeOffset: offset, userHeight: userHeight)
            enc.setVertexBytes(&mvp, length: MemoryLayout<simd_float4x4>.size, index: 1)
            enc.setVertexBuffer(tris, offset: 0, index: 0)
            enc.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: triCount)
            enc.setVertexBuffer(lines, offset: 0, index: 0)
            enc.drawPrimitives(type: .line, vertexStart: 0, vertexCount: lineCount)
        }
        enc.endEncoding()
        cb.present(drawable)
        cb.commit()
        framesDrawn &+= 1
    }

    // MARK: matemática (pura, testável)

    /// Matriz de view de um olho: inversa de `T(cabeça) · R(q) · T(olho)`.
    public static func view(pose: RenderHeadPose, eyeOffset: Float, userHeight: Float) -> simd_float4x4 {
        let headPos = pose.position + SIMD3<Float>(0, userHeight, 0)
        let r = simd_float4x4(pose.orientation)
        var t = matrix_identity_float4x4
        t.columns.3 = SIMD4<Float>(headPos.x, headPos.y, headPos.z, 1)
        var e = matrix_identity_float4x4
        e.columns.3 = SIMD4<Float>(eyeOffset, 0, 0, 1)
        return (t * r * e).inverse
    }

    /// Projeção perspectiva destra com z de recorte em 0…1 (Metal); a câmera olha para −z.
    public static func perspective(fovY: Float, aspect: Float, near: Float, far: Float) -> simd_float4x4 {
        let ys = 1 / tan(fovY / 2), xs = ys / aspect, zs = far / (near - far)
        return simd_float4x4(columns: (SIMD4<Float>(xs, 0, 0, 0), SIMD4<Float>(0, ys, 0, 0),
                                       SIMD4<Float>(0, 0, zs, -1), SIMD4<Float>(0, 0, zs * near, 0)))
    }

    // MARK: cena

    static func buildScene() -> (lines: [Float], tris: [Float]) {
        var l: [Float] = []
        func line(_ a: SIMD3<Float>, _ b: SIMD3<Float>, _ c: SIMD4<Float>) {
            l += [a.x, a.y, a.z, c.x, c.y, c.z, c.w, b.x, b.y, b.z, c.x, c.y, c.z, c.w]
        }
        let grey = SIMD4<Float>(0.35, 0.38, 0.45, 1), bright = SIMD4<Float>(0.7, 0.72, 0.8, 1)
        var k: Float = -5
        while k <= 5.001 {
            let c = abs(k) < 0.001 ? bright : grey
            line(SIMD3(k, 0, -5), SIMD3(k, 0, 5), c)
            line(SIMD3(-5, 0, k), SIMD3(5, 0, k), c)
            k += 0.5
        }
        line(SIMD3(0, 0.01, 0), SIMD3(1, 0.01, 0), SIMD4(1, 0.2, 0.2, 1))      // +x direita
        line(SIMD3(0, 0.01, 0), SIMD3(0, 1, 0), SIMD4(0.2, 1, 0.3, 1))         // +y cima
        line(SIMD3(0, 0.01, 0), SIMD3(0, 0.01, -1), SIMD4(0.3, 0.5, 1, 1))     // −z frente

        var t: [Float] = []
        func cube(_ c: SIMD3<Float>, _ s: Float, _ col: SIMD4<Float>) {
            let h = s / 2
            let p = [SIMD3<Float>(-h, -h, -h), SIMD3(h, -h, -h), SIMD3(h, h, -h), SIMD3(-h, h, -h),
                     SIMD3(-h, -h, h), SIMD3(h, -h, h), SIMD3(h, h, h), SIMD3(-h, h, h)].map { $0 + c }
            let faces: [(Int, Int, Int, Int, Float)] = [(0, 1, 2, 3, 0.7), (5, 4, 7, 6, 1.0), (4, 0, 3, 7, 0.8),
                                                        (1, 5, 6, 2, 0.85), (3, 2, 6, 7, 0.95), (4, 5, 1, 0, 0.6)]
            for (a, b, cc, d, shade) in faces {
                let col2 = SIMD4<Float>(col.x * shade, col.y * shade, col.z * shade, 1)
                for i in [a, b, cc, a, cc, d] { t += [p[i].x, p[i].y, p[i].z, col2.x, col2.y, col2.z, col2.w] }
            }
        }
        cube(SIMD3(0, 1.6, -2), 0.3, SIMD4(0.25, 0.45, 1, 1))     // frente: azul
        cube(SIMD3(2, 1.6, 0), 0.3, SIMD4(1, 0.25, 0.25, 1))      // direita: vermelho
        cube(SIMD3(-2, 1.6, 0), 0.3, SIMD4(1, 0.9, 0.2, 1))       // esquerda: amarelo
        cube(SIMD3(0, 1.6, 2), 0.3, SIMD4(0.9, 0.3, 0.9, 1))      // atrás: magenta
        cube(SIMD3(0, 3.0, -1.5), 0.3, SIMD4(0.3, 1, 0.4, 1))     // alto, acima da frente: verde
        return (l, t)
    }
}
