import Foundation

/// Collects which files a disk writer left off the disk (disk full, directory full,
/// unreadable), so Create Disk can say "N of M files added" instead of a silent success.
/// Writers call `DiskWriteReport.skip`; callers set one for a write with `$current`.
nonisolated final class DiskWriteReport: @unchecked Sendable {
    @TaskLocal static var current: DiskWriteReport?

    private let lock = NSLock()
    private var skippedFiles: [(name: String, reason: String)] = []

    /// Records that `name` was not written to the disk because of `reason`.
    static func skip(_ name: String, reason: String) {
        Log.error("Disk writer skipped \(name): \(reason)")
        current?.record(name, reason: reason)
    }

    private func record(_ name: String, reason: String) {
        lock.lock(); defer { lock.unlock() }
        skippedFiles.append((name, reason))
    }

    var skipped: [(name: String, reason: String)] {
        lock.lock(); defer { lock.unlock() }
        return skippedFiles
    }

    /// One line for the user, or nil when every file was written.
    func summary(total: Int) -> String? {
        let missing = skipped
        guard !missing.isEmpty else { return nil }
        let added = max(0, total - missing.count)
        let reasons = Array(Set(missing.map(\.reason))).sorted().joined(separator: ", ")
        return "Only \(added) of \(total) files fit on the disk (\(reasons)). Put the rest on another disk."
    }
}

/// Makes file names unique and never empty for disks whose directories hold short names.
nonisolated enum DiskFileNames {
    /// Returns `names` cleaned by `clean`, cut to `maxLength`, with "IMG" for an empty
    /// name and a number added to repeats ("PIC", "PIC1", "PIC2"), comparing case-insensitively.
    static func unique(_ names: [String], maxLength: Int, fallback: String = "IMG",
                       clean: (String) -> String) -> [String] {
        var used = Set<String>()
        return names.map { raw in
            var base = String(clean(raw).prefix(maxLength))
            if base.isEmpty { base = String(fallback.prefix(maxLength)) }
            var candidate = base
            var n = 1
            while used.contains(candidate.uppercased()) {
                let suffix = String(n)
                candidate = String(base.prefix(max(0, maxLength - suffix.count))) + suffix
                n += 1
            }
            used.insert(candidate.uppercased())
            return candidate
        }
    }
}

/// Hands out file names one at a time for a disk, each unique on that disk: "IMG" for an
/// empty name, and a number added to a repeat ("PIC", "PIC1"), comparing case-insensitively.
/// Names that differ only beyond the disk's length limit would otherwise collide.
nonisolated final class DiskNameTracker {
    private var used = Set<String>()

    func claim(_ name: String, maxLength: Int, fallback: String = "IMG") -> String {
        var base = String(name.prefix(maxLength))
        if base.isEmpty { base = String(fallback.prefix(maxLength)) }
        var candidate = base
        var n = 1
        while used.contains(candidate.uppercased()) {
            let suffix = String(n)
            candidate = String(base.prefix(max(0, maxLength - suffix.count))) + suffix
            n += 1
        }
        used.insert(candidate.uppercased())
        return candidate
    }
}
