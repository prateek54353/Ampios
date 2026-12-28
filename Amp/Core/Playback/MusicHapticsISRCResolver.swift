import Foundation

/// Finds catalog ISRCs for local files that don't carry one in their audio tags.
/// Music Haptics uses the ISRC to match a local recording to Apple's haptic track catalog.
enum MusicHapticsISRCResolver {
    private struct SearchResponse: Decodable {
        let recordings: [Recording]
    }

    private struct Recording: Decodable {
        let title: String
        let score: Int?
        let isrcs: [String]?
    }

    private static let endpoint = URL(string: "https://musicbrainz.org/ws/2/recording/")!

    static func resolve(artist: String, title: String) async -> String? {
        let cleanArtist = artist.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanTitle = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanArtist.isEmpty, !cleanTitle.isEmpty else { return nil }

        var components = URLComponents(url: endpoint, resolvingAgainstBaseURL: false)
        components?.queryItems = [
            URLQueryItem(name: "query", value: "artist:\"\(cleanArtist)\" AND recording:\"\(cleanTitle)\""),
            URLQueryItem(name: "fmt", value: "json"),
            URLQueryItem(name: "limit", value: "5")
        ]
        guard let url = components?.url else { return nil }

        var request = URLRequest(url: url)
        request.timeoutInterval = 8
        request.setValue("Amp/1.1 (https://github.com/prateek54353/amp)", forHTTPHeaderField: "User-Agent")
        request.setValue("application/json", forHTTPHeaderField: "Accept")

        do {
            let (data, response) = try await URLSession.shared.data(for: request)
            guard let response = response as? HTTPURLResponse, response.statusCode == 200 else { return nil }
            let result = try JSONDecoder().decode(SearchResponse.self, from: data)
            let normalizedTitle = normalize(cleanTitle)
            let candidates = result.recordings.sorted { ($0.score ?? 0) > ($1.score ?? 0) }
            for recording in candidates where normalize(recording.title) == normalizedTitle {
                if let code = recording.isrcs?.first(where: isValidISRC) { return code.uppercased() }
            }
            return nil
        } catch {
            return nil
        }
    }

    private static func normalize(_ value: String) -> String {
        value.lowercased().unicodeScalars.filter { CharacterSet.alphanumerics.contains($0) }
            .map(String.init).joined()
    }

    private static func isValidISRC(_ value: String) -> Bool {
        value.range(of: "^[A-Z]{2}[A-Z0-9]{3}[0-9]{7}$", options: .regularExpression) != nil
    }
}
