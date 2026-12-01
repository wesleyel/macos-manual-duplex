import Cocoa
import Foundation

private final class PaperFlipDiagramView: NSView {
    private let flipMode: FlipMode

    init(flipMode: FlipMode) {
        self.flipMode = flipMode
        super.init(frame: .zero)
        wantsLayer = true
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        guard let ctx = NSGraphicsContext.current?.cgContext else { return }

        let bounds = self.bounds
        let cardGap: CGFloat = 12
        let cardWidth = (bounds.width - cardGap * 2) / 3.0
        let cardHeight = bounds.height

        let steps: [(title: String, subtitle: String)] = flipMode == .rearFaceUp
            ? [
                ("1. 取出纸叠", "第 1 页在最上方\n文字朝上"),
                ("2. 左右翻面", "像翻书一样左右翻转\n切勿上下掉头"),
                ("3. 放回进纸槽", "空白面朝向自己\n直立放入后槽"),
            ]
            : [
                ("1. 取出纸叠", "从出纸口取出\n保持整齐"),
                ("2. 翻面整理", "使空白面朝向打印面\n切勿上下掉头"),
                ("3. 放回纸盒", "推入底部纸盒\n对齐纸张导轨"),
            ]

        for idx in 0..<3 {
            let x = CGFloat(idx) * (cardWidth + cardGap)
            let cardRect = CGRect(x: x, y: 0, width: cardWidth, height: cardHeight)

            // Card background
            let path = NSBezierPath(roundedRect: cardRect, xRadius: 10, yRadius: 10)
            NSColor.controlBackgroundColor.setFill()
            path.fill()
            NSColor.separatorColor.setStroke()
            path.lineWidth = 1
            path.stroke()

            // Illustration zone (top half of card)
            let illuRect = CGRect(x: x + 10, y: cardHeight - 108, width: cardWidth - 20, height: 96)
            drawIllustration(step: idx, in: illuRect, ctx: ctx)

            // Title & subtitle
            let titleAttr: [NSAttributedString.Key: Any] = [
                .font: NSFont.systemFont(ofSize: 13, weight: .semibold),
                .foregroundColor: NSColor.labelColor,
            ]
            let subAttr: [NSAttributedString.Key: Any] = [
                .font: NSFont.systemFont(ofSize: 11.5, weight: .regular),
                .foregroundColor: NSColor.secondaryLabelColor,
            ]

            let titleStr = NSAttributedString(string: steps[idx].title, attributes: titleAttr)
            titleStr.draw(in: CGRect(x: x + 10, y: 38, width: cardWidth - 20, height: 20))

            let para = NSMutableParagraphStyle()
            para.lineSpacing = 2
            var subWithPara = subAttr
            subWithPara[.paragraphStyle] = para
            let subStr = NSAttributedString(string: steps[idx].subtitle, attributes: subWithPara)
            subStr.draw(in: CGRect(x: x + 10, y: 8, width: cardWidth - 20, height: 30))
        }
    }

    private func drawIllustration(step: Int, in rect: CGRect, ctx: CGContext) {
        ctx.saveGState()
        defer { ctx.restoreGState() }

        let paperFill = NSColor.white.cgColor
        let paperStroke = NSColor.systemGray.cgColor
        let accentBlue = NSColor.systemBlue.cgColor
        let accentOrange = NSColor.systemOrange.cgColor

        switch step {
        case 0:
            // Stack on output tray, Page 1 face up with top indicator
            let sheetW: CGFloat = 62
            let sheetH: CGFloat = 76
            let baseX = rect.midX - sheetW / 2
            let baseY = rect.midY - sheetH / 2

            for offset in stride(from: 6.0, through: 0.0, by: -3.0) {
                let r = CGRect(x: baseX + offset, y: baseY - offset / 2, width: sheetW, height: sheetH)
                ctx.setFillColor(paperFill)
                ctx.setStrokeColor(paperStroke)
                ctx.setLineWidth(1.2)
                ctx.fill(r)
                ctx.stroke(r)
            }
            // Printed lines & header bar on top sheet
            let topRect = CGRect(x: baseX, y: baseY, width: sheetW, height: sheetH)
            ctx.setFillColor(accentBlue)
            ctx.fill(CGRect(x: topRect.minX + 8, y: topRect.maxY - 14, width: sheetW - 16, height: 4))
            ctx.setFillColor(NSColor.systemGray.withAlphaComponent(0.45).cgColor)
            for row in 0..<4 {
                let ly = topRect.maxY - 26 - CGFloat(row) * 10
                ctx.fill(CGRect(x: topRect.minX + 8, y: ly, width: sheetW - 22, height: 2.5))
            }
            let badgeAttr: [NSAttributedString.Key: Any] = [
                .font: NSFont.systemFont(ofSize: 9, weight: .bold),
                .foregroundColor: NSColor.systemBlue,
            ]
            NSAttributedString(string: "TOP", attributes: badgeAttr)
                .draw(at: NSPoint(x: topRect.minX + 8, y: topRect.maxY - 12))

        case 1:
            // Left-to-right flip arrow over sheet
            let sheetW: CGFloat = 58
            let sheetH: CGFloat = 74
            let r = CGRect(x: rect.midX - sheetW / 2, y: rect.midY - sheetH / 2, width: sheetW, height: sheetH)
            ctx.setFillColor(paperFill)
            ctx.setStrokeColor(paperStroke)
            ctx.setLineWidth(1.2)
            ctx.fill(r)
            ctx.stroke(r)

            // Back side pattern (blank / faint back lines)
            ctx.setStrokeColor(NSColor.systemGray.withAlphaComponent(0.25).cgColor)
            ctx.setLineDash(phase: 0, lengths: [3, 3])
            ctx.stroke(r.insetBy(dx: 8, dy: 12))
            ctx.setLineDash(phase: 0, lengths: [])

            // Curved horizontal flip arrow
            let arrowY = rect.midY
            let arcPath = CGMutablePath()
            arcPath.move(to: CGPoint(x: rect.midX - 38, y: arrowY - 6))
            arcPath.addQuadCurve(
                to: CGPoint(x: rect.midX + 38, y: arrowY - 6),
                control: CGPoint(x: rect.midX, y: arrowY + 26)
            )
            ctx.addPath(arcPath)
            ctx.setStrokeColor(accentOrange)
            ctx.setLineWidth(2.6)
            ctx.strokePath()

            // Arrowhead on right
            let tip = CGPoint(x: rect.midX + 40, y: arrowY - 7)
            ctx.move(to: tip)
            ctx.addLine(to: CGPoint(x: tip.x - 9, y: tip.y + 4))
            ctx.move(to: tip)
            ctx.addLine(to: CGPoint(x: tip.x - 4, y: tip.y + 9))
            ctx.strokePath()

            let flipAttr: [NSAttributedString.Key: Any] = [
                .font: NSFont.systemFont(ofSize: 9.5, weight: .bold),
                .foregroundColor: NSColor.systemOrange,
            ]
            NSAttributedString(string: "左右翻面", attributes: flipAttr)
                .draw(at: NSPoint(x: rect.midX - 20, y: rect.minY + 4))

        default:
            // Rear tray insertion: printer slot base + vertical paper going down
            let trayRect = CGRect(x: rect.midX - 42, y: rect.minY + 6, width: 84, height: 22)
            ctx.setFillColor(NSColor.darkGray.withAlphaComponent(0.25).cgColor)
            ctx.fill(trayRect)
            ctx.setStrokeColor(NSColor.systemGray.cgColor)
            ctx.setLineWidth(1.2)
            ctx.stroke(trayRect)

            let sheetW: CGFloat = 52
            let sheetH: CGFloat = 66
            let sheetRect = CGRect(x: rect.midX - sheetW / 2, y: trayRect.minY + 12, width: sheetW, height: sheetH)
            ctx.setFillColor(paperFill)
            ctx.setStrokeColor(accentBlue)
            ctx.setLineWidth(1.5)
            ctx.fill(sheetRect)
            ctx.stroke(sheetRect)

            // Downward insertion arrow
            ctx.setStrokeColor(accentBlue)
            ctx.setLineWidth(2.4)
            let ax = rect.midX
            ctx.move(to: CGPoint(x: ax, y: sheetRect.maxY - 12))
            ctx.addLine(to: CGPoint(x: ax, y: sheetRect.minY + 14))
            ctx.move(to: CGPoint(x: ax, y: sheetRect.minY + 12))
            ctx.addLine(to: CGPoint(x: ax - 6, y: sheetRect.minY + 20))
            ctx.move(to: CGPoint(x: ax, y: sheetRect.minY + 12))
            ctx.addLine(to: CGPoint(x: ax + 6, y: sheetRect.minY + 20))
            ctx.strokePath()

            let labelAttr: [NSAttributedString.Key: Any] = [
                .font: NSFont.systemFont(ofSize: 9, weight: .semibold),
                .foregroundColor: NSColor.systemBlue,
            ]
            NSAttributedString(string: "空白面朝前", attributes: labelAttr)
                .draw(at: NSPoint(x: sheetRect.minX + 4, y: sheetRect.maxY - 14))
        }
    }
}

private final class PromptWindowController: NSWindowController, NSWindowDelegate {
    private let completion: (PromptResponse.Action) -> Void
    private var completed = false

    init(request: PromptRequest, completion: @escaping (PromptResponse.Action) -> Void) {
        self.completion = completion

        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 560, height: 420),
            styleMask: [.titled, .closable],
            backing: .buffered,
            defer: false
        )
        window.title = "手动双面打印向导"
        window.level = .floating
        window.isReleasedWhenClosed = false
        window.center()

        super.init(window: window)
        window.delegate = self
        setupUI(request: request)
    }

    func windowWillClose(_ notification: Notification) {
        finish(with: .cancel)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    private func setupUI(request: PromptRequest) {
        guard let contentView = window?.contentView else { return }

        let root = NSStackView()
        root.orientation = .vertical
        root.alignment = .leading
        root.spacing = 14
        root.translatesAutoresizingMaskIntoConstraints = false
        contentView.addSubview(root)

        NSLayoutConstraint.activate([
            root.topAnchor.constraint(equalTo: contentView.topAnchor, constant: 20),
            root.leadingAnchor.constraint(equalTo: contentView.leadingAnchor, constant: 22),
            root.trailingAnchor.constraint(equalTo: contentView.trailingAnchor, constant: -22),
            root.bottomAnchor.constraint(equalTo: contentView.bottomAnchor, constant: -18),
        ])

        // Header row: icon + title/subtitle
        let headerRow = NSStackView()
        headerRow.orientation = .horizontal
        headerRow.alignment = .centerY
        headerRow.spacing = 14

        let iconView = NSImageView()
        iconView.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            iconView.widthAnchor.constraint(equalToConstant: 48),
            iconView.heightAnchor.constraint(equalToConstant: 48),
        ])
        let epsonIconPath = "/Library/Printers/EPSON/InkjetPrinter2/PrinterIcon/Printer_C344.pib/Contents/Resources/Printer_C344.icns"
        if let epsonIcon = NSImage(contentsOfFile: epsonIconPath) {
            iconView.image = epsonIcon
        } else {
            iconView.image = NSImage(systemSymbolName: "printer.filled.and.paper.fill", accessibilityDescription: nil)
        }

        let titleCol = NSStackView()
        titleCol.orientation = .vertical
        titleCol.alignment = .leading
        titleCol.spacing = 4

        let titleLabel = NSTextField(labelWithString: "正面已打印完成，请翻面后继续打印背面")
        titleLabel.font = NSFont.systemFont(ofSize: 16, weight: .bold)

        let bindingText = request.duplexMode == .shortEdge ? "短边装订 (上下翻页)" : "长边装订 (标准书本翻页)"
        let blankNote = request.hasTrailingBlank ? " · 奇数页末尾将自动留空背面" : ""
        let copiesNote = request.copies > 1 ? " · 共 \(request.copies) 份" : ""
        let metaText = "文档：\(request.jobTitle)\n打印机：\(request.targetPrinter) · \(bindingText)\n总页数：\(request.totalSourcePages) 页（正面 \(request.pass1Sheets) 张\(copiesNote)\(blankNote)）"

        let metaLabel = NSTextField(wrappingLabelWithString: metaText)
        metaLabel.font = NSFont.systemFont(ofSize: 12)
        metaLabel.textColor = .secondaryLabelColor

        titleCol.addArrangedSubview(titleLabel)
        titleCol.addArrangedSubview(metaLabel)
        headerRow.addArrangedSubview(iconView)
        headerRow.addArrangedSubview(titleCol)
        root.addArrangedSubview(headerRow)

        // Diagram
        let diagram = PaperFlipDiagramView(flipMode: request.flipMode)
        diagram.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            diagram.widthAnchor.constraint(equalToConstant: 516),
            diagram.heightAnchor.constraint(equalToConstant: 164),
        ])
        root.addArrangedSubview(diagram)

        // Tip label
        let tipText = request.flipMode == .rearFaceUp
            ? "提示：长边与短边装订所需的页面旋转已由驱动自动处理，每次只需按上图“左右翻面”放回纸叠，切勿上下掉头。"
            : "提示：长边与短边装订所需的页面旋转已由驱动自动处理，请按上图方式将纸叠放回纸盒。"
        let tipLabel = NSTextField(wrappingLabelWithString: tipText)
        tipLabel.font = NSFont.systemFont(ofSize: 11.5)
        tipLabel.textColor = .secondaryLabelColor
        tipLabel.translatesAutoresizingMaskIntoConstraints = false
        tipLabel.widthAnchor.constraint(equalToConstant: 516).isActive = true
        root.addArrangedSubview(tipLabel)

        // Button row
        let buttonRow = NSStackView()
        buttonRow.orientation = .horizontal
        buttonRow.alignment = .centerY
        buttonRow.spacing = 10
        buttonRow.translatesAutoresizingMaskIntoConstraints = false

        let spacer = NSView()
        spacer.setContentHuggingPriority(.defaultLow, for: .horizontal)

        let cancelBtn = NSButton(title: "取消背面打印", target: self, action: #selector(onCancel))
        cancelBtn.keyEquivalent = "\u{1b}" // Esc

        let continueBtn = NSButton(title: "继续打印背面", target: self, action: #selector(onContinue))
        continueBtn.bezelStyle = .rounded
        continueBtn.keyEquivalent = "\r" // Return
        if #available(macOS 11.0, *) {
            continueBtn.hasDestructiveAction = false
        }

        buttonRow.addArrangedSubview(spacer)
        buttonRow.addArrangedSubview(cancelBtn)
        buttonRow.addArrangedSubview(continueBtn)
        root.addArrangedSubview(buttonRow)
        buttonRow.widthAnchor.constraint(equalTo: root.widthAnchor).isActive = true
    }

    @objc private func onContinue() {
        finish(with: .continue)
    }

    @objc private func onCancel() {
        finish(with: .cancel)
    }

    private func finish(with action: PromptResponse.Action) {
        guard !completed else { return }
        completed = true
        window?.orderOut(nil)
        window?.close()
        completion(action)
    }
}

private final class PromptAppDelegate: NSObject, NSApplicationDelegate {
    private let demoMode: Bool
    private var lockFd: Int32 = -1
    private var activeController: PromptWindowController?
    private var handledTokens: Set<String> = []

    init(demoMode: Bool) {
        self.demoMode = demoMode
        super.init()
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        if demoMode {
            let sample = PromptRequest(
                token: "demo",
                jobId: "0",
                jobTitle: "示例双面文档.pdf",
                targetPrinter: "EPSON_L3150_Series",
                duplexMode: .longEdge,
                flipMode: .rearFaceUp,
                totalSourcePages: 5,
                pass1Sheets: 3,
                pass2Sheets: 3,
                hasTrailingBlank: true,
                copies: 1
            )
            showPrompt(for: sample) { _ in
                NSApp.terminate(nil)
            }
            return
        }

        guard acquireSingleInstanceLock() else {
            NSApp.terminate(nil)
            return
        }

        processNextPendingRequest()
    }

    private func acquireSingleInstanceLock() -> Bool {
        let lockPath = "/tmp/manualduplex-prompt-\(getuid()).lock"
        let fd = open(lockPath, O_CREAT | O_RDWR, 0o600)
        guard fd >= 0 else { return true }
        if flock(fd, LOCK_EX | LOCK_NB) != 0 {
            close(fd)
            return false
        }
        lockFd = fd
        return true
    }

    private func nextPendingRequest() -> (path: String, request: PromptRequest)? {
        let fm = FileManager.default
        guard let entries = try? fm.contentsOfDirectory(atPath: DuplexPaths.pendingDir) else {
            return nil
        }
        let jsonFiles = entries
            .filter { $0.hasSuffix(".json") && !$0.hasPrefix(".") }
            .map { DuplexPaths.pendingDir + "/" + $0 }

        var loaded: [(String, PromptRequest)] = []
        for path in jsonFiles {
            if let data = try? Data(contentsOf: URL(fileURLWithPath: path)),
               let req = try? JSONDecoder().decode(PromptRequest.self, from: data)
            {
                let responsePath = DuplexPaths.responsesDir + "/\(req.token).json"
                if handledTokens.contains(req.token) || fm.fileExists(atPath: responsePath) {
                    continue
                }
                loaded.append((path, req))
            }
        }
        loaded.sort { $0.1.createdAt < $1.1.createdAt }
        return loaded.first
    }

    private func processNextPendingRequest() {
        guard let item = nextPendingRequest() else {
            activeController = nil
            NSApp.terminate(nil)
            return
        }

        handledTokens.insert(item.request.token)
        NSSound(named: "Glass")?.play()
        showPrompt(for: item.request) { [weak self] action in
            self?.writeResponse(token: item.request.token, action: action)
            try? FileManager.default.removeItem(atPath: item.path)
            self?.activeController = nil
            DispatchQueue.main.async {
                self?.processNextPendingRequest()
            }
        }
    }

    private func showPrompt(for request: PromptRequest, completion: @escaping (PromptResponse.Action) -> Void) {
        let controller = PromptWindowController(request: request, completion: completion)
        activeController = controller
        NSApp.activate(ignoringOtherApps: true)
        controller.showWindow(nil)
        controller.window?.makeKeyAndOrderFront(nil)
    }

    private func writeResponse(token: String, action: PromptResponse.Action) {
        let fm = FileManager.default
        try? fm.createDirectory(atPath: DuplexPaths.responsesDir, withIntermediateDirectories: true)
        let resp = PromptResponse(token: token, action: action)
        guard let data = try? JSONEncoder().encode(resp) else { return }

        let tmpPath = DuplexPaths.responsesDir + "/.\(token).tmp"
        let dstPath = DuplexPaths.responsesDir + "/\(token).json"
        do {
            try data.write(to: URL(fileURLWithPath: tmpPath))
            try fm.setAttributes([.posixPermissions: 0o644], ofItemAtPath: tmpPath)
            if fm.fileExists(atPath: dstPath) {
                try fm.removeItem(atPath: dstPath)
            }
            try fm.moveItem(atPath: tmpPath, toPath: dstPath)
        } catch {
            // Best-effort write
        }
    }
}

private let isDemo = CommandLine.arguments.contains("--demo")
private let app = NSApplication.shared
app.setActivationPolicy(.accessory)
private let delegate = PromptAppDelegate(demoMode: isDemo)
app.delegate = delegate
app.run()
