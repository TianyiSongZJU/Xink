import Foundation

var checks = 0
func check(_ condition: @autoclosure () -> Bool, _ label: String) {
    checks += 1
    guard condition() else { fatalError(label) }
}
for ip in ["10.192.0.0", "10.192.255.255", "10.192.2.15"] {
    check(AddressRecord.validIP(ip), "valid IP: \(ip)")
}
for ip in ["10.191.1.1", "10.193.1.1", "127.0.0.1", "10.192.256.1", "10.192.-1.1", "010.192.1.1", "10.192.01.1", "10.192.1.1\n", " 10.192.1.1", "10.192.1.1:80", "10.192.1", "10.192.1.1.1", "10.192..1", "10.192.１.1", "::ffff:10.192.1.1", "10.192.1.1;open /tmp"] {
    check(!AddressRecord.validIP(ip), "invalid IP: \(ip)")
}
for json in [#"{"ip":"10.192.2.15","timestamp":1797292800}"#] {
    check((try? AddressRecord.validate(Data(json.utf8))) != nil, "valid JSON")
}
for json in [#"{"ip":"10.192.2.15"}"#, #"{"ip":"10.192.2.15","timestamp":1797292800000}"#, #"{"ip":"10.192.2.15","timestamp":-1}"#, #"{"ip":"10.192.2.15","timestamp":"1797292800"}"#, #"{"ip":"10.192.2.15","timestamp":true}"#, #"{"ip":"1.1.1.1","timestamp":1797292800}"#] {
    check((try? AddressRecord.validate(Data(json.utf8))) == nil, "invalid JSON")
}
check((try? AddressRecord.validate(Data(repeating: 32, count: 16385))) == nil, "oversized")
func fixture(ip: String = "10.192.2.15:47470", os: String = "windows", reachable: Bool = true, state: String = "online", isSelf: Bool = false) -> DeviceList {
    let json = """
    {"group":{"members":[{"device":{"os":"\(os)"},"is_self":\(isSelf),"reachable":\(reachable),"state":{"type":"\(state)"},"link":{"remote_address":"\(ip)"}}]}}
    """
    return try! JSONDecoder().decode(DeviceList.self, from: Data(json.utf8))
}
check(fixture().connected(to: "10.192.2.15"), "real devices format")
check(!fixture(ip: "10.192.2.150:47470").connected(to: "10.192.2.15"), "exact IP")
check(!fixture(os: "macos").connected(to: "10.192.2.15"), "Windows only")
check(!fixture(reachable: false).connected(to: "10.192.2.15"), "unreachable")
check(!fixture(state: "offline").connected(to: "10.192.2.15"), "offline")
check(!fixture(isSelf: true).connected(to: "10.192.2.15"), "self")
check(!fixture(ip: "10.192.2.15:0").connected(to: "10.192.2.15"), "invalid port")
check(!fixture(ip: "10.192.2.15").connected(to: "10.192.2.15"), "no link port")
let noGroup = try! JSONDecoder().decode(DeviceList.self, from: Data(#"{"group":null,"nearby":{"rows":[]}}"#.utf8))
check(!noGroup.connected(to: "10.192.2.15"), "unpaired")
var queries = 0, waits = 0, attempts = [Int]()
let failure = connectWithRetries(query: { queries += 1 }, connected: { false }, settle: { waits += 1 }, attempt: { attempts.append($0) })
check(!failure && queries == 4 && waits == 4 && attempts == [1,2,3,4], "bounded retries")
queries = 0; waits = 0
let success = connectWithRetries(query: { queries += 1 }, connected: { queries == 2 }, settle: { waits += 1 }, attempt: { _ in })
check(success && queries == 2 && waits == 2, "stop after success")
let shanghai = TimeZone(identifier: "Asia/Shanghai")!
let iso = ISO8601DateFormatter()
let timeNow = iso.date(from: "2026-12-15T11:00:00+08:00")!
func timeLabel(_ value: String, now: Date = timeNow) -> String {
    IPUpdateTime.relative(timestamp: Int64(iso.date(from: value)!.timeIntervalSince1970), now: now, timeZone: shanghai)
}
check(timeLabel("2026-12-15T10:59:30+08:00") == "刚刚", "recent update")
check(timeLabel("2026-12-15T10:59:00+08:00") == "1 分钟前", "minute boundary")
check(timeLabel("2026-12-15T10:00:00+08:00") == "1 小时前", "hour boundary")
check(timeLabel("2026-12-15T08:00:00+08:00") == "3 小时前", "relative hours")
check(timeLabel("2026-12-15T05:00:00+08:00") == "今天凌晨5点", "older today")
check(timeLabel("2026-12-14T20:00:00+08:00") == "昨天晚上8点", "yesterday local date")
check(timeLabel("2026-12-14T20:05:00+08:00") == "昨天晚上8点5分", "minutes retained")
check(timeLabel("2026-12-13T12:00:00+08:00") == "前天中午12点", "noon")
check(timeLabel("2026-12-10T08:00:00+08:00") == "12月10日上午8点", "older date")
check(timeLabel("2025-12-10T08:00:00+08:00") == "2025年12月10日上午8点", "year retained")
check(timeLabel("2026-12-15T12:00:00+08:00").contains("时间超前"), "future clock not called recent")
check(timeLabel("2026-12-14T23:00:00+08:00", now: iso.date(from: "2026-12-15T02:00:00+08:00")!) == "3 小时前", "recent across midnight")
let staleNow = Date(timeIntervalSince1970: 1797300000)
check(!AddressRecord(ip: "10.192.1.1", timestamp: 1797300000 - 86399).isPossiblyStale(now: staleNow), "fresh until 24 hours")
check(AddressRecord(ip: "10.192.1.1", timestamp: 1797300000 - 86400).isPossiblyStale(now: staleNow), "24 hour warning boundary")
check(AddressRecord(ip: "10.192.1.1", timestamp: 1797300000 - 172800).isPossiblyStale(now: staleNow), "old record warning")
func health(service: String = "running", sharing: Bool = true, paused: Bool = false,
            detached: Bool = false, settling: Bool = false, permissionMissing: Bool = false) -> ServiceHealth {
    let alerts = permissionMissing ? #"[{"kind":{"type":"permission_missing"},"level":"error"}]"# : "[]"
    let data = """
    {"overview":{"service":"\(service)","sharing_enabled":\(sharing),"pause":{"paused":\(paused),"emergency":false,"capture_detached":\(detached),"settling":\(settling)},"alerts":\(alerts)}}
    """
    return try! JSONDecoder().decode(ServiceHealth.self, from: Data(data.utf8))
}
check(health().problem == nil, "healthy sharing")
check(health(service: "degraded", detached: true, settling: true, permissionMissing: true).problem?.contains("权限") == true, "regression: online with missing input permissions is not success")
check(health(detached: true).problem != nil, "detached capture is not success")
check(health(settling: true).problem != nil, "unsettled capture is not success")
check(health(paused: true).problem != nil, "paused sharing is not success")
check(health(sharing: false).problem != nil, "disabled sharing is not success")


let ownID = "11111111-1111-4111-8111-111111111111"
let peerID = "22222222-2222-4222-8222-222222222222"
let otherID = "33333333-3333-4333-8333-333333333333"
let ownRecord = DeviceRecord(device_id: ownID, hostname: "Mac", platform: "macos", ip: "10.192.3.10", timestamp: 1797292800)
// A very old but valid peer must still be tried.
let oldPeer = DeviceRecord(device_id: peerID, hostname: "Windows", platform: "windows", ip: "10.192.2.15", timestamp: 1)
let peerData = try! JSONEncoder().encode(oldPeer)
check((try? DeviceRecord.validate(peerData, expectedID: peerID)) == oldPeer, "old peer not filtered by timestamp")
check((try? DeviceRecord.validate(peerData, expectedID: otherID)) == nil, "file UUID must match payload")
check((try? DeviceRecord.validate(Data(#"{"ip":"10.192.2.15","timestamp":1797292800}"#.utf8))) == nil, "legacy record not treated as peer protocol")
var malformed = try! JSONSerialization.jsonObject(with: peerData) as! [String: Any]
for (field, value) in [("ip", "10.192.1.1:80"), ("platform", "linux"), ("device_id", "windows"), ("hostname", "bad\nname")] {
 var changed = malformed; changed[field] = value
 check((try? DeviceRecord.validate(JSONSerialization.data(withJSONObject: changed))) == nil, "invalid peer field: \(field)")
}
check(fixture(os: "macos").connected(to: "10.192.2.15", platform: "macos"), "Mac peer supported symmetrically")
let identityDirectory = FileManager.default.temporaryDirectory.appendingPathComponent("xink-id-test-" + UUID().uuidString)
let identityFile = identityDirectory.appendingPathComponent("device-id")
let firstID = try! DeviceIdentity.loadOrCreate(at: identityFile)
check(UUID(uuidString: firstID) != nil, "generated persistent UUID")
check(try! DeviceIdentity.loadOrCreate(at: identityFile) == firstID, "ID reused across invocations")
try! Data("broken".utf8).write(to: identityFile)
check((try? DeviceIdentity.loadOrCreate(at: identityFile)) == nil, "corrupt ID never silently regenerated")
try! FileManager.default.removeItem(at: identityDirectory)

let davBase = WebDAVClient.directory
func listing(_ hrefs: [String]) -> Data {
 Data(("<d:multistatus xmlns:d=\"DAV:\">" + hrefs.map { "<d:response><d:href>\($0)</d:href></d:response>" }.joined() + "</d:multistatus>").utf8)
}
let filenames = try! DAVDirectory.fileNames(in: listing([
 "/dav/xink/", "/dav/xink/\(ownID).json", "/dav/xink/\(peerID).json",
 "https://evil.example/dav/xink/\(otherID).json", "/dav/other/\(otherID).json",
 "/dav/xink/not-a-uuid.json", "/dav/xink/\(peerID).json", "/dav/xink/\(otherID).json?bad=1"
]), base: davBase)
check(filenames == [ownID + ".json", peerID + ".json"], "DAV files restricted to direct UUID children and safe origin")
check((try? DAVDirectory.fileNames(in: Data("not XML".utf8), base: davBase)) == nil, "bad directory XML rejected")

final class MockDAV: URLProtocol {
 static var handler: ((URLRequest) -> (Int, Data))!
 override class func canInit(with request: URLRequest) -> Bool { true }
 override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
 override func startLoading() {
  let (code, body) = Self.handler(request)
  let response = HTTPURLResponse(url: request.url!, statusCode: code, httpVersion: "HTTP/1.1", headerFields: nil)!
  client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
  client?.urlProtocol(self, didLoad: body)
  client?.urlProtocolDidFinishLoading(self)
 }
 override func stopLoading() {}
}
func mockClient() -> WebDAVClient {
 let configuration = URLSessionConfiguration.ephemeral
 configuration.protocolClasses = [MockDAV.self]
 return WebDAVClient(credential: Credential(username: "test", password: "test"), configuration: configuration)
}
var methods: [String] = []
var selfRead = false
MockDAV.handler = { request in
 let method = request.httpMethod!
 methods.append(method)
 switch method {
 case "MKCOL": return (405, Data())
 case "PUT":
  check(request.url?.lastPathComponent == ownID + ".json", "write only own independent file")
  return (204, Data())
 case "PROPFIND":
  check(request.value(forHTTPHeaderField: "Depth") == "1", "enumerate one directory depth")
  return (207, listing(["/dav/xink/\(ownID.uppercased()).json", "/dav/xink/\(peerID).json"]))
 case "GET":
  if request.url?.lastPathComponent.lowercased() == ownID + ".json" { selfRead = true }
  return (200, peerData)
 default: return (500, Data())
 }
}
let dav = mockClient()
try! dav.publish(ownRecord)
let discovered = try! dav.peers(excluding: ownID)
check(methods == ["MKCOL", "PUT", "PROPFIND", "GET"], "publish must precede peer listing and reading")
check(!selfRead && discovered == [oldPeer], "exclude self and retain old valid peer")
methods = []
MockDAV.handler = { request in
 methods.append(request.httpMethod!)
 return (request.httpMethod == "MKCOL" ? 405 : 403, Data())
}
do {
 let denied = mockClient()
 try denied.publish(ownRecord)
 _ = try denied.peers(excluding: ownID)
 check(false, "write denial must fail")
} catch { check(methods == ["MKCOL", "PUT"], "failed publication never reads peer records") }
MockDAV.handler = { request in
 request.httpMethod == "PROPFIND" ? (207, listing(["/dav/xink/\(peerID).json"])) : (404, Data())
}
check(try! mockClient().peers(excluding: ownID).isEmpty, "disappearing or offline records do not fail run")
MockDAV.handler = { _ in (207, listing(["/dav/xink/\(ownID).json"])) }
check(try! mockClient().peers(excluding: ownID).isEmpty, "self-only directory is empty peer set")


let newerSubnet = DeviceRecord(device_id: peerID, hostname: "Campus device", platform: "macos", ip: "10.193.2.40", timestamp: 1797292800)
check((try? DeviceRecord.validate(JSONEncoder().encode(newerSubnet))) == newerSubnet, "new campus subnet accepted")
print("Passed \(checks) checks.")
