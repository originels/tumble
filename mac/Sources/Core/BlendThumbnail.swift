import Compression
import CoreGraphics
import Foundation

// zstd decoder in Vendor/zstd (BSD): Blender 3.0+ can save zstd-compressed files.
@_silgen_name("ZSTD_createDStream") private func ZSTD_createDStream() -> OpaquePointer?
@_silgen_name("ZSTD_freeDStream") private func ZSTD_freeDStream(_ stream: OpaquePointer?) -> Int
@_silgen_name("ZSTD_decompressStream") private func ZSTD_decompressStream(
    _ stream: OpaquePointer?, _ output: UnsafeMutableRawPointer, _ input: UnsafeMutableRawPointer) -> Int
@_silgen_name("ZSTD_isError") private func ZSTD_isError(_ code: Int) -> UInt32

/// Reads the preview picture Blender stores in every .blend file it saves (the `TEST` block),
/// without Blender and without reading the scene itself.
enum BlendThumbnail {
    enum Failure: Error { case notBlend, noThumbnail, damaged }

    /// The header and the `TEST` block sit at the start of the file: this is all we ever decode.
    private static let maxDecoded = 64 << 20

    static func image(at url: URL) throws -> CGImage {
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        let bytes = try ByteStream(handle: handle)
        return try image(from: bytes)
    }

    static func image(from bytes: ByteStream) throws -> CGImage {
        // Legacy header: "BLENDER" + pointer size ('_' 4, '-' 8) + endianness ('v' little, 'V' big) + "300".
        // Blender 5.0+: "BLENDER" + header size ("17") + '-' + format version ("01") + 'v' + "0500".
        guard try bytes.ensure(12), bytes.string(0, 7) == "BLENDER" else { throw Failure.notBlend }
        let pointerSize: Int, littleEndian: Bool, headerSize: Int, large: Bool
        let c7 = bytes.byte(7)
        if c7 == UInt8(ascii: "_") || c7 == UInt8(ascii: "-") {
            pointerSize = c7 == UInt8(ascii: "_") ? 4 : 8
            littleEndian = bytes.byte(8) == UInt8(ascii: "v")
            headerSize = 12
            large = false
        } else if let size = Int(bytes.string(7, 2) ?? "") {
            guard try bytes.ensure(size), size >= 17 else { throw Failure.damaged }
            pointerSize = bytes.byte(9) == UInt8(ascii: "_") ? 4 : 8
            let format = Int(bytes.string(10, 2) ?? "") ?? 0
            littleEndian = bytes.byte(12) == UInt8(ascii: "v")
            headerSize = size
            large = format >= 1
        } else {
            throw Failure.notBlend
        }

        var offset = headerSize
        while true {
            let blockHeader: Int
            if large { blockHeader = 32 }                  // code, SDNAnr, old (8), len (8), nr (8)
            else { blockHeader = 16 + pointerSize }        // code, len, old (4/8), SDNAnr, nr
            guard try bytes.ensure(offset + blockHeader) else { throw Failure.noThumbnail }
            let code = bytes.string(offset, 4) ?? ""
            let length: Int
            if large {
                length = Int(truncatingIfNeeded: bytes.int64(offset + 16, littleEndian))
            } else {
                length = Int(bytes.int32(offset + 4, littleEndian))
            }
            guard length >= 0 else { throw Failure.damaged }
            let data = offset + blockHeader
            if code == "TEST" {
                guard try bytes.ensure(data + 8) else { throw Failure.damaged }
                let width = Int(bytes.int32(data, littleEndian))
                let height = Int(bytes.int32(data + 4, littleEndian))
                guard width > 0, height > 0, width <= 2048, height <= 2048,
                      length >= 8 + width * height * 4,
                      try bytes.ensure(data + 8 + width * height * 4) else { throw Failure.damaged }
                return try makeImage(bytes, at: data + 8, width: width, height: height)
            }
            // The thumbnail is written before the scene: once the scene starts, there is none.
            if code.hasPrefix("ENDB") || code == "DNA1" || offset > maxDecoded { throw Failure.noThumbnail }
            offset = data + length
        }
    }

    /// Pixels are RGBA, stored bottom row first.
    private static func makeImage(_ bytes: ByteStream, at start: Int, width: Int, height: Int) throws -> CGImage {
        let row = width * 4
        var pixels = [UInt8](repeating: 0, count: row * height)
        bytes.buffer.withUnsafeBytes { (source: UnsafeRawBufferPointer) in
            for y in 0..<height {
                let from = start + (height - 1 - y) * row
                for x in 0..<row { pixels[y * row + x] = source[from + x] }
            }
        }
        // Blender stores straight alpha; Core Graphics wants it premultiplied.
        for i in stride(from: 0, to: pixels.count, by: 4) {
            let a = UInt16(pixels[i + 3])
            if a < 255 {
                pixels[i] = UInt8(UInt16(pixels[i]) * a / 255)
                pixels[i + 1] = UInt8(UInt16(pixels[i + 1]) * a / 255)
                pixels[i + 2] = UInt8(UInt16(pixels[i + 2]) * a / 255)
            }
        }
        guard let provider = CGDataProvider(data: Data(pixels) as CFData),
              let image = CGImage(width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 32,
                                  bytesPerRow: row, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                  bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue),
                                  provider: provider, decode: nil, shouldInterpolate: true, intent: .defaultIntent)
        else { throw Failure.damaged }
        return image
    }
}

/// The start of a .blend file, decompressed on demand (plain, gzip or zstd).
final class ByteStream {
    private enum Kind { case plain, gzip, zstd }
    private let handle: FileHandle
    private let kind: Kind
    private(set) var buffer = Data()
    private var finished = false
    private var zstd: OpaquePointer?
    private var deflate: UnsafeMutablePointer<compression_stream>?
    private var pending = Data()   // compressed bytes not yet consumed

    init(handle: FileHandle) throws {
        self.handle = handle
        let magic = try handle.read(upToCount: 4) ?? Data()
        try handle.seek(toOffset: 0)
        if magic.starts(with: [0x28, 0xB5, 0x2F, 0xFD]) {
            kind = .zstd
            zstd = ZSTD_createDStream()
        } else if magic.starts(with: [0x1F, 0x8B]) {
            kind = .gzip
            try skipGzipHeader()
            deflate = .allocate(capacity: 1)
            guard compression_stream_init(deflate!, COMPRESSION_STREAM_DECODE, COMPRESSION_ZLIB) == COMPRESSION_STATUS_OK
            else { throw BlendThumbnail.Failure.damaged }
        } else {
            kind = .plain
        }
    }

    /// For tests: bytes already in memory.
    init(data: Data) {
        handle = FileHandle.nullDevice
        kind = .plain
        buffer = data
        finished = true
    }

    deinit {
        if let zstd { _ = ZSTD_freeDStream(zstd) }
        if let deflate { compression_stream_destroy(deflate); deflate.deallocate() }
    }

    /// True once at least `count` decoded bytes are available.
    func ensure(_ count: Int) throws -> Bool {
        while buffer.count < count && !finished { try readMore() }
        return buffer.count >= count
    }

    func byte(_ i: Int) -> UInt8 { buffer[buffer.startIndex + i] }

    func string(_ i: Int, _ count: Int) -> String? {
        guard i + count <= buffer.count else { return nil }
        return String(bytes: buffer[(buffer.startIndex + i)..<(buffer.startIndex + i + count)], encoding: .ascii)
    }

    func int32(_ i: Int, _ little: Bool) -> Int32 {
        var v: UInt32 = 0
        for k in 0..<4 { v |= UInt32(byte(i + k)) << (little ? 8 * k : 8 * (3 - k)) }
        return Int32(bitPattern: v)
    }

    func int64(_ i: Int, _ little: Bool) -> Int64 {
        var v: UInt64 = 0
        for k in 0..<8 { v |= UInt64(byte(i + k)) << (little ? 8 * k : 8 * (7 - k)) }
        return Int64(bitPattern: v)
    }

    private func readMore() throws {
        let chunk = try handle.read(upToCount: 256 << 10) ?? Data()
        switch kind {
        case .plain:
            if chunk.isEmpty { finished = true } else { buffer.append(chunk) }
        case .zstd:
            pending.append(chunk)
            if pending.isEmpty { finished = true; return }
            try decodeZstd(final: chunk.isEmpty)
        case .gzip:
            pending.append(chunk)
            try decodeDeflate(final: chunk.isEmpty)
        }
    }

    private func decodeZstd(final: Bool) throws {
        let outSize = 1 << 20
        var out = [UInt8](repeating: 0, count: outSize)
        var produced = false
        try pending.withUnsafeBytes { (src: UnsafeRawBufferPointer) in
            // ZSTD_inBuffer { src, size, pos } and ZSTD_outBuffer { dst, size, pos }.
            var input: (UnsafeRawPointer?, Int, Int) = (src.baseAddress, src.count, 0)
            try out.withUnsafeMutableBytes { dst in
                var output: (UnsafeMutableRawPointer?, Int, Int) = (dst.baseAddress, outSize, 0)
                repeat {
                    output = (dst.baseAddress, outSize, 0)
                    let code = withUnsafeMutableBytes(of: &output) { o in
                        withUnsafeMutableBytes(of: &input) { i in
                            ZSTD_decompressStream(zstd, o.baseAddress!, i.baseAddress!)
                        }
                    }
                    if ZSTD_isError(code) != 0 { throw BlendThumbnail.Failure.damaged }
                    if output.2 > 0 {
                        buffer.append(dst.baseAddress!.assumingMemoryBound(to: UInt8.self), count: output.2)
                        produced = true
                    }
                } while input.2 < input.1 || output.2 == outSize
            }
            pending = Data(pending.dropFirst(input.2))
        }
        if final && !produced { finished = true }
    }

    private func decodeDeflate(final: Bool) throws {
        guard let s = deflate else { finished = true; return }
        let outSize = 1 << 20
        let out = UnsafeMutablePointer<UInt8>.allocate(capacity: outSize)
        defer { out.deallocate() }
        try pending.withUnsafeBytes { (src: UnsafeRawBufferPointer) in
            s.pointee.src_ptr = src.bindMemory(to: UInt8.self).baseAddress ?? UnsafePointer(out)
            s.pointee.src_size = src.count
            repeat {
                s.pointee.dst_ptr = out
                s.pointee.dst_size = outSize
                let status = compression_stream_process(s, final ? Int32(COMPRESSION_STREAM_FINALIZE.rawValue) : 0)
                let made = outSize - s.pointee.dst_size
                if made > 0 { buffer.append(out, count: made) }
                if status == COMPRESSION_STATUS_END { finished = true; break }
                if status == COMPRESSION_STATUS_ERROR { throw BlendThumbnail.Failure.damaged }
                if made == 0 { break }
            } while s.pointee.src_size > 0 || s.pointee.dst_size == 0
            pending = Data(pending.suffix(s.pointee.src_size))
        }
        if final && pending.isEmpty { finished = true }
    }

    /// Compression's ZLIB codec reads raw deflate: skip the gzip wrapper first.
    private func skipGzipHeader() throws {
        guard let head = try handle.read(upToCount: 10), head.count == 10 else { throw BlendThumbnail.Failure.damaged }
        let flags = head[3]
        var skip = 0
        if flags & 0x04 != 0 {                                   // FEXTRA
            let len = try handle.read(upToCount: 2) ?? Data()
            guard len.count == 2 else { throw BlendThumbnail.Failure.damaged }
            skip = Int(len[0]) | Int(len[1]) << 8
            _ = try handle.read(upToCount: skip)
        }
        for flag: UInt8 in [0x08, 0x10] where flags & flag != 0 {  // FNAME, FCOMMENT: zero-terminated
            while let b = try handle.read(upToCount: 1), b.count == 1, b[0] != 0 {}
        }
        if flags & 0x02 != 0 { _ = try handle.read(upToCount: 2) } // FHCRC
    }
}
