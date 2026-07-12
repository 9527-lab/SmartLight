import AppKit

final class ConfigurationWindowController: NSWindowController, NSWindowDelegate {
    private let client: BridgeClient
    private let logger: SmartLightLogger
    private let settings: AppSettings

    private var devices: [BridgeDevice] = []
    private var selectedDeviceID: String?
    private var tokenIsValid = false
    private var isBusy = false
    private var loginPollTimer: Timer?
    private var currentQRURL: URL?

    /// Called whenever the signed-in state or selected device changes.
    var onStatusChanged: (() -> Void)?

    private let tokenStatusLabel = NSTextField(labelWithString: "Checking")
    private let userLabel = NSTextField(labelWithString: "User -")
    private let selectedDeviceLabel = NSTextField(labelWithString: "")
    private let messageLabel = NSTextField(labelWithString: "")
    private let qrInstructionLabel = NSTextField(labelWithString: "")
    private let qrImageView = NSImageView()
    private let devicePopup = NSPopUpButton(frame: .zero, pullsDown: false)

    private let closeButton = NSButton(title: "", target: nil, action: nil)
    private let refreshButton = NSButton(title: "Refresh", target: nil, action: nil)
    private let startLoginButton = NSButton(title: "Login", target: nil, action: nil)
    private let deleteAuthButton = NSButton(title: "Reset", target: nil, action: nil)
    private let reloadDevicesButton = NSButton(title: "Reload", target: nil, action: nil)
    private let saveDeviceButton = NSButton(title: "Save", target: nil, action: nil)

    init(client: BridgeClient, logger: SmartLightLogger, settings: AppSettings) {
        self.client = client
        self.logger = logger
        self.settings = settings

        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 760, height: 520),
            styleMask: [.borderless],
            backing: .buffered,
            defer: false
        )
        window.title = "SmartLight Settings"
        window.backgroundColor = .clear
        window.isOpaque = false
        window.hasShadow = true
        window.isMovableByWindowBackground = true
        window.center()
        window.isReleasedWhenClosed = false

        super.init(window: window)
        window.delegate = self
        buildUI()
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func showWindow(_ sender: Any?) {
        super.showWindow(sender)
        window?.makeKeyAndOrderFront(sender)
        NSApp.activate(ignoringOtherApps: true)
        refreshStatus(refreshToken: true, refreshDevices: false)
    }

    override func close() {
        stopLoginPolling()
        super.close()
    }

    func windowWillClose(_ notification: Notification) {
        stopLoginPolling()
        onStatusChanged?()
    }

    private func buildUI() {
        guard let contentView = window?.contentView else {
            return
        }

        let background = SettingsBackgroundView()
        background.translatesAutoresizingMaskIntoConstraints = false
        contentView.addSubview(background)

        let root = NSStackView()
        root.orientation = .vertical
        root.alignment = .centerX
        root.spacing = 18
        root.edgeInsets = NSEdgeInsets(top: 22, left: 22, bottom: 22, right: 22)
        root.translatesAutoresizingMaskIntoConstraints = false
        background.addSubview(root)

        NSLayoutConstraint.activate([
            background.leadingAnchor.constraint(equalTo: contentView.leadingAnchor),
            background.trailingAnchor.constraint(equalTo: contentView.trailingAnchor),
            background.topAnchor.constraint(equalTo: contentView.topAnchor),
            background.bottomAnchor.constraint(equalTo: contentView.bottomAnchor),
            root.leadingAnchor.constraint(equalTo: background.leadingAnchor),
            root.trailingAnchor.constraint(equalTo: background.trailingAnchor),
            root.topAnchor.constraint(equalTo: background.topAnchor),
            root.bottomAnchor.constraint(lessThanOrEqualTo: background.bottomAnchor)
        ])

        root.addArrangedSubview(topControls())

        let columns = horizontalStack([accountCard(), deviceCard()], spacing: 18)
        columns.alignment = .top
        root.addArrangedSubview(columns)

        messageLabel.font = .systemFont(ofSize: 12, weight: .medium)
        messageLabel.textColor = NSColor.labelColor.withAlphaComponent(0.72)
        messageLabel.alignment = .center
        messageLabel.lineBreakMode = .byWordWrapping
        messageLabel.maximumNumberOfLines = 2

        let messageCapsule = capsule(messageLabel)
        NSLayoutConstraint.activate([
            messageCapsule.widthAnchor.constraint(equalToConstant: 700),
            messageCapsule.heightAnchor.constraint(greaterThanOrEqualToConstant: 38)
        ])
        root.addArrangedSubview(messageCapsule)

        configureButtons()
        configureInitialState()
    }

    private func topControls() -> NSView {
        closeButton.bezelStyle = .inline
        closeButton.isBordered = false
        closeButton.toolTip = "Close"
        applySymbol("xmark.circle.fill", to: closeButton)

        let spacer = NSView()
        spacer.setContentHuggingPriority(.defaultLow, for: .horizontal)

        let stack = horizontalStack([spacer, closeButton], spacing: 8)
        stack.widthAnchor.constraint(equalToConstant: 704).isActive = true
        return stack
    }

    private func accountCard() -> NSView {
        tokenStatusLabel.font = .systemFont(ofSize: 18, weight: .semibold)
        userLabel.font = .systemFont(ofSize: 12, weight: .medium)
        userLabel.textColor = .secondaryLabelColor

        qrImageView.imageScaling = .scaleProportionallyUpOrDown
        qrImageView.wantsLayer = true
        qrImageView.layer?.cornerRadius = 16
        qrImageView.layer?.backgroundColor = NSColor.white.withAlphaComponent(0.88).cgColor
        qrImageView.layer?.borderColor = NSColor.white.withAlphaComponent(0.95).cgColor
        qrImageView.layer?.borderWidth = 0.5
        qrImageView.widthAnchor.constraint(equalToConstant: 172).isActive = true
        qrImageView.heightAnchor.constraint(equalToConstant: 172).isActive = true

        qrInstructionLabel.font = .systemFont(ofSize: 12, weight: .medium)
        qrInstructionLabel.textColor = .secondaryLabelColor
        qrInstructionLabel.alignment = .center
        qrInstructionLabel.lineBreakMode = .byWordWrapping
        qrInstructionLabel.maximumNumberOfLines = 3
        qrInstructionLabel.widthAnchor.constraint(equalToConstant: 260).isActive = true

        let qrStack = verticalStack([qrImageView, qrInstructionLabel], spacing: 10)
        qrStack.alignment = .centerX

        let buttonRow = horizontalStack([refreshButton, startLoginButton, deleteAuthButton], spacing: 8)
        let content = verticalStack([
            smallCaption("Account"),
            tokenStatusLabel,
            userLabel,
            subtleDivider(width: 286),
            qrStack,
            buttonRow
        ], spacing: 12)
        content.alignment = .centerX

        return card(content, width: 326, height: 386)
    }

    private func deviceCard() -> NSView {
        selectedDeviceLabel.font = .systemFont(ofSize: 13, weight: .medium)
        selectedDeviceLabel.textColor = .secondaryLabelColor
        selectedDeviceLabel.lineBreakMode = .byWordWrapping
        selectedDeviceLabel.maximumNumberOfLines = 2
        selectedDeviceLabel.widthAnchor.constraint(equalToConstant: 320).isActive = true

        devicePopup.widthAnchor.constraint(equalToConstant: 320).isActive = true

        let buttonRow = horizontalStack([reloadDevicesButton, saveDeviceButton], spacing: 8)
        let content = verticalStack([
            smallCaption("Monitor Light"),
            selectedDeviceLabel,
            devicePopup,
            buttonRow
        ], spacing: 14)
        content.alignment = .leading

        return card(content, width: 358, height: 386)
    }

    private func card(_ content: NSView, width: CGFloat, height: CGFloat) -> NSView {
        let box = NSView()
        box.wantsLayer = true
        box.layer?.backgroundColor = NSColor.white.withAlphaComponent(0.62).cgColor
        box.layer?.borderColor = NSColor.white.withAlphaComponent(0.88).cgColor
        box.layer?.borderWidth = 0.5
        box.layer?.cornerRadius = 18
        box.layer?.shadowColor = NSColor.black.cgColor
        box.layer?.shadowOpacity = 0.12
        box.layer?.shadowRadius = 22
        box.layer?.shadowOffset = CGSize(width: 0, height: -10)
        box.translatesAutoresizingMaskIntoConstraints = false
        box.addSubview(content)
        content.translatesAutoresizingMaskIntoConstraints = false

        NSLayoutConstraint.activate([
            box.widthAnchor.constraint(equalToConstant: width),
            box.heightAnchor.constraint(equalToConstant: height),
            content.leadingAnchor.constraint(equalTo: box.leadingAnchor, constant: 18),
            content.trailingAnchor.constraint(equalTo: box.trailingAnchor, constant: -18),
            content.topAnchor.constraint(equalTo: box.topAnchor, constant: 18),
            content.bottomAnchor.constraint(lessThanOrEqualTo: box.bottomAnchor, constant: -18)
        ])

        return box
    }

    private func capsule(_ view: NSView) -> NSView {
        let box = NSView()
        box.wantsLayer = true
        box.layer?.backgroundColor = NSColor.white.withAlphaComponent(0.42).cgColor
        box.layer?.borderColor = NSColor.white.withAlphaComponent(0.72).cgColor
        box.layer?.borderWidth = 0.5
        box.layer?.cornerRadius = 19
        box.translatesAutoresizingMaskIntoConstraints = false
        box.addSubview(view)
        view.translatesAutoresizingMaskIntoConstraints = false

        NSLayoutConstraint.activate([
            view.leadingAnchor.constraint(equalTo: box.leadingAnchor, constant: 18),
            view.trailingAnchor.constraint(equalTo: box.trailingAnchor, constant: -18),
            view.centerYAnchor.constraint(equalTo: box.centerYAnchor)
        ])

        return box
    }

    private func smallCaption(_ text: String) -> NSTextField {
        let label = NSTextField(labelWithString: text.uppercased())
        label.font = .systemFont(ofSize: 11, weight: .semibold)
        label.textColor = NSColor.labelColor.withAlphaComponent(0.50)
        return label
    }

    private func quietHint(_ text: String) -> NSTextField {
        let label = NSTextField(labelWithString: text)
        label.font = .systemFont(ofSize: 12)
        label.textColor = .tertiaryLabelColor
        label.lineBreakMode = .byWordWrapping
        label.maximumNumberOfLines = 4
        label.widthAnchor.constraint(equalToConstant: 320).isActive = true
        return label
    }

    private func subtleDivider(width: CGFloat) -> NSView {
        let view = NSView()
        view.wantsLayer = true
        view.layer?.backgroundColor = NSColor.separatorColor.withAlphaComponent(0.35).cgColor
        view.widthAnchor.constraint(equalToConstant: width).isActive = true
        view.heightAnchor.constraint(equalToConstant: 0.5).isActive = true
        return view
    }

    private func configureButtons() {
        closeButton.target = self
        closeButton.action = #selector(closeWindow)
        refreshButton.target = self
        refreshButton.action = #selector(refreshButtonClicked)
        startLoginButton.target = self
        startLoginButton.action = #selector(startLoginClicked)
        deleteAuthButton.target = self
        deleteAuthButton.action = #selector(deleteAuthClicked)
        reloadDevicesButton.target = self
        reloadDevicesButton.action = #selector(reloadDevicesClicked)
        saveDeviceButton.target = self
        saveDeviceButton.action = #selector(saveDeviceClicked)
        devicePopup.target = self
        devicePopup.action = #selector(deviceSelectionChanged)

        applySymbol("arrow.clockwise", to: refreshButton)
        applySymbol("person.crop.circle.badge.plus", to: startLoginButton)
        applySymbol("trash", to: deleteAuthButton)
        applySymbol("externaldrive.connected.to.line.below", to: reloadDevicesButton)
        applySymbol("checkmark.circle", to: saveDeviceButton)
    }

    private func configureInitialState() {
        styleUtilityButtons()
        devicePopup.removeAllItems()
        devicePopup.addItem(withTitle: "Sign in to load devices")
        qrImageView.isHidden = true
        qrInstructionLabel.stringValue = ""
        selectedDeviceLabel.stringValue = ""
        setMessage("Ready.")
        updateControlStates()
    }

    private func styleUtilityButtons() {
        [refreshButton, startLoginButton, deleteAuthButton, reloadDevicesButton, saveDeviceButton].forEach { button in
            button.bezelStyle = .rounded
            button.controlSize = .regular
            button.font = .systemFont(ofSize: 12, weight: .medium)
        }
        startLoginButton.contentTintColor = NSColor.systemTeal
        saveDeviceButton.contentTintColor = NSColor.systemMint
    }

    private func horizontalStack(_ views: [NSView], spacing: CGFloat) -> NSStackView {
        let stack = NSStackView(views: views)
        stack.orientation = .horizontal
        stack.alignment = .centerY
        stack.spacing = spacing
        return stack
    }

    private func verticalStack(_ views: [NSView], spacing: CGFloat) -> NSStackView {
        let stack = NSStackView(views: views)
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = spacing
        return stack
    }

    private func applySymbol(_ name: String, to button: NSButton) {
        guard let image = NSImage(systemSymbolName: name, accessibilityDescription: button.title) else {
            return
        }
        image.isTemplate = true
        button.image = image
        button.imagePosition = .imageLeading
    }

    @objc private func closeWindow() {
        close()
    }

    @objc private func refreshButtonClicked() {
        refreshStatus(refreshToken: true, refreshDevices: true)
    }

    @objc private func startLoginClicked() {
        setBusy(true, message: "Checking sign-in status...")
        client.status(refresh: true) { [weak self] result in
            guard let self else {
                return
            }

            switch result {
            case .success(let status):
                self.apply(status: status)
                if status.tokenValid {
                    self.setBusy(false)
                    self.setMessage("Already signed in. No login is needed.")
                } else {
                    self.beginQRLogin()
                }
            case .failure:
                self.beginQRLogin()
            }
        }
    }

    private func beginQRLogin() {
        setBusy(true, message: "Generating QR code...")
        client.startLogin { [weak self] result in
            guard let self else {
                return
            }
            self.setBusy(false)

            switch result {
            case .success(let session):
                self.handleLoginSession(session)
                if session.state == "scan_required" {
                    self.startLoginPolling()
                    self.setMessage("Use the Mijia app to scan the QR code.")
                } else {
                    self.setMessage("Token is already valid.")
                    self.refreshStatus(refreshToken: true, refreshDevices: true)
                }
            case .failure(let error):
                self.setError(error)
            }
        }
    }

    @objc private func reloadDevicesClicked() {
        loadDevices(refreshCache: true)
    }

    @objc private func deviceSelectionChanged() {
        updateControlStates()
    }

    @objc private func deleteAuthClicked() {
        let alert = NSAlert()
        alert.messageText = "Delete auth.json?"
        alert.informativeText = "This removes the saved Mijia sign-in token so you can test the QR login flow again."
        alert.alertStyle = .warning
        alert.addButton(withTitle: "Delete")
        alert.addButton(withTitle: "Cancel")

        guard alert.runModal() == .alertFirstButtonReturn else {
            return
        }

        stopLoginPolling()
        currentQRURL = nil
        tokenIsValid = false
        removeAuthFiles()
        devices = []
        selectedDeviceID = nil
        devicePopup.removeAllItems()
        devicePopup.addItem(withTitle: "Sign in to load devices")
        qrImageView.image = nil
        qrImageView.isHidden = true
        qrInstructionLabel.stringValue = ""
        tokenStatusLabel.stringValue = "Not signed in"
        tokenStatusLabel.textColor = NSColor.labelColor
        userLabel.stringValue = "User -"
        selectedDeviceLabel.stringValue = ""
        updateControlStates()
        onStatusChanged?()
        setMessage("Deleted auth file. Click Login to test QR sign-in.")
    }

    @objc private func saveDeviceClicked() {
        let index = devicePopup.indexOfSelectedItem - 1
        guard devices.indices.contains(index) else {
            setMessage("Choose a device first.")
            return
        }

        let device = devices[index]
        selectedDeviceID = device.did
        setBusy(true, message: "Saving monitor light...")
        client.selectDevice(did: device.did) { [weak self] result in
            guard let self else {
                return
            }
            self.setBusy(false)

            switch result {
            case .success(let status):
                self.apply(status: status)
                self.selectSavedDeviceIfAvailable()
                self.setMessage("Saved monitor light: \(device.name)")
            case .failure(let error):
                self.setError(error)
            }
        }
    }

    private func refreshStatus(refreshToken: Bool, refreshDevices: Bool) {
        setBusy(true, message: "Refreshing sign-in status...")
        client.status(refresh: refreshToken) { [weak self] result in
            guard let self else {
                return
            }
            self.setBusy(false)

            switch result {
            case .success(let status):
                self.apply(status: status)
                if status.tokenValid {
                    self.setMessage("Signed in.")
                    self.loadDevices(refreshCache: refreshDevices)
                } else if status.authExists {
                    self.clearDeviceSelectionForSignedOutState()
                    self.setMessage("Sign-in expired. Click Login to continue.")
                } else {
                    self.clearDeviceSelectionForSignedOutState()
                    self.setMessage("Not signed in. Click Login to sign in.")
                }
            case .failure(let error):
                self.clearDeviceSelectionForSignedOutState()
                self.setError(error)
            }
        }
    }

    private func loadDevices(refreshCache: Bool) {
        guard tokenIsValid else {
            clearDeviceSelectionForSignedOutState()
            return
        }

        setBusy(true, message: refreshCache ? "Refreshing devices..." : "Loading cached devices...")
        client.devices(refresh: refreshCache) { [weak self] result in
            guard let self else {
                return
            }
            self.setBusy(false)

            switch result {
            case .success(let devices):
                self.devices = devices
                self.rebuildDevicePopup()
                let matched = self.selectSavedDeviceIfAvailable()
                self.saveDeviceButton.isEnabled = false
                if devices.isEmpty {
                    self.setMessage("No devices were found.")
                } else if self.selectedDeviceID != nil && !matched {
                    self.selectedDeviceLabel.stringValue = "Saved light is not available in this account."
                    self.setMessage("Loaded \(devices.count) devices. The saved did was not found.")
                } else {
                    self.setMessage("Loaded \(devices.count) devices.")
                }
            case .failure(let error):
                self.setError(error)
            }
        }
    }

    private func rebuildDevicePopup() {
        devicePopup.removeAllItems()
        devicePopup.addItem(withTitle: "Choose a monitor light...")
        devicePopup.menu?.items.first?.isEnabled = false
        devicePopup.addItems(withTitles: devices.map(\.displayName))
        devicePopup.selectItem(at: 0)
    }

    @discardableResult
    private func selectSavedDeviceIfAvailable() -> Bool {
        guard let selectedDeviceID,
              let index = devices.firstIndex(where: { $0.did == selectedDeviceID }) else {
            if tokenIsValid {
                devicePopup.selectItem(at: 0)
            }
            return false
        }
        devicePopup.selectItem(at: index + 1)
        selectedDeviceLabel.stringValue = "Selected: \(devices[index].name)"
        return true
    }

    private func handleLoginSession(_ session: BridgeLoginSession) {
        currentQRURL = session.qrURL ?? session.loginURL
        updateControlStates()

        if let currentQRURL {
            qrInstructionLabel.stringValue = "Scan with the Mijia app. If it expires, click Login to refresh."
            loadQRImage(from: currentQRURL)
        } else {
            qrImageView.image = nil
            qrImageView.isHidden = true
            qrInstructionLabel.stringValue = "QR code could not be generated. Click Login to try again."
        }
    }

    private func loadQRImage(from url: URL) {
        qrImageView.isHidden = false
        qrImageView.image = nil

        URLSession.shared.dataTask(with: url) { [weak self] data, _, _ in
            guard let self else {
                return
            }
            let image = data.flatMap(NSImage.init(data:))
            DispatchQueue.main.async {
                self.qrImageView.image = image
                if image == nil {
                    self.qrImageView.isHidden = true
                }
            }
        }.resume()
    }

    private func startLoginPolling() {
        stopLoginPolling()
        loginPollTimer = Timer.scheduledTimer(withTimeInterval: 3, repeats: true) { [weak self] _ in
            self?.pollLoginOnce()
        }
        pollLoginOnce()
    }

    private func pollLoginOnce() {
        client.pollLogin { [weak self] result in
            guard let self else {
                return
            }

            switch result {
            case .success(let session):
                if session.state == "authenticated" {
                    self.stopLoginPolling()
                    self.currentQRURL = nil
                    self.qrImageView.image = nil
                    self.qrImageView.isHidden = true
                    self.qrInstructionLabel.stringValue = "Sign-in complete."
                    self.setMessage("Signed in. Refreshing devices...")
                    self.refreshStatus(refreshToken: true, refreshDevices: true)
                } else {
                    self.setMessage("Waiting for QR confirmation...")
                }
            case .failure(let error):
                self.stopLoginPolling()
                self.currentQRURL = nil
                self.qrImageView.image = nil
                self.qrImageView.isHidden = true
                self.qrInstructionLabel.stringValue = "QR code expired. Click Login to refresh."
                self.setError(error)
            }
        }
    }

    private func stopLoginPolling() {
        loginPollTimer?.invalidate()
        loginPollTimer = nil
    }

    private func apply(status: BridgeStatus) {
        selectedDeviceID = status.selectedDeviceID
        tokenIsValid = status.tokenValid
        if status.tokenValid {
            tokenStatusLabel.stringValue = "Signed in"
            tokenStatusLabel.textColor = NSColor.systemGreen
        } else if status.authExists {
            tokenStatusLabel.stringValue = "Session expired"
            tokenStatusLabel.textColor = NSColor.systemOrange
        } else {
            tokenStatusLabel.stringValue = "Not signed in"
            tokenStatusLabel.textColor = NSColor.labelColor
        }
        userLabel.stringValue = status.userID.map { "User \($0)" } ?? "User -"

        if status.tokenValid {
            currentQRURL = nil
            qrImageView.image = nil
            qrImageView.isHidden = true
            qrInstructionLabel.stringValue = ""
            selectedDeviceLabel.stringValue = status.selectedDeviceID == nil ? "No monitor light selected." : status.selectedDeviceDisplayText
        } else {
            selectedDeviceLabel.stringValue = ""
        }
        updateControlStates()
        onStatusChanged?()
    }

    private func clearDeviceSelectionForSignedOutState() {
        devices = []
        selectedDeviceLabel.stringValue = ""
        devicePopup.removeAllItems()
        devicePopup.addItem(withTitle: "Sign in to load devices")
        updateControlStates()
        onStatusChanged?()
    }

    private func setBusy(_ busy: Bool, message: String? = nil) {
        isBusy = busy
        updateControlStates()
        if let message {
            setMessage(message)
        }
    }

    private func updateControlStates() {
        refreshButton.isEnabled = !isBusy && tokenIsValid
        startLoginButton.isEnabled = !isBusy && !tokenIsValid
        deleteAuthButton.isEnabled = !isBusy && FileManager.default.fileExists(atPath: settings.authPath)
        reloadDevicesButton.isEnabled = !isBusy && tokenIsValid
        let selectedPopupIndex = devicePopup.indexOfSelectedItem - 1
        saveDeviceButton.isEnabled = !isBusy && tokenIsValid && devices.indices.contains(selectedPopupIndex)
    }

    private func removeAuthFiles() {
        let authURL = URL(fileURLWithPath: settings.authPath)
        let loginStateURL = authURL
            .deletingLastPathComponent()
            .appendingPathComponent("login_state.json")

        for url in [authURL, loginStateURL] {
            do {
                if FileManager.default.fileExists(atPath: url.path) {
                    try FileManager.default.removeItem(at: url)
                    logger.info("Deleted \(url.path).")
                }
            } catch {
                logger.info("Failed to delete \(url.path): \(error.localizedDescription)")
                setError(error)
            }
        }
    }

    private func setMessage(_ message: String) {
        messageLabel.textColor = NSColor.labelColor.withAlphaComponent(0.72)
        messageLabel.stringValue = message
    }

    private func setError(_ error: Error) {
        let message = error.localizedDescription
        logger.info("Configuration error: \(message)")
        messageLabel.textColor = .systemRed
        messageLabel.stringValue = message
    }
}

private final class SettingsBackgroundView: NSView {
    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layer = CAGradientLayer()
        updateGradient()
    }

    required init?(coder: NSCoder) {
        super.init(coder: coder)
        wantsLayer = true
        layer = CAGradientLayer()
        updateGradient()
    }

    override func layout() {
        super.layout()
        layer?.frame = bounds
    }

    private func updateGradient() {
        guard let gradient = layer as? CAGradientLayer else {
            return
        }

        gradient.startPoint = CGPoint(x: 0, y: 1)
        gradient.endPoint = CGPoint(x: 1, y: 0)
        gradient.colors = [
            NSColor(calibratedRed: 0.82, green: 0.83, blue: 0.80, alpha: 1).cgColor,
            NSColor(calibratedRed: 0.91, green: 0.93, blue: 0.91, alpha: 1).cgColor,
            NSColor(calibratedRed: 0.82, green: 0.91, blue: 0.93, alpha: 1).cgColor
        ]
        gradient.locations = [0, 0.55, 1]
    }
}
