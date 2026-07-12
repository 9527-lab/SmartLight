import Foundation

final class AppSettings {
    static let supportedDelays = [5, 10, 30, 60, 120]
    private static let legacyAuthPath = NSString(string: "~/MiS1LightController/auth.json").expandingTildeInPath
    private static let legacyConfigPath = NSString(string: "~/MiS1LightController/smartlight_config.json").expandingTildeInPath

    private enum Key {
        static let isEnabled = "isEnabled"
        static let closeDelaySeconds = "closeDelaySeconds"
        static let authPath = "authPath"
        static let configPath = "configPath"
    }

    private let defaults: UserDefaults
    private let defaultAuthPath: String
    private let defaultConfigPath: String

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        let appSupportDirectory = Self.appSupportDirectory()
        defaultAuthPath = appSupportDirectory
            .appendingPathComponent("auth.json")
            .path
        defaultConfigPath = appSupportDirectory
            .appendingPathComponent("smartlight_config.json")
            .path

        try? FileManager.default.createDirectory(
            at: appSupportDirectory,
            withIntermediateDirectories: true
        )

        if defaults.object(forKey: Key.isEnabled) == nil {
            defaults.set(true, forKey: Key.isEnabled)
        }

        if defaults.object(forKey: Key.closeDelaySeconds) == nil {
            defaults.set(30, forKey: Key.closeDelaySeconds)
        }

        let storedAuthPath = defaults.string(forKey: Key.authPath)
        if storedAuthPath == nil || storedAuthPath == Self.legacyAuthPath {
            migrateFileIfNeeded(from: Self.legacyAuthPath, to: defaultAuthPath)
            defaults.set(defaultAuthPath, forKey: Key.authPath)
        }

        let storedConfigPath = defaults.string(forKey: Key.configPath)
        if storedConfigPath == nil || storedConfigPath == Self.legacyConfigPath {
            migrateFileIfNeeded(from: Self.legacyConfigPath, to: defaultConfigPath)
            defaults.set(defaultConfigPath, forKey: Key.configPath)
        }
    }

    var isEnabled: Bool {
        get {
            defaults.bool(forKey: Key.isEnabled)
        }
        set {
            defaults.set(newValue, forKey: Key.isEnabled)
        }
    }

    var closeDelaySeconds: Int {
        get {
            let value = defaults.integer(forKey: Key.closeDelaySeconds)
            return Self.supportedDelays.contains(value) ? value : 30
        }
        set {
            defaults.set(newValue, forKey: Key.closeDelaySeconds)
        }
    }

    var authPath: String {
        get {
            defaults.string(forKey: Key.authPath) ?? defaultAuthPath
        }
        set {
            defaults.set(newValue, forKey: Key.authPath)
        }
    }

    var configPath: String {
        get {
            defaults.string(forKey: Key.configPath) ?? defaultConfigPath
        }
        set {
            defaults.set(newValue, forKey: Key.configPath)
        }
    }

    /// True when auth.json exists and contains the required Mijia token fields.
    var isAuthConfigured: Bool {
        let authURL = URL(fileURLWithPath: authPath)
        guard FileManager.default.fileExists(atPath: authPath),
              let data = try? Data(contentsOf: authURL),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
        else {
            return false
        }
        let required: Set<String> = ["ua", "ssecurity", "userId", "cUserId", "serviceToken"]
        return required.allSatisfy { key in
            guard let value = json[key] as? String else { return false }
            return !value.isEmpty
        }
    }

    /// Returns the selected device DID from config, or nil if none is saved.
    var selectedDeviceDid: String? {
        let configURL = URL(fileURLWithPath: configPath)
        guard FileManager.default.fileExists(atPath: configPath),
              let data = try? Data(contentsOf: configURL),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let device = json["selected_device"] as? [String: Any],
              let did = device["did"] as? String, !did.isEmpty
        else {
            return nil
        }
        return did
    }

    private static func appSupportDirectory() -> URL {
        let base = FileManager.default.urls(
            for: .applicationSupportDirectory,
            in: .userDomainMask
        ).first ?? FileManager.default.homeDirectoryForCurrentUser
        return base.appendingPathComponent("SmartLight", isDirectory: true)
    }

    private func migrateFileIfNeeded(from sourcePath: String, to targetPath: String) {
        guard FileManager.default.fileExists(atPath: sourcePath),
              !FileManager.default.fileExists(atPath: targetPath) else {
            return
        }

        do {
            try FileManager.default.copyItem(
                at: URL(fileURLWithPath: sourcePath),
                to: URL(fileURLWithPath: targetPath)
            )
        } catch {
            // Migration is best-effort; the UI still exposes the target path.
        }
    }
}
