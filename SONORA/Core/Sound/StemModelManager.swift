import Foundation
import Observation
import ZIPFoundation

/// The downloadable on-device models used by Ampios' vocal and stem features.
enum StemModelKind: String, CaseIterable, Codable, Hashable, Sendable {
    case sing
    case stageSixStem

    var displayName: String {
        switch self {
        case .sing:
            return "Sing"
        case .stageSixStem:
            return "Stage 6-Stem Mixer"
        }
    }

    var archiveFileName: String {
        switch self {
        case .sing:
            return "sing-spotify-model.zip"
        case .stageSixStem:
            return "stage-htdemucs-6s-coreml.zip"
        }
    }
}

struct StemModelMetadata: Equatable, Codable, Sendable {
    let kind: StemModelKind
    let displayName: String
    let huggingFaceRepository: String
    let archiveURL: URL
    let approximateSizeBytes: Int64
    let fileName: String
    let purpose: String
    let outputs: [String]

    /// The public model archives used by the first Ampios model-management pass.
    /// The URLs intentionally point to the source repositories rather than a
    /// bundled binary so the application remains small and the user controls
    /// when large models are downloaded.
    static let catalog: [StemModelKind: StemModelMetadata] = [
        .sing: StemModelMetadata(
            kind: .sing,
            displayName: "Sing",
            huggingFaceRepository: "ralphguu/spotify-sing-model",
            // This repository does not publish a `main.zip` file. Sing is
            // downloaded from the repository tree below and reconstructed in
            // the app's model directory.
            archiveURL: URL(string: "https://huggingface.co/ralphguu/spotify-sing-model")!,
            approximateSizeBytes: 467 * 1_000_000,
            fileName: StemModelKind.sing.archiveFileName,
            purpose: "Vocal reduction and sing-along separation",
            outputs: ["vocals", "accompaniment"]
        ),
        .stageSixStem: StemModelMetadata(
            kind: .stageSixStem,
            displayName: "Stage 6-Stem Mixer",
            huggingFaceRepository: "kurtzford/HTDemucs-CoreML-FP16",
            archiveURL: URL(string: "https://huggingface.co/kurtzford/HTDemucs-CoreML-FP16/resolve/main/HTDemucs_CoreML_FP16.mlpackage.zip?download=true")!,
            approximateSizeBytes: 150 * 1_000_000,
            fileName: StemModelKind.stageSixStem.archiveFileName,
            purpose: "Six-stem separation for Stage placement and mixing",
            outputs: ["drums", "bass", "vocals", "guitar", "piano", "other"]
        )
    ]

    static func metadata(for kind: StemModelKind) -> StemModelMetadata {
        guard let metadata = catalog[kind] else {
            preconditionFailure("Missing metadata for \(kind.rawValue)")
        }
        return metadata
    }
}

enum StemModelStatus: Equatable, Sendable {
    case notInstalled
    case checking
    case downloading
    case installed
    case failed(String)

    var isDownloading: Bool {
        if case .downloading = self { return true }
        return false
    }

    var errorMessage: String? {
        if case let .failed(message) = self { return message }
        return nil
    }
}

/// Manages the lifecycle of the optional Sing and Stage model archives and their
/// extracted Core ML bundles.
///
/// Archives are stored at:
/// `Application Support/Ampios/Models/<model archive name>`
///
@Observable
@MainActor
final class StemModelManager {
    private(set) var status: [StemModelKind: StemModelStatus] = [:]
    private(set) var progress: [StemModelKind: Double] = [:]
    private(set) var downloadedBytes: [StemModelKind: Int64] = [:]
    private(set) var expectedBytes: [StemModelKind: Int64] = [:]

    private let fileManager: FileManager
    private let modelsDirectory: URL
    private var activeDownloads: [StemModelKind: Task<Void, Never>] = [:]
    private var activeExtractions: [StemModelKind: Task<Void, Never>] = [:]
    private let runtime = StemModelRuntime()
    var onModelAvailabilityChanged: (() -> Void)?

    init(fileManager: FileManager = .default) {
        self.fileManager = fileManager
        self.modelsDirectory = Self.makeModelsDirectory(fileManager: fileManager)

        for kind in StemModelKind.allCases {
            status[kind] = .checking
            progress[kind] = 0
            downloadedBytes[kind] = 0
            expectedBytes[kind] = StemModelMetadata.metadata(for: kind).approximateSizeBytes
        }

        try? fileManager.createDirectory(at: modelsDirectory, withIntermediateDirectories: true)
        refresh()
    }

    var modelsDirectoryURL: URL {
        modelsDirectory
    }

    func metadata(for kind: StemModelKind) -> StemModelMetadata {
        StemModelMetadata.metadata(for: kind)
    }

    func archiveURL(for kind: StemModelKind) -> URL {
        metadata(for: kind).archiveURL
    }

    /// Returns the persisted archive URL only when a complete archive exists.
    func installedArchiveURL(for kind: StemModelKind) -> URL? {
        let url = localArchiveURL(for: kind)
        guard fileManager.fileExists(atPath: url.path) else { return nil }
        return url
    }

    /// Returns the extracted Core ML bundle/package that belongs to a model.
    func installedModelURL(for kind: StemModelKind) -> URL? {
        let root = extractedModelDirectory(for: kind)
        guard fileManager.fileExists(atPath: root.path) else { return nil }
        return findModel(in: root)
    }

    func isInstalled(_ kind: StemModelKind) -> Bool {
        installedModelURL(for: kind) != nil
    }

    func status(for kind: StemModelKind) -> StemModelStatus {
        status[kind] ?? .notInstalled
    }

    func progress(for kind: StemModelKind) -> Double {
        progress[kind] ?? 0
    }

    func error(for kind: StemModelKind) -> String? {
        status(for: kind).errorMessage
    }

    /// Renders a cached, model-backed version of a song. If a requested model
    /// is not installed, the runtime simply leaves that part to the real-time
    /// fallback kernels instead of interrupting playback.
    func process(sourceURL: URL, configuration: StemProcessingConfiguration) async throws -> URL {
        guard configuration.needsSing || configuration.needsStage else { return sourceURL }
        let singURL = configuration.needsSing ? installedModelURL(for: .sing) : nil
        let stageURL = configuration.needsStage ? installedModelURL(for: .stageSixStem) : nil
        guard (!configuration.needsSing || singURL != nil),
              (!configuration.needsStage || stageURL != nil) else {
            throw StemModelRuntimeError.modelNotReady
        }
        return try await runtime.render(sourceURL: sourceURL, configuration: configuration,
                                        singModelURL: singURL, stageModelURL: stageURL)
    }

    func refresh() {
        for kind in StemModelKind.allCases {
            if activeDownloads[kind] != nil { continue }

            // Sing is installed as a reconstructed Hugging Face snapshot and
            // therefore has no local zip archive to inspect.
            if let modelURL = installedModelURL(for: kind) {
                status[kind] = .installed
                progress[kind] = 1
                if let size = try? directorySize(of: modelURL), size > 0 {
                    downloadedBytes[kind] = size
                    expectedBytes[kind] = max(expectedBytes[kind] ?? 0, size)
                }
                continue
            }

            let localURL = localArchiveURL(for: kind)
            guard let attributes = try? fileManager.attributesOfItem(atPath: localURL.path),
                  let fileSize = attributes[.size] as? NSNumber,
                  fileSize.int64Value > 0 else {
                status[kind] = .notInstalled
                progress[kind] = 0
                downloadedBytes[kind] = 0
                continue
            }

            if installedModelURL(for: kind) == nil {
                status[kind] = .checking
                if activeExtractions[kind] == nil {
                    let task = Task { [weak self] in
                        guard let self else { return }
                        self.extractExistingModel(kind)
                    }
                    activeExtractions[kind] = task
                }
            } else {
                status[kind] = .installed
            }
            progress[kind] = 1
            downloadedBytes[kind] = fileSize.int64Value
            expectedBytes[kind] = max(expectedBytes[kind] ?? 0, fileSize.int64Value)
        }
    }

    /// Starts a download and returns immediately. Repeated calls while a model
    /// is downloading are ignored.
    func download(_ kind: StemModelKind) {
        guard activeDownloads[kind] == nil, !isInstalled(kind) else {
            if isInstalled(kind) { status[kind] = .installed }
            return
        }

        status[kind] = .downloading
        progress[kind] = 0
        downloadedBytes[kind] = 0

        let task = Task { [weak self] in
            guard let self else { return }
            await self.performDownload(kind)
        }
        activeDownloads[kind] = task
    }

    func cancelDownload(_ kind: StemModelKind) {
        activeDownloads[kind]?.cancel()
    }

    /// Removes a persisted archive. A future download can recreate it.
    func remove(_ kind: StemModelKind) throws {
        guard activeDownloads[kind] == nil else { return }
        let url = localArchiveURL(for: kind)
        if fileManager.fileExists(atPath: url.path) {
            try fileManager.removeItem(at: url)
        }
        let extracted = extractedModelDirectory(for: kind)
        if fileManager.fileExists(atPath: extracted.path) {
            try fileManager.removeItem(at: extracted)
        }
        status[kind] = .notInstalled
        progress[kind] = 0
        downloadedBytes[kind] = 0
    }

    private func performDownload(_ kind: StemModelKind) async {
        let metadata = metadata(for: kind)
        let temporaryURL = modelsDirectory.appendingPathComponent(metadata.fileName + ".part")
        let destinationURL = localArchiveURL(for: kind)

        do {
            try fileManager.createDirectory(at: modelsDirectory, withIntermediateDirectories: true)

            if kind == .sing {
                try await downloadSingSnapshot(kind)
                status[kind] = .installed
                progress[kind] = 1
                onModelAvailabilityChanged?()
                activeDownloads[kind] = nil
                return
            }

            if fileManager.fileExists(atPath: temporaryURL.path) {
                try fileManager.removeItem(at: temporaryURL)
            }

            // Resolve the Stage archive from the repository tree first. This
            // avoids relying on a stale hard-coded file URL when the model
            // repository changes its revision or LFS path.
            let downloadURL = kind == .stageSixStem
                ? ((try? await resolveStageArchiveURL(metadata)) ?? metadata.archiveURL)
                : metadata.archiveURL
            var request = URLRequest(url: downloadURL)
            request.httpMethod = "GET"
            request.timeoutInterval = 60 * 60
            request.setValue("application/zip, application/octet-stream;q=0.9, */*;q=0.1", forHTTPHeaderField: "Accept")

            let (bytes, response) = try await URLSession.shared.bytes(for: request)
            guard let httpResponse = response as? HTTPURLResponse,
                  (200..<300).contains(httpResponse.statusCode) else {
                let statusCode = (response as? HTTPURLResponse)?.statusCode ?? 0
                throw StemModelManagerError.invalidHTTPResponse(status: statusCode, url: downloadURL.absoluteString)
            }

            let contentLength = response.expectedContentLength
            let progressTotal = contentLength > 0 ? contentLength : metadata.approximateSizeBytes
            expectedBytes[kind] = progressTotal

            guard fileManager.createFile(atPath: temporaryURL.path, contents: nil) else {
                throw StemModelManagerError.cannotCreateTemporaryFile
            }

            let handle = try FileHandle(forWritingTo: temporaryURL)
            defer { try? handle.close() }

            var buffer = [UInt8]()
            buffer.reserveCapacity(64 * 1024)
            var received: Int64 = 0

            for try await byte in bytes {
                try Task.checkCancellation()
                buffer.append(byte)

                if buffer.count >= 64 * 1024 {
                    try handle.write(contentsOf: Data(buffer))
                    received += Int64(buffer.count)
                    buffer.removeAll(keepingCapacity: true)
                    updateProgress(kind: kind, received: received, total: progressTotal)
                }
            }

            if !buffer.isEmpty {
                try handle.write(contentsOf: Data(buffer))
                received += Int64(buffer.count)
            }
            try handle.synchronize()
            updateProgress(kind: kind, received: received, total: progressTotal)

            guard received > 0 else { throw StemModelManagerError.emptyDownload }
            if contentLength > 0, received != contentLength {
                throw StemModelManagerError.incompleteDownload(expected: contentLength, received: received)
            }

            if fileManager.fileExists(atPath: destinationURL.path) {
                try fileManager.removeItem(at: destinationURL)
            }
            try fileManager.moveItem(at: temporaryURL, to: destinationURL)

            status[kind] = .checking
            progress[kind] = 1
            downloadedBytes[kind] = received
            expectedBytes[kind] = max(expectedBytes[kind] ?? 0, received)

            do {
                try extractModel(kind)
                status[kind] = .installed
                onModelAvailabilityChanged?()
            } catch {
                status[kind] = .failed("The model downloaded but could not be unpacked: \(error.localizedDescription)")
            }
        } catch is CancellationError {
            try? fileManager.removeItem(at: temporaryURL)
            status[kind] = isInstalled(kind) ? .installed : .notInstalled
            progress[kind] = isInstalled(kind) ? 1 : 0
        } catch {
            if Task.isCancelled || (error as NSError).code == NSURLErrorCancelled {
                try? fileManager.removeItem(at: temporaryURL)
                status[kind] = isInstalled(kind) ? .installed : .notInstalled
                progress[kind] = isInstalled(kind) ? 1 : 0
                activeDownloads[kind] = nil
                return
            }
            try? fileManager.removeItem(at: temporaryURL)
            status[kind] = .failed(Self.userMessage(for: error))
        }

        activeDownloads[kind] = nil
    }

    /// Downloads the five files that make up ralphguu/spotify-sing-model.
    /// Hugging Face exposes repository snapshots as individual files; asking
    /// for `resolve/main.zip` returns an error for this repository.
    private func downloadSingSnapshot(_ kind: StemModelKind) async throws {
        let metadata = metadata(for: kind)
        let repository = metadata.huggingFaceRepository
        let apiURL = URL(string: "https://huggingface.co/api/models/\(repository)/tree/main?recursive=true")!
        var apiRequest = URLRequest(url: apiURL)
        apiRequest.timeoutInterval = 120
        apiRequest.setValue("application/json", forHTTPHeaderField: "Accept")

        let (listingData, listingResponse) = try await URLSession.shared.data(for: apiRequest)
        guard let listingHTTP = listingResponse as? HTTPURLResponse,
              (200..<300).contains(listingHTTP.statusCode) else {
            let statusCode = (listingResponse as? HTTPURLResponse)?.statusCode ?? 0
            throw StemModelManagerError.invalidHTTPResponse(status: statusCode, url: apiURL.absoluteString)
        }

        let entries = try JSONDecoder().decode([HuggingFaceTreeEntry].self, from: listingData)
        let requiredPaths = Set([
            "model.mil",
            "metadata.json",
            "coremldata.bin",
            "analytics/coremldata.bin",
            "weights/weight.bin"
        ])
        let files = entries.filter { $0.type == "file" && requiredPaths.contains($0.path) }
        guard !files.isEmpty else { throw StemModelManagerError.modelBundleMissing }

        let knownTotal = files.compactMap(\.size).reduce(0, +)
        let total = knownTotal > 0 ? knownTotal : metadata.approximateSizeBytes
        expectedBytes[kind] = total
        downloadedBytes[kind] = 0
        progress[kind] = 0

        let staging = modelsDirectory.appendingPathComponent(".sing-download-\(UUID().uuidString)", isDirectory: true)
        let destination = extractedModelDirectory(for: kind)
        defer { try? fileManager.removeItem(at: staging) }
        try fileManager.createDirectory(at: staging, withIntermediateDirectories: true)

        var receivedTotal: Int64 = 0
        for entry in files {
            try Task.checkCancellation()
            let encodedPath = entry.path.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? entry.path
            let fileURL = URL(string: "https://huggingface.co/\(repository)/resolve/main/\(encodedPath)?download=true")!
            var request = URLRequest(url: fileURL)
            request.timeoutInterval = 60 * 60
            request.setValue("application/octet-stream, */*;q=0.1", forHTTPHeaderField: "Accept")

            let (bytes, response) = try await URLSession.shared.bytes(for: request)
            guard let httpResponse = response as? HTTPURLResponse,
                  (200..<300).contains(httpResponse.statusCode) else {
                let statusCode = (response as? HTTPURLResponse)?.statusCode ?? 0
                throw StemModelManagerError.invalidHTTPResponse(status: statusCode, url: fileURL.absoluteString)
            }

            let outputURL = staging.appendingPathComponent(entry.path)
            try fileManager.createDirectory(at: outputURL.deletingLastPathComponent(), withIntermediateDirectories: true)
            guard fileManager.createFile(atPath: outputURL.path, contents: nil) else {
                throw StemModelManagerError.cannotCreateTemporaryFile
            }

            let handle = try FileHandle(forWritingTo: outputURL)
            defer { try? handle.close() }
            var buffer = [UInt8]()
            buffer.reserveCapacity(64 * 1024)
            var receivedFile: Int64 = 0

            for try await byte in bytes {
                try Task.checkCancellation()
                buffer.append(byte)
                if buffer.count >= 64 * 1024 {
                    try handle.write(contentsOf: Data(buffer))
                    receivedFile += Int64(buffer.count)
                    receivedTotal += Int64(buffer.count)
                    buffer.removeAll(keepingCapacity: true)
                    updateProgress(kind: kind, received: receivedTotal, total: total)
                }
            }
            if !buffer.isEmpty {
                try handle.write(contentsOf: Data(buffer))
                receivedFile += Int64(buffer.count)
                receivedTotal += Int64(buffer.count)
            }
            try handle.synchronize()
            updateProgress(kind: kind, received: receivedTotal, total: total)

            if let expected = entry.size, expected > 0, receivedFile != expected {
                throw StemModelManagerError.incompleteDownload(expected: expected, received: receivedFile)
            }
        }

        guard receivedTotal > 0, findModel(in: staging) != nil else {
            throw StemModelManagerError.modelBundleMissing
        }
        if fileManager.fileExists(atPath: destination.path) {
            try fileManager.removeItem(at: destination)
        }
        try fileManager.moveItem(at: staging, to: destination)
        downloadedBytes[kind] = receivedTotal
        expectedBytes[kind] = max(total, receivedTotal)
        progress[kind] = 1
    }

    private func resolveStageArchiveURL(_ metadata: StemModelMetadata) async throws -> URL {
        let apiURL = URL(string: "https://huggingface.co/api/models/\(metadata.huggingFaceRepository)/tree/main?recursive=true")!
        var request = URLRequest(url: apiURL)
        request.timeoutInterval = 120
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        let (data, response) = try await URLSession.shared.data(for: request)
        guard let httpResponse = response as? HTTPURLResponse,
              (200..<300).contains(httpResponse.statusCode) else {
            let statusCode = (response as? HTTPURLResponse)?.statusCode ?? 0
            throw StemModelManagerError.invalidHTTPResponse(status: statusCode, url: apiURL.absoluteString)
        }
        let entries = try JSONDecoder().decode([HuggingFaceTreeEntry].self, from: data)
        guard let archive = entries.first(where: {
            $0.type == "file" && $0.path.lowercased().hasSuffix(".mlpackage.zip")
        }) else {
            throw StemModelManagerError.modelBundleMissing
        }
        let encodedPath = archive.path.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? archive.path
        return URL(string: "https://huggingface.co/\(metadata.huggingFaceRepository)/resolve/main/\(encodedPath)?download=true")!
    }

    private func updateProgress(kind: StemModelKind, received: Int64, total: Int64) {
        downloadedBytes[kind] = received
        guard total > 0 else {
            progress[kind] = 0
            return
        }
        progress[kind] = min(max(Double(received) / Double(total), 0), 1)
    }

    private func localArchiveURL(for kind: StemModelKind) -> URL {
        modelsDirectory.appendingPathComponent(metadata(for: kind).fileName, isDirectory: false)
    }

    private func extractedModelDirectory(for kind: StemModelKind) -> URL {
        modelsDirectory.appendingPathComponent(kind.rawValue, isDirectory: true)
    }

    private func extractModel(_ kind: StemModelKind) throws {
        let archive = localArchiveURL(for: kind)
        let destination = extractedModelDirectory(for: kind)
        let temporary = modelsDirectory.appendingPathComponent(".\(kind.rawValue)-extract-\(UUID().uuidString)", isDirectory: true)
        try fileManager.createDirectory(at: temporary, withIntermediateDirectories: true)
        defer { try? fileManager.removeItem(at: temporary) }
        try fileManager.unzipItem(at: archive, to: temporary)
        guard findModel(in: temporary) != nil else {
            throw StemModelManagerError.modelBundleMissing
        }
        if fileManager.fileExists(atPath: destination.path) {
            try fileManager.removeItem(at: destination)
        }
        try fileManager.moveItem(at: temporary, to: destination)
    }

    private func extractExistingModel(_ kind: StemModelKind) {
        defer { activeExtractions[kind] = nil }
        do {
            try extractModel(kind)
            status[kind] = .installed
            onModelAvailabilityChanged?()
        } catch {
            status[kind] = .failed("The model archive could not be unpacked: \(error.localizedDescription)")
        }
    }

    private func findModel(in root: URL) -> URL? {
        let keys: [URLResourceKey] = [.isDirectoryKey, .isPackageKey]
        guard let enumerator = fileManager.enumerator(at: root, includingPropertiesForKeys: keys) else { return nil }
        for case let candidate as URL in enumerator {
            let name = candidate.lastPathComponent.lowercased()
            if name.hasSuffix(".mlmodelc") || name.hasSuffix(".mlpackage") {
                return candidate
            }
            // The Sing repository archive is a compiled bundle whose files may
            // be at the archive root rather than inside a named .mlmodelc dir.
            if name == "model.mil" {
                let parent = candidate.deletingLastPathComponent()
                let metadata = parent.appendingPathComponent("metadata.json")
                let weights = parent.appendingPathComponent("weights/weight.bin")
                if fileManager.fileExists(atPath: metadata.path),
                   fileManager.fileExists(atPath: weights.path) {
                    return parent
                }
            }
        }
        return nil
    }

    private func directorySize(of root: URL) throws -> Int64 {
        guard let enumerator = fileManager.enumerator(at: root, includingPropertiesForKeys: [.fileSizeKey]) else {
            return 0
        }
        var total: Int64 = 0
        for case let url as URL in enumerator {
            let values = try url.resourceValues(forKeys: [.fileSizeKey])
            total += Int64(values.fileSize ?? 0)
        }
        return total
    }

    private static func makeModelsDirectory(fileManager: FileManager) -> URL {
        let applicationSupport = fileManager.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? fileManager.temporaryDirectory
        return applicationSupport
            .appendingPathComponent("Ampios", isDirectory: true)
            .appendingPathComponent("Models", isDirectory: true)
    }

    private static func userMessage(for error: Error) -> String {
        if let error = error as? StemModelManagerError {
            return error.localizedDescription
        }
        return (error as NSError).localizedDescription
    }
}

enum StemModelManagerError: LocalizedError, Equatable {
    case invalidHTTPResponse(status: Int, url: String)
    case cannotCreateTemporaryFile
    case emptyDownload
    case incompleteDownload(expected: Int64, received: Int64)
    case modelBundleMissing

    var errorDescription: String? {
        switch self {
        case let .invalidHTTPResponse(status, url):
            return "Model server returned HTTP \(status) for \(url)."
        case .cannotCreateTemporaryFile:
            return "Ampios could not create a temporary model file."
        case .emptyDownload:
            return "The model download was empty."
        case let .incompleteDownload(expected, received):
            return "The model download was incomplete (received \(received) of \(expected) bytes)."
        case .modelBundleMissing:
            return "The downloaded archive did not contain a Core ML model bundle."
        }
    }
}

private struct HuggingFaceTreeEntry: Decodable {
    let path: String
    let size: Int64?
    let type: String?
}
