import Foundation
import XCTest
@testable import ZipItCore

final class HostileTests: CoreTestCase {
    func testTraversalAndAbsolutePathsStayInside() throws {
        try python("""
        import sys, zipfile
        with zipfile.ZipFile(sys.argv[1], 'w') as z:
            z.writestr('../evil.txt', 'x')
            z.writestr('a/../../evil2.txt', 'x')
            z.writestr('..\\\\evil3.txt', 'x')
            z.writestr('/abs.txt', 'x')
            z.writestr('ok/fine.txt', 'x')
        """, [path("t.zip").path])
        let result = try extract(path("t.zip"))
        XCTAssertEqual(result.skippedCount, 3)
        XCTAssertEqual(Set(try snapshot(result.folder).keys), ["abs.txt", "ok", "ok/fine.txt"])
        XCTAssertFalse(fm.fileExists(atPath: path("evil.txt").path))
        XCTAssertEqual(try fm.contentsOfDirectory(atPath: path("out").path), ["t"])
    }

    func testLinksAreNeverWritten() throws {
        try python("""
        import sys, tarfile, io, zipfile
        with tarfile.open(sys.argv[1], 'w') as t:
            for name, kind in (('sym', tarfile.SYMTYPE), ('hard', tarfile.LNKTYPE), ('fifo', tarfile.FIFOTYPE), ('dev', tarfile.CHRTYPE)):
                i = tarfile.TarInfo(name); i.type = kind; i.linkname = '/etc/passwd'; t.addfile(i)
            i = tarfile.TarInfo('real'); i.size = 1; t.addfile(i, io.BytesIO(b'r'))
        with zipfile.ZipFile(sys.argv[2], 'w') as z:
            i = zipfile.ZipInfo('sym'); i.create_system = 3; i.external_attr = 0o120777 << 16
            z.writestr(i, '/etc')
            z.writestr('sym/passwd', 'x')
        """, [path("l.tar").path, path("l.zip").path])
        let tar = try extract(path("l.tar"))
        XCTAssertEqual(tar.skippedCount, 4)
        XCTAssertEqual(Array(try snapshot(tar.folder).keys), ["real"])
        let zip = try extract(path("l.zip"))
        XCTAssertEqual(zip.skippedCount, 1)
        XCTAssertTrue(FileInfo.isDirectory(zip.folder))
        XCTAssertEqual(try Data(contentsOf: zip.folder.appendingPathComponent("sym/passwd")), Data("x".utf8))
    }

    func testFileAndFolderNameClash() throws {
        try python("""
        import sys, zipfile
        with zipfile.ZipFile(sys.argv[1], 'w') as z:
            z.writestr('r/a', 'file')
            z.writestr('r/a/b', 'inside')
            z.writestr('r/c', '1')
            z.writestr('r/c', '2')
        """, [path("c.zip").path])
        let result = try extract(path("c.zip"))
        XCTAssertEqual(Set(try snapshot(result.folder).keys), ["r", "r/a", "r/a-2", "r/a-2/b", "r/c", "r/c-2"])
    }

    func testRemoveLinks() throws {
        try write("tree/f", Data())
        try fm.createSymbolicLink(atPath: path("tree/l").path, withDestinationPath: "/etc")
        XCTAssertEqual(Unzipper.removeLinks(in: path("tree")), 1)
        XCTAssertEqual(try fm.contentsOfDirectory(atPath: path("tree").path), ["f"])
    }

    func testEncryptedAndUnsupported() throws {
        try write("s.txt", Data("secret".utf8))
        try run("zip", ["-q", "-P", "pw", "enc.zip", "s.txt"])
        assertFails(path("enc.zip"), .passwordProtected)
        try python("""
        import sys, zipfile
        with zipfile.ZipFile(sys.argv[1], 'w', compression=zipfile.ZIP_BZIP2) as z:
            z.writestr('a', 'aaaa')
        """, [path("bz.zip").path])
        assertFails(path("bz.zip"), .unsupportedZipMethod(12))
        try write("a.rar", Data("Rar!\u{1a}\u{07}\u{00}rest".utf8))
        assertFails(path("a.rar"), .unsupportedFormat("RAR"))
        try write("a.7z", Data([0x37, 0x7a, 0xbc, 0xaf, 0x27, 0x1c, 0, 4]))
        assertFails(path("a.7z"), .unsupportedFormat("7z"))
        try write("a.bz2", Data("BZh91AY&SY".utf8))
        assertFails(path("a.bz2"), .unsupportedFormat("bzip2"))
        try write("plain.zip", Data("just text".utf8))
        assertFails(path("plain.zip"), .notAnArchive)
        try write("zero", Data())
        assertFails(path("zero"), .notAnArchive)
        XCTAssertTrue(Unzipper.isArchive(path("enc.zip")))
        XCTAssertTrue(Unzipper.isArchive(path("a.rar")))
        XCTAssertFalse(Unzipper.isArchive(path("s.txt")))
        try python("import sys,zipfile; zipfile.ZipFile(sys.argv[1],'w').close()", [path("none.zip").path])
        assertFails(path("none.zip"), .emptyArchive)
    }

    func testCorruptCRCAndLyingSizes() throws {
        try python("""
        import sys, zipfile, struct
        with zipfile.ZipFile(sys.argv[1], 'w') as z:
            z.writestr('a.txt', 'HELLOWORLD')
        d = bytearray(open(sys.argv[1], 'rb').read())
        bad = bytearray(d); bad[bad.index(b'HELLO')] ^= 1
        open(sys.argv[2], 'wb').write(bad)
        with zipfile.ZipFile(sys.argv[3], 'w', zipfile.ZIP_DEFLATED) as z:
            z.writestr('bomb', b'0' * 1000000)
        d = bytearray(open(sys.argv[3], 'rb').read())
        c = d.index(b'PK\\x01\\x02'); d[c+24:c+28] = struct.pack('<I', 10)
        open(sys.argv[3], 'wb').write(d)
        """, [path("ok.zip").path, path("crc.zip").path, path("lie.zip").path])
        assertFails(path("crc.zip"), .corrupt("checksum mismatch"))
        assertFails(path("lie.zip"), .corrupt("a file is larger than declared"))
    }

    private func samples() throws -> [URL] {
        try write("S/a.txt", Data(String(repeating: "abc ", count: 500).utf8))
        try write("S/sub/b.bin", noise(2000))
        try run("zip", ["-q", "-r", "s.zip", "S"])
        try run("zip", ["-q", "-r", "-fz", "s64.zip", "S"])
        try run("tar", ["--format=posix", "-cf", "s.tar", "S"])
        try run("tar", ["-czf", "s.tar.gz", "S"])
        try run("tar", ["-cJf", "s.tar.xz", "S"])
        try run("gzip", ["-k", "S/a.txt"])
        return ["s.zip", "s64.zip", "s.tar", "s.tar.gz", "s.tar.xz", "S/a.txt.gz"].map(path)
    }

    func testTruncationAtManyOffsets() throws {
        for sample in try samples() {
            let data = try Data(contentsOf: sample)
            // Tar is complete once its end marker is present, padding may go.
            let limit = sample.pathExtension == "tar"
                ? (data.lastIndex { $0 != 0 }! / 512 + 1) * 512 + 511
                : data.count - 1
            var cuts = Set((0..<60).map { $0 * limit / 60 })
            cuts.formUnion([1, 3, 4, 30, 511, 512, 513, limit - 21, limit - 8, limit - 1, limit])
            for cut in cuts.sorted() where cut >= 0 && cut <= limit {
                let file = try write("cut/" + sample.lastPathComponent, data.prefix(cut))
                XCTAssertThrowsError(try extract(file), "\(sample.lastPathComponent) cut at \(cut)")
            }
        }
        XCTAssertEqual((try? fm.contentsOfDirectory(atPath: path("out").path)) ?? [], [])
    }

    func testRandomByteFuzzDoesNotCrash() throws {
        var state: UInt64 = 12345
        func random(_ bound: Int) -> Int {
            state = state &* 6_364_136_223_846_793_005 &+ 1
            return Int((state >> 33) % UInt64(bound))
        }
        var rounds = 0
        for sample in try samples() {
            let original = try Data(contentsOf: sample)
            for round in 0..<300 {
                var data = original
                for _ in 0...random(6) {
                    let at = random(data.count)
                    // Alternate single bytes with 0xFF runs that make huge lengths.
                    if round % 3 == 0 {
                        for index in at..<min(at + 8, data.count) { data[index] = 0xff }
                    } else {
                        data[at] = UInt8(random(256))
                    }
                }
                let file = try write("fuzz/" + sample.lastPathComponent, data)
                if let result = try? extract(file) { try fm.removeItem(at: result.folder) }
                rounds += 1
            }
        }
        for _ in 0..<200 {
            let magic: [[UInt8]] = [[0x50, 0x4b, 3, 4], [0x50, 0x4b, 5, 6], [0x1f, 0x8b, 8], [0xfd, 0x37, 0x7a, 0x58, 0x5a, 0]]
            let file = try write("fuzz/junk", Data(magic[random(4)]) + noise(random(3000), seed: state))
            _ = try? extract(file)
            rounds += 1
        }
        XCTAssertEqual(rounds, 2000)
        XCTAssertFalse(fm.fileExists(atPath: dir.deletingLastPathComponent().appendingPathComponent("S").path))
    }
}
