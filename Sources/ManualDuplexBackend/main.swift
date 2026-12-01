import Foundation
import PDFKit
import SystemConfiguration

@_silgen_name("notify_post")
func c_notify_post(_ name: UnsafePointer<CChar>) -> UInt32

private func logCups(_ level: String, _ message: String) {
    let line = "\(level): manualduplex: \(message)\n"
    if let data = line.data(using: .utf8) {
        FileHandle.standardError.write(data)
    }
}

private enum BackendError: Error, CustomStringConvertible {
    case usage(String)
    case invalidDeviceURI(String)
    case pdfReadFailed(String)
    case lpFailed(String)

    var description: String {
        switch self {
        case .usage(let msg),
             .invalidDeviceURI(let msg),
             .pdfReadFailed(let msg),
             .lpFailed(let msg):
            return msg
        }
    }
}

private final class CancellationController {
    private let lock = NSLock()
    private var cancelled = false
    private var activeChildJobId: String?
    private var pendingToken: String?

    var isCancelled: Bool {
        lock.lock()
        defer { lock.unlock() }
        return cancelled
    }

    func setActiveChildJob(_ jobId: String?) {
        lock.lock()
        activeChildJobId = jobId
        lock.unlock()
    }

    func setPendingToken(_ token: String?) {
        lock.lock()
        pendingToken = token
        lock.unlock()
    }

    func triggerCancel() {
        lock.lock()
        cancelled = true
        let child = activeChildJobId
        let token = pendingToken
        lock.unlock()

        if let child {
            _ = runCommand("/usr/bin/cancel", arguments: [child])
        }
        if let token {
            let pendingFile = DuplexPaths.pendingDir + "/\(token).json"
            try? FileManager.default.removeItem(atPath: pendingFile)
        }
    }
}

private struct CommandResult {
    let status: Int32
    let stdout: String
    let stderr: String
}

@discardableResult
private func runCommand(_ executable: String, arguments: [String]) -> CommandResult {
    let process = Process()
    process.executableURL = URL(fileURLWithPath: executable)
    process.arguments = arguments
    var env = ProcessInfo.processInfo.environment
    env["LC_ALL"] = "C"
    env["LANG"] = "C"
    process.environment = env

    let outPipe = Pipe()
    let errPipe = Pipe()
    process.standardOutput = outPipe
    process.standardError = errPipe

    do {
        try process.run()
    } catch {
        return CommandResult(status: -1, stdout: "", stderr: error.localizedDescription)
    }

    let outData = outPipe.fileHandleForReading.readDataToEndOfFile()
    let errData = errPipe.fileHandleForReading.readDataToEndOfFile()
    process.waitUntilExit()

    return CommandResult(
        status: process.terminationStatus,
        stdout: String(data: outData, encoding: .utf8) ?? "",
        stderr: String(data: errData, encoding: .utf8) ?? ""
    )
}

private func parseDeviceURI(_ rawURI: String) throws -> (targetQueue: String, flipMode: FlipMode?) {
    guard let comps = URLComponents(string: rawURI),
          let scheme = comps.scheme?.lowercased(),
          scheme == "manualduplex"
    else {
        throw BackendError.invalidDeviceURI("Invalid DEVICE_URI: \(rawURI)")
    }

    let rawHost = comps.host ?? ""
    let rawPath = comps.path.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
    let queueName = (!rawHost.isEmpty ? rawHost : rawPath).removingPercentEncoding ?? ""

    guard !queueName.isEmpty else {
        throw BackendError.invalidDeviceURI("Missing target printer queue name in DEVICE_URI: \(rawURI)")
    }

    var queryFlip: FlipMode?
    if let items = comps.queryItems {
        for item in items where item.name.lowercased() == "feed" {
            if let v = item.value?.lowercased() {
                if v == "rearfaceup" || v == "rear_face_up" {
                    queryFlip = .rearFaceUp
                } else if v == "frontfacedown" || v == "front_face_down" {
                    queryFlip = .frontFaceDown
                }
            }
        }
    }

    return (queueName, queryFlip)
}

private func submitPrintJob(
    targetQueue: String,
    jobUser: String,
    jobTitle: String,
    copies: Int,
    options: [String],
    pdfPath: String
) throws -> String {
    var args: [String] = ["-d", targetQueue]
    if !jobUser.isEmpty {
        args.append(contentsOf: ["-U", jobUser])
    }
    args.append(contentsOf: ["-n", String(max(1, copies))])
    if !jobTitle.isEmpty {
        args.append(contentsOf: ["-t", jobTitle])
    }
    for opt in options {
        args.append(contentsOf: ["-o", opt])
    }
    args.append(pdfPath)

    let res = runCommand("/usr/bin/lp", arguments: args)
    guard res.status == 0 else {
        throw BackendError.lpFailed("lp failed (\(res.status)): \(res.stderr.trimmingCharacters(in: .whitespacesAndNewlines))")
    }

    // Standard lp stdout: "request id is EPSON_L3150_Series-42 (1 file(s))"
    let combined = res.stdout + " " + res.stderr
    if let range = combined.range(of: #"request id is ([^\s]+)"#, options: .regularExpression) {
        let matched = String(combined[range])
        if let jobId = matched.split(separator: " ").last {
            return String(jobId)
        }
    }
    throw BackendError.lpFailed("Could not parse child job ID from lp output: \(combined)")
}

private func isJobPending(_ jobId: String, on queue: String) -> Bool {
    let res = runCommand("/usr/bin/lpstat", arguments: ["-W", "not-completed", "-o", queue])
    if res.status != 0 {
        return false
    }
    for line in res.stdout.split(separator: "\n") {
        let firstToken = line.split(whereSeparator: { $0.isWhitespace }).first
        if firstToken == Substring(jobId) {
            return true
        }
    }
    return false
}

private func waitForJobCompletion(_ jobId: String, on queue: String, cancelCtrl: CancellationController) -> Bool {
    // Brief initial grace period so CUPS registers the job before polling
    Thread.sleep(forTimeInterval: 0.6)
    while !cancelCtrl.isCancelled {
        if !isJobPending(jobId, on: queue) {
            return true
        }
        Thread.sleep(forTimeInterval: 0.8)
    }
    return false
}

private func launchPromptFallbackInConsoleSession() {
    var uid: uid_t = 0
    guard let user = SCDynamicStoreCopyConsoleUser(nil, &uid, nil) as String?,
          user != "loginwindow",
          uid > 0
    else {
        return
    }
    _ = runCommand(
        "/bin/launchctl",
        arguments: ["asuser", String(uid), "/usr/bin/open", "-a", DuplexPaths.appBundlePath]
    )
}

private func waitForUserPrompt(
    request: PromptRequest,
    cancelCtrl: CancellationController
) -> PromptResponse.Action {
    let fm = FileManager.default
    let pendingPath = DuplexPaths.pendingDir + "/\(request.token).json"
    let responsePath = DuplexPaths.responsesDir + "/\(request.token).json"

    try? fm.createDirectory(atPath: DuplexPaths.pendingDir, withIntermediateDirectories: true)
    try? fm.createDirectory(atPath: DuplexPaths.responsesDir, withIntermediateDirectories: true)
    try? fm.setAttributes([.posixPermissions: 0o1777], ofItemAtPath: DuplexPaths.pendingDir)
    try? fm.setAttributes([.posixPermissions: 0o1777], ofItemAtPath: DuplexPaths.responsesDir)

    try? fm.removeItem(atPath: responsePath)

    let encoder = JSONEncoder()
    encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
    guard let data = try? encoder.encode(request) else {
        return .cancel
    }

    let tempPending = DuplexPaths.pendingDir + "/.\(request.token).tmp"
    do {
        try data.write(to: URL(fileURLWithPath: tempPending))
        try fm.setAttributes([.posixPermissions: 0o644], ofItemAtPath: tempPending)
        if fm.fileExists(atPath: pendingPath) {
            try fm.removeItem(atPath: pendingPath)
        }
        try fm.moveItem(atPath: tempPending, toPath: pendingPath)
    } catch {
        logCups("ERROR", "Failed to write prompt request: \(error)")
        return .cancel
    }

    cancelCtrl.setPendingToken(request.token)
    defer {
        cancelCtrl.setPendingToken(nil)
        try? fm.removeItem(atPath: pendingPath)
        try? fm.removeItem(atPath: responsePath)
    }

    DuplexPaths.notifyName.withCString { cStr in
        _ = c_notify_post(cStr)
    }

    var launchedFallback = false
    let start = Date()

    while !cancelCtrl.isCancelled {
        if fm.fileExists(atPath: responsePath),
           let respData = try? Data(contentsOf: URL(fileURLWithPath: responsePath)),
           let resp = try? JSONDecoder().decode(PromptResponse.self, from: respData)
        {
            return resp.action
        }

        // If the LaunchAgent hasn't picked up the pending file within 2.5s, trigger fallback launch
        if !launchedFallback && Date().timeIntervalSince(start) > 2.5 && fm.fileExists(atPath: pendingPath) {
            launchedFallback = true
            launchPromptFallbackInConsoleSession()
        }

        Thread.sleep(forTimeInterval: 0.3)
    }

    return .cancel
}

private func runBackend() -> Int32 {
    let args = CommandLine.arguments
    if args.count == 1 {
        print("direct manualduplex \"Unknown\" \"Manual Duplex Virtual Printer\"")
        return 0
    }

    guard args.count == 6 || args.count == 7 else {
        logCups("ERROR", "Usage: \(args[0]) job-id user title copies options [file]")
        return 1
    }

    let jobId = args[1]
    let jobUser = args[2]
    let jobTitle = args[3]
    let copies = max(1, Int(args[4]) ?? 1)
    let rawOptions = args[5]

    let cancelCtrl = CancellationController()
    signal(SIGTERM, SIG_IGN)
    signal(SIGINT, SIG_IGN)
    let sigTermSource = DispatchSource.makeSignalSource(signal: SIGTERM, queue: .global())
    sigTermSource.setEventHandler {
        cancelCtrl.triggerCancel()
    }
    sigTermSource.resume()
    let sigIntSource = DispatchSource.makeSignalSource(signal: SIGINT, queue: .global())
    sigIntSource.setEventHandler {
        cancelCtrl.triggerCancel()
    }
    sigIntSource.resume()

    do {
        guard let deviceURI = ProcessInfo.processInfo.environment["DEVICE_URI"], !deviceURI.isEmpty else {
            throw BackendError.invalidDeviceURI("DEVICE_URI environment variable is missing")
        }

        let (targetQueue, uriFlip) = try parseDeviceURI(deviceURI)
        let ppdPath = ProcessInfo.processInfo.environment["PPD"]
        let ppdDefaults = CupsOptionParser.readPPDDefaults(at: ppdPath)
        let optionItems = CupsOptionParser.parse(rawOptions)

        let duplexMode = CupsOptionParser.resolveDuplexMode(items: optionItems, ppdDefault: ppdDefaults.duplex)
        let flipMode = CupsOptionParser.resolveFlipMode(items: optionItems, uriQueryFlip: uriFlip, ppdDefault: ppdDefaults.flip)
        let collate = CupsOptionParser.resolveCollate(items: optionItems)

        let workDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("manualduplex-\(jobId)-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: workDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: workDir) }

        let inputPdfURL: URL
        if args.count == 7 {
            inputPdfURL = URL(fileURLWithPath: args[6])
        } else {
            let stdinURL = workDir.appendingPathComponent("input.pdf")
            let stdinData = FileHandle.standardInput.readDataToEndOfFile()
            try stdinData.write(to: stdinURL)
            inputPdfURL = stdinURL
        }

        guard let sourceDoc = PDFDocument(url: inputPdfURL) else {
            throw BackendError.pdfReadFailed("Failed to load PDF document at \(inputPdfURL.path)")
        }

        // Single-sided or single-page jobs pass straight through without prompting
        if duplexMode == .off || sourceDoc.pageCount <= 1 {
            let forwardOpts = CupsOptionParser.forwardableOptions(from: optionItems, forceDisableSkipBlank: false)
            logCups("INFO", "Forwarding single-sided/single-page job (\(sourceDoc.pageCount) page) to \(targetQueue)")
            let childId = try submitPrintJob(
                targetQueue: targetQueue,
                jobUser: jobUser,
                jobTitle: jobTitle,
                copies: copies,
                options: forwardOpts,
                pdfPath: inputPdfURL.path
            )
            cancelCtrl.setActiveChildJob(childId)
            _ = waitForJobCompletion(childId, on: targetQueue, cancelCtrl: cancelCtrl)
            cancelCtrl.setActiveChildJob(nil)
            return cancelCtrl.isCancelled ? 1 : 0
        }

        guard let plan = PDFDuplexPlanner.buildSplitPlan(
            source: sourceDoc,
            duplexMode: duplexMode,
            flipMode: flipMode,
            copies: copies,
            collate: collate
        ) else {
            throw BackendError.pdfReadFailed("Failed to build manual duplex split plan")
        }

        let pass1URL = workDir.appendingPathComponent("pass1_front.pdf")
        let pass2URL = workDir.appendingPathComponent("pass2_back.pdf")

        guard plan.pass1Document.write(to: pass1URL),
              plan.pass2Document.write(to: pass2URL)
        else {
            throw BackendError.pdfReadFailed("Failed to write Pass 1 / Pass 2 PDF files")
        }

        // Pass 1: Print Front Pages
        var pass1Opts = CupsOptionParser.forwardableOptions(from: optionItems, forceDisableSkipBlank: false)
        pass1Opts.append("OutputOrder=\(plan.pass1OutputOrder)")

        logCups("INFO", "Printing front side (\(plan.pass1Sheets) sheets) on \(targetQueue)")
        let pass1JobId = try submitPrintJob(
            targetQueue: targetQueue,
            jobUser: jobUser,
            jobTitle: "\(jobTitle) (正面 1/2)",
            copies: 1,
            options: pass1Opts,
            pdfPath: pass1URL.path
        )
        cancelCtrl.setActiveChildJob(pass1JobId)
        let pass1Done = waitForJobCompletion(pass1JobId, on: targetQueue, cancelCtrl: cancelCtrl)
        cancelCtrl.setActiveChildJob(nil)

        guard pass1Done, !cancelCtrl.isCancelled else {
            logCups("INFO", "Job cancelled during Pass 1")
            return 1
        }

        // Wait for user confirmation to flip paper
        logCups("INFO", "Waiting for user to flip paper and continue Pass 2")
        let token = "\(jobId)-\(Int(Date().timeIntervalSince1970))-\(UUID().uuidString.prefix(6))"
        let promptReq = PromptRequest(
            token: token,
            jobId: jobId,
            jobTitle: jobTitle.isEmpty ? "Untitled Document" : jobTitle,
            targetPrinter: targetQueue,
            duplexMode: duplexMode,
            flipMode: flipMode,
            totalSourcePages: plan.totalSourcePages,
            pass1Sheets: plan.pass1Sheets,
            pass2Sheets: plan.pass2Sheets,
            hasTrailingBlank: plan.hasTrailingBlank,
            copies: copies
        )

        let action = waitForUserPrompt(request: promptReq, cancelCtrl: cancelCtrl)
        if action == .cancel || cancelCtrl.isCancelled {
            logCups("INFO", "Back side printing cancelled by user")
            return 0
        }

        // Pass 2: Print Back Pages (force EPIJ_BSSv=0 so trailing blank sheets are never skipped out of alignment)
        var pass2Opts = CupsOptionParser.forwardableOptions(from: optionItems, forceDisableSkipBlank: true)
        pass2Opts.append("OutputOrder=\(plan.pass2OutputOrder)")

        logCups("INFO", "Printing back side (\(plan.pass2Sheets) sheets) on \(targetQueue)")
        let pass2JobId = try submitPrintJob(
            targetQueue: targetQueue,
            jobUser: jobUser,
            jobTitle: "\(jobTitle) (背面 2/2)",
            copies: 1,
            options: pass2Opts,
            pdfPath: pass2URL.path
        )
        cancelCtrl.setActiveChildJob(pass2JobId)
        _ = waitForJobCompletion(pass2JobId, on: targetQueue, cancelCtrl: cancelCtrl)
        cancelCtrl.setActiveChildJob(nil)

        return cancelCtrl.isCancelled ? 1 : 0
    } catch {
        logCups("ERROR", "\(error)")
        return 1
    }
}

exit(runBackend())
