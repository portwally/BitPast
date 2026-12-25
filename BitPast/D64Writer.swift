import Foundation

// MARK: - D64 Disk Writer
// Commodore 64/VIC-20/Plus4 disk image writer supporting D64, D71, and D81 formats

/// Stateless apart from constants, so disks can be written off the main thread.
nonisolated final class D64Writer: @unchecked Sendable {
    static let shared = D64Writer()
    private init() {}

    private let sectorSize = 256

    // MARK: - Public Interface

    func createDiskImage(at url: URL, volumeName: String, format: DiskFormat, size: DiskSize, files: [URL]) -> Bool {
        // Convert to named files using URL's lastPathComponent
        let namedFiles = files.map { (url: $0, name: $0.deletingPathExtension().lastPathComponent) }
        return createDiskImageWithNames(at: url, volumeName: volumeName, format: format, size: size, files: namedFiles)
    }

    func createDiskImageWithNames(at url: URL, volumeName: String, format: DiskFormat, size: DiskSize, files: [(url: URL, name: String)]) -> Bool {
        switch format {
        case .d64:
            return createD64(at: url, volumeName: volumeName, files: files)
        case .d71:
            return createD71(at: url, volumeName: volumeName, files: files)
        case .d81:
            return createD81(at: url, volumeName: volumeName, files: files)
        default:
            Log.error("D64Writer: Unsupported format \(format)")
            return false
        }
    }

    // MARK: - Geometry

    /// Where things live on one CBM disk format.
    private struct Geometry {
        let tracks: Int
        let sectorsIn: (Int) -> Int
        let dirTrack: Int
        /// Sectors of the directory track, in the order the directory grows into them.
        let dirSectors: [Int]
        /// Sectors of the directory track used by the header and BAM.
        let systemSectors: [Int]
        /// Whole tracks never used for files (the D71's second BAM track).
        let reservedTracks: Set<Int>
        let offset: (Int, Int) -> Int

        var totalSectors: Int { (1...tracks).reduce(0) { $0 + sectorsIn($1) } }

        /// Every sector files may use, in allocation order.
        var dataSectors: [(track: Int, sector: Int)] {
            (1...tracks).filter { $0 != dirTrack && !reservedTracks.contains($0) }
                .flatMap { t in (0..<sectorsIn(t)).map { (track: t, sector: $0) } }
        }
    }

    nonisolated private static func spt1541(_ track: Int) -> Int {
        track <= 17 ? 21 : track <= 24 ? 19 : track <= 30 ? 18 : 17
    }

    nonisolated private static func offset1541(_ track: Int, _ sector: Int) -> Int {
        ((1..<track).reduce(0) { $0 + spt1541($1) } + sector) * 256
    }

    /// The 1541 directory interleave: 1, 4, 7 ... 18 sectors in all.
    private static let dirOrder1541 = [1, 4, 7, 10, 13, 16, 2, 5, 8, 11, 14, 17, 3, 6, 9, 12, 15, 18]

    private let d64Geometry = Geometry(
        tracks: 35, sectorsIn: D64Writer.spt1541, dirTrack: 18,
        dirSectors: D64Writer.dirOrder1541, systemSectors: [0], reservedTracks: [],
        offset: D64Writer.offset1541)

    private let d71Geometry = Geometry(
        tracks: 70, sectorsIn: { D64Writer.spt1541($0 > 35 ? $0 - 35 : $0) }, dirTrack: 18,
        dirSectors: D64Writer.dirOrder1541, systemSectors: [0], reservedTracks: [53],
        offset: { t, s in t <= 35 ? D64Writer.offset1541(t, s) : 683 * 256 + D64Writer.offset1541(t - 35, s) })

    private let d81Geometry = Geometry(
        tracks: 80, sectorsIn: { _ in 40 }, dirTrack: 40,
        dirSectors: Array(3..<40), systemSectors: [0, 1, 2], reservedTracks: [],
        offset: { t, s in ((t - 1) * 40 + s) * 256 })

    // MARK: - Disk Creation

    private func createD64(at url: URL, volumeName: String, files: [(url: URL, name: String)]) -> Bool {
        write(url: url, volumeName: volumeName, files: files, geometry: d64Geometry, kind: "D64")
    }

    private func createD71(at url: URL, volumeName: String, files: [(url: URL, name: String)]) -> Bool {
        write(url: url, volumeName: volumeName, files: files, geometry: d71Geometry, kind: "D71")
    }

    private func createD81(at url: URL, volumeName: String, files: [(url: URL, name: String)]) -> Bool {
        write(url: url, volumeName: volumeName, files: files, geometry: d81Geometry, kind: "D81")
    }

    private func write(url: URL, volumeName: String, files: [(url: URL, name: String)],
                       geometry g: Geometry, kind: String) -> Bool {
        var diskData = Data(count: g.totalSectors * sectorSize)
        let isD81 = g.dirTrack == 40

        // Sectors in use: (track, sector) pairs, turned into the BAM at the end
        var used = Set<[Int]>()
        for s in g.systemSectors { used.insert([g.dirTrack, s]) }
        for t in g.reservedTracks { for s in 0..<g.sectorsIn(t) { used.insert([t, s]) } }

        let names = DiskFileNames.unique(files.map(\.name), maxLength: 16) { self.cleanCBMFileName($0) }
        let free = g.dataSectors
        var nextFree = 0
        var dirSectorsUsed = 0   // directory sectors started so far
        var entryCount = 0

        for (index, file) in files.enumerated() {
            guard let fileData = try? Data(contentsOf: file.url) else {
                DiskWriteReport.skip(file.name, reason: "file could not be read")
                continue
            }
            // An empty file still takes one sector
            let needed = max(1, (fileData.count + 253) / 254)
            guard entryCount < g.dirSectors.count * 8 else {
                DiskWriteReport.skip(file.name, reason: "directory full")
                continue
            }
            guard needed <= free.count - nextFree else {
                DiskWriteReport.skip(file.name, reason: "disk full")
                continue
            }

            let sectors = Array(free[nextFree..<(nextFree + needed)])
            nextFree += needed

            for (i, ts) in sectors.enumerated() {
                let offset = g.offset(ts.track, ts.sector)
                let start = fileData.startIndex + i * 254
                let chunk = fileData[min(start, fileData.endIndex)..<min(start + 254, fileData.endIndex)]
                if i + 1 < sectors.count {
                    diskData[offset] = UInt8(sectors[i + 1].track)
                    diskData[offset + 1] = UInt8(sectors[i + 1].sector)
                } else {
                    diskData[offset] = 0x00
                    diskData[offset + 1] = UInt8(chunk.count + 1)  // last byte used
                }
                diskData.replaceSubrange((offset + 2)..<(offset + 2 + chunk.count), with: chunk)
                used.insert([ts.track, ts.sector])
            }

            // Directory entry, starting a new directory sector every 8 entries
            let dirIndex = entryCount / 8
            let dirSector = g.dirSectors[dirIndex]
            let dirOffset = g.offset(g.dirTrack, dirSector)
            if dirIndex == dirSectorsUsed {
                diskData[dirOffset] = 0x00   // last directory sector for now
                diskData[dirOffset + 1] = 0xFF
                if dirIndex > 0 {
                    let previous = g.offset(g.dirTrack, g.dirSectors[dirIndex - 1])
                    diskData[previous] = UInt8(g.dirTrack)
                    diskData[previous + 1] = UInt8(dirSector)
                }
                used.insert([g.dirTrack, dirSector])
                dirSectorsUsed += 1
            }
            addDirectoryEntry(in: &diskData, entryOffset: dirOffset + (entryCount % 8) * 32,
                              fileName: names[index], fileType: 0x82,
                              startTrack: sectors[0].track, startSector: sectors[0].sector,
                              sectorCount: needed)
            entryCount += 1
        }

        // An empty disk still has its first directory sector
        if dirSectorsUsed == 0 {
            let dirOffset = g.offset(g.dirTrack, g.dirSectors[0])
            diskData[dirOffset] = 0x00
            diskData[dirOffset + 1] = 0xFF
            used.insert([g.dirTrack, g.dirSectors[0]])
        }

        if isD81 {
            writeD81Header(in: &diskData, geometry: g, volumeName: volumeName, used: used)
        } else {
            writeD64BAM(in: &diskData, geometry: g, volumeName: volumeName, used: used,
                        doubleSided: g.tracks == 70)
        }

        do {
            try diskData.write(to: url)
            Log.debug("D64Writer: Created \(kind) at \(url.path)")
            return true
        } catch {
            Log.error("D64Writer: Failed to write \(kind): \(error)")
            return false
        }
    }

    // MARK: - BAM

    /// Free count and bitmap (bit 0 of the first byte = sector 0, 1 = free) for one track.
    private func bamBits(track: Int, geometry g: Geometry, used: Set<[Int]>) -> (free: Int, bits: UInt64) {
        var bits: UInt64 = 0
        var free = 0
        for s in 0..<g.sectorsIn(track) where !used.contains([track, s]) {
            bits |= 1 << UInt64(s)
            free += 1
        }
        return (free, bits)
    }

    /// The 1541/1571 BAM at track 18 sector 0. The 1571 keeps the free counts for
    /// tracks 36-70 at $DD and their bitmaps in track 53 sector 0.
    private func writeD64BAM(in data: inout Data, geometry g: Geometry, volumeName: String,
                             used: Set<[Int]>, doubleSided: Bool) {
        let offset = g.offset(18, 0)
        data[offset + 0] = 18
        data[offset + 1] = UInt8(g.dirSectors[0])
        data[offset + 2] = 0x41  // 'A'
        data[offset + 3] = doubleSided ? 0x80 : 0x00

        for track in 1...35 {
            let (free, bits) = bamBits(track: track, geometry: g, used: used)
            let entry = offset + track * 4
            data[entry] = UInt8(free)
            data[entry + 1] = UInt8(bits & 0xFF)
            data[entry + 2] = UInt8((bits >> 8) & 0xFF)
            data[entry + 3] = UInt8((bits >> 16) & 0xFF)
        }

        // Disk name (16 bytes at $90), then ID "00" and DOS type "2A"
        let paddedName = volumeName.padding(toLength: 16, withPad: "\u{A0}", startingAt: 0)
        for (i, char) in paddedName.prefix(16).enumerated() {
            data[offset + 0x90 + i] = petsciiChar(char)
        }
        let tail: [UInt8] = [0xA0, 0xA0, 0x30, 0x30, 0xA0, 0x32, 0x41, 0xA0, 0xA0, 0xA0, 0xA0]
        data.replaceSubrange((offset + 0xA0)..<(offset + 0xA0 + tail.count), with: tail)

        guard doubleSided else { return }
        let side2 = g.offset(53, 0)
        for track in 36...70 {
            let (free, bits) = bamBits(track: track, geometry: g, used: used)
            data[offset + 0xDD + (track - 36)] = UInt8(free)
            let entry = side2 + (track - 36) * 3
            data[entry] = UInt8(bits & 0xFF)
            data[entry + 1] = UInt8((bits >> 8) & 0xFF)
            data[entry + 2] = UInt8((bits >> 16) & 0xFF)
        }
    }

    /// The 1581 header (track 40 sector 0) and its two BAM sectors (sectors 1 and 2),
    /// each covering 40 tracks with 6 bytes per track from offset $10.
    private func writeD81Header(in data: inout Data, geometry g: Geometry, volumeName: String,
                                used: Set<[Int]>) {
        let header = g.offset(40, 0)
        data[header + 0] = 40
        data[header + 1] = UInt8(g.dirSectors[0])
        data[header + 2] = 0x44  // 'D'
        data[header + 3] = 0x00
        let paddedName = volumeName.padding(toLength: 16, withPad: "\u{A0}", startingAt: 0)
        for (i, char) in paddedName.prefix(16).enumerated() {
            data[header + 4 + i] = petsciiChar(char)
        }
        // $14-$1C: $A0 $A0, disk ID "00", $A0, DOS type "3D", $A0 $A0
        let tail: [UInt8] = [0xA0, 0xA0, 0x30, 0x30, 0xA0, 0x33, 0x44, 0xA0, 0xA0]
        data.replaceSubrange((header + 0x14)..<(header + 0x14 + tail.count), with: tail)

        for part in 0..<2 {
            let bam = g.offset(40, 1 + part)
            data[bam + 0] = part == 0 ? 40 : 0
            data[bam + 1] = part == 0 ? 2 : 0xFF
            data[bam + 2] = 0x44  // 'D'
            data[bam + 3] = 0xBB  // complement of 'D'
            data[bam + 4] = 0x30  // disk ID
            data[bam + 5] = 0x30
            data[bam + 6] = 0xC0  // I/O byte: verify on, check header CRC
            data[bam + 7] = 0x00  // no auto-boot
            for i in 0..<40 {
                let track = part * 40 + i + 1
                let (free, bits) = bamBits(track: track, geometry: g, used: used)
                let entry = bam + 0x10 + i * 6
                data[entry] = UInt8(free)
                for b in 0..<5 { data[entry + 1 + b] = UInt8((bits >> UInt64(8 * b)) & 0xFF) }
            }
        }
    }

    // MARK: - Directory Entry

    private func addDirectoryEntry(in data: inout Data, entryOffset: Int,
                                   fileName: String, fileType: UInt8,
                                   startTrack: Int, startSector: Int, sectorCount: Int) {
        // $02: File type (PRG = $82)
        data[entryOffset + 2] = fileType

        // $03-$04: First track/sector of file
        data[entryOffset + 3] = UInt8(startTrack)
        data[entryOffset + 4] = UInt8(startSector)

        // $05-$14: Filename (16 bytes, PETSCII, padded with $A0)
        let paddedName = fileName.padding(toLength: 16, withPad: "\u{A0}", startingAt: 0)
        for (i, char) in paddedName.prefix(16).enumerated() {
            data[entryOffset + 5 + i] = petsciiChar(char)
        }

        // $1E-$1F: File size in sectors (16-bit little-endian)
        data[entryOffset + 0x1E] = UInt8(sectorCount & 0xFF)
        data[entryOffset + 0x1F] = UInt8((sectorCount >> 8) & 0xFF)
    }

    // MARK: - Helpers

    private func cleanCBMFileName(_ name: String) -> String {
        // Remove extension and convert to uppercase
        var clean = name.uppercased()
        if let dotIndex = clean.lastIndex(of: ".") {
            clean = String(clean[..<dotIndex])
        }

        // Keep only valid CBM DOS characters
        clean = clean.filter { char in
            let ascii = char.asciiValue ?? 0
            return (ascii >= 0x41 && ascii <= 0x5A) ||  // A-Z
                   (ascii >= 0x30 && ascii <= 0x39) ||  // 0-9
                   char == " " || char == "-" || char == "_"
        }

        return String(clean.prefix(16))
    }

    private func petsciiChar(_ char: Character) -> UInt8 {
        let ascii = char.asciiValue ?? 0x20

        // Handle shifted space (padding character)
        if char == "\u{A0}" {
            return 0xA0
        }

        // Convert ASCII to PETSCII for CBM DOS
        // Use UNSHIFTED range $41-$5A for uppercase (displays as letters in default C64 mode)
        if ascii >= 0x41 && ascii <= 0x5A {
            // Uppercase letters: keep as $41-$5A
            return ascii
        } else if ascii >= 0x61 && ascii <= 0x7A {
            // Lowercase to uppercase: convert to $41-$5A range
            return ascii - 0x20
        }

        return ascii
    }
}
