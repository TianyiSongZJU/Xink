import AppKit
import Carbon
import Security
import Darwin

let oinkURL = URL(fileURLWithPath: "/Applications/Oink.app")
let agentURL = oinkURL.appendingPathComponent("Contents/MacOS/oink-agent")
let service = "com.songtianyi.xink.webdav"
let keychainAccount = "jgy@oink"

func credentialQuery() -> [String: Any] {
    [kSecClass as String: kSecClassGenericPassword,
     kSecAttrService as String: service, kSecAttrAccount as String: keychainAccount]
}

func storeCredential(_ credential: Credential) throws {
    guard !credential.username.isEmpty, !credential.password.isEmpty else {
        throw XinkError.message("账号和应用密码不能为空。")
    }
    let data = try JSONEncoder().encode(credential)
    let query = credentialQuery()
    var status = SecItemUpdate(query as CFDictionary, [kSecValueData as String: data] as CFDictionary)
    if status == errSecItemNotFound {
        var item = query
        item[kSecValueData as String] = data
        item[kSecAttrLabel as String] = "Xink · 坚果云 WebDAV"
        item[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
        status = SecItemAdd(item as CFDictionary, nil)
    }
    guard status == errSecSuccess else { throw XinkError.message("无法保存钥匙串凭据（\(status)）。") }
}

func loadCredential() throws -> Credential {
    var query = credentialQuery()
    query[kSecReturnData as String] = true
    query[kSecMatchLimit as String] = kSecMatchLimitOne
    var result: CFTypeRef?
    let status = SecItemCopyMatching(query as CFDictionary, &result)
    guard status == errSecSuccess, let data = result as? Data,
          let credential = try? JSONDecoder().decode(Credential.self, from: data) else {
        throw XinkError.message("无法读取钥匙串凭据。请运行 Xink --configure 设置坚果云账号和应用密码。")
    }
    return credential
}

func cli(_ arguments: [String], timeout: TimeInterval = 4) throws -> Data {
    let process = Process()
    process.executableURL = agentURL
    process.arguments = arguments
    let output = Pipe()
    process.standardOutput = output
    process.standardError = FileHandle.nullDevice
    process.standardInput = FileHandle.nullDevice
    let ended = DispatchSemaphore(value: 0)
    process.terminationHandler = { _ in ended.signal() }
    try process.run()
    let drained = DispatchSemaphore(value: 0)
    var data = Data()
    DispatchQueue.global().async {
        while let chunk = try? output.fileHandleForReading.read(upToCount: 8192), !chunk.isEmpty {
            if data.count + chunk.count <= 1_048_576 { data.append(chunk) }
        }
        drained.signal()
    }
    if ended.wait(timeout: .now() + timeout) == .timedOut {
        process.terminate()
        if ended.wait(timeout: .now() + 0.5) == .timedOut {
            kill(process.processIdentifier, SIGKILL)
            ended.wait()
        }
        drained.wait()
        throw XinkError.message("Oink 后台响应超时。")
    }
    drained.wait()
    guard process.terminationStatus == 0 else { throw XinkError.message("Oink 后台暂未就绪。") }
    return data
}

func devices() throws -> DeviceList { try JSONDecoder().decode(DeviceList.self, from: cli(["devices"])) }

func ensureOink() throws {
    guard FileManager.default.isExecutableFile(atPath: agentURL.path) else {
        throw XinkError.message("请先将原版 Oink 安装到 /Applications/Oink.app。")
    }
    let running = NSWorkspace.shared.runningApplications.contains {
        $0.bundleIdentifier == "com.hachiwii.oink" || $0.bundleURL?.standardizedFileURL == oinkURL
    }
    let ready = (try? devices()) != nil
    if ready && running { return }
    if ready && !running {
        // Migrate the CLI-only service started by older Xink versions. It has
        // a different macOS permission identity and lacks the native tray.
        _ = try cli(["stop"], timeout: 15)
    }
    if !running {
        let config = NSWorkspace.OpenConfiguration()
        config.activates = false
        config.addsToRecentItems = false
        // Oink recognizes the standard startup event property, retaining its
        // native menu bar and TCC identity without opening the product window.
        // This is an event for this launch, not a login-item registration.
        let event = NSAppleEventDescriptor(eventClass: AEEventClass(kCoreEventClass),
                                          eventID: AEEventID(kAEOpenApplication),
                                          targetDescriptor: nil,
                                          returnID: AEReturnID(kAutoGenerateReturnID),
                                          transactionID: AETransactionID(kAnyTransactionID))
        event.setParam(NSAppleEventDescriptor(enumCode: OSType(keyAELaunchedAsLogInItem)),
                       forKeyword: AEKeyword(keyAEPropData))
        config.appleEvent = event
        let opened = DispatchSemaphore(value: 0)
        var failed = false
        NSWorkspace.shared.openApplication(at: oinkURL, configuration: config) { _, error in
            failed = error != nil
            opened.signal()
        }
        guard opened.wait(timeout: .now() + 15) == .success, !failed else {
            throw XinkError.message("无法启动原版 Oink。")
        }
        trace("Original Oink.app launched through LaunchServices in background mode.")
    }
    let deadline = ProcessInfo.processInfo.systemUptime + 20
    repeat {
        if (try? devices()) != nil { return }
        Thread.sleep(forTimeInterval: 0.5)
    } while ProcessInfo.processInfo.systemUptime < deadline
    throw XinkError.message("Oink 后台未能就绪，请检查原版 Oink。")
}

let diagnostic = CommandLine.arguments.contains("--diagnose")
func trace(_ text: String) { if diagnostic { print(text) } }

enum RunResult {
    case connected([DeviceRecord])
    case ready(DeviceRecord)
}

func sharingHealth() throws -> ServiceHealth {
    try JSONDecoder().decode(ServiceHealth.self, from: cli(["status"]))
}

func runConnection(onRecord: (DeviceRecord, Bool) -> Void) throws -> RunResult {
    let local: DeviceRecord
    let peers: [DeviceRecord]
    do {
        local = try localDeviceRecord()
        let client = WebDAVClient(credential: try loadCredential())
        try client.publish(local)
        trace("Published own record: \(local.device_id); IP: \(local.ip)")
        onRecord(local, true)
        peers = try client.peers(excluding: local.device_id).filter { $0.ip != local.ip }
        trace("Peer snapshot: \(peers.count); self excluded; no timestamp filtering.")
    } catch {
        // Even a cloud/network failure must not prevent the original Oink from
        // running and accepting an inbound connection from another device.
        try ensureOink()
        throw error
    }
    try ensureOink()
    var problem: String?
    for index in 0..<6 {
        problem = try sharingHealth().problem
        if problem == nil { break }
        if index < 5 { Thread.sleep(forTimeInterval: 0.5) }
    }
    if let problem { throw XinkError.message(problem) }
    guard let first = peers.first else { return .ready(local) }
    onRecord(first, false)
    var pending = peers
    var connected: [DeviceRecord] = []
    // Retry the in-memory snapshot only. One shared settling window per round
    // keeps several offline records from multiplying the waiting time.
    for attempt in 1...4 {
        trace("Connection round: \(attempt); pending peers: \(pending.count)")
        for peer in pending { _ = try? cli(["query-address", peer.ip]) }
        Thread.sleep(forTimeInterval: 3)
        if let problem = try sharingHealth().problem { throw XinkError.message(problem) }
        if let list = try? devices() {
            let online = pending.filter { list.connected(to: $0.ip, platform: $0.platform) }
            connected.append(contentsOf: online)
            let ids = Set(online.map { $0.device_id })
            pending.removeAll { ids.contains($0.device_id) }
        }
        if pending.isEmpty { break }
    }
    if connected.isEmpty { return .ready(local) }
    trace("Verified connected peers: \(connected.count)")
    return .connected(connected)
}

func showFailure(_ error: Error) {
    NSApp.activate(ignoringOtherApps: true)
    let alert = NSAlert()
    alert.messageText = "Xink"
    alert.informativeText = error.localizedDescription
    alert.alertStyle = .warning
    alert.addButton(withTitle: "好")
    // A failure notice must not leave a launcher process resident indefinitely.
    let timer = Timer(timeInterval: 8, repeats: false) { _ in NSApp.abortModal() }
    RunLoop.main.add(timer, forMode: .modalPanel)
    alert.runModal()
    timer.invalidate()
    alert.window.orderOut(nil)
}

func configure() throws {
    NSApp.activate(ignoringOtherApps: true)
    let alert = NSAlert()
    alert.messageText = "设置 Xink 坚果云凭据"
    alert.informativeText = "请输入坚果云账号和应用密码；仅保存至本机钥匙串。"
    let view = NSView(frame: NSRect(x: 0, y: 0, width: 300, height: 64))
    let account = NSTextField(frame: NSRect(x: 0, y: 36, width: 300, height: 24))
    account.placeholderString = "坚果云账号"
    let password = NSSecureTextField(frame: NSRect(x: 0, y: 0, width: 300, height: 24))
    password.placeholderString = "应用密码"
    view.addSubview(account); view.addSubview(password)
    alert.accessoryView = view
    alert.addButton(withTitle: "保存"); alert.addButton(withTitle: "取消")
    alert.window.initialFirstResponder = account
    if alert.runModal() == .alertFirstButtonReturn {
        try storeCredential(Credential(username: account.stringValue, password: password.stringValue))
    }
}

if CommandLine.arguments.contains("--store-credential") {
    // Installation only: read from stdin, never argv, environment or disk.
    do {
        guard let line = readLine() else { throw XinkError.message("缺少凭据输入。") }
        try storeCredential(JSONDecoder().decode(Credential.self, from: Data(line.utf8)))
        print("Credential saved to Keychain.")
        exit(0)
    } catch { fputs("Credential setup failed.\n", stderr); exit(1) }
}
if CommandLine.arguments.contains("--remove-credential") {
    let status = SecItemDelete(credentialQuery() as CFDictionary)
    exit(status == errSecSuccess || status == errSecItemNotFound ? 0 : 1)
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    var queued = false
    let addressNotice = AddressNotice()
    func applicationDidFinishLaunching(_ notification: Notification) {
        if CommandLine.arguments.contains("--configure") {
            do { try configure() } catch { showFailure(error) }
            NSApp.terminate(nil)
        } else { start() }
    }
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        queued = true
        return false
    }
    func start() {
        DispatchQueue.global(qos: .userInitiated).async {
            var failure: Error?
            var result: RunResult?
            do {
                result = try runConnection { record, isLocal in
                    DispatchQueue.main.sync { self.addressNotice.show(record: record, isLocal: isLocal) }
                }
            } catch { failure = error }
            DispatchQueue.main.async {
                self.addressNotice.showResult(result: result, error: failure) {
                    if self.queued { self.queued = false; self.start() }
                    else { NSApp.terminate(nil) }
                }
            }
        }
    }
}

let app = NSApplication.shared
app.setActivationPolicy(.accessory)
let delegate = AppDelegate()
app.delegate = delegate
app.run()
