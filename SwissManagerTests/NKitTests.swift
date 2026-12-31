import Testing
import Foundation
@testable import Cheesy

@Suite struct CRCTests {
    @Test func forcedValueGivesTargetCRC() {
        var data = (0..<10_000).map { UInt8(truncatingIfNeeded: $0 &* 131 &+ 7) }
        for i in 0x20C..<0x210 { data[i] = 0 }
        let target: UInt32 = 0xDEAD_BEEF
        let crc = data.withUnsafeBytes { CRC32.update(0, $0) }
        let v = CRC32.force(crc: crc, length: UInt64(data.count), target: target, offset: 0x20C)
        data[0x20C] = UInt8(v >> 24); data[0x20D] = UInt8(truncatingIfNeeded: v >> 16)
        data[0x20E] = UInt8(truncatingIfNeeded: v >> 8); data[0x20F] = UInt8(truncatingIfNeeded: v)
        #expect(data.withUnsafeBytes { CRC32.update(0, $0) } == target)
    }

    @Test func combineMatchesWholeCRC() {
        let a = Data((0..<777).map { UInt8(truncatingIfNeeded: $0 &* 3) })
        let b = Data((0..<1234).map { UInt8(truncatingIfNeeded: $0 &* 5 &+ 1) })
        #expect(CRC32.combine(CRC32.checksum(a), CRC32.checksum(b), lengthB: UInt64(b.count)) == CRC32.checksum(a + b))
    }
}

@Suite struct NKitJunkTests {
    /// A fixed answer: the round-trip tests use the generator on both sides, so they can't
    /// notice when its output changes.
    @Test func matchesKnownBlock() {
        let count = NKitJunk.blockSize
        var block = Data(count: count)
        block.withUnsafeMutableBytes {
            NKitJunk(id: Array("GTSE".utf8), disc: 1).read(at: UInt64(1000 * count), count: count, into: $0.baseAddress!)
        }
        #expect(CRC32.checksum(block) == 0x5C4F_1791)
    }
}

/// Builds a full-length synthetic GameCube disc laid out like a mastered one: files with
/// junk between them, a junk "file", a 32 KiB-aligned audio file, a zero-length file,
/// a scrubbed (zeroed) gap and some data hidden in a gap.
enum SyntheticDisc {
    static func make(at url: URL) throws -> (fileData: [String: Data], dolData: Data) {
        let size = Int(NKit.fullSize)
        let junk = NKitJunk(id: Array("GTSE".utf8), disc: 0)
        FileManager.default.createFile(atPath: url.path, contents: nil)
        let h = try FileHandle(forWritingTo: url)
        defer { try? h.close() }

        // Layout (offsets on the disc).
        let dolOffset = 0x1_0000, dolLength = 0x2340
        let fstOffset = 0x2_0000
        struct F { var name: String; var offset: Int; var length: Int; var kind: Int } // 0 data, 1 junk content
        let files = [
            F(name: "a.bin", offset: 0x3_0000, length: 0x1235, kind: 0),
            F(name: "pad.bin", offset: 0x4_0000, length: 0x2000, kind: 1),
            F(name: "empty.bin", offset: 0x5_0000, length: 0, kind: 0),
            F(name: "music.adp", offset: 0x10_0000, length: 0x1_0000, kind: 0),
            F(name: "c.bin", offset: 0x200_0000, length: 0x4_0001, kind: 0),
            F(name: "last.bin", offset: 0x4000_0000, length: 0x77, kind: 0),
        ]
        // FST: root, a.bin, pad.bin, dir/ (empty.bin, music.adp), c.bin, last.bin.
        var names = Data()
        func nameOffset(_ s: String) -> UInt32 { let o = UInt32(names.count); names += Data(s.utf8) + [0]; return o }
        var entries: [(UInt32, UInt32, UInt32)] = [(0x0100_0000, 0, 8)]
        func file(_ f: F) { entries.append((nameOffset(f.name), UInt32(f.offset), UInt32(f.length))) }
        file(files[0]); file(files[1])
        entries.append((0x0100_0000 | nameOffset("dir"), 0, 6))
        file(files[2]); file(files[3])
        file(files[4]); file(files[5])
        entries[0].2 = UInt32(entries.count)
        var fst = Data()
        for e in entries { for v in [e.0, e.1, e.2] { withUnsafeBytes(of: v.bigEndian) { fst.append(contentsOf: $0) } } }
        fst += names

        var header = Data(count: 0x440)
        header.replaceSubrange(0..<6, with: Data("GTSE01".utf8))
        func put(_ o: Int, _ v: UInt32) { withUnsafeBytes(of: v.bigEndian) { header.replaceSubrange(o..<o + 4, with: $0) } }
        put(0x1C, DiscOpener.gcDiscMagic)
        header.replaceSubrange(0x20..<0x2B, with: Data("NKIT TESTER".utf8))
        put(0x420, UInt32(dolOffset)); put(0x424, UInt32(fstOffset)); put(0x428, UInt32(fst.count)); put(0x42C, UInt32(fst.count))

        var fileData: [String: Data] = [:]
        var rng = SystemRandomNumberGenerator()
        func random(_ n: Int) -> Data { Data((0..<n).map { _ in UInt8.random(in: 0...255, using: &rng) }) }
        func junkData(_ offset: Int, _ count: Int) -> Data {
            var d = Data(count: count)
            d.withUnsafeMutableBytes { junk.read(at: UInt64(offset), count: count, into: $0.baseAddress!) }
            return d
        }
        let dol = random(dolLength)

        // Disc contents, written in order. Gaps start with 0x1C zero bytes (plus padding to 4).
        var pos = 0
        func emit(_ d: Data) throws { try h.write(contentsOf: d); pos += d.count }
        func gap(to end: Int) throws {
            let nulls = min(end - pos, ((pos + 0x1C + 3) & ~3) - pos)
            try emit(Data(count: max(0, nulls)))
            while pos < end {
                let n = min(end - pos, 8 << 20)
                try emit(junkData(pos, n))
            }
        }
        try emit(header)
        try emit(random(dolOffset - 0x440))
        try emit(dol)
        try emit(random(fstOffset - pos))
        try emit(fst)
        try emit(Data(count: ((pos + 3) & ~3) - pos))
        for f in files {
            if f.name == "c.bin" {
                // A zeroed stretch and some data in the middle of this gap.
                try gap(to: 0x80_0000)
                try emit(Data(count: 0x10_0000))
                let hidden = random(0x3001)
                try emit(hidden)
                try emit(Data(count: ((pos + 3) & ~3) - pos))
            }
            try gap(to: f.offset)
            let d = f.kind == 1 ? junkData(f.offset, f.length) : random(f.length)
            fileData[f.name] = d
            try emit(d)
            try emit(Data(count: ((pos + 3) & ~3) - pos))
        }
        try gap(to: size)
        return (fileData, dol)
    }
}

@Suite(.serialized) struct NKitTests {
    @Test func syntheticDiscRoundTrips() throws {
        let dir = Fixtures.scratch.appendingPathComponent("nkit-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let iso = dir.appendingPathComponent("Test.iso")
        let (files, dol) = try SyntheticDisc.make(at: iso)
        let isoCRC = try fileCRC(iso)

        let out = dir.appendingPathComponent("Test.nkit.iso")
        try DiscConverter.convert(source: iso, destination: out, progress: { _ in }, isCancelled: { false })
        let size = out.fileSize
        #expect(size < 0x100_0000, "NKit image should only hold the files, got \(size)")
        #expect(try fileCRC(out) == isoCRC, "NKit's CRC is forced to the original's")

        // It reads as a normal disc: every file is where the FST says, the DOL where the header says.
        let disc = try DiscOpener.open(out)
        #expect(disc.format == .nkit)
        let header = try disc.read(at: 0, count: 0x440)
        #expect(try disc.read(at: UInt64(header.be32(0x420)), count: dol.count) == dol)
        let fst = try disc.read(at: UInt64(header.be32(0x424)), count: Int(header.be32(0x428)))
        let count = Int(fst.be32(8))
        let namesBase = count * 12
        var found = 0
        for i in 1..<count where fst[i * 12] == 0 {
            let name = fst.cString(at: namesBase + Int(fst.be32(i * 12) & 0xFFFFFF), maxLength: 64)
            let offset = UInt64(fst.be32(i * 12 + 4)), length = Int(fst.be32(i * 12 + 8))
            if name == "pad.bin" {
                #expect(length == 0, "junk-only files are dropped")
            } else if let expected = files[name] {
                #expect(length == expected.count)
                #expect(try disc.read(at: offset, count: length) == expected, "\(name)")
                if name == "music.adp" { #expect(offset % 0x8000 == 0, "32 KiB alignment is kept") }
                found += 1
            }
        }
        #expect(found == 5)

        // And it rebuilds the original disc bit for bit.
        let rebuilt = dir.appendingPathComponent("Rebuilt.iso")
        let fd = open(rebuilt.path, O_WRONLY | O_CREAT | O_TRUNC, 0o644)
        let result = try NKitRestorer.verify(nkit: disc, rebuildTo: fd)
        close(fd)
        #expect(result.crc == isoCRC && result.storedCRC == isoCRC)
        #expect(try fileCRC(rebuilt) == isoCRC)
    }

    static var nanookImages: [String] {
        (ProcessInfo.processInfo.environment["SWISS_TEST_NKIT"] ?? "").split(separator: "|").map(String.init)
    }

    /// Against NKit images made by Nanook's NKit (SWISS_TEST_NKIT: paths separated by "|"):
    /// each must rebuild to the original disc, and converting that disc again must give the
    /// exact same bytes.
    @Test(.enabled(if: !nanookImages.isEmpty), arguments: nanookImages)
    func matchesNanookNKit(path: String) throws {
        let original = URL(fileURLWithPath: path)
        let dir = Fixtures.scratch.appendingPathComponent("nkit-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        let iso = dir.appendingPathComponent("Rebuilt.iso")
        let fd = open(iso.path, O_WRONLY | O_CREAT | O_TRUNC, 0o644)
        defer { close(fd) }
        let stored = try DiscOpener.open(original).read(at: 0x208, count: 4).be32(0)
        let nanookConsistent = (try? fileCRC(original)) == stored
        let restored: (crc: UInt32, storedCRC: UInt32)
        do {
            restored = try NKitRestorer.verify(nkit: try DiscOpener.open(original), rebuildTo: fd)
        } catch where !nanookConsistent {
            // Edited after NKit made it (e.g. files replaced with a rebuild tool), so its gap
            // records no longer line up. The rebuild must stop with an error, as it did.
            print("NKIT-NOTE \(original.lastPathComponent): damaged image, rebuild refused: \(error)")
            return
        }
        #expect(try fileCRC(iso) == restored.crc)
        #expect(iso.fileSize == NKit.fullSize)
        let rebuiltHeader = try DiscOpener.open(iso).read(at: 0, count: 0x440)
        #expect(NKit.canConvert(header: rebuiltHeader, discSize: iso.fileSize),
                "header \(rebuiltHeader.prefix(8).map { String(format: "%02x", $0) }.joined())")

        let again = dir.appendingPathComponent("Again.nkit.iso")
        try DiscConverter.convert(source: iso, destination: again, progress: { _ in }, isCancelled: { false })
        let a = try Data(contentsOf: original), b = try Data(contentsOf: again)
        #expect(a.count == b.count, "size \(b.count) vs NKit's \(a.count)")
        var ranges: [String] = []
        if a.count == b.count {
            a.withUnsafeBytes { pa in
                b.withUnsafeBytes { pb in
                    var i = 0
                    while i < a.count {
                        if pa[i] != pb[i] {
                            var j = i
                            while j < a.count && pa[j] != pb[j] { j += 1 }
                            ranges.append("0x\(String(i, radix: 16))+\(j - i)")
                            i = j
                        } else { i += 1 }
                    }
                }
            }
        }
        // Some images were changed after NKit made them: their own CRC no longer equals the
        // stored one. Then only the stored CRC and the forced bytes (0x208..<0x210) may differ.
        if nanookConsistent {
            #expect(restored.crc == restored.storedCRC, "rebuilt disc matches the CRC NKit stored")
            #expect(a == b, "differs at \(ranges.prefix(10))")
        } else {
            #expect(ranges.allSatisfy { $0.hasPrefix("0x208+") || $0.hasPrefix("0x209+") || $0.hasPrefix("0x20a+")
                || $0.hasPrefix("0x20b+") || $0.hasPrefix("0x20c+") || $0.hasPrefix("0x20d+") || $0.hasPrefix("0x20e+")
                || $0.hasPrefix("0x20f+") }, "differs at \(ranges.prefix(10))")
            print("NKIT-NOTE \(original.lastPathComponent): image was modified after NKit made it; differences \(ranges)")
        }
    }

    private func fileCRC(_ url: URL) throws -> UInt32 {
        let h = try FileHandle(forReadingFrom: url)
        defer { try? h.close() }
        var crc: UInt32 = 0
        while let d = try h.read(upToCount: 8 << 20), !d.isEmpty {
            crc = d.withUnsafeBytes { CRC32.update(crc, $0) }
        }
        return crc
    }
}

/// Converts real full-size ISOs (SWISS_TEST_ISO: paths separated by "|") and checks the
/// result boots the same files.
@Suite struct NKitISOTests {
    static var images: [String] {
        (ProcessInfo.processInfo.environment["SWISS_TEST_ISO"] ?? "").split(separator: "|").map(String.init)
    }

    @Test(.enabled(if: !images.isEmpty), arguments: images)
    func convertsISO(path: String) throws {
        let iso = URL(fileURLWithPath: path)
        let out = Fixtures.scratch.appendingPathComponent("iso-\(UUID().uuidString).nkit.iso")
        defer { try? FileManager.default.removeItem(at: out) }
        let start = Date()
        try DiscConverter.convert(source: iso, destination: out, progress: { _ in }, isCancelled: { false })
        let seconds = Date().timeIntervalSince(start)
        let meta = try DiscReader.read(url: iso).metadata
        let converted = try DiscReader.read(url: out).metadata
        #expect(converted.isNKit && converted.gameID == meta.gameID && converted.title == meta.title)
        print("NKIT-ISO \(iso.lastPathComponent): \(iso.fileSize) -> \(out.fileSize) (estimate \(meta.nkitSizeEstimate ?? 0)) in \(String(format: "%.1f", seconds)) s")
        #expect(out.fileSize <= (meta.nkitSizeEstimate ?? 0) + (1 << 20), "close to the estimate")
    }
}
