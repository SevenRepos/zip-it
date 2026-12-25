import Foundation
import XCTest
@testable import ZipItCore

/// A 300 MB file must never be held in memory.
final class MemoryTests: CoreTestCase {
    private func status(_ key: String) -> Int {
        let text = (try? String(contentsOfFile: "/proc/self/status", encoding: .utf8)) ?? ""
        let line = text.split(separator: "\n").first { $0.hasPrefix(key + ":") } ?? ""
        return Int(line.split(whereSeparator: { $0 == " " || $0 == "\t" }).dropFirst().first ?? "0") ?? 0
    }

    /// Peak resident memory added while `body` runs, in MB.
    private func peak(_ label: String, limit: Int, _ body: () throws -> Void) rethrows {
        try? "5".write(toFile: "/proc/self/clear_refs", atomically: false, encoding: .utf8)
        let before = status("VmRSS")
        let start = Date()
        try body()
        let added = (status("VmHWM") - before) / 1024
        print(String(format: "MEMORY %@: peak +%d MB (baseline %d MB), %.1f s",
                     label, added, before / 1024, Date().timeIntervalSince(start)))
        XCTAssertLessThan(added, limit, label)
    }

    func testLargeFileStaysBounded() throws {
        #if os(Linux)
        let size = 300 * 1024 * 1024
        let big = path("big.bin")
        XCTAssertTrue(fm.createFile(atPath: big.path, contents: nil))
        let handle = try FileHandle(forWritingTo: big)
        let block = noise(1 << 20)
        for _ in 0..<300 { try handle.write(contentsOf: block) }
        try handle.close()
        try run("zip", ["-q", "big.zip", "big.bin"])

        func check(_ archive: URL, _ label: String, limit: Int) throws {
            try peak("extract \(label)", limit: limit) {
                let result = try extract(archive)
                XCTAssertEqual(FileInfo.size(of: result.folder), Int64(size))
                try run("cmp", [big.path, result.folder.appendingPathComponent("big.bin").path])
                try fm.removeItem(at: result.folder)
            }
        }

        try check(path("big.zip"), "zip", limit: 60)
        for (format, limit) in [(ArchiveFormat.tar, 60), (.tarGz, 60), (.tarXz, 160)] {
            var archive: URL?
            try peak("create \(format.title)", limit: limit) {
                archive = try Zipper.makeArchive(from: [big], name: "big", format: format, in: path("zips"))
            }
            try check(archive!, format.title, limit: limit)
            try fm.removeItem(at: archive!)
        }
        #endif
    }
}
