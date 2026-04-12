import Foundation

enum CanonicalJSONError: Error { case unsupportedValue(String) }

enum CanonicalJSON {
    static func encode(_ value: [String: Any]) throws -> Data {
        var bytes = try encodeAny(value)
        bytes.append(0x0A) // trailing newline
        return bytes
    }

    private static func encodeAny(_ value: Any) throws -> Data {
        if let dict = value as? [String: Any] {
            var parts: [Data] = []
            for key in dict.keys.sorted() {
                var part = Data()
                part.append(try encodeString(key))
                part.append(0x3A) // :
                part.append(try encodeAny(dict[key]!))
                parts.append(part)
            }
            var out = Data([0x7B]) // {
            out.append(parts.joinedBy(0x2C))
            out.append(0x7D) // }
            return out
        }
        if let arr = value as? [Any] {
            var parts: [Data] = []
            for el in arr { parts.append(try encodeAny(el)) }
            var out = Data([0x5B]) // [
            out.append(parts.joinedBy(0x2C))
            out.append(0x5D) // ]
            return out
        }
        if let b = value as? Bool { return Data((b ? "true" : "false").utf8) }
        if value is NSNull { return Data("null".utf8) }
        if let i = value as? Int { return Data(String(i).utf8) }
        if let d = value as? Double {
            if d.rounded() == d && abs(d) < 1e15 { return Data(String(Int64(d)).utf8) }
            return Data(String(d).utf8)
        }
        if let s = value as? String { return try encodeString(s) }
        throw CanonicalJSONError.unsupportedValue(String(describing: type(of: value)))
    }

    private static func encodeString(_ s: String) throws -> Data {
        let obj = try JSONSerialization.data(withJSONObject: [s], options: [])
        let stripped = obj.dropFirst().dropLast()
        return Data(stripped)
    }
}

private extension Array where Element == Data {
    func joinedBy(_ byte: UInt8) -> Data {
        var out = Data()
        for (i, el) in enumerated() {
            if i > 0 { out.append(byte) }
            out.append(el)
        }
        return out
    }
}
