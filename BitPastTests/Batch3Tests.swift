import AppKit
import Foundation
import Testing
@testable import BitPast

/// Previews with the machine's shape, files that match their previews, disk details,
/// and settings that must change the picture.
@Suite("Previews, files and settings")
struct Batch3Tests {

    static func options(_ machine: RetroMachine, _ changes: [String: String]) -> [ConversionOption] {
        DefaultOutputTests.options(machine, changes)
    }

    static func convert(_ machine: RetroMachine, _ changes: [String: String] = [:]) async throws -> ConversionResult {
        try await machine.convert(sourceImage: ConverterGoldenTests.testPicture(), withSettings: options(machine, changes))
    }

    static func previewSize(_ result: ConversionResult) throws -> (width: Int, height: Int) {
        var rect = CGRect(origin: .zero, size: result.previewImage.size)
        let cg = try #require(result.previewImage.cgImage(forProposedRect: &rect, context: nil, hints: nil))
        return (cg.width, cg.height)
    }

    // MARK: Preview shapes

    /// Every machine shows a 4:3-ish picture (the TV's shape), whatever its pixel
    /// shape. 640×200 previews count as 640×400, since the preview view doubles them.
    @Test("Previews have the screen's shape", arguments: ConverterGoldenTests.machineNames)
    func previewShape(machineName: String) async throws {
        let machine = ConverterGoldenTests.makeMachine(machineName)
        let modes = machine.options.first { $0.key == "mode" }?.values ?? [""]
        for mode in modes {
            var changes: [String: String] = mode.isEmpty ? [:] : ["mode": mode]
            // The Amiga's interlaced 320×512 screen is the tall one to check
            if machineName.hasPrefix("Amiga") { changes["resolution"] = "320×512" }
            let size = try Self.previewSize(try await Self.convert(machine, changes))
            var height = Double(size.height)
            if size.width == 640 && size.height == 200 { height = 400 }
            let ratio = Double(size.width) / height
            #expect((1.15...1.75).contains(ratio), "\(machineName) \(mode): preview \(size.width)×\(size.height)")
        }
    }

    // MARK: Files match their previews

    /// The .scr file, decoded as the Spectrum shows it, gives the preview's colours.
    @Test("ZX Spectrum .scr decodes to the preview")
    func spectrumFileMatchesPreview() async throws {
        let result = try await Self.convert(ZXSpectrumConverter())
        let scr = try DefaultOutputTests.file(result)
        try #require(scr.count == 6912)
        let preview = try DefaultOutputTests.previewPixels(result)
        let size = try Self.previewSize(result)
        let scale = size.width / 256
        var mismatches = 0
        for y in 0..<192 {
            for x in 0..<256 {
                let address = ((y & 0xC0) << 5) | ((y & 7) << 8) | ((y & 0x38) << 2) | (x >> 3)
                let bit = (scr[address] >> (7 - (x & 7))) & 1
                let attr = Int(scr[6144 + (y / 8) * 32 + x / 8])
                let colour = (bit == 1 ? attr & 7 : (attr >> 3) & 7) * 2 + ((attr >> 6) & 1)
                let rgb = ZXSpectrumConverter.zxPalette[colour]
                let p = preview[(y * scale) * size.width + x * scale]
                if p.0 != rgb[0] || p.1 != rgb[1] || p.2 != rgb[2] { mismatches += 1 }
            }
        }
        #expect(mismatches == 0)
    }

    /// Medium resolution has 4 colours: the file's pixels only use palette entries
    /// 0-3, and each matches the preview.
    @Test("Atari ST Medium .pi2 decodes to the preview")
    func atariSTMediumMatchesPreview() async throws {
        let result = try await Self.convert(AtariSTConverter(), ["mode": "Medium Res (640×200)"])
        let file = try DefaultOutputTests.file(result)
        try #require(file.count == 32034)
        let palette: [[Int]] = (0..<16).map { i in
            let w = Int(file[2 + i * 2]) << 8 | Int(file[3 + i * 2])
            return [(w >> 8) & 7, (w >> 4) & 7, w & 7]
        }
        let preview = try DefaultOutputTests.previewPixels(result)
        let size = try Self.previewSize(result)
        let sx = size.width / 640, sy = size.height / 200
        var mismatches = 0
        for y in 0..<200 {
            for x in 0..<640 {
                let word = 34 + (y * 80 + (x / 16) * 2) * 2   // 2 interleaved planes
                let bit = 15 - x % 16
                let p0 = (Int(file[word]) << 8 | Int(file[word + 1])) >> bit & 1
                let p1 = (Int(file[word + 2]) << 8 | Int(file[word + 3])) >> bit & 1
                let c = palette[p0 | p1 << 1]
                let p = preview[(y * sy) * size.width + x * sx]
                if Int(p.0) / 32 != c[0] || Int(p.1) / 32 != c[1] || Int(p.2) / 32 != c[2] { mismatches += 1 }
            }
        }
        #expect(mismatches == 0)
    }

    /// Mono clears b2d's palette table to black and white; the next colour
    /// conversion must get the Wikipedia colours back.
    @Test("Apple II Wikipedia palette survives a Mono conversion")
    func appleIIPaletteAfterMono() async throws {
        let machine = AppleIIConverter()
        let wiki = ["mode": "DHGR", "palette": "Wikipedia NTSC"]
        let before = try ConverterGoldenTests.fingerprint(try await Self.convert(machine, wiki))
        _ = try await Self.convert(machine, ["mode": "Mono"])
        let after = try ConverterGoldenTests.fingerprint(try await Self.convert(machine, wiki))
        #expect(before == after)
    }

    /// The IIgs has 4 bits per channel, so the preview only shows multiples of 17.
    @Test("IIgs previews show only IIgs colours", arguments: [
        "3200 Colors (Brooks)", "320x200 (16 Colors)", "640x200 Enhanced (16 Colors)", "640x200 Desktop (16 Colors)",
    ])
    func iigsPreviewColours(mode: String) async throws {
        let preview = try DefaultOutputTests.previewPixels(try await Self.convert(AppleIIGSConverter(), ["mode": mode]))
        let off = preview.filter { $0.0 % 17 != 0 || $0.1 % 17 != 0 || $0.2 % 17 != 0 }
        #expect(off.isEmpty, "\(off.count) pixels between IIgs levels")
    }

    /// Enhanced 640: even and odd columns each get colours from dark to light,
    /// alternating by brightness, and entries 8-15 repeat 0-7.
    @Test("IIgs Enhanced 640 alternates its palette")
    func iigsEnhancedPalette() async throws {
        let file = try DefaultOutputTests.file(try await Self.convert(AppleIIGSConverter(), ["mode": "640x200 Enhanced (16 Colors)"]))
        try #require(file.count >= 0x7E20)
        let colours: [Int] = (0..<16).map { Int(file[0x7E00 + $0 * 2]) | Int(file[0x7E01 + $0 * 2]) << 8 }
        #expect(Array(colours[8..<16]) == Array(colours[0..<8]))
        let bright = colours.map { ($0 >> 8 & 15) + ($0 >> 4 & 15) + ($0 & 15) }
        // Sorted order b0...b7 was dealt out as even = b0 b2 b4 b6, odd = b1 b3 b5 b7
        let interleaved = (0..<4).flatMap { [bright[$0], bright[4 + $0]] }
        for i in 1..<8 {
            #expect(interleaved[i] >= interleaved[i - 1] - 2, "brightness order at \(i): \(interleaved)")
        }
    }

    @Test("IIgs no longer offers the 3200 quantization choice")
    func iigsQuantizationOptionGone() {
        #expect(!AppleIIGSConverter().options.contains { $0.key == "quantization_method" })
    }

    // MARK: Disks

    @Test("2IMG header wraps a ProDOS image")
    func twoIMGHeader() {
        let image = TestDisk.bytes(143_360, seed: 9)
        let wrapped = ProDOSWriter.twoIMG(image)
        #expect(wrapped.count == 64 + image.count)
        #expect(wrapped.text(0, 4) == "2IMG")
        #expect(wrapped.le16(8) == 64, "header size")
        #expect(wrapped.le32(12) == 1, "ProDOS order")
        #expect(wrapped.le32(20) == 280, "blocks")
        #expect(wrapped.le32(24) == 64, "data offset")
        #expect(wrapped.le32(28) == image.count, "data length")
        #expect(wrapped.subdata(in: 64..<wrapped.count) == image)
    }

    @Test("TR-DOS types and start addresses")
    func trdosTypes() throws {
        #expect(TRDWriter.trdosType(for: "scr", length: 6912) == (0x43, 16384))
        #expect(TRDWriter.trdosType(for: "bas", length: 100) == (0x42, 0))
        #expect(TRDWriter.trdosType(for: "dat", length: 100) == (0x44, 0))
        #expect(TRDWriter.trdosType(for: "bin", length: 6912) == (0x43, 16384))
        #expect(TRDWriter.trdosType(for: "bin", length: 1000) == (0x43, 32768))

        let samples = [SampleFile(name: "SCREEN", ext: "scr", data: TestDisk.bytes(6912, seed: 1))]
        let image = try SpectrumDiskTests.write(format: .trd, size: .kb640, files: samples)
        let entry = image.slice(0, 16)
        #expect(entry.u8(8) == 0x43, "code file")
        #expect(entry.le16(9) == 16384, "loads at the screen")
    }

    @Test("Same-looking names stay apart on TR-DOS")
    func trdosUniqueNames() throws {
        let samples = [
            SampleFile(name: "PICTURE_A", ext: "c", data: TestDisk.bytes(100, seed: 1)),
            SampleFile(name: "PICTURE_B", ext: "c", data: TestDisk.bytes(100, seed: 2)),
        ]
        let files = SpectrumDiskTests.readFiles(try SpectrumDiskTests.write(format: .trd, size: .kb640, files: samples))
        #expect(Set(files.map(\.name)).count == 2, "\(files.map(\.name))")
        #expect(files.map(\.data) == samples.map(\.data))
    }

    /// Names are cleaned before they are claimed, so "PIC 1" and "PIC1" don't end up
    /// as two entries called PIC1.
    @Test("Names that clean up the same stay apart on FAT disks")
    func fatUniqueCleanNames() throws {
        let samples = [
            SampleFile(name: "PIC 1", ext: "pi1", data: TestDisk.bytes(100, seed: 1)),
            SampleFile(name: "PIC1", ext: "pi1", data: TestDisk.bytes(100, seed: 2)),
        ]
        let files = try FATDiskTests.volume(.atariST, size: .kb720, files: samples).files().files
        #expect(Set(files.map(\.name)).count == 2, "\(files.map(\.name))")
        #expect(files.map(\.data) == samples.map(\.data))
    }

    @Test("Name tracker keeps names unique within the length")
    func nameTracker() {
        let names = DiskNameTracker()
        #expect(names.claim("PICTURE_A", maxLength: 8) == "PICTURE_")
        #expect(names.claim("PICTURE_B", maxLength: 8) == "PICTURE1")
        #expect(names.claim("picture_c", maxLength: 8) == "picture2", "case doesn't make a name different")
        #expect(names.claim("", maxLength: 8) == "IMG")
        #expect(names.claim("", maxLength: 8) == "IMG1")
    }

    @Test("MSX 360 KB disks are single-sided")
    func msx360Geometry() throws {
        let image = try TestDisk.image(named: "TEST.dsk", files: TestDisk.standardFiles(ext: "sc2")) { url, inputs in
            MSXDiskWriter.shared.createDiskImage(at: url, volumeName: "BITPAST", size: .kb360, files: inputs)
        }
        #expect(image.count == 368_640)
        #expect(image.u8(0x15) == 0xF8, "media byte")
        #expect(image.le16(0x1A) == 1, "heads")
        #expect(image.le16(0x18) == 9, "sectors per track")
    }

    @Test("Disk sizes follow the format")
    func sizesPerFormat() {
        #expect(DiskSystem.bbcMicro.availableSizes(for: .ssd) == [.kb100, .kb200])
        #expect(DiskSystem.bbcMicro.availableSizes(for: .dsd) == [.kb200, .kb400])
        #expect(DiskSystem.zxSpectrum.availableSizes(for: .trd) == [.kb640])
        #expect(DiskSystem.zxSpectrum.availableSizes(for: .dsk) == [.kb180])
    }

    /// Disk BASIC loads type 2 files with LOADM; the .cm3 picture is data (type 1).
    @Test("CoCo file types")
    func cocoFileTypes() throws {
        let samples = [
            SampleFile(name: "PIC", ext: "bin", data: TestDisk.bytes(500, seed: 1)),
            SampleFile(name: "PIC3", ext: "cm3", data: TestDisk.bytes(500, seed: 2)),
        ]
        let disk = try CoCoDiskTests.write(size: .kb180, files: samples)
        let directory = disk.sector(track: 17, sector: 3)
        #expect(directory.u8(11) == 2, ".bin is machine code")
        #expect(directory.u8(32 + 11) == 1, ".cm3 is data")
    }

    // MARK: Temp files

    /// A replaced preview's native file is deleted from the temp folder, but not a
    /// palette-edited one, which an export may still be saving.
    @Test("Replaced previews leave no temp files behind")
    @MainActor
    func tempFilesOfReplacedPreviews() throws {
        let temp = FileManager.default.temporaryDirectory
        func asset() throws -> URL {
            let url = temp.appendingPathComponent("batch3_\(UUID().uuidString).bin")
            try Data([1, 2, 3]).write(to: url)
            return url
        }
        let picture = NSImage(size: NSSize(width: 1, height: 1))
        let vm = ConverterViewModel()
        let plain = try asset(), edited = try asset(), last = try asset()
        defer { for url in [plain, edited, last] { try? FileManager.default.removeItem(at: url) } }

        vm.currentResult = ConversionResult(previewImage: picture, fileAssets: [plain])
        vm.currentResult = ConversionResult(previewImage: picture, fileAssets: [edited], editedPalettes: true)
        #expect(!FileManager.default.fileExists(atPath: plain.path), "replaced preview's file is deleted")
        vm.currentResult = ConversionResult(previewImage: picture, fileAssets: [last])
        #expect(FileManager.default.fileExists(atPath: edited.path), "edited file is kept for exports")
        #expect(FileManager.default.fileExists(atPath: last.path))
    }

    // MARK: Settings that change the picture

    /// Each pair must give different pictures; they used to give the same one.
    @Test("Settings change the picture", arguments: [
        ("AmstradCPC", "Mode 0 (160×200, 16 colors)", "dither", "None", "Floyd-Steinberg"),
        ("AmstradCPC", "Mode 0 (160×200, 16 colors)", "dither", "None", "Bayer 16x16"),
        ("AmstradCPC", "Mode 1 (320×200, 4 colors)", "dither", "Bayer 16x16", "Blue 8x8"),
        ("AmstradCPC", "Mode 1 (320×200, 4 colors)", "dither", "Blue 8x8", "Blue 16x16"),
        ("Plus4", "Multicolor (160×200)", "dither", "Blue 8x8", "Blue 16x16"),
        ("AmstradCPC", "Mode 1 (320×200, 4 colors)", "contrast", "HE", "CLAHE"),
        ("AmstradCPC", "Mode 1 (320×200, 4 colors)", "color_match", "Euclidean", "Mahalanobis"),
        ("Plus4", "Multicolor (160×200)", "dither", "None", "Floyd-Steinberg"),
        ("Plus4", "HiRes (320×200)", "dither", "None", "Blue 16x16"),
        ("Plus4", "HiRes (320×200)", "contrast", "HE", "CLAHE"),
        ("VIC20", "LowRes (88×184)", "dither", "None", "Floyd-Steinberg"),
        ("C64", "PETSCII (40×25)", "dither", "None", "Atkinson"),
        ("Amiga500", "HAM6 (4096 colors)", "dither", "None", "Floyd-Steinberg"),
        ("Amiga1200", "HAM8 (262144 colors)", "dither", "None", "Floyd-Steinberg"),
        ("MSX", "Screen 5 (MSX2)", "contrast", "HE", "CLAHE"),
        ("MSX", "Screen 5 (MSX2)", "contrast", "HE", "SWAHE"),
    ])
    func settingChangesPicture(machineName: String, mode: String, key: String, a: String, b: String) async throws {
        let machine = ConverterGoldenTests.makeMachine(machineName)
        let first = try ConverterGoldenTests.fingerprint(try await Self.convert(machine, ["mode": mode, key: a]))
        let second = try ConverterGoldenTests.fingerprint(try await Self.convert(machine, ["mode": mode, key: b]))
        #expect(first != second, "\(machineName) \(mode): \(key) \(a) and \(b) look the same")
    }

    /// SWAHE on a smooth gradient keeps the in-between greys instead of snapping
    /// every pixel to black or white.
    @Test("SWAHE keeps a gradient's middle tones")
    func swaheIsNotAThreshold() {
        let width = 64, height = 32
        var pixels: [[Float]] = (0..<(width * height)).map { i in
            let v = Float(i % width) / Float(width - 1) * 255
            return [v, v, v]
        }
        AtariFamilyImageOps.applySWAHE(&pixels, width: width, height: height, windowSize: 16)
        let middle = pixels.filter { $0[0] > 40 && $0[0] < 215 }.count
        #expect(middle > pixels.count / 3, "only \(middle) of \(pixels.count) pixels are mid-grey")
    }

    /// The 16×16 patterns run 0-255, so they darken as much as they lighten.
    @Test("16×16 dither patterns are balanced")
    func sixteenPatternsBalanced() {
        for matrix in [CommodoreFamilyImageOps.generateBayer16x16(), CommodoreFamilyImageOps.generateBlueNoise16x16()] {
            let values = matrix.flatMap { $0 }.map(Int.init).sorted()
            #expect(values == Array(0..<256))
        }
    }

    /// Options the panel hides in modes where they do nothing.
    @Test("Unused options are hidden per mode")
    func unusedOptions() {
        #expect(ContentView.optionUnused("cga_palette", mode: "EGA (16 colors)"))
        #expect(!ContentView.optionUnused("cga_palette", mode: "CGA (4 colors)"))
        #expect(ContentView.optionUnused("dither", mode: "CGA 80×25 Text"))
        #expect(ContentView.optionUnused("color_match", mode: "Screen 8 (MSX2)"))
        #expect(ContentView.optionUnused("color_match", mode: "Graphics 9 (80×192, 16 shades)"))
        #expect(ContentView.optionUnused("colorset", mode: "CoCo 3 (320×200, 16 colors)"))
        #expect(!ContentView.optionUnused("colorset", mode: "PMODE 3 (128×192, 4 colors)"))
        #expect(ContentView.optionUnused("palette", mode: "Mono"))
        #expect(!ContentView.optionUnused("palette", mode: "DHGR"))
    }
}
