import AppKit
import Testing
@testable import BitPast

/// Disks filled past their capacity, and more files than one directory sector holds:
/// every file that is written must read back intact, and every file left off must be reported.
@Suite("Disk capacity")
struct DiskCapacityTests {

    /// Files of `size` bytes named PIC1, PIC2 …
    static func files(_ count: Int, size: Int, ext: String) -> [SampleFile] {
        (1...count).map { SampleFile(name: "PIC\($0)", ext: ext, data: TestDisk.bytes(size, seed: UInt32($0))) }
    }

    /// Runs a writer with a report attached and returns the image and the report.
    static func write(_ name: String, files: [SampleFile],
                      _ writer: (URL, [(url: URL, name: String)]) -> Bool) throws -> (image: Data, report: DiskWriteReport) {
        let report = DiskWriteReport()
        let image = try TestDisk.image(named: name, files: files) { url, inputs in
            DiskWriteReport.$current.withValue(report) { writer(url, inputs) }
        }
        return (image, report)
    }

    // MARK: - Commodore

    @Test("D64 keeps more than 8 files")
    func d64ManyFiles() throws {
        let samples = Self.files(12, size: 300, ext: "prg")
        let (image, report) = try Self.write("T.d64", files: samples) { url, inputs in
            D64Writer.shared.createDiskImageWithNames(at: url, volumeName: "BITPAST", format: .d64, size: .kb170, files: inputs)
        }
        let files = CommodoreDiskTests.readFiles(image, layout: .d64)
        #expect(files.map(\.name) == samples.map(\.name))
        #expect(files.map(\.data) == samples.map(\.data))
        #expect(report.skipped.isEmpty)
    }

    @Test("Full Commodore disks keep what fits and report the rest", arguments: [
        (DiskFormat.d64, DiskSize.kb170, 24),
        (DiskFormat.d71, DiskSize.kb340, 40),
        (DiskFormat.d81, DiskSize.kb800, 90),
    ])
    func commodoreFull(format: DiskFormat, size: DiskSize, count: Int) throws {
        let samples = Self.files(count, size: 10_003, ext: "prg")
        let (image, report) = try Self.write("T.\(format.fileExtension)", files: samples) { url, inputs in
            D64Writer.shared.createDiskImageWithNames(at: url, volumeName: "BITPAST", format: format, size: size, files: inputs)
        }
        let layout: CommodoreDiskTests.Layout = format == .d64 ? .d64 : format == .d71 ? .d71 : .d81
        let files = CommodoreDiskTests.readFiles(image, layout: layout)
        #expect(!report.skipped.isEmpty, "the disk should overflow")
        #expect(files.count + report.skipped.count == samples.count)
        #expect(files.map(\.data) == Array(samples.prefix(files.count)).map(\.data))
        Self.checkCBMBAM(image, format: format, layout: layout)
    }

    @Test("D71 and D81 free-space tables match the sectors in use", arguments: [DiskFormat.d71, .d81])
    func commodoreBAM(format: DiskFormat) throws {
        let size: DiskSize = format == .d71 ? .kb340 : .kb800
        let (image, _) = try Self.write("T.\(format.fileExtension)", files: Self.files(20, size: 5_000, ext: "prg")) { url, inputs in
            D64Writer.shared.createDiskImageWithNames(at: url, volumeName: "BITPAST", format: format, size: size, files: inputs)
        }
        Self.checkCBMBAM(image, format: format, layout: format == .d71 ? .d71 : .d81)
    }

    @Test("D81 header and BAM sectors follow the 1581 layout")
    func d81Header() throws {
        let (image, _) = try Self.write("T.d81", files: TestDisk.standardFiles(ext: "prg")) { url, inputs in
            D64Writer.shared.createDiskImageWithNames(at: url, volumeName: "BITPAST", format: .d81, size: .kb800, files: inputs)
        }
        let header = image.slice(CommodoreDiskTests.Layout.d81.offset(40, 0), 256)
        #expect(header.u8(0) == 40 && header.u8(1) == 3 && header.u8(2) == 0x44)
        #expect(header.text(4, 16) == "BITPAST")
        #expect(header.slice(0x16, 2) == Data("00".utf8), "disk ID")
        #expect(header.slice(0x19, 2) == Data("3D".utf8), "DOS type")
        for part in 0..<2 {
            let bam = image.slice(CommodoreDiskTests.Layout.d81.offset(40, 1 + part), 256)
            #expect(bam.u8(2) == 0x44 && bam.u8(3) == 0xBB, "BAM \(part + 1) version bytes")
            #expect(bam.u8(0) == (part == 0 ? 40 : 0) && bam.u8(1) == (part == 0 ? 2 : 0xFF), "BAM \(part + 1) link")
        }
    }

    /// Every sector reachable from the directory (plus header, BAM and reserved tracks)
    /// is marked used, and every other sector free, with matching free counts.
    static func checkCBMBAM(_ image: Data, format: DiskFormat, layout: CommodoreDiskTests.Layout) {
        var used = Set<[Int]>()
        let dirTrack = layout.dirTrack
        if format == .d81 { for s in 0...2 { used.insert([40, s]) } } else { used.insert([18, 0]) }
        if format == .d71 { for s in 0..<layout.sectorsPerTrack(53) { used.insert([53, s]) } }
        var dir = (dirTrack, layout.firstDirSector)
        while dir.0 != 0 {
            used.insert([dir.0, dir.1])
            let ds = image.slice(layout.offset(dir.0, dir.1), 256)
            for e in 0..<8 where ds.u8(e * 32 + 2) != 0 {
                var link = (ds.u8(e * 32 + 3), ds.u8(e * 32 + 4))
                while link.0 != 0 {
                    used.insert([link.0, link.1])
                    let s = image.slice(layout.offset(link.0, link.1), 2)
                    link = (s.u8(0), s.u8(1))
                }
            }
            dir = (ds.u8(0), ds.u8(1))
        }

        for track in 1...layout.tracks {
            let count: Int
            let bits: Int
            switch format {
            case .d81:
                let bam = image.slice(layout.offset(40, track <= 40 ? 1 : 2), 256)
                let entry = bam.slice(0x10 + ((track - 1) % 40) * 6, 6)
                count = entry.u8(0)
                bits = entry.le32(1) | entry.u8(5) << 32
            default:
                let bam = image.slice(layout.offset(18, 0), 256)
                if track <= 35 {
                    count = bam.u8(track * 4)
                    bits = bam.le24(track * 4 + 1)
                } else {
                    count = bam.u8(0xDD + track - 36)
                    bits = image.slice(layout.offset(53, 0), 256).le24((track - 36) * 3)
                }
            }
            var free = 0
            for sector in 0..<layout.sectorsPerTrack(track) {
                let isFree = bits >> sector & 1 == 1
                if isFree { free += 1 }
                #expect(isFree != used.contains([track, sector]), "BAM track \(track) sector \(sector)")
            }
            #expect(count == free, "free count on track \(track)")
        }
    }

    // MARK: - Amstrad CPC and Spectrum +3

    @Test("Full CPC disk keeps what fits, without crashing")
    func cpcFull() throws {
        let samples = Self.files(20, size: 16_512, ext: "scr")
        let (image, report) = try Self.write("T.dsk", files: samples) { url, inputs in
            CPCDiskWriter.shared.createDiskImage(at: url, volumeName: "BITPAST", size: .kb180, files: inputs)
        }
        let files = AmstradDiskTests.Disk(image: image).files()
        // 178 data blocks hold ten 17-block files
        #expect(files.count == 10)
        #expect(files.count + report.skipped.count == samples.count)
        #expect(files.map(\.data) == Array(samples.prefix(files.count)).map(\.data))
    }

    @Test("Full Spectrum +3 disk keeps what fits, without crashing")
    func plus3Full() throws {
        let samples = Self.files(40, size: 6_912, ext: "scr")
        let (image, report) = try Self.write("T.dsk", files: samples) { url, inputs in
            TRDWriter.shared.createDiskImage(at: url, volumeName: "BITPAST", format: .dsk, size: .kb180, files: inputs)
        }
        let files = AmstradDiskTests.Disk(image: image, firstSectorID: 1, reservedTracks: 1).files()
        #expect(!files.isEmpty && !report.skipped.isEmpty)
        #expect(files.count + report.skipped.count == samples.count)
        // Each file carries its 128-byte PLUS3DOS header
        #expect(files.map { $0.data.dropFirst(128) } == Array(samples.prefix(files.count)).map { $0.data[...] })
    }

    // MARK: - Amiga

    @Test("Amiga files across the root block read back intact")
    func amigaAcrossRoot() throws {
        let samples = Self.files(14, size: 40_000, ext: "iff")
        let (image, report) = try Self.write("T.adf", files: samples) { url, inputs in
            ADFWriter.shared.createDiskImage(at: url, volumeName: "BITPAST", size: .kb880, files: inputs)
        }
        let files = AmigaDiskTests.readFiles(image, root: 880).files
        #expect(report.skipped.isEmpty)
        #expect(Set(files.map(\.data)) == Set(samples.map(\.data)))
    }

    @Test("Full Amiga disk keeps what fits and reports the rest")
    func amigaFull() throws {
        let samples = Self.files(30, size: 40_000, ext: "iff")
        let (image, report) = try Self.write("T.adf", files: samples) { url, inputs in
            ADFWriter.shared.createDiskImage(at: url, volumeName: "BITPAST", size: .kb880, files: inputs)
        }
        let files = AmigaDiskTests.readFiles(image, root: 880).files
        #expect(!report.skipped.isEmpty)
        #expect(files.count + report.skipped.count == samples.count)
        #expect(Set(files.map(\.data)) == Set(samples.prefix(files.count).map(\.data)))
    }

    // MARK: - ProDOS

    @Test("ProDOS uses the blocks right after the bitmap")
    func prodosFirstBlocks() async throws {
        let volume = try await ProDOSDiskTests.makeVolume(blocks: 280, files: TestDisk.standardFiles(ext: "bin"))
        let (_, used) = volume.files()
        #expect(used.contains(7), "block 7 should hold file data")
    }

    @Test("ProDOS refuses the 52nd file without damaging the disk")
    func prodosDirectoryFull() async throws {
        let dir = try TestDisk.makeDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }
        let url = dir.appendingPathComponent("TEST.po")
        _ = await withCheckedContinuation { c in
            ProDOSWriter.shared.createDiskImage(at: url, volumeName: "BITPAST", totalBlocks: 1600) { ok, _ in c.resume(returning: ok) }
        }
        var results: [Bool] = []
        for i in 1...52 {
            let ok: Bool = await withCheckedContinuation { c in
                ProDOSWriter.shared.addFile(diskImagePath: url, fileName: "F\(i)", fileData: TestDisk.bytes(600, seed: UInt32(i)),
                                            fileType: 0x06, auxType: 0x2000) { ok, _ in c.resume(returning: ok) }
            }
            results.append(ok)
        }
        #expect(results.prefix(51).allSatisfy { $0 })
        #expect(results.last == false)
        let files = ProDOSDiskTests.Volume(image: try Data(contentsOf: url)).files().files
        #expect(files.count == 51)
    }

    // MARK: - Names

    @Test("Short disk names are made unique and never empty")
    func uniqueNames() {
        let names = DiskFileNames.unique(["photo", "PHOTO", "", "photo"], maxLength: 5) { $0.uppercased() }
        #expect(names == ["PHOTO", "PHOT1", "IMG", "PHOT2"])
    }

    @Test("Commodore disks get unique names for same-named pictures")
    func commodoreDuplicateNames() throws {
        let samples = [SampleFile(name: "A", ext: "prg", data: TestDisk.bytes(10, seed: 1)),
                       SampleFile(name: "A", ext: "kla", data: TestDisk.bytes(10, seed: 2))]
        let (image, _) = try Self.write("T.d64", files: samples) { url, inputs in
            D64Writer.shared.createDiskImageWithNames(at: url, volumeName: "BITPAST", format: .d64, size: .kb170, files: inputs)
        }
        #expect(CommodoreDiskTests.readFiles(image, layout: .d64).map(\.name) == ["A", "A1"])
    }
}

/// Batch save names and the export snapshot.
@Suite("Export safety")
@MainActor
struct ExportSafetyTests {

    @Test("Batch saves never reuse an existing or earlier name")
    func uniqueDestination() throws {
        let dir = try TestDisk.makeDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }
        try Data().write(to: dir.appendingPathComponent("photo.png"))
        var used = Set<String>()
        let first = ConverterViewModel.uniqueDestination(in: dir, name: "photo.png", ext: "png", used: &used)
        let second = ConverterViewModel.uniqueDestination(in: dir, name: "photo.jpg", ext: "png", used: &used)
        let bare = ConverterViewModel.uniqueDestination(in: dir, name: "noext", ext: "png", used: &used)
        #expect(first.lastPathComponent == "photo 2.png")
        #expect(second.lastPathComponent == "photo 3.png")
        #expect(bare.lastPathComponent == "noext.png")
    }

    @Test("An export job keeps the settings it started with, for the system it was made for")
    func jobSnapshot() {
        let vm = ConverterViewModel()
        vm.selectedMachineIndex = 8
        let job = vm.makeExportJob(items: [], machineIndex: 2)
        #expect(job.machineIndex == 2)
        #expect(job.machine.name == vm.machines[2].name)
        let before = job.settings.map(\.selectedValue)
        let slider = vm.machines[2].options.firstIndex { $0.type == .slider }!
        vm.machines[2].options[slider].selectedValue = "12345"
        #expect(job.settings.map(\.selectedValue) == before)
    }

    @Test("Shift-click after removing pictures doesn't crash")
    func rangeAfterRemove() {
        let vm = ConverterViewModel()
        let images = (0..<4).map { InputImage(name: "\($0).png", image: NSImage(size: NSSize(width: 4, height: 4)), details: "") }
        vm.inputImages = images
        vm.lastClickedIndex = 3
        vm.inputImages.removeLast(2)
        vm.selectRange(to: images[0].id)
        #expect(vm.selectedImageIds == Set(images.prefix(2).map(\.id)))
    }

    @Test("Save refuses a result that belongs to another picture or an older conversion")
    func staleSave() {
        let vm = ConverterViewModel()
        let a = InputImage(name: "a.png", image: NSImage(size: NSSize(width: 4, height: 4)), details: "")
        let b = InputImage(name: "b.png", image: NSImage(size: NSSize(width: 4, height: 4)), details: "")
        vm.inputImages = [a, b]
        vm.selectedImageId = b.id
        vm.currentResult = ConversionResult(previewImage: NSImage(), fileAssets: [])
        vm.currentResultImageId = a.id
        vm.currentResultGeneration = vm.conversionGeneration
        vm.saveImage(as: .png)
        #expect(vm.errorMessage != nil, "A's result must not be saved as B")

        vm.errorMessage = nil
        vm.currentResultImageId = b.id
        vm.currentResultGeneration = vm.conversionGeneration - 1
        vm.saveNativeFile()
        #expect(vm.errorMessage != nil, "an older conversion must not be saved")
    }

    @Test("Edits to a locked picture change its own settings, not the machine's")
    func lockedEdits() {
        let vm = ConverterViewModel()
        vm.selectedMachineIndex = 8
        let image = InputImage(name: "a.png", image: NSImage(size: NSSize(width: 4, height: 4)), details: "")
        vm.inputImages = [image]
        vm.selectedImageId = image.id
        vm.lockCurrentSettings()
        let slider = vm.currentMachine.options.firstIndex { $0.type == .slider }!
        let global = vm.currentMachine.options[slider].selectedValue
        vm.setOption(at: slider, to: "7")
        #expect(vm.effectiveSettings[slider].selectedValue == "7")
        #expect(vm.currentMachine.options[slider].selectedValue == global)
    }
}
