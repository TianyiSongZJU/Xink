import Foundation
import Darwin
import SystemConfiguration

func localDeviceRecord() throws -> DeviceRecord {
    let support = try FileManager.default.url(for: .applicationSupportDirectory, in: .userDomainMask,
                                              appropriateFor: nil, create: true)
    let id = try DeviceIdentity.loadOrCreate(at: support.appendingPathComponent("Xink/device-id"))
    var interfaces: UnsafeMutablePointer<ifaddrs>?
    guard getifaddrs(&interfaces) == 0 else { throw XinkError.message("无法读取本机网络接口。") }
    defer { freeifaddrs(interfaces) }
    let primary = (SCDynamicStoreCopyValue(nil, "State:/Network/Global/IPv4" as CFString) as? [String: Any])?["PrimaryInterface"] as? String
    var candidates: [(name: String, ip: String)] = []
    var cursor = interfaces
    while let interface = cursor {
        defer { cursor = interface.pointee.ifa_next }
        let entry = interface.pointee
        guard let address = entry.ifa_addr, address.pointee.sa_family == UInt8(AF_INET),
              entry.ifa_flags & UInt32(IFF_UP) != 0,
              entry.ifa_flags & UInt32(IFF_RUNNING) != 0,
              entry.ifa_flags & UInt32(IFF_LOOPBACK) == 0 else { continue }
        var buffer = [CChar](repeating: 0, count: Int(NI_MAXHOST))
        guard getnameinfo(address, socklen_t(address.pointee.sa_len), &buffer, socklen_t(buffer.count),
                          nil, 0, NI_NUMERICHOST) == 0 else { continue }
        let ip = String(cString: buffer)
        if AddressRecord.validIPv4(ip), !ip.hasPrefix("169.254."), ip != "0.0.0.0" {
            candidates.append((String(cString: entry.ifa_name), ip))
        }
    }
    func rank(_ name: String) -> Int {
        if name.hasPrefix("en") { return name == primary ? 0 : 1 }
        return name == primary ? 2 : 3
    }
    candidates.sort { rank($0.name) == rank($1.name) ? ($0.name, $0.ip) < ($1.name, $1.ip) : rank($0.name) < rank($1.name) }
    guard let ip = candidates.first?.ip else {
        throw XinkError.message("未检测到可用的校园网 IPv4。Oink 仍会正常启动。")
    }
    return DeviceRecord(device_id: id, hostname: Host.current().localizedName ?? ProcessInfo.processInfo.hostName,
                        platform: "macos", ip: ip, timestamp: Int64(Date().timeIntervalSince1970))
}

// Parse only direct UUID.json children. Rebuild request URLs ourselves rather
// than trusting server-supplied absolute hrefs or arbitrary directory paths.
final class DAVDirectory: NSObject, XMLParserDelegate {
    private var collecting = false
    private var current = ""
    private var hrefs: [String] = []

    func parser(_ parser: XMLParser, didStartElement elementName: String, namespaceURI: String?, qualifiedName qName: String?, attributes attributeDict: [String: String]) {
        if elementName.split(separator: ":").last == "href" { collecting = true; current = "" }
    }
    func parser(_ parser: XMLParser, foundCharacters string: String) { if collecting { current += string } }
    func parser(_ parser: XMLParser, didEndElement elementName: String, namespaceURI: String?, qualifiedName qName: String?) {
        if elementName.split(separator: ":").last == "href" { collecting = false; hrefs.append(current) }
    }

    static func fileNames(in data: Data, base: URL) throws -> [String] {
        guard data.count <= 1_048_576 else { throw XinkError.message("设备目录响应过大。") }
        let delegate = DAVDirectory()
        let parser = XMLParser(data: data)
        parser.shouldResolveExternalEntities = false
        parser.delegate = delegate
        guard parser.parse() else { throw XinkError.message("无法解析坚果云设备目录。") }
        var names = Set<String>()
        for href in delegate.hrefs {
            guard let url = URL(string: href.trimmingCharacters(in: .whitespacesAndNewlines), relativeTo: base)?.absoluteURL,
                  url.scheme == base.scheme, url.host == base.host, url.port == base.port,
                  url.user == nil, url.password == nil, url.query == nil, url.fragment == nil,
                  url.deletingLastPathComponent().standardized.path.trimmingCharacters(in: CharacterSet(charactersIn: "/")) == base.standardized.path.trimmingCharacters(in: CharacterSet(charactersIn: "/")),
                  url.pathExtension == "json",
                  UUID(uuidString: url.deletingPathExtension().lastPathComponent) != nil else { continue }
            names.insert(url.lastPathComponent)
        }
        return names.sorted()
    }
}

final class DAVSessionDelegate: NSObject, URLSessionTaskDelegate {
    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
        completionHandler(nil)
    }
}

final class WebDAVClient {
    static let directory = URL(string: "https://dav.jianguoyun.com/dav/xink/")!
    private let base: URL
    private let credential: Credential
    private let session: URLSession

    init(credential: Credential, base: URL = directory, configuration: URLSessionConfiguration = .ephemeral) {
        self.credential = credential
        self.base = base
        configuration.urlCache = nil
        configuration.requestCachePolicy = .reloadIgnoringLocalCacheData
        configuration.timeoutIntervalForRequest = 15
        configuration.timeoutIntervalForResource = 20
        configuration.waitsForConnectivity = false
        session = URLSession(configuration: configuration, delegate: DAVSessionDelegate(), delegateQueue: nil)
    }
    deinit { session.invalidateAndCancel() }

    private func request(_ method: String, url: URL, body: Data? = nil, headers: [String: String] = [:]) throws -> (Int, Data) {
        var request = URLRequest(url: url)
        request.httpMethod = method
        request.httpBody = body
        request.setValue("Basic " + Data("\(credential.username):\(credential.password)".utf8).base64EncodedString(), forHTTPHeaderField: "Authorization")
        request.setValue("no-cache, no-store", forHTTPHeaderField: "Cache-Control")
        for (name, value) in headers { request.setValue(value, forHTTPHeaderField: name) }
        let done = DispatchSemaphore(value: 0)
        var result: Result<(Int, Data), Error> = .failure(XinkError.message("坚果云请求超时。"))
        session.dataTask(with: request) { data, response, error in
            defer { done.signal() }
            guard error == nil, let http = response as? HTTPURLResponse else {
                result = .failure(XinkError.message("无法访问坚果云，请检查网络。")); return
            }
            result = .success((http.statusCode, data ?? Data()))
        }.resume()
        done.wait()
        return try result.get()
    }

    func publish(_ record: DeviceRecord) throws {
        let directoryStatus = try request("MKCOL", url: base, body: Data()).0
        guard directoryStatus == 201 || directoryStatus == 405 else {
            throw XinkError.message("坚果云设备目录不可用（HTTP \(directoryStatus)）。")
        }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        let status = try request("PUT", url: base.appendingPathComponent(record.device_id + ".json"),
                                 body: encoder.encode(record), headers: ["Content-Type": "application/json"]).0
        guard [200, 201, 204].contains(status) else {
            throw XinkError.message("发布本机地址失败（HTTP \(status)）。")
        }
    }

    func peers(excluding id: String) throws -> [DeviceRecord] {
        let body = Data(#"<?xml version="1.0" encoding="utf-8"?><d:propfind xmlns:d="DAV:"><d:prop><d:resourcetype/></d:prop></d:propfind>"#.utf8)
        let (status, data) = try request("PROPFIND", url: base, body: body, headers: ["Depth": "1", "Content-Type": "application/xml; charset=utf-8"])
        guard status == 207 else { throw XinkError.message("读取设备目录失败（HTTP \(status)）。") }
        let files = try DAVDirectory.fileNames(in: data, base: base)
        var records: [DeviceRecord] = []
        for name in files {
            let expectedID = String(name.dropLast(5))
            if UUID(uuidString: expectedID) == UUID(uuidString: id) { continue }
            // Files may disappear, be mid-upload, malformed or belong to another
            // app. One bad record must not prevent trying the remaining peers.
            guard let (code, contents) = try? request("GET", url: base.appendingPathComponent(name)), code == 200,
                  let record = try? DeviceRecord.validate(contents, expectedID: expectedID),
                  UUID(uuidString: record.device_id) != UUID(uuidString: id) else { continue }
            records.append(record)
        }
        return records
    }
}
