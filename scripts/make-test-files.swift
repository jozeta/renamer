#!/usr/bin/env swift
// Builds a folder of sample files for trying renamer by hand: every rename and duplicate scenario
// the app handles, including the awkward ones (Unicode forms, collisions, locked files, broken
// images, look-alike pictures, a crowd of near-identical screenshots).
// One list of scenarios reads best as one script.
// swiftlint:disable file_length
//
//   swift scripts/make-test-files.swift [folder]     (default: ~/Desktop/renamer-test-files)
//   open -a dist/renamer.app ~/Desktop/renamer-test-files
//
// Running it again rebuilds the folder. It only ever deletes a folder it made itself (marked with
// .renamer-test-files). Don't put it under /private or a temporary folder: renamer protects those.

import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

let marker = ".renamer-test-files"
let home = NSHomeDirectory()
let root = CommandLine.arguments.dropFirst().first.map { ($0 as NSString).expandingTildeInPath }
    ?? home + "/Desktop/renamer-test-files"

func fail(_ message: String) -> Never {
    FileHandle.standardError.write(Data("make-test-files: \(message)\n".utf8))
    exit(1)
}

func run(_ tool: String, _ arguments: [String]) {
    let process = Process()
    process.executableURL = URL(fileURLWithPath: tool)
    process.arguments = arguments
    do { try process.run() } catch { fail("couldn't run \(tool): \(error)") }
    process.waitUntilExit()
}

// MARK: - Start from an empty folder

let rootPath = (root as NSString).standardizingPath
guard rootPath != home, rootPath != "/", rootPath.split(separator: "/").count >= 3 else {
    fail("refusing to use \(rootPath)")
}
if FileManager.default.fileExists(atPath: rootPath) {
    guard FileManager.default.fileExists(atPath: rootPath + "/" + marker) else {
        fail("\(rootPath) exists and wasn't made by this script; choose another folder")
    }
    run("/usr/bin/chflags", ["-R", "nouchg", rootPath]) // locked files
    run("/bin/chmod", ["-R", "u+rwx", rootPath]) // read-only folder, unreadable file
    do { try FileManager.default.removeItem(atPath: rootPath) } catch { fail("couldn't clear \(rootPath): \(error)") }
}

// MARK: - Helpers (paths as strings: URL would decompose names to NFD)

func path(_ relative: String) -> String { rootPath + "/" + relative }

func folder(_ relative: String) {
    var current = rootPath
    if mkdir(current, 0o755) != 0 && errno != EEXIST { fail("mkdir \(current): \(String(cString: strerror(errno)))") }
    for part in relative.split(separator: "/") {
        current += "/" + part
        if mkdir(current, 0o755) != 0 && errno != EEXIST { fail("mkdir \(current): \(String(cString: strerror(errno)))") }
    }
}

/// Writes `data` with `open` on the exact name (NFC stays NFC, NFD stays NFD).
func file(_ relative: String, _ data: Data, modified: Date? = nil) {
    folder((relative as NSString).deletingLastPathComponent)
    let target = path(relative)
    let handle = open(target, O_WRONLY | O_CREAT | O_TRUNC, 0o644)
    guard handle >= 0 else { fail("open \(target): \(String(cString: strerror(errno)))") }
    data.withUnsafeBytes { buffer in
        var offset = 0
        while offset < buffer.count {
            let written = write(handle, buffer.baseAddress! + offset, buffer.count - offset)
            guard written > 0 else { fail("write \(target)") }
            offset += written
        }
    }
    close(handle)
    if let modified { setDates(relative, modified: modified) }
}

func file(_ relative: String, _ text: String, modified: Date? = nil) { file(relative, Data(text.utf8), modified: modified) }

func setDates(_ relative: String, modified: Date, created: Date? = nil) {
    var attributes: [FileAttributeKey: Any] = [.modificationDate: modified]
    if let created { attributes[.creationDate] = created }
    try? FileManager.default.setAttributes(attributes, ofItemAtPath: path(relative))
}

func date(_ text: String) -> Date {
    let formatter = DateFormatter()
    formatter.locale = Locale(identifier: "en_US_POSIX")
    formatter.dateFormat = "yyyy-MM-dd HH:mm"
    guard let parsed = formatter.date(from: text) else { fail("bad date \(text)") }
    return parsed
}

/// Bytes that are the same on every run.
func bytes(_ count: Int, seed: UInt64) -> Data {
    var state = seed &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
    var data = Data(count: count)
    data.withUnsafeMutableBytes { buffer in
        for index in 0..<count {
            state = state &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
            buffer[index] = UInt8(truncatingIfNeeded: state >> 33)
        }
    }
    return data
}

// MARK: - Pictures

struct Picture {
    var width = 1_200, height = 900
    var hue: CGFloat = 0.08 // sunset orange
    var disc = CGPoint(x: 0.62, y: 0.4)
    var brightness: CGFloat = 0
    var crop: CGFloat = 0 // share cut from each edge
    var stripes = false // a different scene altogether
    var blank = false // a near-empty screenshot
    var dot = 0 // moves one pixel in a blank screenshot, so its bytes differ
}

func render(_ picture: Picture) -> CGImage {
    let space = CGColorSpace(name: CGColorSpace.sRGB)!
    guard let context = CGContext(data: nil, width: picture.width, height: picture.height, bitsPerComponent: 8,
                                  bytesPerRow: 0, space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
    else { fail("no drawing context") }
    let size = CGSize(width: picture.width, height: picture.height)
    context.scaleBy(x: 1 / (1 - 2 * picture.crop), y: 1 / (1 - 2 * picture.crop))
    context.translateBy(x: -size.width * picture.crop, y: -size.height * picture.crop)
    func colour(_ hue: CGFloat, _ saturation: CGFloat, _ value: CGFloat) -> CGColor {
        let value = min(1, max(0, value + picture.brightness))
        // A smooth colour wheel: red, green and blue peak a third of a turn apart.
        let channels = [0, 1.0 / 3, 2.0 / 3].map { shift -> CGFloat in
            value * (1 - saturation + saturation * (cos(2 * .pi * (hue - shift)) + 1) / 2)
        }
        return CGColor(colorSpace: space, components: channels + [1])!
    }
    if picture.blank {
        context.setFillColor(colour(0, 0, 0.97))
        context.fill(CGRect(origin: .zero, size: size))
        context.setFillColor(colour(0, 0, 0.2))
        context.fill(CGRect(x: picture.dot % picture.width, y: picture.dot / picture.width, width: 1, height: 1))
    } else if picture.stripes {
        for band in 0..<12 {
            context.setFillColor(colour(CGFloat(band) / 12, 0.7, 0.85))
            context.fill(CGRect(x: CGFloat(band) * size.width / 12, y: 0, width: size.width / 12 + 1, height: size.height))
        }
    } else {
        let colours = [colour(picture.hue, 0.9, 0.95), colour(picture.hue + 0.6, 0.8, 0.35)]
        let gradient = CGGradient(colorsSpace: space, colors: colours as CFArray, locations: [0, 1])!
        context.drawLinearGradient(gradient, start: .zero, end: CGPoint(x: 0, y: size.height), options: [])
        context.setFillColor(colour(0.14, 0.6, 1))
        let radius = size.height * 0.18
        context.fillEllipse(in: CGRect(x: size.width * picture.disc.x - radius, y: size.height * picture.disc.y - radius,
                                       width: radius * 2, height: radius * 2))
        context.setFillColor(colour(picture.hue + 0.55, 0.5, 0.2))
        context.fill(CGRect(x: 0, y: 0, width: size.width, height: size.height * 0.22))
    }
    return context.makeImage()!
}

/// Saves a picture; `taken` and `camera` go into its EXIF and TIFF details.
func image(_ relative: String, _ picture: Picture = Picture(), type: UTType = .jpeg, taken: String? = nil,
           offset: String? = nil, camera: (String, String)? = nil, modified: Date? = nil) {
    folder((relative as NSString).deletingLastPathComponent)
    let data = NSMutableData()
    guard let destination = CGImageDestinationCreateWithData(data, type.identifier as CFString, 1, nil) else {
        fail("can't write \(type.identifier)")
    }
    var properties: [CFString: Any] = [kCGImageDestinationLossyCompressionQuality: 0.85]
    var exif: [CFString: Any] = [:]
    if let taken { exif[kCGImagePropertyExifDateTimeOriginal] = taken }
    if let offset { exif[kCGImagePropertyExifOffsetTimeOriginal] = offset }
    if !exif.isEmpty { properties[kCGImagePropertyExifDictionary] = exif }
    if let camera { properties[kCGImagePropertyTIFFDictionary] = [kCGImagePropertyTIFFMake: camera.0, kCGImagePropertyTIFFModel: camera.1] }
    CGImageDestinationAddImage(destination, render(picture), properties as CFDictionary)
    guard CGImageDestinationFinalize(destination) else { fail("couldn't encode \(relative)") }
    file(relative, data as Data, modified: modified)
}

// MARK: - 1 Rename

file(marker, "Made by scripts/make-test-files.swift; running it again deletes and rebuilds this folder.\n")

let basics = "1 Rename/Basics/"
for name in ["My Document.txt", "  leading spaces.txt", "trailing spaces  .txt", "double  spaced   name.txt",
             "UPPER CASE NAME.TXT", "lower case name.txt", "Title Case Name.txt", "MiXeD cAsE nAmE.txt",
             "snake_case_name.txt", "kebab-case-name.txt", "camelCaseName.txt", "dots.in.the.name.txt",
             "no extension", "archive.tar.gz", "Shouting Extension.JPG.txt", ".hidden file.txt",
             "brackets (round) [square] {curly}.txt", "symbols & and + plus # hash % percent.txt",
             "colon:shown as slash in Finder.txt", "tab\tinside.txt", "new\nline inside.txt",
             String(repeating: "very long name ", count: 15) + "end.txt"] {
    file(basics + name, "Sample file: \(name)\n")
}

let unicode = "1 Rename/Unicode/"
for name in ["Räksmörgås.txt", "Crème brûlée.txt", "naïve résumé.txt", "Ångström Øre Æble.txt", "Ελληνικά.txt",
             "日本語のファイル.txt", "Русский файл.txt", "مرحبا بالعالم.txt", "emoji 🎉 party 🐈.txt",
             "ﬁligature ﬂow.txt", "zero\u{200B}width space.txt", "non\u{00A0}breaking space.txt", "Straße.txt"] {
    file(unicode + name, "Sample file: \(name)\n")
}
// Same-looking names in the other Unicode form (APFS treats the two forms as one name, so separate folder).
file("1 Rename/Unicode decomposed (NFD)/cafe\u{301}.txt", "café written as e + combining accent\n")
file("1 Rename/Unicode decomposed (NFD)/A\u{30A}ngstro\u{308}m.txt", "Ångström, decomposed\n")
file("1 Rename/Unicode decomposed (NFD)/re\u{301}sume\u{301}.txt", "résumé, decomposed\n")

let numbers = "1 Rename/Numbers and natural sort/"
for name in ["track 1.txt", "track 2.txt", "track 9.txt", "track 10.txt", "track 11.txt", "track 100.txt",
             "file (1).txt", "file (2).txt", "file (10).txt", "001 intro.txt", "002 chapter.txt", "010 outro.txt",
             "v1.2.3 release notes.txt", "v1.10.0 release notes.txt", "2024-01-15 meeting.txt", "15.01.2024 möte.txt",
             "-5 below zero.txt"] {
    file(numbers + name, "Sample file: \(name)\n")
}

let collisions = "1 Rename/Collisions and swaps/"
for name in ["a1.txt", "a2.txt", "a3.txt", "Report.txt", "Report 2.txt", "swap-a.txt", "swap-b.txt",
             "case only.TXT", "name.txt", "name.md"] {
    file(collisions + name, "Sample file: \(name)\n")
}
file(collisions + "READ ME FIRST.txt", """
    Try: remove digits (a1/a2/a3 collide), swap “a” and “b” with a regular expression (a rename cycle),
    lower-case the extension of “case only.TXT” (a case-only rename), or remove the extension
    (name.txt and name.md collide).
    """)

let trip = "1 Rename/Folders/Trip/"
for (day, hue) in [("Day 1", 0.05), ("Day 2", 0.3), ("Day 3", 0.6)] {
    for shot in 1...3 {
        image(trip + "\(day)/DSC0\(shot).jpg", Picture(width: 640, height: 480, hue: hue + Double(shot) * 0.02,
                                                     disc: CGPoint(x: 0.2 * Double(shot), y: 0.5)))
    }
}
folder(trip + "Day 4 (empty)")

let exif = "1 Rename/Photos with EXIF/"
image(exif + "IMG_4821.jpg", Picture(hue: 0.02), taken: "2024:07:14 18:32:05", offset: "+02:00", camera: ("Canon", "EOS R6"))
image(exif + "IMG_4822.jpg", Picture(hue: 0.12, disc: CGPoint(x: 0.3, y: 0.6)), taken: "2024:07:14 18:40:51", offset: "+02:00",
      camera: ("Canon", "EOS R6"))
image(exif + "PXL_20231224_191502.jpg", Picture(hue: 0.55, stripes: true), taken: "2023:12:24 19:15:02", camera: ("Google", "Pixel 8"))
image(exif + "DSCF0001.jpg", Picture(hue: 0.35, disc: CGPoint(x: 0.8, y: 0.3)), taken: "2019:03:02 07:05:00", offset: "-05:00",
      camera: ("FUJIFILM", "X-T4"))
image(exif + "same second A.jpg", Picture(hue: 0.75), taken: "2022:05:01 12:00:00", camera: ("Apple", "iPhone 15 Pro"))
image(exif + "same second B.jpg", Picture(hue: 0.85), taken: "2022:05:01 12:00:00", camera: ("Apple", "iPhone 15 Pro"))
image(exif + "no EXIF at all.jpg", Picture(hue: 0.45, disc: CGPoint(x: 0.5, y: 0.5)))
image(exif + "zeroed date.jpg", Picture(hue: 0.95), taken: "0000:00:00 00:00:00", camera: ("Unknown", ""))
image(exif + "screenshot.png", Picture(width: 800, height: 500, hue: 0.6, stripes: true), type: .png)
image(exif + "phone photo.heic", Picture(hue: 0.18), type: .heic, taken: "2025:01:01 00:00:01", offset: "+01:00",
      camera: ("Apple", "iPhone 16"))

let dates = "1 Rename/Modification dates/"
for (name, when) in [("from 2001.txt", "2001-09-01 08:00"), ("from 2015.txt", "2015-06-30 23:59"),
                     ("new year 2024.txt", "2024-01-01 00:00"), ("leap day 2024.txt", "2024-02-29 12:00"),
                     ("in the future 2030.txt", "2030-01-01 09:00")] {
    file(dates + name, "Modified \(when)\n", modified: date(when))
}
setDates(dates + "from 2015.txt", modified: date("2015-06-30 23:59"), created: date("2010-01-01 10:00"))

let regex = "1 Rename/Regular expressions/"
for name in ["ID-12345-final.txt", "ID-987-draft.txt", "order_2024_0042.txt", "Invoice #771 (paid).txt",
             "John Smith - CV.txt", "Smith, John - letter.txt", "photo_2024-08-09_14-22-31.txt",
             String(repeating: "a", count: 40) + "-.txt"] {
    file(regex + name, "Sample file: \(name)\n")
}
file(regex + "READ ME FIRST.txt", """
    The file of forty a’s is for the time limit: the pattern ^(\\w+\\s?)*$ takes forever on it,
    and renamer stops it with “The regular expression takes too long”.
    Try extracting numbers with (\\d+), or swapping “Smith, John” to “John Smith” with (\\w+), (\\w+) → $2 $1.
    """)

let special = "1 Rename/Links and packages/"
file(special + "target.txt", "The file the links point to.\n")
_ = symlink("target.txt", path(special + "link to target.txt"))
_ = symlink("missing.txt", path(special + "broken link.txt"))
folder(special + "Folder")
file(special + "Folder/inside.txt", "A file inside a folder.\n")
_ = symlink("Folder", path(special + "link to folder"))
file(special + "Notes.rtfd/TXT.rtf", "{\\rtf1\\ansi A package: renamer treats it as one item.}\n")
file(special + "Plugin.bundle/Contents/Info.plist", "<?xml version=\"1.0\"?><plist version=\"1.0\"><dict/></plist>\n")

let failures = "1 Rename/Failures/"
file(failures + "locked file.txt", "Locked in Finder (Get Info → Locked): renaming it fails and is reported.\n")
run("/usr/bin/chflags", ["uchg", path(failures + "locked file.txt")])
file(failures + "fine to rename.txt", "Renames normally, next to the locked file.\n")
file(failures + "Read-only folder/can't rename me 1.txt", "The folder is read-only.\n")
file(failures + "Read-only folder/can't rename me 2.txt", "The folder is read-only.\n")
chmod(path(failures + "Read-only folder"), 0o555)

let insert = "1 Rename/Insert and pad/"
file(insert + "Season 2/Episode 1.txt", "Insert Folder Name (2 levels) gives \"Insert and pad - Season 2\".\n",
     modified: date("2022-05-14 09:30"))
file(insert + "Season 2/Episode 2.txt", "Pad Numbers: Episode 2 → Episode 02.\n", modified: date("2022-05-21 09:30"))
file(insert + "Season 2/Episode 10.txt", "Pad Numbers leaves numbers already long enough.\n",
     modified: date("2022-07-16 09:30"))
file(insert + "track 1 of 12.mp3", bytes(4_000, seed: 21))
file(insert + "track 7 of 12.mp3", bytes(4_000, seed: 22))
file(insert + "Report #3 (final), 2024 🎉.txt", "Remove by Kind: punctuation, symbols, emoji, digits.\n")
file(insert + "A very long name that goes on and on about a summer trip to the coast and back again.txt",
     "Shorten keeps the first characters.\n")
file(insert + "photo.JPEG", bytes(2_000, seed: 23))
file(insert + "notes.markdown", "Change Extension: .markdown → .md.\n")
file(insert + "no extension", "Change Extension adds one.\n")
image(insert + "IMG_2041.jpg", Picture(hue: 0.6), taken: "2023:08:12 18:45:00", camera: ("Canon", "Canon EOS R6"))
file(insert + "parseHTTPResponse.swift", "Case styles: snake_case gives parse_http_response.\n")
file(insert + "the lord of the rings.txt", "Smart Title Case: The Lord of the Rings.\n")

let collide = "1 Rename/Collisions to fix/"
for name in ["Beach.jpg", "beach.JPG", "BEACH.jpeg", "Beach (2).jpg", "summer.txt", "Summer.txt"] {
    file(collide + name, "Lowercase all, then If names collide → Add (2), (3) …: beach (2) is taken, so the next is (3).\n")
}

let conditions = "1 Rename/Numbering and conditions/"
for (index, name) in ["a.jpg", "b.txt", "c.jpg", "d.png", "e.txt", "f.jpg", "g.jpg"].enumerated() {
    file(conditions + name, bytes(1_000 + index * 500, seed: UInt64(300 + index)))
}
for page in [7, 8, 12] { file(conditions + String(format: "IMG_%04d.jpg", page), bytes(2_000, seed: UInt64(320 + page))) }
file(conditions + "chapter 2 part 3.txt", "Renumber the second number (block 2), or the last.\n")
file(conditions + "READ ME.txt", """
    Number with Only for some files → Kind is Images: a_001, b, c_002 …
    Number style a b c or I II III; Use each number 2 times; Start again after 3 numbers.
    Renumber + 100 on IMG_0007 gives IMG_0107 (digits kept).
    """)

// MARK: - 2 Duplicates

let identical = "2 Duplicates/Identical/"
let archive = bytes(300_000, seed: 1)
file(identical + "Downloads/holiday.zip", archive)
file(identical + "Desktop/holiday copy.zip", archive)
file(identical + "Backup/holiday (backup).zip", archive)
file(identical + "Backup/Old/holiday.zip", archive)
let letter = "Dear Sam,\nThe same letter in three places.\n"
file(identical + "Documents/letter.txt", letter, modified: date("2020-03-01 10:00"))
file(identical + "Desktop/letter.txt", letter, modified: date("2023-03-01 10:00"))
file(identical + "Backup/letter old.txt", letter, modified: date("2018-03-01 10:00"))
image(identical + "Photos/beach.jpg", Picture(hue: 0.5, disc: CGPoint(x: 0.3, y: 0.7)))
try? FileManager.default.copyItem(atPath: path(identical + "Photos/beach.jpg"), toPath: path(identical + "Desktop/beach copy.jpg"))
// A hard link (the same file twice) and an APFS clone (shares storage until changed).
_ = link(path(identical + "Documents/letter.txt"), path(identical + "Documents/letter (hard link).txt"))
run("/bin/cp", ["-c", path(identical + "Downloads/holiday.zip"), path(identical + "Downloads/holiday (clone).zip")])

let nearMisses = "2 Duplicates/Near misses (not identical)/"
var big = bytes(2_000_000, seed: 2)
file(nearMisses + "video part.bin", big)
big[big.count - 1] ^= 0xFF
file(nearMisses + "video part, last byte differs.bin", big)
var other = bytes(2_000_000, seed: 2)
other[0] ^= 0xFF
file(nearMisses + "video part, first byte differs.bin", other)
file(nearMisses + "same size A.txt", "AAAAAAAAAA\n")
file(nearMisses + "same size B.txt", "BBBBBBBBBB\n")

let large = "2 Duplicates/Large files/"
let movie = bytes(25_000_000, seed: 3)
file(large + "Movie.mov", movie)
file(large + "Archive/Movie (2).mov", movie)

let empty = "2 Duplicates/Empty files (skipped)/"
for name in ["empty 1.txt", "empty 2.txt", "empty.log", "placeholder"] { file(empty + name, Data()) }

let visual = "2 Duplicates/Visually similar/"
image(visual + "Sunset.jpg", Picture(width: 1_600, height: 1_200))
image(visual + "Sunset small.jpg", Picture(width: 400, height: 300))
image(visual + "Sunset.png", Picture(width: 1_000, height: 750), type: .png)
image(visual + "Sunset brighter.jpg", Picture(brightness: 0.06))
image(visual + "Sunset cropped.jpg", Picture(crop: 0.03))
image(visual + "Sunset with camera details.jpg", Picture(width: 1_600, height: 1_200), taken: "2021:08:20 20:41:00",
      camera: ("Nikon", "Z 6"))
image(visual + "Mountain lake.jpg", Picture(hue: 0.55, disc: CGPoint(x: 0.2, y: 0.75)))
image(visual + "Mountain lake small.jpg", Picture(width: 300, height: 225, hue: 0.55, disc: CGPoint(x: 0.2, y: 0.75)))
image(visual + "Stripes (different picture).jpg", Picture(stripes: true))
file(visual + "logo.svg", #"<svg xmlns="http://www.w3.org/2000/svg" width="64" height="64"><circle cx="32" cy="32" r="28"/></svg>"#)

let crowded = "2 Duplicates/Crowded screenshots/"
for shot in 1...60 {
    image(crowded + String(format: "Screenshot 2024-05-%02d at 10.%02d.png", shot % 28 + 1, shot),
          Picture(width: 320, height: 200, blank: true, dot: shot * 97), type: .png)
}

let related = "2 Duplicates/Likely related names/"
for (index, name) in ["Budget 2024.xlsx", "Budget 2024 (1).xlsx", "Budget 2024 copy.xlsx", "Budget 2024 final.xlsx",
                      "Thesis draft.docx", "Thesis draft v2.docx", "Thesis draft FINAL.docx",
                      "Holiday Plan.pages", "holiday-plan.pages"].enumerated() {
    file(related + name, bytes(5_000 + index * 37, seed: UInt64(100 + index)))
}
for page in 1...5 { file(related + String(format: "scan_%03d.pdf", page), bytes(4_000, seed: UInt64(200 + page))) }
file(related + "READ ME FIRST.txt", "Different contents, related names. The numbered scans are a series and stay apart.\n")

let damaged = "2 Duplicates/Damaged and odd/"
file(damaged + "not really a picture.jpg", bytes(20_000, seed: 4))
image(damaged + "whole.jpg", Picture(hue: 0.25))
let whole = FileManager.default.contents(atPath: path(damaged + "whole.jpg")) ?? Data()
file(damaged + "truncated.jpg", whole.prefix(whole.count / 2))
file(damaged + "text with a picture name.png", "Just text.\n")
file(damaged + "unreadable.txt", "No one may read this file.\n")
file(damaged + "readable twin of unreadable.txt", "No one may read this file.\n")
chmod(path(damaged + "unreadable.txt"), 0o000)

file("2 Duplicates/.hidden duplicate of letter.txt", letter)

// Two folders to search together: lock Backup, tick Between folders only.
let backup = "2 Duplicates/Backup vs working/Backup/"
let working = "2 Duplicates/Backup vs working/Working/"
for index in 1...4 {
    let photo = bytes(60_000, seed: UInt64(400 + index))
    file(backup + "2019/photo \(index).jpg", photo)
    file(working + "Sorted/photo \(index) edited name.jpg", photo)
}
let twice = bytes(30_000, seed: 410)
file(working + "notes.pdf", twice)
file(working + "Old/notes.pdf", twice)   // a copy inside Working only: hidden by Between folders only
let catalogue = bytes(40_000, seed: 411)
file(backup + "Catalog.lrlibrary/Previews/preview.dat", catalogue)
file(working + "preview copy.dat", catalogue)   // the copy inside the Lightroom library is locked

// MARK: - Guide

file("READ ME.txt", """
    renamer test files (made by scripts/make-test-files.swift)

    1 Rename
      Basics                     spaces, case, dots, symbols, a tab and a newline in names, a 240-character name
      Unicode                    accents, Greek, Japanese, Cyrillic, Arabic, emoji, ligatures, invisible spaces
      Unicode decomposed (NFD)   names written as letter + combining accent (try the Unicode normalization step)
      Numbers and natural sort   track 1/2/10/100, file (1)/(10), dates in names
      Collisions and swaps       renames that would clash, a swap cycle, a case-only rename
      Folders/Trip               numbering per folder (Day 1–3), an empty folder
      Photos with EXIF           capture dates (with and without time zone), cameras, HEIC, PNG, none, a zeroed date
      Modification dates         2001 to 2030, one with an older creation date
      Regular expressions        names to extract from or reorder, and one that makes a bad pattern run away
      Links and packages         symbolic links (to a file, to a folder, broken), .rtfd and .bundle packages
      Failures                   a locked file and a read-only folder: renames fail per file and are reported
      Insert and pad             dates, folder names, random values and GUIDs to insert; numbers to pad;
                                 punctuation and emoji to remove; long names; extensions to change; case styles
      Collisions to fix          names that collide after Lowercase, one (2) already taken
      Numbering and conditions   jpg/txt/png to number only some of; IMG_ numbers to renumber

    2 Duplicates
      Identical                  the same zip, letter and photo in several folders, a hard link, an APFS clone
      Near misses                same size but different content (first or last byte): never identical
      Large files                a 25 MB file and its copy
      Empty files                skipped by the duplicate search
      Visually similar           one sunset in other sizes, formats, brightness, crop and details; a lake; a
                                 different picture; an SVG (not compared, not damaged)
      Crowded screenshots        60 near-blank screenshots: look-alikes past the 50-neighbour limit
      Likely related names       Budget/Thesis versions with different content; a numbered scan series
      Damaged and odd            random bytes named .jpg, a truncated JPEG, text named .png, an unreadable file
      .hidden duplicate          a hidden copy of the letter (shown only with hidden files included)
      Backup vs working          search both folders: lock Backup, tick Between folders only; a copy
                                 inside a Lightroom library (.lrlibrary) is always locked

    Run the script again to start over: it unlocks and deletes this folder first.
    """)

print("Made \(rootPath)")
