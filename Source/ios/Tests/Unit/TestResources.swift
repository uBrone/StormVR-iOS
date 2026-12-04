import Foundation
import XCTest

/// Recursos dos testes: vetores dourados (Tests/Golden/*.json) e chaves SÓ DE TESTE (Tests/Golden/testkeys).
enum TestResources {
    private final class Marker {}
    static let bundle = Bundle(for: Marker.self)

    static func json(_ name: String, file: StaticString = #filePath, line: UInt = #line) throws -> [String: Any] {
        let url = try XCTUnwrap(bundle.url(forResource: name, withExtension: "json"), "recurso \(name).json ausente do bundle de testes",
                                file: file, line: line)
        let obj = try JSONSerialization.jsonObject(with: Data(contentsOf: url))
        return try XCTUnwrap(obj as? [String: Any], file: file, line: line)
    }

    static func testKey(_ name: String, file: StaticString = #filePath, line: UInt = #line) throws -> [UInt8] {
        let dir = try XCTUnwrap(bundle.url(forResource: "testkeys", withExtension: nil), "pasta testkeys ausente do bundle",
                                file: file, line: line)
        return [UInt8](try Data(contentsOf: dir.appendingPathComponent(name)))
    }
}

extension Array where Element == UInt8 {
    var hex: String { map { String(format: "%02x", $0) }.joined() }
    init(hex: String) {
        var out = [UInt8](); var i = hex.startIndex
        while i < hex.endIndex {
            let j = hex.index(i, offsetBy: 2)
            out.append(UInt8(hex[i..<j], radix: 16)!)
            i = j
        }
        self = out
    }
}
