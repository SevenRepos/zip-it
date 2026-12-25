import Foundation
import XCTest
@testable import ZipItCore

final class RoundTripTests: CoreTestCase {
    let formats: [ArchiveFormat] = [.tar, .tarGz, .tarXz]

    func testSupportedFormats() {
        XCTAssertEqual(ArchiveFormat.available(inExtension: false), [.tarGz, .tarXz, .tar])
        XCTAssertFalse(ArchiveFormat.available(inExtension: true).contains(.tarXz))
    }

    func testSingleFolderIsNotNestedTwice() throws {
        let tree = try makeTree()
        for format in formats {
            let archive = try Zipper.makeArchive(from: [tree], name: "Tree", format: format, in: path("zips"))
            XCTAssertEqual(archive.lastPathComponent, "Tree.\(format.fileExtension)")
            let result = try extract(archive)
            XCTAssertTrue(result.folder.lastPathComponent.hasPrefix("Tree"))
            XCTAssertEqual(try snapshot(result.folder), try snapshot(tree), format.title)
            XCTAssertEqual(result.skippedCount, 0)
            XCTAssertEqual(result.fileCount, 6)
        }
    }

    func testManyItemsGoInOneNamedFolderWithDuplicatesRenamed() throws {
        let first = try write("one/report.final.txt", Data("1".utf8))
        let second = try write("two/report.final.txt", Data("2".utf8))
        let archive = try Zipper.makeArchive(from: [first, second], name: "Bundle", format: .tarGz, in: path("zips"))
        let result = try extract(archive)
        XCTAssertEqual(result.folder.lastPathComponent, "Bundle")
        XCTAssertEqual(try fm.contentsOfDirectory(atPath: result.folder.path).sorted(),
                       ["report.final-2.txt", "report.final.txt"])
    }

    func testSingleFileAndOutputNameCollisions() throws {
        let file = try write("note.txt", Data("n".utf8))
        XCTAssertEqual(Zipper.defaultName(for: [file]), "note")
        let a = try Zipper.makeArchive(from: [file], name: "note", format: .tarGz, in: path("zips"))
        let b = try Zipper.makeArchive(from: [file], name: "note", format: .tarGz, in: path("zips"))
        XCTAssertEqual([a.lastPathComponent, b.lastPathComponent], ["note.tar.gz", "note-2.tar.gz"])
        let one = try extract(a)
        let two = try extract(a)
        XCTAssertEqual([one.folder.lastPathComponent, two.folder.lastPathComponent], ["note", "note-2"])
    }

    func testNamingRules() {
        XCTAssertEqual(Naming.baseName("x.tar.gz"), "x")
        XCTAssertEqual(Naming.baseName("x.TAR.XZ"), "x")
        XCTAssertEqual(Naming.baseName("v1.2", isDirectory: true), "v1.2")
        XCTAssertEqual(Naming.baseName(".env"), ".env")
        XCTAssertEqual(Naming.sanitize("../a/b:c"), "-a-b-c")
        XCTAssertEqual(Naming.sanitize("..."), "Archive")
        XCTAssertLessThanOrEqual(Naming.sanitize(String(repeating: "é", count: 500)).utf8.count, 180)
    }

    func testTempDirectoriesAreRemoved() throws {
        func leftovers() -> Set<String> {
            Set(((try? fm.contentsOfDirectory(atPath: fm.temporaryDirectory.path)) ?? []).filter { $0.hasPrefix("ZipIt") })
        }
        let before = leftovers()
        let file = try write("note.txt", Data("n".utf8))
        let archive = try Zipper.makeArchive(from: [file], name: "note", format: .tar, in: path("zips"))
        _ = try extract(archive)
        XCTAssertThrowsError(try Zipper.makeArchive(from: [path("missing")], name: "m", format: .tar, in: path("zips")))
        try fm.removeItem(at: path("out"))
        assertFails(file, .notAnArchive)
        XCTAssertEqual(leftovers(), before)
    }

    func testSweepRemovesOnlyOldZipItDirectories() throws {
        for name in ["ZipIt-old", "ZipIt-new", "other-old"] {
            try fm.createDirectory(at: path(name), withIntermediateDirectories: true)
        }
        let past = Date().addingTimeInterval(-3 * 24 * 3600)
        for name in ["ZipIt-old", "other-old"] {
            try fm.setAttributes([.modificationDate: past], ofItemAtPath: path(name).path)
        }
        Workspace.sweep(in: dir)
        XCTAssertEqual(try fm.contentsOfDirectory(atPath: dir.path).sorted(), ["ZipIt-new", "other-old"])
    }

    func testSweepClearsOldPickerCopies() throws {
        try write("app.id-Inbox/old.txt", Data())
        try write("app.id-Inbox/new.txt", Data())
        try fm.setAttributes([.modificationDate: Date().addingTimeInterval(-3 * 24 * 3600)],
                             ofItemAtPath: path("app.id-Inbox/old.txt").path)
        Workspace.sweep(in: dir)
        XCTAssertEqual(try fm.contentsOfDirectory(atPath: path("app.id-Inbox").path), ["new.txt"])
    }

    func testDiscardOnlyRemovesCopiesInTemp() throws {
        let copy = try write("tmp/app.id-Inbox/a", Data())
        let original = try write("Documents/b", Data())
        try fm.createSymbolicLink(at: path("tmp/link"), withDestinationURL: original)
        Workspace.discardCopies([copy, original, path("tmp/link"), path("tmp/../Documents/b"), path("tmp")],
                                inside: path("tmp"))
        XCTAssertFalse(fm.fileExists(atPath: copy.path))
        XCTAssertTrue(fm.fileExists(atPath: original.path))
        XCTAssertTrue(fm.fileExists(atPath: path("tmp").path))
    }

    func testNotEnoughSpace() throws {
        let file = try write("big.bin", noise(100_000))
        let archive = try Zipper.makeArchive(from: [file], name: "big", format: .tarGz, in: path("zips"))
        Disk.availableOverride = 1_000_000
        XCTAssertThrowsError(try Zipper.makeArchive(from: [file], name: "x", format: .tarGz, in: path("zips"))) {
            XCTAssertEqual($0 as? ArchiveError, .notEnoughSpace)
        }
        assertFails(archive, .notEnoughSpace)
    }
}

final class ResultTests: CoreTestCase {
    func testRenameKeepsCompoundExtension() throws {
        let file = try write("x.tar.gz", Data("x".utf8))
        let renamed = Naming.rename(file, to: "photos")
        XCTAssertEqual(renamed.lastPathComponent, "photos.tar.gz")
        XCTAssertEqual(Naming.rename(renamed, to: "trip.tar.gz").lastPathComponent, "trip.tar.gz")
        try write("taken.tar.gz", Data())
        XCTAssertEqual(Naming.rename(path("trip.tar.gz"), to: "taken").lastPathComponent, "taken-2.tar.gz")
        XCTAssertEqual(Naming.rename(path("taken-2.tar.gz"), to: "  ").lastPathComponent, "taken-2.tar.gz")
        XCTAssertEqual(Naming.rename(path("taken-2.tar.gz"), to: "Taken-2").lastPathComponent, "Taken-2.tar.gz")
        try fm.createDirectory(at: path("v1.2"), withIntermediateDirectories: true)
        XCTAssertEqual(Naming.rename(path("v1.2"), to: "v2.0").lastPathComponent, "v2.0")
    }

    func testPlacedFolderGetsCurrentDate() throws {
        // What Apple Archive extraction leaves: a folder with its old date.
        try write("root/Old/a", Data())
        let past = Date(timeIntervalSince1970: 1_000_000_000)
        try fm.setAttributes([.modificationDate: past], ofItemAtPath: path("root/Old").path)
        let folder = try Unzipper.place(path("root"), name: "old", skipped: 0, in: path("out"))
        XCTAssertEqual(folder.lastPathComponent, "old")
        XCTAssertEqual(try fm.contentsOfDirectory(atPath: folder.path), ["a"])
        let modified = try XCTUnwrap(fm.attributesOfItem(atPath: folder.path)[.modificationDate] as? Date)
        XCTAssertLessThan(abs(modified.timeIntervalSinceNow), 60)
    }

    func testShareItems() throws {
        try write("flat/a", Data())
        try write("flat/b", Data())
        XCTAssertEqual(Unzipper.shareItems(for: [path("flat")]).map(\.lastPathComponent), ["a", "b"])
        try write("nested/sub/a", Data())
        XCTAssertEqual(Unzipper.shareItems(for: [path("nested")]), [path("nested")])
        for index in 0..<51 { try write("many/\(index)", Data()) }
        XCTAssertEqual(Unzipper.shareItems(for: [path("many")]), [path("many")])
    }
}

final class LayoutTests: CoreTestCase {
    private func unzip(_ archive: String) throws -> (name: String, items: Set<String>) {
        let folder = try extract(path(archive)).folder
        return (folder.lastPathComponent, Set(try snapshot(folder).keys))
    }

    func testIpaKeepsPayloadInsideArchiveNamedFolder() throws {
        try write("Payload/App.app/Info", Data("i".utf8))
        try run("zip", ["-q", "-r", "Ascend-unsigned 2.ipa", "Payload"])
        var result = try unzip("Ascend-unsigned 2.ipa")
        XCTAssertEqual(result.name, "Ascend-unsigned 2")
        XCTAssertEqual(result.items, ["Payload", "Payload/App.app", "Payload/App.app/Info"])
        result = try unzip("Ascend-unsigned 2.ipa")
        XCTAssertEqual(result.name, "Ascend-unsigned 2-2")
    }

    func testSameNameSingleFolderIsNotDoubled() throws {
        try write("Photos/a", Data())
        try run("zip", ["-q", "-r", "photos.zip", "Photos"])
        let result = try unzip("photos.zip")
        XCTAssertEqual(result.name, "photos")
        XCTAssertEqual(result.items, ["a"])
    }

    func testCompoundExtensionsGiveTheBaseName() throws {
        try write("inner/a", Data())
        try run("tar", ["-czf", "backup.tar.gz", "inner"])
        try run("tar", ["-czf", "site.tgz", "inner"])
        for (archive, name) in [("backup.tar.gz", "backup"), ("site.tgz", "site")] {
            let result = try unzip(archive)
            XCTAssertEqual(result.name, name)
            XCTAssertEqual(result.items, ["inner", "inner/a"])
        }
    }

    func testSingleFileNamedLikeTheArchiveStaysInAFolder() throws {
        try write("note", Data())
        try run("zip", ["-q", "note.zip", "note"])
        let result = try unzip("note.zip")
        XCTAssertEqual(result.name, "note")
        XCTAssertEqual(result.items, ["note"])
    }
}
