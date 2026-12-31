import Foundation
import zlib

// NKit v01 for GameCube, ported from Nanook's NKit (MIT License, Copyright (c) 2019 Nanook).
//
// An NKit image is a bootable disc image with the pseudo-random filler ("junk") between
// files removed. Files are moved together and the FST is rewritten to match, so loaders
// such as Swiss read it like any other disc. Each removed gap is replaced by a small record
// that lets the original disc be rebuilt bit for bit, and the header stores the original
// CRC-32. The image's own CRC-32 is forced to equal it, so either file verifies the same way.
//
// The writer and restorer below follow NKit's own rules exactly (including its quirks) so
// the output is byte-identical to what NKit produces for the same disc.

enum NKit {
    static let magic = Data("NKIT v01".utf8)
    /// NKit always treats a GameCube disc as full length.
    static let fullSize: UInt64 = DiscOpener.gameCubeDiscSize

    /// Discs whose junk was generated from a different ID (from NKit's settings).
    static let junkIDSubstitutions: [String: String] = [
        "DALJ010000": "DPIJ",  // Dairantou Smash Brothers DX (Japan) (Taikenban)
        "DSWJ130000": "GSWJ",  // Star Wars - Rogue Squadron II (Japan) (Jitsuen-you Sample)
        "PZHP690000": "GNDP",  // Need for Speed - Underground (Europe) (Alt)
    ]
    /// Discs that keep files on their original alignment (from NKit's settings).
    static let preserveAlignment: [String: Int64] = ["102E010007": 0x8000, "301E010000": 0x8000]

    struct Result {
        /// CRC-32 of the original full disc image.
        var originalCRC: UInt32
        var size: UInt64
    }

    /// Whether `source` can be stored as NKit: a full-length, non-NKit GameCube disc that
    /// is not a diagnostic disc (those do not boot as NKit).
    static func canConvert(header: Data, discSize: UInt64) -> Bool {
        guard header.count >= 0x440, header.be32(0x1C) == DiscOpener.gcDiscMagic,
              discSize == fullSize, header.subdata(in: 0x200..<0x208) != magic else { return false }
        let console = header[header.startIndex]
        let isDiag = (0x30...0x39).contains(console) && header[header.startIndex + 4] == 0x30
            && header[header.startIndex + 5] == 0x31
        return !isDiag
    }

    /// Bytes an NKit image keeps: the system area, the FST and every file.
    static func dataSize(header: Data, fst: Data) -> UInt64? {
        let fstOffset = UInt64(header.be32(0x424))
        guard fst.count >= 12 else { return nil }
        let count = Int(fst.be32(8))
        guard count > 0, count * 12 <= fst.count else { return nil }
        var total = fstOffset + UInt64(fst.count)
        for i in 1..<count where fst[fst.startIndex + i * 12] == 0 {
            total += UInt64(fst.be32(i * 12 + 8) + 3) & ~3
        }
        return total
    }
}

// MARK: - CRC-32

enum CRC32 {
    static func update(_ crc: UInt32, _ bytes: UnsafeRawBufferPointer) -> UInt32 {
        guard let base = bytes.baseAddress, bytes.count > 0 else { return crc }
        var c = uLong(crc)
        var p = base.assumingMemoryBound(to: Bytef.self)
        var left = bytes.count
        while left > 0 {
            let n = min(left, 1 << 30)
            c = zlib.crc32(c, p, uInt(n))
            p += n
            left -= n
        }
        return UInt32(c)
    }

    static func checksum(_ data: Data) -> UInt32 {
        data.withUnsafeBytes { update(0, $0) }
    }

    /// CRC of A followed by B, given CRC(A), CRC(B) and the length of B.
    static func combine(_ a: UInt32, _ b: UInt32, lengthB: UInt64) -> UInt32 {
        UInt32(crc32_combine(uLong(a), uLong(b), Int(lengthB)))
    }

    /// The big-endian value to store at `offset` (where the file currently has 0) so that
    /// a file of `length` bytes whose CRC is `crc` gets the CRC `target` instead.
    ///
    /// Ported in 2026 from NKit's CrcForce.cs, itself a port of Project Nayuki's forcecrc32:
    /// Copyright (c) Project Nayuki, GNU GPL version 3 or later.
    /// https://www.nayuki.io/page/forcing-a-files-crc-to-any-value
    static func force(crc: UInt32, length: UInt64, target: UInt32, offset: UInt64) -> UInt32 {
        let poly: UInt64 = 0x1_04C1_1DB7
        func mul(_ a: UInt64, _ b: UInt64) -> UInt64 {
            var x = a, y = b, z: UInt64 = 0
            while y != 0 {
                if y & 1 != 0 { z ^= x }
                y >>= 1
                x <<= 1
                if (x >> 32) & 1 != 0 { x ^= poly }
            }
            return z
        }
        func pow(_ base: UInt64, _ exp: UInt64) -> UInt64 {
            var x = base, y = exp, z: UInt64 = 1
            while y != 0 {
                if y & 1 != 0 { z = mul(z, x) }
                x = mul(x, x)
                y >>= 1
            }
            return z
        }
        func degree(_ x: UInt64) -> Int { 63 - x.leadingZeroBitCount }
        func divmod(_ a: UInt64, _ b: UInt64) -> (UInt64, UInt64) {
            var x = a, z: UInt64 = 0
            guard x != 0 else { return (0, 0) }
            let yd = degree(b)
            var i = degree(x) - yd
            while i >= 0 {
                if (x >> UInt64(i + yd)) & 1 != 0 {
                    x ^= b << UInt64(i)
                    z |= 1 << UInt64(i)
                }
                i -= 1
            }
            return (z, x)
        }
        func reciprocal(_ v: UInt64) -> UInt64 {
            var y = v, x = poly, a: UInt64 = 0, b: UInt64 = 1
            while y != 0 {
                let (q, r) = divmod(x, y)
                let c = a ^ mul(q, b)
                x = y; y = r; a = b; b = c
            }
            return a
        }
        func reverse(_ v: UInt32) -> UInt32 {
            var r: UInt32 = 0
            for i in 0..<32 { r = (r << 1) | ((v >> UInt32(i)) & 1) }
            return r
        }
        let delta = UInt64(reverse(crc) ^ reverse(target))
        let d = UInt32(truncatingIfNeeded: mul(reciprocal(pow(2, (length - offset) * 8)), delta))
        return reverse(d).byteSwapped
    }
}

// MARK: - Junk generator

/// Regenerates the pseudo-random filler Nintendo's mastering tools put between files.
final class NKitJunk {
    static let blockSize = 0x40000
    private let id: [UInt8]
    private let disc: UInt8
    private let junkLength: UInt64
    private var block = -1
    private var buffer = [UInt8](repeating: 0, count: NKitJunk.blockSize)

    init(id: [UInt8], disc: UInt8) {
        self.id = id
        self.disc = disc
        junkLength = (NKit.fullSize + 0x7FFF) & ~0x7FFF
    }

    /// Copies the junk bytes for disc offsets `offset ..< offset + count` into `dst`.
    func read(at offset: UInt64, count: Int, into dst: UnsafeMutableRawPointer) {
        var pos = offset
        var done = 0
        while done < count {
            let b = Int(pos / UInt64(Self.blockSize))
            let o = Int(pos % UInt64(Self.blockSize))
            let n = min(count - done, Self.blockSize - o)
            if b != block { fill(b) }
            buffer.withUnsafeBytes { src in (dst + done).copyMemory(from: src.baseAddress! + o, byteCount: n) }
            done += n
            pos += UInt64(n)
        }
    }

    private func fill(_ blk: Int) {
        block = blk
        buffer.withUnsafeMutableBufferPointer { out in
            nkit_junk_fill(id, disc, UInt32(truncatingIfNeeded: blk), junkLength, out.baseAddress!)
        }
    }
}

// MARK: - FST layout

/// One FST file (or the FST itself) followed by the gap up to the next file.
private struct NKitEntry {
    var name: String
    var offset: Int64          // data offset on the source disc
    var length: Int64
    var fstPosition: Int       // where the offset field lives in the FST (-1 for the FST)
    var gap: Int64
    var alignment: Int64 = -1
}

private enum NKitLayout {
    /// NKit's `GetConvertFstFiles`: files sorted by offset then length, each with the gap
    /// that follows it. Returns nil when files overlap (NKit then keeps everything after the
    /// FST as one gap).
    static func entries(fst: [UInt8], fstOffset: Int64, imageSize: Int64, alignment: Int64) -> [NKitEntry]? {
        func be32(_ o: Int) -> UInt32 {
            guard o + 4 <= fst.count else { return 0 }
            return UInt32(fst[o]) << 24 | UInt32(fst[o + 1]) << 16 | UInt32(fst[o + 2]) << 8 | UInt32(fst[o + 3])
        }
        let count = Int(be32(8))
        guard count > 0, 12 * count <= fst.count else { return nil }
        let namesBase = 12 * count
        func name(_ i: Int) -> String {
            var p = namesBase + Int(be32(12 * i) & 0x00FF_FFFF)
            var bytes: [UInt8] = []
            while p < fst.count && fst[p] != 0 { bytes.append(fst[p]); p += 1 }
            return String(decoding: bytes, as: UTF8.self)
        }
        // NKit lists a folder's own files before the files of its subfolders.
        var files: [NKitEntry] = []
        func folder(_ first: Int, _ end: Int) {
            var subfolders: [(Int, Int)] = []
            var i = first
            while i < end {
                if fst[12 * i] == 1 {
                    let next = max(Int(be32(12 * i + 8)), i + 1)
                    subfolders.append((i + 1, min(next, count)))
                    i = next
                } else {
                    files.append(NKitEntry(name: name(i), offset: Int64(be32(12 * i + 4)),
                                           length: Int64(be32(12 * i + 8)), fstPosition: 12 * i + 4, gap: 0))
                    i += 1
                }
            }
            for (s, e) in subfolders { folder(s, e) }
        }
        folder(1, count)
        guard !files.isEmpty else { return nil }
        let ordered = files.enumerated().sorted {
            ($0.element.offset, $0.element.length, $0.offset) < ($1.element.offset, $1.element.length, $1.offset)
        }.map(\.element)

        func align4(_ v: Int64) -> Int64 { (v + 3) & ~3 }
        var result: [NKitEntry] = []
        var previous = NKitEntry(name: "fst.bin", offset: fstOffset, length: Int64(fst.count), fstPosition: -1, gap: 0)
        for f in ordered {
            let gap = f.offset - align4(previous.offset + previous.length)
            if gap < 0 { return nil }
            previous.gap = gap
            result.append(previous)
            previous = f
        }
        var gap = imageSize - align4(previous.offset + previous.length)
        if gap >= -3 && gap < 0 { gap = 0 }
        if gap < 0 { return nil }
        previous.gap = gap
        result.append(previous)

        for i in result.indices {
            let f = result[i]
            let isTGC = (f.name as NSString).pathExtension.lowercased() == "tgc"
            if alignment == 0 {
                result[i].alignment = 0
            } else if alignment == -1 && f.offset % 0x8000 == 0 && (f.length % 0x8000 == 0 || isTGC) {
                result[i].alignment = 0x8000
            } else if alignment != -1 && f.offset % alignment == 0 {
                result[i].alignment = alignment
            } else {
                result[i].alignment = -1
            }
        }
        return result
    }
}

// MARK: - Writer

enum NKitWriter {
    private static let gapBlock = 0x100

    /// Writes `source` (a plain GameCube disc) as NKit to the file descriptor `fd`.
    static func write(source: DiscSource, to fd: Int32,
                      progress: @escaping (Double) -> Void,
                      isCancelled: @escaping () -> Bool) throws -> NKit.Result {
        let input = SequentialReader(source: source, isCancelled: isCancelled, progress: progress)
        let output = OutputFile(fd: fd)
        let imageSize = Int64(NKit.fullSize)

        var hdr = [UInt8](try input.read(0x440))
        guard hdr.count == 0x440 else { throw DiscError.corrupt("Disc header is truncated") }
        let id8 = String(decoding: hdr[0..<6], as: UTF8.self) + String(format: "%02X%02X", hdr[6], hdr[7])
        let junkID = NKit.junkIDSubstitutions[id8].map { [UInt8]($0.utf8) } ?? Array(hdr[0..<4])
        let fstOffset = Int64(be32(hdr, 0x424))
        let fstLength = Int64(be32(hdr, 0x428))
        var mainDol = Int64(be32(hdr, 0x420))
        let originalDol = mainDol
        guard fstOffset >= 0x440, fstOffset + fstLength <= imageSize else { throw DiscError.corrupt("Invalid FST location") }

        try output.write(hdr)
        let boot = try input.read(Int(fstOffset) - 0x440)
        try output.write(boot)
        var fst = [UInt8](try input.read(Int((fstLength + 3) & ~3)))
        try output.write(fst)
        let systemEnd = output.position

        var srcPos = fstOffset + Int64(fst.count)
        var dstPos = srcPos
        var nullsPos = srcPos + 0x1C
        let junk = NKitJunk(id: junkID, disc: hdr[6])
        let alignment = NKit.preserveAlignment[id8] ?? -1

        output.startFilesCRC()
        if let entries = NKitLayout.entries(fst: fst, fstOffset: fstOffset, imageSize: imageSize, alignment: alignment) {
            var previous: NKitEntry?
            for (index, f) in entries.enumerated() {
                let first = index == 0
                var junkFile: (length: UInt32, nulls: Int)?
                if !first {
                    if srcPos == mainDol && mainDol == originalDol { mainDol = dstPos }
                    if f.alignment == 0 || (f.alignment != -1 && dstPos % f.alignment != 0) {
                        let pad = f.alignment == 0 ? max(0, f.offset - dstPos)
                            : (dstPos % f.alignment == 0 ? 0 : f.alignment - dstPos % f.alignment)
                        try output.zeros(Int(pad))
                        dstPos += pad
                    }
                    put32(&fst, f.fstPosition, UInt32(truncatingIfNeeded: dstPos))
                    let copied = try copyFile(f, previous: previous, nullsPos: &nullsPos, srcPos: &srcPos,
                                              input: input, output: output, junk: junk, imageSize: imageSize)
                    dstPos += copied.written
                    if let jf = copied.junkFile {
                        junkFile = jf
                        put32(&fst, f.fstPosition + 4, 0)
                    }
                }
                if f.gap != 0 || junkFile != nil {
                    var nulls: Int64 = 0
                    if f.gap != 0 {
                        guard srcPos % 4 == 0 else { throw DiscError.corrupt("Unaligned gap") }
                        let maxNulls = max(0, nullsPos - srcPos)
                        if f.gap < maxNulls { nulls = f.gap }
                        else { nulls = f.gap >= 0x40000 && !(first || index == entries.count - 1) ? 0 : maxNulls }
                    }
                    dstPos += try encodeGap(length: f.gap, nulls: nulls, junkFile: junkFile, srcPos: &srcPos,
                                            input: input, output: output, junk: junk)
                }
                previous = f
            }
        } else {
            let gap = imageSize - srcPos
            let maxNulls = max(0, nullsPos - srcPos)
            let nulls = gap < maxNulls ? gap : maxNulls
            dstPos += try encodeGap(length: gap, nulls: nulls, junkFile: nil, srcPos: &srcPos,
                                    input: input, output: output, junk: junk)
        }
        if dstPos % 0x800 != 0 {
            let pad = 0x800 - dstPos % 0x800
            try output.zeros(Int(pad))
            dstPos += pad
        }
        try output.flush()
        guard input.position == UInt64(imageSize) else { throw DiscError.corrupt("Disc was not read to the end") }
        let originalCRC = input.crc

        // Final header, then force the image's CRC to equal the original disc's.
        put32(&hdr, 0x420, UInt32(truncatingIfNeeded: mainDol))
        for (i, b) in NKit.magic.enumerated() { hdr[0x200 + i] = b }
        put32(&hdr, 0x208, originalCRC)
        put32(&hdr, 0x210, UInt32(truncatingIfNeeded: imageSize))
        let sameID = Array(hdr[0..<4]) == junkID
        for i in 0..<4 { hdr[0x214 + i] = sameID ? 0 : junkID[i] }
        func imageCRC() -> UInt32 {
            var c = hdr.withUnsafeBytes { CRC32.update(0, $0) }
            c = CRC32.combine(c, CRC32.checksum(boot), lengthB: UInt64(boot.count))
            c = CRC32.combine(c, fst.withUnsafeBytes { CRC32.update(0, $0) }, lengthB: UInt64(fst.count))
            return CRC32.combine(c, output.filesCRC, lengthB: UInt64(dstPos) - UInt64(systemEnd))
        }
        put32(&hdr, 0x20C, CRC32.force(crc: imageCRC(), length: UInt64(dstPos), target: originalCRC, offset: 0x20C))
        try output.write(hdr, at: 0)
        try output.write(fst, at: UInt64(fstOffset))
        progress(1)
        return NKit.Result(originalCRC: originalCRC, size: UInt64(dstPos))
    }

    /// NKit's `CopyFile`: copies a file, or drops it when its whole content is junk (some
    /// discs list padding as files).
    private static func copyFile(_ file: NKitEntry, previous: NKitEntry?, nullsPos: inout Int64, srcPos: inout Int64,
                                 input: SequentialReader, output: OutputFile, junk: NKitJunk,
                                 imageSize: Int64) throws -> (written: Int64, junkFile: (length: UInt32, nulls: Int)?) {
        var size = (file.length + 3) & ~3
        if srcPos + size > imageSize { size = file.length }
        var written = size
        let head = [UInt8](try input.read(Int(min(0x30, size))))
        if let p = previous, p.offset == file.offset, p.length == 0 { nullsPos = srcPos + 0x1C }
        let nulls = nullsPos - srcPos
        var missing = false
        var countNulls = 0
        if Int64(head.count) > nulls {
            while countNulls < head.count && head[countNulls] == 0 { countNulls += 1 }
            if countNulls < head.count {
                missing = matchesJunk(head, at: UInt64(file.offset), leadingNulls: countNulls, junk: junk)
            }
        }
        var junkFile: (length: UInt32, nulls: Int)?
        if missing {
            let rest = [UInt8](try input.read(Int(size) - head.count))
            missing = matchesJunk(rest, at: UInt64(file.offset) + UInt64(head.count), leadingNulls: 0, junk: junk)
            if missing {
                written = 0
                junkFile = (UInt32(truncatingIfNeeded: file.length), countNulls)
            } else {
                try output.write(head)
                try output.write(rest)
            }
        } else {
            try output.write(head)
            try input.copy(Int(size) - head.count, to: output)
        }
        if !missing {
            nullsPos = srcPos + size + 0x1C
            nullsPos = (nullsPos + 3) & ~3
        }
        srcPos += size
        return (written, junkFile)
    }

    private static func matchesJunk(_ bytes: [UInt8], at offset: UInt64, leadingNulls: Int, junk: NKitJunk) -> Bool {
        guard !bytes.isEmpty else { return true }
        var expected = [UInt8](repeating: 0, count: bytes.count)
        expected.withUnsafeMutableBytes { junk.read(at: offset, count: bytes.count, into: $0.baseAddress!) }
        let n = min(leadingNulls, bytes.count)
        for i in 0..<n where bytes[i] != 0 { return false }
        return bytes.withUnsafeBytes { a in
            expected.withUnsafeBytes { b in memcmp(a.baseAddress! + n, b.baseAddress! + n, bytes.count - n) == 0 }
        }
    }

    private enum BlockKind: Equatable { case junk, nonJunk, fill(UInt8) }

    /// NKit's `Gap.Encode`: describes a gap as runs of 256-byte blocks that are junk, a
    /// repeated byte, or kept as-is. Returns the number of bytes written.
    private static func encodeGap(length gapLength: Int64, nulls: Int64, junkFile: (length: UInt32, nulls: Int)?,
                                  srcPos: inout Int64, input: SequentialReader, output: OutputFile,
                                  junk: NKitJunk) throws -> Int64 {
        var runs: [(kind: BlockKind, count: Int, data: [UInt8])] = []
        var headerWritten = false
        var written: Int64 = 0
        var processed: Int64 = 0

        func emit(writeHeader: Bool) throws {
            var out: [UInt8] = []
            if writeHeader {
                if let jf = junkFile {
                    out += be32Bytes(UInt32(jf.nulls << 2) | 0b11)
                    out += be32Bytes(jf.length)
                }
            } else if runs.isEmpty {
                return
            }
            if runs.isEmpty { runs.append((.junk, 1, [])) }  // NKit adds an empty junk run here
            let type: UInt32
            if runs.count == 1 && runs[0].kind == .junk { type = 0b00 }
            else if runs.count == 1 && runs[0].kind == .fill(0) { type = 0b01 }
            else { type = 0b10 }
            if writeHeader {
                out += be32Bytes(UInt32(truncatingIfNeeded: min(gapLength, 0xFFFF_FFFC)) | type)
            }
            try output.write(out)
            written += Int64(out.count)
            if type == 0b10 || !writeHeader {
                for run in runs {
                    var left = run.count
                    var dataOffset = 0
                    var repeatWord = false
                    while left != 0 {
                        var word: UInt32
                        let v: Int
                        switch run.kind {
                        case .fill(let byte) where !repeatWord:
                            v = min(left, 0x3F_FFFF)
                            word = 0b10 << 30 | UInt32(v) << 8 | UInt32(byte)
                        default:
                            v = min(left, 0x3FFF_FFFF)
                            let t: UInt32
                            if repeatWord { t = 0b11 } else { t = run.kind == .junk ? 0b00 : 0b01 }
                            word = t << 30 | UInt32(v)
                        }
                        left -= v
                        try output.write(be32Bytes(word))
                        written += 4
                        if run.kind == .nonJunk {
                            let n = min(run.data.count - dataOffset, v * gapBlock)
                            try output.write(Array(run.data[dataOffset..<dataOffset + n]))
                            dataOffset += n
                            written += Int64(n)
                        }
                        repeatWord = true
                    }
                }
            }
            runs.removeAll()
        }

        func add(_ kind: BlockKind, count: Int, _ bytes: ArraySlice<UInt8>? = nil) {
            if !runs.isEmpty && runs[runs.count - 1].kind == kind {
                runs[runs.count - 1].count += count
                if let bytes { runs[runs.count - 1].data += bytes }
            } else {
                runs.append((kind, count, bytes.map(Array.init) ?? []))
            }
            processed += Int64(gapBlock * count)
        }

        if gapLength != 0 {
            let chunk = Int(min(gapLength, Int64(gapBlock * 0x400)))
            let start = srcPos
            var junkBuffer = [UInt8](repeating: 0, count: chunk)
            repeat {
                let request = Int(min(Int64(chunk), gapLength - processed))
                let buffer = [UInt8](try input.read(request))
                let read = buffer.count
                if read == 0 { break }
                junkBuffer.withUnsafeMutableBytes { junk.read(at: UInt64(srcPos), count: read, into: $0.baseAddress!) }
                let blocks = (read + gapBlock - 1) / gapBlock
                var results = [UInt8](repeating: 0, count: blocks)
                buffer.withUnsafeBufferPointer { b in
                    junkBuffer.withUnsafeBufferPointer { j in
                        results.withUnsafeMutableBufferPointer { r in
                            nkit_classify_chunk(b.baseAddress!, j.baseAddress!, Int32(read), nulls,
                                                srcPos == start ? 1 : 0, r.baseAddress!)
                        }
                    }
                }
                var bb = 0
                while bb < blocks {
                    let s = bb * gapBlock
                    switch results[bb] {
                    case 0, 1:
                        // Runs of junk, or of one repeated byte, are added in one step.
                        let kind: BlockKind = results[bb] == 0 ? .junk : .fill(buffer[s])
                        var n = 1
                        while bb + n < blocks && results[bb + n] == results[bb]
                                && (results[bb] == 0 || buffer[(bb + n) * gapBlock] == buffer[s]) { n += 1 }
                        add(kind, count: n)
                        bb += n
                    default:
                        if let last = runs.last, last.kind == .nonJunk, last.data.count + chunk > 50 * 1024 * 1024 {
                            try emit(writeHeader: !headerWritten)
                            headerWritten = true
                        }
                        add(.nonJunk, count: 1, buffer[s..<min(s + gapBlock, read)])
                        bb += 1
                    }
                }
                srcPos += Int64(read)
            } while processed < gapLength
        }
        try emit(writeHeader: !headerWritten)
        return written
    }
}

// MARK: - Restorer

enum NKitRestorer {
    /// Rebuilds the original disc from an NKit image without writing it anywhere, and
    /// returns its CRC-32 next to the CRC NKit stored when the image was made. The two
    /// match only if the image restores to the original disc bit for bit.
    /// With `rebuildTo`, the rebuilt disc is also written to that file descriptor.
    static func verify(nkit source: DiscSource, rebuildTo fd: Int32? = nil,
                       isCancelled: @escaping () -> Bool = { false },
                       progress: @escaping (Double) -> Void = { _ in }) throws -> (crc: UInt32, storedCRC: UInt32) {
        let output = fd.map(OutputFile.init)
        let input = SequentialReader(source: source, isCancelled: isCancelled, progress: progress)
        var hdr = [UInt8](try input.read(0x440))
        guard hdr.count == 0x440, Data(hdr[0x200..<0x208]) == NKit.magic else { throw DiscError.corrupt("Not an NKit image") }
        let storedCRC = be32(hdr, 0x208)
        let imageSize = Int64(be32(hdr, 0x210))
        var junkID = Array(hdr[0x214..<0x218])
        if junkID == [0, 0, 0, 0] { junkID = Array(hdr[0..<4]) }
        for i in 0x200..<0x21C { hdr[i] = 0 }
        let mainDol = Int64(be32(hdr, 0x420))
        let fstOffset = Int64(be32(hdr, 0x424))
        let fstLength = Int64(be32(hdr, 0x428))
        guard fstOffset >= 0x440 else { throw DiscError.corrupt("Invalid FST location") }
        let boot = try input.read(Int(fstOffset) - 0x440)
        var fst = [UInt8](try input.read(Int((fstLength + 3) & ~3)))
        let junk = NKitJunk(id: junkID, disc: hdr[6])

        // Header and FST are only final at the end, so the data after them is CRC'd apart.
        var bodyCRC: UInt32 = 0
        var bodyLength: UInt64 = 0
        try output?.write(hdr)
        try output?.write(boot)
        try output?.write(fst)
        func out(_ bytes: [UInt8]) throws {
            guard !bytes.isEmpty else { return }
            try output?.write(bytes)
            bytes.withUnsafeBytes { bodyCRC = CRC32.update(bodyCRC, $0) }
            bodyLength += UInt64(bytes.count)
        }
        var srcPos = fstOffset + Int64(fst.count)   // position in the NKit image
        var dstPos = srcPos                         // position in the rebuilt disc
        var nullsPos = dstPos + 0x1C

        func junkBytes(at pos: Int64, _ count: Int64) -> [UInt8] {
            var b = [UInt8](repeating: 0, count: Int(count))
            if count > 0 { b.withUnsafeMutableBytes { junk.read(at: UInt64(pos), count: Int(count), into: $0.baseAddress!) } }
            return b
        }
        func writeJunk(_ pos: Int64, _ count: Int64) throws {
            var p = pos, left = count
            while left > 0 {
                let n = min(left, 4 << 20)
                try out(junkBytes(at: p, n))
                p += n; left -= n
            }
        }
        func writeFill(_ byte: UInt8, _ count: Int64) throws {
            var left = count
            while left > 0 {
                let n = min(left, 4 << 20)
                try out([UInt8](repeating: byte, count: Int(n)))
                left -= n
            }
        }

        func writeGap(gapLength: Int64, fileLength: inout Int64, firstOrLast: Bool) throws -> Int64 {
            if gapLength == 0 {
                if fileLength == 0 { nullsPos = dstPos + 0x1C }
                return 0
            }
            var word = be32([UInt8](try input.read(4)), 0)
            srcPos += 4
            var type = word & 0b11
            var size = Int64(word & 0xFFFF_FFFC)
            var junkFileLength: Int64 = 0
            var nulls: Int64
            if type == 0b11 {
                nullsPos = min(nullsPos - dstPos, 0)
                nulls = (size & 0xFC) >> 2
                let len = Int64(be32([UInt8](try input.read(4)), 0))
                srcPos += 4
                fileLength = len
                junkFileLength = (len + 3) & ~3
                try writeFill(0, nulls)
                try writeJunk(dstPos + nulls, junkFileLength - nulls)
                dstPos += junkFileLength
                if gapLength <= 8 { return junkFileLength }
                word = be32([UInt8](try input.read(4)), 0)
                srcPos += 4
                type = word & 0b11
                size = Int64(word & 0xFFFF_FFFC)
            } else if fileLength == 0 {
                nullsPos = dstPos + 0x1C
            }
            var maxNulls = max(0, nullsPos - dstPos)
            nulls = size < maxNulls ? size : (size >= 0x40000 && !firstOrLast ? 0 : maxNulls)
            switch type {
            case 0b00:
                try writeFill(0, nulls)
                try writeJunk(dstPos + nulls, size - nulls)
                dstPos += size
            case 0b01:
                try writeFill(0, size)
                dstPos += size
            default:
                var left = size
                var fillByte: UInt8 = 0
                var kind: UInt32 = 0
                while left > 0 {
                    let blk = be32([UInt8](try input.read(4)), 0)
                    srcPos += 4
                    let t = blk >> 30
                    let isRepeat = t == 0b11
                    if !isRepeat { kind = t }
                    var count = Int64(blk & 0x3FFF_FFFF)
                    let bytes: Int64
                    switch kind {
                    case 0b01:
                        bytes = min(count * 0x100, left)
                        let data = [UInt8](try input.read(Int(bytes)))
                        try out(data)
                        srcPos += bytes
                    case 0b10:
                        if !isRepeat {
                            fillByte = UInt8(truncatingIfNeeded: count)
                            count >>= 8
                        }
                        bytes = min(count * 0x100, left)
                        try writeFill(fillByte, bytes)
                    default:
                        bytes = min(count * 0x100, left)
                        maxNulls = max(0, nullsPos - dstPos)
                        nulls = left < maxNulls ? bytes : (bytes >= 0x40000 && !firstOrLast ? 0 : maxNulls)
                        try writeFill(0, nulls)
                        try writeJunk(dstPos + nulls, bytes - nulls)
                    }
                    left -= bytes
                    dstPos += bytes
                }
            }
            return size + junkFileLength
        }

        let nkitSize = Int64(source.discSize)
        if var entries = NKitLayout.entries(fst: fst, fstOffset: fstOffset, imageSize: nkitSize, alignment: -1) {
            for i in entries.indices {
                let first = i == 0
                if !first {
                    let f = entries[i]
                    if srcPos < f.offset {
                        _ = try input.read(Int(f.offset - srcPos))
                        srcPos = f.offset
                    }
                    if f.offset == mainDol { put32(&hdr, 0x420, UInt32(truncatingIfNeeded: dstPos)) }
                    put32(&fst, f.fstPosition, UInt32(truncatingIfNeeded: dstPos))
                    if f.length != 0 {
                        let size = min((f.length + 3) & ~3, imageSize - dstPos)
                        var left = size
                        while left > 0 {
                            let n = min(left, 4 << 20)
                            try out([UInt8](try input.read(Int(n))))
                            left -= n
                        }
                        srcPos += size
                        dstPos += size
                        nullsPos = dstPos + 0x1C
                    }
                }
                if dstPos < imageSize {
                    var length = entries[i].length
                    _ = try writeGap(gapLength: entries[i].gap, fileLength: &length,  // advances dstPos
                                     firstOrLast: first || i == entries.count - 1)
                    entries[i].length = length
                    if !first { put32(&fst, entries[i].fstPosition + 4, UInt32(truncatingIfNeeded: length)) }
                }
                guard UInt64(dstPos) == UInt64(fstOffset) + UInt64(fst.count) + bodyLength else {
                    throw DiscError.corrupt("NKit rebuild lost its place after \(entries[i].name) (entry \(i), at 0x\(String(dstPos, radix: 16)), wrote 0x\(String(UInt64(fstOffset) + UInt64(fst.count) + bodyLength, radix: 16)))")
                }
            }
        } else {
            var length = Int64(fst.count)
            _ = try writeGap(gapLength: nkitSize - srcPos, fileLength: &length, firstOrLast: true)
        }
        guard dstPos == imageSize else { throw DiscError.corrupt("Rebuilt disc is \(dstPos) bytes, expected \(imageSize)") }

        if let output {
            try output.flush()
            try output.write(hdr, at: 0)
            try output.write(fst, at: UInt64(fstOffset))
        }
        var crc = hdr.withUnsafeBytes { CRC32.update(0, $0) }
        crc = CRC32.combine(crc, CRC32.checksum(boot), lengthB: UInt64(boot.count))
        crc = CRC32.combine(crc, fst.withUnsafeBytes { CRC32.update(0, $0) }, lengthB: UInt64(fst.count))
        crc = CRC32.combine(crc, bodyCRC, lengthB: bodyLength)
        return (crc, storedCRC)
    }
}

// MARK: - Streams

/// Reads a disc front to back, keeping a CRC of everything read.
private final class SequentialReader {
    let source: DiscSource
    private(set) var position: UInt64 = 0
    private(set) var crc: UInt32 = 0
    private var buffer = Data()
    private var bufferStart: UInt64 = 0
    private let isCancelled: () -> Bool
    private let progress: (Double) -> Void
    private var lastProgress: UInt64 = 0

    init(source: DiscSource, isCancelled: @escaping () -> Bool, progress: @escaping (Double) -> Void) {
        self.source = source
        self.isCancelled = isCancelled
        self.progress = progress
    }

    func read(_ count: Int) throws -> Data {
        guard count > 0 else { return Data() }
        var result = Data(capacity: count)
        while result.count < count {
            let avail = bufferStart + UInt64(buffer.count) - position
            if avail == 0 {
                if isCancelled() { throw DiscError.cancelled }
                guard position < source.discSize else { break }
                let n = Int(min(UInt64(4 << 20), source.discSize - position))
                buffer = try source.read(at: position, count: n)
                bufferStart = position
                if buffer.isEmpty { break }
                continue
            }
            let o = Int(position - bufferStart)
            let n = min(Int(avail), count - result.count)
            result.append(buffer[(buffer.startIndex + o)..<(buffer.startIndex + o + n)])
            position += UInt64(n)
        }
        result.withUnsafeBytes { crc = CRC32.update(crc, $0) }
        if position - lastProgress >= 16 << 20 {
            lastProgress = position
            progress(min(0.999, Double(position) / Double(max(source.discSize, 1))))
        }
        return result
    }

    func copy(_ count: Int, to output: OutputFile) throws {
        var left = count
        while left > 0 {
            let n = min(left, 4 << 20)
            try output.write(try read(n))
            left -= n
        }
    }
}

/// Buffered writes to a file descriptor, keeping a CRC of the file data after the FST.
private final class OutputFile {
    let fd: Int32
    private(set) var position: UInt64 = 0
    private(set) var filesCRC: UInt32 = 0
    private var trackCRC = false
    private var pending = Data()

    init(fd: Int32) { self.fd = fd }

    func startFilesCRC() { trackCRC = true; filesCRC = 0 }

    func write(_ bytes: [UInt8]) throws { try bytes.withUnsafeBytes { try write(raw: $0) } }
    func write(_ data: Data) throws { try data.withUnsafeBytes { try write(raw: $0) } }

    func zeros(_ count: Int) throws {
        guard count > 0 else { return }
        try write([UInt8](repeating: 0, count: count))
    }

    private func write(raw: UnsafeRawBufferPointer) throws {
        guard raw.count > 0 else { return }
        if trackCRC { filesCRC = CRC32.update(filesCRC, raw) }
        pending.append(raw.bindMemory(to: UInt8.self))
        position += UInt64(raw.count)
        if pending.count >= 8 << 20 { try flush() }
    }

    func flush() throws {
        try pending.withUnsafeBytes { try writeAll($0, at: nil) }
        pending.removeAll(keepingCapacity: true)
    }

    func write(_ bytes: [UInt8], at offset: UInt64) throws {
        try bytes.withUnsafeBytes { try writeAll($0, at: offset) }
    }

    private func writeAll(_ buf: UnsafeRawBufferPointer, at offset: UInt64?) throws {
        var done = 0
        while done < buf.count {
            let n = offset.map { pwrite(fd, buf.baseAddress! + done, buf.count - done, off_t($0) + off_t(done)) }
                ?? Darwin.write(fd, buf.baseAddress! + done, buf.count - done)
            if n < 0 {
                if errno == EINTR { continue }
                throw DiscError.unreadable(String(cString: strerror(errno)))
            }
            done += n
        }
    }
}

// MARK: - Byte helpers

private func be32(_ b: [UInt8], _ o: Int) -> UInt32 {
    UInt32(b[o]) << 24 | UInt32(b[o + 1]) << 16 | UInt32(b[o + 2]) << 8 | UInt32(b[o + 3])
}

private func put32(_ b: inout [UInt8], _ o: Int, _ v: UInt32) {
    b[o] = UInt8(v >> 24); b[o + 1] = UInt8(truncatingIfNeeded: v >> 16)
    b[o + 2] = UInt8(truncatingIfNeeded: v >> 8); b[o + 3] = UInt8(truncatingIfNeeded: v)
}

private func be32Bytes(_ v: UInt32) -> [UInt8] {
    [UInt8(v >> 24), UInt8(truncatingIfNeeded: v >> 16), UInt8(truncatingIfNeeded: v >> 8), UInt8(truncatingIfNeeded: v)]
}
