import Testing
import Foundation
@testable import SoundCase

@Suite("AuditChain")
struct AuditChainTests {
    @Test("Append creates first entry with empty previous hash")
    func appendCreatesFirstEntry() throws {
        let label = "chain-\(UUID())"
        let key = try SigningKey.loadOrCreate(label: label)
        defer { SigningKey.delete(label: label) }
        let entry = try AuditChain.append(
            eventId: UUID(), action: .created, details: nil,
            previousEntries: [], actorName: "Nick", actorDevice: "iPhone",
            signingKey: key
        )
        #expect(entry.sequence == 0)
        #expect(entry.previousHash.isEmpty)
        #expect(!entry.entryHash.isEmpty)
        #expect(!entry.signature.isEmpty)
    }

    @Test("Append links to previous hash")
    func appendLinksToPrevious() throws {
        let label = "chain-link-\(UUID())"
        let key = try SigningKey.loadOrCreate(label: label)
        defer { SigningKey.delete(label: label) }
        let eventId = UUID()
        let first = try AuditChain.append(
            eventId: eventId, action: .created, details: nil,
            previousEntries: [], actorName: "N", actorDevice: "iPhone", signingKey: key
        )
        let second = try AuditChain.append(
            eventId: eventId, action: .viewed, details: nil,
            previousEntries: [first], actorName: "N", actorDevice: "iPhone", signingKey: key
        )
        #expect(second.sequence == 1)
        #expect(second.previousHash == first.entryHash)
    }

    @Test("Verify accepts intact chain")
    func verifyAcceptsIntactChain() throws {
        let label = "chain-v-\(UUID())"
        let key = try SigningKey.loadOrCreate(label: label)
        defer { SigningKey.delete(label: label) }
        let eventId = UUID()
        var entries: [AuditLogEntry] = []
        for action in [AuditAction.created, .viewed, .notesEdited] {
            entries.append(try AuditChain.append(
                eventId: eventId, action: action, details: nil,
                previousEntries: entries, actorName: "N", actorDevice: "iPhone", signingKey: key
            ))
        }
        #expect(try AuditChain.verify(entries: entries, signingKey: key))
    }

    @Test("Verify rejects tampered entry")
    func verifyRejectsTamperedEntry() throws {
        let label = "chain-t-\(UUID())"
        let key = try SigningKey.loadOrCreate(label: label)
        defer { SigningKey.delete(label: label) }
        let eventId = UUID()
        var entries: [AuditLogEntry] = []
        for action in [AuditAction.created, .viewed] {
            entries.append(try AuditChain.append(
                eventId: eventId, action: action, details: nil,
                previousEntries: entries, actorName: "N", actorDevice: "iPhone", signingKey: key
            ))
        }
        entries[1].details = "tampered after the fact"
        #expect(try AuditChain.verify(entries: entries, signingKey: key) == false)
    }
}
