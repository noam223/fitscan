import UIKit

enum PDFExportBuilder {
    static func build(project: Project, roomId: UUID? = nil, wallId: UUID? = nil) throws -> Data {
        let scope = ExportScope(project: project, roomId: roomId, wallId: wallId, measuredOnly: true)
        guard !scope.rooms.isEmpty else { throw ExportError.noMeasurements }
        let page = ReportPage()
        let renderer = UIGraphicsPDFRenderer(bounds: CGRect(x: 0, y: 0, width: 595, height: 842))
        return renderer.pdfData { context in
            var number = 0
            for room in scope.rooms {
                for wall in room.walls {
                    let plot = ProfilePlot(wall.profileSamples)
                    // Three sampled heights fit on A4. Keep any additional heights on continuation pages.
                    for start in stride(from: 0, to: max(1, plot.bands.count), by: 3) {
                        number += 1
                        context.beginPage()
                        page.draw(project: project, room: room, wall: wall, number: number, plot: plot, start: start)
                    }
                }
            }
        }
    }
}

enum ExportError: LocalizedError {
    case noMeasurements
    var errorDescription: String? { String(localized: "report.empty") }
}

/// Fixed ink colors keep the page legible on white paper even in system dark mode.
private struct ReportPage {
    private let ink = UIColor(red: 0.055, green: 0.112, blue: 0.135, alpha: 1)
    private let teal = UIColor(red: 0, green: 0.41, blue: 0.385, alpha: 1)
    private let amber = UIColor(red: 0.55, green: 0.29, blue: 0.01, alpha: 1)
    private let rule = UIColor(white: 0.84, alpha: 1)
    private let rtl = Bundle.main.preferredLocalizations.first?.hasPrefix("he") == true
    private let formatter = MeasurementFormatterUtil.shared

    func draw(project: Project, room: Room, wall: Wall, number: Int, plot: ProfilePlot, start: Int) {
        ink.setFill()
        UIRectFill(CGRect(x: 0, y: 0, width: 595, height: 84))
        text("FitScan", y: 23, width: 180, size: 26, color: .white, bold: true)
        text(String(localized: "report.title"), x: 230, y: 30, width: 295, size: 16, color: .white, end: true)
        text("\(project.name)   /   \(room.name)", y: 101, size: 13, color: teal, bold: true)
        text(wall.label, y: 123, size: 22, bold: true)
        let kind = String(localized: String.LocalizationValue(wall.kind.localizationKey))
        text("\(kind)   ·   \(DateFormatters.medium.string(from: wall.capture?.capturedAt ?? wall.updatedAt))",
             y: 155, size: 12)
        if wall.isDemo {
            text(String(localized: "demo.note"), y: 178, size: 13, color: amber, bold: true)
        } else if wall.needsReview {
            text(String(localized: "results.review"), y: 178, size: 13, color: amber, bold: true)
        }
        reading(String(localized: "walls.width"), wall.width, y: 206)
        reading(String(localized: "walls.height"), wall.height, y: 252)
        if wall.depth.isMeasured { reading(String(localized: "walls.depth"), wall.depth, y: 298) }
        skirting(wall.skirting)
        if let sentence = wall.profileSummarySentence {
            text(String(localized: "walls.profile"), y: 443, size: 16, color: teal, bold: true)
            text(sentence, y: 466, size: 12)
            for (index, band) in plot.bands.dropFirst(start).prefix(3).enumerated() {
                drawBand(band, plot: plot, y: 491 + CGFloat(index) * 77)
            }
            text(String(localized: "walls.profile.help"), y: 728, size: 10)
            if wall.hasManualEdits {
                text(String(localized: "results.profile.note"), y: 750, size: 11, color: amber)
            }
        }
        divider(785)
        text(String(localized: "report.footer"), y: 799, width: 465, size: 11)
        text(String(number), x: 475, y: 797, width: 50, size: 13, color: teal, bold: true, end: true)
    }

    private func reading(_ name: String, _ dimension: DimensionMm, y: CGFloat) {
        divider(y)
        text(name, y: y + 12, width: 84, size: 14, bold: true)
        text(formatter.dimension(dimension), x: 90, y: y + 10, width: 255, size: 17, bold: true)
        guard dimension.isMeasured else { return }
        let quality = "\(String(localized: "walls.confidence")): \(dimension.confidenceLabel)"
        text(quality, x: 348, y: y + 5, width: 177, size: 12,
             color: dimension.confidence == .low ? amber : teal, bold: true, end: true)
        text(dimension.sourceLabel, x: 348, y: y + 23, width: 177, size: 11, end: true)
    }

    private func skirting(_ info: SkirtingInfo) {
        divider(344)
        text(String(localized: "walls.skirting"), y: 354, size: 16, color: teal, bold: true)
        guard info.present else {
            text(String(localized: "results.skirting.absent"), y: 380, size: 13)
            return
        }
        text(info.source?.label ?? String(localized: "source.unknown"), x: 310, y: 354, width: 215, size: 12, end: true)
        let fields = [(String(localized: "walls.skirting.height"), info.heightMm),
                      (String(localized: "walls.skirting.thickness"), info.thicknessMm),
                      (String(localized: "walls.skirting.clearance"), info.clearanceHintMm)]
        for (index, entry) in fields.enumerated() {
            let value = entry.1.map(formatter.formatMm) ?? String(localized: "results.missing")
            text("\(entry.0): \(value)", x: CGFloat(index) * 175, y: 382, width: 171, size: 12, bold: index == 2)
        }
        text(String(localized: "results.skirting.hint"), y: 408, size: 11, color: amber)
    }

    private func drawBand(_ band: ProfilePlot.Band, plot: ProfilePlot, y: CGFloat) {
        let height = formatter.formatMm(Int(band.height.rounded()))
        let span = formatter.formatMm(Int(plot.span.rounded()))
        let scale = formatter.formatMm(plot.limit)
        text(String(format: String(localized: "results.band.value"), height), y: y, width: 205, size: 11, bold: true)
        text("\u{2066}0 … \(span)   |   −\(plot.limit) … +\(scale)\u{2069}", x: 205, y: y, width: 320, size: 11, end: true)
        let rect = CGRect(x: 38, y: y + 20, width: 519, height: 44)
        let zero = UIBezierPath()
        zero.move(to: CGPoint(x: rect.minX, y: rect.midY))
        zero.addLine(to: CGPoint(x: rect.maxX, y: rect.midY))
        zero.setLineDash([4, 4], count: 2, phase: 0)
        UIColor.gray.setStroke()
        zero.stroke()
        let curve = UIBezierPath()
        teal.setFill()
        for (i, sample) in band.samples.enumerated() {
            let p = plot.point(sample, in: rect)
            if i == 0 { curve.move(to: p) } else { curve.addLine(to: p) }
            UIBezierPath(ovalIn: CGRect(x: p.x - 2, y: p.y - 2, width: 4, height: 4)).fill()
        }
        teal.setStroke()
        curve.lineWidth = 1.5
        curve.stroke()
    }

    private func divider(_ y: CGFloat) {
        rule.setFill()
        UIRectFill(CGRect(x: 35, y: y, width: 525, height: 0.6))
    }

    private func text(_ value: String, x: CGFloat = 0, y: CGFloat, width: CGFloat = 525,
                      size: CGFloat, color: UIColor? = nil, bold: Bool = false, end: Bool = false) {
        let paragraph = NSMutableParagraphStyle()
        paragraph.alignment = rtl != end ? .right : .left
        paragraph.baseWritingDirection = rtl ? .rightToLeft : .leftToRight
        paragraph.lineBreakMode = .byTruncatingTail
        let font = UIFont.monospacedDigitSystemFont(ofSize: size, weight: bold ? .semibold : .regular)
        let bounds = CGRect(x: rtl ? 560 - x - width : 35 + x, y: y, width: width, height: ceil(font.lineHeight) + 2)
        (value as NSString).draw(in: bounds, withAttributes: [
            .font: font, .paragraphStyle: paragraph, .foregroundColor: color ?? ink
        ])
    }
}
