import AppKit
import Foundation
import Testing
@testable import BitPast

/// The 640x200 Desktop mode uses the standard 640 mode colour table, so a picture keeps its
/// colours as a GS/OS desktop background: even columns black, red, green, white;
/// odd columns black, blue, yellow, white.
@Suite("Apple IIgs Desktop mode")
struct IIgsDesktopTests {

    nonisolated static func solid(_ r: CGFloat, _ g: CGFloat, _ b: CGFloat) -> NSImage {
        let ctx = CGContext(data: nil, width: 64, height: 40, bitsPerComponent: 8, bytesPerRow: 256,
                            space: CGColorSpace(name: CGColorSpace.sRGB)!,
                            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        ctx.setFillColor(CGColor(srgbRed: r, green: g, blue: b, alpha: 1))
        ctx.fill(CGRect(x: 0, y: 0, width: 64, height: 40))
        return NSImage(cgImage: ctx.makeImage()!, size: NSSize(width: 64, height: 40))
    }

    nonisolated static func convert(_ image: NSImage) async throws -> Data {
        var options = AppleIIGSConverter().options
        options[options.firstIndex { $0.key == "mode" }!].selectedValue = "640x200 Desktop (16 Colors)"
        if let i = options.firstIndex(where: { $0.key == "dither" }) { options[i].selectedValue = "None" }
        let result = try await AppleIIGSConverter().convert(sourceImage: image, withSettings: options)
        return try Data(contentsOf: try #require(result.fileAssets.first))
    }

    @Test("The file carries the standard 640 mode colour table in every line")
    func table() async throws {
        let file = try await Self.convert(ConverterGoldenTests.testPicture())
        #expect(file.count == 32768)
        let standard: [UInt16] = [0x000, 0xF00, 0x0F0, 0xFFF, 0x000, 0x00F, 0xFF0, 0xFFF]
        for c in 0..<16 {
            let v = UInt16(file[32256 + c * 2]) | UInt16(file[32256 + c * 2 + 1]) << 8
            #expect(v == standard[c % 8], "colour \(c)")
        }
        for y in 0..<200 { #expect(file[32000 + y] == 0x80) }
    }

    /// The colour each of a byte's four pixels shows: bits 7-6 use colours 8-11,
    /// 5-4 use 12-15, 3-2 use 0-3 and 1-0 use 4-7.
    nonisolated static func shown(_ file: Data, byte: Int) -> [UInt16] {
        let b = Int(file[byte])
        return [(b >> 6) & 3 + 8, (b >> 4) & 3 + 12, (b >> 2) & 3, b & 3 + 4].map { c in
            UInt16(file[32256 + c * 2]) | UInt16(file[32256 + c * 2 + 1]) << 8
        }
    }

    @Test("Red, green, blue and yellow land in the columns that can show them")
    func columns() async throws {
        for (rgb, even, odd) in [((1.0, 0.0, 0.0), UInt16(0xF00), nil as UInt16?),
                                 ((0.0, 1.0, 0.0), 0x0F0, nil),
                                 ((0.0, 0.0, 1.0), nil, 0x00F),
                                 ((1.0, 1.0, 0.0), nil, 0xFF0)] {
            let file = try await Self.convert(Self.solid(rgb.0, rgb.1, rgb.2))
            let px = Self.shown(file, byte: 100 * 160 + 80)
            if let even { #expect(px[0] == even && px[2] == even, "\(rgb) even \(px)") }
            if let odd { #expect(px[1] == odd && px[3] == odd, "\(rgb) odd \(px)") }
        }
    }
}
