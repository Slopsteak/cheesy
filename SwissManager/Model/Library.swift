import Foundation
import NetFS

/// A user-defined game library: a local folder or a folder on an SMB share.
struct Library: Identifiable, Codable, Hashable, Sendable {
    enum Kind: String, Codable, Sendable { case local, smb }

    var id = UUID()
    var name: String
    var kind: Kind
    /// Local folder, or the folder inside the mounted share for SMB.
    var path: String
    /// smb://[user@]host/share — used to remount the share when needed.
    var smbURL: String?
    /// Path inside the share (for SMB), e.g. "Games/GameCube".
    var smbSubpath: String?

    var url: URL { URL(fileURLWithPath: path, isDirectory: true) }

    /// Hidden folder holding converted images and per-game Swiss configs.
    var internalFolder: URL { url.appendingPathComponent(".swissmanager", isDirectory: true) }
    var convertedFolder: URL { internalFolder.appendingPathComponent("converted", isDirectory: true) }
    var configFolder: URL { internalFolder.appendingPathComponent("configs", isDirectory: true) }

    var symbol: String { kind == .smb ? "server.rack" : "books.vertical" }

    var isReachable: Bool {
        var isDir: ObjCBool = false
        return FileManager.default.fileExists(atPath: path, isDirectory: &isDir) && isDir.boolValue
    }
}

enum LibraryStore {
    private static var file: URL { AppPaths.support.appendingPathComponent("libraries.json") }

    static func load() -> [Library] {
        guard let data = try? Data(contentsOf: file) else { return [] }
        return (try? JSONDecoder().decode([Library].self, from: data)) ?? []
    }

    static func save(_ libs: [Library]) {
        if let data = try? JSONEncoder.iso.encode(libs) { try? data.write(to: file, options: .atomic) }
    }
}

/// Mounts SMB shares through NetFS, letting macOS show its own sign-in dialog
/// and use credentials saved in the Keychain.
enum SMBMounter {
    struct MountError: LocalizedError {
        var code: Int32
        var errorDescription: String? {
            code == ECANCELED || code == -128 ? "Sign-in was cancelled." : "Could not connect to the share (error \(code))."
        }
    }

    /// Returns the local mount point of the share.
    static func mount(_ urlString: String) async throws -> URL {
        guard let url = URL(string: urlString), url.scheme?.lowercased() == "smb" else {
            throw SystemTools.Failure(message: "Enter a share address like smb://server/share")
        }
        // Already mounted? Match by host and share name.
        if let existing = mountedPath(for: url) { return existing }
        return try await withCheckedThrowingContinuation { cont in
            let openOptions = NSMutableDictionary()
            openOptions[kNAUIOptionKey] = kNAUIOptionAllowUI
            var requestID: AsyncRequestID?
            let status = NetFSMountURLAsync(url as CFURL, nil, nil, nil, openOptions, nil, &requestID, DispatchQueue.main) { status, _, mountpoints in
                if status == 0, let points = mountpoints as? [String], let first = points.first {
                    cont.resume(returning: URL(fileURLWithPath: first, isDirectory: true))
                } else if status == EEXIST, let existing = mountedPath(for: url) {
                    cont.resume(returning: existing)
                } else {
                    cont.resume(throwing: MountError(code: status))
                }
            }
            if status != 0 { cont.resume(throwing: MountError(code: status)) }
        }
    }

    static func mountedPath(for url: URL) -> URL? {
        let share = url.pathComponents.dropFirst().first?.lowercased() ?? ""
        let host = url.host?.lowercased() ?? ""
        var count: Int32 = 0
        var mounts: UnsafeMutablePointer<statfs>?
        count = getmntinfo(&mounts, MNT_NOWAIT)
        guard count > 0, let mounts else { return nil }
        for i in 0..<Int(count) {
            var m = mounts[i]
            let type = withUnsafeBytes(of: &m.f_fstypename) { String(cString: $0.bindMemory(to: CChar.self).baseAddress!) }
            guard type == "smbfs" else { continue }
            let from = withUnsafeBytes(of: &m.f_mntfromname) { String(cString: $0.bindMemory(to: CChar.self).baseAddress!) }.lowercased()
            let on = withUnsafeBytes(of: &m.f_mntonname) { String(cString: $0.bindMemory(to: CChar.self).baseAddress!) }
            // f_mntfromname looks like //user@host/share
            if from.contains(host) && from.hasSuffix("/" + share) { return URL(fileURLWithPath: on, isDirectory: true) }
        }
        return nil
    }
}
