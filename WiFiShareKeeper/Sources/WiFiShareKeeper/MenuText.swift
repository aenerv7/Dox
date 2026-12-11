import Foundation

// 未匹配系统语言时使用英语；所有面向用户的状态共用 App 的翻译表。
enum MenuText: String, CaseIterable {
    case checking = "Checking hotspot…"
    case watchdog = "Keep Wi-Fi sharing running at startup"
    case login = "Show menu bar icon at login"
    case approvalFormat = "%@ (awaiting approval)"
    case settings = "Open Login Items & Background Permissions…"
    case quit = "Quit Menu Bar App"
    case permissionHelp = "Move the app to /Applications and check its background permission in Login Items."
    case probeUnavailable = "Could not start the status check"
    case probeFailed = "Status check failed"
    case disabled = "Wi-Fi sharing is off"
    case healthy = "Hotspot is running"
    case missing = "Sharing is on, but the hotspot is not running"
    case pending = "Waiting for the network or a known hotspot state"
    case unknown = "Unknown hotspot status"

    var text: String { Bundle.main.localizedString(forKey: rawValue, value: rawValue, table: nil) }
}
