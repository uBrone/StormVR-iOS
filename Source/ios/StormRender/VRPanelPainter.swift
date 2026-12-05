import CoreGraphics
import Metal
import UIKit

/// Desenha a barra de ferramentas, o teclado e o painel de diagnóstico com Core Graphics (como `VrUi.drawToolbar/
/// drawKeyboard/drawStatus`) e sobe para texturas Metal só quando algo muda.
final class VRPanelPainter {
    private let device: MTLDevice
    private(set) var toolbar: MTLTexture?
    private(set) var keyboard: MTLTexture?
    private(set) var status: MTLTexture?
    private var sigTb = "", sigKb = "", sigSt = ""

    // paleta do Android (VrUi.kt)
    static let purpleHot = UIColor(red: 157 / 255, green: 78 / 255, blue: 1, alpha: 1)
    static let purpleOn = UIColor(red: 124 / 255, green: 58 / 255, blue: 214 / 255, alpha: 1)
    static let btn = UIColor(red: 58 / 255, green: 58 / 255, blue: 72 / 255, alpha: 1)

    init(device: MTLDevice) { self.device = device }

    func update(room: VRRoomController, status lines: (String, String)) {
        let tbs = "\(room.menuOpen)\(room.screenHidden)\(room.kbVisible)\(room.tbFlash)\(room.tbHover.map { $0?.rawValue ?? -1 })\(room.handLasers)\(room.screen.curved)\(room.toggles.map { $0.rawValue }.sorted())\(room.browserActive)\(room.urlText)\(room.tbHold.button)\(room.tbHold.progress)"
        if tbs != sigTb { sigTb = tbs; toolbar = paint(w: Int(VRToolbarLayout.width), h: Int(VRToolbarLayout.height), old: toolbar) { drawToolbar($0, room) } }
        if room.kbVisible {
            let kbs = "\(room.shift)\(room.kbFocus)\(room.kbFlash)\(room.kbHover)"
            if kbs != sigKb { sigKb = kbs; keyboard = paint(w: Int(VRKeyboardLayout.width), h: Int(VRKeyboardLayout.height), old: keyboard) { drawKeyboard($0, room) } }
        }
        if room.menuOpen {
            let s = lines.0 + "\n" + lines.1
            if s != sigSt { sigSt = s; status = paint(w: 1400, h: 120, old: status) { drawStatus($0, lines) } }
        }
    }

    private func paint(w: Int, h: Int, old: MTLTexture?, _ draw: (CGContext) -> Void) -> MTLTexture? {
        let cs = CGColorSpaceCreateDeviceRGB()
        guard let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4, space: cs,
                                  bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue) else { return old }
        ctx.translateBy(x: 0, y: CGFloat(h)); ctx.scaleBy(x: 1, y: -1)        // origem no canto superior esquerdo
        UIGraphicsPushContext(ctx)
        draw(ctx)
        UIGraphicsPopContext()
        var tex = old
        if tex == nil || tex!.width != w || tex!.height != h {
            let d = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm, width: w, height: h, mipmapped: false)
            d.usage = .shaderRead
            tex = device.makeTexture(descriptor: d)
        }
        if let t = tex, let data = ctx.data {
            t.replace(region: MTLRegionMake2D(0, 0, w, h), mipmapLevel: 0, withBytes: data, bytesPerRow: w * 4)
        }
        return tex
    }

    private func text(_ s: String, in r: CGRect, size: CGFloat, color: UIColor, center: Bool = true) {
        let p = NSMutableParagraphStyle(); p.alignment = center ? .center : .left; p.lineBreakMode = .byClipping
        let a: [NSAttributedString.Key: Any] = [.font: UIFont.systemFont(ofSize: size, weight: .medium), .foregroundColor: color, .paragraphStyle: p]
        let h = (s as NSString).size(withAttributes: a).height
        (s as NSString).draw(in: CGRect(x: r.minX + (center ? 0 : 16), y: r.midY - h / 2, width: r.width - (center ? 0 : 32), height: h), withAttributes: a)
    }

    private func drawToolbar(_ c: CGContext, _ room: VRRoomController) {
        let lay = room.toolbarLayout
        let all = lay.rects.filter { !$0.isEmpty }
        guard let l = all.map({ $0.minX }).min(), let r = all.map({ $0.maxX }).max() else { return }
        UIColor(red: 28 / 255, green: 28 / 255, blue: 36 / 255, alpha: 1).setFill()
        let bg = room.menuOpen ? CGRect(x: 0, y: 0, width: VRToolbarLayout.width, height: VRToolbarLayout.height)
                               : CGRect(x: l - 14, y: 0, width: r - l + 28, height: VRToolbarLayout.height)
        UIBezierPath(roundedRect: bg, cornerRadius: 30).fill()
        for b in VRToolbarLayout.Button.allCases {
            let rect = lay.rects[b.rawValue]
            if rect.isEmpty { continue }
            let hov = room.tbHover.contains(b)
            let on: Bool
            switch b {
            case .keyboard: on = room.kbVisible
            case .menu: on = room.menuOpen
            case .curve: on = room.screen.curved
            case .laser: on = room.handLasers
            default: on = room.toggles.contains(b)
            }
            let fill: UIColor = room.tbFlash == b.rawValue ? .white : hov ? Self.purpleHot : on ? Self.purpleOn : Self.btn
            fill.setFill()
            UIBezierPath(roundedRect: rect, cornerRadius: 18).fill()
            if room.tbHold.button == b.rawValue && room.tbHold.progress > 0 {     // segurando: enche da esquerda
                UIColor(red: 60 / 255, green: 200 / 255, blue: 120 / 255, alpha: 1).setFill()
                let fr = CGRect(x: rect.minX, y: rect.minY, width: rect.width * CGFloat(room.tbHold.progress), height: rect.height)
                UIBezierPath(roundedRect: fr, cornerRadius: 18).fill()
            }
            text(lay.label(b), in: rect, size: 30, color: room.tbFlash == b.rawValue ? .black : .white)
        }
    }

    private func drawKeyboard(_ c: CGContext, _ room: VRRoomController) {
        let kb = room.keyboard
        UIColor(red: 24 / 255, green: 24 / 255, blue: 32 / 255, alpha: 1).setFill()
        UIBezierPath(roundedRect: CGRect(x: 0, y: 0, width: VRKeyboardLayout.width, height: VRKeyboardLayout.height), cornerRadius: 34).fill()
        UIColor(red: 96 / 255, green: 62 / 255, blue: 150 / 255, alpha: 1).setFill()
        UIBezierPath(roundedRect: kb.bar, cornerRadius: 20).fill()
        UIColor(white: 1, alpha: 0.8).setFill()
        for g in -1...1 {
            UIBezierPath(roundedRect: CGRect(x: kb.bar.midX - 60, y: kb.bar.midY - 4 + CGFloat(g) * 11, width: 120, height: 5), cornerRadius: 3).fill()
        }
        for (i, k) in kb.keys.enumerated() {
            let hov = room.kbHover.contains(i)
            let fill: UIColor
            if room.kbFlash == i { fill = .white }
            else if hov { fill = Self.purpleHot }
            else if k.kind == .shift && room.shift { fill = Self.purpleOn }
            else if k.kind == .fn { fill = UIColor(red: 48 / 255, green: 28 / 255, blue: 86 / 255, alpha: 1) }
            else if k.kind == .char || k.kind == .space { fill = UIColor(red: 62 / 255, green: 62 / 255, blue: 78 / 255, alpha: 1) }
            else { fill = UIColor(red: 44 / 255, green: 44 / 255, blue: 58 / 255, alpha: 1) }
            fill.setFill()
            let p = UIBezierPath(roundedRect: k.rect, cornerRadius: 16)
            p.fill()
            if i == room.kbFocus {
                UIColor(red: 1, green: 205 / 255, blue: 40 / 255, alpha: 1).setStroke(); p.lineWidth = 6; p.stroke()
            }
            let label = k.label(shift: room.shift)
            text(label, in: k.rect, size: k.kind == .fn ? 26 : (label.count > 1 ? 32 : 46), color: room.kbFlash == i ? .black : .white)
        }
    }

    private func drawStatus(_ c: CGContext, _ lines: (String, String)) {
        UIColor(red: 20 / 255, green: 20 / 255, blue: 28 / 255, alpha: 0.92).setFill()
        UIBezierPath(roundedRect: CGRect(x: 0, y: 0, width: 1400, height: 120), cornerRadius: 26).fill()
        text(lines.0, in: CGRect(x: 0, y: 8, width: 1400, height: 50), size: 34, color: .white, center: false)
        let warn = lines.1.lowercased().contains("erro") || lines.1.lowercased().contains("falha")
        text(lines.1, in: CGRect(x: 0, y: 64, width: 1400, height: 48), size: 30,
             color: warn ? UIColor(red: 1, green: 190 / 255, blue: 70 / 255, alpha: 1) : UIColor(red: 214 / 255, green: 180 / 255, blue: 1, alpha: 1), center: false)
    }
}
