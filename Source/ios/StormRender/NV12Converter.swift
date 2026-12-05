import Accelerate
import CoreGraphics
import CoreVideo

/// Desenho em CoreGraphics → NV12 (420v) BT.709 de faixa de vídeo, o mesmo formato do Moonlight (`VRRenderer.setVideo`).
/// Usado pelo que a Sala põe na telona sem ser o PC: navegador, tela inicial da telona.
public final class NV12Converter {
    public let width: Int, height: Int
    private var pool: CVPixelBufferPool?
    private var convInfo = vImage_ARGBToYpCbCr()

    public init(width: Int, height: Int) {
        self.width = width; self.height = height
        var range = vImage_YpCbCrPixelRange(Yp_bias: 16, CbCr_bias: 128, YpRangeMax: 235, CbCrRangeMax: 240,
                                            YpMax: 235, YpMin: 16, CbCrMax: 240, CbCrMin: 16)
        vImageConvert_ARGBToYpCbCr_GenerateConversion(kvImage_ARGBToYpCbCrMatrix_ITU_R_709_2, &range, &convInfo,
                                                      kvImageARGB8888, kvImage420Yp8_CbCr8, vImage_Flags(kvImageNoFlags))
    }

    /// `draw` recebe um contexto BGRA de `width × height` com a origem no canto de cima (y para baixo), já pintado de branco.
    public func render(_ draw: (CGContext) -> Void) -> CVPixelBuffer? {
        let w = width, h = height
        if pool == nil {
            let attrs: [String: Any] = [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange,
                                        kCVPixelBufferWidthKey as String: w, kCVPixelBufferHeightKey as String: h,
                                        kCVPixelBufferMetalCompatibilityKey as String: true,
                                        kCVPixelBufferIOSurfacePropertiesKey as String: [:]]
            CVPixelBufferPoolCreate(nil, nil, attrs as CFDictionary, &pool)
        }
        guard let pool = pool else { return nil }
        var out: CVPixelBuffer?
        CVPixelBufferPoolCreatePixelBuffer(nil, pool, &out)
        guard let pb = out else { return nil }
        let rowBytes = w * 4
        var bgra = [UInt8](repeating: 255, count: rowBytes * h)
        let ok: Bool = bgra.withUnsafeMutableBytes { raw in
            guard let ctx = CGContext(data: raw.baseAddress, width: w, height: h, bitsPerComponent: 8, bytesPerRow: rowBytes,
                                      space: CGColorSpaceCreateDeviceRGB(),
                                      bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)
            else { return false }
            ctx.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 1)); ctx.fill(CGRect(x: 0, y: 0, width: w, height: h))
            ctx.translateBy(x: 0, y: CGFloat(h)); ctx.scaleBy(x: 1, y: -1)
            draw(ctx)
            return true
        }
        guard ok else { return nil }
        CVPixelBufferLockBaseAddress(pb, [])
        defer { CVPixelBufferUnlockBaseAddress(pb, []) }
        let err: vImage_Error = bgra.withUnsafeMutableBytes { raw in
            var src = vImage_Buffer(data: raw.baseAddress, height: vImagePixelCount(h), width: vImagePixelCount(w), rowBytes: rowBytes)
            var yp = vImage_Buffer(data: CVPixelBufferGetBaseAddressOfPlane(pb, 0), height: vImagePixelCount(h), width: vImagePixelCount(w),
                                   rowBytes: CVPixelBufferGetBytesPerRowOfPlane(pb, 0))
            var cbcr = vImage_Buffer(data: CVPixelBufferGetBaseAddressOfPlane(pb, 1), height: vImagePixelCount(h / 2), width: vImagePixelCount(w / 2),
                                     rowBytes: CVPixelBufferGetBytesPerRowOfPlane(pb, 1))
            var perm: [UInt8] = [3, 2, 1, 0]                                   // BGRA na memória → ARGB
            return vImageConvert_ARGB8888To420Yp8_CbCr8(&src, &yp, &cbcr, &convInfo, &perm, vImage_Flags(kvImageNoFlags))
        }
        return err == kvImageNoError ? pb : nil
    }

    /// Imagem inteira esticada no quadro (o snapshot do navegador).
    public func render(image: CGImage) -> CVPixelBuffer? {
        render { ctx in
            ctx.interpolationQuality = .medium
            // o contexto está de cabeça para baixo (y para baixo): desvira só para desenhar a imagem
            ctx.saveGState()
            ctx.translateBy(x: 0, y: CGFloat(height)); ctx.scaleBy(x: 1, y: -1)
            ctx.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
            ctx.restoreGState()
        }
    }
}
