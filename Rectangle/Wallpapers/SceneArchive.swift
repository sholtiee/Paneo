import Compression
import Foundation
import zlib

/// A scene is exactly three small files. Never hand paths from a ZIP to the file system.
struct SceneArchive {
    let bytes: Data

    init(url: URL) throws {
        bytes = try ScenePackage.read(url, limit: 3 * 1024 * 1024)
    }

    private func uint(_ offset: Int, _ count: Int = 2) throws -> Int {
        guard offset >= 0, offset + count <= bytes.count else { throw WallpaperError.invalidPackage }
        return bytes[offset..<(offset + count)].reversed().reduce(0) { ($0 << 8) | Int($1) }
    }

    func contents() throws -> [String: Data] {
        let end = bytes.count - 22
        guard try uint(end, 4) == 0x06054b50, try uint(end + 4, 4) == 0, try uint(end + 8) == 3,
              try uint(end + 10) == 3, try uint(end + 20) == 0 else { throw WallpaperError.invalidPackage }
        let directory = try uint(end + 16, 4)
        guard try directory + uint(end + 12, 4) == end else { throw WallpaperError.invalidPackage }
        var offset = directory
        var output = [String: Data]()
        for _ in 0..<3 {
            guard try uint(offset, 4) == 0x02014b50, try uint(offset + 8) & 1 == 0,
                  try uint(offset + 40) & 0xF000 != 0xA000 else { throw WallpaperError.invalidPackage }
            let nameLength = try uint(offset + 28)
            let afterName = offset + 46 + nameLength
            guard afterName <= end, let name = String(data: bytes[(offset + 46)..<afterName], encoding: .utf8),
                  let limit = ScenePackage.limits[name], output[name] == nil else { throw WallpaperError.invalidPackage }
            let local = try uint(offset + 42, 4)
            let codec = try uint(offset + 10)
            let compressed = try uint(offset + 20, 4)
            let size = try uint(offset + 24, 4)
            let start = try local + 30 + nameLength + uint(local + 28)
            guard size > 0, size <= limit, compressed > 0, start + compressed <= directory,
                  try uint(local, 4) == 0x04034b50, try uint(local + 6) & 1 == 0, try uint(local + 8) == codec,
                  try uint(local + 26) == nameLength,
                  bytes[(local + 30)..<(local + 30 + nameLength)].elementsEqual(name.utf8)
            else { throw WallpaperError.invalidPackage }

            let payload = bytes.subdata(in: start..<(start + compressed))
            let data: Data
            switch codec {
            case 0 where payload.count == size: data = payload
            case 8:
                // The extra byte distinguishes an exact decode from truncated, oversized output.
                var buffer = [UInt8](repeating: 0, count: size + 1)
                let decoded = payload.withUnsafeBytes { source in
                    compression_decode_buffer(&buffer, size + 1, source.bindMemory(to: UInt8.self).baseAddress!,
                                              compressed, nil, COMPRESSION_ZLIB)
                }
                guard decoded == size else { throw WallpaperError.invalidPackage }
                data = Data(buffer.prefix(size))
            default: throw WallpaperError.invalidPackage
            }
            let crc = data.withUnsafeBytes { crc32(0, $0.bindMemory(to: UInt8.self).baseAddress, UInt32(size)) }
            guard try uint(offset + 16, 4) == Int(crc) else { throw WallpaperError.invalidPackage }
            output[name] = data
            offset = try afterName + uint(offset + 30) + uint(offset + 32)
        }
        guard offset == end else { throw WallpaperError.invalidPackage }
        return output
    }
}
