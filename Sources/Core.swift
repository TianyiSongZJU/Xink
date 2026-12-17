import Foundation

enum XinkError: Error, LocalizedError {
    case message(String)
    var errorDescription: String? { if case .message(let text) = self { return text }; return nil }
}

struct Credential: Codable { let username: String; let password: String }

struct DeviceRecord: Codable, Equatable {
    let device_id: String
    let hostname: String
    let platform: String
    let ip: String
    let timestamp: Int64

    var address: AddressRecord { AddressRecord(ip: ip, timestamp: timestamp) }
    var platformName: String { platform == "windows" ? "Windows" : "Mac" }

    static func validate(_ data: Data, expectedID: String? = nil) throws -> DeviceRecord {
        guard data.count <= 16_384,
              let record = try? JSONDecoder().decode(Self.self, from: data),
              let id = UUID(uuidString: record.device_id),
              expectedID == nil || UUID(uuidString: expectedID!) == id,
              ["macos", "windows"].contains(record.platform),
              !record.hostname.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              record.hostname.count <= 255,
              !record.hostname.unicodeScalars.contains(where: { CharacterSet.controlCharacters.contains($0) }),
              AddressRecord.validIPv4(record.ip),
              record.timestamp > 0, record.timestamp < 253_402_300_800 else {
            throw XinkError.message("设备地址记录格式无效。")
        }
        return record
    }
}

enum DeviceIdentity {
    static func loadOrCreate(at file: URL) throws -> String {
        if FileManager.default.fileExists(atPath: file.path) {
            guard let value = try? String(contentsOf: file, encoding: .utf8),
                  let id = UUID(uuidString: value.trimmingCharacters(in: .whitespacesAndNewlines)) else {
                throw XinkError.message("本机设备 ID 文件损坏，请检查 Xink 的 device-id 文件。")
            }
            return id.uuidString.lowercased()
        }
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        let id = UUID().uuidString.lowercased()
        try Data(id.utf8).write(to: file, options: .atomic)
        return id
    }
}

struct AddressRecord: Decodable {
    let ip: String
    let timestamp: Int64

    // Warn about the uploaded record's age, without blocking a valid address.
    static let staleInterval: TimeInterval = 24 * 60 * 60
    func isPossiblyStale(now: Date = Date()) -> Bool {
        now.timeIntervalSince1970 - TimeInterval(timestamp) >= Self.staleInterval
    }

    static func validate(_ data: Data) throws -> AddressRecord {
        guard data.count <= 16_384,
              let record = try? JSONDecoder().decode(AddressRecord.self, from: data),
              validIP(record.ip), record.timestamp > 0, record.timestamp < 253_402_300_800 else {
            throw XinkError.message("Windows 地址文件无效：需要 10.192.0.0/16 内的 IPv4 和秒级 timestamp。")
        }
        return record
    }

    static func validIP(_ ip: String) -> Bool {
        validIPv4(ip) && ip.hasPrefix("10.192.")
    }

    static func validIPv4(_ ip: String) -> Bool {
        let parts = ip.split(separator: ".", omittingEmptySubsequences: false)
        guard parts.count == 4 else { return false }
        let bytes = parts.compactMap { part -> UInt8? in
            guard !part.isEmpty, part.utf8.allSatisfy({ $0 >= 48 && $0 <= 57 }),
                  part.count == 1 || part.first != "0" else { return nil }
            return UInt8(part)
        }
        return bytes.count == 4
    }
}

enum IPUpdateTime {
    static func relative(timestamp: Int64, now: Date = Date(), timeZone: TimeZone = .current) -> String {
        let date = Date(timeIntervalSince1970: TimeInterval(timestamp))
        let age = now.timeIntervalSince(date)
        if age >= -60 && age < 60 { return "刚刚" }
        if age >= 60 && age < 3600 { return "\(Int(age / 60)) 分钟前" }
        if age >= 3600 && age < 6 * 3600 { return "\(Int(age / 3600)) 小时前" }

        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        let parts = calendar.dateComponents([.year, .month, .day, .hour, .minute], from: date)
        let days = calendar.dateComponents([.day], from: calendar.startOfDay(for: date),
                                           to: calendar.startOfDay(for: now)).day ?? 0
        let prefix: String
        switch days {
        case 0: prefix = "今天"
        case 1: prefix = "昨天"
        case 2: prefix = "前天"
        default:
            let year = parts.year == calendar.component(.year, from: now) ? "" : "\(parts.year!)年"
            prefix = "\(year)\(parts.month!)月\(parts.day!)日"
        }
        let hour = parts.hour!
        let period = hour < 6 ? "凌晨" : hour < 12 ? "上午" : hour == 12 ? "中午" : hour < 18 ? "下午" : "晚上"
        let clockHour = hour > 12 ? hour - 12 : hour
        let minutes = parts.minute == 0 ? "" : "\(parts.minute!)分"
        let future = age < -60 ? "（时间超前）" : ""
        return "\(prefix)\(period)\(clockHour)点\(minutes)\(future)"
    }
}

struct DeviceList: Decodable {
    struct Group: Decodable { let members: [Member] }
    struct Member: Decodable {
        struct Device: Decodable { let os: String }
        struct State: Decodable { let type: String }
        struct Link: Decodable { let remote_address: String? }
        let device: Device
        let is_self: Bool
        let reachable: Bool
        let state: State
        let link: Link?
    }
    let group: Group?

    func connected(to ip: String, platform: String = "windows") -> Bool {
        group?.members.contains { member in
            guard !member.is_self, member.device.os.lowercased() == platform,
                  member.reachable, member.state.type == "online",
                  let address = member.link?.remote_address else { return false }
            let parts = address.split(separator: ":", omittingEmptySubsequences: false)
            return parts.count == 2 && String(parts[0]) == ip &&
                UInt16(parts[1]).map { $0 > 0 } == true
        } ?? false
    }
}

struct ServiceHealth: Decodable {
    struct Overview: Decodable {
        struct Pause: Decodable {
            let paused: Bool
            let emergency: Bool
            let capture_detached: Bool
            let settling: Bool
        }
        struct Alert: Decodable {
            struct Kind: Decodable { let type: String }
            let kind: Kind
            let level: String
        }
        let service: String
        let sharing_enabled: Bool
        let pause: Pause
        let alerts: [Alert]
    }
    let overview: Overview

    var problem: String? {
        if overview.alerts.contains(where: { $0.kind.type == "permission_missing" }) {
            return "Oink 缺少辅助功能或输入监控权限，键鼠共享不可用。请检查原版 Oink 的系统权限。"
        }
        if overview.pause.paused || overview.pause.emergency {
            return "Oink 键鼠共享已暂停。请在原版 Oink 中恢复共享。"
        }
        if !overview.sharing_enabled { return "Oink 键鼠共享已关闭。" }
        if overview.pause.capture_detached || overview.pause.settling || overview.service != "running" ||
            overview.alerts.contains(where: { $0.level == "error" }) {
            return "Oink 键鼠捕获尚未就绪。请检查原版 Oink 状态。"
        }
        return nil
    }
}

// One initial attempt and at most three retries. Each attempt gets one 3-second
// settling window before inspecting the asynchronous connection result.
func connectWithRetries(query: () -> Void, connected: () -> Bool,
                        settle: () -> Void, attempt: (Int) -> Void) -> Bool {
    for index in 0...3 {
        attempt(index + 1)
        query()
        settle()
        if connected() { return true }
    }
    return false
}
