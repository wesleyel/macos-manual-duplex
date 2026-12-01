import Foundation
import PDFKit
import CoreGraphics
import CoreText

private func assertTrue(_ cond: Bool, _ msg: String, file: String = #file, line: Int = #line) {
    if !cond {
        fputs("FAIL [\(file):\(line)]: \(msg)\n", stderr)
        exit(1)
    }
}

private func makeSamplePDF(pages: [String], size: CGSize) -> PDFDocument {
    let data = NSMutableData()
    var mediaBox = CGRect(origin: .zero, size: size)
    guard let consumer = CGDataConsumer(data: data as CFMutableData),
          let ctx = CGContext(consumer: consumer, mediaBox: &mediaBox, nil)
    else {
        fatalError("Could not create CGContext")
    }
    for label in pages {
        ctx.beginPDFPage(nil)
        let attr = CFAttributedStringCreate(nil, label as CFString, nil)!
        let line = CTLineCreateWithAttributedString(attr)
        ctx.textPosition = CGPoint(x: 60, y: size.height - 80)
        CTLineDraw(line, ctx)
        ctx.endPDFPage()
    }
    ctx.closePDF()
    return PDFDocument(data: data as Data)!
}

private func roundTrip(_ doc: PDFDocument) -> PDFDocument {
    let tmp = FileManager.default.temporaryDirectory.appendingPathComponent("test-\(UUID().uuidString).pdf")
    defer { try? FileManager.default.removeItem(at: tmp) }
    assertTrue(doc.write(to: tmp), "Failed to write PDF to \(tmp.path)")
    guard let reloaded = PDFDocument(url: tmp) else {
        assertTrue(false, "Failed to reload written PDF")
        fatalError()
    }
    return reloaded
}

private func pageText(_ doc: PDFDocument, _ idx: Int) -> String {
    return (doc.page(at: idx)?.string ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
}

/// Simulates Epson L3150 rear-feed, face-up physical stack transformations.
/// Returns top-to-bottom `(front, back)` pairs after the user turns the finished stack face-up to read.
private func simulateRearFaceUpStack(plan: DuplexSplitPlan) -> [(front: String, back: String)] {
    let p1 = roundTrip(plan.pass1Document)
    let p2 = roundTrip(plan.pass2Document)

    var pass1Pages = (0..<p1.pageCount).map { pageText(p1, $0) }
    var pass2Pages = (0..<p2.pageCount).map { pageText(p2, $0) }

    // Printer prints according to OutputOrder: Normal prints [0..n-1]; Reverse prints [n-1..0].
    if plan.pass1OutputOrder == "Reverse" { pass1Pages.reverse() }
    if plan.pass2OutputOrder == "Reverse" { pass2Pages.reverse() }

    // Pass 1 lands face-up: first printed sheet is at bottom, last printed sheet is on top.
    // Stack bottom-to-top == pass1Pages. Flipping left-to-right into rear tray puts
    // the bottom sheet (pass1Pages[0]) at the FRONT (fed 1st) and top sheet at the BACK.
    let rearTrayOrder = pass1Pages

    // Pass 2 prints onto rearTrayOrder in pass2Pages order, landing face-up (back on top, front down):
    var trayBottomToTop: [(front: String, back: String)] = []
    for i in 0..<rearTrayOrder.count {
        trayBottomToTop.append((front: rearTrayOrder[i], back: pass2Pages[i]))
    }

    // Turning the whole stack over so front faces UP puts trayBottomToTop[0] on TOP:
    return trayBottomToTop
}

private func runAllTests() {
    // 1. Option tokenization & parsing
    let rawOpts = "PageSize=A4 job-uuid=urn:uuid:1234 title=\"My \\\"Doc\\\"\" EPIJ_Qual=303 noCollate sides=one-sided"
    let items = CupsOptionParser.parse(rawOpts)
    assertTrue(items.count == 6, "Expected 6 parsed options, got \(items.count)")
    assertTrue(CupsOptionParser.resolveCollate(items: items) == false, "noCollate should resolve false")
    assertTrue(CupsOptionParser.resolveDuplexMode(items: items, ppdDefault: .longEdge) == .off, "sides=one-sided must resolve .off")

    let optsDuplex = CupsOptionParser.parse("Duplex=DuplexTumble PageSize=A4 MediaType=0 EPIJ_BSSv=1 copies=3")
    assertTrue(CupsOptionParser.resolveDuplexMode(items: optsDuplex, ppdDefault: .longEdge) == .shortEdge, "Duplex=DuplexTumble should resolve .shortEdge")
    assertTrue(CupsOptionParser.resolveCollate(items: optsDuplex) == true, "Default collate should be true")

    let fwd = CupsOptionParser.forwardableOptions(from: optsDuplex, forceDisableSkipBlank: true)
    assertTrue(fwd.contains("PageSize=A4"), "PageSize should be forwarded")
    assertTrue(fwd.contains("MediaType=0"), "MediaType should be forwarded")
    assertTrue(fwd.contains("EPIJ_BSSv=0"), "EPIJ_BSSv=0 should be forced on Pass 2")
    assertTrue(!fwd.contains("EPIJ_BSSv=1"), "EPIJ_BSSv=1 should be replaced")
    assertTrue(!fwd.contains("Duplex=DuplexTumble"), "Duplex should be stripped")
    assertTrue(!fwd.contains("copies=3"), "copies should be stripped")

    // 2. Single-page and simplex passthrough
    let a4 = CGSize(width: 595.2, height: 841.8)
    let doc1 = makeSamplePDF(pages: ["PAGE_1"], size: a4)
    assertTrue(PDFDuplexPlanner.buildSplitPlan(source: doc1, duplexMode: .longEdge, flipMode: .rearFaceUp, copies: 1, collate: true) == nil, "1-page PDF should bypass split")

    let doc4 = makeSamplePDF(pages: ["PAGE_1", "PAGE_2", "PAGE_3", "PAGE_4"], size: a4)
    assertTrue(PDFDuplexPlanner.buildSplitPlan(source: doc4, duplexMode: .off, flipMode: .rearFaceUp, copies: 1, collate: true) == nil, "Duplex off should bypass split")

    // 3. 4-page Long-Edge RearFaceUp: Normal output order + 180 deg rotation on Pass 2 (with short-edge flip)
    let plan4 = PDFDuplexPlanner.buildSplitPlan(source: doc4, duplexMode: .longEdge, flipMode: .rearFaceUp, copies: 1, collate: true)!
    assertTrue(plan4.hasTrailingBlank == false, "4 pages should not have trailing blank")
    assertTrue(plan4.pass1OutputOrder == "Normal" && plan4.pass2OutputOrder == "Normal", "RearFaceUp must use Normal output order for natural reading stack")
    let p4_1 = roundTrip(plan4.pass1Document)
    let p4_2 = roundTrip(plan4.pass2Document)
    assertTrue(p4_1.pageCount == 2 && p4_2.pageCount == 2, "Expected 2 sheets each")
    assertTrue(pageText(p4_1, 0) == "PAGE_1" && pageText(p4_1, 1) == "PAGE_3", "Pass 1 should be [1, 3]")
    assertTrue(pageText(p4_2, 0) == "PAGE_2" && pageText(p4_2, 1) == "PAGE_4", "Pass 2 should be [2, 4]")
    assertTrue(p4_2.page(at: 0)?.rotation == 180 && p4_2.page(at: 1)?.rotation == 180, "RearFaceUp Long-edge Pass 2 rotation should be 180 with short-edge flip")
    let sim4 = simulateRearFaceUpStack(plan: plan4)
    assertTrue(sim4.count == 2 && sim4[0] == ("PAGE_1", "PAGE_2") && sim4[1] == ("PAGE_3", "PAGE_4"), "4-page stack must be in natural order [(1,2),(3,4)]")

    // 4. 7-page Long-Edge RearFaceUp (exact user scenario)
    let doc7 = makeSamplePDF(pages: ["P1", "P2", "P3", "P4", "P5", "P6", "P7"], size: a4)
    let plan7 = PDFDuplexPlanner.buildSplitPlan(source: doc7, duplexMode: .longEdge, flipMode: .rearFaceUp, copies: 1, collate: true)!
    assertTrue(plan7.hasTrailingBlank == true, "7 pages should have trailing blank")
    let p7_2 = roundTrip(plan7.pass2Document)
    assertTrue(p7_2.pageCount == 4, "7 pages needs 4 sheets")
    assertTrue(p7_2.page(at: 3)?.rotation == 180, "Blank trailing page rotation should be 180 for long-edge")
    let blankBox = p7_2.page(at: 3)!.bounds(for: .mediaBox)
    assertTrue(abs(blankBox.width - a4.width) < 0.5 && abs(blankBox.height - a4.height) < 0.5, "Blank page size must match A4, got \(blankBox)")
    let sim7 = simulateRearFaceUpStack(plan: plan7)
    assertTrue(
        sim7.count == 4 &&
        sim7[0] == ("P1", "P2") &&
        sim7[1] == ("P3", "P4") &&
        sim7[2] == ("P5", "P6") &&
        sim7[3] == ("P7", ""),
        "7-page stack must read top-to-bottom as (1,2), (3,4), (5,6), (7,blank), got \(sim7)"
    )

    // 5. 3-page Short-Edge RearFaceUp (0 deg rotation) + FrontFaceDown contrast
    let doc3 = makeSamplePDF(pages: ["PAGE_1", "PAGE_2", "PAGE_3"], size: a4)
    let plan3Short = PDFDuplexPlanner.buildSplitPlan(source: doc3, duplexMode: .shortEdge, flipMode: .rearFaceUp, copies: 1, collate: true)!
    let p3s_2 = roundTrip(plan3Short.pass2Document)
    assertTrue(p3s_2.page(at: 0)?.rotation == 0 && p3s_2.page(at: 1)?.rotation == 0, "RearFaceUp Short-edge Pass 2 rotation should be 0")

    let plan3LaserLong = PDFDuplexPlanner.buildSplitPlan(source: doc3, duplexMode: .longEdge, flipMode: .frontFaceDown, copies: 1, collate: true)!
    assertTrue(roundTrip(plan3LaserLong.pass2Document).page(at: 0)?.rotation == 0, "FrontFaceDown Long-edge Pass 2 rotation should be 0")
    let plan3LaserShort = PDFDuplexPlanner.buildSplitPlan(source: doc3, duplexMode: .shortEdge, flipMode: .frontFaceDown, copies: 1, collate: true)!
    assertTrue(roundTrip(plan3LaserShort.pass2Document).page(at: 0)?.rotation == 180, "FrontFaceDown Short-edge Pass 2 rotation should be 180")

    // 6. 3-page x 2 copies Collated vs Uncollated on RearFaceUp
    let plan3c = PDFDuplexPlanner.buildSplitPlan(source: doc3, duplexMode: .longEdge, flipMode: .rearFaceUp, copies: 2, collate: true)!
    let sim3c = simulateRearFaceUpStack(plan: plan3c)
    assertTrue(
        sim3c.count == 4 &&
        sim3c[0] == ("PAGE_1", "PAGE_2") &&
        sim3c[1] == ("PAGE_3", "") &&
        sim3c[2] == ("PAGE_1", "PAGE_2") &&
        sim3c[3] == ("PAGE_3", ""),
        "Collated 2-copy stack mismatch: \(sim3c)"
    )

    let plan3u = PDFDuplexPlanner.buildSplitPlan(source: doc3, duplexMode: .longEdge, flipMode: .rearFaceUp, copies: 2, collate: false)!
    let sim3u = simulateRearFaceUpStack(plan: plan3u)
    assertTrue(
        sim3u.count == 4 &&
        sim3u[0] == ("PAGE_1", "PAGE_2") &&
        sim3u[1] == ("PAGE_1", "PAGE_2") &&
        sim3u[2] == ("PAGE_3", "") &&
        sim3u[3] == ("PAGE_3", ""),
        "Uncollated 2-copy stack mismatch: \(sim3u)"
    )

    // 7. Landscape Long-Edge & Short-Edge on RearFaceUp
    let a4Land = CGSize(width: 841.8, height: 595.2)
    let docLand = makeSamplePDF(pages: ["L1", "L2"], size: a4Land)
    let planLandLong = PDFDuplexPlanner.buildSplitPlan(source: docLand, duplexMode: .longEdge, flipMode: .rearFaceUp, copies: 1, collate: true)!
    let pll_2 = roundTrip(planLandLong.pass2Document)
    assertTrue(pll_2.page(at: 0)?.rotation == 180, "Landscape RearFaceUp long-edge should rotate 180")
    let lBox = pll_2.page(at: 0)!.bounds(for: .mediaBox)
    assertTrue(abs(lBox.width - a4Land.width) < 0.5 && abs(lBox.height - a4Land.height) < 0.5, "Landscape bounds must be preserved")

    let planLandShort = PDFDuplexPlanner.buildSplitPlan(source: docLand, duplexMode: .shortEdge, flipMode: .rearFaceUp, copies: 1, collate: true)!
    assertTrue(roundTrip(planLandShort.pass2Document).page(at: 0)?.rotation == 0, "Landscape RearFaceUp short-edge should rotate 0")

    print("ALL 7 TEST SUITES PASSED!")
}

@main
struct TestRunner {
    static func main() {
        runAllTests()
    }
}
