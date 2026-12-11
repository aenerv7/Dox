import CoreWLAN
import Darwin
import Foundation
import OSLog
import SystemConfiguration

private let natFile = "/Library/Preferences/SystemConfiguration/com.apple.nat.plist"
private let sharingKey = "com.apple.NetworkSharing"
private let sampleDelay: TimeInterval = 5

struct SharingPath: Equatable {
    let device: String
    let service: String
    let destinations: Set<String>
    let wifi: String
}

enum Sample: Equatable {
    case healthy, disabled, pending, missing(SharingPath)

    var token: String {
        switch self {
        case .healthy: return "healthy"
        case .disabled: return "disabled"
        case .pending: return "pending"
        case .missing: return "missing"
        }
    }
}

struct Hardware {
    let devices: Set<String>
    let radios: Set<String>
}

private func name(_ value: Any?) -> String? {
    guard let text = value as? String, !text.isEmpty,
          !text.contains(where: { $0.isWhitespace || $0 == "/" }) else { return nil }
    return text
}

private func names(_ value: Any?) -> [String]? {
    guard let list = value as? [String], list.allSatisfy({ name($0) != nil }) else { return nil }
    return list
}

private struct Link {
    var bridge = false
    var members = Set<String>()
    var active: Bool?
}

// Read one inventory: separate ifconfig calls can observe different bridge memberships.
private func links(_ text: String) -> [String: Link]? {
    var result: [String: Link] = [:]
    var current = ""
    for line in text.split(separator: "\n") {
        let fields = line.split(whereSeparator: \.isWhitespace)
        guard let first = fields.first else { continue }
        if line.first?.isWhitespace == false {
            guard fields.count >= 2, first.hasSuffix(":"), fields[1].hasPrefix("flags="),
                  let device = name(String(first.dropLast())), result[device] == nil else { return nil }
            current = device
            result[current] = Link()
            continue
        }

        guard result[current] != nil else { return nil }
        switch first {
        case "Configuration:": result[current]?.bridge = true
        case "member:":
            guard fields.count >= 2, let member = name(String(fields[1])) else { return nil }
            result[current]?.members.insert(member)
        case "status:":
            if fields.count == 2 && fields[1] == "active" { result[current]?.active = true }
            if fields.count == 2 && fields[1] == "inactive" { result[current]?.active = false }
        default: break
        }
    }
    return result.isEmpty ? nil : result
}

private func isAP(_ device: String) -> Bool {
    let suffix = device.dropFirst(2)
    return device.hasPrefix("ap") && !suffix.isEmpty && suffix.allSatisfy { ("0"..."9").contains($0) }
}

// Only an absent store key is an empty map. A failed read or unknown schema is not.
private func mappedLinks(_ value: Any?, for device: String) -> Set<String>? {
    guard let map = value as? [String: Any], let entries = map["ExternalInterfaces"] as? [[String: Any]] else { return nil }
    var mapped = Set<String>()
    for entry in entries {
        guard let external = name(entry["ExternalInterface"]), let internalNames = names(entry["InternalInterfaces"]) else { return nil }
        if external == device { mapped.formUnion(internalNames) }
    }
    return mapped
}

// Lazy inputs keep disabled and healthy probes independent of recovery prerequisites.
func probe(nat: [String: Any]?, hardware: () -> Hardware?, map: () -> Any?,
           inventory: () -> String?, ready: (SharingPath) -> Bool) -> Sample {
    guard let nat, let enabled = nat["Enabled"] as? NSNumber else { return .pending }
    if enabled == 0 { return .disabled }
    guard enabled == 1, let device = name((nat["PrimaryInterface"] as? [String: Any])?["Device"]),
          let service = name(nat["PrimaryService"]), let targets = names(nat["SharingDevices"]),
          !targets.isEmpty, let hardware = hardware(), !hardware.devices.isEmpty,
          Set(targets).isSubset(of: hardware.devices) else { return .pending }

    let radios = hardware.radios.intersection(targets)
    if radios.isEmpty { return .disabled }
    // apN does not identify its physical radio on a multi-radio host.
    guard hardware.radios.count == 1, let wifi = radios.first, wifi != device,
          let mapped = mappedLinks(map(), for: device), let text = inventory(), let live = links(text),
          live[wifi] != nil, live[device] != nil else { return .pending }

    for bridge in mapped {
        guard let link = live[bridge] else { continue }
        guard link.bridge else { return .pending }
        for member in link.members where isAP(member) {
            guard let active = live[member]?.active else { return .pending }
            if active { return .healthy }
        }
    }

    // An unaccounted-for AP could be sharing while configd's map is catching up.
    guard live[device]?.active != false,
          !live.contains(where: { isAP($0.key) && $0.value.active != false }) else { return .pending }
    let path = SharingPath(device: device, service: service, destinations: Set(targets), wifi: wifi)
    return ready(path) ? .missing(path) : .pending
}

private func readHardware() -> Hardware? {
    var devices = Set<String>()
    var radios = Set<String>()
    guard let interfaces = SCNetworkInterfaceCopyAll() as? [SCNetworkInterface] else { return nil }
    for interface in interfaces {
        guard let device = SCNetworkInterfaceGetBSDName(interface) as String? else { continue }
        guard let type = SCNetworkInterfaceGetInterfaceType(interface) else { return nil }
        devices.insert(device)
        if CFEqual(type, kSCNetworkInterfaceTypeIEEE80211) { radios.insert(device) }
    }
    return Hardware(devices: devices, radios: radios)
}

private func readInventory() -> String? {
    let process = Process()
    process.executableURL = URL(fileURLWithPath: "/sbin/ifconfig")
    process.arguments = ["-a"]
    process.environment = ["LC_ALL": "C"]
    let output = Pipe()
    process.standardOutput = output
    do { try process.run() } catch { return nil }
    let data = output.fileHandleForReading.readDataToEndOfFile()
    process.waitUntilExit()
    guard process.terminationStatus == 0 else { return nil }
    return String(data: data, encoding: .utf8)
}

private func openStore() -> SCDynamicStore? {
    SCDynamicStoreCreate(nil, "SharingHelper" as CFString, nil, nil)
}

private func upstreamReady(_ state: Any?, device: String) -> Bool {
    guard let ipv4 = state as? [String: Any], ipv4["InterfaceName"] as? String == device,
          let addresses = ipv4["Addresses"] as? [String] else { return false }
    return addresses.contains { address in
        var parsed = in_addr()
        guard inet_pton(AF_INET, address, &parsed) == 1 else { return false }
        let ip = UInt32(bigEndian: parsed.s_addr)
        // An unspecified, loopback, link-local or non-unicast address isn't an uplink.
        let first = ip >> 24
        return first != 0 && first != 127 && first < 224 && ip >> 16 != 0xa9fe
    }
}

private func sample() -> Sample {
    guard let data = try? Data(contentsOf: URL(fileURLWithPath: natFile)),
          let plist = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any] else { return .pending }
    let store = openStore()
    return probe(nat: plist["NAT"] as? [String: Any], hardware: readHardware, map: {
        guard let store else { return nil }
        if let value = SCDynamicStoreCopyValue(store, sharingKey as CFString) { return value }
        return SCError() == kSCStatusNoKey ? ["ExternalInterfaces": []] : nil
    }, inventory: readInventory, ready: { path in
        guard let store, let wifi = CWWiFiClient.shared().interface(withName: path.wifi),
              wifi.interfaceName == path.wifi, wifi.powerOn() else { return false }
        let key = SCDynamicStoreKeyCreateNetworkServiceEntity(nil, kSCDynamicStoreDomainState,
                                                              path.service as CFString, kSCEntNetIPv4)
        return upstreamReady(SCDynamicStoreCopyValue(store, key), device: path.device)
    })
}

enum Recovery: Equatable {
    case skipped(Sample), changed, recovered, stillMissing, requestFailed
}

func recover(sample: () -> Sample, wait: (TimeInterval) -> Void, request: () -> Bool) -> Recovery {
    let path = sample()
    guard case .missing = path else { return .skipped(path) }

    // 加密热点的启动是异步的。留出时间，再用原配置复查；每轮最多请求两次。
    let startGrace: TimeInterval = 20
    let maxRequests = 2
    for _ in 0..<maxRequests {
        wait(sampleDelay)
        let before = sample()
        guard case .missing = before else { return .skipped(before) }
        guard before == path else { return .changed }
        guard request() else { return .requestFailed }

        wait(startGrace)
        let after = sample()
        if after == .healthy { return .recovered }
        guard case .missing = after else { return .skipped(after) }
        guard after == path else { return .changed }
    }
    return .stillMissing
}

private func run(_ arguments: [String]) -> Int32 {
    if arguments == ["--status"] {
        print(sample().token)
        return EXIT_SUCCESS
    }
    guard arguments.isEmpty else {
        FileHandle.standardError.write(Data("usage: SharingHelper [--status]\n".utf8))
        return EX_USAGE
    }
    guard geteuid() == 0 else {
        FileHandle.standardError.write(Data("daemon mode requires root\n".utf8))
        return EX_NOPERM
    }
    let log = Logger(subsystem: "magi.aenerv7.wifisharekeeper", category: "recovery")
    let result = recover(sample: sample, wait: Thread.sleep(forTimeInterval:)) {
        guard let store = openStore(), SCDynamicStoreNotifyValue(store, "Prefs:commit:\(natFile)" as CFString) else { return false }
        log.notice("已发送恢复通知，等待热点启动")
        return true
    }
    switch result {
    case .skipped, .changed: break
    case .recovered: log.notice("已确认热点运行")
    case .stillMissing:
        log.error("两次恢复请求后热点仍未运行，等待下轮检查")
        return EXIT_FAILURE
    case .requestFailed:
        log.error("系统未接受互联网共享恢复通知")
        return EXIT_FAILURE
    }
    return EXIT_SUCCESS
}

exit(run(Array(CommandLine.arguments.dropFirst())))
