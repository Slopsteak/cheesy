import Foundation

/// Formats SD cards with a layout tuned for Swiss:
/// MBR partition table, FAT32 (or exFAT), large clusters so big disc images
/// need few FAT lookups, and the data region aligned to the card's 4 MiB erase
/// blocks like the SD Association's formatter does.
enum SDFormatter {
    enum FileSystem: String, CaseIterable, Identifiable {
        case fat32 = "FAT32"
        case exfat = "exFAT"
        var id: String { rawValue }
    }

    struct Options {
        var name: String = "GAMECUBE"
        var fileSystem: FileSystem = .fat32
        var clusterSize: Int = 64 * 1024
        var alignData = true
    }

    static let clusterChoices = [16 * 1024, 32 * 1024, 64 * 1024]

    /// 64 KiB clusters for cards 32 GB and up, 32 KiB below. Swiss reads large
    /// contiguous runs, so bigger clusters mean fewer chain lookups and less
    /// fragmentation; the wasted slack is negligible next to ~1.4 GB disc images.
    static func recommendedClusterSize(capacity: UInt64) -> Int {
        capacity >= 30_000_000_000 ? 64 * 1024 : 32 * 1024
    }

    struct Target {
        var wholeDisk: String       // "disk4"
        var mediaName: String
        var size: UInt64
        var isInternal: Bool
        var isRemovable: Bool
    }

    /// Resolves the whole-disk device behind a mounted volume and refuses anything unsafe.
    static func target(for drive: DriveInfo) async throws -> Target {
        guard let bsd = drive.bsdName else { throw SystemTools.Failure(message: "Could not find the device for \(drive.name).") }
        let part = try await SystemTools.diskInfo(bsd)
        guard let whole = part["ParentWholeDisk"] as? String else { throw SystemTools.Failure(message: "Could not find the card's disk.") }
        let disk = try await SystemTools.diskInfo(whole)
        let isInternal = (disk["Internal"] as? Bool) ?? true
        let removable = ((disk["Removable"] as? Bool) ?? false) || ((disk["RemovableMediaOrExternalDevice"] as? Bool) ?? false)
            || ((disk["Ejectable"] as? Bool) ?? false)
        let size = UInt64((disk["Size"] as? Int) ?? 0)
        let t = Target(wholeDisk: whole, mediaName: (disk["MediaName"] as? String) ?? "", size: size,
                       isInternal: isInternal, isRemovable: removable)
        if t.isInternal && !(disk["VirtualOrPhysical"] as? String == "Virtual") {
            throw SystemTools.Failure(message: "\(drive.name) is on an internal disk. Cheesy only formats removable cards.")
        }
        if size > 2_200_000_000_000 {
            throw SystemTools.Failure(message: "The disk is larger than 2 TB, which is not an SD card Swiss can use.")
        }
        return t
    }

    /// FAT32 reserved-sector count that puts the first data cluster on a 4 MiB boundary,
    /// using the same FAT sizing math as newfs_msdos.
    static func alignedReservedSectors(partitionOffsetSectors: UInt64, partitionSectors: UInt64,
                                       sectorsPerCluster: UInt64, alignSectors: UInt64 = 8192) -> UInt64 {
        func fatSectors(_ reserved: UInt64) -> UInt64 {
            let fats: UInt64 = 2
            let x1 = reserved + 1 * fats
            let clusters = (partitionSectors - x1) * 512 * 2 / (sectorsPerCluster * 512 * 2 + 8 * fats)
            return ((2 + clusters) * 8 + 1023) / 1024
        }
        for reserved in UInt64(32)...UInt64(32 + alignSectors * 2) where reserved <= 65535 {
            let dataStart = partitionOffsetSectors + reserved + 2 * fatSectors(reserved)
            if dataStart % alignSectors == 0 { return reserved }
        }
        return 32
    }

    /// FAT32 needs at least 65,525 clusters; halve the cluster size until the card has enough.
    static func largestValidFAT32Cluster(requested: Int, partitionBytes: UInt64) -> Int {
        var size = requested
        while size > 4096 && partitionBytes / UInt64(size) < 66_000 { size /= 2 }
        return size
    }

    /// Erases the card. Everything on it is lost.
    static func format(drive: DriveInfo, options: Options, log: @escaping @MainActor (String) -> Void) async throws -> String {
        let t = try await target(for: drive)
        let name = sanitizedName(options.name)
        let dev = "/dev/\(t.wholeDisk)"
        await log("Partitioning \(dev) (MBR)")
        let fsArg = options.fileSystem == .fat32 ? "FAT32" : "ExFAT"
        let erase = ["eraseDisk", fsArg, name, "MBRFormat", dev]
        do {
            try await SystemTools.run("/usr/sbin/diskutil", erase)
        } catch {
            try await SystemTools.runAsAdmin((["/usr/sbin/diskutil"] + erase).map(SystemTools.shellQuote).joined(separator: " "),
                                             prompt: "Cheesy needs permission to erase \(drive.name).")
        }
        let partition = try await firstPartition(of: t.wholeDisk)
        let info = try await SystemTools.diskInfo(partition)
        let offset = UInt64((info["PartitionMapPartitionOffset"] as? Int) ?? 1_048_576) / 512
        let partSectors = UInt64((info["Size"] as? Int) ?? Int(t.size)) / 512

        let newfs: (tool: String, arguments: [String])
        switch options.fileSystem {
        case .fat32:
            let clusterSize = largestValidFAT32Cluster(requested: options.clusterSize, partitionBytes: partSectors * 512)
            if clusterSize != options.clusterSize {
                await log("\(options.clusterSize / 1024) KiB clusters are too large for a card this small; using \(clusterSize / 1024) KiB")
            }
            let spc = UInt64(clusterSize / 512)
            let reserved = options.alignData
                ? alignedReservedSectors(partitionOffsetSectors: offset, partitionSectors: partSectors, sectorsPerCluster: spc)
                : 32
            await log("Creating FAT32 with \(clusterSize / 1024) KiB clusters, \(reserved) reserved sectors")
            newfs = ("/sbin/newfs_msdos", ["-F", "32", "-b", String(clusterSize), "-r", String(reserved), "-v", name])
        case .exfat:
            await log("Creating exFAT with \(options.clusterSize / 1024) KiB clusters")
            newfs = ("/sbin/newfs_exfat", ["-b", String(options.clusterSize), "-v", name])
        }
        try await SystemTools.run("/usr/sbin/diskutil", ["unmount", "force", partition])
        do {
            // newfs gets the device as its stdin, so it needs no privileges of its own (see RawDevice).
            let device = try await RawDevice.open("/dev/r\(partition)", access: .readWrite,
                                                  reason: "Cheesy wants to format \(drive.name) with Swiss-optimized settings.")
            try await SystemTools.run(newfs.tool, newfs.arguments + ["/dev/stdin"],
                                      stdin: FileHandle(fileDescriptor: device.fd, closeOnDealloc: false))
            withExtendedLifetime(device) {}  // Keep the descriptor open until newfs has finished.
        } catch {
            _ = try? await SystemTools.run("/usr/sbin/diskutil", ["mount", partition])
            throw error
        }
        try await SystemTools.run("/usr/sbin/diskutil", ["mount", partition])
        await log("Formatted as \(name)")
        return partition
    }

    static func firstPartition(of whole: String) async throws -> String {
        let xml = try await SystemTools.run("/usr/sbin/diskutil", ["list", "-plist", whole])
        guard let data = xml.data(using: .utf8),
              let plist = try PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any],
              let all = plist["AllDisksAndPartitions"] as? [[String: Any]],
              let parts = all.first?["Partitions"] as? [[String: Any]],
              let id = parts.first?["DeviceIdentifier"] as? String else {
            throw SystemTools.Failure(message: "The card has no partition after erasing.")
        }
        return id
    }

    /// FAT volume labels: up to 11 uppercase characters, no special characters.
    static func sanitizedName(_ s: String) -> String {
        let allowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "_-"))
        let cleaned = s.uppercased().unicodeScalars.filter { allowed.contains($0) && $0.isASCII }
        let str = String(String.UnicodeScalarView(cleaned)).prefix(11)
        return str.isEmpty ? "GAMECUBE" : String(str)
    }

    static func mountPoint(of partition: String) async -> URL? {
        guard let info = try? await SystemTools.diskInfo(partition), let mp = info["MountPoint"] as? String, !mp.isEmpty else { return nil }
        return URL(fileURLWithPath: mp, isDirectory: true)
    }
}
