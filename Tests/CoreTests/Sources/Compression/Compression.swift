// Linux test stand-in for the part of Apple's Compression stream API that
// Zip It uses (COMPRESSION_LZMA, which is the xz container).
import CLzma

public struct compression_status: Equatable, Sendable { public let rawValue: Int32 }
public let COMPRESSION_STATUS_OK = compression_status(rawValue: 0)
public let COMPRESSION_STATUS_ERROR = compression_status(rawValue: -1)
public let COMPRESSION_STATUS_END = compression_status(rawValue: 1)

public struct compression_stream_operation: Equatable, Sendable { public let rawValue: UInt32 }
public let COMPRESSION_STREAM_ENCODE = compression_stream_operation(rawValue: 0)
public let COMPRESSION_STREAM_DECODE = compression_stream_operation(rawValue: 1)

public struct compression_stream_flags: Sendable { public let rawValue: UInt32 }
public let COMPRESSION_STREAM_FINALIZE = compression_stream_flags(rawValue: 1)

public struct compression_algorithm: Sendable { public let rawValue: UInt32 }
public let COMPRESSION_LZMA = compression_algorithm(rawValue: 0x306)

public struct compression_stream {
    public var dst_ptr: UnsafeMutablePointer<UInt8>
    public var dst_size: Int
    public var src_ptr: UnsafePointer<UInt8>
    public var src_size: Int
    var state: UnsafeMutablePointer<lzma_stream>?
}

public func compression_stream_init(_ stream: UnsafeMutablePointer<compression_stream>,
                                    _ operation: compression_stream_operation,
                                    _ algorithm: compression_algorithm) -> compression_status {
    let state = UnsafeMutablePointer<lzma_stream>.allocate(capacity: 1)
    state.initialize(to: lzma_stream())
    let result = operation == COMPRESSION_STREAM_ENCODE
        ? lzma_easy_encoder(state, 6, LZMA_CHECK_CRC64)
        : lzma_stream_decoder(state, UInt64.max, 0)
    stream.pointee.state = state
    return result == LZMA_OK ? COMPRESSION_STATUS_OK : COMPRESSION_STATUS_ERROR
}

public func compression_stream_process(_ stream: UnsafeMutablePointer<compression_stream>,
                                       _ flags: Int32) -> compression_status {
    let state = stream.pointee.state!
    state.pointee.next_in = stream.pointee.src_ptr
    state.pointee.avail_in = stream.pointee.src_size
    state.pointee.next_out = stream.pointee.dst_ptr
    state.pointee.avail_out = stream.pointee.dst_size
    let result = lzma_code(state, flags == 1 ? LZMA_FINISH : LZMA_RUN)
    stream.pointee.src_ptr = state.pointee.next_in ?? stream.pointee.src_ptr
    stream.pointee.src_size = state.pointee.avail_in
    stream.pointee.dst_ptr = state.pointee.next_out
    stream.pointee.dst_size = state.pointee.avail_out
    if result == LZMA_STREAM_END { return COMPRESSION_STATUS_END }
    return result == LZMA_OK || result == LZMA_BUF_ERROR ? COMPRESSION_STATUS_OK : COMPRESSION_STATUS_ERROR
}

@discardableResult
public func compression_stream_destroy(_ stream: UnsafeMutablePointer<compression_stream>) -> compression_status {
    if let state = stream.pointee.state {
        lzma_end(state)
        state.deallocate()
    }
    return COMPRESSION_STATUS_OK
}
