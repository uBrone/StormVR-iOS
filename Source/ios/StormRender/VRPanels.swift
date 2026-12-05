import CoreGraphics
import Foundation

/// Tecla do teclado virtual (VrUi.Key).
public struct VRKey: Equatable {
    public enum Kind: Int { case char = 0, backspace, enter, shift, space, close, dotCom, fn }
    public let kind: Kind
    public let lower: String
    public let upper: String
    public let weight: Float
    public let vk: Int
    public var rect = CGRect.zero              // em pixels da textura (KB_W × KB_H)
    public init(_ kind: Kind, _ lower: String, _ upper: String? = nil, weight: Float = 1, vk: Int = 0) {
        self.kind = kind; self.lower = lower; self.upper = upper ?? lower; self.weight = weight; self.vk = vk
    }
    public func label(shift: Bool) -> String {
        switch kind {
        case .char: return shift ? upper : lower
        case .backspace: return "Apagar"
        case .enter: return "Enter"
        case .shift: return "Shift"
        case .space: return "Espaço"
        case .close: return "Fechar"
        case .dotCom: return ".com"
        case .fn: return lower
        }
    }
}

/// Teclado virtual (VrUi.buildKeyboard, keyAt, inKbBar, navigate): mesmo layout ABNT simplificado, mesmas medidas.
public struct VRKeyboardLayout {
    public static let width: CGFloat = 1400, height: CGFloat = 610, barZone: CGFloat = 76
    public static let meters: Float = 2.2                      // KB_METERS
    public private(set) var keys: [VRKey] = []
    public private(set) var rowOf: [Int] = []
    public private(set) var rowCount = 0
    public let bar = CGRect(x: 1400 * 0.5 - 260, y: 610 - 58, width: 520, height: 40)

    public init() {
        var rows: [[VRKey]] = []
        rows.append([VRKey(.fn, "Esc", weight: 1.3, vk: 0x1B)] + (1...12).map { VRKey(.fn, "F\($0)", vk: 0x70 + $0 - 1) } + [VRKey(.fn, "Tab", weight: 1.3, vk: 0x09)])
        let digits = Array("1234567890"), syms = Array("!@#$%^&*()")
        rows.append((0..<10).map { VRKey(.char, String(digits[$0]), String(syms[$0])) } + [VRKey(.backspace, "", weight: 2)])
        func ch(_ s: String) -> [VRKey] { s.map { VRKey(.char, String($0), String($0).uppercased()) } }
        rows.append(ch("qwertyuiop") + [VRKey(.char, "-", "_")])
        rows.append(ch("asdfghjkl") + [VRKey(.char, "ç", "Ç"), VRKey(.enter, "", weight: 2)])
        rows.append([VRKey(.shift, "", weight: 2)] + ch("zxcvbnm") + [VRKey(.char, ",", ";"), VRKey(.char, ".", ":"), VRKey(.char, "/", "?")])
        rows.append([VRKey(.close, "", weight: 2), VRKey(.fn, "Win/⌘", weight: 1.8, vk: 0x5B), VRKey(.char, "@", "#"),
                     VRKey(.space, " ", weight: 5), VRKey(.dotCom, ".com", weight: 2)])
        let pad: CGFloat = 16, gap: CGFloat = 8
        let rowH = (Self.height - Self.barZone - 2 * pad - 5 * gap) / 6
        for (ri, row) in rows.enumerated() {
            let sum = row.reduce(Float(0)) { $0 + $1.weight }
            let avail = Self.width - 2 * pad - gap * CGFloat(row.count - 1)
            var x = pad
            let y = pad + CGFloat(ri) * (rowH + gap)
            for var k in row {
                let w = avail * CGFloat(k.weight / sum)
                k.rect = CGRect(x: x, y: y, width: w, height: rowH)
                x += w + gap
                keys.append(k); rowOf.append(ri)
            }
        }
        rowCount = rows.count
    }

    public func keyAt(u: Float, v: Float) -> Int {
        let px = CGFloat(u) * Self.width, py = CGFloat(v) * Self.height
        for (i, k) in keys.enumerated() where k.rect.insetBy(dx: -4, dy: -4).contains(CGPoint(x: px, y: py)) { return i }
        return -1
    }

    public func inBar(u: Float, v: Float) -> Bool {
        let px = CGFloat(u) * Self.width, py = CGFloat(v) * Self.height
        return px >= bar.minX - 30 && px <= bar.maxX + 30 && py >= bar.minY - 14 && py <= Self.height
    }

    public var defaultFocus: Int { (rowOf.firstIndex(of: 3) ?? 0) + 4 }

    /// D-pad: dx = −1/+1 (esq/dir), dy = −1/+1 (cima/baixo).
    public func navigate(from: Int, dx: Int, dy: Int) -> Int {
        guard from >= 0, from < keys.count else { return defaultFocus }
        let row = rowOf[from]
        if dx != 0 {
            let first = rowOf.firstIndex(of: row)!, last = rowOf.lastIndex(of: row)!
            return min(max(from + dx, first), last)
        }
        let nr = (row + dy + rowCount) % rowCount
        let cx = keys[from].rect.midX
        var best = from, bd = CGFloat.greatestFiniteMagnitude
        for i in keys.indices where rowOf[i] == nr {
            let d = abs(keys[i].rect.midX - cx)
            if d < bd { bd = d; best = i }
        }
        return best
    }
}

/// Barra de ferramentas (VrUi.layoutToolbar, toolbarAt). Com o navegador na telona (`browser`), o layout é o do Android
/// (Voltar, Avançar, Recarregar, Início e o campo de URL); com o Moonlight, os botões do navegador ficam fora.
public struct VRToolbarLayout {
    public enum Button: Int, CaseIterable {
        case back = 0, fwd, reload, home, url, zoomOut, zoomIn, keyboard, curve, dof, hands, laser, twoHands, lite, camera, center, exit, tvHome, menu, hide
    }
    public static let width: CGFloat = 3000, height: CGFloat = 120
    public static let labels = ["Voltar", "Avançar", "Recarregar", "Início", "", "Z−", "Z+", "Teclado", "Curva", "6DoF", "Mãos",
                                "Ponteiro", "2 Mãos", "Leve", "Câmera", "Centrar", "Sair", "Home", "Menu", "Fechar tela"]
    public private(set) var rects = [CGRect](repeating: .zero, count: Button.allCases.count)
    public private(set) var menuOpen = false
    public var screenHidden = false
    public var browser = false
    public var urlText = ""

    public init(menuOpen: Bool = false, screenHidden: Bool = false) {
        self.screenHidden = screenHidden
        layout(menuOpen: menuOpen)
    }

    public func label(_ b: Button) -> String {
        if b == .menu && menuOpen { return "Fechar" }
        if b == .hide && screenHidden { return "Abrir tela" }
        if b == .url { return urlText.count > 60 ? String(urlText.prefix(57)) + "..." : urlText }
        return Self.labels[b.rawValue]
    }

    /// Largura do texto a 30 px (Paint.measureText): estimativa média de 16,5 px por caractere (sem CoreText aqui).
    static func textWidth(_ s: String) -> CGFloat { CGFloat(s.count) * 16.5 }

    public mutating func layout(menuOpen open: Bool) {
        menuOpen = open
        rects = [CGRect](repeating: .zero, count: Button.allCases.count)
        let pad: CGFloat = 12, gap: CGFloat = 8, top: CGFloat = 12, bot = Self.height - 12
        if !open {
            // compacta e centralizada: Voltar, Início, Home, Teclado, Menu (sem os do navegador: Home, Teclado, Menu)
            let ids: [Button] = browser ? [.back, .home, .tvHome, .keyboard, .menu] : [.tvHome, .keyboard, .menu]
            let bw: CGFloat = 250
            var x = (Self.width - (CGFloat(ids.count) * bw + CGFloat(ids.count - 1) * gap)) / 2
            for id in ids { rects[id.rawValue] = CGRect(x: x, y: top, width: bw, height: bot - top); x += bw + gap }
            return
        }
        func bw(_ b: Button) -> CGFloat { Self.textWidth(label(b)) + 36 }
        var x = pad
        let left: [Button] = browser ? [.back, .fwd, .reload, .home, .tvHome, .keyboard] : [.tvHome, .keyboard]
        for b in left { rects[b.rawValue] = CGRect(x: x, y: top, width: bw(b), height: bot - top); x += bw(b) + gap }
        var xr = Self.width - pad
        for b in [Button.menu, .hide, .exit, .center, .camera, .lite, .twoHands, .laser, .hands, .dof, .curve, .zoomIn, .zoomOut] {
            let w = bw(b)
            rects[b.rawValue] = CGRect(x: xr - w, y: top, width: w, height: bot - top)
            xr -= w + gap
        }
        if browser { rects[Button.url.rawValue] = CGRect(x: x, y: top, width: max(xr - x, 0), height: bot - top) }
    }

    public func at(u: Float, v: Float, sticky: Button? = nil) -> Button? {
        let p = CGPoint(x: CGFloat(u) * Self.width, y: CGFloat(v) * Self.height)
        // P8-T1: o botão já sob a mira só troca pelo vizinho depois de passar uma margem (tremida da mão)
        if let s = sticky, !rects[s.rawValue].isEmpty {
            let r = rects[s.rawValue], m = min(40, r.width * 0.2)
            if r.insetBy(dx: -m, dy: -m).contains(p) { return s }
        }
        for b in Button.allCases where !rects[b.rawValue].isEmpty && rects[b.rawValue].contains(p) { return b }
        return nil
    }
}
