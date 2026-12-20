import Foundation

@main
struct PowerManagerChecks {
    @MainActor
    static func main() async {
        let hibernate = PowerSnapshot(
            sleepDisabled: false,
            batteryHibernateMode: 25,
            acHibernateMode: 25,
            powerSource: "电池"
        )
        let sleep = PowerSnapshot(
            sleepDisabled: false,
            batteryHibernateMode: 3,
            acHibernateMode: 3,
            powerSource: "电池"
        )
        let inconsistentKeepRunning = PowerSnapshot(
            sleepDisabled: true,
            batteryHibernateMode: 25,
            acHibernateMode: 25,
            powerSource: "电池"
        )

        var reads = 0
        let failedReadback = PowerManager(
            readSettings: {
                reads += 1
                if reads == 1 { return hibernate }
                throw PowerError.unreadableSettings
            },
            applySettings: { _ in },
            requestSleep: {}, readPasswordlessStatus: { false }
        )
        await failedReadback.refresh()
        failedReadback.selectedMode = .keepRunning
        await failedReadback.apply(failedReadback.selectedMode)
        precondition(failedReadback.snapshot == nil, "A failed readback must invalidate the old state")
        precondition(failedReadback.error?.contains("未作任何更改") == false)

        var current = hibernate
        let refreshed = PowerManager(
            readSettings: { current },
            applySettings: { _ in },
            requestSleep: {}, readPasswordlessStatus: { false }
        )
        await refreshed.refresh()
        refreshed.selectedMode = .hibernate
        await refreshed.apply(refreshed.selectedMode)
        precondition(refreshed.notice != nil)
        current = sleep
        await refreshed.refresh()
        precondition(refreshed.notice == nil, "Refresh must remove an obsolete success message")

        var readback = hibernate
        let strictVerification = PowerManager(
            readSettings: { readback },
            applySettings: { _ in readback = inconsistentKeepRunning },
            requestSleep: {}, readPasswordlessStatus: { false }
        )
        await strictVerification.refresh()
        strictVerification.selectedMode = .keepRunning
        await strictVerification.apply(strictVerification.selectedMode)
        precondition(strictVerification.notice == nil, "Mixed settings must not pass verification")
        precondition(strictVerification.error != nil)

        var afterPartialFailure = hibernate
        let partialWrite = PowerManager(
            readSettings: { afterPartialFailure },
            applySettings: { _ in
                afterPartialFailure = sleep
                throw PowerError.authorizationFailed("第二条命令失败")
            },
            requestSleep: {}, readPasswordlessStatus: { false }
        )
        await partialWrite.refresh()
        partialWrite.selectedMode = .sleep
        await partialWrite.apply(partialWrite.selectedMode)
        precondition(partialWrite.snapshot == sleep, "A partial write must show the actual readback")
        precondition(partialWrite.error != nil)
        precondition(partialWrite.notice == nil)

        var actual = PowerSnapshot(sleepDisabled: true, batteryHibernateMode: 3,
                                   acHibernateMode: 3, powerSource: "电池")
        var unreadable = false
        let failedSwitch = PowerManager(
            readSettings: {
                if unreadable { throw PowerError.unreadableSettings }
                return actual
            },
            applySettings: { _ in throw PowerError.verificationFailed },
            requestSleep: {}, readPasswordlessStatus: { true }
        )
        await failedSwitch.refresh()
        failedSwitch.selectedMode = .sleep
        await failedSwitch.apply(failedSwitch.selectedMode)
        await failedSwitch.refresh(preservingSelection: true)
        precondition(failedSwitch.error != nil && failedSwitch.selectedMode == .sleep,
                     "Automatic refresh must keep an unresolved failed switch visible")
        unreadable = true
        await failedSwitch.refresh(preservingSelection: true)
        unreadable = false
        await failedSwitch.refresh(preservingSelection: true)
        precondition(failedSwitch.error != nil && failedSwitch.snapshot == actual)
        actual = sleep
        await failedSwitch.refresh(preservingSelection: true)
        precondition(failedSwitch.error == nil && failedSwitch.snapshot == sleep)

        var pendingRead: CheckedContinuation<PowerSnapshot, Never>?
        var firstRead = true
        let overlapping = PowerManager(
            readSettings: {
                if firstRead {
                    firstRead = false
                    return await withCheckedContinuation { pendingRead = $0 }
                }
                return hibernate
            },
            applySettings: { _ in }, requestSleep: {}, readPasswordlessStatus: { true }
        )
        let oldRefresh = Task { await overlapping.refresh(preservingSelection: true) }
        while pendingRead == nil { await Task.yield() }
        await overlapping.apply(.hibernate)
        pendingRead?.resume(returning: sleep)
        await oldRefresh.value
        precondition(overlapping.snapshot == hibernate && overlapping.selectedMode == .hibernate,
                     "A late background read must not overwrite a verified switch")

        var currentOnReturn = hibernate
        let pendingChoice = PowerManager(
            readSettings: { currentOnReturn },
            applySettings: { _ in },
            requestSleep: {}, readPasswordlessStatus: { false }
        )
        await pendingChoice.refresh()
        pendingChoice.selectedMode = .keepRunning
        currentOnReturn = sleep
        await pendingChoice.refresh(preservingSelection: true)
        precondition(pendingChoice.snapshot == sleep, "Return must read the latest configuration")
        precondition(pendingChoice.selectedMode == .keepRunning, "Return must preserve a pending choice")

        var currentWithoutPendingChoice = hibernate
        let noPendingChoice = PowerManager(
            readSettings: { currentWithoutPendingChoice },
            applySettings: { _ in },
            requestSleep: {}, readPasswordlessStatus: { false }
        )
        await noPendingChoice.refresh()
        currentWithoutPendingChoice = sleep
        await noPendingChoice.refresh(preservingSelection: true)
        precondition(noPendingChoice.selectedMode == .sleep, "Return must sync when there is no pending choice")

        var recoveryReadFails = false
        let recoveringChoice = PowerManager(
            readSettings: {
                if recoveryReadFails { throw PowerError.unreadableSettings }
                return sleep
            },
            applySettings: { _ in }, requestSleep: {}, readPasswordlessStatus: { false }
        )
        await recoveringChoice.refresh()
        recoveringChoice.selectedMode = .hibernate
        recoveryReadFails = true
        await recoveringChoice.refresh(preservingSelection: true)
        precondition(recoveringChoice.snapshot == nil)
        recoveryReadFails = false
        await recoveringChoice.refresh(preservingSelection: true)
        precondition(recoveringChoice.snapshot == sleep)
        precondition(recoveringChoice.selectedMode == .hibernate,
                     "Read recovery must preserve an unapplied choice")

        var customOnReturn = PowerSnapshot(sleepDisabled: false, batteryHibernateMode: 3,
                                          acHibernateMode: 25, powerSource: "电池")
        let customChoice = PowerManager(
            readSettings: { customOnReturn }, applySettings: { _ in }, requestSleep: {},
            readPasswordlessStatus: { false }
        )
        await customChoice.refresh()
        customChoice.selectedMode = .keepRunning
        customOnReturn = sleep
        await customChoice.refresh(preservingSelection: true)
        precondition(customChoice.selectedMode == .keepRunning,
                     "An unrecognized configuration must not erase an unapplied choice")

        var startupReadFails = true
        let recoveredWithoutChoice = PowerManager(
            readSettings: {
                if startupReadFails { throw PowerError.unreadableSettings }
                return hibernate
            },
            applySettings: { _ in }, requestSleep: {}, readPasswordlessStatus: { false }
        )
        await recoveredWithoutChoice.refresh()
        startupReadFails = false
        await recoveredWithoutChoice.refresh(preservingSelection: true)
        precondition(recoveredWithoutChoice.selectedMode == .hibernate,
                     "Recovery with no user choice must follow the actual configuration")

        var enabled = false
        let accessManager = PowerManager(
            readSettings: { sleep }, applySettings: { _ in }, requestSleep: {},
            readPasswordlessStatus: { enabled },
            configurePasswordless: { enabled = $0 }
        )
        await accessManager.refresh()
        await accessManager.setPasswordlessEnabled(true)
        precondition(accessManager.passwordlessEnabled && accessManager.error == nil)
        precondition(accessManager.snapshot == sleep, "Permission setup must not change the power mode")
        await accessManager.setPasswordlessEnabled(false)
        precondition(!accessManager.passwordlessEnabled)

        let cancelledAccess = PowerManager(
            readSettings: { sleep }, applySettings: { _ in }, requestSleep: {},
            readPasswordlessStatus: { false },
            configurePasswordless: { _ in throw PowerError.accessConfigurationFailed("已取消") }
        )
        await cancelledAccess.refresh()
        await cancelledAccess.setPasswordlessEnabled(true)
        precondition(!cancelledAccess.passwordlessEnabled && cancelledAccess.error != nil)
        precondition(cancelledAccess.notice == nil && !cancelledAccess.isConfiguringAccess)

        let failedAccessVerification = PowerManager(
            readSettings: { sleep }, applySettings: { _ in }, requestSleep: {},
            readPasswordlessStatus: { false }, configurePasswordless: { _ in }
        )
        await failedAccessVerification.refresh()
        await failedAccessVerification.setPasswordlessEnabled(true)
        precondition(!failedAccessVerification.passwordlessEnabled && failedAccessVerification.error != nil,
                     "Configuration must not be declared successful until no-password access is verified")

        print("power manager checks passed")
    }
}
