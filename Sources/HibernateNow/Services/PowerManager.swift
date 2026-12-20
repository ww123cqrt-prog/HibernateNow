import Foundation

@MainActor
final class PowerManager: ObservableObject {
    @Published private(set) var snapshot: PowerSnapshot?
    @Published private(set) var isApplying = false
    @Published private(set) var passwordlessEnabled = false
    @Published private(set) var isConfiguringAccess = false
    @Published var selectedMode: LidMode = .sleep {
        didSet { hasPendingSelection = snapshot?.matchesTarget(selectedMode) != true }
    }
    @Published var notice: String?
    @Published private var operationError: String?
    @Published private var failedMode: LidMode?
    var error: String? {
        if let operationError { return operationError }
        guard let failedMode else { return nil }
        return "“\(failedMode.title)”未生效，请核对上方配置或重新应用。"
    }

    // Writes invalidate earlier reads while they are suspended off the main actor.
    private var refreshID: UUID?

    private let readSettings: @MainActor () async throws -> PowerSnapshot
    private let applySettings: @MainActor (LidMode) async throws -> Void
    private let requestSleep: @MainActor () async throws -> Void
    private let readPasswordlessStatus: @MainActor () async -> Bool
    private let configurePasswordless: (Bool) throws -> Void
    // User intent must survive an unreadable snapshot without keeping stale displayed settings.
    private var hasPendingSelection = false

    init(
        readSettings: @escaping @MainActor () async throws -> PowerSnapshot = { try await Task.detached { try PowerSettingsClient().read() }.value },
        applySettings: @escaping @MainActor (LidMode) async throws -> Void = { mode in
            try await Task.detached { try PrivilegedPowerControl().apply(mode) }.value
        },
        requestSleep: @escaping @MainActor () async throws -> Void = { try await Task.detached { try PrivilegedPowerControl().sleepNow() }.value },
        readPasswordlessStatus: @escaping @MainActor () async -> Bool = { await Task.detached { PasswordlessPowerAccess().isEnabled }.value },
        configurePasswordless: @escaping (Bool) throws -> Void = { try PasswordlessPowerAccess().configure(enabled: $0) }
    ) {
        self.readSettings = readSettings
        self.applySettings = applySettings
        self.requestSleep = requestSleep
        self.readPasswordlessStatus = readPasswordlessStatus
        self.configurePasswordless = configurePasswordless
    }

    func refresh(preservingSelection: Bool = false) async {
        guard !isApplying && !isConfiguringAccess else { return }
        if preservingSelection && refreshID != nil { return }
        notice = nil
        let id = UUID()
        refreshID = id
        defer { if refreshID == id { refreshID = nil } }
        let choice = selectedMode
        let access = await readPasswordlessStatus()
        guard refreshID == id else { return }
        passwordlessEnabled = access
        do {
            let latest = try await readSettings()
            guard refreshID == id else { return }
            let keepPendingChoice = (preservingSelection || choice != selectedMode) && hasPendingSelection
            if let failedMode, latest.matchesTarget(failedMode) { self.failedMode = nil }
            snapshot = latest
            if !keepPendingChoice {
                selectedMode = latest.lidMode ?? .sleep
                hasPendingSelection = false
            } else {
                hasPendingSelection = !latest.matchesTarget(selectedMode)
            }
            operationError = nil
        } catch {
            guard refreshID == id else { return }
            snapshot = nil
            self.operationError = error.localizedDescription
        }
    }

    func apply(_ target: LidMode) async {
        guard !isApplying && !isConfiguringAccess else { return }
        refreshID = nil
        selectedMode = target
        notice = nil
        isApplying = true
        defer { isApplying = false }

        do {
            try await applySettings(target)
            let latest = try await readSettings()
            snapshot = latest
            guard latest.matchesTarget(target) else { throw PowerError.verificationFailed }
            hasPendingSelection = false
            failedMode = nil
            notice = "已应用“\(target.title)”设置。"
            operationError = nil
        } catch {
            failedMode = target
            notice = nil
            self.operationError = error.localizedDescription
            // A partial command may have changed a setting. Never retain a stale snapshot.
            snapshot = nil
            snapshot = try? await readSettings()
            if let snapshot {
                hasPendingSelection = !snapshot.matchesTarget(selectedMode)
                if snapshot.matchesTarget(target) { failedMode = nil }
            }
        }
    }

    func sleepNow() async {
        guard !isApplying && !isConfiguringAccess, snapshot?.sleepDisabled == false else { return }
        refreshID = nil
        isApplying = true
        defer { isApplying = false }
        do {
            try await requestSleep()
            operationError = nil
        } catch {
            self.operationError = error.localizedDescription
        }
    }

    func setPasswordlessEnabled(_ enabled: Bool) async {
        guard !isApplying && !isConfiguringAccess else { return }
        refreshID = nil
        isConfiguringAccess = true
        defer { isConfiguringAccess = false }
        notice = nil
        operationError = nil

        do {
            try configurePasswordless(enabled)
            passwordlessEnabled = await readPasswordlessStatus()
            guard passwordlessEnabled == enabled else {
                throw PowerError.accessConfigurationFailed("系统未确认所请求的免密权限，请刷新后重试")
            }
            notice = enabled ? "免密切换已启用。可在 Dock 图标上右键切换档位。" : "免密切换已关闭，当前电源档位保持原样。"
        } catch {
            passwordlessEnabled = await readPasswordlessStatus()
            self.operationError = error.localizedDescription
        }
    }
}
