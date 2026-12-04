import Accelerate
import CoreVideo
import Foundation

/// Quadro copiado da câmera para o rastreador de mãos (`HandTracker.Job` do Android). Os planos Y e CbCr já vêm
/// REDUZIDOS para a resolução de inferência, copiados do buffer da câmera na hora da entrega: o `CVPixelBuffer` do
/// ARKit/AVFoundation não fica retido (reter quadros faz o ARKit degradar o rastreamento).
public final class HandFrameJob {
    public private(set) var width = 0            // tamanho da imagem reduzida (orientação nativa do sensor)
    public private(set) var height = 0
    public private(set) var fullRange = true
    private(set) var y: UnsafeMutableRawPointer?
    private(set) var cbcr: UnsafeMutableRawPointer?
    private var yCap = 0
    private var cCap = 0
    /// Rotação horária (0/90/180/270) para deixar a imagem em pé.
    public var rotation = 0
    /// Tamanho da imagem que vai ao MediaPipe (depois de girar).
    public var outputWidth: Int { rotation == 90 || rotation == 270 ? height : width }
    public var outputHeight: Int { rotation == 90 || rotation == 270 ? width : height }
    /// Intrínsecos da imagem NATIVA (antes de reduzir e girar) e o tamanho dela.
    public var camera = HandCameraModel(fx: 0, fy: 0, cx: 0, cy: 0)
    public var nativeWidth = 0
    public var nativeHeight = 0
    public var pose = ScenePose.identity
    /// Instante da captura (s, `systemUptime`) e instante da entrega ao rastreador.
    public var timestamp = 0.0
    public var submitted = 0.0

    public init() {}

    deinit { free(y); free(cbcr) }

    private func ensure(width w: Int, height h: Int) {
        width = w; height = h
        let ys = w * h, cs = (w / 2) * (h / 2) * 2
        if ys > yCap { free(y); y = malloc(ys); yCap = ys }
        if cs > cCap { free(cbcr); cbcr = malloc(cs); cCap = cs }
    }

    /// Copia o quadro reduzindo para `targetWidth` de largura (mantém a proporção; dimensões pares). Devolve false se
    /// o formato não for YCbCr 4:2:0 biplanar (o que o ARKit e a `AVCaptureVideoDataOutput` configurada entregam).
    public func copy(from pb: CVPixelBuffer, targetWidth: Int) -> Bool {
        let fmt = CVPixelBufferGetPixelFormatType(pb)
        guard fmt == kCVPixelFormatType_420YpCbCr8BiPlanarFullRange || fmt == kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange,
              CVPixelBufferGetPlaneCount(pb) == 2 else { return false }
        fullRange = fmt == kCVPixelFormatType_420YpCbCr8BiPlanarFullRange
        let sw = CVPixelBufferGetWidthOfPlane(pb, 0), sh = CVPixelBufferGetHeightOfPlane(pb, 0)
        guard sw > 0, sh > 0 else { return false }
        let tw = max(2, min(targetWidth, sw) & ~1)
        let th = max(2, (sh * tw / sw) & ~1)
        nativeWidth = sw; nativeHeight = sh
        ensure(width: tw, height: th)
        CVPixelBufferLockBaseAddress(pb, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(pb, .readOnly) }
        guard let sy = CVPixelBufferGetBaseAddressOfPlane(pb, 0), let sc = CVPixelBufferGetBaseAddressOfPlane(pb, 1) else { return false }
        var srcY = vImage_Buffer(data: sy, height: vImagePixelCount(sh), width: vImagePixelCount(sw),
                                 rowBytes: CVPixelBufferGetBytesPerRowOfPlane(pb, 0))
        var dstY = vImage_Buffer(data: y, height: vImagePixelCount(th), width: vImagePixelCount(tw), rowBytes: tw)
        var srcC = vImage_Buffer(data: sc, height: vImagePixelCount(CVPixelBufferGetHeightOfPlane(pb, 1)),
                                 width: vImagePixelCount(CVPixelBufferGetWidthOfPlane(pb, 1)),
                                 rowBytes: CVPixelBufferGetBytesPerRowOfPlane(pb, 1))
        var dstC = vImage_Buffer(data: cbcr, height: vImagePixelCount(th / 2), width: vImagePixelCount(tw / 2), rowBytes: tw)
        if sw == tw && sh == th {
            guard vImageCopyBuffer(&srcY, &dstY, 1, vImage_Flags(kvImageNoFlags)) == kvImageNoError,
                  vImageCopyBuffer(&srcC, &dstC, 2, vImage_Flags(kvImageNoFlags)) == kvImageNoError else { return false }
            return true
        }
        guard vImageScale_Planar8(&srcY, &dstY, nil, vImage_Flags(kvImageNoFlags)) == kvImageNoError,
              vImageScale_CbCr8(&srcC, &dstC, nil, vImage_Flags(kvImageNoFlags)) == kvImageNoError else { return false }
        return true
    }

    /// Intrínsecos da imagem que vai ao MediaPipe (reduzida e girada em pé), como HandTracker.process 658-669.
    public var inferenceCamera: HandCameraModel {
        let s = nativeWidth > 0 ? Float(width) / Float(nativeWidth) : 1
        return camera.scaled(s).rotated(rotation, w: Float(width), h: Float(height))
    }
}

/// YCbCr reduzido → BGRA em pé num `CVPixelBuffer` reaproveitado (entrada do `MPImage`). Roda na thread das mãos.
/// Mesma conversão BT.601 do Android (`convert`: rv = 1436·V/1024, …), feita pelo vImage.
final class HandImageConverter {
    private var pool: CVPixelBufferPool?
    private var poolSize = (0, 0)
    private var temp: UnsafeMutableRawPointer?
    private var tempCap = 0
    private var info = vImage_YpCbCrToARGB()
    private var infoFull: Bool?

    deinit { free(temp) }

    private func prepare(fullRange: Bool) -> Bool {
        if infoFull == fullRange { return true }
        var range = fullRange
            ? vImage_YpCbCrPixelRange(Yp_bias: 0, CbCr_bias: 128, YpRangeMax: 255, CbCrRangeMax: 255, YpMax: 255, YpMin: 0, CbCrMax: 255, CbCrMin: 0)
            : vImage_YpCbCrPixelRange(Yp_bias: 16, CbCr_bias: 128, YpRangeMax: 235, CbCrRangeMax: 240, YpMax: 235, YpMin: 16, CbCrMax: 240, CbCrMin: 16)
        let e = vImageConvert_YpCbCrToARGB_GenerateConversion(kvImage_YpCbCrToARGBMatrix_ITU_R_601_4, &range, &info,
                                                              kvImage420Yp8_CbCr8, kvImageARGB8888, vImage_Flags(kvImageNoFlags))
        guard e == kvImageNoError else { return false }
        infoFull = fullRange
        return true
    }

    private func buffer(width w: Int, height h: Int) -> CVPixelBuffer? {
        if pool == nil || poolSize != (w, h) {
            let attrs: [String: Any] = [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
                                        kCVPixelBufferWidthKey as String: w, kCVPixelBufferHeightKey as String: h,
                                        kCVPixelBufferIOSurfacePropertiesKey as String: [:],
                                        kCVPixelBufferMetalCompatibilityKey as String: true]
            var p: CVPixelBufferPool?
            CVPixelBufferPoolCreate(nil, [kCVPixelBufferPoolMinimumBufferCountKey as String: 2] as CFDictionary, attrs as CFDictionary, &p)
            pool = p; poolSize = (w, h)
        }
        guard let pool = pool else { return nil }
        var out: CVPixelBuffer?
        CVPixelBufferPoolCreatePixelBuffer(nil, pool, &out)
        return out
    }

    /// Converte o quadro para BGRA, já girado. nil em caso de erro.
    func convert(_ j: HandFrameJob) -> CVPixelBuffer? {
        guard j.width > 0, j.height > 0, let yp = j.y, let cp = j.cbcr, prepare(fullRange: j.fullRange) else { return nil }
        let w = j.width, h = j.height
        guard let out = buffer(width: j.outputWidth, height: j.outputHeight) else { return nil }
        CVPixelBufferLockBaseAddress(out, [])
        defer { CVPixelBufferUnlockBaseAddress(out, []) }
        guard let base = CVPixelBufferGetBaseAddress(out) else { return nil }
        var srcY = vImage_Buffer(data: yp, height: vImagePixelCount(h), width: vImagePixelCount(w), rowBytes: w)
        var srcC = vImage_Buffer(data: cp, height: vImagePixelCount(h / 2), width: vImagePixelCount(w / 2), rowBytes: w)
        var dst = vImage_Buffer(data: base, height: vImagePixelCount(j.outputHeight), width: vImagePixelCount(j.outputWidth),
                                rowBytes: CVPixelBufferGetBytesPerRow(out))
        let bgra: [UInt8] = [3, 2, 1, 0]          // ARGB → BGRA
        if j.rotation != 0 {
            let need = w * h * 4
            if need > tempCap { free(temp); temp = malloc(need); tempCap = need }
            var tmp = vImage_Buffer(data: temp, height: vImagePixelCount(h), width: vImagePixelCount(w), rowBytes: w * 4)
            guard vImageConvert_420Yp8_CbCr8ToARGB8888(&srcY, &srcC, &tmp, &info, bgra, 255, vImage_Flags(kvImageNoFlags)) == kvImageNoError
            else { return nil }
            var black: [UInt8] = [0, 0, 0, 255]
            let c: Int
            switch j.rotation {
            case 90: c = kRotate90DegreesClockwise
            case 270: c = kRotate270DegreesClockwise
            default: c = kRotate180DegreesClockwise
            }
            guard vImageRotate90_ARGB8888(&tmp, &dst, UInt8(c), &black, vImage_Flags(kvImageNoFlags)) == kvImageNoError
            else { return nil }
        } else {
            guard vImageConvert_420Yp8_CbCr8ToARGB8888(&srcY, &srcC, &dst, &info, bgra, 255, vImage_Flags(kvImageNoFlags)) == kvImageNoError
            else { return nil }
        }
        return out
    }
}
