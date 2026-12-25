import AppKit
import Foundation
import Testing
@testable import BitPast

/// Native files the default settings produce must load and look right on the real machine.
@Suite("Default outputs")
struct DefaultOutputTests {

    // MARK: Helpers

    static func options(_ machine: RetroMachine, _ changes: [String: String]) -> [ConversionOption] {
        var options = machine.options
        for (key, value) in changes {
            options[options.firstIndex { $0.key == key }!].selectedValue = value
        }
        return options
    }

    static func file(_ result: ConversionResult) throws -> [UInt8] {
        [UInt8](try Data(contentsOf: try #require(result.fileAssets.first)))
    }

    /// A picture filled with one colour.
    static func solid(_ r: UInt8, _ g: UInt8, _ b: UInt8, width: Int = 64, height: Int = 64) -> NSImage {
        let ctx = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
                            space: CGColorSpace(name: CGColorSpace.sRGB)!,
                            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        ctx.setFillColor(red: CGFloat(r) / 255, green: CGFloat(g) / 255, blue: CGFloat(b) / 255, alpha: 1)
        ctx.fill(CGRect(x: 0, y: 0, width: width, height: height))
        return NSImage(cgImage: ctx.makeImage()!, size: NSSize(width: width, height: height))
    }

    /// The preview's pixels as RGB triples.
    static func previewPixels(_ result: ConversionResult) throws -> [(UInt8, UInt8, UInt8)] {
        var rect = CGRect(origin: .zero, size: result.previewImage.size)
        let cg = try #require(result.previewImage.cgImage(forProposedRect: &rect, context: nil, hints: nil))
        let ctx = CGContext(data: nil, width: cg.width, height: cg.height, bitsPerComponent: 8, bytesPerRow: cg.width * 4,
                            space: CGColorSpace(name: CGColorSpace.sRGB)!,
                            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        ctx.draw(cg, in: CGRect(x: 0, y: 0, width: cg.width, height: cg.height))
        let p = ctx.data!.bindMemory(to: UInt8.self, capacity: cg.width * cg.height * 4)
        return (0..<cg.width * cg.height).map { (p[$0 * 4], p[$0 * 4 + 1], p[$0 * 4 + 2]) }
    }

    static func meanLuma(_ result: ConversionResult) throws -> Double {
        let pixels = try previewPixels(result)
        return pixels.reduce(0.0) { $0 + 0.299 * Double($1.0) + 0.587 * Double($1.1) + 0.114 * Double($1.2) } / Double(pixels.count)
    }

    // MARK: Contrast

    @Test("CLAHE keeps the picture about as bright as no contrast step, on every machine that offers it",
          arguments: ConverterGoldenTests.machineNames)
    func claheIsNotBlack(machineName: String) async throws {
        let machine = ConverterGoldenTests.makeMachine(machineName)
        guard let contrast = machine.options.first(where: { $0.key == "contrast" || $0.key == "contrast_method" }),
              contrast.values.contains("CLAHE") else { return }
        let image = ConverterGoldenTests.testPicture()
        // An ordered dither keeps the comparison repeatable
        var base = machine.options
        if let i = base.firstIndex(where: { $0.key == "dither" }), base[i].values.contains("Bayer 4x4") {
            base[i].selectedValue = "Bayer 4x4"
        }
        var clahe = base, none = base
        clahe[clahe.firstIndex { $0.key == contrast.key }!].selectedValue = "CLAHE"
        none[none.firstIndex { $0.key == contrast.key }!].selectedValue = "None"
        let with = try Self.meanLuma(try await machine.convert(sourceImage: image, withSettings: clahe))
        let without = try Self.meanLuma(try await machine.convert(sourceImage: image, withSettings: none))
        #expect(with > without * 0.6, "\(machineName): CLAHE mean luma \(with), none \(without)")
    }

    // MARK: BBC Micro

    @Test("BBC Mode 2 uses logical colours 0-7 only, so nothing flashes")
    func bbcMode2DoesNotFlash() async throws {
        let machine = BBCMicroConverter()
        let result = try await machine.convert(sourceImage: ConverterGoldenTests.testPicture(),
                                               withSettings: Self.options(machine, ["mode": "Mode 2 (160×256, 8 colors)"]))
        // 20 KB of screen memory, then the mode and palette trailer
        let screen = Array(try Self.file(result).prefix(20480))
        #expect(screen.count == 20480)
        #expect(screen.allSatisfy { $0 & 0xC0 == 0 })
        #expect(screen.contains { $0 != 0 })
    }

    // MARK: MSX

    @Test("Screen 5 is VRAM as BLOAD ,S loads it: bitmap at $0000, palette at $7680")
    func msxScreen5Layout() async throws {
        let machine = MSXConverter()
        let result = try await machine.convert(sourceImage: Self.solid(255, 255, 255),
                                               withSettings: Self.options(machine, ["mode": "Screen 5 (MSX2)", "dither": "None"]))
        let file = try Self.file(result)
        #expect(Array(file.prefix(7)) == [0xFE, 0x00, 0x00, 0x9F, 0x76, 0x00, 0x00])
        #expect(file.count == 7 + 0x7680 + 32)
        // A white picture: every pixel is the palette entry that holds white
        let pixel = file[7] >> 4
        #expect(file[7..<(7 + 27136)].allSatisfy { $0 == pixel << 4 | pixel })
        let entry = 7 + 0x7680 + Int(pixel) * 2
        #expect(file[entry] == 0x77 && file[entry + 1] == 0x07)
    }

    @Test("Screen 8 bytes are GGGRRRBB")
    func msxScreen8BitOrder() async throws {
        let machine = MSXConverter()
        let settings = Self.options(machine, ["mode": "Screen 8 (MSX2)", "dither": "None"])
        let red = try Self.file(try await machine.convert(sourceImage: Self.solid(255, 0, 0), withSettings: settings))
        let green = try Self.file(try await machine.convert(sourceImage: Self.solid(0, 255, 0), withSettings: settings))
        #expect(red[7 + 1000] == 0b000_111_00)
        #expect(green[7 + 1000] == 0b111_000_00)
    }

    @Test("Screen 2 never uses colour 0, which is transparent; black is colour 1")
    func msxScreen2NoTransparent() async throws {
        let cg = Self.solid(0, 0, 0).cgImage(forProposedRect: nil, context: nil, hints: nil)!
        let options = MSXConverter().options
        let black = try await MSXConverter().screen2(cgImage: cg, framing: ImageFraming(options), ditherAlg: "None", ditherAmount: 0,
                                                     contrast: "None", filter: "None", colorMatch: "Perceptive", saturation: 1, gamma: 1)
        #expect(black.colorTable.allSatisfy { $0 >> 4 != 0 && $0 & 0x0F != 0 })
        let picture = ConverterGoldenTests.testPicture().cgImage(forProposedRect: nil, context: nil, hints: nil)!
        let photo = try await MSXConverter().screen2(cgImage: picture, framing: ImageFraming(options), ditherAlg: "Floyd-Steinberg", ditherAmount: 0.5,
                                                     contrast: "None", filter: "None", colorMatch: "Perceptive", saturation: 1, gamma: 1)
        #expect(photo.colorTable.allSatisfy { $0 >> 4 != 0 && $0 & 0x0F != 0 })
    }

    @Test("High saturation with gamma gives real colours, not black from NaN")
    func msxSaturationClamped() async throws {
        let machine = MSXConverter()
        let settings = Self.options(machine, ["mode": "Screen 8 (MSX2)", "dither": "None", "saturation": "2.0", "gamma": "1.5"])
        let result = try await machine.convert(sourceImage: Self.solid(200, 60, 40), withSettings: settings)
        let file = try Self.file(result)
        // Strong red: red bits high, blue none
        #expect((file[7 + 1000] >> 2) & 0x07 >= 5)
    }

    // MARK: TRS-80 CoCo

    @Test("PMODE 3 shows the colour set's four colours, with no black")
    func cocoFourColourSets() async throws {
        let machine = TRS80CoCoConverter()
        for set in ["Set 0 (Green/Yellow/Blue/Red)", "Set 1 (Buff/Cyan/Magenta/Orange)"] {
            let result = try await machine.convert(sourceImage: ConverterGoldenTests.testPicture(),
                                                   withSettings: Self.options(machine, ["mode": "PMODE 3 (128×192, 4 colors)", "colorset": set]))
            let pixels = try Self.previewPixels(result)
            #expect(!pixels.contains { $0 == (0, 0, 0) }, "\(set)")
        }
    }

    @Test("A CoCo 1/2 .bin is a LOADM file for the first graphics page")
    func cocoLoadmWrapper() async throws {
        let machine = TRS80CoCoConverter()
        let file = try Self.file(try await machine.convert(sourceImage: ConverterGoldenTests.testPicture(),
                                                           withSettings: Self.options(machine, ["mode": "PMODE 4 (256×192, 2 colors)"])))
        #expect(file.count == 5 + 6144 + 5)
        #expect(Array(file.prefix(5)) == [0x00, 0x18, 0x00, 0x0E, 0x00])
        #expect(Array(file.suffix(5)) == [0xFF, 0x00, 0x00, 0x0E, 0x00])
    }

    @Test("CoCo 3 brown is GIME colour 36 (R2 G1 B0)")
    func coco3Brown() {
        #expect(TRS80CoCoConverter.coco3Fixed16[14] == [170, 85, 0])
    }

    // MARK: VIC-20

    @Test("The VIC-20 program loads at $1001, runs SYS 4109 and keeps its data where the viewer reads it",
          arguments: ["HiRes (176×184)", "LowRes (88×184)"])
    func vic20Viewer(mode: String) async throws {
        let machine = VIC20Converter()
        let prg = try Self.file(try machine.convert(sourceImage: ConverterGoldenTests.testPicture(),
                                                          withSettings: Self.options(machine, ["mode": mode])))
        func at(_ address: Int) -> UInt8 { prg[2 + address - 0x1001] }
        #expect(prg[0] == 0x01 && prg[1] == 0x10)
        #expect(Array(prg[2..<14]) == [0x0B, 0x10, 0x0A, 0x00, 0x9E, 0x34, 0x31, 0x30, 0x39, 0x00, 0x00, 0x00])
        #expect(at(0x100D) == 0xA9)                       // LDA #, the first viewer instruction
        #expect(prg.count - 2 + 0x1001 <= 0x1E00)          // stays below the screen
        #expect(at(0x100E) & 0x08 != 0)  // the value for $900F: normal (not inverted) video
        // Colour RAM values are 0-7 (hires) or 8-15 (multicolour)
        let colours = (0..<506).map { at(0x1100 + $0) }
        #expect(colours.allSatisfy { mode.hasPrefix("HiRes") ? $0 < 8 : ($0 >= 8 && $0 < 16) })
    }

    // MARK: Plus/4

    @Test("Plus/4 files are Botticelli / Multi Botticelli: load address $7800, 10050 bytes",
          arguments: ["HiRes (320×200)", "Multicolor (160×200)"])
    func plus4Botticelli(mode: String) async throws {
        let machine = Plus4Converter()
        let file = try Self.file(try await machine.convert(sourceImage: ConverterGoldenTests.testPicture(),
                                                           withSettings: Self.options(machine, ["mode": mode])))
        #expect(file.count == 10050)
        #expect(file[0] == 0x00 && file[1] == 0x78)
        let multi = Array(file[2 + 1018..<2 + 1022]) == Array("MULT".utf8)
        #expect(multi == mode.hasPrefix("Multicolor"))
        // Luminance nibbles are 0-7
        #expect(file[2..<1002].allSatisfy { $0 & 0x88 == 0 })
    }

    @Test("Multi Botticelli stores the background colours as hue × 16 + luminance")
    func plus4BackgroundBytes() {
        let data = Plus4Converter.botticelliFile(luma: [], colour: [], bitmap: [], multicolour: (bits00: 0x71, bits11: 0x32))
        #expect(data[2 + 1022] == 0x23)   // bits 11: luminance 3, hue 2
        #expect(data[2 + 1023] == 0x17)   // bits 00: luminance 7, hue 1
    }
}
