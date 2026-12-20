import AppKit

@MainActor
enum KeepRunningConfirmation {
    static func confirm(
        _ mode: LidMode,
        version: String? = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String,
        defaults: UserDefaults = .standard,
        present: @MainActor (NSAlert) -> NSApplication.ModalResponse = { alert in
            NSApp.activate(ignoringOtherApps: true)
            return alert.runModal()
        }
    ) -> Bool {
        guard mode == .keepRunning else { return true }
        let key = version.flatMap { $0.isEmpty ? nil : "keepRunningConfirmed.\($0)" }
        if let key, defaults.bool(forKey: key) { return true }

        let alert = NSAlert()
        alert.messageText = "合盖后电脑会继续运行"
        alert.informativeText = "此档位会阻止合盖和空闲自动休眠，电池供电时也生效。退出软件后设置仍会保留。放入背包前请切换到休眠或睡眠。"
        alert.addButton(withTitle: "确认开启")
        alert.addButton(withTitle: "取消").keyEquivalent = "\u{1b}"
        if key != nil {
            alert.showsSuppressionButton = true
            alert.suppressionButton?.title = "此版本不再提醒"
            alert.suppressionButton?.state = .on
        }
        guard present(alert) == .alertFirstButtonReturn else { return false }
        if let key, alert.suppressionButton?.state == .on {
            defaults.set(true, forKey: key)
        }
        return true
    }
}
