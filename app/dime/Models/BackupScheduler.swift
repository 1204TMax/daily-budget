import BackgroundTasks
import CoreData
import Foundation
import UIKit

/// Personal fork: keeps one fresh ledger backup on the hub. The primary trigger is
/// the daily app open (the user records expenses every day); a network-bound
/// BGProcessingTask is only an opportunistic fallback, since iOS never guarantees
/// background launch times.
@MainActor
final class BackupScheduler: ObservableObject {
    static let shared = BackupScheduler()
    static let taskIdentifier = "com.example.personalbudget.backup"

    @Published private(set) var lastBackupDate: Date?
    @Published private(set) var lastResultText: String?
    @Published private(set) var isRunning = false
    @Published private(set) var needsReconnect = false

    private let defaults = UserDefaults.standard
    private static let lastSuccessKey = "deviceBackupLastSuccessAt"
    private static let autoEnabledKey = "deviceBackupAutoEnabled"
    /// Slightly under a day so opening the app once per day always refreshes.
    private let minimumInterval: TimeInterval = 20 * 60 * 60
    private var registered = false

    var autoEnabled: Bool {
        get { defaults.object(forKey: Self.autoEnabledKey) == nil ? true : defaults.bool(forKey: Self.autoEnabledKey) }
        set {
            defaults.set(newValue, forKey: Self.autoEnabledKey)
            if newValue { scheduleNextBackgroundRefresh(after: Date()) }
        }
    }

    /// Must run while the app is still launching so BGTaskScheduler accepts registration.
    func registerAtLaunch() {
        guard !registered else { return }
        registered = true
        loadPersistedState()
        BGTaskScheduler.shared.register(forTaskWithIdentifier: Self.taskIdentifier, using: nil) { [weak self] task in
            guard let processing = task as? BGProcessingTask else {
                task.setTaskCompleted(success: false)
                return
            }
            self?.handle(processing)
        }
        scheduleNextBackgroundRefresh(after: Date())
    }

    /// Called whenever the scene becomes active; silently refreshes once per interval.
    func checkAndRunIfNeeded() {
        guard autoEnabled, !isRunning else { return }
        if let last = lastBackupDate, Date().timeIntervalSince(last) < minimumInterval { return }
        Task { await self.runBackup(manual: false) }
    }

    /// Surfaces an external event (e.g. a restore) in the shared status line.
    func recordResult(_ text: String) {
        lastResultText = text
    }

    /// Manual runs skip the interval gate but still respect the switch.
    @discardableResult
    func runBackup(manual: Bool) async -> Bool {        guard !isRunning else { return false }
        isRunning = true
        defer { isRunning = false }
        needsReconnect = false
        do {
            let package = try DeviceBackup.build(
                container: DataController.shared.container,
                appVersion: Self.appVersion,
                build: Self.buildNumber
            )
            let client = DeviceBackupClient()
            let backupId = try await client.upload(package)
            let now = Date()
            lastBackupDate = now
            defaults.set(now.timeIntervalSince1970, forKey: Self.lastSuccessKey)
            let sizeText = ByteCountFormatter.string(fromByteCount: Int64(package.data.count), countStyle: .file)
            lastResultText = "已备份 \(sizeText)（编号 \(backupId)）"
            scheduleNextBackgroundRefresh(after: now)
            return true
        } catch {
            let failure = (error as? LocalizedError)?.errorDescription ?? "备份未完成，稍后会自动重试。"
            lastResultText = manual ? failure : "自动备份暂缓：\(failure)"
            needsReconnect = (error as? DeviceBackupClient.ClientError)?.needsReconnect ?? false
            return false
        }
    }

    // MARK: - Background task plumbing

    private func handle(_ task: BGProcessingTask) {
        scheduleNextBackgroundRefresh(after: Date())
        let work = Task { @MainActor [weak self] in
            let success = await self?.runBackup(manual: false) ?? false
            task.setTaskCompleted(success: success)
        }
        task.expirationHandler = {
            work.cancel()
        }
    }

    private func scheduleNextBackgroundRefresh(after date: Date) {
        guard autoEnabled else { return }
        let request = BGProcessingTaskRequest(identifier: Self.taskIdentifier)
        request.requiresNetworkConnectivity = true
        request.earliestBeginDate = date.addingTimeInterval(minimumInterval)
        try? BGTaskScheduler.shared.submit(request)
    }

    private func loadPersistedState() {
        let stored = defaults.double(forKey: Self.lastSuccessKey)
        lastBackupDate = stored > 0 ? Date(timeIntervalSince1970: stored) : nil
    }

    private static var appVersion: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0"
    }

    private static var buildNumber: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "0"
    }
}
