import Foundation

// Read only the attached id-data in CMS SignedData (RFC 5652, sections 3 and 5).
// Signature trust and entitlement authorization belong to the platform.
enum ProfileEnvelope {
    private struct Element {
        let tag: UInt8
        let content: Range<Int>
        let children: [Element]
    }

    private struct Reader {
        let bytes: [UInt8]
        var offset = 0
        var count = 0

        mutating func byte(before end: Int) throws -> UInt8 {
            guard offset < end else { throw ProfileError.malformed }
            defer { offset += 1 }
            return bytes[offset]
        }

        mutating func element(before end: Int, depth: Int = 0) throws -> Element {
            count += 1
            guard depth <= 32, count <= 65_536 else { throw ProfileError.malformed }
            let tag = try byte(before: end)
            guard tag != 0, tag & 31 != 31 else { throw ProfileError.malformed }
            let first = try byte(before: end)
            let constructed = tag & 0x20 != 0
            let indefinite = first == 0x80
            guard !indefinite || constructed else { throw ProfileError.malformed }
            var limit = end
            if !indefinite {
                var length = Int(first)
                if first > 127 {
                    let width = Int(first & 0x7f)
                    guard width <= 4 else { throw ProfileError.malformed }
                    length = 0
                    for _ in 0..<width { length = try length * 256 + Int(byte(before: end)) }
                }
                guard length <= end - offset else { throw ProfileError.malformed }
                limit = offset + length
            }
            let start = offset
            var children: [Element] = []
            if constructed {
                while offset < limit {
                    if indefinite, limit - offset >= 2, bytes[offset] == 0, bytes[offset + 1] == 0 {
                        let stop = offset
                        offset += 2
                        return Element(tag: tag, content: start..<stop, children: children)
                    }
                    children.append(try element(before: limit, depth: depth + 1))
                }
                guard !indefinite else { throw ProfileError.malformed }
            } else {
                offset = limit
            }
            return Element(tag: tag, content: start..<limit, children: children)
        }
    }

    static func payload(_ data: Data) throws -> Data {
        var reader = Reader(bytes: Array(data))
        let root = try reader.element(before: data.count)
        let oidPrefix: [UInt8] = [0x2a, 0x86, 0x48, 0x86, 0xf7, 0x0d, 1, 7]
        func oid(_ node: Element, _ suffix: UInt8) -> Bool {
            node.tag == 6 && reader.bytes[node.content].elementsEqual(oidPrefix + [suffix])
        }
        func explicit(_ node: Element) throws -> Element {
            guard node.tag == 0xa0, node.children.count == 1 else { throw ProfileError.malformed }
            return node.children[0]
        }
        guard reader.offset == data.count, root.tag == 0x30, root.children.count == 2,
              oid(root.children[0], 2) else { throw ProfileError.malformed }
        let signed = try explicit(root.children[1])
        let fields = signed.children
        guard signed.tag == 0x30, fields.count >= 4, fields[0].tag == 2,
              fields[1].tag == 0x31, fields.last?.tag == 0x31,
              fields[2].tag == 0x30, fields[2].children.count == 2,
              oid(fields[2].children[0], 1) else { throw ProfileError.malformed }
        let optionalTags = fields.dropFirst(3).dropLast().map(\.tag)
        guard [[], [0xa0], [0xa1], [0xa0, 0xa1]].contains(optionalTags) else { throw ProfileError.malformed }
        let content = try explicit(fields[2].children[1])
        var plist = Data()
        func appendOctets(_ node: Element) throws {
            switch node.tag {
            case 4: plist.append(contentsOf: reader.bytes[node.content])
            case 0x24: for child in node.children { try appendOctets(child) }
            default: throw ProfileError.malformed
            }
        }
        try appendOctets(content)
        return plist
    }
}
