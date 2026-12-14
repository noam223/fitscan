import Foundation
import UIKit

enum PDFExportBuilder {
    static func build(project: Project, roomId: UUID? = nil, wallId: UUID? = nil) throws -> Data {
        let rooms: [Room]
        if let roomId {
            rooms = project.rooms.filter { $0.id == roomId }
        } else {
            rooms = project.rooms
        }

        let pageRect = CGRect(x: 0, y: 0, width: 595, height: 842) // A4 points
        let renderer = UIGraphicsPDFRenderer(bounds: pageRect)

        return renderer.pdfData { context in
            for room in rooms {
                let walls = room.walls.filter { wall in
                    if let wallId { return wall.id == wallId }
                    return wall.isScanned
                }
                if walls.isEmpty {
                    context.beginPage()
                    drawHeader(project: project, room: room, in: pageRect)
                    drawLine("אין קירות שנסרקו", at: CGPoint(x: 40, y: 120), font: .systemFont(ofSize: 14))
                    continue
                }
                for wall in walls {
                    context.beginPage()
                    drawWallPage(project: project, room: room, wall: wall, in: pageRect)
                }
            }
        }
    }

    private static func drawWallPage(project: Project, room: Room, wall: Wall, in rect: CGRect) {
        drawHeader(project: project, room: room, in: rect)
        var y: CGFloat = 110

        drawLine(wall.label, at: CGPoint(x: 40, y: y), font: .boldSystemFont(ofSize: 20))
        y += 28
        drawLine(kindLabel(wall.kind), at: CGPoint(x: 40, y: y), font: .systemFont(ofSize: 13), color: .darkGray)
        y += 36

        let formatter = MeasurementFormatterUtil.shared
        drawLine("רוחב: \(formatter.dimension(wall.width))", at: CGPoint(x: 40, y: y), font: .systemFont(ofSize: 16))
        y += 24
        drawLine("גובה: \(formatter.dimension(wall.height))", at: CGPoint(x: 40, y: y), font: .systemFont(ofSize: 16))
        y += 24
        if wall.depth.isMeasured {
            drawLine("עומק: \(formatter.dimension(wall.depth))", at: CGPoint(x: 40, y: y), font: .systemFont(ofSize: 16))
            y += 24
        }

        y += 16
        drawLine("ביטחון: \(confidenceLabel(wall.width.confidence))", at: CGPoint(x: 40, y: y), font: .systemFont(ofSize: 14))
        y += 28

        if wall.skirting.present {
            drawLine("פאנל קיר — נשאר במקום", at: CGPoint(x: 40, y: y), font: .boldSystemFont(ofSize: 14))
            y += 22
            if let h = wall.skirting.heightMm {
                drawLine("גובה: \(formatter.formatMm(h))", at: CGPoint(x: 56, y: y), font: .systemFont(ofSize: 13))
                y += 20
            }
            if let t = wall.skirting.thicknessMm {
                drawLine("עובי: \(formatter.formatMm(t))", at: CGPoint(x: 56, y: y), font: .systemFont(ofSize: 13))
                y += 20
            }
            if let c = wall.skirting.clearanceHintMm {
                drawLine("פינוי: \(formatter.formatMm(c))", at: CGPoint(x: 56, y: y), font: .systemFont(ofSize: 13))
                y += 20
            }
        }

        if !wall.profileSamples.isEmpty {
            y += 20
            drawLine("פרופיל קיר (סטייה ממ״מ)", at: CGPoint(x: 40, y: y), font: .boldSystemFont(ofSize: 14))
            y += 16
            let chartRect = CGRect(x: 40, y: y, width: rect.width - 80, height: 100)
            drawProfile(wall.profileSamples, in: chartRect)
            y += 120
        }

        drawLine(
            "FitScan — מידות עם ±. לא לטעון דיוק מעבר לערך המדווח.",
            at: CGPoint(x: 40, y: rect.height - 48),
            font: .systemFont(ofSize: 10),
            color: .gray
        )
    }

    private static func drawHeader(project: Project, room: Room, in rect: CGRect) {
        drawLine("FitScan", at: CGPoint(x: 40, y: 40), font: .boldSystemFont(ofSize: 22))
        drawLine(project.name, at: CGPoint(x: 40, y: 68), font: .systemFont(ofSize: 14))
        drawLine(room.name, at: CGPoint(x: 40, y: 88), font: .systemFont(ofSize: 13), color: .darkGray)
        let date = DateFormatters.medium.string(from: Date())
        drawLine(date, at: CGPoint(x: rect.width - 200, y: 40), font: .systemFont(ofSize: 11), color: .gray)
    }

    private static func drawProfile(_ samples: [ProfileSample], in rect: CGRect) {
        let sorted = samples.sorted { $0.xMm < $1.xMm }
        guard let maxX = sorted.map(\.xMm).max(), maxX > 0 else { return }
        let maxDev = max(
            abs(sorted.map(\.deviationMm).max() ?? 1),
            abs(sorted.map(\.deviationMm).min() ?? 1),
            1
        )

        UIColor.systemGray5.setFill()
        UIBezierPath(roundedRect: rect, cornerRadius: 6).fill()

        let midY = rect.midY
        let zero = UIBezierPath()
        zero.move(to: CGPoint(x: rect.minX + 8, y: midY))
        zero.addLine(to: CGPoint(x: rect.maxX - 8, y: midY))
        UIColor.gray.setStroke()
        zero.lineWidth = 1
        zero.setLineDash([4, 3], count: 2, phase: 0)
        zero.stroke()

        let path = UIBezierPath()
        for (index, sample) in sorted.enumerated() {
            let x = rect.minX + 8 + CGFloat(sample.xMm / maxX) * (rect.width - 16)
            let y = midY - CGFloat(sample.deviationMm / maxDev) * (rect.height * 0.35)
            if index == 0 {
                path.move(to: CGPoint(x: x, y: y))
            } else {
                path.addLine(to: CGPoint(x: x, y: y))
            }
        }
        UIColor(red: 0.12, green: 0.42, blue: 0.22, alpha: 1).setStroke()
        path.lineWidth = 2
        path.stroke()
    }

    private static func drawLine(
        _ text: String,
        at point: CGPoint,
        font: UIFont,
        color: UIColor = .black
    ) {
        let attrs: [NSAttributedString.Key: Any] = [
            .font: font,
            .foregroundColor: color
        ]
        (text as NSString).draw(at: point, withAttributes: attrs)
    }

    private static func kindLabel(_ kind: WallKind) -> String {
        switch kind {
        case .fullWall: return "קיר מלא"
        case .niche: return "נישה"
        case .opening: return "פתח"
        case .custom: return "מותאם"
        }
    }

    private static func confidenceLabel(_ confidence: Confidence) -> String {
        switch confidence {
        case .low: return "נמוך"
        case .medium: return "בינוני"
        case .high: return "גבוה"
        }
    }
}
