import CoreGraphics
import CoreText
import CoreVideo
import Foundation

/// Apps que podem aparecer na telona da Sala (`object TvApp` do TvApps.kt).
public enum VRTvApp: Int { case home = 0, browser, moonlight, saber, apps }

/// Home da "TV" (`class TvHome` do TvApps.kt): fundo em degradê, "StormVR", "Escolha o que abrir na tela" e uma peça por app.
/// O Android monta a tela com views num display virtual de 1600 × 900 (`unit` = 900 px); aqui as mesmas medidas viram
/// retângulos em pixels da telona, desenhados uma vez e mostrados como imagem.
public struct VRTvHome {
    public static let w = Int(VRScreen.texW), h = Int(VRScreen.texH)
    /// Peças na ordem do original.
    public static let tiles: [(app: VRTvApp, icon: String, name: String)] = [
        (.browser, "🌐", "Navegador"), (.moonlight, "🖥", "Moonlight"), (.saber, "⚔", "StormSaber"), (.apps, "📱", "Apps")]

    static let unit = CGFloat(min(w, h))
    static let titleSize = unit * 0.075, subSize = unit * 0.032, subPad = (unit * 0.06).rounded(.down)
    static let tile = (unit * 0.30).rounded(.down), tileMargin = (tile / 8).rounded(.down)

    /// Altura de uma linha de texto (como o TextView: subida + descida + entrelinha da fonte).
    static func lineHeight(_ size: CGFloat, light: Bool = false) -> CGFloat {
        let f = font(size, light: light)
        return ceil(CTFontGetAscent(f) + CTFontGetDescent(f) + CTFontGetLeading(f))
    }
    static func font(_ size: CGFloat, light: Bool = false) -> CTFont {
        let base = CTFontCreateUIFontForLanguage(.system, size, nil) ?? CTFontCreateWithName("Helvetica" as CFString, size, nil)
        guard light else { return base }
        let traits: [String: Any] = [kCTFontWeightTrait as String: -0.4]
        let attrs: [String: Any] = [kCTFontTraitsAttribute as String: traits]
        let d = CTFontDescriptorCreateCopyWithAttributes(CTFontCopyFontDescriptor(base), attrs as CFDictionary)
        return CTFontCreateWithFontDescriptor(d, size, nil)
    }

    /// Coluna centrada na vertical (LinearLayout VERTICAL, gravity CENTER): título, subtítulo (+ espaço embaixo) e a fileira.
    static var columnTop: CGFloat {
        let total = lineHeight(titleSize, light: true) + lineHeight(subSize) + subPad + tile
        return ((CGFloat(h) - total) / 2).rounded(.down)
    }
    static var rowTop: CGFloat { columnTop + lineHeight(titleSize, light: true) + lineHeight(subSize) + subPad }

    /// Retângulo de cada peça em pixels da telona (origem no canto de cima).
    public static func tileRect(_ i: Int) -> CGRect {
        let cell = tile + 2 * tileMargin
        let x0 = ((CGFloat(w) - cell * CGFloat(tiles.count)) / 2).rounded(.down)
        return CGRect(x: x0 + cell * CGFloat(i) + tileMargin, y: rowTop, width: tile, height: tile)
    }

    /// Peça sob o ponto (u, v em 0..1 da telona).
    public static func tileAt(u: Float, v: Float) -> VRTvApp? {
        let p = CGPoint(x: CGFloat(u) * CGFloat(w), y: CGFloat(v) * CGFloat(h))
        return tiles.indices.first { tileRect($0).contains(p) }.map { tiles[$0].app }
    }

    /// Desenha a tela (contexto com origem em cima, y para baixo).
    public static func draw(_ c: CGContext) {
        let cs = CGColorSpaceCreateDeviceRGB()
        func rgb(_ r: CGFloat, _ g: CGFloat, _ b: CGFloat, _ a: CGFloat = 255) -> CGColor {
            CGColor(colorSpace: cs, components: [r / 255, g / 255, b / 255, a / 255])!
        }
        // GradientDrawable TL_BR: rgb(9,5,16) → rgb(38,22,66)
        if let g = CGGradient(colorsSpace: cs, colors: [rgb(9, 5, 16), rgb(38, 22, 66)] as CFArray, locations: [0, 1]) {
            c.drawLinearGradient(g, start: .zero, end: CGPoint(x: w, y: h), options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
        }
        var y = columnTop
        text(c, "StormVR", font: font(titleSize, light: true), color: rgb(255, 255, 255), center: CGFloat(w) / 2, top: y)
        y += lineHeight(titleSize, light: true)
        text(c, "Escolha o que abrir na tela", font: font(subSize), color: rgb(166, 150, 198), center: CGFloat(w) / 2, top: y)
        for (i, t) in tiles.enumerated() {
            let r = tileRect(i)
            let path = CGPath(roundedRect: r.insetBy(dx: 1, dy: 1), cornerWidth: tile * 0.16, cornerHeight: tile * 0.16, transform: nil)
            c.addPath(path); c.setFillColor(rgb(38, 22, 66, 200)); c.fillPath()
            c.addPath(path); c.setStrokeColor(rgb(157, 78, 255, 110)); c.setLineWidth(2); c.strokePath()
            // ícone e nome centrados juntos na peça (LinearLayout VERTICAL, gravity CENTER)
            let iconF = font(tile * 0.30), nameF = font(tile * 0.11)
            let ih = lineHeight(tile * 0.30), nh = lineHeight(tile * 0.11)
            let top = r.minY + (tile - ih - nh) / 2
            text(c, t.icon, font: iconF, color: rgb(255, 255, 255), center: r.midX, top: top)
            text(c, t.name, font: nameF, color: rgb(255, 255, 255), center: r.midX, top: top + ih)
        }
    }

    /// Uma linha de texto centrada em `center`, com o topo da linha em `top`.
    static func text(_ c: CGContext, _ s: String, font f: CTFont, color: CGColor, center: CGFloat, top: CGFloat) {
        let attr = NSAttributedString(string: s, attributes: [NSAttributedString.Key(kCTFontAttributeName as String): f,
                                                               NSAttributedString.Key(kCTForegroundColorAttributeName as String): color])
        let line = CTLineCreateWithAttributedString(attr)
        let width = CGFloat(CTLineGetTypographicBounds(line, nil, nil, nil))
        c.saveGState()
        // CoreText desenha com y para cima: desvira em volta da linha de base
        c.textMatrix = .identity
        c.translateBy(x: center - width / 2, y: top + CTFontGetAscent(f))
        c.scaleBy(x: 1, y: -1)
        c.textPosition = .zero
        CTLineDraw(line, c)
        c.restoreGState()
    }

    /// A tela inteira já em NV12 para a telona.
    public static func render(_ conv: NV12Converter) -> CVPixelBuffer? { conv.render(draw) }
}
