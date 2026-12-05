import Foundation

/// URL digitada no navegador da Sala VR (`normalizeUrl` do VrRoomActivity.kt).
public enum BrowserURL {
    public static func normalize(_ text: String) -> String {
        let t = text.trimmingCharacters(in: .whitespaces)
        if t.isEmpty { return "https://www.google.com" }
        if t.hasPrefix("http://") || t.hasPrefix("https://") { return t }
        if t.contains(" ") || !t.contains(".") { return "https://www.google.com/search?q=" + encode(t) }
        return "https://" + t
    }

    /// `Uri.encode` do Android: só letras, dígitos e `_-!.~'()*` ficam como estão; o resto vira %XX em UTF-8.
    static func encode(_ s: String) -> String {
        let keep = CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789_-!.~'()*")
        return s.addingPercentEncoding(withAllowedCharacters: keep) ?? s
    }
}
