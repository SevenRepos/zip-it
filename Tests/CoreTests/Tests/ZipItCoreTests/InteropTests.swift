import Foundation
import XCTest
@testable import ZipItCore

/// Against system zip, tar, gzip, xz and Python, both directions.
final class InteropTests: CoreTestCase {
    func testSystemToolsReadOurArchives() throws {
        let tree = try makeTree()
        for (format, flag) in [(ArchiveFormat.tar, "-xf"), (.tarGz, "-xzf"), (.tarXz, "-xJf")] {
            let archive = try Zipper.makeArchive(from: [tree], name: "Tree", format: format, in: path("zips"))
            let gnu = path("gnu-\(format.rawValue)")
            try fm.createDirectory(at: gnu, withIntermediateDirectories: true)
            try run("tar", [flag, archive.path, "-C", gnu.path])
            XCTAssertEqual(try snapshot(gnu.appendingPathComponent("Tree")), try snapshot(tree), "GNU tar \(format.title)")

            let py = path("py-\(format.rawValue)")
            try python("import sys,tarfile; tarfile.open(sys.argv[1]).extractall(sys.argv[2], filter='data')",
                       [archive.path, py.path])
            XCTAssertEqual(try snapshot(py.appendingPathComponent("Tree")), try snapshot(tree), "tarfile \(format.title)")
        }
    }

    func testReadsSystemTar() throws {
        let tree = try makeTree()
        for (name, arguments) in [("g.tar", ["--format=gnu", "-cf"]), ("p.tar", ["--format=posix", "-cf"]),
                                  ("u.tar.gz", ["--format=gnu", "-czf"]), ("x.tar.xz", ["--format=posix", "-cJf"]),
                                  ("t.tgz", ["-czf"])] {
            try run("tar", arguments + [path(name).path, "Tree"])
            let result = try extract(path(name))
            XCTAssertEqual(try snapshot(result.folder.appendingPathComponent("Tree")), try snapshot(tree), name)
        }
    }

    func testReadsUstarPrefixAndBase256() throws {
        let long = String(repeating: "d", count: 90) + "/" + String(repeating: "f", count: 90)
        try write("src/" + long, Data("deep".utf8))
        try run("tar", ["--format=ustar", "-cf", path("u.tar").path, "-C", path("src").path,
                        String(repeating: "d", count: 90)])
        let result = try extract(path("u.tar"))
        XCTAssertEqual(try Data(contentsOf: result.folder.appendingPathComponent(long)),
                       Data("deep".utf8))

        var block = TarWriter.block(name: "b256", mode: 0o644, size: 0, mtime: 0, flag: "0", link: "")
        block[124] = 0x80
        for index in 125..<135 { block[index] = 0 }
        block[135] = 3
        block.replaceSubrange(148..<156, with: Array(repeating: 32, count: 8))
        let sum = block.reduce(0) { $0 + Int($1) }
        let digits = String(sum, radix: 8)
        block.replaceSubrange(148..<156, with: Array((String(repeating: "0", count: 6 - digits.count) + digits).utf8) + [0, 32])
        var data = block + Array("abc".utf8) + [UInt8](repeating: 0, count: 509 + 1024)
        try write("b.tar", Data(data))
        XCTAssertEqual(try Data(contentsOf: extract(path("b.tar")).folder.appendingPathComponent("b256")), Data("abc".utf8))
        data[0] ^= 1 // checksum no longer matches
        try fm.removeItem(at: path("out"))
        try write("bad.tar", Data(data))
        assertFails(path("bad.tar"))
    }

    func testHugeSizeUsesPaxRecord() throws {
        var out: [UInt8] = []
        let writer = TarWriter(sink: { out += $0 })
        try write("small", Data("s".utf8))
        try writer.add(path: path("small").path, name: String(repeating: "é", count: 80))
        XCTAssertEqual(out[156], UInt8(ascii: "x"))
        XCTAssertTrue(String(decoding: out[512..<1024], as: UTF8.self).contains(" path="))
    }

    func testReadsSystemZip() throws {
        let tree = try makeTree()
        for (name, options) in [("deflate.zip", ["-r"]), ("stored.zip", ["-r", "-0"]), ("zip64.zip", ["-r", "-fz"])] {
            try run("zip", options + [path(name).path, "Tree"])
            let result = try extract(path(name))
            XCTAssertEqual(try snapshot(result.folder.appendingPathComponent("Tree")), try snapshot(tree), name)
        }
        // Streamed to a pipe: sizes live in data descriptors.
        try run("sh", ["-c", "zip -q -r - Tree | cat > piped.zip"])
        XCTAssertEqual(try snapshot(extract(path("piped.zip")).folder.appendingPathComponent("Tree")), try snapshot(tree))
    }

    func testReadsPythonZip() throws {
        try python("""
        import sys, zipfile
        with zipfile.ZipFile(sys.argv[1], 'w') as z:
            z.writestr('top/stored.txt', 'stored', compress_type=zipfile.ZIP_STORED)
            z.writestr('top/deflated.txt', 'd' * 100000, compress_type=zipfile.ZIP_DEFLATED)
            z.writestr('top/ünï 日本.txt', 'u')
            z.writestr('top/empty/', '')
            z.writestr('top/nothing', '')
            z.writestr('__MACOSX/top/._stored.txt', 'junk')
            z.writestr('top/._deflated.txt', 'junk')
            with z.open('top/sixtyfour.txt', 'w', force_zip64=True) as f:
                f.write(b'64')
        """, [path("p.zip").path])
        let result = try extract(path("p.zip"))
        XCTAssertEqual(result.folder.lastPathComponent, "p")
        XCTAssertEqual(Set(try snapshot(result.folder.appendingPathComponent("top")).keys),
                       ["stored.txt", "deflated.txt", "ünï 日本.txt", "empty", "nothing", "sixtyfour.txt"])
    }

    func testZip64EndRecordWithManyEntries() throws {
        try python("""
        import sys, zipfile
        with zipfile.ZipFile(sys.argv[1], 'w') as z:
            for i in range(66000):
                z.writestr('many/%d' % i, '')
        """, [path("many.zip").path])
        XCTAssertEqual(try extract(path("many.zip")).fileCount, 66000)
    }

    func testCP437Names() throws {
        try python("""
        import sys, zipfile
        with zipfile.ZipFile(sys.argv[1], 'w') as z:
            z.writestr('cafX.txt', 'x')
        data = open(sys.argv[1], 'rb').read().replace(b'cafX', b'caf' + bytes([0x82]))
        open(sys.argv[1], 'wb').write(data)
        """, [path("dos.zip").path])
        let result = try extract(path("dos.zip"))
        XCTAssertEqual(Array(try snapshot(result.folder).keys), ["café.txt"])
    }

    func testDetectionByContentNotName() throws {
        try write("app/Info", Data("i".utf8))
        try run("zip", ["-r", "-q", path("game.ipa").path, "app"])
        XCTAssertEqual(try Unzipper.detect(path("game.ipa")), .zip)
        var prefixed = Data("#!/bin/sh\nexit\n".utf8)
        prefixed += try Data(contentsOf: path("game.ipa"))
        try write("self.jar", prefixed)
        XCTAssertEqual(try snapshot(extract(path("self.jar")).folder)["app/Info"], Data("i".utf8))
    }

    func testPlainGzipAndXz() throws {
        let body = noise(500_000)
        try write("notes.txt", body)
        try run("gzip", ["-k", "notes.txt"])
        try run("xz", ["-k", "notes.txt"])
        for name in ["notes.txt.gz", "notes.txt.xz"] {
            let result = try extract(path(name))
            XCTAssertTrue(result.folder.lastPathComponent.hasPrefix("notes"))
            XCTAssertEqual(try Data(contentsOf: result.folder.appendingPathComponent("notes.txt")), body, name)
        }
        // Concatenated gzip members are one stream.
        try run("sh", ["-c", "cat notes.txt.gz notes.txt.gz > twice.gz"])
        XCTAssertEqual(try Data(contentsOf: extract(path("twice.gz")).folder.appendingPathComponent("twice")), body + body)
    }
}
