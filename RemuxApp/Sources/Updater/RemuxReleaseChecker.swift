import Foundation

/// Queries GitHub Releases for `Inighty/remux` and compares release tags against
/// the installed build.
enum RemuxReleaseChecker {
    struct Release: Equatable, Sendable {
        let tagName: String
        let displayVersion: String
        let url: URL
        let ipaURL: URL?
    }

    struct ReleaseVersion: Comparable, Equatable, Sendable {
        let numbers: [Int]
        let build: Int?

        init?(raw: String) {
            var trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else { return nil }
            if trimmed.hasPrefix("v") || trimmed.hasPrefix("V") {
                trimmed.removeFirst()
            }

            let basePart: String
            let buildNumber: Int?
            if let range = trimmed.range(of: "-build.", options: .caseInsensitive) {
                basePart = String(trimmed[..<range.lowerBound])
                let buildString = String(trimmed[range.upperBound...])
                guard let parsedBuild = Int(buildString) else { return nil }
                buildNumber = parsedBuild
            } else {
                basePart = trimmed
                buildNumber = nil
            }

            let parts = basePart.split(separator: ".")
            guard !parts.isEmpty else { return nil }
            var parsedNumbers: [Int] = []
            parsedNumbers.reserveCapacity(parts.count)
            for part in parts {
                guard let number = Int(part) else { return nil }
                parsedNumbers.append(number)
            }

            self.numbers = parsedNumbers
            self.build = buildNumber
        }

        init(numbers: [Int], build: Int?) {
            self.numbers = numbers
            self.build = build
        }

        static func < (lhs: ReleaseVersion, rhs: ReleaseVersion) -> Bool {
            let count = max(lhs.numbers.count, rhs.numbers.count)
            for index in 0..<count {
                let left = index < lhs.numbers.count ? lhs.numbers[index] : 0
                let right = index < rhs.numbers.count ? rhs.numbers[index] : 0
                if left != right {
                    return left < right
                }
            }
            let leftBuild = lhs.build ?? 0
            let rightBuild = rhs.build ?? 0
            return leftBuild < rightBuild
        }
    }

    enum CheckError: LocalizedError, Equatable {
        case invalidHTTPStatus(Int)
        case invalidPayload

        var errorDescription: String? {
            switch self {
            case .invalidHTTPStatus(let statusCode):
                return "GitHub returned HTTP \(statusCode) while checking for updates."
            case .invalidPayload:
                return "Could not read release information from GitHub."
            }
        }
    }

    static let repositorySlug = "Inighty/remux"
    static let latestReleaseAPIURL = URL(string: "https://api.github.com/repos/\(repositorySlug)/releases/latest")!
    static let releasesPageURL = URL(string: "https://github.com/\(repositorySlug)/releases/latest")!

    /// Release tag injected at CI build time (for example `v0.1.0-build.12`), if present.
    static var installedReleaseTag: String? {
        guard let raw = Bundle.main.infoDictionary?["RemuxReleaseTag"] as? String else { return nil }
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }

    static var currentShortVersion: String {
        Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "0.1.0"
    }

    static var currentBundleVersion: String? {
        Bundle.main.infoDictionary?["CFBundleVersion"] as? String
    }

    static var currentDisplayVersion: String {
        if let tag = installedReleaseTag {
            return formatDisplayVersion(fromTag: tag)
        }
        if let build = currentBundleVersion, !build.isEmpty {
            return "\(currentShortVersion) (\(build))"
        }
        return currentShortVersion
    }

    static var currentReleaseVersion: ReleaseVersion {
        if let tag = installedReleaseTag, let parsed = ReleaseVersion(raw: tag) {
            return parsed
        }
        return ReleaseVersion(raw: currentShortVersion) ?? ReleaseVersion(numbers: [0], build: nil)
    }

    static func latest(session: URLSession = .shared) async throws -> Release {
        var request = URLRequest(url: latestReleaseAPIURL)
        request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        request.timeoutInterval = 15

        var lastError: Error?
        for attempt in 0..<3 {
            do {
                let (data, response) = try await session.data(for: request)
                if let httpResponse = response as? HTTPURLResponse,
                   !(200...299).contains(httpResponse.statusCode) {
                    throw CheckError.invalidHTTPStatus(httpResponse.statusCode)
                }
                return try parseRelease(from: data)
            } catch let urlError as URLError where isTransientNetworkError(urlError) && attempt < 2 {
                lastError = urlError
                try await Task.sleep(nanoseconds: 500_000_000)
            }
        }
        throw lastError ?? CheckError.invalidPayload
    }

    static func isTransientNetworkError(_ error: Error) -> Bool {
        let nsError = error as NSError
        guard nsError.domain == NSURLErrorDomain else { return false }
        return [
            NSURLErrorNetworkConnectionLost, // -1005
            NSURLErrorTimedOut,              // -1001
            NSURLErrorNotConnectedToInternet // -1009
        ].contains(nsError.code)
    }

    static func mirroredURL(for originalURL: URL, mirrorPrefix: String) -> URL {
        let trimmed = mirrorPrefix.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return originalURL }
        let withScheme = trimmed.contains("://") ? trimmed : "https://\(trimmed)"
        let normalized = withScheme.hasSuffix("/") ? withScheme : "\(withScheme)/"
        return URL(string: normalized + originalURL.absoluteString) ?? originalURL
    }

    static func parseRelease(from data: Data) throws -> Release {
        guard let object = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              let tag = object["tag_name"] as? String,
              let htmlString = object["html_url"] as? String,
              let htmlURL = URL(string: htmlString)
        else {
            throw CheckError.invalidPayload
        }

        let assets = object["assets"] as? [[String: Any]] ?? []
        let ipaAsset = assets.first {
            ($0["name"] as? String)?.lowercased().hasSuffix(".ipa") == true
        }
        let ipaURL = (ipaAsset?["browser_download_url"] as? String).flatMap(URL.init(string:))

        return Release(
            tagName: tag,
            displayVersion: formatDisplayVersion(fromTag: tag),
            url: htmlURL,
            ipaURL: ipaURL
        )
    }

    static func isNewer(_ remoteTag: String, than localTagOrVersion: String) -> Bool {
        guard let remote = ReleaseVersion(raw: remoteTag),
              let local = ReleaseVersion(raw: localTagOrVersion)
        else {
            return false
        }
        return local < remote
    }

    static func isNewer(_ release: Release) -> Bool {
        guard let remote = ReleaseVersion(raw: release.tagName) else {
            return false
        }
        return currentReleaseVersion < remote
    }

    static func formatDisplayVersion(fromTag tag: String) -> String {
        let stripped = tag.hasPrefix("v") || tag.hasPrefix("V") ? String(tag.dropFirst()) : tag
        if let range = stripped.range(of: "-build.", options: .caseInsensitive) {
            let base = String(stripped[..<range.lowerBound])
            let build = String(stripped[range.upperBound...])
            return "\(base) (Build \(build))"
        }
        return stripped
    }
}
