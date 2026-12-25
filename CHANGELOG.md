# Changelog

All notable changes to BitPast will be documented in this file.

## [4.7.2] - 2026-12-25

### Fixed
- **Disk images** - CPC and Spectrum +3 disks check space before writing, so large batches no longer crash or cut files short; D64/D71/D81 directories grow past 8 files and their BAMs follow CBM DOS; ADF block chains no longer point at the root block; ProDOS only adds a file when all of it fits. Every writer reports files that didn't fit ("N of M files added"). .2mg files get their 2IMG header, TR-DOS files get types and load addresses, MSX 360 KB disks are single-sided, the size list follows the format, similar names no longer clash, and CoCo `.cm3` files are marked as data
- **File formats** - BBC Mode 2 no longer flashes; MSX Screen 5 files put the palette at $7680 and Screen 8 bytes are GGGRRRBB; Screen 2 and ColecoVision never use transparent colour 0; CoCo PMODE files are LOADM files for $0E00 and the 4-colour modes use the set's real colours; VIC-20 programs load at $1001 and fit the unexpanded machine; Plus/4 files use the Botticelli layout (10,050 bytes, $7800)
- **Pictures** - Spectrum cells choose the better brightness, Atari ST Medium files use only their 4 colours, IIgs previews show only IIgs colours, Enhanced 640 alternates its palette, the Apple II Wikipedia palette survives a Mono conversion, and CLAHE no longer turns Atari and CoCo pictures black
- **Previews** - MSX/ColecoVision, Atari 800, Amiga, Apple II Lo-Res and VIC-20 previews have the real screen's shape
- **Settings that did nothing** - CLAHE on CPC, Plus/4 and MSX; SWAHE on every system (it no longer acts as a threshold); the 16×16 Bayer and blue-noise patterns; Mahalanobis matching on CPC and Plus/4; error diffusion in CPC Mode 0, Plus/4 Multicolor, VIC-20 LowRes, C64 PETSCII and HAM6/HAM8
- **Gamma** - Above 1 brightens on every system (C64, VIC-20 and Spectrum worked the other way)
- **Opening pictures** - Files that can't be read now say so instead of doing nothing, and pictures dragged from Photos or a browser open
- **Exports** - Batch saves never overwrite ("photo 2.png"), use the settings as they were when the batch started, and run without freezing the window; Create Disk converts for the system picked in the sheet and writes the disk in the background
- **Temp files** - Replaced previews, batch exports and disks delete their temporary files as they go
- **Locked pictures** - The controls show and change the picture's own settings; unlocking converts again
- **Shortcuts** - System shortcuts no longer clash with the macOS screenshot keys or Redo

### Changed
- **Apple II** - Cross-hatch Pattern and Error Diffusion are pickers with the choices b2d offers
- **Settings** - Options a mode ignores are hidden; the IIgs "3200 Quantization" choice is removed
- **Help and User's Guide** - Every Apple II mode, CoCo disks, the new file sizes and layouts; the guide's pictures were made again with 4.7.2

## [4.7.1] - 2026-12-19

### Fixed
- **Apple IIgs 640×200 Desktop** - The mode now uses the standard 640 mode colour table ($000 $F00 $0F0 $FFF, $000 $00F $FF0 $FFF), so even columns get black, red, green and white and odd columns black, blue, yellow and white. Before, the two groups were swapped (and green was $0E0), so as a desktop background, or in a program that shows the standard colours, red and green came out as blue and yellow and the other way round
- **ProDOS disks** - File and volume times had the hour and minute swapped (02:22 read as 21:02), and file entries' header pointer was 0 instead of the volume directory's block 2
- **User's Guide** - The Desktop palette in Appendix B showed the 320 mode system palette; it now shows the standard 640 mode table

### Added
- **Tests** - The Desktop mode's colour table, and which columns red, green, blue and yellow land in; ProDOS entries' header pointer and time layout

## [4.7] - 2026-11-12

### Added
- **ColecoVision** - 256×192 with 2 colours per 8×1 stretch (the MSX1's Screen 2 rules, same video chip), saved as a 16 KB cartridge (`.col`) that skips the title screen and shows the picture. ⇧⌘O
- **Commodore PET** - 40 columns (80×50 blocks) or 80 columns (160×50 blocks) built from the PETSCII quarter-block characters, in green or white; saved as a `.prg` (BASIC `SYS1037` plus a 6502 copy routine) for the 2001/3000/4000 or the 8032. Threshold, Dither, Invert and Monitor settings. Goes on D64 disks. ⇧⌘E
- **Atari 2600** - 40×192 playfield with two of the 128 NTSC colours on every line, the playfield rewritten mid-line so both halves differ; saved as a 4 KB NTSC cartridge (`.bin`). ⇧⌘K
- **Open Images** - A button in the empty Image Browser and File > Open Images… (⌘O)
- **Open Recent** - File > Open Recent lists the last 10 pictures (kept with security-scoped bookmarks), with Clear Menu; moved or deleted pictures drop off the list
- **System bar** - Buttons size themselves to the window (60–90 points) and the bar scrolls, keeping the selected system in view, when there is not room for all 18
- **User's Guide** - `Manual/BitPast-Manual.pdf` and `.html`, with their sources in `Manual/tools`
- **Tests** - Z80/VDP, 6502 and cycle-counting 6502/TIA models run the ColecoVision, PET and Atari 2600 programs; golden fingerprints for the three new systems

### Changed
- **Create Disk** - Dimmed, with an explanation, for the systems without disks (ColecoVision, Atari 2600)

### Fixed
- **Plus/4 Colours** - The palette table is stored blue-green-red but was read as red-green-blue, so red and blue were swapped
- **MSX Screen 2 Files** - `.sc2` files now hold the whole video memory from $0000 to $37FF (patterns, names, sprite terminator, colours), so `BLOAD "x.sc2",S` shows the picture
- **Golden Fingerprints** - PC text-mode files carry the day they were made in their SAUCE record; the fingerprint now ignores it, and the SAUCE date is written with the Gregorian calendar whatever the Mac's settings

## [4.6] - 2026-11-05

### Added
- **Fit** - Every converter can now choose how the picture fills the screen (shared in `ImageFraming`):
  - Stretch (default, as before), Contain (whole picture with black bars), Cover (fill and crop) and None (no scaling, one source pixel per screen line)
  - Applied where each converter scales the source, so previews, saves, batch exports and disk images all match
- **Aspect** - Correct takes each machine's non-square pixels into account (assuming a 4:3 screen), so circles stay round; Ignore treats pixels as square. Shown when Fit isn't Stretch
- **Picture Position** - With Contain, Cover or None, drag the preview to choose which part of the picture shows; double-click recenters it:
  - Kept per picture and used for saves, batch exports and disk images
  - Each conversion reports how large it drew the picture relative to the screen, so the picture follows the mouse exactly on every machine
- **Apple IIgs SCB Mode** - New setting for 256-colour mode that picks which of the 16 palettes each line uses:
  - Banded (default): 16 even bands of lines, as before
  - Palette Reuse: the older method, previously only reachable through the hidden 3200 Quantization setting
  - Per-Line: any line can use any palette; lines are assigned to the best-fitting palette and the palettes rebuilt from their lines until nothing moves
- **Tests** - Fit and Aspect placement, black bars with Contain on all 15 machines, Per-Line palettes and SCBs, palette saving, and flipping; 62 new golden fingerprints

### Fixed
- **Palette Editor Changes Not Saved** - Edits only changed the preview; saving wrote the original palettes. Edited palettes are now written into the `.SHR` / `.3200` file, and batch export and Create Disk use the edited result for that picture instead of converting it again
- **Palette Editor Preview in 256-Colour Mode** - Lines used palette `y % 16` instead of their own; the result now carries each line's palette
- **H-Flip and V-Flip Not Saved** - Flipping only mirrored the preview, and the next conversion undid it. The flip is now kept per picture and applied before converting, so saved files and disk images are flipped too; the buttons show when a picture is flipped
- **Apple II and IIgs Output Depended on the Attached Screens** - Scaling drew with `lockFocus`, which takes its pixel density and colour handling from the screens, so the same picture could convert differently with an external display connected. It now draws into a fixed sRGB bitmap of exactly the target size (Apple II and IIgs output changes slightly)
- **Golden Fingerprints** - The PC text modes are re-recorded after the macOS 27.2 font rendering change; the recorder also attaches the fingerprint file to the test results, since macOS can block its Caches folder

## [4.5] - 2026-10-25

### Added
- **Spectrum +3 Disk Images** - The "180 KB .dsk" option for the ZX Spectrum now writes a real +3DOS disk:
  - Extended DSK image with sector IDs 1-9, reserved track 0 with the disk specification block, and a 128-byte `PLUS3DOS` header (with checksum) on every file
  - Screens are stored as CODE files loading at 16384; previously this option wrote a 640 KB TR-DOS image with a `.dsk` name
- **Double-Sided CoCo Disks** - 360 KB TRS-80 CoCo images are now proper double-sided JVC files:
  - 2-byte JVC header (18 sectors, 2 sides), tracks interleaved side by side, and an RS-DOS volume on each side
  - Files fill side 0 first and continue on side 1
- **DOS 2.5 Support for 130 KB Atari Disks** - Enhanced-density ATR images now include VTOC2 at sector 1024, so DOS 2.5 sees sectors 720-1023
- **Conversion Progress Indicator** - A "Converting..." spinner (with retro-theme variants) now appears over the current preview while a new image is calculated, after a short delay so quick conversions don't flicker
- **Test Suite** - New `BitPastTests` target (Swift Testing):
  - Disk writer tests for every format (CBM DOS, Amiga OFS, FAT12/16, Atari DOS 2/2.5, AMSDOS, +3DOS, TR-DOS, Acorn DFS, RS-DOS, ProDOS), reading each image back with an independent, spec-based reader
  - Converter golden-output tests that fingerprint all 15 converters across 392 setting combinations (opt-in: `TEST_RUNNER_BITPAST_GOLDEN=1`)
  - Concurrency and cancellation tests for background conversion

### Changed
- **Smarter Colour Selection** - Converters that choose their colours from a large hardware palette now pick colours that cover the whole picture instead of the most frequent ones (median cut plus k-means refinement, shared in `CoveringPalette`):
  - Atari 800 (Graphics 15 and 10), Atari ST (16 of 512), Amiga 500 (incl. HAM base palette), Amiga 1200, PC EGA 64 and MSX Screen 5
  - Small but distinct areas, such as the darkest colour of a map or legend flags, no longer turn grey
  - BBC Micro and Amstrad CPC keep frequency-based selection: with 8 and 27 colours, averaging then snapping gave worse results
- **Atari 800 Graphics 8 Hardware Accuracy** - Both colours now share one hue with two luminances, as COLPF2/COLPF1 work on real hardware (previously any two colours, e.g. blue and pink, could be chosen)
- **Background Conversion** - Conversions no longer run on the main thread, so the UI stays responsive while converting
- **Replaced Previews Stop Early** - When a slider changes quickly, superseded conversions are cancelled and stop at the next stage instead of running to the end (Debug build: Amiga 500 5.4s to 0.66s, MSX 5.4s to 0.60s)
- **Faster PC 256-Colour Conversion** - Median cut computes each box's range once (Debug build: PC VGA 13.0s to 2.0s, Amiga 1200 12.8s to 4.5s), with identical output
- **Logging** - Progress messages now only print in debug builds; failures are logged with `os.Logger` and appear in Console.app

### Fixed
- **Build Error** - Amiga 1200 CLAHE expression that failed to type-check, which stopped the project from building
- **C64 PETSCII Programs** - The exported `.prg` crashed on a real C64: wrong `SYS` address, loop branch offsets that looped forever, data placed 2 bytes early, and a final jump that skipped itself
- **BBC Micro Disks** - The catalogue's high-bits byte was packed in reverse order (wrong start sectors and lengths over 192 KB); an operator-precedence bug dropped the sector-count high bits; catalogue entries are now sorted by start sector as DFS expects; DSD images now interleave sides track by track
- **TRS-80 CoCo Disks** - Directory entries were shifted by one byte; the last-sector byte count was 0, truncating every file; granule numbering now skips the directory track
- **Amiga ADF Disks** - The free-block bitmap was offset by two blocks, so AmigaDOS saw the root and bitmap blocks as free
- **Atari 800 ATR Disks** - VTOC bitmap bit order was reversed; sectors are now allocated before writing, so files that don't fit are skipped instead of leaving a broken sector chain
- **ZX Spectrum TRD Disks** - Directory sector numbers above 15 were invalid for TR-DOS
- **Amstrad CPC** - The 27-colour palette was stored as BGR, so native files used the wrong firmware colours (an orange area showed sky blue on a real CPC); the EDSK and Track-Info signatures lost their carriage returns
- **Locked Settings Ignored** - Atari 800, Atari ST and BBC Micro read every option except the mode from the on-screen settings, so images with locked settings and batch conversions used the wrong settings
- **Non-Repeatable Output** - Palette selection in nine converters, and VIC-20 character matching, depended on Dictionary order, which Swift randomises per launch; the same picture could convert differently each time
- **Create Disk Sheet** - Format and size are now always pre-selected (they could stay blank after opening the sheet for another system)
- **Native Export** - Overwriting an existing file no longer deletes it first; the copy is staged and swapped in, so a failed save keeps the original
- **Apple II Concurrency** - b2d's C globals and the process-wide current-directory change are now protected by one lock; cancelled conversions no longer leak their argument strings or input file
- **Apple IIgs Concurrency** - The 3200-colour palette mapping was shared between conversions; it is now per conversion

### Removed
- Unused `DiskExportSheet` and `SystemSelectButton` views, the CoCo converter's never-called palette picker, and other dead code

### Technical
- 40 identical helper functions moved from the converters into `AtariFamilyImageOps`, `CommodoreFamilyImageOps` and `AmigaFamilyImageOps` (about 2,500 duplicate lines removed); only functions identical in code and everything they call were shared, verified by golden fingerprints
- Ten near-identical disk-creation functions in `ConverterViewModel` merged into one `createBatchDisk`
- `ContentView.swift` split from 2,946 to 169 lines: standalone views moved to `BitPast/Views/`, body sections moved to `ContentView+*.swift` extensions (snapshots pixel-identical before and after)
- Converters and their shared types are `nonisolated`; conversions go through `ConverterViewModel.convertInBackground` with a settings snapshot
- `Info.plist` excluded from Copy Bundle Resources; compiler warnings cleared

## [4.3] - 2026-02-26

### Fixed
- **Input Validation Guards** - All 15 converters now validate source images before processing:
  - Added `ConversionValidationError` type and shared `validateSourceImage()` helper to the `RetroMachine` protocol extension
  - `performConversion()` in ConverterViewModel now rejects zero-dimension images with a clear user-facing error message
  - Each converter's `convert()` method validates the source image as its first operation (defense-in-depth)
  - All 13 color-matching functions (`findNearestColor`, `findClosestColor`, `findClosestPaletteColor`) now clamp returned palette indices to valid bounds, preventing potential out-of-range array access

- **Error Propagation** - Replaced silent `try?` error suppression with proper user-facing error reporting:
  - `saveImage()`: Write failures now display an error message instead of silently failing
  - `createProDOSDisk()`: File read errors now update the disk creation status with the skipped filename instead of silently continuing
  - `batchExport()`, `batchSaveImages()`, `batchSaveNativeFiles()`: All three batch operations now collect failed filenames and display a summary error (e.g., "Failed to export 3 file(s): foo.png, bar.png, baz.png")

- **Stale Preview Prevention** - Added a generation counter to prevent outdated conversion results from overwriting newer ones:
  - `triggerLivePreview()` and `convertImmediately()` increment a generation counter before launching their task
  - `performConversion()` checks the generation before applying results, so rapid slider changes or image switches no longer cause stale previews to flash on screen

### Technical
- Added `ConversionValidationError` enum and `validateSourceImage()` to `RetroMachine.swift`
- Added `conversionGeneration` counter to `ConverterViewModel`
- Modified `performConversion()` to accept an optional `generation` parameter for staleness detection
- Added `min(max(bestIdx, 0), palette.count - 1)` clamping to all color-matching return values across 13 converter files
- Replaced `try?` with `do/catch` blocks in `saveImage()` and `createProDOSDisk()` file read
- Added `failedFiles` tracking array to all three batch export methods

- **Progress Bar Tracking** - Fixed disk creation progress never reaching 100%:
  - `createProDOSDisk()` and `batchConvertAndCollectFiles()` now use `(index + 1) / count` instead of `index / count` for progress calculation
  - Progress bar now correctly shows 100% when all images are processed

- **Disk Full Detection** - Disk writers now detect and report when files cannot fit instead of silently truncating data:
  - MSXDiskWriter, STWriter, and IMGWriter all pre-check available cluster space before writing each file
  - Files that exceed remaining disk capacity are cleanly skipped with a diagnostic message instead of being silently corrupted
  - Root directory entry limits are also checked to prevent overflow
  - Removed unsafe bounds-checking pattern (`if clusterOffset + i < diskData.count`) that masked truncation

- **ADF Hash Collision Fix** - ADFWriter now correctly handles filename hash collisions:
  - Previously, when two filenames hashed to the same root block bucket, the second silently overwrote the first
  - Now uses Amiga OFS hash chain linking: new entries link to previous entries via the file header's hash chain pointer (offset +496)
  - Block checksums are recalculated after chain updates

- **Force Unwrap Safety** - Replaced crash-prone force unwraps in DiskFormats.swift:
  - `defaultFormat` and `defaultSize` now use nil-coalescing (`?? .po` / `?? .kb140`) instead of `first!`
  - Prevents crash if a platform configuration returns an empty formats or sizes array

- **Keyboard Shortcut Collision** - Fixed duplicate Cmd+Shift+4 shortcut:
  - "Plus/4" menu item changed from Cmd+Shift+4 to Cmd+Shift+L to avoid collision with "Amiga 1200"

- **ProDOS Year Overflow** - Clamped ProDOS date year field to 7-bit range (0–127):
  - Year values are now capped at 127 (2027) to prevent bit overflow into the month/day fields
  - Applied to both file entry and volume directory date calculations in ProDOSWriter

- **Amiga 1200 Aspect Ratio** - Fixed incorrect aspect ratio for 320×512 resolution:
  - Both 320×256 and 320×512 now correctly use `aspectX = 44` (low-res pixel aspect)
  - Previously 320×512 incorrectly used `aspectX = 22` (same as 640×512 hi-res), causing horizontal stretching

- **SWAHE Division by Zero** - Fixed potential floating-point division by zero in histogram equalization:
  - All 13 converter files with `applySWAHE` now guard against `windowPixels == 0` before dividing
  - Falls back to the current pixel's luma value when the sliding window is empty

- **ADF Large File Support** - Fixed Amiga disk images losing files larger than ~35KB:
  - Added T_LIST extension block support for files requiring more than 72 data blocks
  - An 83KB IFF file needs 170 data blocks but the file header only holds 72 pointers — the remaining 98 were silently lost
  - Extension blocks chain from the file header's extension field (offset 504) and each hold up to 72 additional pointers
  - Also fixed hash collision handling: files sharing a hash bucket are now linked via hash_chain (offset 496) instead of overwriting
  - Fixed parent directory pointer position (moved from offset 504 to correct offset 500) which was blocking the extension field

## [4.2] - 2026-02-04

### Fixed
- **Per-Image Lock Now Works During Live Preview** - Locked images now correctly use their saved settings when selected:
  - Previously, locked settings were only applied during batch export
  - Now the live preview also respects locked settings, showing the actual conversion result
  - Switching between images correctly displays each image with its locked (or global) settings

### Changed
- **Locks Cleared on System Change** - When switching to a different retro system, all image locks are now automatically cleared:
  - Prevents confusion from stale locks that don't apply to the new system
  - Users must re-lock images with desired settings for the new target system
  - Lock indicators immediately disappear when changing systems

### Technical
- Modified `performConversion()` to check for locked settings before converting
- Added `clearAllLocks()` method to remove all per-image locked settings
- System selector now calls `clearAllLocks()` before changing `selectedMachineIndex`

## [4.1] - 2026-02-03

### Added
- **Per-Image Conversion Settings** - Lock individual settings for each image during batch export:
  - Click the **lock icon** in the image toolbar to save current settings for the selected image
  - Locked images display an **orange lock indicator** on their thumbnail
  - During batch export or disk creation, each locked image uses its saved settings
  - Unlocked images continue to use the current global settings
  - Settings are tied to the machine type (e.g., C64 settings won't apply to Apple IIgs)
  - Click the lock again to unlock and revert to global settings

### Technical
- Added `lockedSettings` and `lockedMachineIndex` fields to `InputImage` struct
- Extended `RetroMachine` protocol with optional settings parameter
- Updated all 15 converters to accept per-image settings
- Modified batch export methods to use per-image settings when available
- Added lock/unlock button and thumbnail indicator in ContentView

## [4.0] - 2026-01-31

### Added
- **Universal Create Disk Feature** - Create disk images for ALL supported retro systems:
  - **Commodore 64/VIC-20/Plus4**: D64 (170KB), D71 (340KB), D81 (800KB) - CBM DOS format
  - **Amiga 500/1200**: ADF (880KB, 1.76MB HD) - OFS filesystem
  - **Atari 800**: ATR (90KB, 130KB, 180KB, 360KB) - Atari DOS 2.0S format
  - **Atari ST**: ST (360KB, 720KB, 1.44MB) - FAT12 filesystem
  - **BBC Micro**: SSD (100KB, 200KB), DSD (200KB, 400KB) - Acorn DFS format
  - **MSX**: DSK (360KB, 720KB) - MSX-DOS FAT12 format
  - **Amstrad CPC**: DSK (180KB, 360KB) - CPCEMU extended format
  - **ZX Spectrum**: TRD (640KB), DSK (180KB) - TR-DOS format
  - **PC**: IMG (360KB, 720KB, 1.2MB, 1.44MB) - DOS FAT12/FAT16 format
  - **Apple II/IIgs**: PO, 2MG, HDV (140KB, 800KB, 32MB) - ProDOS format (existing)
- **Create Disk Sheet** - New unified UI with:
  - Horizontal system icon bar showing all 14 systems
  - Pre-selects currently active conversion system
  - Dynamic format and size options per system
  - System-specific volume name validation
  - Volume name character set enforcement per platform
- **Disk Creation Progress Bar** - Visual progress indicator when creating disk images:
  - Shows current file being converted and progress percentage
  - Theme-aware styling (works with retro themes)
  - Replaces the spinning beachball with informative feedback
- **Atari ST Medium and High Res Modes** - Additional graphics modes for Atari ST:
  - **Low Res** (320×200) - 16 colors from 512-color palette → .PI1
  - **Medium Res** (640×200) - 4 colors from 512-color palette → .PI2
  - **High Res** (640×400) - Monochrome (2 colors) → .PI3

### Changed
- **ProDOS Button renamed to Create Disk** - Now supports all systems, not just Apple II/IIgs

### Fixed
- **VIC-20 HiRes Dot Artifacts** - Fixed random dots appearing in uniform areas of VIC-20 HiRes images:
  - Changed pixel comparison from `<=` to `<` so equidistant pixels default to background color
  - Added 10% minimum contrast threshold for foreground color selection to ignore noise
  - Prevents gray or noisy pixels from being incorrectly assigned to foreground
- **D64/D71/D81 PETSCII Encoding** - Fixed filename and disk name display in Commodore disk images:
  - Now uses correct unshifted PETSCII range ($41-$5A) that displays properly on C64
  - Fixed BAM format with proper $A0 shifted space padding bytes
  - Filenames and block counts now display correctly in VICE and VirtualC64
- **D64/D71 Sector Allocation** - Fixed broken interleave logic that wasted disk space:
  - Previous code only used ~3 sectors per track before moving to next track
  - Now uses sequential allocation, utilizing all sectors per track
  - D64 can now fit ~16 files instead of 2-3
- **Batch Conversion for Disk Images** - All selected images are now converted when creating a disk image (previously only converted one)
- **Image Count Display** - CreateDiskSheet now shows correct number of selected images
- **ADFWriter Multi-File Crash** - Fixed crash when exporting multiple images to Amiga ADF disk:
  - File blocks now start at block 2 (after boot blocks) instead of overlapping root/bitmap area
  - Proper skip logic for root block (880 DD / 1760 HD) and bitmap block allocation
- **CPC Disk File Truncation** - Fixed Amstrad CPC DSK files being truncated:
  - Files > 16KB now correctly use multiple directory extents (CP/M format requirement)
  - 16512-byte screen files (16384 + 128 AMSDOS header) now fully stored
- **Atari ST High Res Crash** - Fixed crash when using High Res (640×400) monochrome mode:
  - DEGAS format requires 16 palette entries even for monochrome mode
  - Monochrome palette now padded to 16 entries (white, black + 14 black)
- **Apple IIgs 3200-Color Brooks Format** - Fixed ProDOS disk export using wrong aux type:
  - 3200-color Brooks format files now use correct aux type $0002
  - Other retro graphics converters can now properly identify Brooks format images
  - Standard SHR files continue to use aux type $0000

### Technical
- Added `DiskFormats.swift` with centralized disk system/format/size enumerations
- Added `CreateDiskSheet.swift` with unified disk creation UI
- Added `D64Writer.swift` for Commodore D64/D71/D81 disk images (CBM DOS with BAM)
- Added `ADFWriter.swift` for Amiga ADF disk images (OFS filesystem)
- Added `ATRWriter.swift` for Atari 800 ATR disk images (Atari DOS 2.0S)
- Added `STWriter.swift` for Atari ST disk images (FAT12)
- Added `BBCDiskWriter.swift` for BBC Micro SSD/DSD disk images (Acorn DFS)
- Added `MSXDiskWriter.swift` for MSX DSK disk images (MSX-DOS)
- Added `CPCDiskWriter.swift` for Amstrad CPC DSK disk images (CPCEMU format)
- Added `TRDWriter.swift` for ZX Spectrum TRD disk images (TR-DOS)
- Added `IMGWriter.swift` for PC IMG disk images (DOS FAT12/FAT16)
- Added `createDiskImage(configuration:)` routing method to ConverterViewModel

## [3.2] - 2026-01-30

### Added
- **C64 PETSCII Mode** - Character-based graphics conversion for Commodore 64:
  - **PETSCII (40×25)** - 40×25 character grid (320×200 with 8×8 character cells)
  - 2 colors per character cell: 1 global background + 1 foreground per character
  - XOR-based pattern matching to find best PETSCII character for each 8×8 tile
  - Automatic background color selection (most common dark color)
  - **Output:** `.prg` (self-displaying executable with BASIC loader)

### Fixed
- **PC Text Mode ANSI Output** - Fixed .ans file export for ANSI art viewers:
  - Now uses valid CP437 block characters (░▒▓█▄▌▐▀) instead of control characters
  - Proper ANSI.SYS escape sequences with bold attribute for bright colors
  - Added SAUCE metadata record for viewer compatibility
  - CGA to ANSI color mapping corrected
- **Retro Theme Fonts** - Fixed font loading for retro appearance modes:
  - Apple IIgs theme now correctly uses "Shaston 640" font
  - Commodore 64 theme now correctly uses "Pet Me 64" font
  - Apple II theme uses "Print Char 21" font
  - Added ATSApplicationFontsPath to Info.plist for proper font discovery

### Technical
- Added `convertPETSCII()`, `findBestPETSCIIChar()`, and `createPETSCIIPRG()` functions to C64Converter
- PETSCII charset loaded from `c64petscii.bin` bundle resource (2048 bytes)
- PRG file includes BASIC stub loader and machine code viewer
- Refactored `findBestCharacter()` to only match valid CP437 block characters
- Added `ansiBlockChars` array with correct CP437 codes and bitmap patterns
- Separated SAUCE record generation into `createSAUCERecord()` function

## [3.4] - 2026-01-29

### Added
- **BBC Micro Converter** - Acorn BBC Micro graphics conversion support:
  - **Mode 0** - 640×256, 2 colors (high-resolution)
  - **Mode 1** - 320×256, 4 colors from 8-color palette
  - **Mode 2** - 160×256, 8 colors (full palette)
  - **Mode 4** - 320×256, 2 colors (compact memory)
  - **Mode 5** - 160×256, 4 colors (compact memory)
  - Native .bbc file output (raw screen memory)
- **System Menu Update** - BBC Micro (⇧⌘8), keyboard shortcuts reorganized

### Technical
- Added `BBCMicroConverter.swift` with 6845 CRTC video emulation
- 8-color fixed palette (Black, Red, Green, Yellow, Blue, Magenta, Cyan, White)
- Interleaved memory layout for authentic BBC Micro screen format
- BBC Micro icon added to Assets.xcassets

## [3.3] - 2026-01-29

### Added
- **Atari 800 Converter** - Atari 8-bit computer graphics conversion support:
  - **Graphics 8** - 320×192, 2 colors (high-resolution monochrome)
  - **Graphics 15** - 160×192, 4 colors from 128-color GTIA palette
  - **Graphics 9** - 80×192, 16 shades (GTIA grayscale mode)
  - **Graphics 10** - 80×192, 9 colors from 128-color palette (GTIA color mode)
  - **Graphics 11** - 80×192, 16 hues at one luminance (GTIA hue mode)
  - Native .gr8, .gr15, .gr9, .gr10, .gr11 file output
- **System Menu Update** - Atari 800 (⇧⌘6), keyboard shortcuts reorganized

### Technical
- Added `Atari800Converter.swift` with ANTIC/GTIA video chip emulation
- 128-color palette (16 hues × 8 luminances) with NTSC color approximation
- All five GTIA graphics modes fully implemented
- Atari 800 icon added to Assets.xcassets

## [3.2] - 2026-01-29

### Added
- **MSX Converter** - MSX/MSX2 graphics conversion support:
  - **Screen 2 (MSX1)** - 256×192, 2 colors per 8×1 line from TMS9918 palette
  - **Screen 5 (MSX2)** - 256×212, 16 colors from 512-color V9938 palette
  - **Screen 8 (MSX2)** - 256×212, 256 fixed colors (3-3-2 RGB)
  - Native .sc2, .sc5, .sc8 file output (BSAVE format)
- **PC Converter** - IBM PC graphics conversion support:
  - **CGA Mode** - 320×200, 4 colors from fixed CGA palettes
  - **EGA Mode** - 320×200, fixed 16-color EGA palette
  - **EGA 64 Mode** - 320×200, 16 colors selected from 64-color EGA palette
  - **VGA Mode 13h** - 320×200, 256 colors from 262,144-color palette
  - **CGA 80×25 Text** - 640×200, character-based display with 16 colors
  - **VESA 132×50 Text** - 1056×400, extended text mode
  - Native .pcx file output for graphics modes, .ans for text modes
- **System Menu Update** - PC (⇧⌘P), MSX (⇧⌘M)
- **Hue Color Matching** - New color matching algorithm that preserves color hues, best for images with saturated colors
- **Apple IIgs Enhancements**:
  - Lowpass preprocessing filter
  - Extended dithering options: Noise, Bayer 2×2/4×4/8×8/16×16, Blue Noise 8×8/16×16
- **PC Processing Options**:
  - CGA Palette selection: Cyan/Magenta/White, Cyan/Magenta/Gray, Green/Red/Yellow, Green/Red/Brown
  - Dithering: None, Floyd-Steinberg, Atkinson, Bayer (2×2, 4×4, 8×8)
  - Contrast: None (default), HE, CLAHE, SWAHE
  - Color Matching: Euclidean, Perceptive, Luma, Chroma, Hue
  - Saturation and Gamma controls

### Fixed
- **PCX CGA Header** - Fixed bits-per-pixel value (now correctly writes 2bpp for 4-color CGA)

### Technical
- Added `MSXConverter.swift` with TMS9918 and V9938 video chip emulation
- Added `PCConverter.swift` with CGA, EGA, VGA and text mode implementations
- K-D tree optimization for VGA 256-color palette matching (10-20x faster)
- CGA 16-color palette and 4-color graphics palettes
- EGA 64-color palette generation
- VGA adaptive 256-color palette using median-cut algorithm
- Character pattern matching for text modes
- MSX and PC icons added to Assets.xcassets

## [3.1] - 2026-01-29

### Added
- **Amiga 500 Converter** - Full Amiga 500 OCS/ECS graphics conversion support:
  - **Standard Mode** - 320×256/320×512, 32 colors from 4096-color palette (5 bitplanes)
  - **HAM6 Mode** - 320×256/320×512, up to 4096 colors via hold-and-modify (6 bitplanes)
  - Native .iff file output (IFF ILBM format)
- **Amiga 1200 Converter** - Full Amiga 1200 AGA graphics conversion support:
  - **Standard Mode** - 320×256/320×512/640×512, 256 colors from 24-bit palette (8 bitplanes)
  - **HAM8 Mode** - 320×256/320×512/640×512, up to 262144 colors via hold-and-modify (8 bitplanes)
  - Native .iff file output (IFF ILBM format)
- **System Menu Update** - Amiga 500 (⇧⌘9), Amiga 1200 (⇧⌘0)
- **Amiga Processing Options**:
  - Dithering: None, Floyd-Steinberg, Atkinson, Noise, Bayer (2×2-16×16), Blue Noise
  - Contrast: None (default), HE, CLAHE, SWAHE
  - Color Matching: Euclidean, Perceptive, Luma, Chroma, Mahalanobis
  - Saturation and Gamma controls

### Technical
- Added `Amiga500Converter.swift` with OCS 4096-color palette and HAM6 encoding
- Added `Amiga1200Converter.swift` with AGA 24-bit palette and HAM8 encoding
- IFF ILBM file format writer with BMHD, CMAP, CAMG, BODY chunks
- Amiga 500 and Amiga 1200 icons added to Assets.xcassets
- Interleaved bitplane encoding for authentic Amiga graphics format

## [3.0] - 2026-01-29

### Added
- **ZX Spectrum Converter** - Full ZX Spectrum graphics conversion support:
  - 256×192 resolution with 8×8 attribute cells
  - 2 colors per attribute cell (ink + paper)
  - 16-color palette (8 colors × 2 brightness levels)
  - Native .scr file output (6912 bytes: 6144 bitmap + 768 attributes)
- **Amstrad CPC Converter** - Full Amstrad CPC graphics conversion support:
  - **Mode 1** - 320×200, 4 colors from 27-color hardware palette
  - **Mode 0** - 160×200, 16 colors from 27-color hardware palette
  - Native .scr file output with AMSDOS header (128 + 16384 bytes)
- **Plus/4 Converter** - Full Commodore Plus/4 graphics conversion support:
  - **HiRes Mode** - 320×200, 2 colors per 8×8 character cell
  - **Multicolor Mode** - 160×200, 4 colors per 4×8 character cell (2 global + 2 per cell)
  - 128-color palette (16 hues × 8 luminance levels)
  - Native .prg file output (10000 bytes: nibble + screen + bitmap)
- **Atari ST Converter** - Full Atari ST graphics conversion support:
  - 320×200 resolution with 16 colors from 512-color palette
  - 512-color hardware palette (8 levels R × 8 levels G × 8 levels B)
  - Native .pi1 file output (DEGAS Elite format, 32034 bytes)
- **System Menu Update** - ZX Spectrum (⇧⌘5), Amstrad CPC (⇧⌘6), Plus/4 (⇧⌘7), Atari ST (⇧⌘8)
- **ZX Spectrum Processing Options**:
  - Dithering: None, Floyd-Steinberg, Atkinson, Noise, Bayer (2×2-16×16), Blue Noise
  - Contrast: None (default), HE, CLAHE, SWAHE
  - Filters: None, Lowpass, Sharpen, Emboss, Edge
  - Color Matching: Euclidean, Perceptive, Luma, Chroma, Mahalanobis
  - Saturation and Gamma controls
- **Amstrad CPC Processing Options**:
  - Same dithering, contrast, filter, and color matching options as ZX Spectrum
  - Pixel Merge option for Mode 0 (Average/Brightest)
- **Plus/4 Processing Options**:
  - Same dithering, contrast, filter, and color matching options as ZX Spectrum
  - Pixel Merge option for Multicolor mode (Average/Brightest)
- **Atari ST Processing Options**:
  - Same dithering, contrast, filter, and color matching options as ZX Spectrum
  - Automatic optimal 16-color palette selection from 512 colors

### Changed
- **UI Redesign** - System selector moved to horizontal bar at top
- **Image Info Panel** - New panel showing file info where system selector was
- **Larger System Icons** - System bar icons increased to 46×90px for better visibility
- **Mode Labels with Resolution** - VIC-20 and C64 mode labels now show resolution:
  - VIC-20: "HiRes (176×184)", "LowRes (88×184)"
  - C64: "HiRes (320×200)", "Multicolor (160×200)"
- **Default Presets** - VIC-20, C64, ZX Spectrum, Amstrad CPC, Plus/4, Atari ST now default to:
  - Contrast: None
  - Dither Amount: 0.5

### Fixed
- **Amstrad CPC Filters** - Implemented missing filter processing (Lowpass, Sharpen, Emboss, Edge)

### Technical
- Added `ZXSpectrumConverter.swift` with attribute-based conversion
- Added `AmstradCPCConverter.swift` with optimal palette selection from 27-color hardware palette
- Added `Plus4Converter.swift` with 128-color TED palette and HiRes/Multicolor modes
- Added `AtariSTConverter.swift` with 512-color palette and DEGAS PI1 output
- ZX Spectrum, Amstrad CPC, Plus/4, and Atari ST icons added to Assets.xcassets
- Added `HorizontalSystemBar` and `ImageInfoPanel` components
- ZX Spectrum interleaved memory format for authentic screen layout
- Amstrad CPC interleaved memory format with AMSDOS file headers
- Plus/4 file format: nibble (1000) + screen (1000) + bitmap (8000) bytes

## [2.9] - 2026-01-29

### Added
- **VIC-20 Converter** - Full VIC-20 graphics conversion support:
  - **HiRes Mode** - 176×184 resolution, 2 colors per 8×8 character cell
  - **LowRes Mode** - 88×184 resolution (double-wide pixels), 4 colors per 4×8 cell
- **System Menu Update** - VIC-20 added (⇧⌘4)
- **VIC-20 Processing Options**:
  - Dithering: None, Floyd-Steinberg, Atkinson, Noise, Bayer (2×2-16×16), Blue Noise
  - Contrast: HE, CLAHE, SWAHE (default: SWAHE)
  - Filters: Lowpass, Sharpen (default), Emboss, Edge
  - Color Matching: Euclidean, Perceptive, Luma, Chroma, Mahalanobis
- **VIC-20 Palette** - Authentic 16-color VIC-20 palette

### Technical
- Added `VIC20Converter.swift` with HiRes and LowRes conversion
- VIC-20 icon added to Assets.xcassets
- Native file format: .prg (VIC-20 executable)
- Screen: 22×23 character cells (506 characters)

### Fixed
- **SWAHE Performance** - Optimized sliding window algorithm with incremental histogram updates (40x faster)

## [2.8] - 2026-01-28

### Added
- **Commodore 64 Converter** - Full C64 graphics conversion support:
  - **HiRes Mode** - 320×200 resolution, 2 colors per 8×8 character cell (Art Studio .art format)
  - **Multicolor Mode** - 160×200 resolution, 4 colors per 4×8 character cell (Koala .kla format)
- **System Menu** - New menu to switch between target systems:
  - Apple II (⇧⌘1)
  - Apple IIgs (⇧⌘2)
  - C64 (⇧⌘3)
- **C64 Dithering Algorithms** - Full set from retropic reference:
  - None, Floyd-Steinberg, Atkinson, Noise
  - Bayer 2×2, 4×4, 8×8, 16×16
  - Blue Noise 8×8, 16×16
- **C64 Contrast Processing** - HE, CLAHE, SWAHE histogram equalization
- **C64 Image Filters** - Lowpass, Sharpen, Emboss, Edge detection
- **C64 Color Matching Algorithms**:
  - Euclidean, Perceptive, Luma-weighted, Chroma-weighted, Mahalanobis
- **C64 Pixel Merge Options** - Average or Brightest for multicolor mode
- **C64 Saturation/Gamma Controls** - Fine-tune image appearance before conversion

### Changed
- **Toolbar Layout** - Reorganized control groups for better C64 options display:
  - Contrast + Filter in one group
  - Pixel Merge + Color Match in another group
- **C64 Palette** - Uses accurate VICE/Pepto palette (16 colors)

### Technical
- Added `C64Converter.swift` with full HiRes and Multicolor conversion
- Added `ConverterViewModel.shared` singleton for menu access
- C64 icon added to Assets.xcassets
- Native file format support: Art Studio (.art) and Koala (.kla)

## [2.7] - 2026-01-25

### Added
- **Preprocessing Filters** - Apply image filters before color conversion:
  - **Median** - Noise reduction with selectable kernel size (3×3, 5×5, 7×7)
  - **Sharpen** - Edge enhancement with adjustable strength (0.2–2.5)
  - **Sigma** - Edge-preserving blur/noise reduction (5–50 range)
  - **Solarize** - Artistic partial negative effect (32–224 threshold)
  - **Emboss** - 3D relief effect with depth control (0.3–2.0)
  - **Find Edges** - Sobel edge detection with sensitivity control (10–100)
- **Filter-Specific Parameters** - Each filter now has its own dedicated control with appropriate range and labeling
- **Help Menu: Preprocessing Filters Section** - Comprehensive documentation for all filters with:
  - Parameter descriptions and ranges
  - Best use cases for each filter
  - Value recommendations
- **Help Menu: Visit GitHub Page** - Quick link to the BitPast GitHub repository
- **Palette Editor Undo/Redo** - Full undo/redo support (⌘Z / ⇧⌘Z) with 50-level history
- **Palette Editor Copy/Paste** - Copy and paste entire palettes between scanlines

### Changed
- **Settings Toolbar Reorganization** - Controls now grouped in vertical pairs:
  - Mode + Resolution + 3200-specific options in first column
  - Dither + Error Matrix + Dither Amount grouped together
  - Preprocessing filter with its parameter below
  - Each group has subtle visual separation for clarity
- **3200 Quantization Visibility** - Now only appears when 3200 Colors mode is selected
- **640x200 Preview Aspect Ratio** - Fixed stretched preview for 640×200 modes (now displays with correct 2:1 aspect correction)
- **Palette Editor Layout** - Fixed heights for header, footer, and button bar to prevent layout compression

### Fixed
- **Preview Aspect Ratio** - 640×200 images no longer appear horizontally stretched in preview
- **Palette Editor Stability** - Header and footer no longer compress when resizing window

## [2.2] - 2026-01-24

### Added
- **Image Tools Toolbar** - New toolbar buttons in the preview area:
  - **Palette Editor** - Edit Apple IIgs palettes directly (IIgs modes only)
  - **H-Flip** - Horizontally flip the converted image
  - **V-Flip** - Vertically flip the converted image
  - **Histogram** - Display RGB/Luma histogram overlay with channel toggles
- **Histogram Channel Toggles** - R, G, B, and Luma (L) buttons to show/hide individual channels
- **Floating Palette Editor Window** - Palette editor now opens as a draggable floating panel instead of a modal sheet, allowing you to see the preview while editing colors
- **Direct Color Picker** - Clicking a palette color now opens the native macOS color panel directly without an intermediate popup

### Changed
- **Retro Theme Support for Toolbar** - All new toolbar buttons and histogram now properly styled for:
  - Apple IIgs theme (GS/OS style with gray background)
  - Apple II theme (green phosphor with Print Char 21 font)
  - Commodore 64 theme (blue background with PetMe64 font)
- **Palette Display Fix** - Non-3200 modes now correctly show the actual number of palettes:
  - 320x200 (16 Colors): 1 palette
  - 640x200 modes: 1 palette
  - 256 Colors (16 Palettes): 16 palettes
  - 3200 Colors (Brooks): 200 palettes
- **Smaller Button Labels** - Apple IIgs theme now uses smaller 8pt text for toolbar button labels

### Fixed
- **Crash Fix** - Fixed "Index out of range" crash when selecting 320x200 mode after palette storage optimization
- **Palette Editor Colors** - Colors now update live as you adjust them in the color picker

### Removed
- **cadius binary** - Removed the external cadius tool; ProDOS disk creation now uses native Swift implementation exclusively

### Technical
- Refactored `ToolbarButton` component with theme-aware styling
- Added `HistogramOverlay`, `HistogramChart`, `HistogramPath`, and `ChannelToggleButton` components
- Added `PaletteEditorWindowController` for floating window management
- Updated `AppleIIGSConverter` to store only unique palettes per mode
