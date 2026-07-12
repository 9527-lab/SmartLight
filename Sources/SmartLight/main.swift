import AppKit
import ServiceManagement
import UserNotifications

final class SmartLightApp: NSObject, NSApplicationDelegate {
    private let settings = AppSettings()
    private lazy var logger = SmartLightLogger()
    private lazy var bridgeClient = BridgeClient(settings: settings, logger: logger)
    private lazy var lightController = BridgeLightController(bridgeClient: bridgeClient, logger: logger)
    private lazy var controller = SmartLightController(
        settings: settings,
        logger: logger,
        lightController: lightController
    )
    private lazy var configurationWindow = ConfigurationWindowController(
        client: bridgeClient,
        logger: logger,
        settings: settings
    )
    private var statusItem: NSStatusItem?
    private var authCheckTimer: Timer?
    private var lastKnownAuthValid = false

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.accessory)

        if Bundle.main.bundleIdentifier != nil {
            UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound]) { _, _ in }
        }

        controller.isConfigured = { [weak self] in
            guard let self else { return false }
            return self.settings.isAuthConfigured && self.settings.selectedDeviceDid != nil
        }
        configurationWindow.onStatusChanged = { [weak self] in
            self?.rebuildMenu()
        }

        lastKnownAuthValid = settings.isAuthConfigured
        controller.start()
        configureStatusItem()
        startPeriodicAuthCheck()

        logger.info("SmartLight started. Listening for macOS lock, unlock, display sleep and display wake events.")
    }

    func applicationWillTerminate(_ notification: Notification) {
        authCheckTimer?.invalidate()
        authCheckTimer = nil
        controller.stop()
        logger.info("SmartLight terminated.")
    }

    private func configureStatusItem() {
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        if let image = NSImage(systemSymbolName: "lightbulb", accessibilityDescription: "SmartLight") {
            image.isTemplate = true
            item.button?.image = image
        } else {
            item.button?.title = "SL"
        }
        item.button?.toolTip = "SmartLight"
        item.menu = makeMenu()
        statusItem = item
    }

    private func rebuildMenu() {
        statusItem?.menu = makeMenu()
    }

    private func makeMenu() -> NSMenu {
        let menu = NSMenu()

        let title = NSMenuItem(title: "SmartLight", action: nil, keyEquivalent: "")
        title.isEnabled = false
        menu.addItem(title)

        menu.addItem(NSMenuItem.separator())

        let enabledItem = NSMenuItem(
            title: "Enable listener",
            action: #selector(toggleEnabled),
            keyEquivalent: ""
        )
        enabledItem.target = self
        enabledItem.state = settings.isEnabled ? .on : .off
        enabledItem.isEnabled = settings.isAuthConfigured && settings.selectedDeviceDid != nil
        menu.addItem(enabledItem)

        let launchAtLoginItem = NSMenuItem(
            title: "Launch at login",
            action: #selector(toggleLaunchAtLogin),
            keyEquivalent: ""
        )
        launchAtLoginItem.target = self
        launchAtLoginItem.state = SMAppService.mainApp.status == .enabled ? .on : .off
        launchAtLoginItem.isEnabled = Bundle.main.bundleIdentifier != nil
        menu.addItem(launchAtLoginItem)

        let delayMenu = NSMenu()
        for delay in AppSettings.supportedDelays {
            let item = NSMenuItem(
                title: "\(delay) seconds",
                action: #selector(selectCloseDelay(_:)),
                keyEquivalent: ""
            )
            item.target = self
            item.representedObject = delay
            item.state = settings.closeDelaySeconds == delay ? .on : .off
            delayMenu.addItem(item)
        }

        let delayItem = NSMenuItem(title: "Close delay", action: nil, keyEquivalent: "")
        delayItem.submenu = delayMenu
        menu.addItem(delayItem)

        menu.addItem(NSMenuItem.separator())

        let configureItem = NSMenuItem(
            title: "Configure...",
            action: #selector(openConfiguration),
            keyEquivalent: ","
        )
        configureItem.target = self
        menu.addItem(configureItem)

        menu.addItem(NSMenuItem.separator())

        let simulateLockItem = NSMenuItem(
            title: "Simulate screen lock",
            action: #selector(simulateLock),
            keyEquivalent: ""
        )
        simulateLockItem.target = self
        menu.addItem(simulateLockItem)

        let simulateUnlockItem = NSMenuItem(
            title: "Simulate password unlock",
            action: #selector(simulateUnlock),
            keyEquivalent: ""
        )
        simulateUnlockItem.target = self
        menu.addItem(simulateUnlockItem)

        let simulateSleepItem = NSMenuItem(
            title: "Simulate display sleep",
            action: #selector(simulateDisplaySleep),
            keyEquivalent: ""
        )
        simulateSleepItem.target = self
        menu.addItem(simulateSleepItem)

        menu.addItem(NSMenuItem.separator())

        let openLogItem = NSMenuItem(
            title: "Open log file",
            action: #selector(openLogFile),
            keyEquivalent: ""
        )
        openLogItem.target = self
        menu.addItem(openLogItem)

        menu.addItem(NSMenuItem.separator())

        let quitItem = NSMenuItem(title: "Quit", action: #selector(quit), keyEquivalent: "q")
        quitItem.target = self
        menu.addItem(quitItem)

        return menu
    }

    private func startPeriodicAuthCheck() {
        authCheckTimer?.invalidate()
        authCheckTimer = Timer.scheduledTimer(withTimeInterval: 5 * 60, repeats: true) { [weak self] _ in
            self?.checkAndHandleAuthExpiry()
        }
    }

    private func checkAndHandleAuthExpiry() {
        let nowValid = settings.isAuthConfigured

        if lastKnownAuthValid && !nowValid {
            // Auth was valid but is now expired/invalid.
            DispatchQueue.main.async { [weak self] in
                self?.handleAuthExpired()
            }
        }

        lastKnownAuthValid = nowValid
    }

    private func handleAuthExpired() {
        guard settings.isEnabled else {
            rebuildMenu()
            return
        }

        logger.info("Auth session expired. Disabling listener and notifying user.")
        settings.isEnabled = false
        controller.cancelPendingOff(reason: "auth session expired")
        rebuildMenu()

        guard Bundle.main.bundleIdentifier != nil else {
            return
        }

        let content = UNMutableNotificationContent()
        content.title = "SmartLight"
        content.body = "Your Mijia sign-in has expired. The listener has been disabled. Open Configuration to sign in again."
        content.sound = .default
        let request = UNNotificationRequest(
            identifier: "com.smartlight.authExpired",
            content: content,
            trigger: nil
        )
        UNUserNotificationCenter.current().add(request)
    }

    @objc private func toggleLaunchAtLogin() {
        let shouldEnable = SMAppService.mainApp.status != .enabled
        do {
            if shouldEnable {
                try SMAppService.mainApp.register()
            } else {
                try SMAppService.mainApp.unregister()
            }
            logger.info("Launch at login \(shouldEnable ? "enabled" : "disabled").")
        } catch {
            logger.info("Launch at login toggle failed: \(error.localizedDescription)")
        }
        rebuildMenu()
    }

    @objc private func toggleEnabled() {
        if !settings.isEnabled {
            // Enabling the listener — verify account and device are configured.
            guard settings.isAuthConfigured else {
                let alert = NSAlert()
                alert.messageText = "Cannot Enable Listener"
                alert.informativeText = "Sign in to your Mijia account and select a monitor light in the configuration window first."
                alert.alertStyle = .warning
                alert.addButton(withTitle: "OK")
                alert.addButton(withTitle: "Open Configuration…")
                if alert.runModal() == .alertSecondButtonReturn {
                    configurationWindow.showWindow(nil)
                }
                return
            }
            guard settings.selectedDeviceDid != nil else {
                let alert = NSAlert()
                alert.messageText = "No Device Selected"
                alert.informativeText = "Select a monitor light in the configuration window before enabling the listener."
                alert.alertStyle = .warning
                alert.addButton(withTitle: "OK")
                alert.addButton(withTitle: "Open Configuration…")
                if alert.runModal() == .alertSecondButtonReturn {
                    configurationWindow.showWindow(nil)
                }
                return
            }
        }

        settings.isEnabled.toggle()
        logger.info("Listener \(settings.isEnabled ? "enabled" : "disabled") from menu.")
        if settings.isEnabled {
            controller.cancelPendingOff(reason: "listener enabled")
        } else {
            controller.cancelPendingOff(reason: "listener disabled")
        }
        rebuildMenu()
    }

    @objc private func selectCloseDelay(_ sender: NSMenuItem) {
        guard let delay = sender.representedObject as? Int else {
            return
        }

        settings.closeDelaySeconds = delay
        logger.info("Close delay changed to \(delay) seconds.")
        rebuildMenu()
    }

    @objc private func openConfiguration() {
        configurationWindow.showWindow(nil)
    }

    @objc private func simulateLock() {
        controller.handleScreenLocked(source: "menu simulation")
    }

    @objc private func simulateUnlock() {
        controller.handlePasswordUnlock(source: "menu simulation")
    }

    @objc private func simulateDisplaySleep() {
        controller.handleDisplaySleep(source: "menu simulation")
    }

    @objc private func openLogFile() {
        NSWorkspace.shared.open(logger.logFileURL)
    }

    @objc private func quit() {
        NSApp.terminate(nil)
    }
}

let app = NSApplication.shared
let delegate = SmartLightApp()
app.delegate = delegate
app.run()
