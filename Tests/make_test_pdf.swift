import Foundation
import CoreGraphics
import AppKit

func drawCornerText(
    _ text: String,
    at point: CGPoint,
    size: CGFloat = 7.5,
    weight: NSFont.Weight = .medium,
    color: NSColor,
    align: NSTextAlignment = .left,
    width: CGFloat = 140
) {
    let para = NSMutableParagraphStyle()
    para.alignment = align
    let attrs: [NSAttributedString.Key: Any] = [
        .font: NSFont.systemFont(ofSize: size, weight: weight),
        .foregroundColor: color,
        .paragraphStyle: para,
    ]
    let attrStr = NSAttributedString(string: text, attributes: attrs)
    attrStr.draw(in: NSRect(x: point.x, y: point.y, width: width, height: 14))
}

func drawTinyCornerL(ctx: CGContext, corner: CGPoint, dx: CGFloat, dy: CGFloat, color: NSColor) {
    let len: CGFloat = 12
    ctx.saveGState()
    ctx.setStrokeColor(color.cgColor)
    ctx.setLineWidth(1.0)
    ctx.move(to: CGPoint(x: corner.x, y: corner.y + dy * len))
    ctx.addLine(to: corner)
    ctx.addLine(to: CGPoint(x: corner.x + dx * len, y: corner.y))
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

struct CornerPageSpec {
    let accent: NSColor
    let tl: String
    let tr: String
    let bl: String
    let br: String
}

let specs: [CornerPageSpec] = [
    CornerPageSpec(
        accent: .systemBlue,
        tl: "↑ P1正·TL (装订边)",
        tr: "↑ P1正·TR",
        bl: "P1·BL",
        br: "P1·BR"
    ),
    CornerPageSpec(
        accent: .systemOrange,
        tl: "↑ P2背·TL",
        tr: "↑ P2背·TR (装订边)",
        bl: "P2·BL",
        br: "P2·BR"
    ),
    CornerPageSpec(
        accent: .systemTeal,
        tl: "↑ P3正·TL (背面应空)",
        tr: "↑ P3正·TR",
        bl: "P3·BL",
        br: "P3·BR"
    ),
]

let m: CGFloat = 16 // tight 16pt (~5.6mm) corner margin, keeping ~98% of sheet completely blank

for spec in specs {
    ctx.beginPDFPage(nil)
    let nsCtx = NSGraphicsContext(cgContext: ctx, flipped: false)
    NSGraphicsContext.current = nsCtx

    drawTinyCornerL(ctx: ctx, corner: CGPoint(x: m, y: pageH - m), dx: 1, dy: -1, color: spec.accent)
    drawTinyCornerL(ctx: ctx, corner: CGPoint(x: pageW - m, y: pageH - m), dx: -1, dy: -1, color: spec.accent)
    drawTinyCornerL(ctx: ctx, corner: CGPoint(x: m, y: m), dx: 1, dy: 1, color: spec.accent)
    drawTinyCornerL(ctx: ctx, corner: CGPoint(x: pageW - m, y: m), dx: -1, dy: 1, color: spec.accent)

    drawCornerText(spec.tl, at: CGPoint(x: m + 4, y: pageH - m - 15), weight: .bold, color: spec.accent, align: .left)
    drawCornerText(spec.tr, at: CGPoint(x: pageW - m - 144, y: pageH - m - 15), weight: .bold, color: spec.accent, align: .right)
    drawCornerText(spec.bl, at: CGPoint(x: m + 4, y: m + 2), weight: .medium, color: spec.accent, align: .left)
    drawCornerText(spec.br, at: CGPoint(x: pageW - m - 144, y: m + 2), weight: .medium, color: spec.accent, align: .right)

    NSGraphicsContext.current = nil
    ctx.endPDFPage()
}

ctx.closePDF()
print("Generated ultra-minimal corner calibration PDF: \(outputPath)")
