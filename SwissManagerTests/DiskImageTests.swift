import Testing
import Foundation
@testable import Cheesy

/// Integration tests against a mounted FAT32 disk image (never a real card).
/// Create one with:
///   hdiutil create -size 2g -layout MBRSPUD -fs "MS-DOS FAT32" -volname TESTCARD fat.dmg && hdiutil attach fat.dmg
/// and run with SWISS_TEST_IMAGE_VOLUME=/Volumes/TESTCARD.
enum ImageFixture {
    static var volume: URL? {
        guard let p = ProcessInfo.processInfo.environment["SWISS_TEST_IMAGE_VOLUME"] ?? defaultPath else { return nil }
        let url = URL(fileURLWithPath: p)
        guard let info = DriveInfo.make(url: url), info.fileSystem == "msdos", info.capacity < 8 << 30 else { return nil }
        return url
    }
    private static var defaultPath: String? {
        FileManager.default.fileExists(atPath: "/Volumes/TESTCARD") ? "/Volumes/TESTCARD" : nil
    }
    static var enabled: Bool { volume != nil }

    static func device(_ volume: URL) -> String { "/dev/r" + (DriveInfo.make(url: volume)!.bsdName!) }

    static func makeSource(_ name: String, mb: Int) throws -> URL {
        let url = Fixtures.scratch.appendingPathComponent(name)
        var data = Data(count: mb << 20)
        data.withUnsafeMutableBytes { p in arc4random_buf(p.baseAddress!, p.count) }
        try data.write(to: url)
        return url
    }

    static func analyze(_ volume: URL) throws -> FragmentationReport {
        sync()
        return try FATAnalyzer(devicePath: device(volume)).analyze()
    }
}

@Suite(.serialized, .enabled(if: ImageFixture.enabled)) struct DiskImageTests {
    @Test func interleavedWritesFragmentButContiguousCopyDoesNot() async throws {
        let vol = try #require(ImageFixture.volume)
        let dir = vol.appendingPathComponent("FragTest")
        try? FileManager.default.removeItem(at: dir)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        // Simulate Finder copying two files at once.
        let a = open(dir.appendingPathComponent("a.iso").path, O_WRONLY | O_CREAT, 0o644)
        let b = open(dir.appendingPathComponent("b.iso").path, O_WRONLY | O_CREAT, 0o644)
        let chunk = Data(repeating: 0xAB, count: 256 << 10)
        for _ in 0..<64 {
            _ = chunk.withUnsafeBytes { write(a, $0.baseAddress, $0.count) }
            _ = chunk.withUnsafeBytes { write(b, $0.baseAddress, $0.count) }
            fsync(a); fsync(b)
        }
        close(a); close(b)

        let src = try ImageFixture.makeSource("contig.bin", mb: 96)
        // Copy the way the app does: with gap-aware placement, because earlier tests (and
        // rewrites) leave gaps on the image that a plain first-fit copy would fill.
        try await FreeSpaceProbe.with(volume: vol, required: true, log: { _ in }) {
            try ContiguousCopier.copy(from: src, to: dir.appendingPathComponent("c.iso"))
        }
        #expect(!FileManager.default.fileExists(atPath: dir.appendingPathComponent("._c.iso").path))

        let report = try ImageFixture.analyze(vol)
        let byName = Dictionary(uniqueKeysWithValues: report.files.map { ($0.path, $0) })
        let fa = try #require(byName["FragTest/a.iso"])
        let fc = try #require(byName["FragTest/c.iso"])
        print("interleaved a.iso fragments:", fa.fragments, "contiguous c.iso fragments:", fc.fragments)
        #expect(fa.fragments > 1)
        #expect(fc.fragments == 1)
        #expect(fc.size == 96 << 20)
        #expect(try Fingerprint.full(src) == Fingerprint.full(dir.appendingPathComponent("c.iso")))
    }

    /// macOS's FAT driver fills gaps first-fit even with F_ALLOCATECONTIG; with a probe
    /// registered, the copier reserves the gaps so the file still lands in one piece.
    @Test func gapsAreReservedSoCopiesStayContiguous() async throws {
        let vol = try #require(ImageFixture.volume)
        let dir = vol.appendingPathComponent("GapTest")
        try? FileManager.default.removeItem(at: dir)
        try ContiguousCopier.createDirectories(dir)
        defer { try? FileManager.default.removeItem(at: dir); ContiguousCopier.cleanMacMetadata(in: vol) }
        // Punch 40 gaps: write small files, delete every other one.
        let small = Data(count: 40_000)
        for i in 0..<80 { try small.write(to: dir.appendingPathComponent("h\(i)")) }
        for i in stride(from: 0, to: 80, by: 2) { try FileManager.default.removeItem(at: dir.appendingPathComponent("h\(i)")) }
        let before = try ImageFixture.analyze(vol)
        #expect(before.freeRunList.count > 30, "test needs gaps; got \(before.freeRunList.count) free runs")

        let src = try ImageFixture.makeSource("gap.bin", mb: 24)
        // Without placement help the copy fills the gaps.
        try ContiguousCopier.copy(from: src, to: dir.appendingPathComponent("plain.bin"))
        // With a probe the gaps are reserved first.
        try await FreeSpaceProbe.with(volume: vol, log: { print($0) }) {
            #expect(FreeSpaceProbe.active(for: dir.appendingPathComponent("placed.bin")) != nil)
            try ContiguousCopier.copy(from: src, to: dir.appendingPathComponent("placed.bin"))
        }
        let report = try ImageFixture.analyze(vol)
        let byName = Dictionary(uniqueKeysWithValues: report.files.map { ($0.path, $0) })
        let plain = try #require(byName["GapTest/plain.bin"])
        let placed = try #require(byName["GapTest/placed.bin"])
        print("plain.bin fragments:", plain.fragments, "placed.bin fragments:", placed.fragments)
        #expect(plain.fragments > 1)
        #expect(placed.fragments == 1)
        #expect(!FileManager.default.fileExists(atPath: dir.appendingPathComponent(".swissmanager-filler").path))
        #expect(try Fingerprint.full(src) == Fingerprint.full(dir.appendingPathComponent("placed.bin")))
    }

    @Test func macMetadataProtection() throws {
        let vol = try #require(ImageFixture.volume)
        FileManager.default.createFile(atPath: vol.appendingPathComponent("._junk").path, contents: Data([1]))
        FileManager.default.createFile(atPath: vol.appendingPathComponent(".DS_Store").path, contents: Data([1]))
        let nested = vol.appendingPathComponent("MetaTest/Sub")
        try FileManager.default.createDirectory(at: nested, withIntermediateDirectories: true)
        FileManager.default.createFile(atPath: nested.appendingPathComponent("._game.iso").path, contents: Data([1]))
        // FileManager hides "._" files on FAT, so it must not be used to check this.
        #expect(try !FileManager.default.contentsOfDirectory(atPath: nested.path).contains("._game.iso"))
        #expect(ContiguousCopier.allMacMetadataFiles(in: vol).contains(nested.appendingPathComponent("._game.iso").path))
        _ = MacMetadata.cleanAndProtect(vol)
        // Raw readdir (fts) must find nothing left, anywhere on the card.
        let leftovers = ContiguousCopier.allMacMetadataFiles(in: vol)
        #expect(leftovers.isEmpty, "\(leftovers)")
        try? FileManager.default.removeItem(at: vol.appendingPathComponent("MetaTest"))
        ContiguousCopier.cleanMacMetadata(in: vol)
        var isDir: ObjCBool = false
        #expect(FileManager.default.fileExists(atPath: vol.appendingPathComponent(".Trashes").path, isDirectory: &isDir) && !isDir.boolValue)
        #expect(FileManager.default.fileExists(atPath: vol.appendingPathComponent(".metadata_never_index").path))
        #expect(FileManager.default.fileExists(atPath: vol.appendingPathComponent(".fseventsd/no_log").path))
    }
}

/// Destructive: erases a scratch disk image (never TESTCARD). Opt in with
/// TEST_RUNNER_SWISS_TEST_FORMAT_VOLUME=/Volumes/FMTTEST, a mounted FAT32 image under 8 GB.
enum FormatFixture {
    static var volume: URL? {
        guard let p = ProcessInfo.processInfo.environment["SWISS_TEST_FORMAT_VOLUME"] else { return nil }
        let url = URL(fileURLWithPath: p)
        guard let info = DriveInfo.make(url: url), info.fileSystem == "msdos", info.capacity < 8 << 30,
              url.path != "/Volumes/TESTCARD", url.path != "/Volumes/GAMECUBE" else { return nil }
        return url
    }
}

@Suite(.serialized, .enabled(if: FormatFixture.volume != nil))
struct FormatImageTests {
    @Test func formatsWithAlignedLargeClusters() async throws {
        let vol = try #require(FormatFixture.volume)
        let info = try #require(DriveInfo.make(url: vol))
        let target = try await SDFormatter.target(for: info)
        #expect(target.isRemovable)
        var opts = SDFormatter.Options()
        opts.name = vol.lastPathComponent
        opts.clusterSize = 32 * 1024
        let partition = try await SDFormatter.format(drive: info, options: opts) { print($0) }
        let mount = try #require(await AppModel.waitForMount(partition))
        MacMetadata.preventJunk(on: mount)
        let part = try await SystemTools.diskInfo(partition)
        let offset = UInt64(part["PartitionMapPartitionOffset"] as? Int ?? 0)
        let report = try ImageFixture.analyze(mount)
        print("cluster", report.clusterSize, "data offset", report.dataRegionOffset, "partition offset", offset)
        #expect(report.fileSystem == "FAT32")
        #expect(report.clusterSize == SDFormatter.largestValidFAT32Cluster(requested: 32 * 1024, partitionBytes: UInt64(part["Size"] as? Int ?? 0)))
        #expect((offset + report.dataRegionOffset) % (4 << 20) == 0, "data region aligned to 4 MiB")
        #expect(report.freeRuns == 1)
        #expect(FileManager.default.fileExists(atPath: mount.appendingPathComponent(".metadata_never_index").path))
    }
}
