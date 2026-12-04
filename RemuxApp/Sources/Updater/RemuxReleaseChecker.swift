import Foundation

/// Queries GitHub Releases for `Inighty/remux` and compares release tags against
/// the installed build.
enum RemuxReleaseChecker {
    struct Release: Equatable, Sendable {
        let tagName: String
        let displayVersion: String
        let url: URL
        let ipaURL: URL?
        let changelog: [String]

        init(
            tagName: String,
            displayVersion: String,
            url: URL,
            ipaURL: URL?,
            changelog: [String] = []
        ) {
            self.tagName = tagName
            self.displayVersion = displayVersion
            self.url = url
            self.ipaURL = ipaURL
            self.changelog = changelog
        }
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

    static func latest(
        session: URLSession = .shared,
        installedTag: String? = RemuxReleaseChecker.installedReleaseTag
    ) async throws -> Release {
        var request = URLRequest(url: latestReleaseAPIURL)
        request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        request.timeoutInterval = 15

        var lastError: Error?
        var release: Release?
        for attempt in 0..<3 {
            do {
                let (data, response) = try await session.data(for: request)
                if let httpResponse = response as? HTTPURLResponse,
                   !(200...299).contains(httpResponse.statusCode) {
                    throw CheckError.invalidHTTPStatus(httpResponse.statusCode)
                }
                release = try parseRelease(from: data)
                break
            } catch let urlError as URLError where isTransientNetworkError(urlError) && attempt < 2 {
                lastError = urlError
                try await Task.sleep(nanoseconds: 500_000_000)
            }
        }
        guard let parsedRelease = release else {
            throw lastError ?? CheckError.invalidPayload
        }

        if let installedTag,
           installedTag != parsedRelease.tagName,
           isNewer(parsedRelease),
           let compareChanges = await fetchCompareChangelog(
               from: installedTag,
               to: parsedRelease.tagName,
               session: session
           ),
           !compareChanges.isEmpty {
            return Release(
                tagName: parsedRelease.tagName,
                displayVersion: parsedRelease.displayVersion,
                url: parsedRelease.url,
                ipaURL: parsedRelease.ipaURL,
                changelog: compareChanges
            )
        }
        return parsedRelease
    }

    private static func fetchCompareChangelog(
        from baseTag: String,
        to headTag: String,
        session: URLSession
    ) async -> [String]? {
        let allowed = CharacterSet.urlPathAllowed
        guard let encodedBase = baseTag.addingPercentEncoding(withAllowedCharacters: allowed),
              let encodedHead = headTag.addingPercentEncoding(withAllowedCharacters: allowed),
              let compareURL = URL(string: "https://api.github.com/repos/\(repositorySlug)/compare/\(encodedBase)...\(encodedHead)")
        else {
            return nil
        }

        var request = URLRequest(url: compareURL)
        request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        request.timeoutInterval = 8

        guard let (data, response) = try? await session.data(for: request),
              let httpResponse = response as? HTTPURLResponse,
              (200...299).contains(httpResponse.statusCode)
        else {
            return nil
        }
        return parseCompareCommits(from: data)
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
            ipaURL: ipaURL,
            changelog: extractReleaseNotes(from: object["body"] as? String)
        )
    }

    static func parseCompareCommits(from data: Data, limit: Int = 25) -> [String] {
        guard let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let commits = object["commits"] as? [[String: Any]]
        else {
            return []
        }

        let messages: [String] = commits.compactMap { entry in
            guard let commit = entry["commit"] as? [String: Any],
                  let message = commit["message"] as? String
            else {
                return nil
            }
            let firstLine = message
                .split(separator: "\n", maxSplits: 1, omittingEmptySubsequences: true)
                .first
                .map { String($0).trimmingCharacters(in: .whitespacesAndNewlines) }
            guard let firstLine, !firstLine.isEmpty else { return nil }
            return firstLine
        }

        let nonMerge = messages.filter { line in
            !line.hasPrefix("Merge pull request ")
                && !line.hasPrefix("Merge upstream ")
                && !line.hasPrefix("Merge branch ")
                && !line.hasPrefix("Merge remote-tracking ")
        }

        let selected = nonMerge.isEmpty ? messages : nonMerge
        var uniqueReversed: [String] = []
        var seen: Set<String> = []
        for line in selected.reversed() where seen.insert(line).inserted {
            uniqueReversed.append(line)
        }

        if uniqueReversed.count > limit {
            let extraCount = uniqueReversed.count - limit
            return Array(uniqueReversed.prefix(limit)) + ["… and \(extraCount) more commit(s)"]
        }
        return uniqueReversed
    }

    static func extractReleaseNotes(from body: String?) -> [String] {
        guard let body else { return [] }
        let lines = body.components(separatedBy: .newlines)

        let preferredHeaders = [
            "#### Upstream Sync",
            "#### What's Changed",
            "### What's Changed",
            "#### Changelog",
            "### Changelog"
        ]

        var collecting = false
        var collected: [String] = []

        for rawLine in lines {
            let trimmed = rawLine.trimmingCharacters(in: .whitespaces)
            if preferredHeaders.contains(where: { trimmed.caseInsensitiveCompare($0) == .orderedSame }) {
                collecting = true
                continue
            }
            if collecting {
                if trimmed.hasPrefix("#") || trimmed == "---" {
                    break
                }
                if let cleaned = cleanBulletLine(trimmed) {
                    collected.append(cleaned)
                }
            }
        }

        if !collected.isEmpty {
            return collected
        }

        // Fallback for custom release bodies without known headers: strip boilerplate sections.
        var skipSection = false
        var fallback: [String] = []
        for rawLine in lines {
            let trimmed = rawLine.trimmingCharacters(in: .whitespaces)
            if trimmed.hasPrefix("#") {
                let lower = trimmed.lowercased()
                skipSection = lower.contains("安装包直接下载")
                    || lower.contains("remux ios client")
                    || lower.contains("sideloading")
                continue
            }
            if skipSection || trimmed.isEmpty || trimmed == "---" {
                continue
            }
            if let cleaned = cleanBulletLine(trimmed) {
                fallback.append(cleaned)
            }
        }
        return fallback
    }

    private static func cleanBulletLine(_ line: String) -> String? {
        var text = line.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return nil }
        if text.hasPrefix("- ") || text.hasPrefix("* ") {
            text = String(text.dropFirst(2)).trimmingCharacters(in: .whitespaces)
        }
        text = text.replacingOccurrences(of: "**", with: "")
        text = text.replacingOccurrences(of: "`", with: "")
        return text.isEmpty ? nil : text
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
