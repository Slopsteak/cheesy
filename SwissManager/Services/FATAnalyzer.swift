import Foundation

/// Fragmentation report for one FAT/exFAT volume. Produced by reading the raw
/// file system (the macOS msdos driver cannot report physical file layout).
struct FragmentationReport: Codable, Sendable {
    struct FileEntry: Codable, Sendable, Hashable, Identifiable {
        var id: String { path }
        var path: String
        var size: UInt64
        var fragments: Int
    }
    var fileSystem: String
    var clusterSize: Int
    var totalClusters: Int
    var freeClusters: Int
    /// Number of separate free-space runs; a high number means new files will fragment.
    var freeRuns: Int
    var largestFreeRun: Int   // in clusters
    var dataRegionOffset: UInt64 // bytes from partition start
    var files: [FileEntry]
    /// Every free run in on-disk order (cluster indexes are relative to the first data cluster).
    var freeRunList: [FreeRun] = []

    struct FreeRun: Codable, Sendable, Hashable {
        var start: Int
        var length: Int
    }

    /// Swiss can track at most this many fragments per file (MAX_FRAGS in Swiss source).
    static let swissFragmentLimit = 40
    /// Extra clusters a new file's run must have (see `fillerBytes`).
    static let placementSlack = 2

    var fragmentedFiles: [FileEntry] { files.filter { $0.fragments > 1 } }
    var unbootableFiles: [FileEntry] { files.filter { $0.fragments > Self.swissFragmentLimit } }
    var largestFreeRunBytes: UInt64 { UInt64(largestFreeRun) * UInt64(clusterSize) }

    /// macOS's FAT driver allocates first-fit and ignores F_ALLOCATECONTIG, so a new file
    /// first soaks up every gap in front of the first free run big enough to hold it.
    /// Returns how many bytes of filler must be written first so a file of `size` bytes
    /// lands in one piece, or nil if no free run is large enough.
    func fillerBytes(beforeFileOf size: UInt64) -> UInt64? {
        // Two spare clusters: macOS creates the file's "._" companion (one cluster) first,
        // and the folder may grow by a cluster for the new entry. Both land at the run's start.
        let needed = Int((size + UInt64(clusterSize) - 1) / UInt64(clusterSize)) + Self.placementSlack
        var before = 0
        for run in freeRunList {
            if run.length >= needed { return UInt64(before) * UInt64(clusterSize) }
            before += run.length
        }
        return nil
    }
}

/// Minimal read-only FAT16/FAT32/exFAT parser.
final class FATAnalyzer {
    enum AnalyzerError: LocalizedError {
        case unsupported(String)
        case io(String)
        var errorDescription: String? {
            switch self {
            case .unsupported(let s): return "Unsupported file system: \(s)"
            case .io(let s): return "Could not read the card: \(s)"
            }
        }
    }

    private let device: RawDevice?
    private let fd: Int32
    private var sectorSize = 512
    /// Skip the directory walk; only the free-space map is needed (fast).
    private var freeSpaceOnly = false

    /// Reads an already opened device. The device stays open after analysis.
    init(device: RawDevice) {
        self.device = device
        fd = device.fd
    }

    /// Opens `devicePath` directly (disk images, or the `--analyze-fat` debug mode as root).
    init(devicePath: String) throws {
        device = nil
        fd = open(devicePath, O_RDONLY)
        guard fd >= 0 else { throw AnalyzerError.io(String(cString: strerror(errno))) }
    }

    deinit { if device == nil { close(fd) } }

    /// Reads with sector alignment, which raw character devices require.
    private func read(_ offset: UInt64, _ count: Int) throws -> Data {
        let align = UInt64(max(sectorSize, 512))
        let start = offset / align * align
        let end = (offset + UInt64(count) + align - 1) / align * align
        let len = Int(end - start)
        var buf = Data(count: len)
        let n = buf.withUnsafeMutableBytes { pread(fd, $0.baseAddress, len, off_t(start)) }
        guard n >= 0 else { throw AnalyzerError.io(String(cString: strerror(errno))) }
        let skip = Int(offset - start)
        guard n >= skip + count else { throw AnalyzerError.io("short read") }
        return buf.subdata(in: skip..<(skip + count))
    }

    func analyze(freeSpaceOnly: Bool = false) throws -> FragmentationReport {
        self.freeSpaceOnly = freeSpaceOnly
        let boot = try read(0, 512)
        if boot.subdata(in: 3..<11) == Data("EXFAT   ".utf8) { return try analyzeExFAT(boot) }
        return try analyzeFAT(boot)
    }

    // MARK: FAT16/32

    private func analyzeFAT(_ b: Data) throws -> FragmentationReport {
        let bps = Int(UInt16(b[11]) | UInt16(b[12]) << 8)
        let spc = Int(b[13])
        let reserved = Int(UInt16(b[14]) | UInt16(b[15]) << 8)
        let numFATs = Int(b[16])
        let rootEntries = Int(UInt16(b[17]) | UInt16(b[18]) << 8)
        var totalSectors = Int(UInt16(b[19]) | UInt16(b[20]) << 8)
        if totalSectors == 0 { totalSectors = Int(b.le32(32)) }
        var fatSize = Int(UInt16(b[22]) | UInt16(b[23]) << 8)
        let isFAT32 = fatSize == 0
        if isFAT32 { fatSize = Int(b.le32(36)) }
        guard bps >= 512, spc > 0, numFATs > 0, fatSize > 0 else { throw AnalyzerError.unsupported("not a FAT volume") }
        sectorSize = bps
        let rootDirSectors = (rootEntries * 32 + bps - 1) / bps
        let firstDataSector = reserved + numFATs * fatSize + rootDirSectors
        let clusters = (totalSectors - firstDataSector) / spc
        let clusterSize = bps * spc
        let fatBytes = try read(UInt64(reserved * bps), fatSize * bps)
        let entryCount = clusters + 2

        func next(_ c: Int) -> Int {
            if isFAT32 { return Int(fatBytes.le32(c * 4) & 0x0FFF_FFFF) }
            return Int(UInt16(fatBytes[c * 2]) | UInt16(fatBytes[c * 2 + 1]) << 8)
        }
        let eoc = isFAT32 ? 0x0FFF_FFF8 : 0xFFF8

        func chain(_ first: Int) -> [Int] {
            var out: [Int] = []
            var c = first
            var guardCount = 0
            while c >= 2 && c < entryCount && c < eoc && guardCount < entryCount {
                out.append(c)
                c = next(c)
                guardCount += 1
            }
            return out
        }
        func clusterOffset(_ c: Int) -> UInt64 { UInt64(firstDataSector + (c - 2) * spc) * UInt64(bps) }

        var files: [FragmentationReport.FileEntry] = []

        func parseDir(_ data: Data, path: String, depth: Int) throws {
            guard depth < 32, !freeSpaceOnly else { return }
            var lfnParts: [Int: String] = [:]
            var i = 0
            while i + 32 <= data.count {
                let e = data.subdata(in: i..<(i + 32))
                i += 32
                let first = e[0]
                if first == 0x00 { break }
                if first == 0xE5 { lfnParts.removeAll(); continue }
                let attr = e[11]
                if attr == 0x0F {
                    let seq = Int(first & 0x1F)
                    var units: [UInt16] = []
                    for r in [1..<11, 14..<26, 28..<32] {
                        for k in stride(from: r.lowerBound, to: r.upperBound, by: 2) {
                            let u = UInt16(e[k]) | UInt16(e[k + 1]) << 8
                            if u == 0 || u == 0xFFFF { break }
                            units.append(u)
                        }
                    }
                    lfnParts[seq] = String(decoding: units, as: UTF16.self)
                    continue
                }
                if attr & 0x08 != 0 { lfnParts.removeAll(); continue } // volume label
                var name: String
                if !lfnParts.isEmpty {
                    name = lfnParts.keys.sorted().compactMap { lfnParts[$0] }.joined()
                } else {
                    // NT case flags: 0x08 = lowercase base name, 0x10 = lowercase extension.
                    var base = String(decoding: e[0..<8], as: UTF8.self).trimmingCharacters(in: .whitespaces)
                    var ext = String(decoding: e[8..<11], as: UTF8.self).trimmingCharacters(in: .whitespaces)
                    if e[12] & 0x08 != 0 { base = base.lowercased() }
                    if e[12] & 0x10 != 0 { ext = ext.lowercased() }
                    name = ext.isEmpty ? base : "\(base).\(ext)"
                }
                lfnParts.removeAll()
                if name == "." || name == ".." { continue }
                let hi = isFAT32 ? Int(UInt16(e[20]) | UInt16(e[21]) << 8) : 0
                let lo = Int(UInt16(e[26]) | UInt16(e[27]) << 8)
                let firstCluster = hi << 16 | lo
                let size = UInt64(e.le32(28))
                let full = path.isEmpty ? name : "\(path)/\(name)"
                let clusters = firstCluster >= 2 ? chain(firstCluster) : []
                if attr & 0x10 != 0 {
                    var dir = Data()
                    for c in clusters { dir.append(try read(clusterOffset(c), clusterSize)) }
                    try parseDir(dir, path: full, depth: depth + 1)
                } else {
                    files.append(.init(path: full, size: size, fragments: Self.countRuns(clusters)))
                }
            }
        }

        if isFAT32 {
            var root = Data()
            for c in chain(Int(b.le32(44))) { root.append(try read(clusterOffset(c), clusterSize)) }
            try parseDir(root, path: "", depth: 0)
        } else {
            let root = try read(UInt64((reserved + numFATs * fatSize) * bps), rootDirSectors * bps)
            try parseDir(root, path: "", depth: 0)
        }

        var free = 0, runs = 0, largest = 0, current = 0
        var runList: [FragmentationReport.FreeRun] = []
        for c in 2..<entryCount {
            if next(c) == 0 {
                free += 1
                current += 1
                if current == 1 { runs += 1; runList.append(.init(start: c - 2, length: 0)) }
                runList[runList.count - 1].length = current
                largest = max(largest, current)
            } else {
                current = 0
            }
        }
        return FragmentationReport(fileSystem: isFAT32 ? "FAT32" : "FAT16", clusterSize: clusterSize,
                                   totalClusters: clusters, freeClusters: free, freeRuns: runs,
                                   largestFreeRun: largest, dataRegionOffset: UInt64(firstDataSector * bps),
                                   files: files.sorted { $0.path < $1.path }, freeRunList: runList)
    }

    static func countRuns(_ clusters: [Int]) -> Int {
        guard !clusters.isEmpty else { return 0 }
        var runs = 1
        for i in 1..<clusters.count where clusters[i] != clusters[i - 1] + 1 { runs += 1 }
        return runs
    }

    // MARK: exFAT

    private func analyzeExFAT(_ b: Data) throws -> FragmentationReport {
        let fatOffset = Int(b.le32(80))
        let fatLength = Int(b.le32(84))
        let heapOffset = Int(b.le32(88))
        let clusterCount = Int(b.le32(92))
        let rootCluster = Int(b.le32(96))
        let bpsShift = Int(b[108])
        let spcShift = Int(b[109])
        let bps = 1 << bpsShift
        sectorSize = bps
        let clusterSize = bps << spcShift
        let fat = try read(UInt64(fatOffset * bps), fatLength * bps)

        func clusterOffset(_ c: Int) -> UInt64 { UInt64(heapOffset) * UInt64(bps) + UInt64(c - 2) * UInt64(clusterSize) }
        func chain(_ first: Int, length: UInt64, contiguous: Bool) -> [Int] {
            let n = Int((length + UInt64(clusterSize) - 1) / UInt64(clusterSize))
            if contiguous { return n == 0 ? [] : Array(first..<(first + n)) }
            var out: [Int] = []
            var c = first
            while c >= 2 && c < clusterCount + 2 && out.count < clusterCount {
                out.append(c)
                c = Int(fat.le32(c * 4))
                if c >= 0xFFFF_FFF7 { break }
            }
            return out
        }
        func readChain(_ clusters: [Int]) throws -> Data {
            var d = Data()
            for c in clusters { d.append(try read(clusterOffset(c), clusterSize)) }
            return d
        }

        var files: [FragmentationReport.FileEntry] = []
        var bitmap: (cluster: Int, length: UInt64)?

        func parseDir(_ data: Data, path: String, depth: Int) throws {
            // exFAT keeps the allocation bitmap's location in the root folder, so read that one.
            guard depth < 32, !(freeSpaceOnly && depth > 0) else { return }
            var i = 0
            while i + 32 <= data.count {
                let type = data[i]
                if type == 0x00 { break }
                if type == 0x81 { bitmap = (Int(data.le32(i + 20)), data.le64(i + 24)) }
                guard type == 0x85 else { i += 32; continue }
                let secondary = Int(data[i + 1])
                let attrs = UInt16(data[i + 4]) | UInt16(data[i + 5]) << 8
                guard i + (secondary + 1) * 32 <= data.count else { break }
                let s = i + 32
                let flags = data[s + 1]
                let nameLength = Int(data[s + 3])
                let first = Int(data.le32(s + 20))
                let length = data.le64(s + 24)
                var units: [UInt16] = []
                var k = s + 32
                while k < i + (secondary + 1) * 32 && units.count < nameLength {
                    if data[k] == 0xC1 {
                        for j in stride(from: k + 2, to: k + 32, by: 2) where units.count < nameLength {
                            units.append(UInt16(data[j]) | UInt16(data[j + 1]) << 8)
                        }
                    }
                    k += 32
                }
                let name = String(decoding: units, as: UTF16.self)
                let full = path.isEmpty ? name : "\(path)/\(name)"
                let clusters = first >= 2 ? chain(first, length: length, contiguous: flags & 0x02 != 0) : []
                if attrs & 0x10 != 0 {
                    try parseDir(try readChain(clusters), path: full, depth: depth + 1)
                } else {
                    files.append(.init(path: full, size: length, fragments: Self.countRuns(clusters)))
                }
                i += (secondary + 1) * 32
            }
        }
        try parseDir(try readChain(chain(rootCluster, length: 0, contiguous: false)), path: "", depth: 0)

        var free = 0, runs = 0, largest = 0
        var runList: [FragmentationReport.FreeRun] = []
        if let bm = bitmap {
            let bits = try readChain(chain(bm.cluster, length: bm.length, contiguous: true))
            var current = 0
            for c in 0..<clusterCount {
                let used = c / 8 < bits.count && bits[c / 8] & (1 << (c % 8)) != 0
                if !used {
                    free += 1; current += 1
                    if current == 1 { runs += 1; runList.append(.init(start: c, length: 0)) }
                    runList[runList.count - 1].length = current
                    largest = max(largest, current)
                } else { current = 0 }
            }
        }
        return FragmentationReport(fileSystem: "exFAT", clusterSize: clusterSize, totalClusters: clusterCount,
                                   freeClusters: free, freeRuns: runs, largestFreeRun: largest,
                                   dataRegionOffset: UInt64(heapOffset * bps), files: files.sorted { $0.path < $1.path },
                                   freeRunList: runList)
    }
}
