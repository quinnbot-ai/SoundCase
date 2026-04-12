import Foundation

enum AuditChain {
    static func append(
        eventId: UUID,
        action: AuditAction,
        details: String?,
        previousEntries: [AuditLogEntry],
        actorName: String,
        actorDevice: String,
        signingKey: SigningKey
    ) throws -> AuditLogEntry {
        let sorted = previousEntries.sorted { $0.sequence < $1.sequence }
        let sequence = (sorted.last?.sequence ?? -1) + 1
        let previousHash = sorted.last?.entryHash ?? Data()
        let entry = AuditLogEntry(
            eventId: eventId, sequence: sequence, action: action,
            actorDeviceModel: actorDevice, actorDisplayName: actorName,
            details: details, previousHash: previousHash
        )
        let blob = try canonicalBlob(entry: entry)
        let hash = Hasher.sha256(blob)
        entry.entryHash = hash
        entry.signature = try signingKey.sign(hash)
        return entry
    }

    static func verify(entries: [AuditLogEntry], signingKey: SigningKey) throws -> Bool {
        let sorted = entries.sorted { $0.sequence < $1.sequence }
        var expectedPrev = Data()
        for entry in sorted {
            if entry.previousHash != expectedPrev { return false }
            let blob = try canonicalBlob(entry: entry)
            let hash = Hasher.sha256(blob)
            if hash != entry.entryHash { return false }
            if try signingKey.verify(signature: entry.signature, payload: hash) == false { return false }
            expectedPrev = entry.entryHash
        }
        return true
    }

    private static func canonicalBlob(entry: AuditLogEntry) throws -> Data {
        let iso = ISO8601DateFormatter()
        iso.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        let dict: [String: Any] = [
            "eventId": entry.eventId.uuidString,
            "sequence": entry.sequence,
            "timestamp": iso.string(from: entry.timestamp),
            "action": entry.actionRaw,
            "actorDeviceModel": entry.actorDeviceModel,
            "actorDisplayName": entry.actorDisplayName,
            "details": entry.details as Any? ?? NSNull(),
            "previousHashHex": entry.previousHash.hexString
        ]
        return try CanonicalJSON.encode(dict)
    }
}
