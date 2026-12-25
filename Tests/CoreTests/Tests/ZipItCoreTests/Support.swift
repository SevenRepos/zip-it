import Foundation
import XCTest
@testable import ZipItCore

class CoreTestCase: XCTestCase {
    var dir: URL!
    let fm = FileManager.default

    override func setUpWithError() throws {
        dir = fm.temporaryDirectory.appendingPathComponent("CoreTests-\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: dir, withIntermediateDirectories: true)
        Disk.availableOverride = nil
    }

    override func tearDown() {
        Disk.availableOverride = nil
        try? fm.removeItem(at: dir)
    }

    func path(_ name: String) -> URL { dir.appendingPathComponent(name) }

    @discardableResult
    func write(_ name: String, _ data: Data) throws -> URL {
        let url = path(name)
        try fm.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try data.write(to: url)
        return url
    }

    /// Runs a tool and returns its output; fails the test on a bad exit.
    @discardableResult
    func run(_ tool: String, _ arguments: [String], in directory: URL? = nil,
             file: StaticString = #filePath, line: UInt = #line) throws -> String {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/env")
        process.arguments = [tool] + arguments
        process.currentDirectoryURL = directory ?? dir
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = pipe
        try process.run()
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        let text = String(decoding: data, as: UTF8.self)
        XCTAssertEqual(process.terminationStatus, 0, "\(tool) failed: \(text)", file: file, line: line)
        return text
    }

    func python(_ script: String, _ arguments: [String] = []) throws {
        try run("python3", ["-I", "-c", script] + arguments)
    }

    /// Relative path -> contents (nil for a directory).
    func snapshot(_ root: URL) throws -> [String: Data?] {
        var result: [String: Data?] = [:]
        for relative in try fm.subpathsOfDirectory(atPath: root.path) {
            let url = root.appendingPathComponent(relative)
            let value: Data? = FileInfo.isDirectory(url) ? nil : try Data(contentsOf: url)
            result.updateValue(value, forKey: relative.precomposedStringWithCanonicalMapping)
        }
        return result
    }

    func noise(_ count: Int, seed: UInt64 = 1) -> Data {
        var state = seed
        return Data((0..<count).map { _ in
            state = state &* 6_364_136_223_846_793_005 &+ 1
            return UInt8(truncatingIfNeeded: state >> 33)
        })
    }

    /// A tree with the awkward cases: nesting, empty things, unicode, long names.
    func makeTree() throws -> URL {
        let root = path("Tree")
        try write("Tree/a.txt", Data("hello\n".utf8))
        try write("Tree/empty.bin", Data())
        try write("Tree/sub/deeper/b.bin", noise(300_000))
        try write("Tree/sub/Ünïcødé 日本語.txt", Data("unicode".utf8))
        try write("Tree/sub/" + String(repeating: "n", count: 180) + ".txt", Data("long".utf8))
        try write("Tree/.hidden", Data("h".utf8))
        try fm.createDirectory(at: path("Tree/emptydir"), withIntermediateDirectories: true)
        return root
    }

    func extract(_ archive: URL) throws -> Unzipper.Extracted {
        try Unzipper.extract(archive, into: path("out"))
    }

    func assertFails(_ archive: URL, _ expected: ArchiveError? = nil,
                     file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertThrowsError(try extract(archive), file: file, line: line) { error in
            if let expected { XCTAssertEqual(error as? ArchiveError, expected, file: file, line: line) }
        }
        let left = (try? fm.contentsOfDirectory(atPath: path("out").path)) ?? []
        XCTAssertEqual(left, [], "partial output left behind", file: file, line: line)
    }
}
