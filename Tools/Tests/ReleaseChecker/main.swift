import Foundation

private actor ReleaseHTTP: HTTPClient {
    let payload: Data
    private(set) var requests: [URL] = []
    init(_ payload: Data) { self.payload = payload }
    func get(_ url: URL, headers: [String: String]) async throws -> (Data, HTTPURLResponse) {
        requests.append(url)
        return (payload, HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil)!)
    }
}

/// CI-only authentication avoids the shared runner IP's anonymous API quota.
/// This file is compiled as a test executable and is never included in the app.
private struct CIReleaseHTTP: HTTPClient {
    let token: String?
    func get(_ url: URL, headers: [String: String]) async throws -> (Data, HTTPURLResponse) {
        var requestHeaders = headers
        if url.host == "api.github.com", url.path == "/repos/prateek54353/SONORA/releases",
           let token, !token.isEmpty {
            requestHeaders["Authorization"] = "Bearer " + token
        }

        // GitHub's API can take longer than the normal app timeout on a cold
        // macOS runner. The live probe is allowed a few bounded retries so a
        // transient runner/network delay does not fail the entire build after
        // all deterministic release-check tests have passed.
        var lastError: Error?
        for attempt in 0..<3 {
            do {
                return try await URLSessionHTTPClient(
                    cachePolicy: .reloadIgnoringLocalCacheData,
                    timeout: 60
                ).get(url, headers: requestHeaders)
            } catch {
                lastError = error
                guard attempt < 2,
                      let urlError = error as? URLError,
                      [.timedOut, .cannotConnectToHost, .networkConnectionLost,
                       .notConnectedToInternet, .cannotFindHost].contains(urlError.code) else {
                    throw error
                }
                try await Task.sleep(for: .seconds(Double(attempt + 1) * 2))
            }
        }
        throw lastError ?? URLError(.networkConnectionLost)
    }
}

@main struct ReleaseChecks {
    @MainActor static func main() async throws {
        precondition(AppBuildVersion.release(in: ["ErhuReleaseTag": "v0.1.0-amp.154"]) == "v0.1.0-amp.154")
        precondition(AppBuildVersion.release(in: ["AmpReleaseTag": "v0.1.0-amp.155", "ErhuReleaseTag": "v0.1.0-amp.154"]) == "v0.1.0-amp.155")
        let resigned: [String: Any] = ["AmpReleaseTag": "v0.1.0-amp.80", "CFBundleShortVersionString": "1.0.1",
                                       "CFBundleVersion": "1", "AmpBuildNumber": "80"]
        precondition(AppBuildVersion.version(in: resigned) == "0.1.0-amp.80")
        precondition(AppBuildVersion.build(in: resigned) == "80")
        precondition(AppBuildVersion.version(in: ["AmpReleaseTag": "$(AMP_RELEASE_TAG)", "AmpMarketingVersion": "0.1.0"]) == "0.1.0")
        let download = URL(string: "https://github.com/prateek54353/SONORA/releases/download/v0.1.0-amp.41/SONORA.ipa")!
        let update = AppRelease(id: 41, tag_name: "v0.1.0-amp.41", name: "SONORA", body: nil,
                                html_url: URL(string: "https://github.com/prateek54353/SONORA/releases/tag/v0.1.0-amp.41")!,
                                draft: false, prerelease: true,
                                assets: [.init(name: "SONORA.ipa", browser_download_url: download)])
        precondition(update.download(animated: false) == download)
        precondition(update.download(animated: true) == nil)
        let versionedDownload = URL(string: "https://github.com/prateek54353/SONORA/releases/download/v1.2.210/SONORA-v1.2.210.ipa")!
        let versionedUpdate = AppRelease(id: 210, tag_name: "v1.2.210", name: "SONORA v1.2.210", body: nil,
                                         html_url: URL(string: "https://github.com/prateek54353/SONORA/releases/tag/v1.2.210")!,
                                         draft: false, prerelease: true,
                                         assets: [.init(name: "SONORA-v1.2.210.ipa", browser_download_url: versionedDownload)])
        precondition(versionedUpdate.download(animated: false) == versionedDownload)
        precondition(versionedUpdate.download(animated: true) == nil)
        precondition(ReleaseChecker.result([update, versionedUpdate], installed: "v0.1.0-amp.209", animated: false) == .available(versionedUpdate))
        precondition(ReleaseChecker.result([update], installed: "v0.1.0-amp.35", animated: false) == .available(update))
        precondition(ReleaseChecker.result([update], installed: update.tag_name, animated: false) == .current)
        precondition(!AppRelease.official(URL(string: "https://github.com/another/amp/releases/tag/v9")!))
        precondition(!AppRelease.official(URL(string: "https://github.com/SRJW/amp/releases/tag/v9")!))
        precondition(!AppRelease.official(URL(string: "https://github.com/prateek54353/SONORA-malicious/releases/tag/v9")!))
        let suite = "sonora-release-tests." + UUID().uuidString
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        // An old repository cache must not suppress a fresh update check.
        defaults.set(Date(), forKey: "sonora.releases.checkedAt")
        defaults.set("old-etag", forKey: "sonora.releases.etag")
        let client = ReleaseHTTP(try JSONEncoder().encode([update]))
        let checker = ReleaseChecker(client: client, installed: "v0.1.0-amp.35", defaults: defaults, animated: false)
        await checker.check()
        precondition(checker.state == .available(update))
        let requests = await client.requests
        precondition(requests == [URL(string: "https://api.github.com/repos/prateek54353/SONORA/releases?per_page=30")!])
        let reopened = ReleaseChecker(client: client, installed: "v0.1.0-amp.35", defaults: defaults, animated: false)
        precondition(reopened.state == .available(update))
        // A release published while Library remains open is detected without opening Updates.
        let pollingSuite = "sonora-release-poll." + UUID().uuidString
        let pollingDefaults = UserDefaults(suiteName: pollingSuite)!
        defer { pollingDefaults.removePersistentDomain(forName: pollingSuite) }
        var now = Date()
        let changing = ChangingReleaseHTTP(try JSONEncoder().encode([update]))
        let polling = ReleaseChecker(client: changing, installed: update.tag_name, defaults: pollingDefaults,
                                     animated: false, clock: { now }, automaticChecksEnabled: true)
        await polling.checkOnOpen()
        precondition(polling.state == .current && polling.prompt == nil)
        await changing.replace(try JSONEncoder().encode([versionedUpdate]))
        now.addTimeInterval(ReleaseChecker.foregroundInterval - 1)
        await polling.checkInForeground()
        precondition(polling.prompt == nil)
        now.addTimeInterval(1)
        await polling.checkInForeground()
        precondition(polling.prompt == versionedUpdate)
        let pollingCount = await changing.count
        precondition(pollingCount == 2)
        polling.promptDidAppear(versionedUpdate)
        polling.dismissPrompt()
        now.addTimeInterval(ReleaseChecker.foregroundInterval)
        await polling.checkInForeground()
        precondition(polling.prompt == nil, "The same update must not nag after dismissal")

        // Verify that the current public GitHub response actually passes the app's decoder and filter.
        let live = ReleaseChecker(client: CIReleaseHTTP(token: ProcessInfo.processInfo.environment["AMP_CI_GITHUB_TOKEN"]),
                                  installed: "v0.1.0-amp.1", defaults: defaults, animated: false)
        await live.check(manual: true)
        switch live.state {
        case .available(let release):
            print("Release detection passed: migrated endpoint, cache, version comparison, URL validation and live \(release.tag_name)")
        case .failed("No published IPA for this artwork variant was found."):
            // The SONORA releases endpoint is valid but may be empty before the first IPA is published.
            print("Release detection passed: SONORA endpoint is reachable; no IPA release is published yet.")
        default:
            fatalError("Live GitHub release detection failed: \(live.state)")
        }
    }
}

private actor ChangingReleaseHTTP: HTTPClient {
    var payload: Data
    private(set) var count = 0
    init(_ payload: Data) { self.payload = payload }
    func replace(_ data: Data) { payload = data }
    func get(_ url: URL, headers: [String: String]) async throws -> (Data, HTTPURLResponse) {
        count += 1
        return (payload, HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil)!)
    }
}
