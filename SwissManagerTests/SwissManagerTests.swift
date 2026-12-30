import Testing
import Foundation
import Compression
import AppKit
@testable import Cheesy

/// Local fixtures. Tests that need them are skipped when they are missing.
enum Fixtures {
    /// A copy of a real Swiss SD card (any folder with Games/ and swiss/ works).
    static var cardBackup: URL {
        if let p = ProcessInfo.processInfo.environment["SWISS_TEST_CARD"] { return URL(fileURLWithPath: p) }
        return FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("GAMECUBE-Backup-2026-12-08/files")
    }
    static var games: URL { cardBackup.appendingPathComponent("Games") }
    static var hasCard: Bool { FileManager.default.fileExists(atPath: games.path) }
    static var scratch: URL {
        let u = FileManager.default.temporaryDirectory.appendingPathComponent("SwissManagerTests", isDirectory: true)
        try? FileManager.default.createDirectory(at: u, withIntermediateDirectories: true)
        return u
    }
    /// Smallest plain (non-NKit) ISO in the backup.
    static var smallISO: URL? {
        let files = (try? FileManager.default.contentsOfDirectory(at: games, includingPropertiesForKeys: [.fileSizeKey])) ?? []
        return files.filter { $0.pathExtension == "iso" && !$0.lastPathComponent.contains(".nkit") && !$0.lastPathComponent.hasPrefix("._") }
            .min { $0.fileSize < $1.fileSize }
    }
}

// MARK: - INI

@Suite struct INITests {
    @Test func roundTripPreservesUnknownKeysAndOrder() {
        let text = "# Swiss Configuration File!\r\n#!!Swiss Settings Start!!\r\nSD/IDE Speed=32MHz\r\nMystery=42\r\n#!!Swiss Settings End!!\r\n"
        var ini = SwissINI(text: text)
        #expect(ini["SD/IDE Speed"] == "32MHz")
        #expect(ini["Mystery"] == "42")
        ini["SD/IDE Speed"] = "16MHz"
        ini["New Key"] = "Yes"
        let out = ini.text
        #expect(out.contains("SD/IDE Speed=16MHz\r\nMystery=42\r\nNew Key=Yes\r\n#!!Swiss Settings End!!"))
        ini["Mystery"] = nil
        #expect(!ini.text.contains("Mystery"))
    }

    @Test(.enabled(if: Fixtures.hasCard)) func parsesRealGlobalIni() throws {
        let ini = try SwissINI(contentsOf: Fixtures.cardBackup.appendingPathComponent("swiss/settings/global.ini"))
        #expect(ini["System Video"] == "NTSC")
        #expect(ini["FlattenDir"] == "*/games")
        // Every key Swiss writes should be known to the editor or deliberately hidden.
        let known = SwissOptions.knownGlobalKeys.union(SwissOptions.internalGlobalKeys)
        let unknown = ini.keys.filter { !known.contains($0) }
        // Older Swiss builds use a few renamed keys; they are still editable under "Other".
        #expect(unknown.count <= 3, "Unknown keys: \(unknown)")
    }
}

// MARK: - Disc reading

@Suite(.enabled(if: Fixtures.hasCard)) struct DiscTests {
    @Test func readsEveryGameOnTheCard() throws {
        let records = GameScanner.listFiles(root: Fixtures.cardBackup, skipSystemFolders: true)
        #expect(records.count >= 30)
        var withBanner = 0
        for r in records {
            let res = try DiscReader.read(url: r.url)
            #expect(res.metadata.gameID.count == 6, "\(r.relativePath)")
            #expect(!res.metadata.displayTitle.isEmpty)
            if res.bannerPNG != nil { withBanner += 1 }
        }
        #expect(withBanner == records.count, "Every retail disc has opening.bnr")
    }

    @Test func detectsNKitAndPlainISO() throws {
        let melee = Fixtures.games.appendingPathComponent("Super Smash Bros. Melee.nkit.iso")
        let m = try DiscReader.read(url: melee).metadata
        #expect(m.gameID == "GALE01")
        #expect(m.format == .nkit)
        #expect(m.format.isSwissBootable)
        #expect(m.configID == "GALE")
        #expect(m.title?.contains("Melee") == true)
    }

    @Test func multiDiscNumbers() throws {
        let d2 = Fixtures.games.appendingPathComponent("Killer7 (Disk 2).nkit.iso")
        #expect(try DiscReader.read(url: d2).metadata.discNumber == 1)
    }

    @Test func bannerDecodesToPNG() throws {
        let iso = try #require(Fixtures.smallISO)
        let png = try #require(try DiscReader.read(url: iso).bannerPNG)
        #expect(png.prefix(4) == Data([0x89, 0x50, 0x4E, 0x47]))
        let img = try #require(NSImage(data: png))
        #expect(img.size == NSSize(width: 96, height: 32))
    }
}

// MARK: - Containers

@Suite(.enabled(if: Fixtures.smallISO != nil)) struct ContainerTests {
    /// Writes a CISO image (2 MiB blocks, all-zero blocks omitted).
    static func writeCISO(from iso: URL, to out: URL, blockSize: Int = 2 << 20) throws {
        let src = try RandomAccessFile(url: iso)
        let blocks = Int((src.size + UInt64(blockSize) - 1) / UInt64(blockSize))
        var header = Data(count: 0x8000)
        header.replaceSubrange(0..<4, with: Data("CISO".utf8))
        withUnsafeBytes(of: UInt32(blockSize).littleEndian) { header.replaceSubrange(4..<8, with: $0) }
        var body = Data()
        for b in 0..<blocks {
            var chunk = try src.read(at: UInt64(b * blockSize), count: blockSize)
            if chunk.count < blockSize { chunk.append(Data(count: blockSize - chunk.count)) }
            if chunk.contains(where: { $0 != 0 }) {
                header[8 + b] = 1
                body.append(chunk)
            }
        }
        try (header + body).write(to: out)
    }

    /// Writes a GCZ image with zlib-compressed 32 KiB blocks.
    static func writeGCZ(from iso: URL, to out: URL, blockSize: Int = 0x8000) throws {
        let src = try RandomAccessFile(url: iso)
        let blocks = Int((src.size + UInt64(blockSize) - 1) / UInt64(blockSize))
        var pointers: [UInt64] = []
        var hashes: [UInt32] = []
        var data = Data()
        for b in 0..<blocks {
            var chunk = try src.read(at: UInt64(b * blockSize), count: blockSize)
            if chunk.count < blockSize { chunk.append(Data(count: blockSize - chunk.count)) }
            var dst = Data(count: blockSize * 2)
            let n = dst.withUnsafeMutableBytes { d in chunk.withUnsafeBytes { s in
                compression_encode_buffer(d.bindMemory(to: UInt8.self).baseAddress!, blockSize * 2,
                                          s.bindMemory(to: UInt8.self).baseAddress!, blockSize, nil, COMPRESSION_ZLIB) } }
            pointers.append(UInt64(data.count))
            hashes.append(0)
            if n > 0 && n + 2 < blockSize {
                data.append(contentsOf: [0x78, 0x9C]) // zlib header, raw deflate follows
                data.append(dst.prefix(n))
                data.append(contentsOf: [0, 0, 0, 0]) // adler32 (unchecked by our reader)
            } else {
                pointers[pointers.count - 1] |= 1 << 63
                data.append(chunk)
            }
        }
        var header = Data()
        func le<T: FixedWidthInteger>(_ v: T) { withUnsafeBytes(of: v.littleEndian) { header.append(contentsOf: $0) } }
        le(UInt32(0xB10BC001)); le(UInt32(0)); le(UInt64(data.count)); le(UInt64(blocks * blockSize))
        le(UInt32(blockSize)); le(UInt32(blocks))
        for p in pointers { le(p) }
        for h in hashes { le(h) }
        try (header + data).write(to: out)
    }

    func assertMatches(_ source: DiscSource, iso: URL) throws {
        let ref = try RandomAccessFile(url: iso)
        var offset: UInt64 = 0
        while offset < ref.size {
            let n = Int(min(UInt64(1 << 20), ref.size - offset))
            let a = try ref.read(at: offset, count: n)
            let b = try source.read(at: offset, count: n)
            // A trimmed source may end early, but only where the original is all zeros.
            let same = a.prefix(b.count) == b && a.dropFirst(b.count).allSatisfy { $0 == 0 }
            #expect(same, "Mismatch at \(offset)")
            if !same { return }
            offset += UInt64(n)
        }
    }

    @Test func cisoRoundTrip() throws {
        let iso = try #require(Fixtures.smallISO)
        let ciso = Fixtures.scratch.appendingPathComponent("test.ciso")
        try Self.writeCISO(from: iso, to: ciso)
        let src = try DiscOpener.open(ciso)
        #expect(src.format == .ciso)
        try assertMatches(src, iso: iso)
        #expect(try DiscReader.read(source: src).metadata.gameID == DiscReader.read(url: iso).metadata.gameID)

        // Full conversion back to ISO, written to the converted folder.
        let out = Fixtures.scratch.appendingPathComponent("converted/test.iso")
        try DiscConverter.convert(source: ciso, destination: out, progress: { _ in }, isCancelled: { false })
        // Trimmed like the original, never padded to a full disc.
        #expect(out.fileSize <= max(iso.fileSize, DiscOpener.gameCubeDiscSize))
        #expect(out.fileSize >= iso.fileSize - (2 << 20))
        try assertMatches(RawDiscSource(file: RandomAccessFile(url: out), format: .iso), iso: iso)
        #expect(FileManager.default.fileExists(atPath: ciso.path), "Original is never touched")
    }

    @Test func gczRoundTrip() throws {
        let iso = try #require(Fixtures.smallISO)
        let gcz = Fixtures.scratch.appendingPathComponent("test.gcz")
        try Self.writeGCZ(from: iso, to: gcz)
        let src = try DiscOpener.open(gcz)
        #expect(src.format == .gcz)
        try assertMatches(src, iso: iso)
        let meta = try DiscReader.read(source: src)
        #expect(meta.bannerPNG != nil)
    }
}

// MARK: - RVZ junk generator

@Suite struct LaggedFibonacciTests {
    /// The generator must be deterministic and position-addressable:
    /// forwarding N bytes then reading equals reading N+M bytes and dropping N.
    @Test func forwardMatchesSequentialRead() {
        let seed = Data((0..<68).map { UInt8(truncatingIfNeeded: $0 &* 37 &+ 11) })
        let a = LaggedFibonacciGenerator()
        a.setSeed(seed)
        let whole = a.bytes(5000)
        let b = LaggedFibonacciGenerator()
        b.setSeed(seed)
        b.forward(3000)
        #expect(b.bytes(2000) == whole.suffix(2000))
    }

    @Test func unpacksLiteralAndJunkRuns() throws {
        var packed = Data()
        func be32(_ v: UInt32) { withUnsafeBytes(of: v.bigEndian) { packed.append(contentsOf: $0) } }
        be32(4); packed.append(contentsOf: [1, 2, 3, 4])
        be32(0x8000_0000 | 100)
        let seed = Data(repeating: 0x5A, count: 68)
        packed.append(seed)
        let out = try WIADiscSource.unpackRVZ(packed, isoOffset: 0x10000, length: 104)
        #expect(out.prefix(4) == Data([1, 2, 3, 4]))
        let lfg = LaggedFibonacciGenerator()
        lfg.setSeed(seed)
        lfg.forward(Int((0x10000 + 4) % 0x8000))
        #expect(out.suffix(100) == lfg.bytes(100))
    }
}

// MARK: - Swiss / GBI detection

@Suite(.enabled(if: Fixtures.hasCard)) struct LoaderDetectionTests {
    @Test func readsSwissBuildFromCompressedDol() throws {
        let info = try #require(SwissInstallService.readVersion(Fixtures.cardBackup.appendingPathComponent("ipl.dol")))
        #expect(info.version == "0.6")
        #expect(info.revision == 2073)
        #expect(info.commit == "66e2c17a")
    }

    @Test func detectsBootMethodAndFirmware() {
        let info = SwissInstallService.detect(volume: Fixtures.cardBackup, releases: [])
        #expect(info.method == .picoBoot)
        #expect(info.firmwareFiles == ["swiss_r2073.uf2"])
        #expect(info.revision == 2073)
        #expect(info.hasSettings)
    }

    @Test func detectsGBI() {
        let info = GBIService.detect(volume: Fixtures.cardBackup)
        #expect(info.isInstalled)
        #expect(info.dolFiles == ["gbi.dol"])
        #expect(info.buildRevision == 2167)
    }

    @Test func scannerSkipsLoaderFiles() {
        let records = GameScanner.listFiles(root: Fixtures.cardBackup, skipSystemFolders: true)
        #expect(!records.contains { $0.relativePath.lowercased() == "boot.iso" })
        #expect(records.allSatisfy { $0.relativePath.hasPrefix("Games/") })
    }
}

// MARK: - Formatter math

@Suite struct FormatterTests {
    @Test func reservedSectorsAlignDataRegion() {
        // 64 GB card like the user's: partition at 1 MiB, 64 KiB clusters.
        let partSectors: UInt64 = 124_702_976
        let r = SDFormatter.alignedReservedSectors(partitionOffsetSectors: 2048, partitionSectors: partSectors, sectorsPerCluster: 128)
        #expect(r >= 32 && r <= 65535)
        let x1 = r + 2
        let clusters = (partSectors - x1) * 1024 / (128 * 1024 + 16)
        let fat = ((2 + clusters) * 8 + 1023) / 1024
        #expect((2048 + r + 2 * fat) % 8192 == 0)
    }

    @Test func volumeNamesAreFATSafe() {
        #expect(SDFormatter.sanitizedName("my game cube!") == "MYGAMECUBE")
        #expect(SDFormatter.sanitizedName("") == "GAMECUBE")
        #expect(SDFormatter.sanitizedName("abcdefghijklmnop").count == 11)
    }

    @Test func recommendedClusters() {
        #expect(SDFormatter.recommendedClusterSize(capacity: 64_000_000_000) == 64 * 1024)
        #expect(SDFormatter.recommendedClusterSize(capacity: 16_000_000_000) == 32 * 1024)
    }
}

struct PathTests {
    @Test func relativePathHandlesPrivateVar() throws {
        let tmp = URL(fileURLWithPath: "/var/tmp/swissmanager-pathtest")
        let file = URL(fileURLWithPath: "/private/var/tmp/swissmanager-pathtest/swiss/patches/apploader.img")
        #expect(file.path(relativeTo: tmp) == "swiss/patches/apploader.img")
        #expect(URL(fileURLWithPath: "/Volumes/CARD/ipl.dol").path(relativeTo: URL(fileURLWithPath: "/Volumes/CARD")) == "ipl.dol")
        #expect(URL(fileURLWithPath: "/Volumes/CARD/ipl.dol").path(relativeTo: URL(fileURLWithPath: "/Volumes/CARD/")) == "ipl.dol")
        #expect(URL(fileURLWithPath: "/Volumes/OTHER/ipl.dol").path(relativeTo: URL(fileURLWithPath: "/Volumes/CARD")) == nil)
        #expect(URL(fileURLWithPath: "/Volumes/CARDX/ipl.dol").path(relativeTo: URL(fileURLWithPath: "/Volumes/CARD")) == nil)
    }
}

struct PlacementTests {
    @Test func fillerCoversGapsBeforeFirstLargeEnoughRun() {
        var r = FragmentationReport(fileSystem: "FAT32", clusterSize: 32768, totalClusters: 1000, freeClusters: 0,
                                    freeRuns: 3, largestFreeRun: 500, dataRegionOffset: 0, files: [])
        // Runs need the file's clusters plus FragmentationReport.placementSlack (2) spare.
        r.freeRunList = [.init(start: 10, length: 3), .init(start: 20, length: 5), .init(start: 100, length: 500)]
        #expect(r.fillerBytes(beforeFileOf: 32768 * 3) == 3 * 32768)       // 3+2 fits the 5-cluster run
        #expect(r.fillerBytes(beforeFileOf: 32768 * 4) == 8 * 32768)       // 4+2 needs the big run
        #expect(r.fillerBytes(beforeFileOf: 32768) == 0)                    // 1+2 fits the first gap
        #expect(r.fillerBytes(beforeFileOf: 32768 * 499) == nil)            // 499+2 doesn't fit anywhere
    }
}

@Suite struct RawDeviceTests {
    /// The SCM_RIGHTS parsing used to receive authopen's descriptor.
    @Test func receivesDescriptorOverSocket() throws {
        var pair: [Int32] = [-1, -1]
        try #require(socketpair(AF_UNIX, SOCK_STREAM, 0, &pair) == 0)
        defer { close(pair[0]); close(pair[1]) }
        let url = Fixtures.scratch.appendingPathComponent("fdpass-\(UUID().uuidString).txt")
        try Data("hello".utf8).write(to: url)
        defer { try? FileManager.default.removeItem(at: url) }
        let fd = open(url.path, O_RDONLY)
        try #require(fd >= 0)
        defer { close(fd) }

        let headerSize = (MemoryLayout<cmsghdr>.size + 3) & ~3
        var control = [UInt8](repeating: 0, count: headerSize + MemoryLayout<Int32>.size)
        var byte: UInt8 = 0
        let sent: Int = control.withUnsafeMutableBytes { c in
            c.storeBytes(of: cmsghdr(cmsg_len: socklen_t(c.count), cmsg_level: SOL_SOCKET, cmsg_type: SCM_RIGHTS), as: cmsghdr.self)
            c.storeBytes(of: fd, toByteOffset: headerSize, as: Int32.self)
            return withUnsafeMutablePointer(to: &byte) { bytePtr in
                var iov = iovec(iov_base: bytePtr, iov_len: 1)
                return withUnsafeMutablePointer(to: &iov) { iovPtr in
                    var msg = msghdr(msg_name: nil, msg_namelen: 0, msg_iov: iovPtr, msg_iovlen: 1,
                                     msg_control: c.baseAddress, msg_controllen: socklen_t(c.count), msg_flags: 0)
                    return sendmsg(pair[1], &msg, 0)
                }
            }
        }
        #expect(sent == 1)

        let received = RawDevice.receiveDescriptor(on: pair[0])
        try #require(received >= 0)
        defer { close(received) }
        #expect(received != fd)
        var a = stat(), b = stat()
        fstat(fd, &a); fstat(received, &b)
        #expect(a.st_ino == b.st_ino && a.st_dev == b.st_dev)
    }

    /// authopen exiting without sending anything (cancelled, denied) yields no descriptor.
    @Test func closedSocketYieldsNoDescriptor() throws {
        var pair: [Int32] = [-1, -1]
        try #require(socketpair(AF_UNIX, SOCK_STREAM, 0, &pair) == 0)
        close(pair[1])
        defer { close(pair[0]) }
        #expect(RawDevice.receiveDescriptor(on: pair[0]) == -1)
    }

    @Test func rawPathUsesCharacterDevice() {
        #expect(HelperCommand.rawPath(of: "/dev/disk4s1") == "/dev/rdisk4s1")
        #expect(HelperCommand.rawPath(of: "/dev/rdisk4s1") == "/dev/rdisk4s1")
    }
}

@MainActor @Suite struct CardImportTests {
    private func meta(_ id: String, _ format: DiscFormat) -> DiscMetadata {
        DiscMetadata(gameID: id, discNumber: 0, version: 0, internalName: id, title: nil, shortTitle: nil, maker: nil,
                     gameDescription: nil, format: format, isNKit: false, discSize: 1_459_978_240,
                     hasAudioStreaming: false, isDiagnosticDisc: false)
    }
    private func game(_ root: URL, _ rel: String, _ m: DiscMetadata?) -> Game {
        Game(url: root.appendingPathComponent(rel), relativePath: rel, fileSize: 1000, modified: Date(), metadata: m)
    }

    @Test func cardPathsDropTheGamesFolder() {
        #expect(GameInstaller.libraryRelativePath(forCardPath: "Games/Pokemon/X.iso", gamesFolder: "Games") == "Pokemon/X.iso")
        #expect(GameInstaller.libraryRelativePath(forCardPath: "games/X.iso", gamesFolder: "Games") == "X.iso")
        #expect(GameInstaller.libraryRelativePath(forCardPath: "Other/X.iso", gamesFolder: "Games") == "Other/X.iso")
    }

    @Test func importsOnlyGamesMissingFromLibrary() throws {
        let base = Fixtures.scratch.appendingPathComponent("import-\(UUID().uuidString)")
        let cardRoot = base.appendingPathComponent("card"), libRoot = base.appendingPathComponent("lib")
        try FileManager.default.createDirectory(at: cardRoot.appendingPathComponent("Games"), withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: libRoot, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: base) }

        let drive = DriveModel(info: try #require(DriveInfo.make(url: cardRoot, manual: true)))
        drive.collection.games = [
            game(cardRoot, "Games/Zelda.iso", meta("G4SE01", .iso)),          // library has it as RVZ
            game(cardRoot, "Games/Pokemon/Box.iso", meta("GPXE01", .iso)),    // missing: imported
            game(cardRoot, "Games/Unknown.iso", nil),                         // unreadable: never imported
        ]
        let library = LibraryModel(library: Library(name: "Test", kind: .local, path: libRoot.path))
        library.collection.games = [game(libRoot, "Zelda.rvz", meta("G4SE01", .rvz))]

        let plan = GameInstaller.importPlan(from: drive, to: library)
        #expect(plan.map(\.game.relativePath) == ["Games/Pokemon/Box.iso"])
        #expect(plan.first?.destination.path == libRoot.appendingPathComponent("Pokemon/Box.iso").path)
    }
}

// MARK: - Error wording

@Suite struct ErrorWordingTests {
    /// Damage found while checking a new copy must not be blamed on the original disc.
    @Test func failedCopyIsNotReportedAsADamagedOriginal() throws {
        for thrown in [DiscError.corrupt("Unaligned gap"), .notAGameCubeDisc, .badConversion("x")] {
            let error = #expect(throws: DiscError.self) { try DiscConverter.checkingCopy { throw thrown } }
            let text = try #require(error?.errorDescription)
            #expect(text.hasPrefix("The converted copy failed its check"))
            #expect(!text.contains("damaged"))
        }
    }

    @Test func cancellingACheckStaysACancellation() {
        let error = #expect(throws: DiscError.self) { try DiscConverter.checkingCopy { throw DiscError.cancelled } }
        #expect(error?.errorDescription == "The operation was cancelled.")
    }

    /// Copy errors name the disk being written to, which isn't always the card.
    @Test func copyErrorsNameTheDestinationDisk() throws {
        let home = FileManager.default.homeDirectoryForCurrentUser
        let expected = try #require(try home.resourceValues(forKeys: [.volumeLocalizedNameKey]).volumeLocalizedName)
        #expect(ContiguousCopier.volumeName(of: home.appendingPathComponent("not-created-yet.iso")) == expected)
        #expect(ContiguousCopier.volumeName(of: URL(fileURLWithPath: "/no/such/folder/x.iso")) == "The destination disk")
    }
}

// MARK: - Boot method detection

/// Uses made-up cards in a temporary folder, so it runs without a card backup.
@Suite struct BootMethodTests {
    static func card(_ files: [String: Data]) throws -> URL {
        let root = Fixtures.scratch.appendingPathComponent("boot-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        for (name, data) in files {
            let url = root.appendingPathComponent(name)
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try data.write(to: url)
        }
        return root
    }

    static func swiss(_ revision: Int) -> Data {
        Data("Swiss version 0.6\0\0abcdef12\0GIT Commit: %s\n\0\(revision)\0GIT Revision: %s".utf8)
    }

    static func uf2(_ method: SwissBootMethod) -> Data {
        var d = Data([0x55, 0x46, 0x32, 0x0A, 0x57, 0x51, 0x5D, 0x9E]) + Data(count: 504)
        if method == .picoBoot { d.replaceSubrange(32..<40, with: Data("IPLBOOT ".utf8)) }
        if method == .picoLoader { d.replaceSubrange(60..<64, with: [0xC2, 0x33, 0x9F, 0x3D]) }
        return d
    }

    static func detect(_ files: [String: Data]) throws -> SwissInstallInfo {
        let root = try card(files)
        defer { try? FileManager.default.removeItem(at: root) }
        return SwissInstallService.detect(volume: root, releases: [])
    }

    @Test(arguments: [("ipl.dol", SwissBootMethod.picoBoot), ("boot.dol", .flippyDrive), ("boot.iso", .gcLoader),
                      ("apps/swiss-gc/boot.dol", .wii), ("swiss_r2191.dol", .dol)])
    func singleBootFile(file: String, method: SwissBootMethod) throws {
        let info = try Self.detect([file: Self.swiss(2191)])
        #expect(info.method == method)
        #expect(info.revision == 2191)
        #expect(info.methodIsGuess == (method == .picoBoot), "ipl.dol alone can't tell the two mods apart")
    }

    @Test func actionReplayInAnyCase() throws {
        #expect(try Self.detect(["swiss_r2191.dol": Self.swiss(2191), "autoexec.dol": Data(count: 8)]).method == .actionReplay)
    }

    @Test(arguments: [SwissBootMethod.picoBoot, .picoLoader])
    func firmwareTellsPicoModsApart(method: SwissBootMethod) throws {
        let info = try Self.detect(["ipl.dol": Self.swiss(2191), "swiss_r2191.uf2": Self.uf2(method)])
        #expect(info.method == method)
        #expect(!info.methodIsGuess)
    }

    @Test func newestFirmwareWins() throws {
        #expect(try Self.detect(["ipl.dol": Self.swiss(2191), "swiss_r999.uf2": Self.uf2(.picoBoot),
                                 "swiss_r2191.uf2": Self.uf2(.picoLoader), "zzz.uf2": Self.uf2(.picoBoot)]).method == .picoLoader)
    }

    /// A leftover .dol must not change the method or make an up-to-date card look outdated.
    @Test func leftoverDolIsIgnored() throws {
        let info = try Self.detect(["ipl.dol": Self.swiss(2191), "swiss_r2174.dol": Self.swiss(2174),
                                    "swiss_r2191.uf2": Self.uf2(.picoLoader)])
        #expect(info.method == .picoLoader)
        #expect(info.revision == 2191)
    }

    @Test func newestBootFileWinsWithoutARecord() throws {
        let info = try Self.detect(["ipl.dol": Self.swiss(2174), "boot.iso": Self.swiss(2191)])
        #expect(info.method == .gcLoader)
        #expect(info.revision == 2191)
    }

    @Test func recordDecidesUnlessItsFileIsGone() throws {
        let record = SwissInstallService.methodFile
        let both = ["ipl.dol": Self.swiss(2191), "boot.dol": Self.swiss(2174), record: Data("flippyDrive\n".utf8)]
        #expect(try Self.detect(both).method == .flippyDrive)
        #expect(try Self.detect(["ipl.dol": Self.swiss(2191), record: Data("flippyDrive".utf8)]).method == .picoBoot)
        let loader = try Self.detect(["ipl.dol": Self.swiss(2191), record: Data("picoLoader".utf8)])
        #expect(loader.method == .picoLoader && !loader.methodIsGuess)
        #expect(try Self.detect(["ipl.dol": Self.swiss(2191), "swiss_r2191.uf2": Self.uf2(.picoBoot),
                                 record: Data("picoLoader".utf8)]).method == .picoBoot, "firmware beats the record")
    }

    /// Installs a real downloaded release with every method, then forgets the record and detects it.
    static var cachedRelease: Int? {
        ((try? FileManager.default.contentsOfDirectory(atPath: AppPaths.releases.path)) ?? [])
            .filter { $0.hasPrefix("swiss_r") }.compactMap { Int($0.dropFirst("swiss_r".count)) }.max()
    }

    @Test(.enabled(if: cachedRelease != nil), arguments: SwissBootMethod.allCases)
    func realReleaseRoundTrip(method: SwissBootMethod) async throws {
        let rev = try #require(Self.cachedRelease)
        let folder = AppPaths.releases.appendingPathComponent("swiss_r\(rev)")
        let url = URL(string: "https://example.com")!
        let release = SwissRelease(tag: "test", name: "test", revision: rev, commit: nil, publishedAt: Date(), archiveURL: url, htmlURL: url)
        // An old firmware file on the card is what makes the installer write the new one.
        let old = method.usesPicoFirmware ? method : .picoLoader
        let root = try Self.card(["swiss_r1.uf2": Self.uf2(old)])
        defer { try? FileManager.default.removeItem(at: root) }
        let before = SwissInstallService.detect(volume: root, releases: [])
        try await SwissInstallService.install(release: release, from: folder, to: root, plan: .init(method: method),
                                              existing: before, log: { _ in })
        #expect(SwissInstallService.firmwareMethod(root.appendingPathComponent("swiss_r\(rev).uf2")) == old)
        #expect(SwissInstallService.detect(volume: root, releases: []).method == method)
        try FileManager.default.removeItem(at: root.appendingPathComponent(SwissInstallService.methodFile))
        let info = SwissInstallService.detect(volume: root, releases: [])
        #expect(info.method == method && !info.methodIsGuess)
        #expect(info.revision == nil || info.revision == rev)
    }
}
