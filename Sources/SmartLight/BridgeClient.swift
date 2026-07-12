import Foundation

struct BridgeDevice {
    let did: String
    let name: String
    let model: String
    let homeID: String?
    let isOnline: Bool?

    var displayName: String {
        var parts = [name]
        if !model.isEmpty {
            parts.append(model)
        }
        parts.append(did)
        return parts.joined(separator: " - ")
    }
}

struct BridgeStatus {
    let tokenState: String
    let tokenValid: Bool
    let authExists: Bool
    let userID: String?
    let selectedDeviceName: String?
    let selectedDeviceID: String?

    var tokenDisplayText: String {
        if !authExists {
            return "Not signed in: auth.json was not found"
        }
        if tokenValid {
            return "Signed in: token is valid"
        }
        if tokenState == "unchecked" {
            return "Not verified yet: refresh status"
        }
        return "Session expired: scan the QR code again"
    }

    var selectedDeviceDisplayText: String {
        guard let selectedDeviceName, let selectedDeviceID else {
            return "No monitor light selected"
        }
        return "\(selectedDeviceName) (\(selectedDeviceID))"
    }
}

struct BridgeLoginSession {
    let state: String
    let qrURL: URL?
    let loginURL: URL?
    let expiresAt: Int?
}

enum BridgeClientError: LocalizedError {
    case binaryNotFound
    case invalidResponse(String)
    case commandFailed(String)

    var errorDescription: String? {
        switch self {
        case .binaryNotFound:
            return "smartlight-bridge executable could not be found."
        case .invalidResponse(let output):
            return "Bridge returned an invalid response: \(output)"
        case .commandFailed(let message):
            return message
        }
    }
}

final class BridgeClient {
    private let settings: AppSettings
    private let logger: SmartLightLogger

    init(settings: AppSettings, logger: SmartLightLogger) {
        self.settings = settings
        self.logger = logger
    }

    func status(refresh: Bool, completion: @escaping (Result<BridgeStatus, Error>) -> Void) {
        var arguments = ["status"]
        if !refresh {
            arguments.append("--no-refresh")
        }

        run(arguments: arguments) { result in
            completion(result.flatMap(Self.parseStatus))
        }
    }

    func startLogin(completion: @escaping (Result<BridgeLoginSession, Error>) -> Void) {
        run(arguments: ["login-start"]) { result in
            completion(result.flatMap(Self.parseLoginSession))
        }
    }

    func pollLogin(completion: @escaping (Result<BridgeLoginSession, Error>) -> Void) {
        run(arguments: ["login-poll", "--timeout", "3"]) { result in
            completion(result.flatMap(Self.parseLoginSession))
        }
    }

    func devices(refresh: Bool, completion: @escaping (Result<[BridgeDevice], Error>) -> Void) {
        var arguments = ["devices"]
        if refresh {
            arguments.append("--refresh")
        }

        run(arguments: arguments) { result in
            completion(result.flatMap(Self.parseDevices))
        }
    }

    func selectDevice(did: String, completion: @escaping (Result<BridgeStatus, Error>) -> Void) {
        run(arguments: ["select-device", "--did", did]) { [weak self] result in
            switch result {
            case .success:
                self?.status(refresh: true, completion: completion)
            case .failure(let error):
                completion(.failure(error))
            }
        }
    }

    func turnOn(completion: @escaping (Result<Void, Error>) -> Void) {
        run(arguments: ["on"]) { result in
            completion(result.map { _ in () })
        }
    }

    func turnOff(completion: @escaping (Result<Void, Error>) -> Void) {
        run(arguments: ["off"]) { result in
            completion(result.map { _ in () })
        }
    }

    private func run(
        arguments commandArguments: [String],
        completion: @escaping (Result<[String: Any], Error>) -> Void
    ) {
        DispatchQueue.global(qos: .userInitiated).async {
            do {
                let (executableURL, arguments) = try self.bridgeCommand(subcommandArgs: commandArguments)
                let process = Process()
                let outputPipe = Pipe()
                let errorPipe = Pipe()

                process.executableURL = executableURL
                process.arguments = arguments
                process.standardOutput = outputPipe
                process.standardError = errorPipe

                try process.run()
                process.waitUntilExit()

                let output = Self.read(pipe: outputPipe)
                let errorOutput = Self.read(pipe: errorPipe)
                let payload = try Self.parseJSONLine(output)

                if process.terminationStatus == 0, payload["ok"] as? Bool == true {
                    completionOnMain(.success(payload), completion: completion)
                } else {
                    let message = Self.errorMessage(from: payload) ?? errorOutput.nonEmpty ?? output
                    self.logger.info("Bridge command failed: \(message)")
                    completionOnMain(.failure(BridgeClientError.commandFailed(message)), completion: completion)
                }
            } catch {
                completionOnMain(.failure(error), completion: completion)
            }
        }
    }

    private func bridgeCommand(subcommandArgs: [String]) throws -> (URL, [String]) {
        let fm = FileManager.default
        let name = "smartlight-bridge"

        // 1) Next to the running executable (.app bundle or Xcode with copy phase)
        if let execDir = Bundle.main.executableURL?.deletingLastPathComponent() {
            let sibling = execDir.appendingPathComponent(name)
            if fm.isExecutableFile(atPath: sibling.path) {
                return (sibling, commonArgs() + subcommandArgs)
            }
        }

        // 2) LightBridge/ in the current working directory (swift run from project root)
        let cwd = URL(fileURLWithPath: fm.currentDirectoryPath)
            .appendingPathComponent("LightBridge/\(name)")
        if fm.isExecutableFile(atPath: cwd.path) {
            return (cwd, commonArgs() + subcommandArgs)
        }

        throw BridgeClientError.binaryNotFound
    }

    private func commonArgs() -> [String] {
        ["--auth-path", settings.authPath, "--config-path", settings.configPath]
    }

    private static func parseStatus(_ payload: [String: Any]) -> Result<BridgeStatus, Error> {
        let token = payload["token"] as? [String: Any] ?? [:]
        let selected = payload["selected_device"] as? [String: Any]

        let status = BridgeStatus(
            tokenState: token["state"] as? String ?? "unknown",
            tokenValid: token["valid"] as? Bool ?? false,
            authExists: token["auth_exists"] as? Bool ?? false,
            userID: stringValue(token["user_id"]),
            selectedDeviceName: selected?["name"] as? String,
            selectedDeviceID: stringValue(selected?["did"])
        )
        return .success(status)
    }

    private static func parseLoginSession(_ payload: [String: Any]) -> Result<BridgeLoginSession, Error> {
        let login = payload["login"] as? [String: Any] ?? payload
        let session = BridgeLoginSession(
            state: login["state"] as? String ?? "unknown",
            qrURL: urlValue(login["qr"]),
            loginURL: urlValue(login["login_url"]),
            expiresAt: login["expires_at"] as? Int
        )
        return .success(session)
    }

    private static func parseDevices(_ payload: [String: Any]) -> Result<[BridgeDevice], Error> {
        let rawDevices = payload["devices"] as? [[String: Any]] ?? []
        let devices = rawDevices.compactMap { raw -> BridgeDevice? in
            guard let did = stringValue(raw["did"]), !did.isEmpty else {
                return nil
            }

            return BridgeDevice(
                did: did,
                name: raw["name"] as? String ?? "Unnamed device",
                model: raw["model"] as? String ?? "",
                homeID: stringValue(raw["home_id"]),
                isOnline: raw["is_online"] as? Bool
            )
        }
        return .success(devices)
    }

    private static func parseJSONLine(_ output: String) throws -> [String: Any] {
        guard let line = output
            .split(separator: "\n")
            .map(String.init)
            .last(where: { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }),
              let data = line.data(using: .utf8),
              let payload = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw BridgeClientError.invalidResponse(output)
        }
        return payload
    }

    private static func errorMessage(from payload: [String: Any]) -> String? {
        guard let error = payload["error"] as? [String: Any] else {
            return nil
        }
        return error["message"] as? String ?? error["code"] as? String
    }

    private static func read(pipe: Pipe) -> String {
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        return String(data: data, encoding: .utf8) ?? ""
    }

    private static func stringValue(_ value: Any?) -> String? {
        if let string = value as? String {
            return string
        }
        if let number = value as? NSNumber {
            return number.stringValue
        }
        return nil
    }

    private static func urlValue(_ value: Any?) -> URL? {
        guard let string = value as? String else {
            return nil
        }
        return URL(string: string)
    }
}

private func completionOnMain<T>(
    _ result: Result<T, Error>,
    completion: @escaping (Result<T, Error>) -> Void
) {
    DispatchQueue.main.async {
        completion(result)
    }
}

private extension String {
    var nonEmpty: String? {
        isEmpty ? nil : self
    }
}
