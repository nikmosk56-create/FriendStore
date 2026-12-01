internal import CZlib
import Foundation

// Read classic, single-disk ZIPs. Archive names never become file-system paths.
struct IPAArchive {
    struct Member {
        let path: String
        let method: Int
        let checksum: UInt32
        let bytes: Range<Int>
        let size: Int
    }
    let data: Data
    let files: [String: Member]
    let appRoot: String

    init(_ data: Data) throws {
        self.data = data
        guard data.count >= 22 else { throw RegistryError.archive }
        let end = try Self.endRecord(in: data)
        let count = data.u16(end + 10)
        let directory = data.u32(end + 16)
        guard data.u16(end + 4) == 0, data.u16(end + 6) == 0, count == data.u16(end + 8),
              directory + data.u32(end + 12) == end else { throw RegistryError.archive }
        guard (1...8192).contains(count) else { throw RegistryError.size }
        var cursor = directory
        var ranges: [Range<Int>] = []
        var names = Set<String>()
        var regularPaths = Set<String>()
        var roots = Set<String>()
        var files: [String: Member] = [:]
        var total = 0
        for _ in 0..<count {
            try Task.checkCancellation()
            guard cursor + 46 <= end, data.u32(cursor) == 0x02014b50 else { throw RegistryError.archive }
            let nameLength = data.u16(cursor + 28)
            let next = cursor + 46 + nameLength + data.u16(cursor + 30) + data.u16(cursor + 32)
            guard next <= end, (1...1024).contains(nameLength), data.u16(cursor + 34) == 0 else { throw RegistryError.archive }
            let nameBytes = data[cursor + 46..<cursor + 46 + nameLength]
            guard let path = String(data: nameBytes, encoding: .utf8) else { throw RegistryError.path }
            let isDirectory = path.hasSuffix("/")
            let name = isDirectory ? String(path.dropLast()) : path
            let parts = name.components(separatedBy: "/")
            guard parts.count <= 64, parts.allSatisfy({ !$0.isEmpty && $0 != ".." && $0 != "." }),
                  !path.contains("\\"), !path.contains(":"),
                  !path.unicodeScalars.contains(where: CharacterSet.controlCharacters.contains),
                  names.insert(name.lowercased()).inserted else { throw RegistryError.path }
            let mode = (data.u32(cursor + 38) >> 16) & 0xf000
            guard mode == 0 || mode == (isDirectory ? 0x4000 : 0x8000) else { throw RegistryError.path }
            let flags = data.u16(cursor + 8), method = data.u16(cursor + 10)
            let crc = data.u32(cursor + 16), packed = data.u32(cursor + 20), size = data.u32(cursor + 24)
            let local = data.u32(cursor + 42)
            guard flags & ~0x080e == 0, method == 0 || method == 8,
                  method != 0 || size == packed, !isDirectory || size == 0,
                  local + 30 <= directory, data.u32(local) == 0x04034b50,
                  data.u16(local + 6) == flags, data.u16(local + 8) == method,
                  data.u16(local + 26) == nameLength else { throw RegistryError.archive }
            let start = local + 30 + nameLength + data.u16(local + 28)
            let stop = start + packed
            guard stop <= directory, data[local + 30..<local + 30 + nameLength] == nameBytes else { throw RegistryError.archive }
            var recordEnd = stop
            if flags & 8 != 0 {
                if recordEnd + 4 <= directory, data.u32(recordEnd) == 0x08074b50 { recordEnd += 4 }
                guard recordEnd + 12 <= directory, data.u32(recordEnd) == crc,
                      data.u32(recordEnd + 4) == packed, data.u32(recordEnd + 8) == size else { throw RegistryError.archive }
                recordEnd += 12
            } else {
                guard data.u32(local + 14) == crc, data.u32(local + 18) == packed,
                      data.u32(local + 22) == size else { throw RegistryError.archive }
            }
            total += size
            guard total <= 512 * 1024 * 1024 else { throw RegistryError.size }
            ranges.append(local..<recordEnd)
            if parts.count >= 2, parts[0] == "Payload", parts[1].hasSuffix(".app") {
                roots.insert("Payload/" + parts[1])
            }
            if !isDirectory {
                regularPaths.insert(name.lowercased())
                files[path] = Member(path: path, method: method, checksum: UInt32(crc), bytes: start..<stop, size: size)
            }
            cursor = next
        }
        guard cursor == end, roots.count == 1, let root = roots.first else { throw RegistryError.archive }
        let ordered = ranges.sorted { $0.lowerBound < $1.lowerBound }
        guard zip(ordered, ordered.dropFirst()).allSatisfy({ $0.upperBound <= $1.lowerBound }) else { throw RegistryError.archive }
        for path in names {
            var parent = path[...]
            while let slash = parent.lastIndex(of: "/") {
                parent = parent[..<slash]
                guard !regularPaths.contains(String(parent)) else { throw RegistryError.path }
            }
        }
        self.files = files
        appRoot = root
    }

    private static func endRecord(in data: Data) throws -> Int {
        for offset in stride(from: data.count - 22, through: max(0, data.count - 65_557), by: -1) {
            if data.u32(offset) == 0x06054b50, offset + 22 + data.u16(offset + 20) == data.count { return offset }
        }
        throw RegistryError.archive
    }

    func metadataFile(_ name: String, limit: Int) throws -> Data? {
        guard let member = files[appRoot + "/" + name] else { return nil }
        guard member.size > 0, member.size <= limit, member.bytes.count <= limit + 65_536 else { throw RegistryError.size }
        let input = data.subdata(in: member.bytes)
        let output: Data
        if member.method == 0 { output = input }
        else {
            var stream = z_stream()
            guard inflateInit2_(&stream, -MAX_WBITS, zlibVersion(), Int32(MemoryLayout<z_stream>.size)) == Z_OK else {
                throw RegistryError.archive
            }
            defer { inflateEnd(&stream) }
            var buffer = Data(count: member.size + 1)
            let status = buffer.withUnsafeMutableBytes { destination in
                input.withUnsafeBytes { source in
                    stream.next_in = UnsafeMutablePointer(mutating: source.bindMemory(to: UInt8.self).baseAddress)
                    stream.avail_in = uInt(source.count)
                    stream.next_out = destination.bindMemory(to: UInt8.self).baseAddress
                    stream.avail_out = uInt(destination.count)
                    return inflate(&stream, Z_FINISH)
                }
            }
            guard status == Z_STREAM_END, stream.total_in == input.count, stream.total_out == member.size else {
                throw RegistryError.archive
            }
            buffer.removeLast()
            output = buffer
        }
        let checksum = output.withUnsafeBytes { crc32(0, $0.bindMemory(to: UInt8.self).baseAddress, uInt($0.count)) }
        guard checksum == member.checksum else { throw RegistryError.archive }
        return output
    }
}

private extension Data {
    func u16(_ i: Int) -> Int { Int(self[i]) | (Int(self[i + 1]) << 8) }
    func u32(_ i: Int) -> Int { u16(i) | (u16(i + 2) << 16) }
}
