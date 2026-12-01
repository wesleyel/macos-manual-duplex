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

    // 3. 4-page Long-Edge RearFaceUp
    let plan4 = PDFDuplexPlanner.buildSplitPlan(source: doc4, duplexMode: .longEdge, flipMode: .rearFaceUp, copies: 1, collate: true)!
    assertTrue(plan4.hasTrailingBlank == false, "4 pages should not have trailing blank")
    assertTrue(plan4.pass1OutputOrder == "Reverse" && plan4.pass2OutputOrder == "Reverse", "RearFaceUp must use Reverse output order")
    let p4_1 = roundTrip(plan4.pass1Document)
    let p4_2 = roundTrip(plan4.pass2Document)
    assertTrue(p4_1.pageCount == 2 && p4_2.pageCount == 2, "Expected 2 sheets each")
    assertTrue(pageText(p4_1, 0) == "PAGE_1" && pageText(p4_1, 1) == "PAGE_3", "Pass 1 should be [1, 3]")
    assertTrue(pageText(p4_2, 0) == "PAGE_2" && pageText(p4_2, 1) == "PAGE_4", "Pass 2 should be [2, 4]")
    assertTrue(p4_2.page(at: 0)?.rotation == 0 && p4_2.page(at: 1)?.rotation == 0, "Long-edge Pass 2 rotation should be 0")

    // 4. 3-page Short-Edge RearFaceUp (blank padding + 180° rotation)
    let doc3 = makeSamplePDF(pages: ["PAGE_1", "PAGE_2", "PAGE_3"], size: a4)
    let plan3 = PDFDuplexPlanner.buildSplitPlan(source: doc3, duplexMode: .shortEdge, flipMode: .rearFaceUp, copies: 1, collate: true)!
    assertTrue(plan3.hasTrailingBlank == true, "3 pages should have trailing blank")
    let p3_1 = roundTrip(plan3.pass1Document)
    let p3_2 = roundTrip(plan3.pass2Document)
    assertTrue(p3_1.pageCount == 2 && p3_2.pageCount == 2, "Expected 2 sheets in Pass 1 & Pass 2")
    assertTrue(pageText(p3_1, 0) == "PAGE_1" && pageText(p3_1, 1) == "PAGE_3", "Pass 1 should be [1, 3]")
    assertTrue(pageText(p3_2, 0) == "PAGE_2" && pageText(p3_2, 1) == "", "Pass 2 should be [2, blank]")
    assertTrue(p3_2.page(at: 0)?.rotation == 180 && p3_2.page(at: 1)?.rotation == 180, "Short-edge Pass 2 rotation should be 180")
    let blankBox = p3_2.page(at: 1)!.bounds(for: .mediaBox)
    assertTrue(abs(blankBox.width - a4.width) < 0.5 && abs(blankBox.height - a4.height) < 0.5, "Blank page size must match A4, got \(blankBox)")

    // 5. 3-page x 2 copies Collated vs Uncollated
    let plan3c = PDFDuplexPlanner.buildSplitPlan(source: doc3, duplexMode: .longEdge, flipMode: .rearFaceUp, copies: 2, collate: true)!
    let p3c_1 = roundTrip(plan3c.pass1Document)
    let p3c_2 = roundTrip(plan3c.pass2Document)
    assertTrue(p3c_1.pageCount == 4 && p3c_2.pageCount == 4, "2 copies of 3 pages should be 4 sheets per pass")
    assertTrue((0..<4).map { pageText(p3c_1, $0) } == ["PAGE_1", "PAGE_3", "PAGE_1", "PAGE_3"], "Collated Pass 1 mismatch")
    assertTrue((0..<4).map { pageText(p3c_2, $0) } == ["PAGE_2", "", "PAGE_2", ""], "Collated Pass 2 mismatch")

    let plan3u = PDFDuplexPlanner.buildSplitPlan(source: doc3, duplexMode: .longEdge, flipMode: .rearFaceUp, copies: 2, collate: false)!
    let p3u_1 = roundTrip(plan3u.pass1Document)
    let p3u_2 = roundTrip(plan3u.pass2Document)
    assertTrue((0..<4).map { pageText(p3u_1, $0) } == ["PAGE_1", "PAGE_1", "PAGE_3", "PAGE_3"], "Uncollated Pass 1 mismatch")
    assertTrue((0..<4).map { pageText(p3u_2, $0) } == ["PAGE_2", "PAGE_2", "", ""], "Uncollated Pass 2 mismatch")

    // 6. Landscape Short-Edge
    let a4Land = CGSize(width: 841.8, height: 595.2)
    let docLand = makeSamplePDF(pages: ["L1", "L2"], size: a4Land)
    let planLand = PDFDuplexPlanner.buildSplitPlan(source: docLand, duplexMode: .shortEdge, flipMode: .rearFaceUp, copies: 1, collate: true)!
    let pl_2 = roundTrip(planLand.pass2Document)
    assertTrue(pl_2.page(at: 0)?.rotation == 180, "Landscape short-edge should rotate 180")
    let lBox = pl_2.page(at: 0)!.bounds(for: .mediaBox)
    assertTrue(abs(lBox.width - a4Land.width) < 0.5 && abs(lBox.height - a4Land.height) < 0.5, "Landscape bounds must be preserved")

    print("ALL 6 TEST SUITES PASSED!")
}

@main
struct TestRunner {
    static func main() {
        runAllTests()
    }
}
