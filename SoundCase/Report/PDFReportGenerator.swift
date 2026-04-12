import UIKit

final class PDFReportGenerator {
    private let pageWidth: CGFloat = 612
    private let pageHeight: CGFloat = 792
    private let margin: CGFloat = 50

    func generateReport(events: [NoiseEvent], dateRange: String) -> Data {
        generateReport(events: events, dateRange: dateRange, auditCountProvider: { _ in 0 })
    }

    func generateReport(
        events: [NoiseEvent],
        dateRange: String,
        auditCountProvider: (NoiseEvent) -> Int
    ) -> Data {
        let renderer = UIGraphicsPDFRenderer(bounds: CGRect(x: 0, y: 0, width: pageWidth, height: pageHeight))
        let identity = IdentityStore().current()

        return renderer.pdfData { context in
            context.beginPage()
            var y = margin
            var pageNum = 1

            y = drawHeader(y: y, dateRange: dateRange, events: events)
            y = drawIdentitySummary(y: y, identity: identity)
            y = drawSummary(y: y, events: events)
            y = drawEventTable(y: y, events: events, context: context, pageNum: &pageNum)
            drawFooter(page: pageNum)

            pageNum += 1
            for event in events.sorted(by: { $0.startTime < $1.startTime }) {
                context.beginPage()
                drawEventDetail(event: event, auditCount: auditCountProvider(event))
                drawFooter(page: pageNum)
                pageNum += 1
            }

            // Verification appendix
            context.beginPage()
            drawVerificationAppendix(
                publicKeyPEM: identity?.publicKeyPEM ?? "(no key — identity not set)",
                displayName: identity?.displayName ?? "Unknown"
            )
            drawFooter(page: pageNum)
        }
    }

    private func drawIdentitySummary(y: CGFloat, identity: Identity?) -> CGFloat {
        var currentY = y
        let attrs: [NSAttributedString.Key: Any] = [
            .font: UIFont.systemFont(ofSize: 9),
            .foregroundColor: UIColor.darkGray
        ]
        let name = identity?.displayName ?? "Unknown (identity not set)"
        let fp = identity?.publicKeyFingerprintHex.prefix(16).description ?? "—"
        "Signed by: \(name)    Key fingerprint: \(fp)…".draw(
            at: CGPoint(x: margin, y: currentY), withAttributes: attrs
        )
        currentY += 14
        return currentY
    }

    private func drawVerificationAppendix(publicKeyPEM: String, displayName: String) {
        let text = PDFVerificationAppendix.text(publicKeyPEM: publicKeyPEM, displayName: displayName)
        let attrs: [NSAttributedString.Key: Any] = [
            .font: UIFont.monospacedSystemFont(ofSize: 8, weight: .regular),
            .foregroundColor: UIColor.black
        ]
        let rect = CGRect(x: margin, y: margin, width: pageWidth - margin * 2, height: pageHeight - margin * 2 - 40)
        text.draw(in: rect, withAttributes: attrs)
    }

    private func drawHeader(y: CGFloat, dateRange: String, events: [NoiseEvent]) -> CGFloat {
        var currentY = y

        let titleAttrs: [NSAttributedString.Key: Any] = [
            .font: UIFont.systemFont(ofSize: 22, weight: .bold),
            .foregroundColor: UIColor.black
        ]
        "NOISE INCIDENT REPORT".draw(at: CGPoint(x: margin, y: currentY), withAttributes: titleAttrs)
        currentY += 32

        let dateFormatter = DateFormatter()
        dateFormatter.dateStyle = .medium
        let subtitleAttrs: [NSAttributedString.Key: Any] = [
            .font: UIFont.systemFont(ofSize: 11),
            .foregroundColor: UIColor.darkGray
        ]

        "Generated: \(dateFormatter.string(from: Date())) | Period: \(dateRange)".draw(
            at: CGPoint(x: margin, y: currentY), withAttributes: subtitleAttrs
        )
        currentY += 16

        let addresses = Set(events.compactMap(\.address))
        let locationText = addresses.isEmpty ? "Location: Not recorded" :
            addresses.count == 1 ? "Location: \(addresses.first!)" : "Location: Multiple locations"
        locationText.draw(at: CGPoint(x: margin, y: currentY), withAttributes: subtitleAttrs)
        currentY += 24

        let path = UIBezierPath()
        path.move(to: CGPoint(x: margin, y: currentY))
        path.addLine(to: CGPoint(x: pageWidth - margin, y: currentY))
        UIColor.gray.setStroke()
        path.lineWidth = 0.5
        path.stroke()
        currentY += 16

        return currentY
    }

    private func drawSummary(y: CGFloat, events: [NoiseEvent]) -> CGFloat {
        var currentY = y

        let sectionAttrs: [NSAttributedString.Key: Any] = [
            .font: UIFont.systemFont(ofSize: 14, weight: .semibold),
            .foregroundColor: UIColor.black
        ]
        let bodyAttrs: [NSAttributedString.Key: Any] = [
            .font: UIFont.systemFont(ofSize: 11),
            .foregroundColor: UIColor.darkGray
        ]

        "Summary".draw(at: CGPoint(x: margin, y: currentY), withAttributes: sectionAttrs)
        currentY += 20

        let peakEvent = events.max(by: { $0.peakDB < $1.peakDB })
        let avgDB = events.isEmpty ? 0 : events.reduce(0.0) { $0 + $1.averageDB } / Double(events.count)
        let dateFormatter = DateFormatter()
        dateFormatter.dateFormat = "MMM d, h:mm a"

        let lines = [
            "Total incidents: \(events.count)",
            "Peak dB: \(peakEvent.map { "\(Int($0.peakDB)) dB on \(dateFormatter.string(from: $0.startTime))" } ?? "N/A")",
            "Average dB across events: \(Int(avgDB)) dB",
            "Most common source: \(mostCommonTag(events))"
        ]

        for line in lines {
            line.draw(at: CGPoint(x: margin + 10, y: currentY), withAttributes: bodyAttrs)
            currentY += 16
        }
        currentY += 12
        return currentY
    }

    private func drawEventTable(y: CGFloat, events: [NoiseEvent], context: UIGraphicsPDFRendererContext, pageNum: inout Int) -> CGFloat {
        var currentY = y

        let headerAttrs: [NSAttributedString.Key: Any] = [
            .font: UIFont.systemFont(ofSize: 10, weight: .semibold),
            .foregroundColor: UIColor.black
        ]
        let cellAttrs: [NSAttributedString.Key: Any] = [
            .font: UIFont.systemFont(ofSize: 10),
            .foregroundColor: UIColor.darkGray
        ]

        "Event Log".draw(at: CGPoint(x: margin, y: currentY), withAttributes: [
            .font: UIFont.systemFont(ofSize: 14, weight: .semibold),
            .foregroundColor: UIColor.black
        ])
        currentY += 20

        let columns: [(String, CGFloat)] = [
            ("Date/Time", margin),
            ("Duration", margin + 150),
            ("Peak dB", margin + 230),
            ("Avg dB", margin + 300),
            ("Source", margin + 370),
            ("Notes", margin + 440)
        ]

        for (header, x) in columns {
            header.draw(at: CGPoint(x: x, y: currentY), withAttributes: headerAttrs)
        }
        currentY += 16

        let dateFormatter = DateFormatter()
        dateFormatter.dateFormat = "MMM d, h:mm a"

        for event in events.sorted(by: { $0.startTime < $1.startTime }) {
            if currentY > pageHeight - 80 {
                drawFooter(page: pageNum)
                context.beginPage()
                pageNum += 1
                currentY = margin
            }

            let duration = Int(event.duration)
            let durationStr = "\(duration / 60):\(String(format: "%02d", duration % 60))"

            let values = [
                dateFormatter.string(from: event.startTime),
                durationStr,
                "\(Int(event.peakDB))",
                "\(Int(event.averageDB))",
                event.tag.capitalized,
                String(event.notes.prefix(20))
            ]

            for (i, value) in values.enumerated() {
                value.draw(at: CGPoint(x: columns[i].1, y: currentY), withAttributes: cellAttrs)
            }
            currentY += 16
        }

        return currentY
    }

    private func drawEventDetail(event: NoiseEvent, auditCount: Int) {
        var currentY = margin

        let titleAttrs: [NSAttributedString.Key: Any] = [
            .font: UIFont.systemFont(ofSize: 14, weight: .semibold),
            .foregroundColor: UIColor.black
        ]
        let bodyAttrs: [NSAttributedString.Key: Any] = [
            .font: UIFont.systemFont(ofSize: 11),
            .foregroundColor: UIColor.darkGray
        ]

        let dateFormatter = DateFormatter()
        dateFormatter.dateFormat = "MMMM d, yyyy 'at' h:mm a"

        "Event: \(dateFormatter.string(from: event.startTime))".draw(
            at: CGPoint(x: margin, y: currentY), withAttributes: titleAttrs
        )
        currentY += 24

        let lines = [
            "Source: \(event.tag.capitalized)",
            "Duration: \(Int(event.duration / 60))m \(Int(event.duration) % 60)s",
            "Peak dB: \(Int(event.peakDB))",
            "Average dB: \(Int(event.averageDB))",
            event.address.map { "Location: \($0)" } ??
                (event.latitude.map { "GPS: \(String(format: "%.4f", $0)), \(String(format: "%.4f", event.longitude ?? 0))" } ?? "Location: Not recorded"),
            "Audio file: \(event.audioFilename)",
            event.photoFilename.map { "Photo: \($0)" }
        ].compactMap { $0 }.filter { !$0.isEmpty }

        for line in lines {
            line.draw(at: CGPoint(x: margin + 10, y: currentY), withAttributes: bodyAttrs)
            currentY += 16
        }

        if !event.notes.isEmpty {
            currentY += 8
            "Notes:".draw(at: CGPoint(x: margin + 10, y: currentY), withAttributes: titleAttrs)
            currentY += 18
            let rect = CGRect(x: margin + 10, y: currentY, width: pageWidth - (margin * 2) - 10, height: 120)
            event.notes.draw(in: rect, withAttributes: bodyAttrs)
            currentY += 130
        }

        // Integrity block
        currentY += 8
        "Integrity".draw(at: CGPoint(x: margin + 10, y: currentY), withAttributes: titleAttrs)
        currentY += 16
        let integrityAttrs: [NSAttributedString.Key: Any] = [
            .font: UIFont.monospacedSystemFont(ofSize: 8, weight: .regular),
            .foregroundColor: UIColor.darkGray
        ]
        for line in PDFIntegritySection.textLines(for: event, auditEntryCount: auditCount) {
            let rect = CGRect(x: margin + 10, y: currentY, width: pageWidth - margin * 2 - 10, height: 22)
            line.draw(in: rect, withAttributes: integrityAttrs)
            currentY += 11
        }
    }

    private func drawFooter(page: Int) {
        let footerAttrs: [NSAttributedString.Key: Any] = [
            .font: UIFont.systemFont(ofSize: 8),
            .foregroundColor: UIColor.gray
        ]
        let footerY = pageHeight - 30

        "Generated by SoundCase — Open Source Noise Evidence Logger".draw(
            at: CGPoint(x: margin, y: footerY), withAttributes: footerAttrs
        )
        "Audio recordings available as separate files".draw(
            at: CGPoint(x: margin, y: footerY + 10), withAttributes: footerAttrs
        )
        "Page \(page)".draw(
            at: CGPoint(x: pageWidth - margin - 40, y: footerY), withAttributes: footerAttrs
        )
    }

    private func mostCommonTag(_ events: [NoiseEvent]) -> String {
        let counts = Dictionary(grouping: events, by: \.tag).mapValues(\.count)
        return counts.max(by: { $0.value < $1.value })?.key.capitalized ?? "N/A"
    }
}
