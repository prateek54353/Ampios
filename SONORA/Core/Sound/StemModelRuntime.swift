import AVFoundation
import Accelerate
import CoreML
import CryptoKit
import Foundation

/// The settings that determine a rendered model variant. Rendering is cached by
/// this value, so changing a room or Sing mode never reuses the wrong audio.
struct StemProcessingConfiguration: Hashable, Sendable {
    let singLevel: Float

    init(singLevel: Float) {
        self.singLevel = singLevel.clamped(-1, 1)
    }

    init(singMode: SingMode) {
        self.init(singLevel: singMode.level)
    }

    var needsSing: Bool { abs(singLevel) > 0.001 }
}

/// Offline Core ML renderer used by playback. Neural inference is deliberately
/// kept off AVAudioEngine's render callback. The returned CAF is then treated as
/// an ordinary audio source by the existing queue, seeking, crossfade and lock
/// screen code.
actor StemModelRuntime {
    private let fileManager = FileManager.default
    private let outputDirectory: URL
    private var loadedModels: [StemModelKind: MLModel] = [:]

    init() {
        let support = fileManager.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? fileManager.temporaryDirectory
        outputDirectory = support
            .appendingPathComponent("Ampios", isDirectory: true)
            .appendingPathComponent("ProcessedAudio", isDirectory: true)
        try? fileManager.createDirectory(at: outputDirectory, withIntermediateDirectories: true)
    }

    func render(sourceURL: URL, configuration: StemProcessingConfiguration,
                singModelURL: URL?, progress: (@Sendable (Double) async -> Void)? = nil) async throws -> URL {
        guard configuration.needsSing else { return sourceURL }

        let key = cacheKey(sourceURL: sourceURL, configuration: configuration, singModelURL: singModelURL)
        let destination = outputDirectory.appendingPathComponent(key).appendingPathExtension("caf")
        if fileManager.fileExists(atPath: destination.path) {
            if let progress { await progress(1) }
            return destination
        }

        var audio = try readStereo(sourceURL)
        guard audio.frameCount > 0 else { throw StemModelRuntimeError.invalidModel("empty audio") }
        guard let singModelURL else { throw StemModelRuntimeError.modelNotReady }
        audio = try await renderSing(audio, level: configuration.singLevel,
                                     modelURL: singModelURL, progress: progress)
        try writeStereo(audio, to: destination)
        if let progress { await progress(1) }
        return destination
    }

    // MARK: Core ML

    private func prediction(model: MLModel, input: MLMultiArray) throws -> MLMultiArray {
        let outputs = try predictionOutputs(model: model, input: input)
        guard let output = outputs.values.first else {
            throw StemModelRuntimeError.invalidModel("missing output")
        }
        return output
    }

    private func predictionOutputs(model: MLModel, input: MLMultiArray) throws -> [String: MLMultiArray] {
        guard let inputName = model.modelDescription.inputDescriptionsByName.keys.first else {
            throw StemModelRuntimeError.invalidModel("missing input")
        }
        let provider = try MLDictionaryFeatureProvider(dictionary: [
            inputName: MLFeatureValue(multiArray: input)
        ])
        let result = try model.prediction(from: provider)
        let outputs = model.modelDescription.outputDescriptionsByName.keys.compactMap { name in
            result.featureValue(for: name)?.multiArrayValue.map { (name, $0) }
        }
        guard !outputs.isEmpty else {
            throw StemModelRuntimeError.invalidModel("missing output")
        }
        return Dictionary(uniqueKeysWithValues: outputs)
    }

    private func renderSing(_ audio: StereoAudio, level: Float, modelURL: URL,
                            progress: (@Sendable (Double) async -> Void)?) async throws -> StereoAudio {
        let model = try await loadModel(.sing, at: modelURL)
        let sampleRate = audio.sampleRate
        let contract = try SpectralContract()
        defer { vDSP_destroy_fftsetup(contract.setup) }

        var output = StereoAudio(frameCount: audio.frameCount, sampleRate: sampleRate)
        var offset = 0
        while offset < audio.frameCount {
            try Task.checkCancellation()
            let count = min(contract.chunkFrames, audio.frameCount - offset)
            let spectrum = try MLMultiArray(shape: [1 as NSNumber, NSNumber(value: contract.bins * 2), NSNumber(value: contract.frames), 2 as NSNumber], dataType: .float32)
            fillSpectrum(spectrum, audio: audio, offset: offset, count: count,
                         fftSize: contract.fftSize, hop: contract.hop, bins: contract.bins,
                         frames: contract.frames, setup: contract.setup)
            let outputs = try predictionOutputs(model: model, input: spectrum)
            // Never select by dictionary order: the Chroma model also exposes
            // ad-lib/backing outputs, and order is not a stable contract.
            guard let vocals = outputs["vocals_spectrum"] else {
                throw StemModelRuntimeError.invalidModel("missing vocals_spectrum output")
            }
            let vocalAudio = inverseSpectrum(vocals, chunkFrames: contract.chunkFrames,
                                             fftSize: contract.fftSize, hop: contract.hop,
                                             bins: contract.bins, frames: contract.frames,
                                             setup: contract.setup)
            for frame in 0..<count {
                for channel in 0..<2 {
                    let vocal = vocalAudio[channel * contract.chunkFrames + frame]
                    let original = audio[channel, offset + frame]
                    let instrumental = original - vocal
                    output[channel, offset + frame] = level >= 0
                        ? original * (1 - level) + vocal * level
                        : original * (1 + level) + instrumental * -level
                }
            }
            offset += count
            if let progress { await progress(Double(offset) / Double(max(audio.frameCount, 1))) }
        }
        return output
    }

    // MARK: Spectral adapter for Sing

    private func fillSpectrum(_ output: MLMultiArray, audio: StereoAudio, offset: Int,
                              count: Int, fftSize: Int, hop: Int, bins: Int, frames: Int,
                              setup: FFTSetup) {
        let pointer = output.dataPointer.assumingMemoryBound(to: Float32.self)
        let window = hann(fftSize)
        for frame in 0..<frames {
            for channel in 0..<2 {
                var samples = Array(repeating: Float(0), count: fftSize)
                let start = frame * hop - fftSize / 2
                for sample in 0..<fftSize {
                    let source = reflectIndex(start + sample, upperBound: count)
                    samples[sample] = audio[channel, offset + source] * window[sample]
                }
                let transform = forwardFFT(samples, setup: setup)
                for bin in 0..<bins {
                    let feature = bin * 2 + channel
                    let index = (feature * frames + frame) * 2
                    pointer[index] = transform.real[bin]
                    pointer[index + 1] = transform.imag[bin]
                }
            }
        }
    }

    private func inverseSpectrum(_ input: MLMultiArray, chunkFrames: Int, fftSize: Int,
                                 hop: Int, bins: Int, frames: Int, setup: FFTSetup) -> [Float] {
        var output = Array(repeating: Float(0), count: chunkFrames * 2)
        var weights = Array(repeating: Float(0), count: chunkFrames)
        let window = hann(fftSize)
        for frame in 0..<frames {
            for channel in 0..<2 {
                var real = Array(repeating: Float(0), count: fftSize)
                var imag = Array(repeating: Float(0), count: fftSize)
                for bin in 0..<bins {
                    let feature = bin * 2 + channel
                    let index = (feature * frames + frame) * 2
                    real[bin] = modelValue(input, at: index)
                    imag[bin] = modelValue(input, at: index + 1)
                    if bin > 0 && bin < bins - 1 {
                        real[fftSize - bin] = real[bin]
                        imag[fftSize - bin] = -imag[bin]
                    }
                }
                inverseFFT(real: &real, imag: &imag, setup: setup)
                let start = frame * hop - fftSize / 2
                for sample in 0..<fftSize {
                    let position = start + sample
                    guard position >= 0 && position < chunkFrames else { continue }
                    output[channel * chunkFrames + position] += real[sample] / Float(fftSize) * window[sample]
                    if channel == 0 { weights[position] += window[sample] * window[sample] }
                }
            }
        }
        for channel in 0..<2 {
            for frame in 0..<chunkFrames where weights[frame] > 0.00001 {
                output[channel * chunkFrames + frame] /= weights[frame]
            }
        }
        return output
    }

    // MARK: Audio file helpers

    private func readStereo(_ url: URL) throws -> StereoAudio {
        let file = try DecodedAudioSource.open(url)
        let format = file.processingFormat
        let target = AVAudioFormat(standardFormatWithSampleRate: 44_100, channels: 2)!
        let converter = AVAudioConverter(from: format, to: target)
        var left: [Float] = []
        var right: [Float] = []
        let sourceCapacity: AVAudioFrameCount = 8_192
        let sourceBuffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: sourceCapacity)!
        var finished = false
        while !finished {
            let converted = AVAudioPCMBuffer(pcmFormat: target, frameCapacity: sourceCapacity)!
            var conversionError: NSError?
            if let converter {
                converter.convert(to: converted, error: &conversionError) { _, status in
                    if file.framePosition >= file.length {
                        status.pointee = .endOfStream
                        finished = true
                        return nil
                    }
                    do {
                        try file.read(into: sourceBuffer)
                    } catch {
                        conversionError = error as NSError
                        status.pointee = .endOfStream
                        finished = true
                        return nil
                    }
                    status.pointee = sourceBuffer.frameLength > 0 ? .haveData : .endOfStream
                    return sourceBuffer.frameLength > 0 ? sourceBuffer : nil
                }
            } else {
                try file.read(into: converted)
                if converted.frameLength == 0 { finished = true; continue }
            }
            if let conversionError { throw conversionError }
            guard converted.frameLength > 0 else { continue }
            let frames = Int(converted.frameLength)
            let l = converted.floatChannelData![0]
            let r = converted.floatChannelData![1]
            left.append(contentsOf: UnsafeBufferPointer(start: l, count: frames))
            right.append(contentsOf: UnsafeBufferPointer(start: r, count: frames))
        }
        return StereoAudio(left: left, right: right, sampleRate: 44_100)
    }

    private func writeStereo(_ audio: StereoAudio, to url: URL) throws {
        let format = AVAudioFormat(standardFormatWithSampleRate: audio.sampleRate, channels: 2)!
        let temporary = url.deletingLastPathComponent().appendingPathComponent(".\(url.lastPathComponent).part")
        try? fileManager.removeItem(at: temporary)
        defer { try? fileManager.removeItem(at: temporary) }
        let file = try AVAudioFile(forWriting: temporary, settings: format.settings)
        let chunk = 8_192
        var offset = 0
        while offset < audio.frameCount {
            let count = min(chunk, audio.frameCount - offset)
            let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(count))!
            buffer.frameLength = AVAudioFrameCount(count)
            for frame in 0..<count {
                buffer.floatChannelData![0][frame] = audio[0, offset + frame]
                buffer.floatChannelData![1][frame] = audio[1, offset + frame]
            }
            try file.write(from: buffer)
            offset += count
        }
        if fileManager.fileExists(atPath: url.path) { try fileManager.removeItem(at: url) }
        try fileManager.moveItem(at: temporary, to: url)
    }

    private func loadModel(_ kind: StemModelKind, at url: URL) async throws -> MLModel {
        if let cached = loadedModels[kind] { return cached }
        let config = MLModelConfiguration()
        config.computeUnits = .all
        let modelURL: URL
        if url.pathExtension.lowercased() == "mlpackage" {
            let compiled = try await MLModel.compileModel(at: url)
            let stable = outputDirectory.appendingPathComponent("compiled-\(kind.rawValue).mlmodelc", isDirectory: true)
            if !fileManager.fileExists(atPath: stable.path) {
                try fileManager.copyItem(at: compiled, to: stable)
            }
            modelURL = stable
        } else {
            modelURL = url
        }
        let loaded = try await MLModel.load(contentsOf: modelURL, configuration: config)
        loadedModels[kind] = loaded
        return loaded
    }

    private func forwardFFT(_ samples: [Float], setup: FFTSetup) -> (real: [Float], imag: [Float]) {
        var real = samples
        var imag = Array(repeating: Float(0), count: samples.count)
        transform(real: &real, imag: &imag, setup: setup, direction: FFTDirection(FFT_FORWARD))
        return (real, imag)
    }

    private func inverseFFT(real: inout [Float], imag: inout [Float], setup: FFTSetup) {
        transform(real: &real, imag: &imag, setup: setup, direction: FFTDirection(FFT_INVERSE))
    }

    private func transform(real: inout [Float], imag: inout [Float], setup: FFTSetup,
                           direction: FFTDirection) {
        let log2Count = vDSP_Length(log2(Double(real.count)))
        real.withUnsafeMutableBufferPointer { realBuffer in
            imag.withUnsafeMutableBufferPointer { imagBuffer in
                var split = DSPSplitComplex(realp: realBuffer.baseAddress!, imagp: imagBuffer.baseAddress!)
                vDSP_fft_zip(setup, &split, 1, log2Count, direction)
            }
        }
    }

    private func modelValue(_ array: MLMultiArray, at index: Int) -> Float {
        array[index].floatValue
    }

    private func cacheKey(sourceURL: URL, configuration: StemProcessingConfiguration,
                          singModelURL: URL?) -> String {
        let values = "sing-v2|\(sourceURL.path)|\(fileSize(sourceURL))|\(configuration.singLevel)|\(singModelURL?.path ?? "")"
        return SHA256.hash(data: Data(values.utf8)).map { String(format: "%02x", $0) }.joined()
    }

    private func fileSize(_ url: URL) -> Int64 {
        ((try? fileManager.attributesOfItem(atPath: url.path)[.size]) as? NSNumber)?.int64Value ?? 0
    }

    private func hann(_ count: Int) -> [Float] {
        var result = Array(repeating: Float(0), count: count)
        result.withUnsafeMutableBufferPointer { buffer in
            vDSP_hann_window(buffer.baseAddress!, vDSP_Length(count), Int32(vDSP_HANN_NORM))
        }
        return result
    }

    private func reflectIndex(_ index: Int, upperBound: Int) -> Int {
        guard upperBound > 1 else { return 0 }
        var value = index
        while value < 0 || value >= upperBound {
            if value < 0 { value = -value }
            if value >= upperBound { value = 2 * upperBound - value - 2 }
        }
        return value
    }
}

private struct SpectralContract {
    let fftSize: Int
    let hop: Int
    let bins: Int
    let frames: Int
    let chunkFrames: Int
    let setup: FFTSetup

    init() throws {
        fftSize = 2_048
        hop = 441
        bins = 1_025
        frames = 201
        chunkFrames = frames * hop
        guard let setup = vDSP_create_fftsetup(vDSP_Length(log2(Double(fftSize))), FFTRadix(kFFTRadix2)) else {
            throw StemModelRuntimeError.invalidModel("FFT setup")
        }
        self.setup = setup
    }
}

private struct StereoAudio {
    var left: [Float]
    var right: [Float]
    let sampleRate: Double

    init(left: [Float] = [], right: [Float] = [], sampleRate: Double) {
        self.left = left
        self.right = right
        self.sampleRate = sampleRate
    }

    init(frameCount: Int, sampleRate: Double) {
        self.init(left: Array(repeating: 0, count: frameCount),
                  right: Array(repeating: 0, count: frameCount), sampleRate: sampleRate)
    }

    var frameCount: Int { min(left.count, right.count) }

    subscript(channel: Int, frame: Int) -> Float {
        get { channel == 0 ? left[frame] : right[frame] }
        set { if channel == 0 { left[frame] = newValue } else { right[frame] = newValue } }
    }
}

enum StemModelRuntimeError: LocalizedError {
    case modelNotReady
    case invalidModel(String)

    var errorDescription: String? {
        switch self {
        case .modelNotReady: "The requested model is not installed."
        case let .invalidModel(message): "The model could not be used (\(message))."
        }
    }
}
