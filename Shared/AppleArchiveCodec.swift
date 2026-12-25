#if canImport(AppleArchive)
import AppleArchive
import Foundation
import System

/// .aar through Apple's own framework.
enum AppleArchiveCodec {
    private static func fail(_ what: String) -> ArchiveError {
        .failed("Apple Archive could not \(what).")
    }

    /// Packs the contents of `directory`, LZFSE compressed.
    static func pack(directory: URL, to output: URL) throws {
        // Closed in reverse order. A close can fail (disk full), so on
        // success they are closed with `try`.
        var closers: [() throws -> Void] = []
        defer { closers.reversed().forEach { try? $0() } }

        guard let file = ArchiveByteStream.fileStream(
            path: FilePath(output.path),
            mode: .writeOnly,
            options: [.create],
            permissions: FilePermissions(rawValue: 0o644)
        ) else { throw fail("create the file") }
        closers.append { try file.close() }
        guard let compressor = ArchiveByteStream.compressionStream(using: .lzfse, writingTo: file) else {
            throw fail("start compressing")
        }
        closers.append { try compressor.close() }
        guard let encoder = ArchiveStream.encodeStream(writingTo: compressor) else {
            throw fail("start encoding")
        }
        closers.append { try encoder.close() }
        guard let keys = ArchiveHeader.FieldKeySet("TYP,PAT,LNK,DAT,MOD,MTM") else {
            throw fail("describe files")
        }
        try encoder.writeDirectoryContents(archiveFrom: FilePath(directory.path), keySet: keys)
        while let close = closers.popLast() { try close() }
    }

    static func unpack(_ archive: URL, into directory: URL, compressed: Bool) throws {
        guard let file = ArchiveByteStream.fileStream(
            path: FilePath(archive.path),
            mode: .readOnly,
            options: [],
            permissions: FilePermissions(rawValue: 0o644)
        ) else { throw fail("open the file") }
        defer { try? file.close() }

        var decompressor: ArchiveByteStream?
        if compressed {
            guard let stream = ArchiveByteStream.decompressionStream(readingFrom: file) else {
                throw ArchiveError.corrupt("bad compressed data")
            }
            decompressor = stream
        }
        defer { try? decompressor?.close() }

        guard let decoder = ArchiveStream.decodeStream(readingFrom: decompressor ?? file) else {
            throw ArchiveError.corrupt("bad Apple Archive")
        }
        defer { try? decoder.close() }
        guard let extractor = ArchiveStream.extractStream(
            extractingTo: FilePath(directory.path),
            flags: [.ignoreOperationNotPermitted]
        ) else { throw fail("write files") }
        defer { try? extractor.close() }

        do {
            _ = try ArchiveStream.process(readingFrom: decoder, writingTo: extractor)
        } catch {
            throw ArchiveError.corrupt("Apple Archive could not be decoded")
        }
    }
}
#endif
