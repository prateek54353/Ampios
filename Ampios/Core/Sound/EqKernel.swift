import AudioToolbox
import AVFoundation
import Foundation
import os

/// Audio-thread EQ: two tone shelves plus eight parametric or fixed graphic bands.
/// Main-thread changes are published through a non-blocking lock.
final class EqKernel: RenderKernel, @unchecked Sendable {
    struct Parameters: Equatable {
        struct Band: Equatable {
            var gain: Float = 0
            var frequency: Float = 1_000
            var q: Float = Equalizer.defaultQ
            var type: FilterType = .peaking
        }

        var enabled = true
        var bassGain: Float = 0
        var trebleGain: Float = 0
        var preampGain: Float = 1
        var b0 = Band(frequency: Equalizer.bandFrequencies[0])
        var b1 = Band(frequency: Equalizer.bandFrequencies[1])
        var b2 = Band(frequency: Equalizer.bandFrequencies[2])
        var b3 = Band(frequency: Equalizer.bandFrequencies[3])
        var b4 = Band(frequency: Equalizer.bandFrequencies[4])
        var b5 = Band(frequency: Equalizer.bandFrequencies[5])
        var b6 = Band(frequency: Equalizer.bandFrequencies[6])
        var b7 = Band(frequency: Equalizer.bandFrequencies[7])
        var activeCount = Equalizer.bandCount

        subscript(_ index: Int) -> Band {
            get {
                switch index {
                case 0: b0; case 1: b1; case 2: b2; case 3: b3
                case 4: b4; case 5: b5; case 6: b6; default: b7
                }
            }
            set {
                switch index {
                case 0: b0 = newValue; case 1: b1 = newValue; case 2: b2 = newValue; case 3: b3 = newValue
                case 4: b4 = newValue; case 5: b5 = newValue; case 6: b6 = newValue; default: b7 = newValue
                }
            }
        }

        var isFlat: Bool {
            guard bassGain == 0, trebleGain == 0 else { return false }
            for i in 0..<min(activeCount, Equalizer.bandCount) where self[i].gain != 0 { return false }
            return true
        }

        init() {}

        init(_ settings: SoundSettings) {
            enabled = settings.isEqEnabled
            bassGain = settings.bassDb
            trebleGain = settings.trebleDb
            activeCount = settings.mode == .smartGraphic
                ? Equalizer.bandCount
                : settings.activeBandCount.clamped(Equalizer.minBandCount, Equalizer.bandCount)
            for i in 0..<Equalizer.bandCount {
                if settings.mode == .smartGraphic {
                    self[i] = Band(gain: settings.graphicGains[i], frequency: Equalizer.graphicFrequencies[i])
                } else {
                    let band = settings.bands[i]
                    self[i] = Band(
                        gain: band.gainDb.clamped(Equalizer.minGainDb, Equalizer.maxGainDb),
                        frequency: band.frequencyHz.clamped(Equalizer.minFreqHz, Equalizer.maxFreqHz),
                        q: band.q.clamped(Equalizer.minQ, Equalizer.maxQ),
                        type: band.filterType
                    )
                }
            }
            preampGain = Float(pow(10.0, Double(EqKernel.automaticPreampDb(settings)) / 20.0))
        }
    }

    private let pending = OSAllocatedUnfairLock<Parameters?>(initialState: nil)
    private let published = OSAllocatedUnfairLock(initialState: RuntimeState())
    private var parameters = Parameters()
    private var filters: [[BiquadFilter]] = []
    private var sampleRate = 44_100
    private var needsConfigure = true

    struct RuntimeState: Equatable {
        var configured = false
        var sampleRateHz: Int?
        var channelCount: Int?
    }

    func apply(_ settings: SoundSettings) {
        pending.withLock { $0 = Parameters(settings) }
    }

    func runtimeState(settings: SoundSettings) -> EqRuntimeState {
        let state = published.withLock { $0 }
        let gains = settings.mode == .smartGraphic
            ? settings.graphicGains
            : Array(settings.bands.prefix(settings.activeBandCount)).map(\.gainDb)
        return EqRuntimeState(
            enabled: settings.isEqEnabled,
            configured: state.configured,
            sampleRateHz: state.sampleRateHz,
            channelCount: state.channelCount,
            allGainsZero: settings.bassDb == 0 && settings.trebleDb == 0 && gains.allSatisfy { $0 == 0 }
        )
    }

    func prepare(sampleRate: Double, channels: Int) {
        self.sampleRate = Int(sampleRate)
        filters = Array(repeating: Array(repeating: BiquadFilter(), count: Equalizer.bandCount + 2), count: channels)
        needsConfigure = true
        published.withLock { $0 = RuntimeState(configured: true, sampleRateHz: Int(sampleRate), channelCount: channels) }
    }

    func process(_ buffers: UnsafeMutableAudioBufferListPointer, frames: Int, timestamp: UnsafePointer<AudioTimeStamp>) {
        if let next = pending.withLockIfAvailable({ value -> Parameters? in
            defer { value = nil }
            return value
        }) ?? nil {
            if next.enabled != parameters.enabled || next.isFlat != parameters.isFlat { resetFilters() }
            parameters = next
            needsConfigure = true
        }
        guard parameters.enabled, !parameters.isFlat, filters.count == buffers.count else { return }
        if needsConfigure { configure() }
        for channel in 0..<buffers.count {
            guard let data = buffers[channel].mData?.assumingMemoryBound(to: Float.self) else { continue }
            filters[channel].withUnsafeMutableBufferPointer { bands in
                for i in 0..<frames {
                    var sample = data[i] * parameters.preampGain
                    for b in 0..<bands.count { sample = bands[b].process(sample) }
                    data[i] = sample.clamped(-1, 1)
                }
            }
        }
    }

    private func configure() {
        needsConfigure = false
        for channel in filters.indices {
            filters[channel][0].configure(
                centerFrequency: Equalizer.bassShelfFrequency, sampleRate: sampleRate,
                gainInDb: parameters.bassGain, q: Equalizer.shelfQ, type: .lowShelf
            )
            filters[channel][1].configure(
                centerFrequency: min(Equalizer.trebleShelfFrequency, Float(sampleRate) * 0.4),
                sampleRate: sampleRate, gainInDb: parameters.trebleGain,
                q: Equalizer.shelfQ, type: .highShelf
            )
            for b in 0..<Equalizer.bandCount {
                let band = parameters[b]
                let usable = b < parameters.activeCount && band.frequency < Float(sampleRate) * Equalizer.maxBandToSampleRateRatio
                filters[channel][b + 2].configure(
                    centerFrequency: band.frequency, sampleRate: sampleRate,
                    gainInDb: usable ? band.gain : 0, q: band.q, type: band.type
                )
            }
        }
    }

    private func resetFilters() {
        for channel in filters.indices {
            for b in filters[channel].indices { filters[channel][b].reset() }
        }
    }

    static func response(of settings: SoundSettings, at frequencies: [Float], sampleRate: Int = 44_100) -> [Float] {
        var responseFilters: [BiquadFilter] = []
        var bass = BiquadFilter()
        bass.configure(centerFrequency: Equalizer.bassShelfFrequency, sampleRate: sampleRate,
                       gainInDb: settings.bassDb, q: Equalizer.shelfQ, type: .lowShelf)
        responseFilters.append(bass)
        var treble = BiquadFilter()
        treble.configure(centerFrequency: min(Equalizer.trebleShelfFrequency, Float(sampleRate) * 0.4),
                         sampleRate: sampleRate, gainInDb: settings.trebleDb,
                         q: Equalizer.shelfQ, type: .highShelf)
        responseFilters.append(treble)
        let activeCount = settings.mode == .smartGraphic ? Equalizer.bandCount : settings.activeBandCount
        for i in 0..<Equalizer.bandCount {
            let band = settings.mode == .smartGraphic
                ? Parameters.Band(gain: settings.graphicGains[i], frequency: Equalizer.graphicFrequencies[i])
                : Parameters.Band(gain: settings.bands[i].gainDb, frequency: settings.bands[i].frequencyHz,
                                  q: settings.bands[i].q, type: settings.bands[i].filterType)
            var filter = BiquadFilter()
            let usable = i < activeCount && band.frequency < Float(sampleRate) * Equalizer.maxBandToSampleRateRatio
            filter.configure(centerFrequency: band.frequency, sampleRate: sampleRate,
                             gainInDb: usable ? band.gain : 0, q: band.q, type: band.type)
            responseFilters.append(filter)
        }
        return frequencies.map { hz in responseFilters.reduce(0) { $0 + $1.frequencyResponse(hz, sampleRate: sampleRate) } }
    }

    /// Preamp tracks the highest combined response, leaving 0.5 dB of additional headroom.
    static func automaticPreampDb(_ settings: SoundSettings, sampleRate: Int = 44_100) -> Float {
        guard settings.isEqEnabled else { return 0 }
        let upper = min(18_000, Float(sampleRate) * Equalizer.maxBandToSampleRateRatio)
        let frequencies = (0..<128).map { i in
            pow(10, log10(Equalizer.minFreqHz) + Float(i) / 127 * (log10(upper) - log10(Equalizer.minFreqHz)))
        }
        let peak = response(of: settings, at: frequencies, sampleRate: sampleRate).max() ?? 0
        return peak > 0 ? -min(peak + Equalizer.preampHeadroomDb, Equalizer.maxAutomaticPreampDb) : 0
    }
}
