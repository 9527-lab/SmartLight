import AppKit
import Foundation

final class SmartLightController {
    private let settings: AppSettings
    private let logger: SmartLightLogger
    private let lightController: LightController
    private var isScreenLocked = false
    private var pendingOffWorkItem: DispatchWorkItem?
    private var lastUnlockAt: Date?
    private var lastLockAt: Date?

    /// Called before any light action; when false the action is skipped.
    var isConfigured: (() -> Bool)?

    init(settings: AppSettings, logger: SmartLightLogger, lightController: LightController) {
        self.settings = settings
        self.logger = logger
        self.lightController = lightController
    }

    func start() {
        let distributedCenter = DistributedNotificationCenter.default()
        distributedCenter.addObserver(
            self,
            selector: #selector(screenDidLock(_:)),
            name: Notification.Name("com.apple.screenIsLocked"),
            object: nil
        )
        distributedCenter.addObserver(
            self,
            selector: #selector(screenDidUnlock(_:)),
            name: Notification.Name("com.apple.screenIsUnlocked"),
            object: nil
        )

        let workspaceCenter = NSWorkspace.shared.notificationCenter
        workspaceCenter.addObserver(
            self,
            selector: #selector(sessionDidResignActive(_:)),
            name: NSWorkspace.sessionDidResignActiveNotification,
            object: nil
        )
        workspaceCenter.addObserver(
            self,
            selector: #selector(sessionDidBecomeActive(_:)),
            name: NSWorkspace.sessionDidBecomeActiveNotification,
            object: nil
        )
        workspaceCenter.addObserver(
            self,
            selector: #selector(displayDidSleep(_:)),
            name: NSWorkspace.screensDidSleepNotification,
            object: nil
        )
        workspaceCenter.addObserver(
            self,
            selector: #selector(displayDidWake(_:)),
            name: NSWorkspace.screensDidWakeNotification,
            object: nil
        )
        workspaceCenter.addObserver(
            self,
            selector: #selector(systemWillSleep(_:)),
            name: NSWorkspace.willSleepNotification,
            object: nil
        )
        workspaceCenter.addObserver(
            self,
            selector: #selector(systemDidWake(_:)),
            name: NSWorkspace.didWakeNotification,
            object: nil
        )
    }

    func stop() {
        DistributedNotificationCenter.default().removeObserver(self)
        NSWorkspace.shared.notificationCenter.removeObserver(self)
        cancelPendingOff(reason: "application stopping")
    }

    func handleScreenLocked(source: String) {
        guard settings.isEnabled else {
            logger.info("Ignored screen lock from \(source) because listener is disabled.")
            return
        }

        guard isConfigured?() == true else {
            logger.info("Ignored screen lock from \(source) because account or device is not configured.")
            return
        }

        if isRecentDuplicate(of: lastLockAt) {
            logger.info("Ignored duplicate screen lock from \(source).")
            return
        }

        lastLockAt = Date()
        isScreenLocked = true
        logger.info("Screen locked detected from \(source).")
        scheduleLightOff(reason: "screen locked")
    }

    func handlePasswordUnlock(source: String) {
        guard settings.isEnabled else {
            logger.info("Ignored password unlock from \(source) because listener is disabled.")
            return
        }

        guard isConfigured?() == true else {
            logger.info("Ignored password unlock from \(source) because account or device is not configured.")
            return
        }

        if isRecentDuplicate(of: lastUnlockAt) {
            logger.info("Ignored duplicate password unlock from \(source).")
            return
        }

        lastUnlockAt = Date()
        isScreenLocked = false
        cancelPendingOff(reason: "password unlock")
        turnLightOn(reason: "password unlock", source: source)
    }

    func handleDisplaySleep(source: String) {
        guard settings.isEnabled else {
            logger.info("Ignored display sleep from \(source) because listener is disabled.")
            return
        }

        guard isConfigured?() == true else {
            logger.info("Ignored display sleep from \(source) because account or device is not configured.")
            return
        }

        logger.info("Display sleep detected from \(source).")
        scheduleLightOff(reason: isScreenLocked ? "locked display slept" : "display slept")
    }

    func handleDisplayWake(source: String) {
        guard settings.isEnabled else {
            logger.info("Ignored display wake from \(source) because listener is disabled.")
            return
        }

        guard isConfigured?() == true else {
            logger.info("Ignored display wake from \(source) because account or device is not configured.")
            return
        }

        logger.info("Display wake detected from \(source). Waiting for password unlock before turning light on.")
    }

    func cancelPendingOff(reason: String) {
        guard pendingOffWorkItem != nil else {
            return
        }

        pendingOffWorkItem?.cancel()
        pendingOffWorkItem = nil
        logger.info("Cancelled pending light-off action because \(reason).")
    }

    private func scheduleLightOff(reason: String) {
        cancelPendingOff(reason: "a new light-off action was scheduled")

        let delay = settings.closeDelaySeconds
        let workItem = DispatchWorkItem { [weak self] in
            self?.turnLightOff(reason: reason)
        }

        pendingOffWorkItem = workItem
        DispatchQueue.main.asyncAfter(deadline: .now() + .seconds(delay), execute: workItem)

        logger.info("Scheduled light-off action in \(delay) seconds because \(reason).")
    }

    private func turnLightOn(reason: String, source: String) {
        guard isConfigured?() == true else {
            logger.info("Skipped light-on because account or device is not configured.")
            return
        }
        lightController.turnOn(reason: "\(reason), source=\(source)") { _ in }
    }

    private func turnLightOff(reason: String) {
        guard isConfigured?() == true else {
            logger.info("Skipped light-off because account or device is not configured.")
            return
        }
        pendingOffWorkItem = nil
        lightController.turnOff(reason: reason) { _ in }
    }

    private func isRecentDuplicate(of date: Date?) -> Bool {
        guard let date else {
            return false
        }

        return Date().timeIntervalSince(date) < 1.5
    }

    @objc private func screenDidLock(_ notification: Notification) {
        handleScreenLocked(source: "DistributedNotificationCenter com.apple.screenIsLocked")
    }

    @objc private func screenDidUnlock(_ notification: Notification) {
        handlePasswordUnlock(source: "DistributedNotificationCenter com.apple.screenIsUnlocked")
    }

    @objc private func sessionDidResignActive(_ notification: Notification) {
        handleScreenLocked(source: "NSWorkspace.sessionDidResignActive")
    }

    @objc private func sessionDidBecomeActive(_ notification: Notification) {
        handlePasswordUnlock(source: "NSWorkspace.sessionDidBecomeActive")
    }

    @objc private func displayDidSleep(_ notification: Notification) {
        handleDisplaySleep(source: "NSWorkspace.screensDidSleep")
    }

    @objc private func displayDidWake(_ notification: Notification) {
        handleDisplayWake(source: "NSWorkspace.screensDidWake")
    }

    @objc private func systemWillSleep(_ notification: Notification) {
        handleDisplaySleep(source: "NSWorkspace.willSleep")
    }

    @objc private func systemDidWake(_ notification: Notification) {
        handleDisplayWake(source: "NSWorkspace.didWake")
    }
}
