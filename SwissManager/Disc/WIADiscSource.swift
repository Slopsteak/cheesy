import Foundation

/// Reader for Dolphin's WIA and RVZ containers, GameCube discs only.
///
/// Supports the "none" and "zstd" compression methods, which covers every RVZ
/// file produced with Dolphin's defaults. RVZ junk-data packing is expanded with
/// the same lagged Fibonacci generator the discs were mastered with.
final class WIADiscSource: DiscSource {
    let format: DiscFormat
    let file: RandomAccessFile
    let discSize: UInt64
    let chunkSize: UInt64
    private let compression: UInt32
    private let isRVZ: Bool
    private let discHeader: Data
    private var rawEntries: [RawDataEntry] = []
    private var groups: [GroupEntry] = []
    private var cache: (index: Int, data: Data)?

    private struct RawDataEntry {
        var dataOffset: UInt64
        var dataSize: UInt64
        var groupIndex: Int
        var numberOfGroups: Int
    }

    private struct GroupEntry {
        var dataOffset: UInt64   // byte offset in file
        var dataSize: UInt32     // stored size (high bit: compressed, RVZ only)
        var packedSize: UInt32   // RVZ packed size (0 = not packed)
    }

    private enum Compression: UInt32 {
        case none = 0, purge = 1, bzip2 = 2, lzma = 3, lzma2 = 4, zstd = 5
    }

    init(file: RandomAccessFile) throws {
        self.file = file
        let h1 = try file.read(at: 0, count: 0x48)
        guard h1.count == 0x48 else { throw DiscError.corrupt("WIA header truncated") }
        isRVZ = h1.prefix(3) == Data("RVZ".utf8)
        format = isRVZ ? .rvz : .wia
        discSize = h1.be64(0x24)
        let h2Size = Int(h1.be32(0x0C))
        let h2 = try file.read(at: 0x48, count: h2Size)
        guard h2.count >= 0xDC else { throw DiscError.corrupt("WIA header 2 truncated") }
        let discType = h2.be32(0)
        guard discType == 1 else { throw DiscError.unsupportedFormat("Wii discs are not supported") }
        compression = h2.be32(4)
        chunkSize = UInt64(h2.be32(12))
        discHeader = h2.subdata(in: 16..<(16 + 0x80))
        guard let method = Compression(rawValue: compression), method == .none || method == .zstd else {
            throw DiscError.unsupportedFormat("\(format.displayName) compression method \(compression); re-save as RVZ (zstd) in Dolphin")
        }

        let rawCount = Int(h2.be32(0xB4))
        let rawOffset = h2.be64(0xB8)
        let rawSize = Int(h2.be32(0xC0))
        let groupCount = Int(h2.be32(0xC4))
        let groupOffset = h2.be64(0xC8)
        let groupSize = Int(h2.be32(0xD0))

        let rawData = try decompressTable(try file.read(at: rawOffset, count: rawSize), expected: rawCount * 24)
        for i in 0..<rawCount {
            let o = i * 24
            rawEntries.append(RawDataEntry(dataOffset: rawData.be64(o), dataSize: rawData.be64(o + 8),
                                           groupIndex: Int(rawData.be32(o + 16)),
                                           numberOfGroups: Int(rawData.be32(o + 20))))
        }
        let entrySize = isRVZ ? 12 : 8
        let groupData = try decompressTable(try file.read(at: groupOffset, count: groupSize), expected: groupCount * entrySize)
        for i in 0..<groupCount {
            let o = i * entrySize
            groups.append(GroupEntry(dataOffset: UInt64(groupData.be32(o)) << 2,
                                     dataSize: groupData.be32(o + 4),
                                     packedSize: isRVZ ? groupData.be32(o + 8) : 0))
        }
    }

    private func decompressTable(_ data: Data, expected: Int) throws -> Data {
        if compression == Compression.zstd.rawValue {
            return try ZstdDecoder.decompress(data, expectedSize: expected)
        }
        return data
    }

    // MARK: Reading

    func read(at offset: UInt64, count: Int) throws -> Data {
        var out = Data(count: count)
        let end = min(offset + UInt64(count), discSize)
        // Disc header (first 0x80 bytes) lives in header 2.
        if offset < 0x80 {
            let n = Int(min(0x80, end) - offset)
            out.replaceSubrange(0..<n, with: discHeader.subdata(in: Int(offset)..<(Int(offset) + n)))
        }
        for entry in rawEntries {
            // Raw data entries are aligned down to 0x8000 for group arithmetic.
            let skipped = entry.dataOffset % 0x8000
            let start = entry.dataOffset - skipped
            let size = entry.dataSize + skipped
            let entryEnd = start + size
            let lo = max(offset, entry.dataOffset)
            let hi = min(end, entry.dataOffset + entry.dataSize)
            guard lo < hi else { continue }
            var pos = lo
            while pos < hi {
                let groupInEntry = Int((pos - start) / chunkSize)
                let groupStart = start + UInt64(groupInEntry) * chunkSize
                let groupLength = min(chunkSize, entryEnd - groupStart)
                let data = try groupData(entry.groupIndex + groupInEntry, isoOffset: groupStart, length: Int(groupLength))
                let inGroup = Int(pos - groupStart)
                let n = Int(min(UInt64(data.count - inGroup), hi - pos))
                let dst = Int(pos - offset)
                out.replaceSubrange(dst..<(dst + n), with: data.subdata(in: inGroup..<(inGroup + n)))
                pos += UInt64(n)
            }
        }
        if end - offset < UInt64(count) { out.count = Int(end - offset) }
        return out
    }

    private func groupData(_ index: Int, isoOffset: UInt64, length: Int) throws -> Data {
        if let c = cache, c.index == index { return c.data }
        guard index < groups.count else { throw DiscError.corrupt("Group index out of range") }
        let g = groups[index]
        let storedSize = Int(g.dataSize & 0x7FFF_FFFF)
        var result: Data
        if storedSize == 0 {
            result = Data(count: length)
        } else {
            let stored = try file.read(at: g.dataOffset, count: storedSize)
            let compressed = !isRVZ || (g.dataSize & 0x8000_0000) != 0
            var payload = stored
            if compressed && compression == Compression.zstd.rawValue {
                payload = try ZstdDecoder.decompress(stored, expectedSize: g.packedSize != 0 ? Int(g.packedSize) : length)
            }
            if g.packedSize != 0 {
                result = try Self.unpackRVZ(payload, isoOffset: isoOffset, length: length)
            } else {
                result = payload
                if result.count < length { result.append(Data(count: length - result.count)) }
            }
        }
        cache = (index, result)
        return result
    }

    /// Expands RVZ packing: a sequence of [u32 size][literal bytes] or
    /// [u32 size|0x80000000][17×u32 seed] runs that regenerate junk data.
    static func unpackRVZ(_ packed: Data, isoOffset: UInt64, length: Int) throws -> Data {
        var out = Data(capacity: length)
        var p = 0
        var dataOffset = isoOffset
        let lfg = LaggedFibonacciGenerator()
        while out.count < length && p + 4 <= packed.count {
            let word = packed.be32(p)
            p += 4
            let size = Int(word & 0x7FFF_FFFF)
            if word & 0x8000_0000 != 0 {
                guard p + LaggedFibonacciGenerator.seedBytes <= packed.count else { throw DiscError.corrupt("RVZ seed truncated") }
                lfg.setSeed(packed.subdata(in: (packed.startIndex + p)..<(packed.startIndex + p + LaggedFibonacciGenerator.seedBytes)))
                p += LaggedFibonacciGenerator.seedBytes
                lfg.forward(Int(dataOffset % 0x8000))
                out.append(lfg.bytes(size))
            } else {
                guard p + size <= packed.count else { throw DiscError.corrupt("RVZ literal truncated") }
                out.append(packed.subdata(in: (packed.startIndex + p)..<(packed.startIndex + p + size)))
                p += size
            }
            dataOffset += UInt64(size)
        }
        if out.count < length { out.append(Data(count: length - out.count)) }
        if out.count > length { out.count = length }
        return out
    }
}

/// Junk-data generator used by Nintendo's disc mastering (as reimplemented in Dolphin).
final class LaggedFibonacciGenerator {
    static let k = 521
    static let j = 32
    static let seedSize = 17
    static let seedBytes = 17 * 4
    private var buffer = [UInt32](repeating: 0, count: 521)
    private var positionBytes = 0

    func setSeed(_ seed: Data) {
        positionBytes = 0
        for i in 0..<Self.seedSize { buffer[i] = seed.be32(i * 4) }
        for i in Self.seedSize..<Self.k {
            buffer[i] = (buffer[i - 17] << 23) ^ (buffer[i - 16] >> 9) ^ buffer[i - 1]
        }
        // Pre-apply the output shift and store values so their in-memory (little-endian)
        // bytes equal the big-endian output bytes.
        for i in 0..<Self.k {
            let x = buffer[i]
            buffer[i] = ((x & 0xFF00_FFFF) | ((x >> 2) & 0x00FF_0000)).byteSwapped
        }
        for _ in 0..<4 { step() }
    }

    private func step() {
        buffer.withUnsafeMutableBufferPointer { b in
            for i in 0..<Self.j { b[i] ^= b[i + Self.k - Self.j] }
            for i in Self.j..<Self.k { b[i] ^= b[i - Self.j] }
        }
    }

    func forward(_ count: Int) {
        positionBytes += count
        while positionBytes >= Self.k * 4 {
            step()
            positionBytes -= Self.k * 4
        }
    }

    func bytes(_ count: Int) -> Data {
        var out = Data(count: count)
        var remaining = count
        var dst = 0
        out.withUnsafeMutableBytes { (o: UnsafeMutableRawBufferPointer) in
            while remaining > 0 {
                let length = min(remaining, Self.k * 4 - positionBytes)
                buffer.withUnsafeBytes { src in
                    o.baseAddress!.advanced(by: dst).copyMemory(from: src.baseAddress!.advanced(by: positionBytes), byteCount: length)
                }
                positionBytes += length
                remaining -= length
                dst += length
                if positionBytes == Self.k * 4 {
                    step()
                    positionBytes = 0
                }
            }
        }
        return out
    }
}

enum ZstdDecoder {
    static func decompress(_ input: Data, expectedSize: Int) throws -> Data {
        var out = Data(count: max(expectedSize, 1))
        let result = out.withUnsafeMutableBytes { (dst: UnsafeMutableRawBufferPointer) -> Int in
            input.withUnsafeBytes { (src: UnsafeRawBufferPointer) -> Int in
                ZSTD_decompress(dst.baseAddress, dst.count, src.baseAddress, src.count)
            }
        }
        if ZSTD_isError(result) != 0 { throw DiscError.corrupt("zstd error \(result)") }
        out.count = result
        return out
    }
}
