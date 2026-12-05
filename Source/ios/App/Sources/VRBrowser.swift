import Accelerate
import StormCore
import CoreVideo
import UIKit
import WebKit

/// Navegador da telona (o `WebView` do VrRoomActivity.kt), adaptado ao iOS (LIMITATIONS L-08):
/// - imagem: `WKWebView` real na janela, escondido atrás da cena Metal, capturado por `takeSnapshot` (~12 Hz) e convertido
///   para NV12 BT.709 de faixa de vídeo, o mesmo formato do Moonlight (`VRRenderer.setVideo`);
/// - entrada: eventos sintéticos por JavaScript (o iOS não tem API pública para toques sintéticos num `WKWebView`).
///   Esses eventos têm `isTrusted = false`; alguns sites podem ignorá-los.
final class VRBrowser: NSObject, WKNavigationDelegate, WKScriptMessageHandler {
    /// Largura da página em pixels CSS (o `WIDTHS` do Android: menor = zoom maior).
    static let widths: [CGFloat] = [960, 1100, 1280, 1440, 1600, 1920]
    static let viewSize = CGSize(width: 1280, height: 720)
    static let outW = 1600, outH = 900                                     // VRScreen.texW × texH

    let web: WKWebView
    var onFrame: ((CVPixelBuffer) -> Void)?
    var onURL: ((String) -> Void)?
    /// O foco entrou (true) ou saiu (false) de um campo editável (ponte `VR.onFocus` do HOOK_JS).
    var onFocus: ((Bool) -> Void)?
    private(set) var widthIdx = 2
    private var timer: Timer?
    private var busy = false
    private var pool: CVPixelBufferPool?
    private var convInfo = vImage_ARGBToYpCbCr()
    private var downXY = CGPoint.zero, lastXY = CGPoint.zero, dragging = false, pressed = false
    private var lastHover = 0.0
    private var urlObs: NSKeyValueObservation?

    /// Mesmo HOOK_JS do Android, com `window.webkit.messageHandlers.vr` no lugar da interface `VR`.
    static let hookJS = """
    (function(){if(window.__vrHook)return;window.__vrHook=1;
    function ed(t){if(!t)return false;var n=(t.tagName||'').toLowerCase();
    return n==='textarea'||(n==='input'&&!/^(button|checkbox|radio|submit|reset|file|image|range|color)$/i.test(t.type||'text'))||t.isContentEditable;}
    function post(v){try{window.webkit.messageHandlers.vr.postMessage(v);}catch(e){}}
    document.addEventListener('focusin',function(e){post(ed(e.target));},true);
    document.addEventListener('focusout',function(){setTimeout(function(){if(!ed(document.activeElement))post(false);},80);},true);})();
    """

    /// Funções usadas pela entrada (pontos em 0..1 da imagem → pixels CSS da janela).
    static let inputJS = """
    window.__vr={t:null,sx:null,
    at:function(u,v){var x=u*innerWidth,y=v*innerHeight;return {x:x,y:y,el:document.elementFromPoint(x,y)||document.body};},
    fire:function(el,type,p,btn){var o={bubbles:true,cancelable:true,composed:true,clientX:p.x,clientY:p.y,button:btn||0,buttons:(type.indexOf('down')>=0||type.indexOf('move')>=0)&&this.t?1:0,pointerId:1,pointerType:'mouse',isPrimary:true,view:window};
      try{el.dispatchEvent(type.indexOf('pointer')===0?new PointerEvent(type,o):new MouseEvent(type,o));}catch(e){}},
    scroller:function(el){while(el&&el!==document.body&&el!==document.documentElement){var s=getComputedStyle(el);
      if(/(auto|scroll)/.test(s.overflowY+s.overflowX)&&(el.scrollHeight>el.clientHeight||el.scrollWidth>el.clientWidth))return el;el=el.parentElement;}
      return document.scrollingElement||document.documentElement;},
    down:function(u,v){var p=this.at(u,v);this.t=p.el;this.sx=this.scroller(p.el);this.fire(p.el,'pointerdown',p);this.fire(p.el,'mousedown',p);},
    move:function(u,v){var p=this.at(u,v);var el=this.t||p.el;this.fire(el,'pointermove',p);this.fire(el,'mousemove',p);},
    drag:function(dx,dy){if(this.sx)this.sx.scrollBy(-dx,-dy);},
    up:function(u,v,click){var p=this.at(u,v);var el=this.t||p.el;this.fire(el,'pointerup',p);this.fire(el,'mouseup',p);
      if(click){var c=p.el;if(c.focus)c.focus();this.fire(c,'click',p);}this.t=null;this.sx=null;},
    text:function(s){var a=document.activeElement;if(!a)return;if(!document.execCommand('insertText',false,s)&&'value' in a){a.value+=s;a.dispatchEvent(new Event('input',{bubbles:true}));}},
    key:function(k,code){var a=document.activeElement||document.body;var o={key:k,code:code||k,bubbles:true,cancelable:true};
      var go=a.dispatchEvent(new KeyboardEvent('keydown',o));
      if(go){if(k==='Backspace'){document.execCommand('delete');}
        else if(k==='Enter'){if(a.tagName==='TEXTAREA'||a.isContentEditable)document.execCommand('insertLineBreak');
          else if(a.form){if(a.form.requestSubmit)a.form.requestSubmit();else a.form.submit();}}
        else if(k==='Escape'){if(a.blur)a.blur();}
        else if(k==='Tab'){var f=Array.prototype.filter.call(document.querySelectorAll('a,button,input,textarea,select,[tabindex]'),function(e){return e.tabIndex>=0&&!e.disabled;});
          var i=f.indexOf(a);if(f.length)f[(i+1)%f.length].focus();}
        else if(k==='ArrowUp'||k==='ArrowDown'||k==='PageUp'||k==='PageDown'){if(!(a.tagName==='TEXTAREA'||a.isContentEditable))
          window.scrollBy(0,(k==='ArrowUp'?-60:k==='ArrowDown'?60:k==='PageUp'?-innerHeight*0.9:innerHeight*0.9));}}
      a.dispatchEvent(new KeyboardEvent('keyup',o));}};
    """

    override init() {
        let cfg = WKWebViewConfiguration()
        cfg.allowsInlineMediaPlayback = true
        cfg.mediaTypesRequiringUserActionForPlayback = []
        cfg.defaultWebpagePreferences.preferredContentMode = .desktop          // páginas de computador, como o DESKTOP_UA do Android
        let uc = WKUserContentController()
        uc.addUserScript(WKUserScript(source: Self.hookJS + Self.inputJS, injectionTime: .atDocumentEnd, forMainFrameOnly: true))
        cfg.userContentController = uc
        web = WKWebView(frame: CGRect(origin: .zero, size: Self.viewSize), configuration: cfg)
        super.init()
        uc.add(WeakHandler(self), name: "vr")
        web.navigationDelegate = self
        web.isUserInteractionEnabled = false                                   // a entrada vem da sala
        web.backgroundColor = .white
        urlObs = web.observe(\.url, options: [.new]) { [weak self] w, _ in self?.onURL?(w.url?.absoluteString ?? "") }
        var range = vImage_YpCbCrPixelRange(Yp_bias: 16, CbCr_bias: 128, YpRangeMax: 235, CbCrRangeMax: 240,
                                            YpMax: 235, YpMin: 16, CbCrMax: 240, CbCrMin: 16)
        vImageConvert_ARGBToYpCbCr_GenerateConversion(kvImage_ARGBToYpCbCrMatrix_ITU_R_709_2, &range, &convInfo,
                                                      kvImageARGB8888, kvImage420Yp8_CbCr8, vImage_Flags(kvImageNoFlags))
    }

    /// Põe o navegador na janela (atrás de `cover`, coberto pela cena) e começa a capturar.
    func attach(below cover: UIView) {
        guard let parent = cover.superview else { return }
        if web.superview !== parent { parent.insertSubview(web, belowSubview: cover) }
        web.frame = CGRect(origin: .zero, size: Self.viewSize)
        timer?.invalidate()
        timer = Timer.scheduledTimer(withTimeInterval: 1.0 / 12, repeats: true) { [weak self] _ in self?.capture() }
        if web.url == nil { load(VRBrowser.homeURL) }
    }

    func detach() {
        timer?.invalidate(); timer = nil
        web.removeFromSuperview()
    }

    // MARK: navegação

    static var homeURL: String {
        get { UserDefaults(suiteName: "vrroom")?.string(forKey: "ios.home") ?? "https://www.google.com" }
        set { UserDefaults(suiteName: "vrroom")?.set(newValue, forKey: "ios.home") }
    }

    func load(_ text: String) {
        guard let u = URL(string: BrowserURL.normalize(text)) else { return }
        web.load(URLRequest(url: u))
    }
    func back() { if web.canGoBack { web.goBack() } }
    func forward() { if web.canGoForward { web.goForward() } }
    func reload() { web.reload() }
    func home() { load(Self.homeURL) }

    /// Zoom pela largura da página (`stepScale` do Android).
    func stepWidth(_ d: Int) {
        widthIdx = min(max(widthIdx + d, 0), Self.widths.count - 1)
        web.pageZoom = Self.viewSize.width / Self.widths[widthIdx]
    }

    // MARK: entrada (u, v em 0..1 da imagem)

    private func js(_ s: String) { web.evaluateJavaScript(s, completionHandler: nil) }
    private func f(_ x: Float) -> String { String(format: "%.5f", x) }

    func pointerDown(u: Float, v: Float) {
        pressed = true; dragging = false
        downXY = CGPoint(x: CGFloat(u), y: CGFloat(v)); lastXY = downXY
        js("window.__vr&&__vr.down(\(f(u)),\(f(v)))")
    }

    /// Arrastar mais de ~10 px CSS rola a página (o WebView do Android recebia toques reais e rolava sozinho).
    func pointerMove(u: Float, v: Float) {
        guard pressed else { return }
        let p = CGPoint(x: CGFloat(u), y: CGFloat(v))
        let w = Self.widths[widthIdx], h = w * 9 / 16
        if !dragging && hypot((p.x - downXY.x) * w, (p.y - downXY.y) * h) > 10 { dragging = true }
        if dragging {
            js(String(format: "window.__vr&&__vr.drag(%.1f,%.1f)", (p.x - lastXY.x) * w, (p.y - lastXY.y) * h))
        } else {
            js("window.__vr&&__vr.move(\(f(u)),\(f(v)))")
        }
        lastXY = p
    }

    func pointerUp(u: Float, v: Float) {
        guard pressed else { return }
        pressed = false
        js("window.__vr&&__vr.up(\(f(u)),\(f(v)),\(dragging ? "false" : "true"))")
        dragging = false
    }

    func hover(u: Float, v: Float) {
        let now = ProcessInfo.processInfo.systemUptime
        guard !pressed, now - lastHover > 0.05 else { return }
        lastHover = now
        js("window.__vr&&__vr.move(\(f(u)),\(f(v)))")
    }

    func scroll(up: Bool) { js("window.scrollBy(0,\(up ? -240 : 240))") }

    func text(_ s: String) {
        guard let d = try? JSONSerialization.data(withJSONObject: [s]), let a = String(data: d, encoding: .utf8) else { return }
        js("window.__vr&&__vr.text(\(a)[0])")
    }

    /// Teclas do teclado da sala (códigos VK do Windows) como `KeyboardEvent`.
    func vk(_ code: Int) {
        let map: [Int: String] = [0x08: "Backspace", 0x0D: "Enter", 0x1B: "Escape", 0x09: "Tab", 0x25: "ArrowLeft", 0x26: "ArrowUp",
                                  0x27: "ArrowRight", 0x28: "ArrowDown", 0x21: "PageUp", 0x22: "PageDown", 0x2E: "Delete",
                                  0x24: "Home", 0x23: "End"]
        if let k = map[code] { js("window.__vr&&__vr.key('\(k)')") }
    }

    // MARK: captura

    private func capture() {
        guard !busy, web.window != nil, onFrame != nil else { return }
        busy = true
        let c = WKSnapshotConfiguration()
        c.afterScreenUpdates = false
        c.snapshotWidth = NSNumber(value: Double(Self.outW) / Double(web.window?.screen.scale ?? UIScreen.main.scale))
        web.takeSnapshot(with: c) { [weak self] img, _ in
            guard let self = self else { return }
            defer { self.busy = false }
            guard let cg = img?.cgImage, let pb = self.nv12(cg) else { return }
            self.onFrame?(pb)
        }
    }

    /// CGImage → BGRA → NV12 (420v) BT.709, faixa de vídeo, como o vídeo do Moonlight.
    private func nv12(_ img: CGImage) -> CVPixelBuffer? {
        let w = Self.outW, h = Self.outH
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
            ctx.setFillColor(UIColor.white.cgColor); ctx.fill(CGRect(x: 0, y: 0, width: w, height: h))
            ctx.interpolationQuality = .medium
            ctx.draw(img, in: CGRect(x: 0, y: 0, width: w, height: h))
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

    // MARK: delegados

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) { onURL?(webView.url?.absoluteString ?? "") }

    func userContentController(_ c: WKUserContentController, didReceive message: WKScriptMessage) {
        if let b = message.body as? Bool { onFocus?(b) } else if let n = message.body as? NSNumber { onFocus?(n.boolValue) }
    }

    func close() {
        detach()
        web.configuration.userContentController.removeScriptMessageHandler(forName: "vr")
        urlObs = nil
    }
}

/// Evita o ciclo de retenção do `WKUserContentController` com o navegador.
private final class WeakHandler: NSObject, WKScriptMessageHandler {
    weak var target: WKScriptMessageHandler?
    init(_ t: WKScriptMessageHandler) { target = t }
    func userContentController(_ c: WKUserContentController, didReceive m: WKScriptMessage) { target?.userContentController(c, didReceive: m) }
}

/// Liga/desliga o vídeo do PC na telona (lido na thread do decodificador).
final class VideoGate {
    private let lock = NSLock()
    private var on = true
    var moonlight: Bool {
        get { lock.lock(); defer { lock.unlock() }; return on }
        set { lock.lock(); on = newValue; lock.unlock() }
    }
}
