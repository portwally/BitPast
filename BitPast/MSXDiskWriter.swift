import Foundation

// MARK: - MSX Disk Writer
// MSX disk image writer supporting DSK format (MSX-DOS FAT12)

/// Stateless apart from constants, so disks can be written off the main thread.
nonisolated final class MSXDiskWriter: @unchecked Sendable {
    static let shared = MSXDiskWriter()
    private init() {}

    // MARK: - MSX Disk Constants

    private let sectorSize = 512
    private let sectorsPerCluster = 2
    private let reservedSectors = 1
    private let numberOfFATs = 2
    private let rootDirEntries = 112

    // MARK: - Public Interface

    func createDiskImage(at url: URL, volumeName: String, size: DiskSize, files: [(url: URL, name: String)]) -> Bool {
        let geometry = diskGeometry(for: size)
        let totalSectors = geometry.totalSectors
        let bytesPerCluster = sectorSize * sectorsPerCluster

        // FAT size calculation
        let fatSectors = ((totalSectors / sectorsPerCluster) * 3 / 2 + sectorSize - 1) / sectorSize
        let rootDirSectors = (rootDirEntries * 32 + sectorSize - 1) / sectorSize
        let dataStartSector = reservedSectors + numberOfFATs * fatSectors + rootDirSectors

        var diskData = Data(count: totalSectors * sectorSize)

        // Boot sector with MSX-DOS signature
        initializeBootSector(
            in: &diskData,
            volumeName: volumeName,
            geometry: geometry,
            fatSectors: fatSectors
        )

        // Initialize FATs
        let fat1Offset = reservedSectors * sectorSize
        let fat2Offset = fat1Offset + fatSectors * sectorSize

        // Media descriptor in FAT
        diskData[fat1Offset] = geometry.mediaDescriptor
        diskData[fat1Offset + 1] = 0xFF
        diskData[fat1Offset + 2] = 0xFF

        // Copy to second FAT
        for i in 0..<(fatSectors * sectorSize) {
            diskData[fat2Offset + i] = diskData[fat1Offset + i]
        }

        // Root directory
        let rootDirOffset = (reservedSectors + numberOfFATs * fatSectors) * sectorSize

        // Calculate available data space
        let totalDataClusters = (totalSectors * sectorSize - dataStartSector * sectorSize) / bytesPerCluster

        // Write files
        var nextCluster = 2
        var dirEntryIndex = 0

        let names = DiskNameTracker()
        for file in files {
            guard let fileData = try? Data(contentsOf: file.url) else {
                DiskWriteReport.skip(file.name, reason: "file could not be read")
                continue
            }

            // Check if there's enough space for this file
            let clustersNeeded = (fileData.count + bytesPerCluster - 1) / bytesPerCluster
            if nextCluster - 2 + clustersNeeded > totalDataClusters {
                DiskWriteReport.skip(file.name, reason: "disk full")
                continue
            }

            // Check if there's room in the root directory
            if dirEntryIndex >= rootDirEntries {
                DiskWriteReport.skip(file.name, reason: "directory full")
                continue
            }

            // Use the provided name, get extension from URL
            let ext = file.url.pathExtension
            let (rawName, fileExt) = splitFileName("\(file.name).\(ext)")
            let fileName = names.claim(rawName, maxLength: 8)
            let startCluster = nextCluster

            // Write file data
            var remaining = fileData
            var currentCluster = startCluster
            var clusterList: [Int] = []

            while !remaining.isEmpty {
                let chunk = remaining.prefix(bytesPerCluster)
                remaining = remaining.dropFirst(bytesPerCluster)

                let clusterOffset = dataStartSector * sectorSize + (currentCluster - 2) * bytesPerCluster
                for (i, byte) in chunk.enumerated() {
                    diskData[clusterOffset + i] = byte
                }

                clusterList.append(currentCluster)
                currentCluster += 1
            }

            // Update FAT chain
            for (i, cluster) in clusterList.enumerated() {
                let nextC = (i < clusterList.count - 1) ? clusterList[i + 1] : 0xFFF
                writeFAT12Entry(in: &diskData, fatOffset: fat1Offset, cluster: cluster, value: nextC)
                writeFAT12Entry(in: &diskData, fatOffset: fat2Offset, cluster: cluster, value: nextC)
            }

            // Add directory entry
            addDirectoryEntry(
                in: &diskData,
                dirOffset: rootDirOffset,
                entryIndex: dirEntryIndex,
                fileName: fileName,
                fileExt: fileExt,
                startCluster: startCluster,
                fileSize: fileData.count
            )

            dirEntryIndex += 1
            nextCluster = currentCluster
        }

        // Write to file
        do {
            try diskData.write(to: url)
            Log.debug("MSXDiskWriter: Created DSK at \(url.path)")
            return true
        } catch {
            Log.error("MSXDiskWriter: Failed to write DSK: \(error)")
            return false
        }
    }

    // MARK: - Boot Sector

    private func initializeBootSector(in data: inout Data, volumeName: String,
                                      geometry: DiskGeometry, fatSectors: Int) {
        // Jump instruction
        data[0] = 0xEB
        data[1] = 0xFE
        data[2] = 0x90

        // OEM name (MSX signature)
        let oem = "MSX     "
        for (i, char) in oem.prefix(8).enumerated() {
            data[3 + i] = char.asciiValue ?? 0x20
        }

        // Bytes per sector
        data[11] = UInt8(sectorSize & 0xFF)
        data[12] = UInt8((sectorSize >> 8) & 0xFF)

        // Sectors per cluster
        data[13] = UInt8(sectorsPerCluster)

        // Reserved sectors
        data[14] = UInt8(reservedSectors)
        data[15] = 0

        // Number of FATs
        data[16] = UInt8(numberOfFATs)

        // Root directory entries
        data[17] = UInt8(rootDirEntries & 0xFF)
        data[18] = UInt8((rootDirEntries >> 8) & 0xFF)

        // Total sectors
        data[19] = UInt8(geometry.totalSectors & 0xFF)
        data[20] = UInt8((geometry.totalSectors >> 8) & 0xFF)

        // Media descriptor
        data[21] = geometry.mediaDescriptor

        // Sectors per FAT
        data[22] = UInt8(fatSectors & 0xFF)
        data[23] = UInt8((fatSectors >> 8) & 0xFF)

        // Sectors per track
        data[24] = UInt8(geometry.sectorsPerTrack)
        data[25] = 0

        // Number of heads
        data[26] = UInt8(geometry.heads)
        data[27] = 0

        // Hidden sectors
        data[28] = 0
        data[29] = 0

        // Boot signature (for MSX-DOS 2)
        data[510] = 0x00
        data[511] = 0x00
    }

    // MARK: - FAT12

    private func writeFAT12Entry(in data: inout Data, fatOffset: Int, cluster: Int, value: Int) {
        let offset = fatOffset + (cluster * 3) / 2

        if cluster % 2 == 0 {
            data[offset] = UInt8(value & 0xFF)
            data[offset + 1] = (data[offset + 1] & 0xF0) | UInt8((value >> 8) & 0x0F)
        } else {
            data[offset] = (data[offset] & 0x0F) | UInt8((value & 0x0F) << 4)
            data[offset + 1] = UInt8((value >> 4) & 0xFF)
        }
    }

    // MARK: - Directory Entry

    private func addDirectoryEntry(in data: inout Data, dirOffset: Int, entryIndex: Int,
                                   fileName: String, fileExt: String, startCluster: Int, fileSize: Int) {
        let entryOffset = dirOffset + entryIndex * 32

        // Filename (8 chars, space padded)
        let paddedName = fileName.uppercased().padding(toLength: 8, withPad: " ", startingAt: 0)
        for (i, char) in paddedName.prefix(8).enumerated() {
            data[entryOffset + i] = char.asciiValue ?? 0x20
        }

        // Extension (3 chars, space padded)
        let paddedExt = fileExt.uppercased().padding(toLength: 3, withPad: " ", startingAt: 0)
        for (i, char) in paddedExt.prefix(3).enumerated() {
            data[entryOffset + 8 + i] = char.asciiValue ?? 0x20
        }

        // Attributes (archive)
        data[entryOffset + 11] = 0x20

        // Reserved
        for i in 12..<22 {
            data[entryOffset + i] = 0
        }

        // Time and date
        data[entryOffset + 22] = 0x00
        data[entryOffset + 23] = 0x00
        data[entryOffset + 24] = 0x21  // Jan 1, 1980
        data[entryOffset + 25] = 0x00

        // Start cluster
        data[entryOffset + 26] = UInt8(startCluster & 0xFF)
        data[entryOffset + 27] = UInt8((startCluster >> 8) & 0xFF)

        // File size
        data[entryOffset + 28] = UInt8(fileSize & 0xFF)
        data[entryOffset + 29] = UInt8((fileSize >> 8) & 0xFF)
        data[entryOffset + 30] = UInt8((fileSize >> 16) & 0xFF)
        data[entryOffset + 31] = UInt8((fileSize >> 24) & 0xFF)
    }

    // MARK: - Helpers

    private struct DiskGeometry {
        let totalSectors: Int
        let sectorsPerTrack: Int
        let heads: Int
        let mediaDescriptor: UInt8
    }

    private func diskGeometry(for size: DiskSize) -> DiskGeometry {
        switch size {
        case .kb360:
            // MSX 1DD: 80 tracks on one side, media $F8
            return DiskGeometry(totalSectors: 720, sectorsPerTrack: 9, heads: 1, mediaDescriptor: 0xF8)
        case .kb720:
            return DiskGeometry(totalSectors: 1440, sectorsPerTrack: 9, heads: 2, mediaDescriptor: 0xF9)
        default:
            return DiskGeometry(totalSectors: 1440, sectorsPerTrack: 9, heads: 2, mediaDescriptor: 0xF9)
        }
    }

    private func splitFileName(_ name: String) -> (String, String) {
        var baseName = name.uppercased()
        var ext = ""

        if let dotIndex = baseName.lastIndex(of: ".") {
            ext = String(baseName[baseName.index(after: dotIndex)...])
            baseName = String(baseName[..<dotIndex])
        }

        // Clean to valid characters
        baseName = baseName.filter { char in
            let ascii = char.asciiValue ?? 0
            return (ascii >= 0x41 && ascii <= 0x5A) ||
                   (ascii >= 0x30 && ascii <= 0x39) ||
                   char == "_"
        }

        ext = ext.filter { char in
            let ascii = char.asciiValue ?? 0
            return (ascii >= 0x41 && ascii <= 0x5A) ||
                   (ascii >= 0x30 && ascii <= 0x39)
        }

        return (String(baseName.prefix(8)), String(ext.prefix(3)))
    }
}
