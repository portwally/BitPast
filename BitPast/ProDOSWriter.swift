//
//  ProDOSWriter.swift
//  BitPast
//
//  Native ProDOS disk image creation
//  Adapted from ProBrowse project
//

import Foundation

class ProDOSWriter {
    static let shared = ProDOSWriter()

    private let BLOCK_SIZE = 512
    private let VOLUME_DIR_BLOCK = 2
    private let ENTRIES_PER_BLOCK = 13  // 0x0D
    private let ENTRY_LENGTH = 39       // 0x27

    private init() {}

    /// A ProDOS-order disk image wrapped in the 64-byte 2IMG header (.2mg), creator "BPST".
    nonisolated static func twoIMG(_ image: Data) -> Data {
        func le32(_ v: Int) -> [UInt8] { [UInt8(v & 0xFF), UInt8((v >> 8) & 0xFF), UInt8((v >> 16) & 0xFF), UInt8((v >> 24) & 0xFF)] }
        var header = Array("2IMG".utf8) + Array("BPST".utf8)
        header += [64, 0, 1, 0]          // header size, version
        header += le32(1)                // image format: ProDOS block order
        header += le32(0)                // flags
        header += le32(image.count / 512) // ProDOS blocks
        header += le32(64)               // data offset
        header += le32(image.count)      // data length
        header += [UInt8](repeating: 0, count: 64 - header.count)  // no comment or creator data
        return Data(header) + image
    }

    // MARK: - Sanitize Filename

    /// Sanitizes a filename for ProDOS: removes invalid chars, max 15 chars, uppercase
    private func sanitizeProDOSFilename(_ filename: String) -> String {
        var name = filename.uppercased()

        // ProDOS allows: A-Z, 0-9, and period (.)
        let validChars = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "."))
        name = name.filter { char in
            guard let scalar = char.unicodeScalars.first else { return false }
            return validChars.contains(scalar)
        }

        // Max 15 characters
        if name.count > 15 {
            name = String(name.prefix(15))
        }

        // ProDOS requirement: First character must be a letter
        if let firstChar = name.first, !firstChar.isLetter {
            name = "A" + name
            if name.count > 15 {
                name = String(name.prefix(15))
            }
        }

        if name.isEmpty {
            name = "UNNAMED"
        }

        return name
    }

    // MARK: - Block Read/Write

    private func readBlock(_ diskData: Data, blockIndex: Int) -> Data? {
        let offset = blockIndex * BLOCK_SIZE
        guard offset + BLOCK_SIZE <= diskData.count else { return nil }
        return diskData.subdata(in: offset..<(offset + BLOCK_SIZE))
    }

    private func writeBlock(_ diskData: NSMutableData, blockIndex: Int, blockData: Data) {
        guard blockData.count == BLOCK_SIZE else { return }
        let bytes = diskData.mutableBytes.assumingMemoryBound(to: UInt8.self)
        let offset = blockIndex * BLOCK_SIZE
        _ = blockData.withUnsafeBytes { (ptr: UnsafeRawBufferPointer) in
            memcpy(bytes + offset, ptr.baseAddress!, BLOCK_SIZE)
        }
    }

    // MARK: - Create Disk Image

    func createDiskImage(at path: URL, volumeName: String, totalBlocks: Int, completion: @escaping (Bool, String) -> Void) {
        DispatchQueue.global(qos: .userInitiated).async {
            do {
                let sanitizedVolume = self.sanitizeProDOSFilename(volumeName)

                Log.debug("Creating ProDOS disk image:")
                Log.debug("   Path: \(path.path)")
                Log.debug("   Volume: \(sanitizedVolume)")
                Log.debug("   Blocks: \(totalBlocks)")

                let diskData = NSMutableData(length: totalBlocks * self.BLOCK_SIZE)!

                self.createBootBlocks(diskData)
                self.createVolumeDirectory(diskData, volumeName: sanitizedVolume, totalBlocks: totalBlocks)
                self.createBitmap(diskData, totalBlocks: totalBlocks)

                try diskData.write(to: path, options: .atomic)

                Log.debug("   Disk image created successfully!")

                DispatchQueue.main.async {
                    completion(true, "Disk image created successfully")
                }

            } catch {
                Log.error("   Error: \(error)")
                DispatchQueue.main.async {
                    completion(false, "Error creating disk: \(error.localizedDescription)")
                }
            }
        }
    }

    // MARK: - Add File

    func addFile(diskImagePath: URL, fileName: String, fileData: Data, fileType: UInt8, auxType: UInt16, completion: @escaping (Bool, String) -> Void) {
        DispatchQueue.global(qos: .userInitiated).async {
            do {
                let sanitizedName = self.sanitizeProDOSFilename(fileName)

                guard let diskData = NSMutableData(contentsOf: diskImagePath) else {
                    DispatchQueue.main.async {
                        completion(false, "Could not read disk image")
                    }
                    return
                }

                // Check if filename already exists and rename if needed
                var finalName = sanitizedName
                var counter = 1
                while self.fileExists(diskData, fileName: finalName) {
                    let baseName = String(sanitizedName.prefix(13))
                    finalName = "\(baseName).\(counter)"
                    counter += 1
                    if counter > 99 {
                        DispatchQueue.main.async {
                            completion(false, "Too many files with same name")
                        }
                        return
                    }
                }

                Log.debug("Adding file to ProDOS image:")
                Log.debug("   File: \(finalName)")
                Log.debug("   Size: \(fileData.count) bytes")
                Log.debug("   Type: $\(String(format: "%02X", fileType))")

                // Find free directory entry
                guard let (dirBlock, entryOffset) = self.findFreeDirectoryEntry(diskData) else {
                    DispatchQueue.main.async {
                        completion(false, "No free directory entries")
                    }
                    return
                }

                // Allocate the data blocks and any index blocks together, so a file that
                // doesn't fit leaves the disk unchanged
                let blocksNeeded = max(1, (fileData.count + self.BLOCK_SIZE - 1) / self.BLOCK_SIZE)
                let indexNeeded = blocksNeeded > 256 ? (blocksNeeded + 255) / 256 + 1 : (blocksNeeded > 1 ? 1 : 0)
                guard let allBlocks = self.allocateBlocks(diskData, count: blocksNeeded + indexNeeded) else {
                    DispatchQueue.main.async {
                        completion(false, "Not enough free blocks (need \(blocksNeeded + indexNeeded))")
                    }
                    return
                }
                let dataBlocks = Array(allBlocks.prefix(blocksNeeded))
                var spareIndexBlocks = Array(allBlocks.dropFirst(blocksNeeded))

                // Write file data to allocated blocks
                self.writeFileData(diskData, fileData: fileData, blocks: dataBlocks)

                // Handle index blocks for larger files
                var keyBlock = 0
                var totalBlocks = dataBlocks.count

                if dataBlocks.isEmpty {
                    keyBlock = 0
                    totalBlocks = 0
                } else if dataBlocks.count > 256 {
                    // Tree file
                    let numIndexBlocks = (dataBlocks.count + 255) / 256
                    let indexBlocks = Array(spareIndexBlocks.prefix(numIndexBlocks))
                    keyBlock = spareIndexBlocks[numIndexBlocks]
                    totalBlocks += numIndexBlocks + 1

                    for i in 0..<numIndexBlocks {
                        let startIdx = i * 256
                        let endIdx = min(startIdx + 256, dataBlocks.count)
                        let blocksForThisIndex = Array(dataBlocks[startIdx..<endIdx])
                        self.createIndexBlock(diskData, indexBlock: indexBlocks[i], dataBlocks: blocksForThisIndex)
                    }

                    self.createMasterIndexBlock(diskData, masterIndexBlock: keyBlock, indexBlocks: indexBlocks)

                } else if dataBlocks.count > 1 {
                    // Sapling file
                    keyBlock = spareIndexBlocks.removeFirst()
                    totalBlocks += 1
                    self.createIndexBlock(diskData, indexBlock: keyBlock, dataBlocks: dataBlocks)
                } else {
                    // Seedling file
                    keyBlock = dataBlocks[0]
                }

                // Create directory entry
                self.createDirectoryEntry(diskData, dirBlock: dirBlock, entryOffset: entryOffset,
                                         fileName: finalName, fileType: fileType, auxType: auxType,
                                         keyBlock: keyBlock, blockCount: totalBlocks, fileSize: fileData.count)

                // Update file count
                self.incrementFileCount(diskData)

                // Write back to disk
                try diskData.write(to: diskImagePath, options: .atomic)

                Log.debug("   File added successfully!")

                DispatchQueue.main.async {
                    completion(true, "File added successfully")
                }

            } catch {
                Log.error("   Error: \(error)")
                DispatchQueue.main.async {
                    completion(false, "Error: \(error.localizedDescription)")
                }
            }
        }
    }

    // MARK: - Rename File

    func renameFile(diskImagePath: URL, oldName: String, newName: String, completion: @escaping (Bool, String) -> Void) {
        DispatchQueue.global(qos: .userInitiated).async {
            do {
                guard let diskData = NSMutableData(contentsOf: diskImagePath) else {
                    DispatchQueue.main.async {
                        completion(false, "Could not read disk image")
                    }
                    return
                }

                guard let (blockNum, entryOffset) = self.findFileEntry(Data(referencing: diskData), fileName: oldName) else {
                    DispatchQueue.main.async {
                        completion(false, "File '\(oldName)' not found")
                    }
                    return
                }

                let sanitizedName = self.sanitizeProDOSFilename(newName)

                // Check if new name already exists
                if self.fileExists(diskData, fileName: sanitizedName) {
                    DispatchQueue.main.async {
                        completion(false, "A file named '\(sanitizedName)' already exists")
                    }
                    return
                }

                guard var blockData = self.readBlock(Data(referencing: diskData), blockIndex: blockNum) else {
                    DispatchQueue.main.async {
                        completion(false, "Could not read directory block")
                    }
                    return
                }

                let storageType = blockData[entryOffset] >> 4
                let nameLen = min(sanitizedName.count, 15)
                blockData[entryOffset] = (storageType << 4) | UInt8(nameLen)

                // Clear old name and write new
                for i in 0..<15 {
                    blockData[entryOffset + 1 + i] = 0x00
                }
                for (i, char) in sanitizedName.uppercased().prefix(15).enumerated() {
                    blockData[entryOffset + 1 + i] = UInt8(char.asciiValue ?? 0x20)
                }

                self.writeBlock(diskData, blockIndex: blockNum, blockData: blockData)
                try diskData.write(to: diskImagePath, options: .atomic)

                DispatchQueue.main.async {
                    completion(true, "File renamed successfully")
                }

            } catch {
                DispatchQueue.main.async {
                    completion(false, "Error: \(error.localizedDescription)")
                }
            }
        }
    }

    // MARK: - Private Helpers

    private func fileExists(_ diskData: NSMutableData, fileName: String) -> Bool {
        return findFileEntry(Data(referencing: diskData), fileName: fileName) != nil
    }

    private func findFileEntry(_ diskData: Data, fileName: String) -> (block: Int, entryOffset: Int)? {
        let searchName = fileName.uppercased()
        var currentBlock = VOLUME_DIR_BLOCK
        var entryIndex = 1  // Skip header

        while currentBlock != 0 {
            guard let blockData = readBlock(diskData, blockIndex: currentBlock) else { break }

            while entryIndex < ENTRIES_PER_BLOCK {
                let entryOffset = 4 + (entryIndex * ENTRY_LENGTH)
                let storageType = blockData[entryOffset] >> 4

                if storageType != 0 {
                    let nameLen = Int(blockData[entryOffset] & 0x0F)
                    var entryName = ""
                    for i in 0..<nameLen {
                        let char = blockData[entryOffset + 1 + i] & 0x7F
                        entryName.append(Character(UnicodeScalar(char)))
                    }

                    if entryName == searchName {
                        return (currentBlock, entryOffset)
                    }
                }
                entryIndex += 1
            }

            let nextBlockLo = Int(blockData[2])
            let nextBlockHi = Int(blockData[3])
            currentBlock = nextBlockLo | (nextBlockHi << 8)
            entryIndex = 0
        }

        return nil
    }

    private func findFreeDirectoryEntry(_ diskData: NSMutableData) -> (block: Int, entryOffset: Int)? {
        var currentBlock = VOLUME_DIR_BLOCK
        var entryIndex = 1

        while currentBlock != 0 {
            guard let blockData = readBlock(Data(referencing: diskData), blockIndex: currentBlock) else { break }

            while entryIndex < ENTRIES_PER_BLOCK {
                let entryOffset = 4 + (entryIndex * ENTRY_LENGTH)
                let storageType = blockData[entryOffset] >> 4

                if storageType == 0 {
                    return (currentBlock, entryOffset)
                }
                entryIndex += 1
            }

            let nextBlockLo = Int(blockData[2])
            let nextBlockHi = Int(blockData[3])
            currentBlock = nextBlockLo | (nextBlockHi << 8)
            entryIndex = 0
        }

        return nil
    }

    private func allocateBlocks(_ diskData: NSMutableData, count: Int) -> [Int]? {
        guard count > 0 else { return [] }

        var allocatedBlocks: [Int] = []

        guard let volBlock = readBlock(Data(referencing: diskData), blockIndex: VOLUME_DIR_BLOCK) else {
            return nil
        }

        let totalBlocksLo = Int(volBlock[0x29])
        let totalBlocksHi = Int(volBlock[0x2A])
        let totalBlocks = totalBlocksLo | (totalBlocksHi << 8)

        let bitmapStartBlock = 6

        // Find the free blocks first, so nothing is marked when the file doesn't fit.
        // The bitmap already marks the boot blocks, directory and bitmap as used.
        var bitmap = Data(referencing: diskData)
        for block in 0..<totalBlocks {
            if allocatedBlocks.count >= count { break }
            let byteIndex = block / 8
            let offset = (bitmapStartBlock + byteIndex / BLOCK_SIZE) * BLOCK_SIZE + byteIndex % BLOCK_SIZE
            guard offset < bitmap.count else { break }
            if bitmap[offset] & (1 << (7 - (block % 8))) != 0 {
                allocatedBlocks.append(block)
            }
        }
        guard allocatedBlocks.count >= count else { return nil }

        for block in allocatedBlocks {
            let byteIndex = block / 8
            let offset = (bitmapStartBlock + byteIndex / BLOCK_SIZE) * BLOCK_SIZE + byteIndex % BLOCK_SIZE
            bitmap[offset] &= ~(1 << (7 - (block % 8)))
        }
        let bytes = diskData.mutableBytes.assumingMemoryBound(to: UInt8.self)
        let bitmapBytes = (totalBlocks + 7) / 8
        _ = bitmap.withUnsafeBytes { ptr in
            memcpy(bytes + bitmapStartBlock * BLOCK_SIZE, ptr.baseAddress! + bitmapStartBlock * BLOCK_SIZE, bitmapBytes)
        }
        return allocatedBlocks
    }

    private func writeFileData(_ diskData: NSMutableData, fileData: Data, blocks: [Int]) {
        var dataPosition = 0

        for block in blocks {
            let bytesToWrite = min(BLOCK_SIZE, fileData.count - dataPosition)
            var blockData = Data(repeating: 0, count: BLOCK_SIZE)
            if bytesToWrite > 0 {
                blockData.replaceSubrange(0..<bytesToWrite, with: fileData.subdata(in: dataPosition..<(dataPosition + bytesToWrite)))
            }
            writeBlock(diskData, blockIndex: block, blockData: blockData)
            dataPosition += bytesToWrite
        }
    }

    private func createIndexBlock(_ diskData: NSMutableData, indexBlock: Int, dataBlocks: [Int]) {
        var blockData = Data(repeating: 0, count: BLOCK_SIZE)

        for i in 0..<min(dataBlocks.count, 256) {
            let block = dataBlocks[i]
            blockData[i] = UInt8(block & 0xFF)
            blockData[256 + i] = UInt8((block >> 8) & 0xFF)
        }

        writeBlock(diskData, blockIndex: indexBlock, blockData: blockData)
    }

    private func createMasterIndexBlock(_ diskData: NSMutableData, masterIndexBlock: Int, indexBlocks: [Int]) {
        var blockData = Data(repeating: 0, count: BLOCK_SIZE)

        for i in 0..<min(indexBlocks.count, 256) {
            let block = indexBlocks[i]
            blockData[i] = UInt8(block & 0xFF)
            blockData[256 + i] = UInt8((block >> 8) & 0xFF)
        }

        writeBlock(diskData, blockIndex: masterIndexBlock, blockData: blockData)
    }

    private func createDirectoryEntry(_ diskData: NSMutableData, dirBlock: Int, entryOffset: Int,
                                     fileName: String, fileType: UInt8, auxType: UInt16,
                                     keyBlock: Int, blockCount: Int, fileSize: Int) {
        guard var blockData = readBlock(Data(referencing: diskData), blockIndex: dirBlock) else { return }

        let storageType: UInt8
        if blockCount == 0 || blockCount == 1 {
            storageType = 1  // Seedling
        } else if blockCount <= 256 {
            storageType = 2  // Sapling
        } else {
            storageType = 3  // Tree
        }

        var nameBytes = [UInt8](repeating: 0x00, count: 15)
        let nameData = fileName.uppercased().data(using: .ascii) ?? Data()
        let nameLen = min(nameData.count, 15)
        for i in 0..<nameLen {
            nameBytes[i] = nameData[i]
        }

        var entry = [UInt8](repeating: 0, count: ENTRY_LENGTH)
        entry[0] = (storageType << 4) | UInt8(nameLen)

        for i in 0..<15 {
            entry[1 + i] = nameBytes[i]
        }

        entry[0x10] = fileType
        entry[0x11] = UInt8(keyBlock & 0xFF)
        entry[0x12] = UInt8((keyBlock >> 8) & 0xFF)
        entry[0x13] = UInt8(blockCount & 0xFF)
        entry[0x14] = UInt8((blockCount >> 8) & 0xFF)
        entry[0x15] = UInt8(fileSize & 0xFF)
        entry[0x16] = UInt8((fileSize >> 8) & 0xFF)
        entry[0x17] = UInt8((fileSize >> 16) & 0xFF)

        // Creation date/time
        let now = Date()
        let calendar = Calendar.current
        let components = calendar.dateComponents([.year, .month, .day, .hour, .minute], from: now)

        let year = min((components.year ?? 2024) - 1900, 127)
        let month = components.month ?? 1
        let day = components.day ?? 1
        let hour = components.hour ?? 0
        let minute = components.minute ?? 0

        let dateWord = (year << 9) | (month << 5) | day
        entry[0x18] = UInt8(dateWord & 0xFF)
        entry[0x19] = UInt8((dateWord >> 8) & 0xFF)
        entry[0x1A] = UInt8(minute & 0x3F)  // time word: minute in the low byte,
        entry[0x1B] = UInt8(hour & 0x1F)    // hour in the high byte

        entry[0x1C] = 0x00
        entry[0x1D] = 0x00
        entry[0x1E] = 0xE3  // Access

        entry[0x1F] = UInt8(auxType & 0xFF)
        entry[0x20] = UInt8((auxType >> 8) & 0xFF)

        // Last mod = creation
        entry[0x21] = entry[0x18]
        entry[0x22] = entry[0x19]
        entry[0x23] = entry[0x1A]
        entry[0x24] = entry[0x1B]

        // Header pointer: key block of the directory that holds this entry
        // (every entry here is in the volume directory)
        entry[0x25] = UInt8(VOLUME_DIR_BLOCK & 0xFF)
        entry[0x26] = UInt8((VOLUME_DIR_BLOCK >> 8) & 0xFF)

        for i in 0..<ENTRY_LENGTH {
            blockData[entryOffset + i] = entry[i]
        }

        writeBlock(diskData, blockIndex: dirBlock, blockData: blockData)
    }

    private func incrementFileCount(_ diskData: NSMutableData) {
        guard var blockData = readBlock(Data(referencing: diskData), blockIndex: VOLUME_DIR_BLOCK) else { return }

        let fileCountOffset = 0x25
        let currentCountLo = Int(blockData[fileCountOffset])
        let currentCountHi = Int(blockData[fileCountOffset + 1])
        var fileCount = currentCountLo | (currentCountHi << 8)

        fileCount += 1

        blockData[fileCountOffset] = UInt8(fileCount & 0xFF)
        blockData[fileCountOffset + 1] = UInt8((fileCount >> 8) & 0xFF)

        writeBlock(diskData, blockIndex: VOLUME_DIR_BLOCK, blockData: blockData)
    }

    // MARK: - Boot Blocks

    private func createBootBlocks(_ diskData: NSMutableData) {
        let bytes = diskData.mutableBytes.assumingMemoryBound(to: UInt8.self)

        // Standard ProDOS boot loader
        let bootCode: [UInt8] = [
            0x01, 0x38, 0xB0, 0x03, 0x4C, 0x32, 0xA1, 0x86, 0x43, 0xC9, 0x03, 0x08, 0x8A, 0x29, 0x70, 0x4A,
            0x4A, 0x4A, 0x4A, 0x09, 0xC0, 0x85, 0x49, 0xA0, 0xFF, 0x84, 0x48, 0x28, 0xC8, 0xB1, 0x48, 0xD0,
            0x3A, 0xB0, 0x0E, 0xA9, 0x03, 0x8D, 0x00, 0x08, 0xE6, 0x3D, 0xA5, 0x49, 0x48, 0xA9, 0x5B, 0x48,
            0x60, 0x85, 0x40, 0x85, 0x48, 0xA0, 0x63, 0xB1, 0x48, 0x99, 0x94, 0x09, 0xC8, 0xC0, 0xEB, 0xD0,
            0xF6, 0xA2, 0x06, 0xBC, 0x1D, 0x09, 0xBD, 0x24, 0x09, 0x99, 0xF2, 0x09, 0xBD, 0x2B, 0x09, 0x9D,
            0x7F, 0x0A, 0xCA, 0x10, 0xEE, 0xA9, 0x09, 0x85, 0x49, 0xA9, 0x86, 0xA0, 0x00, 0xC9, 0xF9, 0xB0,
            0x2F, 0x85, 0x48, 0x84, 0x60, 0x84, 0x4A, 0x84, 0x4C, 0x84, 0x4E, 0x84, 0x47, 0xC8, 0x84, 0x42,
            0xC8, 0x84, 0x46, 0xA9, 0x0C, 0x85, 0x61, 0x85, 0x4B, 0x20, 0x12, 0x09, 0xB0, 0x68, 0xE6, 0x61
        ]

        for (i, byte) in bootCode.enumerated() {
            bytes[i] = byte
        }
    }

    // MARK: - Volume Directory

    private func createVolumeDirectory(_ diskData: NSMutableData, volumeName: String, totalBlocks: Int) {
        let bytes = diskData.mutableBytes.assumingMemoryBound(to: UInt8.self)
        let blockOffset = VOLUME_DIR_BLOCK * BLOCK_SIZE

        memset(bytes + blockOffset, 0, BLOCK_SIZE)

        // Previous block
        bytes[blockOffset + 0] = 0x00
        bytes[blockOffset + 1] = 0x00

        // Next block (block 3)
        bytes[blockOffset + 2] = 0x03
        bytes[blockOffset + 3] = 0x00

        // Storage type (0xF = volume header) + name length
        let nameLength = min(volumeName.count, 15)
        bytes[blockOffset + 4] = UInt8(0xF0 | nameLength)

        // Volume name
        for i in 0..<nameLength {
            let index = volumeName.index(volumeName.startIndex, offsetBy: i)
            bytes[blockOffset + 5 + i] = UInt8(volumeName[index].asciiValue ?? 0x20)
        }

        // Creation date/time
        let now = Date()
        let calendar = Calendar.current
        let components = calendar.dateComponents([.year, .month, .day, .hour, .minute], from: now)

        if let year = components.year, let month = components.month, let day = components.day {
            let proDOSYear = min(year - 1900, 127)
            let dateWord = UInt16((proDOSYear << 9) | (month << 5) | day)
            bytes[blockOffset + 0x1C] = UInt8(dateWord & 0xFF)
            bytes[blockOffset + 0x1D] = UInt8((dateWord >> 8) & 0xFF)
        }

        if let hour = components.hour, let minute = components.minute {
            let timeWord = UInt16((hour << 8) | minute)  // minute low byte, hour high byte
            bytes[blockOffset + 0x1E] = UInt8(timeWord & 0xFF)
            bytes[blockOffset + 0x1F] = UInt8((timeWord >> 8) & 0xFF)
        }

        bytes[blockOffset + 0x20] = 0x00  // Version
        bytes[blockOffset + 0x21] = 0x00  // Min version
        bytes[blockOffset + 0x22] = 0xC3  // Access
        bytes[blockOffset + 0x23] = 0x27  // Entry length
        bytes[blockOffset + 0x24] = 0x0D  // Entries per block
        bytes[blockOffset + 0x25] = 0x00  // File count lo
        bytes[blockOffset + 0x26] = 0x00  // File count hi
        bytes[blockOffset + 0x27] = 0x06  // Bitmap pointer lo
        bytes[blockOffset + 0x28] = 0x00  // Bitmap pointer hi
        bytes[blockOffset + 0x29] = UInt8(totalBlocks & 0xFF)
        bytes[blockOffset + 0x2A] = UInt8((totalBlocks >> 8) & 0xFF)

        // Create additional directory blocks (3, 4, 5)
        for additionalBlock in 3...5 {
            let addBlockOffset = additionalBlock * BLOCK_SIZE
            memset(bytes + addBlockOffset, 0, BLOCK_SIZE)

            bytes[addBlockOffset + 0] = UInt8((additionalBlock - 1) & 0xFF)
            bytes[addBlockOffset + 1] = 0x00

            if additionalBlock < 5 {
                bytes[addBlockOffset + 2] = UInt8((additionalBlock + 1) & 0xFF)
                bytes[addBlockOffset + 3] = 0x00
            }
        }
    }

    // MARK: - Bitmap

    private func createBitmap(_ diskData: NSMutableData, totalBlocks: Int) {
        let bytes = diskData.mutableBytes.assumingMemoryBound(to: UInt8.self)
        let bitmapStartBlock = 6
        let bitmapBytes = (totalBlocks + 7) / 8
        let bitmapBlocks = (bitmapBytes + BLOCK_SIZE - 1) / BLOCK_SIZE

        let bitmapOffset = bitmapStartBlock * BLOCK_SIZE
        memset(bytes + bitmapOffset, 0xFF, bitmapBytes)

        // Mark system blocks as used
        let systemBlocks = 6 + bitmapBlocks
        for block in 0..<systemBlocks {
            let byteIndex = block / 8
            let bitPosition = 7 - (block % 8)
            bytes[bitmapOffset + byteIndex] &= ~(1 << bitPosition)
        }
    }

    // MARK: - Bootable Disk Creation

    /// Creates a bootable ProDOS disk by copying the template and updating the volume name
    /// - Parameters:
    ///   - path: Destination path for the new disk image
    ///   - templatePath: Path to the ProDOS template disk (should contain PRODOS, BASIC.SYSTEM)
    ///   - volumeName: Volume name for the new disk
    ///   - completion: Callback with success/failure
    func createBootableDiskImage(at path: URL,
                                  templatePath: URL,
                                  volumeName: String,
                                  completion: @escaping (Bool, String) -> Void) {
        DispatchQueue.global(qos: .userInitiated).async {
            do {
                let sanitizedVolume = self.sanitizeProDOSFilename(volumeName)

                Log.debug("Creating bootable ProDOS disk image:")
                Log.debug("   Path: \(path.path)")
                Log.debug("   Template: \(templatePath.path)")
                Log.debug("   Volume: \(sanitizedVolume)")

                // Check if template file exists
                let fileManager = FileManager.default
                let templateExists = fileManager.fileExists(atPath: templatePath.path)
                Log.debug("   Template exists: \(templateExists)")

                if templateExists {
                    let attrs = try? fileManager.attributesOfItem(atPath: templatePath.path)
                    Log.debug("   Template size: \(attrs?[.size] ?? "unknown")")
                    Log.debug("   Template readable: \(fileManager.isReadableFile(atPath: templatePath.path))")
                }

                // Try using Data first for better error reporting
                let templateData: Data
                do {
                    templateData = try Data(contentsOf: templatePath)
                    Log.debug("   Template read successfully: \(templateData.count) bytes")
                } catch {
                    Log.error("   Error reading template: \(error)")
                    DispatchQueue.main.async {
                        completion(false, "Could not read ProDOS template disk: \(error.localizedDescription)")
                    }
                    return
                }

                // Convert to NSMutableData for editing
                let diskData = NSMutableData(data: templateData)

                // Update volume name in the volume directory header (block 2, offset 4)
                let volumeDirOffset = self.VOLUME_DIR_BLOCK * self.BLOCK_SIZE
                let bytes = diskData.mutableBytes.assumingMemoryBound(to: UInt8.self)

                // Entry starts at offset 4 in the block
                let entryOffset = volumeDirOffset + 4

                // Byte 0 of entry: storage type (high nibble) | name length (low nibble)
                // Storage type 0xF = volume directory header
                let nameLen = min(sanitizedVolume.count, 15)
                bytes[entryOffset] = UInt8((0xF << 4) | nameLen)

                // Clear existing name and write new one
                for i in 0..<15 {
                    bytes[entryOffset + 1 + i] = 0x00
                }
                for (i, char) in sanitizedVolume.uppercased().utf8.enumerated() where i < 15 {
                    bytes[entryOffset + 1 + i] = char
                }

                // Write modified disk to destination (NSSavePanel grants access)
                try diskData.write(to: path, options: .atomic)

                Log.debug("   Bootable disk created and volume renamed successfully!")

                DispatchQueue.main.async {
                    completion(true, "Bootable disk image created successfully")
                }

            } catch {
                Log.error("   Error: \(error)")
                DispatchQueue.main.async {
                    completion(false, "Error creating bootable disk: \(error.localizedDescription)")
                }
            }
        }
    }

    /// Extract a file from a ProDOS disk image
    /// - Parameters:
    ///   - diskData: The ProDOS disk image data
    ///   - fileName: Name of the file to extract
    /// - Returns: File info including data, type, and auxtype
    private func extractFileFromProDOS(_ diskData: Data, fileName: String) -> (data: Data, fileType: UInt8, auxType: UInt16)? {
        guard let (blockNum, entryOffset) = findFileEntry(diskData, fileName: fileName) else {
            return nil
        }

        guard let blockData = readBlock(diskData, blockIndex: blockNum) else {
            return nil
        }

        let storageType = blockData[entryOffset] >> 4
        let fileType = blockData[entryOffset + 0x10]
        let keyBlockLo = Int(blockData[entryOffset + 0x11])
        let keyBlockHi = Int(blockData[entryOffset + 0x12])
        let keyBlock = keyBlockLo | (keyBlockHi << 8)

        let auxTypeLo = UInt16(blockData[entryOffset + 0x1F])
        let auxTypeHi = UInt16(blockData[entryOffset + 0x20])
        let auxType = auxTypeLo | (auxTypeHi << 8)

        let fileSizeLo = Int(blockData[entryOffset + 0x15])
        let fileSizeMid = Int(blockData[entryOffset + 0x16])
        let fileSizeHi = Int(blockData[entryOffset + 0x17])
        let fileSize = fileSizeLo | (fileSizeMid << 8) | (fileSizeHi << 16)

        var fileData = Data()

        switch storageType {
        case 1:
            // Seedling - single data block
            if let dataBlock = readBlock(diskData, blockIndex: keyBlock) {
                fileData = dataBlock.prefix(fileSize)
            }

        case 2:
            // Sapling - index block points to data blocks
            if let indexBlock = readBlock(diskData, blockIndex: keyBlock) {
                var bytesRead = 0
                var blockIndex = 0
                while bytesRead < fileSize && blockIndex < 256 {
                    let dataBlockLo = Int(indexBlock[blockIndex])
                    let dataBlockHi = Int(indexBlock[256 + blockIndex])
                    let dataBlockNum = dataBlockLo | (dataBlockHi << 8)

                    if dataBlockNum != 0, let dataBlock = readBlock(diskData, blockIndex: dataBlockNum) {
                        let bytesToRead = min(BLOCK_SIZE, fileSize - bytesRead)
                        fileData.append(dataBlock.prefix(bytesToRead))
                        bytesRead += bytesToRead
                    }
                    blockIndex += 1
                }
            }

        case 3:
            // Tree - master index block points to index blocks
            if let masterIndex = readBlock(diskData, blockIndex: keyBlock) {
                var bytesRead = 0
                var masterIdx = 0
                while bytesRead < fileSize && masterIdx < 128 {
                    let indexBlockLo = Int(masterIndex[masterIdx])
                    let indexBlockHi = Int(masterIndex[256 + masterIdx])
                    let indexBlockNum = indexBlockLo | (indexBlockHi << 8)

                    if indexBlockNum != 0, let indexBlock = readBlock(diskData, blockIndex: indexBlockNum) {
                        var blockIndex = 0
                        while bytesRead < fileSize && blockIndex < 256 {
                            let dataBlockLo = Int(indexBlock[blockIndex])
                            let dataBlockHi = Int(indexBlock[256 + blockIndex])
                            let dataBlockNum = dataBlockLo | (dataBlockHi << 8)

                            if dataBlockNum != 0, let dataBlock = readBlock(diskData, blockIndex: dataBlockNum) {
                                let bytesToRead = min(BLOCK_SIZE, fileSize - bytesRead)
                                fileData.append(dataBlock.prefix(bytesToRead))
                                bytesRead += bytesToRead
                            }
                            blockIndex += 1
                        }
                    }
                    masterIdx += 1
                }
            }

        default:
            return nil
        }

        return (fileData, fileType, auxType)
    }

    /// Add a SLIDESHOW program to a disk
    /// - Parameters:
    ///   - diskImagePath: Path to the disk image
    ///   - imageFileNames: List of image filenames on the disk
    ///   - completion: Callback with success/failure
    func addSlideshowProgram(diskImagePath: URL,
                             imageFileNames: [String],
                             completion: @escaping (Bool, String) -> Void) {
        let slideshowData = ApplesoftTokenizer.generateSlideshow(fileNames: imageFileNames)

        // Applesoft BASIC file type is $FC, auxtype is $0801 (start address)
        addFile(diskImagePath: diskImagePath,
                fileName: "SLIDESHOW",
                fileData: slideshowData,
                fileType: 0xFC,  // BAS
                auxType: 0x0801, // Standard BASIC start address
                completion: completion)
    }

    /// Add a STARTUP program that auto-runs SLIDESHOW
    func addStartupProgram(diskImagePath: URL,
                           completion: @escaping (Bool, String) -> Void) {
        // Create a simple STARTUP program that runs SLIDESHOW
        let startupSource = """
        10 PRINT CHR$(4);"RUN SLIDESHOW"
        """
        let startupData = ApplesoftTokenizer.tokenize(startupSource)

        addFile(diskImagePath: diskImagePath,
                fileName: "STARTUP",
                fileData: startupData,
                fileType: 0xFC,  // BAS
                auxType: 0x0801,
                completion: completion)
    }
}
