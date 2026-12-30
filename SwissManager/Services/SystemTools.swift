import Foundation

/// Runs command-line tools, optionally with administrator rights via the standard macOS prompt.
enum SystemTools {
    struct Failure: LocalizedError {
        var message: String
        var errorDescription: String? { message }
    }

    /// Runs an executable and returns stdout. Throws with stderr on a non-zero exit.
    @discardableResult
    static func run(_ executable: String, _ arguments: [String], stdin: FileHandle? = nil) async throws -> String {
        try await Task.detached(priority: .userInitiated) {
            let p = Process()
            p.executableURL = URL(fileURLWithPath: executable)
            p.arguments = arguments
            if let stdin { p.standardInput = stdin }
            let out = Pipe(), err = Pipe()
            p.standardOutput = out
            p.standardError = err
            try p.run()
            let outData = out.fileHandleForReading.readDataToEndOfFile()
            let errData = err.fileHandleForReading.readDataToEndOfFile()
            p.waitUntilExit()
            let stdout = String(decoding: outData, as: UTF8.self)
            guard p.terminationStatus == 0 else {
                let stderr = String(decoding: errData, as: UTF8.self)
                throw Failure(message: (stderr.isEmpty ? stdout : stderr).trimmingCharacters(in: .whitespacesAndNewlines))
            }
            return stdout
        }.value
    }

    /// Single-quotes a string for /bin/sh.
    static func shellQuote(_ s: String) -> String {
        "'" + s.replacingOccurrences(of: "'", with: "'\\''") + "'"
    }

    /// Runs a shell script as root, showing the system administrator password prompt.
    @discardableResult
    static func runAsAdmin(_ shellScript: String, prompt: String) async throws -> String {
        let escaped = shellScript
            .replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "\"", with: "\\\"")
        let promptEscaped = prompt.replacingOccurrences(of: "\"", with: "'")
        let apple = "do shell script \"\(escaped)\" with prompt \"\(promptEscaped)\" with administrator privileges"
        do {
            return try await run("/usr/bin/osascript", ["-e", apple])
        } catch let f as Failure where f.message.contains("-128") {
            throw Failure(message: "Authorization was cancelled.")
        }
    }

    /// `diskutil info -plist` as a dictionary.
    static func diskInfo(_ target: String) async throws -> [String: Any] {
        let xml = try await run("/usr/sbin/diskutil", ["info", "-plist", target])
        guard let data = xml.data(using: .utf8),
              let dict = try PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any] else {
            throw Failure(message: "Unexpected diskutil output")
        }
        return dict
    }

    /// Path to our own executable, used to run privileged helper modes.
    static var selfExecutable: String { Bundle.main.executablePath ?? CommandLine.arguments[0] }
}

/// Command-line modes of the app binary, for debugging from Terminal.
enum HelperCommand {
    /// `Cheesy --analyze-fat /dev/rdiskNsM out.json` writes a fragmentation report.
    static let analyzeFlag = "--analyze-fat"

    /// Returns true if the process was launched in a command-line mode and has done its work.
    static func runIfRequested() -> Bool {
        let args = CommandLine.arguments
        guard let i = args.firstIndex(of: analyzeFlag), i + 2 < args.count else { return false }
        let device = args[i + 1]
        let output = args[i + 2]
        do {
            let report = try FATAnalyzer(devicePath: device).analyze()
            let data = try JSONEncoder().encode(report)
            try data.write(to: URL(fileURLWithPath: output))
            exit(0)
        } catch {
            FileHandle.standardError.write(Data("\(error.localizedDescription)\n".utf8))
            exit(1)
        }
    }

    /// Analyzes a mounted volume's device (`/dev/diskNsM`), reading its raw node.
    /// Asks for an administrator password when the reader needs one.
    static func analyze(device: String) async throws -> FragmentationReport {
        let raw = try await RawDevice.open(rawPath(of: device), access: .read,
                                           reason: "Cheesy wants to read the SD card directly to check it for fragmentation.")
        return try await Task.detached(priority: .userInitiated) { try FATAnalyzer(device: raw).analyze() }.value
    }

    /// `/dev/disk4s1` becomes `/dev/rdisk4s1`.
    static func rawPath(of device: String) -> String {
        device.hasPrefix("/dev/disk") ? "/dev/r" + device.dropFirst("/dev/".count) : device
    }
}
