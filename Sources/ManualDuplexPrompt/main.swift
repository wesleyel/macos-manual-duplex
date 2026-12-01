import Cocoa
import Foundation

private final class PaperFlipDiagramView: NSView {
    private let flipMode: FlipMode
    private var animTimer: Timer?
    private var startTime: TimeInterval = Date.timeIntervalSinceReferenceDate
    private let cycleDuration: TimeInterval = 4.8

    init(flipMode: FlipMode) {
        self.flipMode = flipMode
        super.init(frame: .zero)
        wantsLayer = true
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    deinit {
        stopAnimation()
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if window != nil {
            startAnimation()
        } else {
            stopAnimation()
        }
    }

    private func startAnimation() {
        guard animTimer == nil else { return }
        startTime = Date.timeIntervalSinceReferenceDate
        let timer = Timer(timeInterval: 1.0 / 60.0, repeats: true) { [weak self] _ in
            self?.needsDisplay = true
        }
        RunLoop.main.add(timer, forMode: .common)
        animTimer = timer
    }

    private func stopAnimation() {
        animTimer?.invalidate()
        animTimer = nil
    }

    private func smoothstep(_ x: CGFloat) -> CGFloat {
        let t = max(0, min(1, x))
        return t * t * (3 - 2 * t)
    }

    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        guard let ctx = NSGraphicsContext.current?.cgContext else { return }

        let elapsed = (Date.timeIntervalSinceReferenceDate - startTime)
            .truncatingRemainder(dividingBy: cycleDuration)
        let phase = CGFloat(elapsed / cycleDuration) // 0.0 ..< 1.0

        // Active step index: 0 (0.00-0.25), 1 (0.25-0.62), 2 (0.62-1.00)
        let activeStep: Int
        if phase < 0.25 {
            activeStep = 0
        } else if phase < 0.62 {
            activeStep = 1
        } else {
            activeStep = 2
        }

        let bounds = self.bounds
        let stageWidth: CGFloat = 314
        let gap: CGFloat = 12
        let stageRect = CGRect(x: 0, y: 0, width: stageWidth, height: bounds.height)
        let listRect = CGRect(x: stageWidth + gap, y: 0, width: bounds.width - stageWidth - gap, height: bounds.height)

        drawAnimatedStage(in: stageRect, phase: phase, activeStep: activeStep, ctx: ctx)
        drawStepList(in: listRect, activeStep: activeStep)
    }

    private func drawAnimatedStage(in rect: CGRect, phase: CGFloat, activeStep: Int, ctx: CGContext) {
        let bg = NSBezierPath(roundedRect: rect, xRadius: 10, yRadius: 10)
        NSColor.controlBackgroundColor.setFill()
        bg.fill()
        NSColor.separatorColor.setStroke()
        bg.lineWidth = 1
        bg.stroke()

        // Base tray / feed slot at the bottom of the stage
        let trayW: CGFloat = 136
        let trayH: CGFloat = 24
        let trayRect = CGRect(x: rect.midX - trayW / 2, y: rect.minY + 18, width: trayW, height: trayH)
        let trayLabel: String
        if activeStep <= 1 {
            trayLabel = "出纸托盘"
        } else {
            trayLabel = flipMode == .rearFaceUp ? "尾部纸盒（空白面朝前）" : "底部纸盒"
        }

        ctx.saveGState()
        let trayPath = CGPath(roundedRect: trayRect, cornerWidth: 6, cornerHeight: 6, transform: nil)
        ctx.addPath(trayPath)
        ctx.setFillColor(
            (activeStep == 2 ? NSColor.systemBlue.withAlphaComponent(0.14) : NSColor.systemGray.withAlphaComponent(0.16)).cgColor
        )
        ctx.fillPath()
        ctx.addPath(trayPath)
        ctx.setStrokeColor(
            (activeStep == 2 ? NSColor.systemBlue.withAlphaComponent(0.6) : NSColor.systemGray.withAlphaComponent(0.5)).cgColor
        )
        ctx.setLineWidth(1.2)
        ctx.strokePath()
        ctx.restoreGState()

        let trayAttr: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: 10.5, weight: .medium),
            .foregroundColor: activeStep == 2 ? NSColor.systemBlue : NSColor.secondaryLabelColor,
        ]
        let trayStr = NSAttributedString(string: trayLabel, attributes: trayAttr)
        let traySize = trayStr.size()
        trayStr.draw(at: NSPoint(x: trayRect.midX - traySize.width / 2, y: trayRect.midY - traySize.height / 2))

        // Compute animated paper geometry
        let sheetW: CGFloat = 86
        let sheetH: CGFloat = 108
        let restingLowY = trayRect.maxY + 8
        let elevatedCenterY = rect.midY + 14

        var centerY: CGFloat
        var flipAngle: CGFloat = 0 // 0 = printed front visible, pi = blank back visible
        var alpha: CGFloat = 1.0

        if phase < 0.25 {
            // Phase 1: Lift stack off output tray
            let t = smoothstep(phase / 0.22)
            centerY = restingLowY + sheetH / 2 + t * (elevatedCenterY - (restingLowY + sheetH / 2))
            flipAngle = 0
        } else if phase < 0.62 {
            // Phase 2: 180-deg flip around horizontal short edge
            let t = smoothstep((phase - 0.25) / 0.32)
            centerY = elevatedCenterY
            flipAngle = t * .pi
        } else if phase < 0.88 {
            // Phase 3: Lower flipped stack into rear tray slot
            let t = smoothstep((phase - 0.62) / 0.24)
            let targetY = trayRect.minY + 14 + sheetH / 2
            centerY = elevatedCenterY + t * (targetY - elevatedCenterY)
            flipAngle = .pi
        } else {
            // Phase 4: Hold seated, then gentle fade before loop reset
            let targetY = trayRect.minY + 14 + sheetH / 2
            centerY = targetY
            flipAngle = .pi
            if phase > 0.94 {
                alpha = 1.0 - smoothstep((phase - 0.94) / 0.06)
            }
        }

        // Draw short-edge flip axis + curved arrow during Phase 2
        if phase >= 0.25 && phase < 0.62 {
            ctx.saveGState()
            let axisY = centerY
            ctx.setStrokeColor(NSColor.systemOrange.withAlphaComponent(0.7).cgColor)
            ctx.setLineWidth(1.4)
            ctx.setLineDash(phase: 0, lengths: [4, 4])
            ctx.move(to: CGPoint(x: rect.midX - sheetW / 2 - 18, y: axisY))
            ctx.addLine(to: CGPoint(x: rect.midX + sheetW / 2 + 18, y: axisY))
            ctx.strokePath()
            ctx.setLineDash(phase: 0, lengths: [])

            // Vertical curved flip arrow on right side of paper showing end-over-end rotation
            let ax = rect.midX + sheetW / 2 + 24
            let arc = CGMutablePath()
            arc.move(to: CGPoint(x: ax, y: axisY + 34))
            arc.addQuadCurve(
                to: CGPoint(x: ax, y: axisY - 34),
                control: CGPoint(x: ax + 24, y: axisY)
            )
            ctx.addPath(arc)
            ctx.setStrokeColor(NSColor.systemOrange.cgColor)
            ctx.setLineWidth(2.4)
            ctx.strokePath()

            // Arrowhead pointing down at bottom of arc
            let tip = CGPoint(x: ax, y: axisY - 34)
            ctx.move(to: tip)
            ctx.addLine(to: CGPoint(x: tip.x - 4, y: tip.y + 8))
            ctx.move(to: tip)
            ctx.addLine(to: CGPoint(x: tip.x + 6, y: tip.y + 5))
            ctx.strokePath()

            let axisAttr: [NSAttributedString.Key: Any] = [
                .font: NSFont.systemFont(ofSize: 10, weight: .bold),
                .foregroundColor: NSColor.systemOrange,
            ]
            NSAttributedString(string: "沿短边翻转", attributes: axisAttr)
                .draw(at: NSPoint(x: rect.minX + 12, y: axisY - 6))
            ctx.restoreGState()
        }

        // Draw downward insertion arrow during Phase 3
        if phase >= 0.62 && phase < 0.90 {
            ctx.saveGState()
            let ax = rect.midX + sheetW / 2 + 22
            ctx.setStrokeColor(NSColor.systemBlue.withAlphaComponent(alpha).cgColor)
            ctx.setLineWidth(2.4)
            ctx.move(to: CGPoint(x: ax, y: centerY + 26))
            ctx.addLine(to: CGPoint(x: ax, y: centerY - 26))
            ctx.move(to: CGPoint(x: ax, y: centerY - 28))
            ctx.addLine(to: CGPoint(x: ax - 6, y: centerY - 19))
            ctx.move(to: CGPoint(x: ax, y: centerY - 28))
            ctx.addLine(to: CGPoint(x: ax + 6, y: centerY - 19))
            ctx.strokePath()
            ctx.restoreGState()
        }

        // Draw the 3D-foreshortened paper stack
        draw3DPaperStack(
            ctx: ctx,
            centerX: rect.midX,
            centerY: centerY,
            width: sheetW,
            height: sheetH,
            flipAngle: flipAngle,
            alpha: alpha
        )

        // Stage caption at top-left
        let phaseTitle: String
        switch activeStep {
        case 0:
            phaseTitle = "1. 从出纸口整叠取出"
        case 1:
            phaseTitle = "2. 沿短边直接上下翻转 180°"
        default:
            phaseTitle = flipMode == .rearFaceUp ? "3. 空白面朝自己放入尾部纸盒" : "3. 空白面朝向打印面放入纸盒"
        }
        let captionAttr: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: 11.5, weight: .semibold),
            .foregroundColor: NSColor.labelColor,
        ]
        NSAttributedString(string: phaseTitle, attributes: captionAttr)
            .draw(at: NSPoint(x: rect.minX + 12, y: rect.maxY - 24))
    }

    private func draw3DPaperStack(
        ctx: CGContext,
        centerX: CGFloat,
        centerY: CGFloat,
        width: CGFloat,
        height: CGFloat,
        flipAngle: CGFloat,
        alpha: CGFloat
    ) {
        ctx.saveGState()
        defer { ctx.restoreGState() }
        ctx.setAlpha(alpha)

        let cosA = cos(flipAngle)
        let sinA = sin(flipAngle)
        let isBackVisible = cosA < 0
        // Prevent razor-thin zero height right at 90 deg
        let absScaleY = max(0.05, abs(cosA))
        let halfH = (height * absScaleY) / 2.0
        let halfW = width / 2.0
        // Subtle trapezoid perspective: edge swinging toward viewer looks wider
        let persp = 10.0 * sinA

        // Top and bottom corners of the projected quad
        let topHalfW = halfW + (cosA >= 0 ? persp : -persp * 0.45)
        let botHalfW = halfW + (cosA >= 0 ? -persp * 0.45 : persp)

        let tl = CGPoint(x: centerX - topHalfW, y: centerY + halfH)
        let tr = CGPoint(x: centerX + topHalfW, y: centerY + halfH)
        let br = CGPoint(x: centerX + botHalfW, y: centerY - halfH)
        let bl = CGPoint(x: centerX - botHalfW, y: centerY - halfH)

        // Stack depth edge behind the top sheet
        let stackOffset: CGFloat = 4.0
        let backQuad = CGMutablePath()
        backQuad.move(to: CGPoint(x: tl.x + stackOffset, y: tl.y - stackOffset))
        backQuad.addLine(to: CGPoint(x: tr.x + stackOffset, y: tr.y - stackOffset))
        backQuad.addLine(to: CGPoint(x: br.x + stackOffset, y: br.y - stackOffset))
        backQuad.addLine(to: CGPoint(x: bl.x + stackOffset, y: bl.y - stackOffset))
        backQuad.closeSubpath()
        ctx.addPath(backQuad)
        ctx.setFillColor(NSColor.systemGray.withAlphaComponent(0.22).cgColor)
        ctx.fillPath()
        ctx.addPath(backQuad)
        ctx.setStrokeColor(NSColor.systemGray.withAlphaComponent(0.6).cgColor)
        ctx.setLineWidth(1.0)
        ctx.strokePath()

        // Main visible sheet quad
        let quad = CGMutablePath()
        quad.move(to: tl)
        quad.addLine(to: tr)
        quad.addLine(to: br)
        quad.addLine(to: bl)
        quad.closeSubpath()

        ctx.addPath(quad)
        ctx.setFillColor(NSColor.white.cgColor)
        ctx.fillPath()
        ctx.addPath(quad)
        ctx.setStrokeColor((isBackVisible ? NSColor.systemBlue : NSColor.systemGray).cgColor)
        ctx.setLineWidth(isBackVisible ? 1.8 : 1.3)
        ctx.strokePath()

        // Clip interior content to quad so text/lines foreshorten cleanly
        ctx.addPath(quad)
        ctx.clip()

        if !isBackVisible {
            // Printed Front Side: header bar + text lines
            let headerY = centerY + halfH * 0.65
            let headerH = max(2.0, 5.0 * absScaleY)
            ctx.setFillColor(NSColor.systemBlue.cgColor)
            ctx.fill(CGRect(x: centerX - halfW + 10, y: headerY, width: width - 20, height: headerH))

            ctx.setFillColor(NSColor.systemGray.withAlphaComponent(0.45).cgColor)
            for row in 0..<4 {
                let rowFrac = 0.25 - CGFloat(row) * 0.30
                let ly = centerY + halfH * rowFrac
                let lh = max(1.0, 2.5 * absScaleY)
                ctx.fill(CGRect(x: centerX - halfW + 10, y: ly, width: width - 26, height: lh))
            }

            if absScaleY > 0.45 {
                let frontAttr: [NSAttributedString.Key: Any] = [
                    .font: NSFont.systemFont(ofSize: 9.5, weight: .bold),
                    .foregroundColor: NSColor.systemBlue,
                ]
                let s = NSAttributedString(string: "已打印正面", attributes: frontAttr)
                let sz = s.size()
                s.draw(at: NSPoint(x: centerX - sz.width / 2, y: centerY - halfH + 8 * absScaleY))
            }
        } else {
            // Blank Back Side: clean dashed border + "空白面" label
            let insetW = max(10, (width - 18) * 0.9)
            let insetH = max(4, (halfH * 2) - 16 * absScaleY)
            ctx.setStrokeColor(NSColor.systemBlue.withAlphaComponent(0.28).cgColor)
            ctx.setLineDash(phase: 0, lengths: [3, 3])
            ctx.stroke(CGRect(x: centerX - insetW / 2, y: centerY - insetH / 2, width: insetW, height: insetH))
            ctx.setLineDash(phase: 0, lengths: [])

            if absScaleY > 0.45 {
                let blankAttr: [NSAttributedString.Key: Any] = [
                    .font: NSFont.systemFont(ofSize: 10.5, weight: .bold),
                    .foregroundColor: NSColor.systemBlue,
                ]
                let s = NSAttributedString(string: "空白面朝上", attributes: blankAttr)
                let sz = s.size()
                s.draw(at: NSPoint(x: centerX - sz.width / 2, y: centerY - sz.height / 2))
            }
        }
    }

    private func drawStepList(in rect: CGRect, activeStep: Int) {
        let gap: CGFloat = 8
        let cardH = (rect.height - gap * 2) / 3.0

        let steps: [(title: String, subtitle: String)] = flipMode == .rearFaceUp
            ? [
                ("1. 取出纸叠", "直接整叠取出，无需重新整理顺序"),
                ("2. 沿短边翻转", "上下直接翻转 180°，让空白面朝上"),
                ("3. 放回尾部纸盒", "保持空白面朝向自己，直立放入后槽"),
            ]
            : [
                ("1. 取出纸叠", "直接整叠取出，无需调整页序"),
                ("2. 沿短边翻转", "上下直接翻面，让空白面朝向打印面"),
                ("3. 放回纸盒", "平整推入底部纸盒并对齐导轨"),
            ]

        for idx in 0..<3 {
            let y = rect.maxY - CGFloat(idx + 1) * cardH - CGFloat(idx) * gap
            let cardRect = CGRect(x: rect.minX, y: y, width: rect.width, height: cardH)
            let isActive = (idx == activeStep)

            let path = NSBezierPath(roundedRect: cardRect, xRadius: 8, yRadius: 8)
            if isActive {
                NSColor.systemBlue.withAlphaComponent(0.10).setFill()
            } else {
                NSColor.controlBackgroundColor.setFill()
            }
            path.fill()

            if isActive {
                NSColor.systemBlue.setStroke()
                path.lineWidth = 1.6
            } else {
                NSColor.separatorColor.setStroke()
                path.lineWidth = 1.0
            }
            path.stroke()

            let titleAttr: [NSAttributedString.Key: Any] = [
                .font: NSFont.systemFont(ofSize: 12.5, weight: .semibold),
                .foregroundColor: isActive ? NSColor.systemBlue : NSColor.labelColor,
            ]
            let para = NSMutableParagraphStyle()
            para.lineSpacing = 1.5
            let subAttr: [NSAttributedString.Key: Any] = [
                .font: NSFont.systemFont(ofSize: 11, weight: .regular),
                .foregroundColor: NSColor.secondaryLabelColor,
                .paragraphStyle: para,
            ]

            NSAttributedString(string: steps[idx].title, attributes: titleAttr)
                .draw(in: CGRect(x: cardRect.minX + 10, y: cardRect.maxY - 24, width: cardRect.width - 20, height: 18))
            NSAttributedString(string: steps[idx].subtitle, attributes: subAttr)
                .draw(in: CGRect(x: cardRect.minX + 10, y: cardRect.minY + 4, width: cardRect.width - 20, height: 32))
        }
    }
}

private final class PromptWindowController: NSWindowController, NSWindowDelegate {
    private let completion: (PromptResponse.Action) -> Void
    private var completed = false

    init(request: PromptRequest, completion: @escaping (PromptResponse.Action) -> Void) {
        self.completion = completion

        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 560, height: 462),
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

        // Animated diagram
        let diagram = PaperFlipDiagramView(flipMode: request.flipMode)
        diagram.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            diagram.widthAnchor.constraint(equalToConstant: 516),
            diagram.heightAnchor.constraint(equalToConstant: 206),
        ])
        root.addArrangedSubview(diagram)

        // Tip label
        let tipText = request.flipMode == .rearFaceUp
            ? "提示：长边与短边装订所需的页面旋转已由驱动自动处理，每次只需按动画演示“沿短边翻转”，空白面朝自己放回尾部纸盒即可。"
            : "提示：长边与短边装订所需的页面旋转已由驱动自动处理，请按动画演示方式将纸叠放回纸盒。"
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
