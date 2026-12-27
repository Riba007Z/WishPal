import Foundation

public struct SemVer: Equatable, Comparable, Sendable {
    public let major: Int
    public let minor: Int
    public let patch: Int
    public let revision: Int
    public let prerelease: String?

    public init(major: Int, minor: Int, patch: Int = 0, revision: Int = 0, prerelease: String? = nil) {
        self.major = major
        self.minor = minor
        self.patch = patch
        self.revision = revision
        self.prerelease = prerelease
    }

    public static func < (lhs: SemVer, rhs: SemVer) -> Bool {
        GitHubUpdateService.compareSemVer(lhs, rhs) < 0
    }
}

public struct UpdateCheckResult: Sendable {
    public let isUpdateAvailable: Bool
    public let latestTag: String
    public let releaseURL: String
    public let downloadURL: String?
    public let assetFileName: String?
    /// Timestamp of the selected downloadable asset (`asset.updated_at`), falling back to `release.published_at`.
    public let publishedAt: Date?
    /// Optional CI build number extracted from release notes (`build:<N>`) or tag suffix.
    public let buildNumber: Int?
    /// Optional semantic version extracted from `tag_name` or release `name` (`vX.Y.Z` or `vX.Y.Z-preview-N`).
    public let releaseVersion: String?
    /// GitHub API asset endpoint (`asset.url`) required for authenticated downloads of draft release assets.
    public let apiAssetURL: String?
    /// True when the release is marked `draft` or `prerelease` on GitHub.
    public let isPrereleaseOrDraft: Bool

    public init(
        isUpdateAvailable: Bool,
        latestTag: String,
        releaseURL: String,
        downloadURL: String? = nil,
        assetFileName: String? = nil,
        publishedAt: Date? = nil,
        buildNumber: Int? = nil,
        releaseVersion: String? = nil,
        apiAssetURL: String? = nil,
        isPrereleaseOrDraft: Bool = false
    ) {
        self.isUpdateAvailable = isUpdateAvailable
        self.latestTag = latestTag
        self.releaseURL = releaseURL
        self.downloadURL = downloadURL
        self.assetFileName = assetFileName
        self.publishedAt = publishedAt
        self.buildNumber = buildNumber
        self.releaseVersion = releaseVersion
        self.apiAssetURL = apiAssetURL
        self.isPrereleaseOrDraft = isPrereleaseOrDraft
    }

    public var displayLabel: String {
        if let ver = releaseVersion, !ver.isEmpty {
            if let build = buildNumber {
                return "v\(ver) (build \(build))"
            }
            return "v\(ver)"
        }
        if let build = buildNumber {
            return "\(latestTag) (build \(build))"
        }
        return latestTag
    }
}

public final class GitHubUpdateService: @unchecked Sendable {
    public static let defaultRepos: [String] = [
        "po6431/DiscountReminder",
        "Riba007Z/WishPal"
    ]

    private static let defaultReleaseAPIs: [URL] = defaultRepos.compactMap {
        URL(string: "https://api.github.com/repos/\($0)/releases/latest")
    }

    private let session: URLSession
    private let releaseAPIs: [URL]
    private let repos: [String]

    public init(session: URLSession = .shared, releaseAPIs: [URL]? = nil, repos: [String]? = nil) {
        self.session = session
        if let repos, !repos.isEmpty {
            self.repos = repos
            self.releaseAPIs = releaseAPIs ?? repos.compactMap {
                URL(string: "https://api.github.com/repos/\($0)/releases/latest")
            }
        } else {
            self.repos = Self.defaultRepos
            self.releaseAPIs = releaseAPIs ?? Self.defaultReleaseAPIs
        }
    }

    // MARK: - Maintainer Verification (Owner Preview Channel)

    public func verifyRepoMaintainer(githubToken: String) async -> Bool {
        let token = githubToken.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !token.isEmpty else { return false }

        for repo in repos {
            if await verifyRepoMaintainer(repo: repo, githubToken: token) {
                return true
            }
        }
        return false
    }

    private func verifyRepoMaintainer(repo: String, githubToken: String) async -> Bool {
        guard let url = URL(string: "https://api.github.com/repos/\(repo)") else { return false }
        var req = URLRequest(url: url, timeoutInterval: 8)
        req.cachePolicy = .reloadIgnoringLocalCacheData
        req.setValue("WishPal-macOS", forHTTPHeaderField: "User-Agent")
        req.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        req.setValue("Bearer \(githubToken)", forHTTPHeaderField: "Authorization")

        do {
            let (data, response) = try await session.data(for: req)
            guard let http = response as? HTTPURLResponse, (200...299).contains(http.statusCode) else {
                return false
            }
            return Self.parseRepoMaintainerPermissionJSON(data)
        } catch {
            return false
        }
    }

    public static func parseRepoMaintainerPermissionJSON(_ data: Data) -> Bool {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let perms = root["permissions"] as? [String: Any] else {
            return false
        }
        let admin = (perms["admin"] as? Bool) ?? false
        let maintain = (perms["maintain"] as? Bool) ?? false
        let push = (perms["push"] as? Bool) ?? false
        return admin || maintain || push
    }

    // MARK: - Update Check

    public func checkForUpdate(
        currentVersion: String,
        includeOwnerPreviews: Bool = false,
        githubToken: String? = nil,
        currentVersionTag: String? = nil
    ) async -> UpdateCheckResult? {
        let trimmedToken = githubToken?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if includeOwnerPreviews, !trimmedToken.isEmpty {
            for repo in repos {
                guard await verifyRepoMaintainer(repo: repo, githubToken: trimmedToken) else {
                    continue
                }
                guard let url = URL(string: "https://api.github.com/repos/\(repo)/releases?per_page=20") else {
                    continue
                }
                var req = URLRequest(url: url, timeoutInterval: 10)
                req.cachePolicy = .reloadIgnoringLocalCacheData
                req.setValue("WishPal-macOS", forHTTPHeaderField: "User-Agent")
                req.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
                req.setValue("Bearer \(trimmedToken)", forHTTPHeaderField: "Authorization")

                do {
                    let (data, response) = try await session.data(for: req)
                    if let http = response as? HTTPURLResponse, !(200...299).contains(http.statusCode) {
                        continue
                    }
                    if let parsed = Self.parseReleasesListJSON(
                        data,
                        currentVersion: currentVersion,
                        currentVersionTag: currentVersionTag
                    ) {
                        return parsed
                    }
                } catch {
                    continue
                }
            }
            return nil
        }

        for apiURL in releaseAPIs {
            var req = URLRequest(url: apiURL, timeoutInterval: 8)
            req.cachePolicy = .reloadIgnoringLocalCacheData
            req.setValue("WishPal-macOS", forHTTPHeaderField: "User-Agent")
            req.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")

            do {
                let (data, response) = try await session.data(for: req)
                if let http = response as? HTTPURLResponse, !(200...299).contains(http.statusCode) {
                    continue
                }
                if let parsed = Self.parseLatestReleaseJSON(
                    data,
                    currentVersion: currentVersion,
                    currentVersionTag: currentVersionTag
                ) {
                    return parsed
                }
            } catch {
                continue
            }
        }
        return nil
    }

    /// Checks whether a newer commit exists on the fork's `apple` branch.
    public func checkLatestBranchCommit(
        repo: String = "po6431/DiscountReminder",
        branch: String = "apple"
    ) async -> (sha: String, message: String, htmlURL: String)? {
        guard let url = URL(string: "https://api.github.com/repos/\(repo)/commits/\(branch)") else {
            return nil
        }
        var req = URLRequest(url: url, timeoutInterval: 8)
        req.cachePolicy = .reloadIgnoringLocalCacheData
        req.setValue("WishPal-macOS", forHTTPHeaderField: "User-Agent")
        req.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")

        do {
            let (data, response) = try await session.data(for: req)
            if let http = response as? HTTPURLResponse, !(200...299).contains(http.statusCode) {
                return nil
            }
            guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let sha = root["sha"] as? String,
                  let htmlURL = root["html_url"] as? String else {
                return nil
            }
            let commitDict = root["commit"] as? [String: Any]
            let fullMsg = (commitDict?["message"] as? String) ?? ""
            let firstLine = fullMsg.split(separator: "\n", maxSplits: 1).first.map(String.init) ?? ""
            return (sha: sha, message: firstLine, htmlURL: htmlURL)
        } catch {
            return nil
        }
    }

    /// Downloads a release asset (.zip or .dmg) to a temporary file URL with progress callbacks (0.0...1.0).
    /// When `githubToken` and `apiAssetURL` are both non-empty, performs an authenticated GitHub API asset
    /// download (required for draft releases).
    public func downloadAsset(
        from urlString: String,
        suggestedFileName: String?,
        githubToken: String? = nil,
        apiAssetURL: String? = nil,
        onProgress: @escaping @Sendable (Double) -> Void
    ) async throws -> URL {
        let trimmedToken = githubToken?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let trimmedApiURL = apiAssetURL?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let useAuthenticatedAPI = !trimmedToken.isEmpty && !trimmedApiURL.isEmpty

        let targetURLString = useAuthenticatedAPI ? trimmedApiURL : urlString
        guard let url = URL(string: targetURLString) else {
            throw NSError(domain: "GitHubUpdateService", code: 1, userInfo: [NSLocalizedDescriptionKey: "Invalid download URL."])
        }

        var req = URLRequest(url: url, timeoutInterval: 180)
        req.cachePolicy = .reloadIgnoringLocalCacheData
        req.setValue("WishPal-macOS", forHTTPHeaderField: "User-Agent")
        if useAuthenticatedAPI {
            req.setValue("Bearer \(trimmedToken)", forHTTPHeaderField: "Authorization")
            req.setValue("application/octet-stream", forHTTPHeaderField: "Accept")
        }

        let (bytes, response) = try await session.bytes(for: req)
        if let http = response as? HTTPURLResponse, !(200...299).contains(http.statusCode) {
            throw NSError(
                domain: "GitHubUpdateService",
                code: http.statusCode,
                userInfo: [NSLocalizedDescriptionKey: "Download failed with HTTP \(http.statusCode)."]
            )
        }

        let expectedLength = response.expectedContentLength
        let fileName = (suggestedFileName?.isEmpty == false) ? suggestedFileName! : url.lastPathComponent
        let destDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("WishPalUpdate-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: destDir, withIntermediateDirectories: true)
        let destURL = destDir.appendingPathComponent(fileName.isEmpty ? "WishPal-macOS.zip" : fileName)

        FileManager.default.createFile(atPath: destURL.path, contents: nil)
        let handle = try FileHandle(forWritingTo: destURL)
        defer { try? handle.close() }

        var buffer = Data()
        buffer.reserveCapacity(65536)
        var received: Int64 = 0
        var lastReported: Double = -1

        for try await byte in bytes {
            buffer.append(byte)
            received += 1
            if buffer.count >= 65536 {
                try handle.write(contentsOf: buffer)
                buffer.removeAll(keepingCapacity: true)
                if expectedLength > 0 {
                    let progress = min(1.0, Double(received) / Double(expectedLength))
                    if progress - lastReported >= 0.02 {
                        lastReported = progress
                        onProgress(progress)
                    }
                }
            }
        }
        if !buffer.isEmpty {
            try handle.write(contentsOf: buffer)
        }
        onProgress(1.0)
        return destURL
    }

    // MARK: - Release Parsing

    public static func parseLatestReleaseJSON(
        _ data: Data,
        currentVersion: String,
        currentVersionTag: String? = nil
    ) -> UpdateCheckResult? {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return nil
        }
        return parseSingleReleaseElement(
            root,
            currentVersion: currentVersion,
            isOwnerChannel: false,
            currentVersionTag: currentVersionTag
        )
    }

    public static func parseReleasesListJSON(
        _ data: Data,
        currentVersion: String,
        currentVersionTag: String? = nil
    ) -> UpdateCheckResult? {
        guard let array = try? JSONSerialization.jsonObject(with: data) as? [[String: Any]] else {
            return nil
        }

        var best: UpdateCheckResult?
        var bestSemVer: SemVer?
        var bestHasAsset = false

        for item in array {
            guard let candidate = parseSingleReleaseElement(
                item,
                currentVersion: currentVersion,
                isOwnerChannel: true,
                currentVersionTag: currentVersionTag
            ) else {
                continue
            }

            let candidateSemVer = candidate.releaseVersion.flatMap(tryParseSemVer)
                ?? tryParseSemVer(candidate.latestTag)
            guard let semVer = candidateSemVer else { continue }

            let hasAsset = (candidate.downloadURL?.isEmpty == false) || (candidate.apiAssetURL?.isEmpty == false)

            if let existing = best, let existingSemVer = bestSemVer {
                if hasAsset != bestHasAsset {
                    if hasAsset {
                        best = candidate
                        bestSemVer = semVer
                        bestHasAsset = hasAsset
                    }
                    continue
                }
                let cmp = compareSemVer(semVer, existingSemVer)
                if cmp > 0 {
                    best = candidate
                    bestSemVer = semVer
                    bestHasAsset = hasAsset
                } else if cmp == 0 {
                    let candBuild = candidate.buildNumber ?? 0
                    let existBuild = existing.buildNumber ?? 0
                    if candBuild > existBuild ||
                        (candBuild == existBuild && (candidate.publishedAt ?? .distantPast) > (existing.publishedAt ?? .distantPast)) {
                        best = candidate
                        bestSemVer = semVer
                        bestHasAsset = hasAsset
                    }
                }
            } else {
                best = candidate
                bestSemVer = semVer
                bestHasAsset = hasAsset
            }
        }

        return best
    }

    private static func parseSingleReleaseElement(
        _ root: [String: Any],
        currentVersion: String,
        isOwnerChannel: Bool,
        currentVersionTag: String?
    ) -> UpdateCheckResult? {
        guard let tag = (root["tag_name"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines),
              let htmlURL = (root["html_url"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines),
              !tag.isEmpty, !htmlURL.isEmpty else {
            return nil
        }

        let releaseName = (root["name"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let releaseBody = (root["body"] as? String) ?? ""
        let isDraft = (root["draft"] as? Bool) ?? false
        let isPrerelease = (root["prerelease"] as? Bool) ?? false
        let isPreview = isDraft || isPrerelease

        let extractedVersion = extractVersionString(from: tag) ?? extractVersionString(from: releaseName)
        var isNewer = false
        if let versionStr = extractedVersion {
            isNewer = isReleaseNewerThanCurrent(
                releaseTag: versionStr,
                currentVersion: currentVersion,
                currentVersionTag: currentVersionTag
            )
        }
        if !isOwnerChannel && isPreview {
            isNewer = false
        }

        let buildNumber = extractBuildNumber(from: releaseBody)

        var downloadURL: String?
        var apiAssetURL: String?
        var assetName: String?
        var assetUpdatedAt: Date?

        if let assets = root["assets"] as? [[String: Any]] {
            // Prefer .zip for fastest extraction & replacement, fallback to .dmg
            var dmgFallback: (name: String, dl: String?, apiURL: String?, updated: Date?)?
            for asset in assets {
                guard let name = asset["name"] as? String else { continue }
                let dl = (asset["browser_download_url"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
                let apiURL = (asset["url"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
                let hasValidURL = (dl?.isEmpty == false) || (apiURL?.isEmpty == false)
                guard hasValidURL else { continue }

                let updated = (asset["updated_at"] as? String).flatMap(DateFormatting.date(fromISO8601:))
                let lower = name.lowercased()
                if lower.contains("macos") && lower.hasSuffix(".zip") {
                    downloadURL = (dl?.isEmpty == false) ? dl : nil
                    apiAssetURL = (apiURL?.isEmpty == false) ? apiURL : nil
                    assetName = name
                    assetUpdatedAt = updated
                    break
                } else if lower.hasSuffix(".dmg") && dmgFallback == nil {
                    dmgFallback = (
                        name,
                        (dl?.isEmpty == false) ? dl : nil,
                        (apiURL?.isEmpty == false) ? apiURL : nil,
                        updated
                    )
                }
            }
            if downloadURL == nil && apiAssetURL == nil, let fallback = dmgFallback {
                downloadURL = fallback.dl
                apiAssetURL = fallback.apiURL
                assetName = fallback.name
                assetUpdatedAt = fallback.updated
            }
        }

        // CRITICAL: For rolling releases (like `macos-latest`), `release.published_at` stays frozen
        // at initial tag creation; `asset.updated_at` accurately reflects the latest uploaded build.
        let releasePublishedAt = (root["published_at"] as? String).flatMap(DateFormatting.date(fromISO8601:))
        let effectiveDate = assetUpdatedAt ?? releasePublishedAt

        return UpdateCheckResult(
            isUpdateAvailable: isNewer,
            latestTag: tag,
            releaseURL: htmlURL,
            downloadURL: downloadURL,
            assetFileName: assetName,
            publishedAt: effectiveDate,
            buildNumber: buildNumber,
            releaseVersion: extractedVersion,
            apiAssetURL: apiAssetURL,
            isPrereleaseOrDraft: isPreview
        )
    }

    // MARK: - SemVer Parsing & Comparison

    public static func tryParseSemVer(_ raw: String) -> SemVer? {
        var cleaned = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleaned.isEmpty else { return nil }
        if cleaned.lowercased().hasPrefix("v") {
            cleaned.removeFirst()
        }
        if let plus = cleaned.firstIndex(of: "+") {
            cleaned = String(cleaned[..<plus])
        }
        var prerelease: String?
        if let dash = cleaned.firstIndex(of: "-") {
            let pre = String(cleaned[cleaned.index(after: dash)...]).trimmingCharacters(in: .whitespacesAndNewlines)
            if !pre.isEmpty {
                prerelease = pre
            }
            cleaned = String(cleaned[..<dash])
        }
        let rawParts = cleaned.split(separator: ".", omittingEmptySubsequences: false)
        guard (2...4).contains(rawParts.count) else { return nil }
        var nums: [Int] = []
        nums.reserveCapacity(rawParts.count)
        for part in rawParts {
            guard let n = Int(part), n >= 0 else { return nil }
            nums.append(n)
        }
        return SemVer(
            major: nums[0],
            minor: nums[1],
            patch: nums.count >= 3 ? nums[2] : 0,
            revision: nums.count >= 4 ? nums[3] : 0,
            prerelease: prerelease
        )
    }

    public static func compareSemVer(_ lhs: SemVer, _ rhs: SemVer) -> Int {
        if lhs.major != rhs.major { return lhs.major < rhs.major ? -1 : 1 }
        if lhs.minor != rhs.minor { return lhs.minor < rhs.minor ? -1 : 1 }
        if lhs.patch != rhs.patch { return lhs.patch < rhs.patch ? -1 : 1 }
        if lhs.revision != rhs.revision { return lhs.revision < rhs.revision ? -1 : 1 }

        switch (lhs.prerelease, rhs.prerelease) {
        case (nil, nil):
            return 0
        case (nil, .some):
            return 1 // stable > prerelease
        case (.some, nil):
            return -1 // prerelease < stable
        case (.some(let lPre), .some(let rPre)):
            let lTokens = lPre.split(whereSeparator: { $0 == "." || $0 == "-" }).map(String.init)
            let rTokens = rPre.split(whereSeparator: { $0 == "." || $0 == "-" }).map(String.init)
            let count = min(lTokens.count, rTokens.count)
            for i in 0..<count {
                let lt = lTokens[i]
                let rt = rTokens[i]
                if let ln = Int(lt), let rn = Int(rt) {
                    if ln != rn { return ln < rn ? -1 : 1 }
                } else {
                    let cmp = lt.lowercased().compare(rt.lowercased())
                    if cmp == .orderedAscending { return -1 }
                    if cmp == .orderedDescending { return 1 }
                }
            }
            if lTokens.count != rTokens.count {
                return lTokens.count < rTokens.count ? -1 : 1
            }
            return 0
        }
    }

    public static func isReleaseNewerThanCurrent(
        releaseTag: String,
        currentVersion: String,
        currentVersionTag: String? = nil
    ) -> Bool {
        let effectiveCurrent = (currentVersionTag?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false)
            ? currentVersionTag!
            : currentVersion
        guard let releaseVer = tryParseSemVer(releaseTag) ?? extractVersionString(from: releaseTag).flatMap(tryParseSemVer),
              let currentVer = tryParseSemVer(effectiveCurrent) ?? extractVersionString(from: effectiveCurrent).flatMap(tryParseSemVer) else {
            return false
        }
        return compareSemVer(releaseVer, currentVer) > 0
    }

    private static func extractVersionString(from raw: String) -> String? {
        guard let regex = try? NSRegularExpression(pattern: #"v?(\d+\.\d+(?:\.\d+){0,2}(?:-[0-9A-Za-z]+(?:[.-][0-9A-Za-z]+)*)?)"#),
              let match = regex.firstMatch(in: raw, range: NSRange(raw.startIndex..., in: raw)),
              let range = Range(match.range(at: 1), in: raw) else {
            return nil
        }
        return String(raw[range])
    }

    private static func extractBuildNumber(from body: String) -> Int? {
        guard let regex = try? NSRegularExpression(pattern: "\\bbuild[:\\s#]+(\\d+)\\b", options: [.caseInsensitive]),
              let match = regex.firstMatch(in: body, range: NSRange(body.startIndex..., in: body)),
              let range = Range(match.range(at: 1), in: body) else {
            return nil
        }
        return Int(body[range])
    }
}
