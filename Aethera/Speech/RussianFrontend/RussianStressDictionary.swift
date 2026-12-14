// Adapted from tiny-voca-ru (https://github.com/yilbegan/tiny-voca-ru @ ce5da76), Apache License 2.0 —
// tiny-voca-ru by Evgeniy Chetvertkov (its LICENSE/NOTICE carry no separate copyright line), based on tiny-voca,
// Copyright 2026 Muhammed Nazeem — src/tiny_voca_ru/frontend/stress.py (`_lexicon`). The data, stress.txt.gz,
// is a subset of ruaccent's stress dictionary (https://github.com/Den4ikAI/ruaccent, MIT License,
// Copyright 2026 Denis Petrov — models/tiny-voca-ru/frontend/LICENSE-ruaccent).
import Compression
import Foundation

/// The stress dictionary: 400k lines of "+"-marked readings, most frequent first ("з+амок зам+ок").
/// Python builds a dict keyed by the folded first reading (lowercase, no "+", ё -> е). Here the text stays one
/// byte buffer, a letter per byte (а…ё = U+0430…U+0451 stored as 0x80…0xA1; "+", "-", " ", "\n" as themselves:
/// 4.8 MB instead of 9 MB of UTF-8), with an open-addressing table of line offsets hashed on that folded key
/// (4 MB): no 400k strings, no sort at load. All readings of a line share one folded key.
/// PREFERRED / _PATRONYMICS reorder a line when it is read.
final class RuStressDictionary: @unchecked Sendable {   // immutable after init
    private let text: [UInt8]
    private let slots: [UInt32]   // 0 = empty, else line start + 1
    private let mask: Int
    let count: Int

    private static let plus: UInt8 = 0x2B, space: UInt8 = 0x20, newline: UInt8 = 0x0A
    private static let yo: UInt8 = 0xA1, ye: UInt8 = 0x85   // ё, е

    init(gzipURL: URL) throws {
        text = try Self.load(Data(contentsOf: gzipURL, options: .alwaysMapped))
        let lines = text.reduce(0) { $0 + ($1 == Self.newline ? 1 : 0) }
        var size = 1
        while size < lines * 2 { size <<= 1 }
        mask = size - 1
        var table = [UInt32](repeating: 0, count: size)
        var unique = 0
        text.withUnsafeBufferPointer { b in
            table.withUnsafeMutableBufferPointer { t in
                var start = 0
                for i in 0..<b.count where b[i] == Self.newline {
                    defer { start = i + 1 }
                    if i == start { continue }
                    var slot = Int(truncatingIfNeeded: Self.lineHash(b, start)) & (size - 1)
                    while t[slot] != 0 {
                        if Self.sameKey(b, Int(t[slot] - 1), start) { break }   // a later line wins, as in a dict
                        slot = (slot + 1) & (size - 1)
                    }
                    if t[slot] == 0 { unique += 1 }
                    t[slot] = UInt32(start + 1)
                }
            }
        }
        slots = table
        count = unique
    }

    /// gzip member -> the byte-per-letter text, inflated in 64 KB pieces with Apple's raw-deflate decoder and
    /// compacted as it comes, so loading needs no 9 MB scratch copy (freed big blocks stay in the process).
    /// The inflated size must equal ISIZE from the trailer; anything but а…я, ё, "+", "-", " " and "\n" is
    /// refused (the pinned file has nothing else), as is a text without a final newline.
    static func load(_ gz: Data) throws -> [UInt8] {
        try gz.withUnsafeBytes { (raw: UnsafeRawBufferPointer) -> [UInt8] in
            let bytes = raw.bindMemory(to: UInt8.self)
            let n = bytes.count
            guard n > 18, bytes[0] == 0x1F, bytes[1] == 0x8B, bytes[2] == 8 else {
                throw RussianFrontendError.badData("stress.txt.gz: not gzip")
            }
            let flags = bytes[3]
            var p = 10
            if flags & 4 != 0 { p += 2 + Int(bytes[p]) + Int(bytes[p + 1]) << 8 }   // FEXTRA
            if flags & 8 != 0 { while p < n, bytes[p] != 0 { p += 1 }; p += 1 }   // FNAME
            if flags & 16 != 0 { while p < n, bytes[p] != 0 { p += 1 }; p += 1 }   // FCOMMENT
            if flags & 2 != 0 { p += 2 }   // FHCRC
            let size = Int(bytes[n - 4]) | Int(bytes[n - 3]) << 8 | Int(bytes[n - 2]) << 16 | Int(bytes[n - 1]) << 24
            guard p < n - 8, size > 0 else { throw RussianFrontendError.badData("stress.txt.gz: bad header") }
            let stream = UnsafeMutablePointer<compression_stream>.allocate(capacity: 1)
            defer { stream.deallocate() }
            guard compression_stream_init(stream, COMPRESSION_STREAM_DECODE, COMPRESSION_ZLIB) == COMPRESSION_STATUS_OK else {
                throw RussianFrontendError.badData("stress.txt.gz: decoder")
            }
            defer { compression_stream_destroy(stream) }
            let chunkSize = 1 << 16
            let chunk = UnsafeMutablePointer<UInt8>.allocate(capacity: chunkSize)
            defer { chunk.deallocate() }
            stream.pointee.src_ptr = bytes.baseAddress! + p
            stream.pointee.src_size = n - 8 - p
            var failure: String?
            // Capacity = the UTF-8 size; only the ~4.8 MB written is ever touched.
            let text = [UInt8](unsafeUninitializedCapacity: size) { out, written in
                var w = 0, inflated = 0
                var lead: UInt8 = 0   // first byte of a letter split between two pieces
                var status = COMPRESSION_STATUS_OK
                repeat {
                    stream.pointee.dst_ptr = chunk
                    stream.pointee.dst_size = chunkSize
                    status = compression_stream_process(stream, Int32(COMPRESSION_STREAM_FINALIZE.rawValue))
                    let produced = chunkSize - stream.pointee.dst_size
                    inflated += produced
                    guard status != COMPRESSION_STATUS_ERROR, inflated <= size else { break }
                    for k in 0..<produced {
                        let c = chunk[k]
                        if lead != 0 {
                            guard c & 0xC0 == 0x80, let code = letter(Int(lead & 0x1F) << 6 | Int(c & 0x3F)) else {
                                failure = "unexpected letter at \(inflated - produced + k)"
                                break
                            }
                            out[w] = code
                            lead = 0
                        } else if c == plus || c == space || c == newline || c == 0x2D {
                            out[w] = c
                        } else if c == 0xD0 || c == 0xD1 {
                            lead = c
                            continue
                        } else {
                            failure = "unexpected byte \(c) at \(inflated - produced + k)"
                            break
                        }
                        w += 1
                    }
                } while status == COMPRESSION_STATUS_OK && failure == nil
                written = w
                if failure == nil && (status != COMPRESSION_STATUS_END || inflated != size || lead != 0) {
                    failure = "inflated \(inflated) of \(size)"
                }
                if failure == nil && (w == 0 || out[w - 1] != newline) { failure = "no final newline" }
            }
            if let failure { throw RussianFrontendError.badData("stress.txt.gz: \(failure)") }
            return text
        }
    }

    /// а…я, ё (U+0430…U+0451, not U+0450) -> 0x80…0xA1.
    @inline(__always)
    static func letter(_ scalar: Int) -> UInt8? {
        (0x430...0x451).contains(scalar) && scalar != 0x450 ? UInt8(scalar - 0x430 + 0x80) : nil
    }

    private static let offset: UInt64 = 0xCBF2_9CE4_8422_2325, prime: UInt64 = 0x100_0000_01B3

    /// FNV-1a over the folded first reading of the line at `start`: "+" skipped, ё read as е.
    private static func lineHash(_ b: UnsafeBufferPointer<UInt8>, _ start: Int) -> UInt64 {
        var h = offset, i = start
        while true {
            let c = b[i]
            if c == space || c == newline { return h }
            i += 1
            if c == plus { continue }
            h = (h ^ UInt64(c == yo ? ye : c)) &* prime
        }
    }

    /// Next folded byte of a line's first reading from `i`, nil at its end.
    @inline(__always)
    private static func nextFolded(_ b: UnsafeBufferPointer<UInt8>, _ i: inout Int) -> UInt8? {
        while true {
            let c = b[i]
            if c == space || c == newline { return nil }
            i += 1
            if c != plus { return c == yo ? ye : c }
        }
    }

    private static func sameKey(_ b: UnsafeBufferPointer<UInt8>, _ x: Int, _ y: Int) -> Bool {
        var i = x, j = y
        while true {
            let a = nextFolded(b, &i), c = nextFolded(b, &j)
            if a != c { return false }
            if a == nil { return true }
        }
    }

    /// Readings for a folded key (`fold(word)`), most frequent first after PREFERRED; nil when absent.
    func readings(folded key: String) -> [String]? {
        var query: [UInt8] = []
        for s in key.unicodeScalars {
            if s == "-" || s == " " { query.append(UInt8(s.value)) } else if let code = Self.letter(Int(s.value)) {
                query.append(code)
            } else {
                return nil   // no such key: the file has only these letters (and "+", never in a key)
            }
        }
        var h = Self.offset
        for c in query { h = (h ^ UInt64(c)) &* Self.prime }
        let line: Int? = text.withUnsafeBufferPointer { b in
            var slot = Int(truncatingIfNeeded: h) & mask
            while slots[slot] != 0 {
                let start = Int(slots[slot] - 1)
                var i = start, k = 0, equal = false
                while true {
                    guard let a = Self.nextFolded(b, &i) else { equal = k == query.count; break }
                    if k >= query.count || query[k] != a { break }
                    k += 1
                }
                if equal { return start }
                slot = (slot + 1) & mask
            }
            return nil
        }
        guard let line else { return nil }
        var end = line
        while text[end] != Self.newline { end += 1 }
        var readings = text[line..<end].split(separator: Self.space, omittingEmptySubsequences: false).map { bytes in
            var s = String.UnicodeScalarView()
            for c in bytes { s.append(c < 0x80 ? Unicode.Scalar(c) : Unicode.Scalar(UInt32(c) - 0x80 + 0x430)!) }
            return String(s)
        }
        if let preferred = RuStressTables.preferred[key] {
            if readings.contains(preferred) {
                readings = [preferred] + readings.filter { $0 != preferred }
            } else if RuStressTables.patronymics[key] != nil {
                readings = [preferred]
            }
        }
        return readings
    }
}
