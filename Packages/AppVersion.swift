import Foundation

/// Numeric Apple marketing versions with optional SemVer prerelease/build identifiers.
public struct AppVersion: Comparable, Sendable {
    private let core: [String]
    private let prerelease: [String]

    public init?(_ raw: String) {
        guard !raw.isEmpty, raw.utf8.count <= 128 else { return nil }
        let version = raw.hasPrefix("v") ? raw.dropFirst() : raw[...]
        let build = version.split(separator: "+", omittingEmptySubsequences: false)
        guard (1...2).contains(build.count), build.count == 1 || Self.identifiers(build[1]) != nil else { return nil }
        let halves = build[0].split(separator: "-", maxSplits: 1, omittingEmptySubsequences: false)
        guard let main = halves.first else { return nil }
        var numbers = main.components(separatedBy: ".")
        guard (1...3).contains(numbers.count), numbers.allSatisfy({ Self.numeric($0) && ($0.count == 1 || !$0.hasPrefix("0")) }) else { return nil }
        while numbers.count < 3 { numbers.append("0") }
        core = numbers
        if halves.count == 2 {
            guard let ids = Self.identifiers(halves[1]),
                  !ids.contains(where: { Self.numeric($0) && $0.count > 1 && $0.hasPrefix("0") }) else { return nil }
            prerelease = ids
        } else { prerelease = [] }
    }

    private static func identifiers(_ text: Substring) -> [String]? {
        let parts = text.components(separatedBy: ".")
        return parts.allSatisfy { !$0.isEmpty && $0.utf8.allSatisfy {
            (48...57).contains($0) || (65...90).contains($0) || (97...122).contains($0) || $0 == 45
        } } ? parts : nil
    }

    private static func numeric(_ text: String) -> Bool {
        !text.isEmpty && text.utf8.allSatisfy { (48...57).contains($0) }
    }

    public static func < (lhs: Self, rhs: Self) -> Bool {
        for (a, b) in zip(lhs.core, rhs.core) where a != b { return (a.count, a) < (b.count, b) }
        if lhs.prerelease.isEmpty || rhs.prerelease.isEmpty { return !lhs.prerelease.isEmpty && rhs.prerelease.isEmpty }
        for (a, b) in zip(lhs.prerelease, rhs.prerelease) where a != b {
            let an = numeric(a), bn = numeric(b)
            if an != bn { return an }
            return an ? (a.count, a) < (b.count, b) : a < b
        }
        return lhs.prerelease.count < rhs.prerelease.count
    }
}
