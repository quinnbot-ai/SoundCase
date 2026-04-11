import Testing
import Foundation
@testable import SoundCase

@Suite("CanonicalJSON")
struct CanonicalJSONTests {
    @Test("Keys sorted alphabetically")
    func keysSortedAlphabetically() throws {
        let input: [String: Any] = ["b": 1, "a": 2, "c": 3]
        let data = try CanonicalJSON.encode(input)
        #expect(String(data: data, encoding: .utf8) == "{\"a\":2,\"b\":1,\"c\":3}\n")
    }

    @Test("Nested objects sorted")
    func nestedObjectsSorted() throws {
        let inner: [String: Any] = ["z": 1, "a": 2]
        let outer: [String: Any] = ["outer": inner]
        let data = try CanonicalJSON.encode(outer)
        #expect(String(data: data, encoding: .utf8) == "{\"outer\":{\"a\":2,\"z\":1}}\n")
    }

    @Test("No whitespace or escape differences")
    func noWhitespaceOrEscapeDifferences() throws {
        let input: [String: Any] = ["name": "Nick"]
        let data = try CanonicalJSON.encode(input)
        #expect(String(data: data, encoding: .utf8) == "{\"name\":\"Nick\"}\n")
    }

    @Test("Identical inputs produce identical outputs")
    func identicalInputsProduceIdenticalOutput() throws {
        let a: [String: Any] = ["x": 1.5, "y": "hi"]
        let b: [String: Any] = ["y": "hi", "x": 1.5]
        #expect(try CanonicalJSON.encode(a) == CanonicalJSON.encode(b))
    }

    @Test("Null values round-trip")
    func nullValues() throws {
        let input: [String: Any] = ["a": NSNull(), "b": 1]
        let data = try CanonicalJSON.encode(input)
        #expect(String(data: data, encoding: .utf8) == "{\"a\":null,\"b\":1}\n")
    }
}
