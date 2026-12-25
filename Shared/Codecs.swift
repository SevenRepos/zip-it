import Foundation
import zlib
#if canImport(Compression)
import Compression
#endif

// MARK: - zlib (gzip and raw deflate)

/// Streaming inflate. `gzip` reads .gz (including concatenated members);
/// otherwise raw deflate as stored inside zip files.
final class InflateSource: ByteSource {
    private let input: ByteSource
    private let gzip: Bool
    private let stream = UnsafeMutablePointer<z_stream>.allocate(capacity: 1)
    private var pending: [UInt8] = []
    private var offset = 0
    private var inputEnded = false
    private var finished = false
    private var output = [UInt8](repeating: 0, count: streamChunkSize)

    init(_ input: ByteSource, gzip: Bool) throws {
        self.input = input
        self.gzip = gzip
        stream.initialize(to: z_stream())
        let status = inflateInit2_(stream, gzip ? 15 + 16 : -15, ZLIB_VERSION, Int32(MemoryLayout<z_stream>.size))
        guard status == Z_OK else {
            stream.deallocate()
            throw ArchiveError.failed("The decompressor could not start.")
        }
    }

    deinit {
        inflateEnd(stream)
        stream.deallocate()
    }

    private func refill() throws {
        guard offset == pending.count, !inputEnded else { return }
        pending = try input.next()
        offset = 0
        if pending.isEmpty { inputEnded = true }
    }

    func next() throws -> [UInt8] {
        while !finished {
            try Task.checkCancellation()
            try refill()
            var status: Int32 = Z_OK
            var consumed = 0
            var produced = 0
            let available = pending.count - offset
            let start = offset
            pending.withUnsafeMutableBufferPointer { source in
                output.withUnsafeMutableBufferPointer { target in
                    stream.pointee.next_in = source.baseAddress.map { $0 + start }
                    stream.pointee.avail_in = uInt(available)
                    stream.pointee.next_out = target.baseAddress
                    stream.pointee.avail_out = uInt(target.count)
                    status = inflate(stream, Z_NO_FLUSH)
                    consumed = available - Int(stream.pointee.avail_in)
                    produced = target.count - Int(stream.pointee.avail_out)
                }
            }
            offset += consumed
            if status == Z_STREAM_END {
                if gzip, try startsAnotherMember() {
                    inflateReset(stream)
                } else {
                    finished = true
                }
            } else if status != Z_OK && status != Z_BUF_ERROR {
                throw ArchiveError.corrupt("bad compressed data")
            } else if produced == 0 && consumed == 0 {
                if inputEnded { throw ArchiveError.truncated }
                if offset < pending.count { throw ArchiveError.corrupt("bad compressed data") }
            }
            if produced > 0 { return Array(output[0..<produced]) }
        }
        return []
    }

    /// Anything after a gzip member that is not another member is ignored.
    private func startsAnotherMember() throws -> Bool {
        var rest = Array(pending[offset...])
        while rest.count < 2 && !inputEnded {
            let more = try input.next()
            if more.isEmpty { inputEnded = true }
            rest += more
        }
        pending = rest
        offset = 0
        return rest.count >= 2 && rest[0] == 0x1f && rest[1] == 0x8b
    }
}

final class GzipWriter {
    private let sink: ByteSink
    private let stream = UnsafeMutablePointer<z_stream>.allocate(capacity: 1)
    private var output = [UInt8](repeating: 0, count: streamChunkSize)

    init(sink: @escaping ByteSink) throws {
        self.sink = sink
        stream.initialize(to: z_stream())
        let status = deflateInit2_(stream, Z_DEFAULT_COMPRESSION, Z_DEFLATED, 15 + 16, 8,
                                   Z_DEFAULT_STRATEGY, ZLIB_VERSION, Int32(MemoryLayout<z_stream>.size))
        guard status == Z_OK else {
            stream.deallocate()
            throw ArchiveError.failed("The compressor could not start.")
        }
    }

    deinit {
        deflateEnd(stream)
        stream.deallocate()
    }

    func write(_ bytes: [UInt8]) throws {
        try run(bytes, flush: Z_NO_FLUSH)
    }

    func finish() throws {
        try run([], flush: Z_FINISH)
    }

    private func run(_ bytes: [UInt8], flush: Int32) throws {
        var input = bytes
        try input.withUnsafeMutableBufferPointer { source in
            stream.pointee.next_in = source.baseAddress
            stream.pointee.avail_in = uInt(source.count)
            var status: Int32 = Z_OK
            var full = false
            repeat {
                var produced = 0
                output.withUnsafeMutableBufferPointer { target in
                    stream.pointee.next_out = target.baseAddress
                    stream.pointee.avail_out = uInt(target.count)
                    status = deflate(stream, flush)
                    produced = target.count - Int(stream.pointee.avail_out)
                }
                if status == Z_STREAM_ERROR { throw ArchiveError.failed("Compression failed.") }
                full = stream.pointee.avail_out == 0
                if produced > 0 { try sink(Array(output[0..<produced])) }
            } while full || (flush == Z_FINISH && status != Z_STREAM_END)
        }
    }
}

// MARK: - xz (Apple Compression framework)

#if canImport(Compression)
/// COMPRESSION_LZMA reads and writes the xz container.
private final class LZMAStream {
    let pointer = UnsafeMutablePointer<compression_stream>.allocate(capacity: 1)
    /// Stands in for the source pointer when there is no input.
    let empty = UnsafeMutablePointer<UInt8>.allocate(capacity: 1)

    init(_ operation: compression_stream_operation) throws {
        guard compression_stream_init(pointer, operation, COMPRESSION_LZMA) == COMPRESSION_STATUS_OK else {
            pointer.deallocate()
            empty.deallocate()
            throw ArchiveError.failed("The xz engine could not start.")
        }
    }

    deinit {
        compression_stream_destroy(pointer)
        pointer.deallocate()
        empty.deallocate()
    }
}

final class XZWriter {
    private let sink: ByteSink
    private let stream: LZMAStream
    private var output = [UInt8](repeating: 0, count: streamChunkSize)

    init(sink: @escaping ByteSink) throws {
        self.sink = sink
        stream = try LZMAStream(COMPRESSION_STREAM_ENCODE)
    }

    func write(_ bytes: [UInt8]) throws {
        try run(bytes, finalize: false)
    }

    func finish() throws {
        try run([], finalize: true)
    }

    private func run(_ bytes: [UInt8], finalize: Bool) throws {
        let pointer = stream.pointer
        let flags = finalize ? Int32(COMPRESSION_STREAM_FINALIZE.rawValue) : 0
        try bytes.withUnsafeBufferPointer { source in
            pointer.pointee.src_ptr = source.baseAddress ?? UnsafePointer(stream.empty)
            pointer.pointee.src_size = source.count
            var more = true
            while more {
                try Task.checkCancellation()
                var status = COMPRESSION_STATUS_OK
                var produced = 0
                output.withUnsafeMutableBufferPointer { target in
                    pointer.pointee.dst_ptr = target.baseAddress!
                    pointer.pointee.dst_size = target.count
                    status = compression_stream_process(pointer, flags)
                    produced = target.count - pointer.pointee.dst_size
                }
                if status == COMPRESSION_STATUS_ERROR { throw ArchiveError.failed("Compression failed.") }
                if produced > 0 { try sink(Array(output[0..<produced])) }
                if finalize {
                    more = status != COMPRESSION_STATUS_END
                } else {
                    more = pointer.pointee.src_size > 0 || produced == output.count
                }
            }
        }
    }
}

final class XZSource: ByteSource {
    private let input: ByteSource
    private let stream: LZMAStream
    private var pending: [UInt8] = []
    private var offset = 0
    private var inputEnded = false
    private var finished = false
    private var output = [UInt8](repeating: 0, count: streamChunkSize)

    init(_ input: ByteSource) throws {
        self.input = input
        stream = try LZMAStream(COMPRESSION_STREAM_DECODE)
    }

    func next() throws -> [UInt8] {
        let pointer = stream.pointer
        while !finished {
            try Task.checkCancellation()
            if offset == pending.count && !inputEnded {
                pending = try input.next()
                offset = 0
                if pending.isEmpty { inputEnded = true }
            }
            var status = COMPRESSION_STATUS_OK
            var consumed = 0
            var produced = 0
            let available = pending.count - offset
            let start = offset
            let flags = inputEnded ? Int32(COMPRESSION_STREAM_FINALIZE.rawValue) : 0
            pending.withUnsafeBufferPointer { source in
                output.withUnsafeMutableBufferPointer { target in
                    pointer.pointee.src_ptr = source.baseAddress.map { $0 + start } ?? UnsafePointer(stream.empty)
                    pointer.pointee.src_size = available
                    pointer.pointee.dst_ptr = target.baseAddress!
                    pointer.pointee.dst_size = target.count
                    status = compression_stream_process(pointer, flags)
                    consumed = available - pointer.pointee.src_size
                    produced = target.count - pointer.pointee.dst_size
                }
            }
            offset += consumed
            if status == COMPRESSION_STATUS_ERROR { throw ArchiveError.corrupt("bad compressed data") }
            if status == COMPRESSION_STATUS_END {
                finished = true
            } else if produced == 0 && consumed == 0 {
                if inputEnded { throw ArchiveError.truncated }
                if offset < pending.count { throw ArchiveError.corrupt("bad compressed data") }
            }
            if produced > 0 { return Array(output[0..<produced]) }
        }
        return []
    }
}
#endif
