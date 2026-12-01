import Foundation
import FriendStorePackages
import FriendStoreRegistry

public enum UpdateError: String, LocalizedError {
    case source = "Проверьте адрес источника или имя репозитория."
    case metadata = "Источник вернул некорректные метаданные обновления."
    case asset = "У релиза нет подходящего IPA. Для нескольких файлов укажите точное имя."
    case unbound = "Для записи не выбран источник обновлений."
    case stale = "Предложение изменилось. Проверьте версию и подтвердите загрузку снова."
    case busy = "Для приложения уже выполняется операция."
    case capacity = "Две загрузки уже выполняются."
    public var errorDescription: String? { rawValue }
}

public enum ReleaseCatalog {
    public static func endpoint(_ source: UpdateSource) throws -> URL {
        switch source {
        case .manifest(let url):
            guard HTTPSClient.permitted(url) else { throw PackageError.insecureURL }
            return url
        case let .github(repository, asset):
            let pieces = repository.components(separatedBy: "/")
            let permitted = CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789._-")
            guard pieces.count == 2, pieces.allSatisfy({ !$0.isEmpty && $0 != "." && $0 != ".." &&
                $0.utf8.count <= 100 && $0.unicodeScalars.allSatisfy(permitted.contains) }),
                  asset == nil || (asset!.lowercased().hasSuffix(".ipa") && !asset!.contains("/") && asset!.count <= 255),
                  let url = URL(string: "https://api.github.com/repos/\(repository)/releases/latest") else { throw UpdateError.source }
            return url
        }
    }

    public static func latest(_ source: UpdateSource, bundleID: String, transport: any HTTPSFetching,
                              timeout: TimeInterval = 12) async throws -> AppRelease {
        let url = try endpoint(source)
        let data = try await transport.fetch(url, limit: 512 * 1024, into: nil, timeout: timeout)
        let decoder = JSONDecoder()
        let release: AppRelease
        do {
            switch source {
            case .manifest:
                struct Manifest: Decodable {
                    let bundleID: String
                    let version: String
                    let url: URL
                    let size: Int
                    let sha256: String
                }
                let m = try decoder.decode(Manifest.self, from: data)
                guard m.bundleID == bundleID else { throw PackageError.identity }
                release = AppRelease(version: m.version, url: m.url, size: m.size, sha256: m.sha256.lowercased())
            case let .github(_, assetName):
                struct Release: Decodable {
                    struct Asset: Decodable {
                        let name: String
                        let size: Int
                        let browser_download_url: URL
                        let digest: String?
                    }
                    let tag_name: String
                    let draft: Bool
                    let prerelease: Bool
                    let assets: [Asset]
                }
                let item = try decoder.decode(Release.self, from: data)
                guard !item.draft, !item.prerelease else { throw UpdateError.metadata }
                let matches = item.assets.filter { $0.name.lowercased().hasSuffix(".ipa") && (assetName == nil || $0.name == assetName) }
                guard matches.count == 1, let asset = matches.first else { throw UpdateError.asset }
                var digest: String?
                if let published = asset.digest {
                    guard published.hasPrefix("sha256:") else { throw UpdateError.metadata }
                    digest = String(published.dropFirst(7)).lowercased()
                }
                release = AppRelease(version: item.tag_name, url: asset.browser_download_url, size: asset.size, sha256: digest)
            }
        } catch is DecodingError { throw UpdateError.metadata }
        guard AppVersion(release.version) != nil, HTTPSClient.permitted(release.url),
              (1...PackageManager.maximumSize).contains(release.size),
              release.sha256.map(PackageDigest.valid) != false else { throw UpdateError.metadata }
        return release
    }
}
