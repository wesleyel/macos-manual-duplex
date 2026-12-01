import Foundation
import CoreGraphics
import CoreText
import AppKit

func drawText(
    _ text: String,
    at point: CGPoint,
    size: CGFloat,
    weight: NSFont.Weight = .regular,
    color: NSColor = .black,
    align: NSTextAlignment = .left,
    maxWidth: CGFloat? = nil
) {
    let para = NSMutableParagraphStyle()
    para.alignment = align
    let attrs: [NSAttributedString.Key: Any] = [
        .font: NSFont.systemFont(ofSize: size, weight: weight),
        .foregroundColor: color,
        .paragraphStyle: para,
    ]
    let attrStr = NSAttributedString(string: text, attributes: attrs)
    if let maxWidth {
        let box = attrStr.boundingRect(
            with: NSSize(width: maxWidth, height: 1000),
            options: [.usesLineFragmentOrigin, .usesFontLeading]
        )
        attrStr.draw(in: NSRect(x: point.x, y: point.y - box.height / 2, width: maxWidth, height: box.height + 4))
    } else {
        attrStr.draw(at: NSPoint(x: point.x, y: point.y))
    }
}

func drawCornerMark(ctx: CGContext, corner: CGPoint, dx: CGFloat, dy: CGFloat, color: NSColor) {
    let len: CGFloat = 24
    ctx.saveGState()
    ctx.setStrokeColor(color.cgColor)
    ctx.setLineWidth(1.5)
    ctx.move(to: CGPoint(x: corner.x, y: corner.y + dy * len))
    ctx.addLine(to: corner)
    ctx.addLine(to: CGPoint(x: corner.x + dx * len, y: corner.y))
    ctx.strokePath()

    // Small registration circle
    ctx.setLineWidth(0.9)
    ctx.strokeEllipse(in: CGRect(x: corner.x - 4, y: corner.y - 4, width: 8, height: 8))
    ctx.restoreGState()
}

func drawUpArrow(ctx: CGContext, centerX: CGFloat, topY: CGFloat, color: NSColor) {
    ctx.saveGState()
    ctx.setStrokeColor(color.cgColor)
    ctx.setLineWidth(2.0)
    ctx.move(to: CGPoint(x: centerX, y: topY - 26))
    ctx.addLine(to: CGPoint(x: centerX, y: topY))
    ctx.move(to: CGPoint(x: centerX - 7, y: topY - 9))
    ctx.addLine(to: CGPoint(x: centerX, y: topY))
    ctx.addLine(to: CGPoint(x: centerX + 7, y: topY - 9))
    ctx.strokePath()
    ctx.restoreGState()
}

func drawDownArrow(ctx: CGContext, centerX: CGFloat, bottomY: CGFloat, color: NSColor) {
    ctx.saveGState()
    ctx.setStrokeColor(color.cgColor)
    ctx.setLineWidth(1.4)
    ctx.move(to: CGPoint(x: centerX, y: bottomY + 20))
    ctx.addLine(to: CGPoint(x: centerX, y: bottomY))
    ctx.move(to: CGPoint(x: centerX - 5, y: bottomY + 7))
    ctx.addLine(to: CGPoint(x: centerX, y: bottomY))
    ctx.addLine(to: CGPoint(x: centerX + 5, y: bottomY + 7))
    ctx.strokePath()
    ctx.restoreGState()
}

let outputPath = CommandLine.arguments.count > 1
    ? CommandLine.arguments[1]
    : "Tests/duplex_calibration_3pages.pdf"

let pageW: CGFloat = 595.2 // A4 width
let pageH: CGFloat = 841.8 // A4 height
var mediaBox = CGRect(x: 0, y: 0, width: pageW, height: pageH)

let url = URL(fileURLWithPath: outputPath)
guard let ctx = CGContext(url as CFURL, mediaBox: &mediaBox, nil) else {
    fputs("Failed to create PDF context at \(outputPath)\n", stderr)
    exit(1)
}

struct PageSpec {
    let pageNum: Int
    let title: String
    let subtitle: String
    let isFront: Bool
    let accent: NSColor
    let tlTag: String
    let trTag: String
    let blTag: String
    let brTag: String
    let footerNote: String
}

let specs: [PageSpec] = [
    PageSpec(
        pageNum: 1,
        title: "P1 · 正面 (第 1 张)",
        subtitle: "双面打印校准测试页 (A4 省墨线框版)",
        isFront: true,
        accent: .systemBlue,
        tlTag: "P1-TL (透光背面应是 P2-TR)",
        trTag: "P1-TR (透光背面应是 P2-TL)",
        blTag: "P1-BL (透光背面应是 P2-BR)",
        brTag: "P1-BR (透光背面应是 P2-BL)",
        footerNote: "验收标准：1) 成叠正面朝上时 P1/P2 在最上方，P3/空白在下方；2) P1 与 P2 的 TOP 箭头同向；3) 左装订边与背面右装订边对齐。"
    ),
    PageSpec(
        pageNum: 2,
        title: "P2 · 背面 (第 1 张)",
        subtitle: "应印在 P1 背面，且 ↑ TOP 与 P1 同向",
        isFront: false,
        accent: .systemOrange,
        tlTag: "P2-TL (背面应是 P1-TR)",
        trTag: "P2-TR (背面应是 P1-TL)",
        blTag: "P2-BL (背面应是 P1-BR)",
        brTag: "P2-BR (背面应是 P1-BL)",
        footerNote: "背面校验：翻开书页时，本页右侧“装订边”应与 P1 左侧“装订边”在同一条长边上。"
    ),
    PageSpec(
        pageNum: 3,
        title: "P3 · 正面 (第 2 张)",
        subtitle: "奇数页末尾测试页（本张背面应自动留空）",
        isFront: true,
        accent: .systemTeal,
        tlTag: "P3-TL",
        trTag: "P3-TR",
        blTag: "P3-BL",
        brTag: "P3-BR",
        footerNote: "奇数页校验：本页位于第 2 张纸正面，背面为空白；整叠正面朝上时应排在 P1/P2 下方。"
    ),
]

let margin: CGFloat = 28

for spec in specs {
    ctx.beginPDFPage(nil)
    let nsCtx = NSGraphicsContext(cgContext: ctx, flipped: false)
    NSGraphicsContext.current = nsCtx

    // Thin faint border guide (low ink)
    ctx.saveGState()
    ctx.setStrokeColor(NSColor.systemGray.withAlphaComponent(0.35).cgColor)
    ctx.setLineWidth(0.75)
    ctx.setLineDash(phase: 0, lengths: [4, 4])
    ctx.stroke(CGRect(x: margin, y: margin, width: pageW - margin * 2, height: pageH - margin * 2))
    ctx.restoreGState()

    // Corner registration L-marks
    let tl = CGPoint(x: margin, y: pageH - margin)
    let tr = CGPoint(x: pageW - margin, y: pageH - margin)
    let bl = CGPoint(x: margin, y: margin)
    let br = CGPoint(x: pageW - margin, y: margin)

    drawCornerMark(ctx: ctx, corner: tl, dx: 1, dy: -1, color: spec.accent)
    drawCornerMark(ctx: ctx, corner: tr, dx: -1, dy: -1, color: spec.accent)
    drawCornerMark(ctx: ctx, corner: bl, dx: 1, dy: 1, color: spec.accent)
    drawCornerMark(ctx: ctx, corner: br, dx: -1, dy: 1, color: spec.accent)

    // Corner labels
    drawText(spec.tlTag, at: CGPoint(x: margin + 8, y: pageH - margin - 20), size: 9, weight: .semibold, color: spec.accent)
    drawText(spec.trTag, at: CGPoint(x: pageW - margin - 188, y: pageH - margin - 20), size: 9, weight: .semibold, color: spec.accent, align: .right, maxWidth: 180)
    drawText(spec.blTag, at: CGPoint(x: margin + 8, y: margin + 10), size: 9, weight: .semibold, color: spec.accent)
    drawText(spec.brTag, at: CGPoint(x: pageW - margin - 188, y: margin + 10), size: 9, weight: .semibold, color: spec.accent, align: .right, maxWidth: 180)

    // Top & Bottom orientation arrows
    drawUpArrow(ctx: ctx, centerX: pageW / 2, topY: pageH - margin - 8, color: spec.accent)
    drawText("TOP · 顶边 (页面上方)", at: CGPoint(x: pageW / 2 - 110, y: pageH - margin - 46), size: 11, weight: .bold, color: spec.accent, align: .center, maxWidth: 220)

    drawDownArrow(ctx: ctx, centerX: pageW / 2, bottomY: margin + 8, color: .darkGray)
    drawText("BOTTOM · 底边", at: CGPoint(x: pageW / 2 - 90, y: margin + 38), size: 9.5, weight: .medium, color: .darkGray, align: .center, maxWidth: 180)

    // Binding edge indicator (Left on front, Right on back)
    let bindX: CGFloat = spec.isFront ? (margin + 10) : (pageW - margin - 10)
    ctx.saveGState()
    ctx.setStrokeColor(spec.accent.withAlphaComponent(0.75).cgColor)
    ctx.setLineWidth(3.0)
    ctx.move(to: CGPoint(x: bindX, y: pageH * 0.35))
    ctx.addLine(to: CGPoint(x: bindX, y: pageH * 0.65))
    ctx.strokePath()
    ctx.restoreGState()

    let bindLabel = spec.isFront ? "◀ 装订边 (左侧)" : "装订边 (右侧) ▶"
    let bindPoint = spec.isFront
        ? CGPoint(x: margin + 18, y: pageH * 0.5)
        : CGPoint(x: pageW - margin - 138, y: pageH * 0.5)
    drawText(bindLabel, at: bindPoint, size: 10, weight: .bold, color: spec.accent, align: spec.isFront ? .left : .right, maxWidth: 120)

    // Center big label (outline-friendly low ink)
    drawText("P\(spec.pageNum)", at: CGPoint(x: pageW / 2 - 120, y: pageH * 0.55), size: 64, weight: .bold, color: spec.accent, align: .center, maxWidth: 240)
    drawText(spec.title, at: CGPoint(x: pageW / 2 - 180, y: pageH * 0.46), size: 18, weight: .semibold, color: .black, align: .center, maxWidth: 360)
    drawText(spec.subtitle, at: CGPoint(x: pageW / 2 - 200, y: pageH * 0.42), size: 12, weight: .regular, color: .darkGray, align: .center, maxWidth: 400)

    // Footer checklist
    drawText(spec.footerNote, at: CGPoint(x: margin + 24, y: margin + 72), size: 9.5, weight: .regular, color: .darkGray, align: .center, maxWidth: pageW - (margin + 24) * 2)

    NSGraphicsContext.current = nil
    ctx.endPDFPage()
}

ctx.closePDF()
print("Generated calibration PDF: \(outputPath)")
