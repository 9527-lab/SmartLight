import Foundation

final class SmartLightLogger {
    let logFileURL: URL

    private let queue = DispatchQueue(label: "SmartLightLogger")
    private let formatter: ISO8601DateFormatter = {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return formatter
    }()

    init() {
        let home = FileManager.default.homeDirectoryForCurrentUser
        let logDirectory = home
            .appendingPathComponent("Library", isDirectory: true)
            .appendingPathComponent("Logs", isDirectory: true)
            .appendingPathComponent("SmartLight", isDirectory: true)
        logFileURL = logDirectory.appendingPathComponent("SmartLight.log")

        try? FileManager.default.createDirectory(
            at: logDirectory,
            withIntermediateDirectories: true
        )
    }

    func info(_ message: String) {
        write(level: "INFO", message: message)
    }

    private func write(level: String, message: String) {
        let line = "\(formatter.string(from: Date())) [\(level)] \(message)\n"
        print(line, terminator: "")

        queue.async { [logFileURL] in
            guard let data = line.data(using: .utf8) else {
                return
            }

            if FileManager.default.fileExists(atPath: logFileURL.path) {
                if let fileHandle = try? FileHandle(forWritingTo: logFileURL) {
                    _ = try? fileHandle.seekToEnd()
                    try? fileHandle.write(contentsOf: data)
                    try? fileHandle.close()
                }
            } else {
                try? data.write(to: logFileURL, options: .atomic)
            }
        }
    }
}
