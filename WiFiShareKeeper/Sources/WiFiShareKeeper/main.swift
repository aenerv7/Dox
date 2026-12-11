import AppKit

private final class MenuApp: NSObject, NSApplicationDelegate, NSMenuDelegate {
    private let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
    private let menu = NSMenu()
    private let status = NSMenuItem(title: MenuText.checking.text, action: nil, keyEquivalent: "")
    private var checking = false

    func applicationDidFinishLaunching(_ notification: Notification) {
        let icon = NSImage(named: "MenuTemplate")
        icon?.isTemplate = true
        let name = Bundle.main.object(forInfoDictionaryKey: "CFBundleDisplayName") as? String
        icon?.accessibilityDescription = name
        item.button?.image = icon
        item.button?.toolTip = name
        menu.delegate = self
        item.menu = menu
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        menu.addItem(status)
        menu.addItem(.separator())
        for service in Service.allCases {
            let option = menu.addItem(withTitle: service.title, action: #selector(toggle(_:)), keyEquivalent: "")
            option.target = self
            option.representedObject = service
            switch service.status {
            case .enabled: option.state = .on
            case .requiresApproval:
                option.state = .mixed
                option.title = String.localizedStringWithFormat(MenuText.approvalFormat.text, service.title)
            default: option.state = .off
            }
        }
        menu.addItem(withTitle: MenuText.settings.text, action: #selector(approval), keyEquivalent: "").target = self
        menu.addItem(.separator())
        menu.addItem(withTitle: MenuText.quit.text, action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        refresh()
    }

    private func refresh() {
        guard !checking else { return }
        checking = true
        DispatchQueue.global(qos: .utility).async {
            let text = HotspotStatus.read()
            DispatchQueue.main.async {
                self.status.title = text
                self.checking = false
            }
        }
    }

    @objc private func toggle(_ sender: NSMenuItem) {
        guard let service = sender.representedObject as? Service else { return }
        do {
            try service.toggle()
            if service.status == .requiresApproval { Service.openApproval() }
        } catch {
            let alert = NSAlert(error: error)
            alert.informativeText += "\n" + MenuText.permissionHelp.text
            alert.runModal()
        }
    }

    @objc private func approval() { Service.openApproval() }
}

private let delegate = MenuApp()
let app = NSApplication.shared
app.delegate = delegate
app.setActivationPolicy(.accessory)
app.run()
