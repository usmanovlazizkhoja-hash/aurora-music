import Foundation

/// Tags and front cover from the metadata blocks at the beginning of a FLAC file.
struct FLACTags {
    /// Vorbis comments by upper-case name. The first value of a repeated name is kept.
    private(set) var comments: [String: String] = [:]
    private(set) var picture: Data?

    /// Larger blocks are skipped: no real cover needs this much memory.
    private static let maximumBlockSize = 32 * 1_048_576

    /// Returns `nil` if the file cannot be read or is not FLAC.
    init?(contentsOf url: URL) {
        guard let handle = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? handle.close() }
        guard let marker = try? handle.read(upToCount: 4), marker == Data("fLaC".utf8) else { return nil }

        var isLast = false
        while !isLast, let header = try? handle.read(upToCount: 4), header.count == 4 {
            let bytes = [UInt8](header)
            isLast = bytes[0] & 0x80 != 0
            let size = Int(bytes[1]) << 16 | Int(bytes[2]) << 8 | Int(bytes[3])
            let type = bytes[0] & 0x7F
            if (type == 4 || type == 6), size <= Self.maximumBlockSize {
                guard let block = try? handle.read(upToCount: size), block.count == size else { return }
                if type == 4 { readComments(block) } else { readPicture(block) }
            } else {
                guard let offset = try? handle.offset(),
                      (try? handle.seek(toOffset: offset + UInt64(size))) != nil else { return }
            }
        }
    }

    private mutating func readComments(_ block: Data) {
        var reader = ByteReader(block)
        guard let vendorLength = reader.integer(bigEndian: false), reader.data(vendorLength) != nil,
              let count = reader.integer(bigEndian: false) else { return }
        for _ in 0..<count {
            guard let length = reader.integer(bigEndian: false), let entry = reader.data(length) else { return }
            let parts = String(decoding: entry, as: UTF8.self).split(separator: "=", maxSplits: 1)
            guard parts.count == 2 else { continue }
            let name = parts[0].uppercased()
            if comments[name] == nil { comments[name] = String(parts[1]) }
        }
    }

    private mutating func readPicture(_ block: Data) {
        var reader = ByteReader(block)
        guard let kind = reader.integer(bigEndian: true),
              let typeLength = reader.integer(bigEndian: true), reader.data(typeLength) != nil,
              let descriptionLength = reader.integer(bigEndian: true), reader.data(descriptionLength) != nil,
              // Width, height, colour depth and palette size.
              reader.data(16) != nil,
              let length = reader.integer(bigEndian: true), let image = reader.data(length) else { return }
        // Kind 3 is the front cover; anything else is only a fallback.
        if picture == nil || kind == 3 { picture = image }
    }
}

/// Bounds-checked reading of 32-bit integers and byte ranges.
private struct ByteReader {
    private var remaining: Data

    init(_ data: Data) { remaining = data }

    mutating func data(_ count: Int) -> Data? {
        guard count >= 0, count <= remaining.count else { return nil }
        defer { remaining = remaining.dropFirst(count) }
        return Data(remaining.prefix(count))
    }

    mutating func integer(bigEndian: Bool) -> Int? {
        guard let bytes = data(4) else { return nil }
        let ordered = bigEndian ? Array(bytes) : bytes.reversed()
        return ordered.reduce(0) { $0 << 8 | Int($1) }
    }
}
