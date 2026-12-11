import Foundation
import ServiceManagement

// 登录项只启动菜单栏；系统服务才负责登录前的保活。
enum Service: CaseIterable {
    case watchdog, menu

    var title: String {
        switch self {
        case .watchdog: return MenuText.watchdog.text
        case .menu: return MenuText.login.text
        }
    }

    private var item: SMAppService {
        switch self {
        case .watchdog: return .daemon(plistName: "magi.aenerv7.wifisharekeeper.watchdog.plist")
        case .menu: return .mainApp
        }
    }

    var status: SMAppService.Status { item.status }

    func toggle() throws {
        switch status {
        case .enabled, .requiresApproval: try item.unregister()
        default: try item.register()
        }
    }

    static func openApproval() { SMAppService.openSystemSettingsLoginItems() }
}

// 在普通用户权限下执行只读探测；菜单从不直接调用恢复入口。
struct HotspotStatus {
    static func read() -> String {
        let probe = Process()
        probe.executableURL = Bundle.main.bundleURL.appendingPathComponent("Contents/MacOS/SharingHelper")
        probe.arguments = ["--status"]
        let output = Pipe()
        probe.standardOutput = output
        do { try probe.run() } catch { return MenuText.probeUnavailable.text }
        let data = output.fileHandleForReading.readDataToEndOfFile()
        probe.waitUntilExit()
        guard probe.terminationStatus == 0 else { return MenuText.probeFailed.text }

        switch String(decoding: data, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines) {
        case "disabled": return MenuText.disabled.text
        case "healthy": return MenuText.healthy.text
        case "missing": return MenuText.missing.text
        case "pending": return MenuText.pending.text
        default: return MenuText.unknown.text
        }
    }
}
