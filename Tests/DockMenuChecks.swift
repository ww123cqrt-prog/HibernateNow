import AppKit

@main
struct DockMenuChecks {
    @MainActor
    static func main() async {
        let sleep = PowerSnapshot(sleepDisabled: false, batteryHibernateMode: 3,
                                  acHibernateMode: 3, powerSource: "电池")
        var enabled = false
        var applied: LidMode?
        let manager = PowerManager(
            readSettings: { sleep }, applySettings: { applied = $0 }, requestSleep: {},
            readPasswordlessStatus: { enabled }, configurePasswordless: { enabled = $0 }
        )
        await manager.refresh()
        let delegate = AppDelegate()
        delegate.manager = manager
        let locked = delegate.applicationDockMenu(NSApplication.shared)!
        precondition(locked.items.prefix(3).allSatisfy { !$0.isEnabled })
        enabled = true
        await manager.refresh()
        let menu = delegate.applicationDockMenu(NSApplication.shared)!
        precondition(Array(menu.items.prefix(3).map(\.title)) == LidMode.allCases.map(\.title))
        precondition(menu.items.prefix(3).allSatisfy(\.isEnabled))
        precondition(menu.items[1].state == .on && menu.items[0].state == .off)
        precondition(applied == nil, "Opening the Dock menu must only read current settings")
        menu.performActionForItem(at: 1)
        for _ in 0..<100 where applied == nil { await Task.yield() }
        precondition(applied == .sleep, "The Dock menu must apply the chosen mode directly")
        let suite = "HibernateNow.confirmation." + UUID().uuidString
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }

        func confirm(_ version: String?, _ mode: LidMode = .keepRunning,
                     present: @MainActor (NSAlert) -> NSApplication.ModalResponse) -> Bool {
            KeepRunningConfirmation.confirm(mode, version: version,
                                            defaults: UserDefaults(suiteName: suite)!, present: present)
        }
        func unexpected(_ alert: NSAlert) -> NSApplication.ModalResponse {
            preconditionFailure("Unexpected keep-running prompt")
        }
        for mode in [LidMode.sleep, .hibernate] {
            precondition(confirm("1.0", mode, present: unexpected))
        }
        let cancelled = confirm("1.0") { alert in
            precondition(alert.suppressionButton?.state == .on)
            return .alertSecondButtonReturn
        }
        precondition(!cancelled)
        var shown = 0
        precondition(confirm("1.0") { alert in
            shown += 1
            alert.suppressionButton?.state = .off
            return .alertFirstButtonReturn
        })
        precondition(confirm("1.0") { _ in
            shown += 1
            return .alertFirstButtonReturn
        })
        precondition(shown == 2)
        precondition(confirm("1.0", present: unexpected))
        precondition(confirm("1.1") { _ in
            shown += 1
            return .alertFirstButtonReturn
        })
        precondition(shown == 3)
        precondition(confirm("1.1", present: unexpected))
        precondition(confirm("1.0", present: unexpected))
        precondition(!confirm(nil) { _ in .alertSecondButtonReturn })
        print("dock menu and per-version confirmation checks passed")
    }
}
