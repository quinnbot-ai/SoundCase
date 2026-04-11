import Foundation

enum PDFIntegritySection {
    static func textLines(for event: NoiseEvent, auditEntryCount: Int) -> [String] {
        var lines: [String] = []
        let calStr: String
        if event.calibrationStatusAtCapture == "calibrated", let off = event.calibrationOffsetAtCapture {
            calStr = "Calibration: calibrated (\(String(format: "%+.1f", off)) dB)"
        } else {
            calStr = "Calibration: UNCALIBRATED"
        }
        lines.append(calStr)
        lines.append(String(format: "Raw peak: %.1f dB    Raw average: %.1f dB", event.rawPeakDB, event.rawAverageDB))
        lines.append(String(format: "Calibrated peak: %.1f dB    Calibrated average: %.1f dB", event.peakDB, event.averageDB))
        lines.append("Audio SHA-256: \(event.audioSha256.hexString)")
        let sig = event.signatureDer.base64EncodedString()
        lines.append("Signature (DER, base64): \(sig)")
        lines.append("Public key fingerprint: \(event.publicKeyFingerprint.hexString)")
        lines.append("Audit entries: \(auditEntryCount)")
        if event.importedUnsigned {
            lines.append("NOTE: Imported from pre-signing version of SoundCase.")
        }
        return lines
    }
}
