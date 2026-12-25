import SwiftUI
import Combine
import UniformTypeIdentifiers

// GLOBAL STRUKTUR
struct InputImage: Identifiable, Hashable {
    let id = UUID()
    let name: String
    let image: NSImage
    let details: String

    // Extended metadata
    let fileURL: URL?
    let fileSize: Int64?        // In bytes
    let format: String          // File extension (e.g., "JPEG", "PNG")
    let bitsPerPixel: Int?
    let colorSpace: String?
    let dpi: Int?
    let hasAlpha: Bool

    // Per-image conversion settings (for batch export with individual settings)
    var lockedSettings: [ConversionOption]?
    var lockedMachineIndex: Int?  // Which machine these settings are for

    init(name: String, image: NSImage, details: String, fileURL: URL? = nil, fileSize: Int64? = nil, format: String = "Unknown", bitsPerPixel: Int? = nil, colorSpace: String? = nil, dpi: Int? = nil, hasAlpha: Bool = false, lockedSettings: [ConversionOption]? = nil, lockedMachineIndex: Int? = nil) {
        self.name = name
        self.image = image
        self.details = details
        self.fileURL = fileURL
        self.fileSize = fileSize
        self.format = format
        self.bitsPerPixel = bitsPerPixel
        self.colorSpace = colorSpace
        self.dpi = dpi
        self.hasAlpha = hasAlpha
        self.lockedSettings = lockedSettings
        self.lockedMachineIndex = lockedMachineIndex
    }

    var isLocked: Bool {
        lockedSettings != nil
    }

    // Mirroring applied before converting, so previews, saved files and disks all match
    private(set) var flipHorizontal = false
    private(set) var flipVertical = false
    /// The mirrored picture, made once per flip instead of on every conversion
    private var flippedImage: NSImage?

    mutating func toggleFlip(horizontal: Bool) {
        if horizontal { flipHorizontal.toggle() } else { flipVertical.toggle() }
        flippedImage = flipHorizontal || flipVertical
            ? image.flipped(horizontal: flipHorizontal, vertical: flipVertical) : nil
    }
    /// Which part shows when Fit crops or doesn't fill the screen; set by dragging the preview
    var fitOffset: CGPoint = .zero

    /// The picture to convert: the original, mirrored when flipped.
    var imageToConvert: NSImage {
        flippedImage ?? image
    }

    func hash(into hasher: inout Hasher) { hasher.combine(id) }
    static func == (lhs: InputImage, rhs: InputImage) -> Bool { lhs.id == rhs.id }

    // Helper to format file size
    var formattedFileSize: String? {
        guard let size = fileSize else { return nil }
        if size < 1024 {
            return "\(size) bytes"
        } else if size < 1024 * 1024 {
            return String(format: "%.1f KB", Double(size) / 1024.0)
        } else {
            return String(format: "%.1f MB", Double(size) / (1024.0 * 1024.0))
        }
    }
}

@MainActor
class ConverterViewModel: ObservableObject {
    static let shared = ConverterViewModel()

    @Published var machines: [RetroMachine] = [AppleIIConverter(), AppleIIGSConverter(), Amiga500Converter(), Amiga1200Converter(), AmstradCPCConverter(), Atari800Converter(), AtariSTConverter(), BBCMicroConverter(), C64Converter(), MSXConverter(), PCConverter(), Plus4Converter(), TRS80CoCoConverter(), VIC20Converter(), ZXSpectrumConverter(), ColecoVisionConverter(), PETConverter(), Atari2600Converter()]
    @Published var selectedMachineIndex: Int = 0
    
    @Published var inputImages: [InputImage] = []
    @Published var selectedImageId: UUID?
    @Published var selectedImageIds: Set<UUID> = []
    
    @Published var currentResult: ConversionResult? {
        didSet { discardTempAssets(of: oldValue, keeping: currentResult) }
    }

    /// Native files a save panel is about to copy. They outlive the result they came from
    /// until the panel closes.
    private var assetsBeingSaved = Set<URL>()
    private var discardWhenSaved = Set<URL>()

    /// Deletes the native files of a result that is no longer shown, so the temp folder
    /// doesn't fill up with one file per preview while settings change. Only files in
    /// the temp folder are touched.
    func discardTempAssets(of old: ConversionResult?, keeping current: ConversionResult? = nil) {
        // A palette-edited result is what exports save for its picture (see makeExportJob),
        // and an export may still be running; its file goes at the next launch
        guard let old, !old.editedPalettes else { return }
        let temp = FileManager.default.temporaryDirectory.standardizedFileURL.path
        let kept = Set(current?.fileAssets ?? [])
        for url in old.fileAssets where !kept.contains(url) && url.standardizedFileURL.path.hasPrefix(temp) {
            if assetsBeingSaved.contains(url) {
                discardWhenSaved.insert(url)
            } else {
                Self.removeTempFile(url)
            }
        }
    }

    /// Deletes a temp file, and the folder it was in when that was a converter's own
    /// subfolder of the temp folder (the Apple II's) and is now empty.
    nonisolated static func removeTempFile(_ url: URL) {
        let fm = FileManager.default
        try? fm.removeItem(at: url)
        let folder = url.deletingLastPathComponent().standardizedFileURL
        if folder.path != fm.temporaryDirectory.standardizedFileURL.path,
           folder.path.hasPrefix(fm.temporaryDirectory.standardizedFileURL.path),
           (try? fm.contentsOfDirectory(atPath: folder.path))?.isEmpty == true {
            try? fm.removeItem(at: folder)
        }
    }
    @Published var isConverting: Bool = false
    @Published var errorMessage: String?
    
    
    // ProDOS Optionen
    enum DiskFormat: String, CaseIterable, Identifiable {
        case po = "po", hdv = "hdv", twoMG = "2mg"
        var id: String { self.rawValue }
    }
    
    enum DiskSize: String, CaseIterable, Identifiable {
            case kb140 = "140 KB (5.25\")"
            case kb800 = "800 KB (3.5\")"
            case mb32 = "32 MB (Hard Disk)"

            var id: String { self.rawValue }

            /// Number of 512-byte blocks for this disk size
            var totalBlocks: Int {
                switch self {
                case .kb140: return 280    // 140KB = 280 blocks
                case .kb800: return 1600   // 800KB = 1600 blocks
                case .mb32: return 65535   // 32MB max ProDOS volume
                }
            }
        }
    
    private var previewTask: Task<Void, Never>?
    private(set) var conversionGeneration: Int = 0

    /// The picture `currentResult` was converted from. While a newer conversion is still
    /// running it can differ from the selected picture.
    var currentResultImageId: UUID?
    /// The conversion that produced `currentResult`. When it is older than
    /// `conversionGeneration`, a newer conversion (other picture, system or setting) is pending.
    var currentResultGeneration: Int?

    /// Stops any running conversion from showing its result, e.g. after its picture was removed.
    func cancelConversion() {
        previewTask?.cancel()
        conversionGeneration += 1
        isConverting = false
    }

    /// The current result when it belongs to the selected picture; otherwise shows a note
    /// and returns nil, so Save never writes one picture under another's name.
    private func resultForSaving() -> ConversionResult? {
        guard let result = currentResult else { return nil }
        guard currentResultImageId == selectedImageId, currentResultGeneration == conversionGeneration else {
            errorMessage = "The preview isn't up to date yet. Try again when the conversion has finished."
            return nil
        }
        return result
    }

    var convertedImage: NSImage? { currentResult?.previewImage }
    var currentOriginalImage: NSImage? {
        selectedImage?.imageToConvert
    }
    var selectedImage: InputImage? {
        guard let id = selectedImageId else { return nil }
        return inputImages.first { $0.id == id }
    }

    /// The settings the selected picture converts with: its locked ones, or the machine's.
    var effectiveSettings: [ConversionOption] {
        if let image = selectedImage, let locked = image.lockedSettings, image.lockedMachineIndex == selectedMachineIndex {
            return locked
        }
        return currentMachine.options
    }

    /// Changes one setting of the selected picture: its locked settings when it has them for
    /// this machine, otherwise the machine's own. The controls show `effectiveSettings`.
    func setOption(at index: Int, to value: String) {
        if let id = selectedImageId, let i = inputImages.firstIndex(where: { $0.id == id }),
           inputImages[i].lockedMachineIndex == selectedMachineIndex,
           var locked = inputImages[i].lockedSettings, index < locked.count {
            locked[index].selectedValue = value
            inputImages[i].lockedSettings = locked
        } else if index < currentMachine.options.count {
            currentMachine.options[index].selectedValue = value
        }
    }

    /// Whether the preview can be dragged to choose which part of the picture shows.
    var canMovePicture: Bool {
        ImageFraming(effectiveSettings).fit != .stretch && currentResult?.framedScale != nil
    }

    /// Moves the selected picture after dragging the preview by `fraction` of its displayed size.
    /// Returns whether it moved (and is being converted again).
    @discardableResult
    func movePicture(byDrag fraction: CGSize) -> Bool {
        guard let scale = currentResult?.framedScale, let id = selectedImageId,
              let index = inputImages.firstIndex(where: { $0.id == id }) else { return false }
        let moved = ImageFraming.offset(inputImages[index].fitOffset, afterDrag: fraction, scale: scale)
        guard moved != inputImages[index].fitOffset else { return false }
        inputImages[index].fitOffset = moved
        convertImmediately()
        return true
    }

    /// Centers the selected picture again.
    func centerPicture() {
        guard let id = selectedImageId, let index = inputImages.firstIndex(where: { $0.id == id }),
              inputImages[index].fitOffset != .zero else { return }
        inputImages[index].fitOffset = .zero
        convertImmediately()
    }

    /// Mirrors the selected picture and converts it again.
    func toggleFlip(horizontal: Bool) {
        guard let id = selectedImageId, let index = inputImages.firstIndex(where: { $0.id == id }) else { return }
        inputImages[index].toggleFlip(horizontal: horizontal)
        convertImmediately()
    }
    var currentMachine: RetroMachine {
        get { machines[selectedMachineIndex] }
        set { machines[selectedMachineIndex] = newValue }
    }

    var allImagesSelected: Bool {
        !inputImages.isEmpty && selectedImageIds.count == inputImages.count
    }

    var someImagesSelected: Bool {
        !selectedImageIds.isEmpty && selectedImageIds.count < inputImages.count
    }

    // Batch export state
    @Published var isBatchExporting: Bool = false
    @Published var batchExportProgress: Double = 0
    @Published var batchExportTotal: Int = 0
    @Published var batchExportCurrent: Int = 0
    var lastClickedIndex: Int? = nil

    // Disk creation progress state
    @Published var isDiskCreating: Bool = false
    @Published var diskCreationProgress: Double = 0
    @Published var diskCreationTotal: Int = 0
    @Published var diskCreationCurrent: Int = 0
    @Published var diskCreationStatus: String = ""

    func toggleSelectAll() {
        if allImagesSelected {
            selectedImageIds.removeAll()
        } else {
            selectedImageIds = Set(inputImages.map { $0.id })
        }
    }

    func toggleImageSelection(_ id: UUID) {
        if selectedImageIds.contains(id) {
            selectedImageIds.remove(id)
        } else {
            selectedImageIds.insert(id)
        }
        // Update last clicked index
        if let idx = inputImages.firstIndex(where: { $0.id == id }) {
            lastClickedIndex = idx
        }
    }

    func selectRange(to id: UUID) {
        guard let toIndex = inputImages.firstIndex(where: { $0.id == id }) else { return }
        // The last click may point past the end after pictures were removed
        let fromIndex = min(lastClickedIndex ?? 0, inputImages.count - 1)
        let range = min(fromIndex, toIndex)...max(fromIndex, toIndex)
        for i in range {
            selectedImageIds.insert(inputImages[i].id)
        }
        lastClickedIndex = toIndex
    }

    func removeSelectedImages() {
        guard !selectedImageIds.isEmpty else { return }
        inputImages.removeAll { selectedImageIds.contains($0.id) }
        selectedImageIds.removeAll()
        lastClickedIndex = nil
        cancelConversion()
        if !inputImages.isEmpty {
            selectedImageId = inputImages.first?.id
            convertImmediately()
        } else {
            selectedImageId = nil
            currentResult = nil
        }
    }

    // MARK: - Per-Image Settings Lock/Unlock

    /// Lock the current settings for the selected image
    func lockCurrentSettings() {
        guard let selectedId = selectedImageId,
              let index = inputImages.firstIndex(where: { $0.id == selectedId }) else { return }

        // Copy current machine settings to the image
        var updatedImage = inputImages[index]
        updatedImage.lockedSettings = currentMachine.options
        updatedImage.lockedMachineIndex = selectedMachineIndex
        inputImages[index] = updatedImage
    }

    /// Unlock (remove) per-image settings for the selected image
    func unlockSettings() {
        guard let selectedId = selectedImageId,
              let index = inputImages.firstIndex(where: { $0.id == selectedId }) else { return }

        var updatedImage = inputImages[index]
        updatedImage.lockedSettings = nil
        updatedImage.lockedMachineIndex = nil
        inputImages[index] = updatedImage
        // The picture now converts with the machine's settings again
        convertImmediately()
    }

    /// Check if the selected image has locked settings
    var selectedImageIsLocked: Bool {
        guard let selectedId = selectedImageId,
              let image = inputImages.first(where: { $0.id == selectedId }) else { return false }
        return image.isLocked
    }

    /// Check if the selected image's locked settings match the current machine
    var selectedImageLockedForCurrentMachine: Bool {
        guard let selectedId = selectedImageId,
              let image = inputImages.first(where: { $0.id == selectedId }) else { return false }
        return image.lockedMachineIndex == selectedMachineIndex
    }

    /// Clear all locked settings from all images (called when changing system)
    func clearAllLocks() {
        for index in inputImages.indices {
            var updatedImage = inputImages[index]
            updatedImage.lockedSettings = nil
            updatedImage.lockedMachineIndex = nil
            inputImages[index] = updatedImage
        }
    }

    func batchExport() {
        runBatchSave(message: "Select a folder to save \(selectedImageIds.count) converted images",
                     failure: "Failed to export %d file(s)") { result, item, folder, used in
            try Self.copyNativeFile(of: result, name: item.name, to: folder, used: &used)
        }
    }

    func batchSaveImages(as type: ImageExportType) {
        runBatchSave(message: "Save \(selectedImageIds.count) images as \(type.rawValue.uppercased())",
                     failure: "Failed to save %d image(s)") { result, item, folder, used in
            // Never over an existing file
            let destURL = Self.uniqueDestination(in: folder, name: item.name,
                                                 ext: type.rawValue.lowercased(), used: &used)
            try Self.encode(result.previewImage, as: type).write(to: destURL, options: .withoutOverwriting)
        }
    }

    func batchSaveNativeFiles() {
        runBatchSave(message: "Save \(selectedImageIds.count) images in native format",
                     failure: "Failed to export %d native file(s)") { result, item, folder, used in
            try Self.copyNativeFile(of: result, name: item.name, to: folder, used: &used)
        }
    }

    /// The shared flow of the batch saves: pick a folder, convert each selected picture with
    /// the settings as they are now, and `save` it. Saving runs off the main thread, and each
    /// picture's temp files are deleted once it is saved.
    private func runBatchSave(message: String, failure: String,
                              save: @escaping @Sendable (ConversionResult, InputImage, URL, inout Set<String>) throws -> Void) {
        guard !selectedImageIds.isEmpty else { return }

        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = false
        panel.canCreateDirectories = true
        panel.prompt = "Choose Export Folder"
        panel.message = message

        guard panel.runModal() == .OK, let folderURL = panel.url else { return }

        let imagesToExport = inputImages.filter { selectedImageIds.contains($0.id) }
        let job = makeExportJob(items: imagesToExport)
        batchExportTotal = imagesToExport.count
        batchExportCurrent = 0
        batchExportProgress = 0
        isBatchExporting = true

        Task {
            var failedFiles: [String] = []
            var usedNames = Set<String>()

            for (index, imageItem) in imagesToExport.enumerated() {
                do {
                    let result = try await self.exportResult(for: imageItem, job: job)
                    defer { self.discardExportFiles(result.fileAssets, job: job) }
                    let names = usedNames
                    usedNames = try await Self.offMain {
                        var updated = names
                        try save(result, imageItem, folderURL, &updated)
                        return updated
                    }
                } catch {
                    Log.error("Error exporting \(imageItem.name): \(error)")
                    failedFiles.append(imageItem.name)
                }
                batchExportCurrent = index + 1
                batchExportProgress = Double(index + 1) / Double(batchExportTotal)
            }

            isBatchExporting = false
            if !failedFiles.isEmpty {
                let preview = failedFiles.prefix(3).joined(separator: ", ")
                let more = failedFiles.count > 3 ? " and \(failedFiles.count - 3) more" : ""
                self.errorMessage = String(format: failure, failedFiles.count) + ": \(preview)\(more)"
            }
        }
    }

    /// Copies a result's native file into `folder` under a name no other file there uses.
    nonisolated static func copyNativeFile(of result: ConversionResult, name: String, to folder: URL,
                                           used: inout Set<String>) throws {
        guard let sourceURL = result.fileAssets.first else { return }
        let destURL = uniqueDestination(in: folder, name: name, ext: sourceURL.pathExtension, used: &used)
        try FileManager.default.copyItem(at: sourceURL, to: destURL)
    }

    /// The picture as a PNG, JPEG (90 %), GIF or TIFF file.
    nonisolated static func encode(_ image: NSImage, as type: ImageExportType) throws -> Data {
        var props: [NSBitmapImageRep.PropertyKey: Any] = [:]
        let fileType: NSBitmapImageRep.FileType
        switch type {
        case .png: fileType = .png
        case .jpg: fileType = .jpeg; props[.compressionFactor] = 0.9
        case .gif: fileType = .gif
        case .tiff: fileType = .tiff
        }
        guard let tiffData = image.tiffRepresentation,
              let bitmap = NSBitmapImageRep(data: tiffData),
              let fileData = bitmap.representation(using: fileType, properties: props) else {
            throw CocoaError(.fileWriteUnknown)
        }
        return fileData
    }

    /// Runs `work` on a background queue and returns its result.
    nonisolated static func offMain<T>(_ work: @escaping @Sendable () throws -> T) async throws -> T {
        try await withCheckedThrowingContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async {
                continuation.resume(with: Result { try work() })
            }
        }
    }

    /// Deletes the temp files a batch export or disk made for a picture once they are
    /// saved, except the palette-edited result's (exports reuse it) and the files the
    /// preview shows.
    func discardExportFiles(_ urls: [URL], job: ExportJob) {
        let keep = Set((job.editedResult?.result.fileAssets ?? []) + (currentResult?.fileAssets ?? []))
        let temp = FileManager.default.temporaryDirectory.standardizedFileURL.path
        for url in urls where !keep.contains(url) && url.standardizedFileURL.path.hasPrefix(temp) {
            Self.removeTempFile(url)
        }
    }

    /// A file in `folder` named after the picture that no existing file and no earlier file of
    /// this batch uses: "photo.png", then "photo 2.png", "photo 3.png" … Batch saves never
    /// overwrite, so saving into the folder the pictures came from can't replace them.
    nonisolated static func uniqueDestination(in folder: URL, name: String, ext: String,
                                              used: inout Set<String>) -> URL {
        var base = (name as NSString).deletingPathExtension
        if base.isEmpty || base.hasPrefix(".") { base = "Picture" + base }
        var n = 1
        while true {
            let fileName = n == 1 ? "\(base).\(ext)" : "\(base) \(n).\(ext)"
            let url = folder.appendingPathComponent(fileName)
            if !used.contains(fileName.lowercased()) && !FileManager.default.fileExists(atPath: url.path) {
                used.insert(fileName.lowercased())
                return url
            }
            n += 1
        }
    }

    // MARK: - File Loading
    
    func selectImagesFromFinder() {
        let panel = NSOpenPanel(); panel.allowedContentTypes = [.image]; panel.allowsMultipleSelection = true
        if panel.runModal() == .OK {
            startLoading()
            for url in panel.urls { loadImage(from: url) }
        }
    }

    /// Names of the files of the last open or drop that couldn't be read as pictures.
    private var loadFailures: [String] = []
    /// The message `reportLoadFailure` last showed.
    private var loadFailureMessage: String?

    /// A new open or drop: forget the last one's failures and take its message away.
    private func startLoading() {
        loadFailures = []
        if errorMessage != nil && errorMessage == loadFailureMessage { errorMessage = nil }
        loadFailureMessage = nil
    }

    /// Says which files couldn't be opened, so a failed open or drop isn't silent.
    func reportLoadFailure(_ name: String) {
        loadFailures.append(name)
        let shown = loadFailures.prefix(3).joined(separator: ", ")
        let more = loadFailures.count > 3 ? " and \(loadFailures.count - 3) more" : ""
        errorMessage = loadFailures.count == 1
            ? "\(shown) couldn't be opened. It isn't a picture macOS can read."
            : "\(loadFailures.count) files couldn't be opened (\(shown)\(more)). They aren't pictures macOS can read."
        loadFailureMessage = errorMessage
    }

    /// Takes files dragged from Finder and pictures dragged from other apps, such as Photos,
    /// which offer the picture itself (or a file made for the drop) instead of a file URL.
    func handleDrop(providers: [NSItemProvider]) -> Bool {
        startLoading()
        var found = false
        for provider in providers {
            if provider.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier) {
                provider.loadItem(forTypeIdentifier: UTType.fileURL.identifier, options: nil) { (data, _) in
                    var url: URL?
                    if let urlData = data as? Data { url = URL(dataRepresentation: urlData, relativeTo: nil) }
                    else { url = data as? URL }
                    DispatchQueue.main.async {
                        if let url { self.loadImage(from: url) } else { self.reportLoadFailure("A dropped file") }
                    }
                }
                found = true
            } else if provider.hasItemConformingToTypeIdentifier(UTType.image.identifier) {
                let name = provider.suggestedName ?? "Dropped Image"
                // Asked again from the callback; NSItemProvider is safe to use from any thread
                nonisolated(unsafe) let fallback = provider
                // The file only exists during the callback, so it is read there
                provider.loadFileRepresentation(forTypeIdentifier: UTType.image.identifier) { url, _ in
                    let data = url.flatMap { try? Data(contentsOf: $0) }
                    if let data, let img = NSImage(data: data), Self.isUsable(img) {
                        DispatchQueue.main.async { self.addImage(img, name: name, details: "DROP", format: "Dropped") }
                        return
                    }
                    // Some apps only hand over the picture as an object
                    fallback.loadObject(ofClass: NSImage.self) { object, _ in
                        DispatchQueue.main.async {
                            if let img = object as? NSImage, Self.isUsable(img) {
                                self.addImage(img, name: name, details: "DROP", format: "Dropped")
                            } else {
                                self.reportLoadFailure(name)
                            }
                        }
                    }
                }
                found = true
            } else if provider.canLoadObject(ofClass: NSImage.self) {
                provider.loadObject(ofClass: NSImage.self) { image, _ in
                    DispatchQueue.main.async {
                        if let img = image as? NSImage, Self.isUsable(img) {
                            self.addImage(img, name: "Pasted Image", details: "PASTE", format: "Clipboard")
                        } else {
                            self.reportLoadFailure("The dropped picture")
                        }
                    }
                }
                found = true
            }
        }
        return found
    }

    /// A picture with pixels in it (NSImage can open a damaged file and give an empty image).
    nonisolated static func isUsable(_ image: NSImage) -> Bool {
        !image.representations.isEmpty && image.isValid && image.size.width >= 1 && image.size.height >= 1
    }

    /// Adds a picture that has no file of its own (pasted or dragged from another app).
    private func addImage(_ img: NSImage, name: String, details: String, format: String) {
        var bitsPerPixel: Int? = nil
        var colorSpace: String? = nil
        var hasAlpha = false
        if let rep = img.representations.first as? NSBitmapImageRep {
            bitsPerPixel = rep.bitsPerPixel
            hasAlpha = rep.hasAlpha
            switch rep.colorSpaceName {
            case .calibratedRGB, .deviceRGB: colorSpace = "RGB"
            case .calibratedWhite, .deviceWhite: colorSpace = "Grayscale"
            case .deviceCMYK: colorSpace = "CMYK"
            default: colorSpace = "sRGB"
            }
        }
        let newItem = InputImage(
            name: name,
            image: img,
            details: "\(details) • \(Int(img.size.width))x\(Int(img.size.height))",
            fileURL: nil,
            fileSize: nil,
            format: format,
            bitsPerPixel: bitsPerPixel,
            colorSpace: colorSpace,
            dpi: 72,
            hasAlpha: hasAlpha
        )
        inputImages.append(newItem)
        if selectedImageId == nil { selectedImageId = newItem.id; convertImmediately(keepingLoadError: true) }
    }
    
    /// Opens a file from File ▸ Open Recent.
    func openRecent(_ entry: RecentFiles.Entry) {
        startLoading()
        if !RecentFiles.shared.open(entry, { loadImage(from: $0) }) {
            errorMessage = "\(entry.name) could not be found. It may have been moved or deleted."
        }
    }

    private func loadImage(from url: URL) {
        guard let img = NSImage(contentsOf: url), Self.isUsable(img) else {
            reportLoadFailure(url.lastPathComponent)
            return
        }
        do {
            RecentFiles.shared.add(url)
            let name = url.lastPathComponent
            let ext = url.pathExtension.uppercased()
            let info = "\(ext.isEmpty ? "?" : ext) • \(Int(img.size.width))x\(Int(img.size.height))"

            // Extract file size
            var fileSize: Int64? = nil
            if let attrs = try? FileManager.default.attributesOfItem(atPath: url.path),
               let size = attrs[.size] as? Int64 {
                fileSize = size
            }

            // Extract image metadata from bitmap representation
            var bitsPerPixel: Int? = nil
            var colorSpace: String? = nil
            var dpi: Int? = nil
            var hasAlpha = false

            if let rep = img.representations.first as? NSBitmapImageRep {
                bitsPerPixel = rep.bitsPerPixel
                hasAlpha = rep.hasAlpha

                // Get color space name
                let csName = rep.colorSpaceName
                switch csName {
                case .calibratedRGB, .deviceRGB:
                    colorSpace = "RGB"
                case .calibratedWhite, .deviceWhite:
                    colorSpace = "Grayscale"
                case .deviceCMYK:
                    colorSpace = "CMYK"
                default:
                    colorSpace = "sRGB"
                }

                // Calculate DPI from pixels per unit
                let pixelsWide = rep.pixelsWide
                let pointsWide = rep.size.width
                if pointsWide > 0 {
                    dpi = Int(Double(pixelsWide) / pointsWide * 72.0)
                }
            }

            let newItem = InputImage(
                name: name,
                image: img,
                details: info,
                fileURL: url,
                fileSize: fileSize,
                format: ext.isEmpty ? "Unknown" : ext,
                bitsPerPixel: bitsPerPixel,
                colorSpace: colorSpace,
                dpi: dpi,
                hasAlpha: hasAlpha
            )
            self.inputImages.append(newItem)
            if selectedImageId == nil {
                selectedImageId = newItem.id
                convertImmediately(keepingLoadError: true)
            }
        }
    }
    
    func removeSelectedImage() {
        guard let id = selectedImageId else { return }
        if let idx = inputImages.firstIndex(where: { $0.id == id }) {
            inputImages.remove(at: idx)
            selectedImageIds.remove(id)
            lastClickedIndex = nil
            cancelConversion()
            if !inputImages.isEmpty {
                selectedImageId = inputImages[min(idx, inputImages.count-1)].id
                convertImmediately()
            } else {
                selectedImageId = nil
                currentResult = nil
            }
        }
    }
    
    // MARK: - Background Conversion

    /// Runs a conversion off the main thread so the UI stays responsive.
    /// The settings are a snapshot taken on the main thread, because the UI
    /// edits the machine's own `options` while a conversion may be running.
    @concurrent
    nonisolated static func convertInBackground(_ machine: RetroMachine, image: NSImage,
                                                settings: [ConversionOption]) async throws -> ConversionResult {
        let report = FramingReport()
        var result = try await FramingReport.$current.withValue(report) {
            try await machine.convert(sourceImage: image, withSettings: settings)
        }
        result.framedScale = report.scale
        return result
    }

    /// Converts with the image's locked settings, or a snapshot of the machine's current ones,
    /// placing the picture at `fitOffset` (see `ImageFraming.offset`).
    func convert(_ image: NSImage, with machine: RetroMachine, settings: [ConversionOption]?,
                 fitOffset: CGPoint = .zero) async throws -> ConversionResult {
        let snapshot = ImageFraming.settings(settings ?? machine.options, offset: fitOffset)
        return try await Self.convertInBackground(machine, image: image, settings: snapshot)
    }

    /// The image and machine the current result's palettes were edited for (see `editedPalettes`).
    var paletteEditsImageId: UUID?
    var paletteEditsMachineIndex: Int?

    /// Everything a batch export or Create Disk converts with, captured when it starts, so
    /// changing the system or a slider halfway through doesn't change the rest of the batch.
    struct ExportJob {
        let items: [InputImage]
        let machineIndex: Int
        let machine: RetroMachine
        let settings: [ConversionOption]
        /// The result whose palettes were edited, and the picture it belongs to.
        let editedResult: (imageId: UUID, result: ConversionResult)?
    }

    func makeExportJob(items: [InputImage], machineIndex: Int? = nil) -> ExportJob {
        let index = machineIndex ?? selectedMachineIndex
        var edited: (UUID, ConversionResult)?
        if let current = currentResult, current.editedPalettes, let id = paletteEditsImageId,
           paletteEditsMachineIndex == index {
            edited = (id, current)
        }
        return ExportJob(items: items, machineIndex: index, machine: machines[index],
                         settings: machines[index].options, editedResult: edited)
    }

    /// The result to save for an image in a batch: the edited result when its palettes were
    /// edited for this image, otherwise a fresh conversion with the image's locked settings
    /// (when locked for this machine) or the job's settings.
    func exportResult(for item: InputImage, job: ExportJob) async throws -> ConversionResult {
        if let edited = job.editedResult, edited.imageId == item.id {
            return edited.result
        }
        let settings = item.lockedMachineIndex == job.machineIndex ? (item.lockedSettings ?? job.settings) : job.settings
        return try await convert(item.imageToConvert, with: job.machine, settings: settings, fitOffset: item.fitOffset)
    }

    /// `exportResult(for:job:)` for the current machine, with `settings` overriding the job's.
    func exportResult(for item: InputImage, settings: [ConversionOption]?) async throws -> ConversionResult {
        let job = makeExportJob(items: [item])
        if let settings, job.editedResult?.imageId != item.id {
            return try await convert(item.imageToConvert, with: job.machine, settings: settings, fitOffset: item.fitOffset)
        }
        return try await exportResult(for: item, job: job)
    }

    // MARK: - Conversion
    
    func triggerLivePreview() {
        guard selectedImage != nil else { return }  // no flip needed just to check
        previewTask?.cancel()
        conversionGeneration += 1
        let expectedGeneration = conversionGeneration
        previewTask = Task {
            try? await Task.sleep(nanoseconds: 300 * 1_000_000)
            if Task.isCancelled || expectedGeneration != conversionGeneration { return }
            await performConversion(generation: expectedGeneration)
        }
    }

    /// `keepingLoadError`: the conversion of a picture just opened leaves the message about
    /// files of the same open or drop that couldn't be read.
    func convertImmediately(keepingLoadError: Bool = false) {
        previewTask?.cancel()
        conversionGeneration += 1
        let expectedGeneration = conversionGeneration
        // Tracked like live previews, so a newer conversion cancels this one
        previewTask = Task { await performConversion(generation: expectedGeneration, keepingLoadError: keepingLoadError) }
    }
    
    private func performConversion(generation: Int? = nil, keepingLoadError: Bool = false) async {
        guard let input = currentOriginalImage else { return }
        let gen = generation ?? conversionGeneration

        // Validate image dimensions before attempting conversion
        let w = Int(input.size.width)
        let h = Int(input.size.height)
        guard w > 0 && h > 0 else {
            self.errorMessage = "Cannot convert: invalid image dimensions (\(w)×\(h))."
            self.isConverting = false
            return
        }

        isConverting = true
        if !(keepingLoadError && errorMessage != nil && errorMessage == loadFailureMessage) {
            errorMessage = nil
        }
        let machine = currentMachine
        let imageId = selectedImageId

        // Use locked settings if the selected image has them for the current machine
        let settingsToUse: [ConversionOption]?
        if let selectedId = selectedImageId,
           let image = inputImages.first(where: { $0.id == selectedId }),
           image.lockedSettings != nil && image.lockedMachineIndex == selectedMachineIndex {
            settingsToUse = image.lockedSettings
        } else {
            settingsToUse = nil
        }

        do {
            let result = try await convert(input, with: machine, settings: settingsToUse,
                                           fitOffset: selectedImage?.fitOffset ?? .zero)
            if !Task.isCancelled && gen == conversionGeneration {
                self.currentResult = result
                self.currentResultImageId = imageId
                self.currentResultGeneration = gen
            } else {
                discardTempAssets(of: result)  // replaced before it was shown
            }
        } catch {
            if !Task.isCancelled && gen == conversionGeneration {
                self.errorMessage = "\(error.localizedDescription)"
            }
        }
        if !Task.isCancelled && gen == conversionGeneration {
            self.isConverting = false
        }
    }
    
    // MARK: - Export Logic
    
    nonisolated enum ImageExportType: String, Sendable {
        case png = "PNG", jpg = "JPG", gif = "GIF", tiff = "TIFF"
    }
    
    func saveImage(as type: ImageExportType) {
        guard let result = resultForSaving() else { return }
        
        let panel = NSSavePanel()
        switch type {
        case .png:  panel.allowedContentTypes = [.png]
        case .jpg:  panel.allowedContentTypes = [.jpeg]
        case .gif:  panel.allowedContentTypes = [.gif]
        case .tiff: panel.allowedContentTypes = [.tiff]
        }
        
        let baseName = getBaseName()
        panel.nameFieldStringValue = "\(baseName).\(type.rawValue.lowercased())"
        panel.canCreateDirectories = true
        panel.title = "Save Image as \(type.rawValue)"
        
        panel.begin { response in
            if response == .OK, let targetUrl = panel.url {
                DispatchQueue.global(qos: .userInitiated).async {
                    var props: [NSBitmapImageRep.PropertyKey : Any] = [:]
                    var fileType: NSBitmapImageRep.FileType = .png
                    
                    switch type {
                    case .png: fileType = .png
                    case .jpg: fileType = .jpeg; props[.compressionFactor] = 0.9
                    case .gif: fileType = .gif
                    case .tiff: fileType = .tiff
                    }
                    
                    do {
                        guard let tiffData = result.previewImage.tiffRepresentation,
                              let bitmap = NSBitmapImageRep(data: tiffData),
                              let fileData = bitmap.representation(using: fileType, properties: props) else {
                            DispatchQueue.main.async { self.errorMessage = "Failed to encode image data." }
                            return
                        }
                        try fileData.write(to: targetUrl)
                    } catch {
                        DispatchQueue.main.async { self.errorMessage = "Failed to save image: \(error.localizedDescription)" }
                    }
                }
            }
        }
    }
    // MARK: - Native File Export
        
        func saveNativeFile() {
            guard let result = resultForSaving(), let sourceUrl = result.fileAssets.first else { return }
            
            let originalExt = sourceUrl.pathExtension.lowercased()
            let fileTypeLabel = originalExt.uppercased()
            
            let panel = NSSavePanel()
            panel.allowedContentTypes = [UTType(filenameExtension: originalExt) ?? .data]
            panel.canCreateDirectories = true
            panel.title = "Save Native \(fileTypeLabel) File"
            
            // Basisnamen ermitteln
            let baseName = getBaseName()
            panel.nameFieldStringValue = "\(baseName).\(originalExt)"

            // Keep the file while the panel is open, even if a newer preview replaces it
            assetsBeingSaved.insert(sourceUrl)
            panel.begin { response in
                defer {
                    self.assetsBeingSaved.remove(sourceUrl)
                    if self.discardWhenSaved.remove(sourceUrl) != nil {
                        Self.removeTempFile(sourceUrl)
                    }
                }
                if response == .OK, let targetUrl = panel.url {
                    do {
                        let fm = FileManager.default
                        if fm.fileExists(atPath: targetUrl.path) {
                            // Copy to a temp file first, then swap it in, so the
                            // existing file is only replaced if the copy succeeded.
                            // Stage on the same volume as the target when possible.
                            let stagingDir = (try? fm.url(for: .itemReplacementDirectory, in: .userDomainMask,
                                                          appropriateFor: targetUrl, create: true)) ?? fm.temporaryDirectory
                            let tempUrl = stagingDir.appendingPathComponent(UUID().uuidString + "." + originalExt)
                            try fm.copyItem(at: sourceUrl, to: tempUrl)
                            _ = try fm.replaceItemAt(targetUrl, withItemAt: tempUrl)
                        } else {
                            try fm.copyItem(at: sourceUrl, to: targetUrl)
                        }
                    } catch {
                        DispatchQueue.main.async {
                            self.errorMessage = "Export failed: \(error.localizedDescription)"
                        }
                    }
                }
            }
        }
    /// Converts the job's images for the Apple II or IIgs and adds them to a new ProDOS disk.
    func createProDOSDisk(size: DiskSize, format: DiskFormat, volumeName: String, machineIndex: Int? = nil) {
        let imagesToConvert = getImagesToConvert()
        guard !imagesToConvert.isEmpty else {
            self.errorMessage = "No images to add to disk."
            return
        }
        let job = makeExportJob(items: imagesToConvert, machineIndex: machineIndex)

        let panel = NSSavePanel()
        panel.allowedContentTypes = [UTType(filenameExtension: format.rawValue) ?? .data]
        panel.nameFieldStringValue = "IMAGES.\(format.rawValue)"
        panel.title = "Create ProDOS Disk Image"

        panel.begin { response in
            guard response == .OK, let targetUrl = panel.url else { return }
            Task {
                self.isDiskCreating = true
                self.diskCreationStatus = "Preparing..."
                self.errorMessage = nil

                // Clean volume name
                var safeVolume = volumeName.uppercased().replacingOccurrences(of: "[^A-Z0-9]", with: "", options: .regularExpression)
                if safeVolume.isEmpty { safeVolume = "BITPAST" }
                if let first = safeVolume.first, !first.isLetter { safeVolume = "V" + safeVolume }
                safeVolume = String(safeVolume.prefix(15))

                try? FileManager.default.removeItem(at: targetUrl)

                // Create the empty disk image
                let created: (Bool, String) = await withCheckedContinuation { continuation in
                    ProDOSWriter.shared.createDiskImage(at: targetUrl, volumeName: safeVolume, totalBlocks: size.totalBlocks) {
                        continuation.resume(returning: ($0, $1))
                    }
                }
                guard created.0, FileManager.default.fileExists(atPath: targetUrl.path) else {
                    self.finishDiskCreation(error: "Disk creation failed: \(created.1)")
                    return
                }

                self.diskCreationTotal = imagesToConvert.count
                self.diskCreationCurrent = 0
                self.diskCreationProgress = 0

                var added = 0
                var skipped: [(name: String, reason: String)] = []
                var fileIndex = 0

                for (imageIndex, imageItem) in imagesToConvert.enumerated() {
                    self.diskCreationCurrent = imageIndex + 1
                    self.diskCreationProgress = Double(imageIndex + 1) / Double(imagesToConvert.count)
                    self.diskCreationStatus = "Converting \(imageItem.name)..."

                    let result: ConversionResult
                    do {
                        result = try await self.exportResult(for: imageItem, job: job)
                    } catch {
                        skipped.append((imageItem.name, "conversion failed"))
                        continue
                    }
                    defer { self.discardExportFiles(result.fileAssets, job: job) }

                    for assetUrl in result.fileAssets {
                        // Target filename from the original image name, numbered when there are several
                        let rawName = (imageItem.name as NSString).deletingPathExtension.uppercased()
                        var finalBaseName = rawName.replacingOccurrences(of: "[^A-Z0-9]", with: "", options: .regularExpression)
                        if finalBaseName.isEmpty { finalBaseName = "IMG" }
                        if let first = finalBaseName.first, !first.isLetter { finalBaseName = "F" + finalBaseName }
                        if imagesToConvert.count > 1 || result.fileAssets.count > 1 {
                            finalBaseName = String(finalBaseName.prefix(8)) + "\(fileIndex)"
                        }
                        finalBaseName = String(finalBaseName.prefix(11))

                        // File type and aux type from the extension
                        let fileExt = assetUrl.pathExtension.uppercased()
                        var fileType: UInt8 = 0x06  // BIN
                        var auxType: UInt16 = 0x2000
                        var proDOSExt = "BIN"
                        if fileExt == "SHR" || fileExt == "A2GS" {
                            fileType = 0xC1; auxType = 0x0000; proDOSExt = "PIC"  // SHR 320 mode
                        } else if fileExt == "3200" {
                            fileType = 0xC1; auxType = 0x0002; proDOSExt = "PIC"  // Brooks 3200 colours
                        }
                        let finalProDOSName = "\(finalBaseName).\(proDOSExt)"
                        fileIndex += 1

                        guard let fileData = try? Data(contentsOf: assetUrl) else {
                            skipped.append((imageItem.name, "file could not be read"))
                            continue
                        }

                        let outcome: (Bool, String) = await withCheckedContinuation { continuation in
                            ProDOSWriter.shared.addFile(diskImagePath: targetUrl, fileName: finalProDOSName, fileData: fileData,
                                                        fileType: fileType, auxType: auxType) {
                                continuation.resume(returning: ($0, $1))
                            }
                        }
                        if outcome.0 {
                            added += 1
                        } else {
                            Log.error("Failed to add \(finalProDOSName): \(outcome.1)")
                            skipped.append((imageItem.name, outcome.1.hasPrefix("No free directory") ? "directory full" : "disk full"))
                        }
                    }
                }

                if format == .twoMG {
                    // The same disk with the 2IMG header in front
                    do {
                        // Off the main thread: a hard-disk image is 32 MB
                        try await Task.detached(priority: .userInitiated) {
                            let image = try Data(contentsOf: targetUrl)
                            try ProDOSWriter.twoIMG(image).write(to: targetUrl, options: .atomic)
                        }.value
                    } catch {
                        self.finishDiskCreation(error: "The .2mg header could not be written: \(error.localizedDescription)")
                        return
                    }
                }

                if skipped.isEmpty {
                    self.finishDiskCreation(status: "Complete! \(added) file\(added == 1 ? "" : "s") added.")
                } else {
                    let reasons = Array(Set(skipped.map(\.reason))).sorted().joined(separator: ", ")
                    self.finishDiskCreation(error: "Only \(added) of \(added + skipped.count) files were added (\(reasons)). Put the rest on another disk.")
                }
            }
        }
    }

    /// Ends Create Disk: shows `status` in the progress window for a moment, or puts `error`
    /// in the error bar, where it stays.
    private func finishDiskCreation(status: String? = nil, error: String? = nil) {
        if let error {
            errorMessage = error
            isDiskCreating = false
            return
        }
        diskCreationProgress = 1.0
        diskCreationStatus = status ?? "Complete!"
        Task {
            try? await Task.sleep(nanoseconds: 1_200_000_000)
            self.isDiskCreating = false
        }
    }

    // MARK: - Batch Conversion Helper

    /// Returns images to convert: selected ones, or all if none selected
    private func getImagesToConvert() -> [InputImage] {
        if !selectedImageIds.isEmpty {
            return inputImages.filter { selectedImageIds.contains($0.id) }
        } else {
            return inputImages
        }
    }

    /// Converts the job's images and returns the files with their original image names,
    /// plus the names of pictures that failed to convert.
    private func batchConvertAndCollectFiles(job: ExportJob) async -> (files: [(url: URL, name: String)], failed: [String]) {
        let imagesToConvert = job.items
        var allFiles: [(url: URL, name: String)] = []
        var failed: [String] = []

        diskCreationTotal = imagesToConvert.count
        diskCreationCurrent = 0
        diskCreationProgress = 0

        for (index, imageItem) in imagesToConvert.enumerated() {
            diskCreationCurrent = index + 1
            diskCreationProgress = Double(index + 1) / Double(imagesToConvert.count)
            diskCreationStatus = "Converting \(imageItem.name)..."

            do {
                let result = try await self.exportResult(for: imageItem, job: job)
                let baseName = (imageItem.name as NSString).deletingPathExtension
                for (assetIndex, assetUrl) in result.fileAssets.enumerated() {
                    // If multiple assets per image, append index
                    let fileName = result.fileAssets.count > 1 ? "\(baseName)\(assetIndex)" : baseName
                    allFiles.append((url: assetUrl, name: fileName))
                }
            } catch {
                Log.error("Error converting \(imageItem.name): \(error)")
                failed.append(imageItem.name)
            }
        }

        diskCreationProgress = 1.0
        diskCreationStatus = "Writing disk image..."
        return (allFiles, failed)
    }

    // MARK: - Universal Disk Image Creation

    /// Creates a disk for the system picked in the Create Disk sheet. The pictures are
    /// converted for that system (with its current settings), whichever system is shown.
    func createDiskImage(configuration: DiskConfiguration) {
        let machineIndex = configuration.system.rawValue
        guard machines.indices.contains(machineIndex) else { return }

        switch configuration.system {
        case .appleII, .appleIIgs:
            let proDOSSize: DiskSize
            switch configuration.size {
            case .kb140: proDOSSize = .kb140
            case .kb800: proDOSSize = .kb800
            case .mb32: proDOSSize = .mb32
            default: proDOSSize = .kb140
            }

            let proDOSFormat: DiskFormat
            switch configuration.format {
            case .po: proDOSFormat = .po
            case .twoMG: proDOSFormat = .twoMG
            case .hdv: proDOSFormat = .hdv
            default: proDOSFormat = .po
            }

            createProDOSDisk(size: proDOSSize, format: proDOSFormat, volumeName: configuration.volumeName,
                             machineIndex: machineIndex)

        case .c64, .vic20, .plus4, .pet:
            createBatchDisk(configuration: configuration, systemName: "Commodore") { url, files in
                D64Writer.shared.createDiskImageWithNames(at: url, volumeName: configuration.volumeName,
                                                          format: configuration.format, size: configuration.size, files: files)
            }

        case .amiga500, .amiga1200:
            createBatchDisk(configuration: configuration, systemName: "Amiga") { url, files in
                ADFWriter.shared.createDiskImage(at: url, volumeName: configuration.volumeName,
                                                 size: configuration.size, files: files)
            }

        case .atari800:
            createBatchDisk(configuration: configuration, systemName: "Atari 800") { url, files in
                ATRWriter.shared.createDiskImage(at: url, volumeName: configuration.volumeName,
                                                 size: configuration.size, files: files)
            }

        case .atariST:
            createBatchDisk(configuration: configuration, systemName: "Atari ST") { url, files in
                STWriter.shared.createDiskImage(at: url, volumeName: configuration.volumeName,
                                                size: configuration.size, files: files)
            }

        case .msx:
            createBatchDisk(configuration: configuration, systemName: "MSX") { url, files in
                MSXDiskWriter.shared.createDiskImage(at: url, volumeName: configuration.volumeName,
                                                     size: configuration.size, files: files)
            }

        case .amstradCPC:
            createBatchDisk(configuration: configuration, systemName: "Amstrad CPC") { url, files in
                CPCDiskWriter.shared.createDiskImage(at: url, volumeName: configuration.volumeName,
                                                     size: configuration.size, files: files)
            }

        case .zxSpectrum:
            createBatchDisk(configuration: configuration, systemName: "ZX Spectrum") { url, files in
                TRDWriter.shared.createDiskImage(at: url, volumeName: configuration.volumeName,
                                                 format: configuration.format, size: configuration.size, files: files)
            }

        case .bbcMicro:
            createBatchDisk(configuration: configuration, systemName: "BBC Micro") { url, files in
                BBCDiskWriter.shared.createDiskImage(at: url, volumeName: configuration.volumeName,
                                                     format: configuration.format, size: configuration.size, files: files)
            }

        case .pc:
            createBatchDisk(configuration: configuration, systemName: "PC") { url, files in
                IMGWriter.shared.createDiskImage(at: url, volumeName: configuration.volumeName,
                                                 size: configuration.size, files: files)
            }

        case .trs80coco:
            createBatchDisk(configuration: configuration, systemName: "TRS-80 CoCo") { url, files in
                // CoCo writer returns the number of files written, or nil when saving failed
                CoCoDiskWriter.shared.createDiskImage(at: url, volumeName: configuration.volumeName,
                                                      size: configuration.size, files: files) != nil
            }
        }
    }

    // MARK: - Batch Disk Creation

    /// Shared flow for every system whose writer takes all files at once:
    /// ask where to save, convert the images, then pass the files to `write`.
    private func createBatchDisk(configuration: DiskConfiguration,
                                 systemName: String,
                                 write: @escaping @Sendable (URL, [(url: URL, name: String)]) -> Bool) {
        let images = getImagesToConvert()
        guard !images.isEmpty else {
            self.errorMessage = "No images to add to disk."
            return
        }
        let job = makeExportJob(items: images, machineIndex: configuration.system.rawValue)

        let ext = configuration.format.fileExtension
        let panel = NSSavePanel()
        panel.allowedContentTypes = [UTType(filenameExtension: ext) ?? .data]
        panel.nameFieldStringValue = "IMAGES.\(ext)"
        panel.title = "Create \(systemName) Disk Image"

        panel.begin { response in
            guard response == .OK, let targetUrl = panel.url else { return }
            Task {
                self.isDiskCreating = true
                self.diskCreationStatus = "Preparing..."
                self.errorMessage = nil

                let (allFiles, failed) = await self.batchConvertAndCollectFiles(job: job)

                if allFiles.isEmpty {
                    self.finishDiskCreation(error: "No assets to write to disk.")
                    return
                }

                // Off the main thread, so the window and the progress stay live. A detached
                // task doesn't inherit task-locals, so the report is set inside it.
                let report = DiskWriteReport()
                self.diskCreationStatus = "Writing disk image..."
                let files = allFiles
                let ok = await Task.detached(priority: .userInitiated) {
                    DiskWriteReport.$current.withValue(report) { write(targetUrl, files) }
                }.value
                self.discardExportFiles(files.map(\.url), job: job)
                guard ok else {
                    self.finishDiskCreation(error: "Failed to create \(systemName) disk image")
                    return
                }

                let skipped = report.skipped.count
                let added = allFiles.count - skipped
                if skipped == 0 && failed.isEmpty {
                    self.finishDiskCreation(status: "Complete! \(added) file\(added == 1 ? "" : "s") added.")
                } else if let summary = report.summary(total: allFiles.count) {
                    self.finishDiskCreation(error: summary + (failed.isEmpty ? "" : " \(failed.count) picture(s) could not be converted."))
                } else {
                    self.finishDiskCreation(error: "\(failed.count) picture(s) could not be converted: \(failed.prefix(3).joined(separator: ", "))")
                }
            }
        }
    }

    private func getBaseName() -> String {
        if let id = self.selectedImageId, let item = self.inputImages.first(where: {$0.id == id}) {
            var base = (item.name as NSString).deletingPathExtension.replacingOccurrences(of: " ", with: "_")
            if base.isEmpty || base.hasPrefix(".") { base = "retro_output" + base }
            return base
        }
        return "retro_output"
    }
}
