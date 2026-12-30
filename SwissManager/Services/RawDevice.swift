import Foundation
import Security

/// A disk device (such as `/dev/rdisk4s1`) opened by this process.
///
/// Disk images can be opened directly, but a real card reader's device node belongs to
/// root. For those, the app gets an administrator authorization with its own prompt and
/// asks Apple's setuid `/usr/libexec/authopen` to open the device. `authopen` sends the
/// open descriptor back over a socket, so all reads and writes happen in this process.
///
/// `authopen` must be a direct child of the app. It checks the Removable Volumes
/// permission of its responsible process. A root process started through osascript's
/// "with administrator privileges" has no app behind it, so it gets EPERM on the card.
final class RawDevice: @unchecked Sendable {
    enum Access {
        case read, readWrite
        var flags: Int32 { self == .read ? O_RDONLY : O_RDWR }
        var right: String { self == .read ? "readonly" : "readwrite" }
    }

    let fd: Int32
    let path: String

    private init(fd: Int32, path: String) {
        self.fd = fd
        self.path = path
    }

    deinit { Darwin.close(fd) }

    /// Opens `path`. Asks for an administrator password (showing `reason`) only when the
    /// current user can't open the device.
    static func open(_ path: String, access: Access, reason: String) async throws -> RawDevice {
        let fd = Darwin.open(path, access.flags)
        if fd >= 0 { return RawDevice(fd: fd, path: path) }
        let code = errno
        guard code == EACCES || code == EPERM else {
            throw SystemTools.Failure(message: "Could not open \(path): \(String(cString: strerror(code)))")
        }
        return try await Task.detached(priority: .userInitiated) {
            let auth = try authorization(for: "sys.openfile.\(access.right).\(path)", prompt: reason)
            return RawDevice(fd: try openWithAuthopen(path, flags: access.flags, auth: auth), path: path)
        }.value
    }

    // MARK: Authorization

    private static let authLock = NSLock()
    /// Kept for the app's lifetime, so a recent password can cover the next request
    /// when the system's rule for the right allows it.
    nonisolated(unsafe) private static var sharedAuth: AuthorizationRef?

    private static func authorization(for right: String, prompt: String) throws -> AuthorizationExternalForm {
        try authLock.withLock {
            if sharedAuth == nil {
                var ref: AuthorizationRef?
                let status = AuthorizationCreate(nil, nil, [], &ref)
                guard status == errAuthorizationSuccess, ref != nil else {
                    throw SystemTools.Failure(message: "Could not start authorization (\(status)).")
                }
                sharedAuth = ref
            }
            let auth = sharedAuth!
            let status: OSStatus = right.withCString { rightName in
                kAuthorizationEnvironmentPrompt.withCString { promptKey in
                    prompt.withCString { promptText in
                        var rightItem = AuthorizationItem(name: rightName, valueLength: 0, value: nil, flags: 0)
                        var promptItem = AuthorizationItem(name: promptKey, valueLength: strlen(promptText),
                                                           value: UnsafeMutableRawPointer(mutating: promptText), flags: 0)
                        return withUnsafeMutablePointer(to: &rightItem) { rightPtr in
                            withUnsafeMutablePointer(to: &promptItem) { promptPtr in
                                var rights = AuthorizationRights(count: 1, items: rightPtr)
                                var env = AuthorizationEnvironment(count: 1, items: promptPtr)
                                return AuthorizationCopyRights(auth, &rights, &env,
                                                               [.interactionAllowed, .extendRights, .preAuthorize], nil)
                            }
                        }
                    }
                }
            }
            switch status {
            case errAuthorizationSuccess: break
            case errAuthorizationCanceled: throw SystemTools.Failure(message: "Authorization was cancelled.")
            case errAuthorizationDenied: throw SystemTools.Failure(message: "Authorization was denied. An administrator account is needed.")
            default: throw SystemTools.Failure(message: "Authorization failed (\(status)).")
            }
            var external = AuthorizationExternalForm()
            guard AuthorizationMakeExternalForm(auth, &external) == errAuthorizationSuccess else {
                throw SystemTools.Failure(message: "Could not pass the authorization to authopen.")
            }
            return external
        }
    }

    // MARK: authopen

    private static func openWithAuthopen(_ path: String, flags: Int32, auth: AuthorizationExternalForm) throws -> Int32 {
        var pair: [Int32] = [-1, -1]
        guard socketpair(AF_UNIX, SOCK_STREAM, 0, &pair) == 0 else {
            throw SystemTools.Failure(message: "Could not create a socket: \(String(cString: strerror(errno)))")
        }
        defer { Darwin.close(pair[0]) }

        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/libexec/authopen")
        p.arguments = ["-stdoutpipe", "-extauth", "-o", String(flags), path]
        let input = Pipe(), errors = Pipe()
        p.standardInput = input
        p.standardOutput = FileHandle(fileDescriptor: pair[1], closeOnDealloc: false)
        p.standardError = errors
        do {
            try p.run()
        } catch {
            Darwin.close(pair[1])
            throw error
        }
        Darwin.close(pair[1])  // The child has its copy; EOF on pair[0] now means authopen exited.

        var external = auth
        input.fileHandleForWriting.write(Data(bytes: &external, count: MemoryLayout<AuthorizationExternalForm>.size))
        try? input.fileHandleForWriting.close()

        let fd = receiveDescriptor(on: pair[0])
        let stderr = errors.fileHandleForReading.readDataToEndOfFile()
        p.waitUntilExit()
        guard fd >= 0 else {
            let message = String(decoding: stderr, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
            throw SystemTools.Failure(message: message.isEmpty
                ? "macOS did not allow Cheesy to open the card (authopen exit \(p.terminationStatus))."
                : message)
        }
        return fd
    }

    /// Reads one SCM_RIGHTS message and returns the descriptor in it, or -1.
    static func receiveDescriptor(on socket: Int32) -> Int32 {
        // CMSG_DATA starts after the header, rounded up to 4 bytes on Darwin.
        let headerSize = (MemoryLayout<cmsghdr>.size + 3) & ~3
        var payload = [UInt8](repeating: 0, count: 64)
        var control = [UInt8](repeating: 0, count: headerSize + MemoryLayout<Int32>.size + 16)
        var received: Int32 = -1
        payload.withUnsafeMutableBytes { payloadBuf in
            control.withUnsafeMutableBytes { controlBuf in
                var iov = iovec(iov_base: payloadBuf.baseAddress, iov_len: payloadBuf.count)
                withUnsafeMutablePointer(to: &iov) { iovPtr in
                    var msg = msghdr(msg_name: nil, msg_namelen: 0, msg_iov: iovPtr, msg_iovlen: 1,
                                     msg_control: controlBuf.baseAddress, msg_controllen: socklen_t(controlBuf.count),
                                     msg_flags: 0)
                    var n: Int
                    repeat { n = recvmsg(socket, &msg, 0) } while n < 0 && errno == EINTR
                    guard n >= 0, Int(msg.msg_controllen) >= headerSize + MemoryLayout<Int32>.size else { return }
                    let header = controlBuf.loadUnaligned(as: cmsghdr.self)
                    guard header.cmsg_level == SOL_SOCKET, header.cmsg_type == SCM_RIGHTS else { return }
                    received = controlBuf.loadUnaligned(fromByteOffset: headerSize, as: Int32.self)
                }
            }
        }
        return received
    }
}
