import Foundation
import Compression

// MARK: - CISO

/// Compact ISO: 0x8000-byte header containing a block-present map, followed by present blocks.
final class CISODiscSource: DiscSource {
    let format: DiscFormat = .ciso
    let file: RandomAccessFile
    let blockSize: UInt64
    /// Physical block index for each logical block, or nil if the block is absent (zeros).
    private var blockMap: [Int?] = []
    let discSize: UInt64

    static let headerSize: UInt64 = 0x8000

    init(file: RandomAccessFile) throws {
        self.file = file
        let header = try file.read(at: 0, count: Int(Self.headerSize))
        guard header.count == Int(Self.headerSize) else { throw DiscError.corrupt("CISO header truncated") }
        blockSize = UInt64(header.le32(4))
        guard blockSize > 0, blockSize & (blockSize - 1) == 0 else { throw DiscError.corrupt("Invalid CISO block size") }
        var map: [Int?] = []
        var physical = 0
        var lastPresent = -1
        for i in 8..<header.count {
            if header[i] == 1 {
                map.append(physical)
                physical += 1
                lastPresent = i - 8
            } else {
                map.append(nil)
            }
        }
        blockMap = map
        let logical = UInt64(lastPresent + 1) * blockSize
        // End at the last stored block (a trimmed ISO, which Swiss boots fine) rather than padding
        // every image to a full disc; the final block is clipped to the real disc size.
        discSize = min(logical, DiscOpener.gameCubeDiscSize)
    }

    func read(at offset: UInt64, count: Int) throws -> Data {
        var out = Data(capacity: count)
        var pos = offset
        let end = min(offset + UInt64(count), discSize)
        while pos < end {
            let block = Int(pos / blockSize)
            let inBlock = pos % blockSize
            let n = Int(min(blockSize - inBlock, end - pos))
            if block < blockMap.count, let phys = blockMap[block] {
                let fileOffset = Self.headerSize + UInt64(phys) * blockSize + inBlock
                let chunk = try file.read(at: fileOffset, count: n)
                out.append(chunk)
                if chunk.count < n { out.append(Data(count: n - chunk.count)) }
            } else {
                out.append(Data(count: n))
            }
            pos += UInt64(n)
        }
        return out
    }
}

// MARK: - GCZ

/// Dolphin's GCZ format: zlib-compressed fixed-size blocks.
final class GCZDiscSource: DiscSource {
    let format: DiscFormat = .gcz
    let file: RandomAccessFile
    let discSize: UInt64
    let blockSize: UInt64
    private let blockPointers: [UInt64]
    private let dataOffset: UInt64
    private let compressedDataSize: UInt64
    private var cache: (index: Int, data: Data)?

    init(file: RandomAccessFile) throws {
        self.file = file
        let h = try file.read(at: 0, count: 32)
        guard h.count == 32 else { throw DiscError.corrupt("GCZ header truncated") }
        compressedDataSize = h.le64(8)
        discSize = h.le64(16)
        blockSize = UInt64(h.le32(24))
        let numBlocks = Int(h.le32(28))
        guard blockSize > 0, numBlocks > 0 else { throw DiscError.corrupt("Invalid GCZ header") }
        let ptrData = try file.read(at: 32, count: numBlocks * 8)
        var ptrs: [UInt64] = []
        ptrs.reserveCapacity(numBlocks)
        for i in 0..<numBlocks { ptrs.append(ptrData.le64(i * 8)) }
        blockPointers = ptrs
        dataOffset = 32 + UInt64(numBlocks) * 12
    }

    private func block(_ index: Int) throws -> Data {
        if let c = cache, c.index == index { return c.data }
        let raw = blockPointers[index]
        let uncompressed = raw & (1 << 63) != 0
        let start = raw & ~(1 << 63)
        let next: UInt64 = index + 1 < blockPointers.count
            ? (blockPointers[index + 1] & ~(1 << 63))
            : compressedDataSize
        let compressed = try file.read(at: dataOffset + start, count: Int(next - start))
        let result: Data
        if uncompressed {
            result = compressed
        } else {
            // zlib stream: skip the 2-byte header, Compression's ZLIB is raw DEFLATE.
            guard compressed.count > 2 else { throw DiscError.corrupt("GCZ block \(index) is empty") }
            result = try Inflate.rawDeflate(compressed.dropFirst(2), expectedSize: Int(blockSize))
        }
        cache = (index, result)
        return result
    }

    func read(at offset: UInt64, count: Int) throws -> Data {
        var out = Data(capacity: count)
        var pos = offset
        let end = min(offset + UInt64(count), discSize)
        while pos < end {
            let index = Int(pos / blockSize)
            let inBlock = Int(pos % blockSize)
            let n = Int(min(blockSize - UInt64(inBlock), end - pos))
            let b = try block(index)
            if inBlock + n <= b.count {
                out.append(b.subdata(in: inBlock..<(inBlock + n)))
            } else {
                out.append(Data(count: n))
            }
            pos += UInt64(n)
        }
        return out
    }
}

enum Inflate {
    /// Decompresses a raw DEFLATE (or Apple-supported) buffer with a known output size.
    static func rawDeflate<D: DataProtocol>(_ input: D, expectedSize: Int, algorithm: compression_algorithm = COMPRESSION_ZLIB) throws -> Data {
        let src = Data(input)
        var out = Data(count: expectedSize)
        let written = out.withUnsafeMutableBytes { (dst: UnsafeMutableRawBufferPointer) -> Int in
            src.withUnsafeBytes { (s: UnsafeRawBufferPointer) -> Int in
                compression_decode_buffer(dst.bindMemory(to: UInt8.self).baseAddress!, expectedSize,
                                          s.bindMemory(to: UInt8.self).baseAddress!, src.count,
                                          nil, algorithm)
            }
        }
        guard written > 0 else { throw DiscError.corrupt("Decompression failed") }
        out.count = written
        return out
    }

    /// Streams an .xz container (used inside Swiss/GBI DOL files) to completion.
    static func xz(_ input: Data, limit: Int = 64 << 20) -> Data? {
        let bufSize = 1 << 20
        let dst = UnsafeMutablePointer<UInt8>.allocate(capacity: bufSize)
        defer { dst.deallocate() }
        var stream = compression_stream(dst_ptr: dst, dst_size: bufSize, src_ptr: dst, src_size: 0, state: nil)
        guard compression_stream_init(&stream, COMPRESSION_STREAM_DECODE, COMPRESSION_LZMA) == COMPRESSION_STATUS_OK else { return nil }
        defer { compression_stream_destroy(&stream) }
        var out = Data()
        var status = COMPRESSION_STATUS_OK
        input.withUnsafeBytes { (p: UnsafeRawBufferPointer) in
            stream.src_ptr = p.bindMemory(to: UInt8.self).baseAddress!
            stream.src_size = input.count
            while status == COMPRESSION_STATUS_OK && out.count < limit {
                stream.dst_ptr = dst
                stream.dst_size = bufSize
                status = compression_stream_process(&stream, Int32(COMPRESSION_STREAM_FINALIZE.rawValue))
                out.append(dst, count: bufSize - stream.dst_size)
            }
        }
        return status == COMPRESSION_STATUS_ERROR && out.isEmpty ? nil : out
    }
}
