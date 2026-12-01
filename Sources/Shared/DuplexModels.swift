import Foundation
import PDFKit
import CoreGraphics

public enum DuplexPaths {
    public static let supportRoot = "/Library/Application Support/ManualDuplex"
    public static let pendingDir = supportRoot + "/pending"
    public static let responsesDir = supportRoot + "/responses"
    public static let appBundlePath = "/Library/Printers/ManualDuplex/ManualDuplexPrompt.app"
    public static let notifyName = "com.local.manualduplex.pending"
}

public enum DuplexMode: String, Codable, Equatable {
    case off = "None"
    case longEdge = "DuplexNoTumble"
    case shortEdge = "DuplexTumble"
}

public enum FlipMode: String, Codable, Equatable {
    case rearFaceUp = "RearFaceUp"
    case frontFaceDown = "FrontFaceDown"
}

public struct PromptRequest: Codable, Equatable {
    public let token: String
    public let jobId: String
    public let jobTitle: String
    public let targetPrinter: String
    public let duplexMode: DuplexMode
    public let flipMode: FlipMode
    public let totalSourcePages: Int
    public let pass1Sheets: Int
    public let pass2Sheets: Int
    public let hasTrailingBlank: Bool
    public let copies: Int
    public let createdAt: TimeInterval

    public init(
        token: String,
        jobId: String,
        jobTitle: String,
        targetPrinter: String,
        duplexMode: DuplexMode,
        flipMode: FlipMode,
        totalSourcePages: Int,
        pass1Sheets: Int,
        pass2Sheets: Int,
        hasTrailingBlank: Bool,
        copies: Int,
        createdAt: TimeInterval = Date().timeIntervalSince1970
    ) {
        self.token = token
        self.jobId = jobId
        self.jobTitle = jobTitle
        self.targetPrinter = targetPrinter
        self.duplexMode = duplexMode
        self.flipMode = flipMode
        self.totalSourcePages = totalSourcePages
        self.pass1Sheets = pass1Sheets
        self.pass2Sheets = pass2Sheets
        self.hasTrailingBlank = hasTrailingBlank
        self.copies = copies
        self.createdAt = createdAt
    }
}

public struct PromptResponse: Codable, Equatable {
    public enum Action: String, Codable {
        case `continue` = "continue"
        case cancel = "cancel"
    }

    public let token: String
    public let action: Action
    public let respondedAt: TimeInterval

    public init(token: String, action: Action, respondedAt: TimeInterval = Date().timeIntervalSince1970) {
        self.token = token
        self.action = action
        self.respondedAt = respondedAt
    }
}

public struct CupsOptionItem: Equatable {
    public let key: String
    public let value: String?
    public let negated: Bool

    public var rawOptionArgument: String {
        if let value {
            return "\(key)=\(value)"
        }
        return negated ? "no\(key)" : key
    }
}

public enum CupsOptionParser {
    /// Options consumed by cgpdftopdf or internal to CUPS that should NOT be forwarded to the underlying printer.
    private static let strippedKeys: Set<String> = [
        "duplex",
        "sides",
        "mdflipmode",
        "outputorder",
        "collate",
        "copies",
        "page-ranges",
        "page-set",
        "number-up",
        "number-up-layout",
        "fit-to-page",
        "fitplot",
        "scaling",
        "natural-scaling",
        "orientation-requested",
        "landscape",
        "mirror",
        "job-uuid",
        "job-originating-host-name",
        "job-originating-user-name",
        "time-at-creation",
        "time-at-processing",
        "job-sheets",
        "auth-info-required",
        "printer-state-reasons",
        "cupsmanualcopies",
    ]

    /// Tokenize a CUPS argv[5] option string respecting single/double quotes and backslashes.
    public static func tokenize(_ raw: String) -> [String] {
        var tokens: [String] = []
        var current = ""
        var inSingleQuote = false
        var inDoubleQuote = false
        var escaping = false
        var hasContent = false

        for ch in raw {
            if escaping {
                current.append(ch)
                escaping = false
                hasContent = true
                continue
            }
            if ch == "\\" && !inSingleQuote {
                escaping = true
                hasContent = true
                continue
            }
            if ch == "'" && !inDoubleQuote {
                inSingleQuote.toggle()
                hasContent = true
                continue
            }
            if ch == "\"" && !inSingleQuote {
                inDoubleQuote.toggle()
                hasContent = true
                continue
            }
            if ch.isWhitespace && !inSingleQuote && !inDoubleQuote {
                if hasContent {
                    tokens.append(current)
                    current = ""
                    hasContent = false
                }
                continue
            }
            current.append(ch)
            hasContent = true
        }
        if hasContent {
            tokens.append(current)
        }
        return tokens
    }

    public static func parse(_ raw: String) -> [CupsOptionItem] {
        tokenize(raw).compactMap { token in
            guard !token.isEmpty else { return nil }
            if let eqIdx = token.firstIndex(of: "=") {
                let k = String(token[..<eqIdx])
                let v = String(token[token.index(after: eqIdx)...])
                guard !k.isEmpty else { return nil }
                return CupsOptionItem(key: k, value: v, negated: false)
            }
            if token.lowercased().hasPrefix("no"), token.count > 2 {
                let k = String(token.dropFirst(2))
                return CupsOptionItem(key: k, value: nil, negated: true)
            }
            return CupsOptionItem(key: token, value: nil, negated: false)
        }
    }

    public static func resolveDuplexMode(
        items: [CupsOptionItem],
        ppdDefault: DuplexMode = .longEdge
    ) -> DuplexMode {
        var duplexOpt: DuplexMode?
        var sidesOpt: DuplexMode?

        for item in items {
            let k = item.key.lowercased()
            if k == "duplex" {
                if item.negated {
                    duplexOpt = .off
                } else if let v = item.value?.lowercased() {
                    switch v {
                    case "none", "simplex", "off", "false", "0":
                        duplexOpt = .off
                    case "duplexnotumble", "long", "long-edge":
                        duplexOpt = .longEdge
                    case "duplextumble", "short", "short-edge":
                        duplexOpt = .shortEdge
                    default:
                        break
                    }
                }
            } else if k == "sides", let v = item.value?.lowercased() {
                switch v {
                case "one-sided", "1":
                    sidesOpt = .off
                case "two-sided-long-edge":
                    sidesOpt = .longEdge
                case "two-sided-short-edge":
                    sidesOpt = .shortEdge
                default:
                    break
                }
            }
        }

        // macOS Print dialog updates `sides` reliably; honor `sides` first if present, then `Duplex`.
        return sidesOpt ?? duplexOpt ?? ppdDefault
    }

    public static func resolveFlipMode(
        items: [CupsOptionItem],
        uriQueryFlip: FlipMode?,
        ppdDefault: FlipMode = .rearFaceUp
    ) -> FlipMode {
        for item in items where item.key.lowercased() == "mdflipmode" {
            if let v = item.value?.lowercased() {
                if v == "frontfacedown" || v == "front_face_down" {
                    return .frontFaceDown
                }
                if v == "rearfaceup" || v == "rear_face_up" {
                    return .rearFaceUp
                }
            }
        }
        return uriQueryFlip ?? ppdDefault
    }

    public static func resolveCollate(items: [CupsOptionItem]) -> Bool {
        var collate = true
        for item in items where item.key.lowercased() == "collate" {
            if item.negated {
                collate = false
            } else if let v = item.value?.lowercased() {
                collate = !(v == "false" || v == "0" || v == "no" || v == "off")
            } else {
                collate = true
            }
        }
        return collate
    }

    public static func forwardableOptions(
        from items: [CupsOptionItem],
        forceDisableSkipBlank: Bool = false
    ) -> [String] {
        var result: [String] = []
        for item in items {
            let lower = item.key.lowercased()
            if strippedKeys.contains(lower) { continue }
            if forceDisableSkipBlank && lower == "epij_bssv" { continue }
            result.append(item.rawOptionArgument)
        }
        if forceDisableSkipBlank {
            result.append("EPIJ_BSSv=0")
        }
        return result
    }

    public static func readPPDDefaults(at ppdPath: String?) -> (duplex: DuplexMode, flip: FlipMode) {
        guard let ppdPath,
              let content = try? String(contentsOfFile: ppdPath, encoding: .utf8)
        else {
            return (.longEdge, .rearFaceUp)
        }
        var duplex = DuplexMode.longEdge
        var flip = FlipMode.rearFaceUp
        for line in content.split(separator: "\n") {
            if line.hasPrefix("*DefaultDuplex:") {
                let val = line.dropFirst("*DefaultDuplex:".count).trimmingCharacters(in: .whitespacesAndNewlines)
                if let parsed = DuplexMode(rawValue: val) {
                    duplex = parsed
                }
            } else if line.hasPrefix("*DefaultMDFlipMode:") {
                let val = line.dropFirst("*DefaultMDFlipMode:".count).trimmingCharacters(in: .whitespacesAndNewlines)
                if let parsed = FlipMode(rawValue: val) {
                    flip = parsed
                }
            }
        }
        return (duplex, flip)
    }
}

public struct DuplexSplitPlan {
    public let pass1Document: PDFDocument
    public let pass2Document: PDFDocument
    public let totalSourcePages: Int
    public let pass1Sheets: Int
    public let pass2Sheets: Int
    public let hasTrailingBlank: Bool
    public let pass1OutputOrder: String
    public let pass2OutputOrder: String
}

public enum PDFDuplexPlanner {
    /// Creates a blank PDFPage matching the exact mediaBox of a reference page.
    public static func makeBlankPage(matching referencePage: PDFPage?) -> PDFPage {
        let box = referencePage?.bounds(for: .mediaBox) ?? CGRect(x: 0, y: 0, width: 595.2, height: 841.8)
        var mediaBox = CGRect(origin: .zero, size: box.size)
        let data = NSMutableData()
        guard let consumer = CGDataConsumer(data: data as CFMutableData),
              let ctx = CGContext(consumer: consumer, mediaBox: &mediaBox, nil)
        else {
            let page = PDFPage()
            page.setBounds(mediaBox, for: .mediaBox)
            return page
        }
        ctx.beginPDFPage(nil)
        ctx.endPDFPage()
        ctx.closePDF()

        if let blankDoc = PDFDocument(data: data as Data), let page = blankDoc.page(at: 0) {
            return page
        }
        let fallback = PDFPage()
        fallback.setBounds(mediaBox, for: .mediaBox)
        return fallback
    }

    private static func copyPage(_ page: PDFPage, add180Rotation: Bool) -> PDFPage {
        let copied = (page.copy() as? PDFPage) ?? page
        if add180Rotation {
            copied.rotation = (copied.rotation + 180) % 360
        }
        return copied
    }

    /// Splits a single-copy source PDF into Pass 1 (front sheets) and Pass 2 (back sheets).
    ///
    /// - RearFaceUp (e.g. Epson L3150):
    ///   Both passes use `OutputOrder=Normal` (1,3,5,7 then 2,4,6,Blank) so Sheet 1 lands at the
    ///   bottom of the face-up output tray and Sheet N lands on top; flipping the finished stack
    ///   over to read face-up puts Sheet 1 (1/2) on top in natural reading order.
    ///   User takes the stack and flips it end-over-end along the SHORT edge (沿短边直接翻转),
    ///   placing the blank side facing forward/up into the rear paper tray:
    ///   Long-edge binding (`DuplexNoTumble`): 180 deg rotation on Pass 2.
    ///   Short-edge binding (`DuplexTumble`): 0 deg rotation on Pass 2.
    ///
    /// - FrontFaceDown (cassette laser printer):
    ///   Both passes use `OutputOrder=Normal`.
    ///   Long-edge binding: 0 deg rotation; Short-edge binding: 180 deg rotation.
    public static func buildSplitPlan(
        source: PDFDocument,
        duplexMode: DuplexMode,
        flipMode: FlipMode,
        copies: Int,
        collate: Bool
    ) -> DuplexSplitPlan? {
        let pageCount = source.pageCount
        guard pageCount >= 2, duplexMode != .off else { return nil }

        let safeCopies = max(1, copies)
        let rotatePass2: Bool
        switch flipMode {
        case .rearFaceUp:
            rotatePass2 = (duplexMode == .longEdge)
        case .frontFaceDown:
            rotatePass2 = (duplexMode == .shortEdge)
        }
        let isOdd = (pageCount % 2 == 1)

        // Build per-sheet front/back pairs for one copy
        var frontPages: [PDFPage] = []
        var backPages: [PDFPage] = []

        var idx = 0
        while idx < pageCount {
            guard let front = source.page(at: idx) else { break }
            frontPages.append(front)
            if idx + 1 < pageCount, let back = source.page(at: idx + 1) {
                backPages.append(back)
            } else {
                backPages.append(makeBlankPage(matching: front))
            }
            idx += 2
        }

        let pass1Doc = PDFDocument()
        let pass2Doc = PDFDocument()

        if collate {
            for _ in 0..<safeCopies {
                for p in frontPages {
                    pass1Doc.insert(copyPage(p, add180Rotation: false), at: pass1Doc.pageCount)
                }
                for p in backPages {
                    pass2Doc.insert(copyPage(p, add180Rotation: rotatePass2), at: pass2Doc.pageCount)
                }
            }
        } else {
            for i in 0..<frontPages.count {
                for _ in 0..<safeCopies {
                    pass1Doc.insert(copyPage(frontPages[i], add180Rotation: false), at: pass1Doc.pageCount)
                    pass2Doc.insert(copyPage(backPages[i], add180Rotation: rotatePass2), at: pass2Doc.pageCount)
                }
            }
        }

        let outputOrder = "Normal"

        return DuplexSplitPlan(
            pass1Document: pass1Doc,
            pass2Document: pass2Doc,
            totalSourcePages: pageCount,
            pass1Sheets: pass1Doc.pageCount,
            pass2Sheets: pass2Doc.pageCount,
            hasTrailingBlank: isOdd,
            pass1OutputOrder: outputOrder,
            pass2OutputOrder: outputOrder
        )
    }
}
