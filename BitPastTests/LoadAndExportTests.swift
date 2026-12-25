import AppKit
import Foundation
import Testing
import UniformTypeIdentifiers
@testable import BitPast

/// Pictures that can't be opened say so, pictures dragged from other apps open, and
/// batch saves clean up their temp files.
@Suite("Opening pictures and batch exports")
@MainActor
struct LoadAndExportTests {

    static func pngData() throws -> Data {
        let rep = try #require(NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 8, pixelsHigh: 6,
                                                bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true,
                                                isPlanar: false, colorSpaceName: .deviceRGB,
                                                bytesPerRow: 0, bitsPerPixel: 0))
        return try #require(rep.representation(using: .png, properties: [:]))
    }

    /// Waits up to 5 seconds for `condition`, letting the drop callbacks run.
    static func waitFor(_ condition: () -> Bool) async {
        for _ in 0..<100 where !condition() {
            try? await Task.sleep(nanoseconds: 50_000_000)
        }
    }

    static func tempFile(_ ext: String, _ data: Data = Data([1, 2, 3])) throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("loadexport_\(UUID().uuidString).\(ext)")
        try data.write(to: url)
        return url
    }

    @Test("Empty images don't count as pictures")
    func usableImages() throws {
        #expect(!ConverterViewModel.isUsable(NSImage(size: .zero)))
        #expect(!ConverterViewModel.isUsable(NSImage(size: NSSize(width: 10, height: 10))), "no pixels")
        #expect(ConverterViewModel.isUsable(try #require(NSImage(data: try Self.pngData()))))
    }

    @Test("A file that isn't a picture gives a message")
    func unreadableFileReported() async throws {
        let url = try Self.tempFile("png", Data("not a picture".utf8))
        defer { try? FileManager.default.removeItem(at: url) }
        let vm = ConverterViewModel()
        #expect(vm.handleDrop(providers: [NSItemProvider(object: url as NSURL)]))
        await Self.waitFor { vm.errorMessage != nil }
        #expect(vm.errorMessage?.contains(url.lastPathComponent) == true)
        #expect(vm.inputImages.isEmpty)
    }

    /// The good picture's conversion used to clear the message about the bad one.
    @Test("A bad file dropped with a good one is still reported", arguments: [false, true])
    func mixedDrop(badFirst: Bool) async throws {
        let bad = try Self.tempFile("png", Data("not a picture".utf8))
        let good = try Self.tempFile("png", try Self.pngData())
        defer { for url in [bad, good] { try? FileManager.default.removeItem(at: url) } }
        let vm = ConverterViewModel()
        let urls = badFirst ? [bad, good] : [good, bad]
        #expect(vm.handleDrop(providers: urls.map { NSItemProvider(object: $0 as NSURL) }))
        await Self.waitFor { !vm.inputImages.isEmpty && vm.currentResult != nil && !vm.isConverting }
        try? await Task.sleep(nanoseconds: 200_000_000)
        #expect(vm.inputImages.count == 1)
        #expect(vm.currentResult != nil, "the good picture was converted")
        #expect(vm.errorMessage?.contains(bad.lastPathComponent) == true)

        // The next drop starts afresh
        let provider = NSItemProvider(item: try Self.pngData() as NSData, typeIdentifier: UTType.png.identifier)
        #expect(vm.handleDrop(providers: [provider]))
        await Self.waitFor { vm.inputImages.count == 2 }
        #expect(vm.errorMessage == nil)
    }

    @Test("Several failures are listed together")
    func failuresListed() {
        let vm = ConverterViewModel()
        for name in ["a.png", "b.png", "c.png", "d.png", "e.png"] { vm.reportLoadFailure(name) }
        #expect(vm.errorMessage == "5 files couldn't be opened (a.png, b.png, c.png and 2 more). They aren't pictures macOS can read.")
    }

    /// Photos and browsers offer the picture's data, not a file URL.
    @Test("A picture dragged from another app opens")
    func imageDataDrop() async throws {
        let vm = ConverterViewModel()
        let provider = NSItemProvider(item: try Self.pngData() as NSData, typeIdentifier: UTType.png.identifier)
        provider.suggestedName = "Holiday"
        #expect(vm.handleDrop(providers: [provider]))
        await Self.waitFor { !vm.inputImages.isEmpty }
        #expect(vm.inputImages.count == 1)
        #expect(vm.inputImages.first?.name == "Holiday")
        #expect(vm.inputImages.first?.image.size == NSSize(width: 8, height: 6))
        #expect(vm.errorMessage == nil)
    }

    @Test("Batch saves delete their temp files but not the preview's or the edited one's")
    func exportFilesDiscarded() throws {
        let vm = ConverterViewModel()
        let picture = NSImage(size: NSSize(width: 1, height: 1))
        let shown = try Self.tempFile("bin"), exported = try Self.tempFile("bin")
        let outside = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Caches/loadexport_\(UUID().uuidString).bin")
        try Data([1]).write(to: outside)
        defer { for url in [shown, exported, outside] { try? FileManager.default.removeItem(at: url) } }

        vm.currentResult = ConversionResult(previewImage: picture, fileAssets: [shown])
        let job = vm.makeExportJob(items: [])
        vm.discardExportFiles([shown, exported, outside], job: job)
        #expect(FileManager.default.fileExists(atPath: shown.path), "the preview's file stays")
        #expect(!FileManager.default.fileExists(atPath: exported.path), "the export's temp file goes")
        #expect(FileManager.default.fileExists(atPath: outside.path), "files outside the temp folder stay")
    }

    @Test("Batch image saves encode each format")
    func encodeFormats() throws {
        let image = try #require(NSImage(data: try Self.pngData()))
        let png = try ConverterViewModel.encode(image, as: .png)
        #expect(Array(png.prefix(4)) == [0x89, 0x50, 0x4E, 0x47])
        let jpg = try ConverterViewModel.encode(image, as: .jpg)
        #expect(Array(jpg.prefix(2)) == [0xFF, 0xD8])
        let gif = try ConverterViewModel.encode(image, as: .gif)
        #expect(String(decoding: gif.prefix(3), as: UTF8.self) == "GIF")
    }

    @Test("Native files are copied under unused names")
    func nativeCopies() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("loadexport_\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let source = try Self.tempFile("prg")
        defer { try? FileManager.default.removeItem(at: folder); try? FileManager.default.removeItem(at: source) }
        let result = ConversionResult(previewImage: NSImage(size: NSSize(width: 1, height: 1)), fileAssets: [source])
        var used = Set<String>()
        try ConverterViewModel.copyNativeFile(of: result, name: "photo.jpg", to: folder, used: &used)
        try ConverterViewModel.copyNativeFile(of: result, name: "photo.jpg", to: folder, used: &used)
        let names = try FileManager.default.contentsOfDirectory(atPath: folder.path).sorted()
        #expect(names == ["photo 2.prg", "photo.prg"])
    }
}
