import AudioToolbox
import AVFoundation
import Foundation
import os

/// Lightweight real-time room processor used when Stage is enabled.
///
/// It is intentionally a mixed-signal fallback: Stage remains useful before the
/// optional six-stem model is downloaded, and model installation can never make
/// the playback graph fail.
final class StageKernel: RenderKernel, @unchecked Sendable {
    private struct RuntimeParameters: Sendable {
        var enabled = false
        var dryGain: Float = 1
        var wetGain: Float = 0
        var roomSize: Float = 0.08
        var damping: Float = 0.8
        var width: Float = 1
        var preDelay: Float = 0
        var diffusion: Float = 0.1

        init(_ settings: StageSettings = StageSettings()) {
            let repaired = settings.repaired()
            enabled = repaired.enabled && repaired.parameters.wetGain > 0
            dryGain = repaired.parameters.dryGain
            wetGain = repaired.parameters.wetGain
            roomSize = repaired.parameters.roomSize
            damping = repaired.parameters.damping
            width = repaired.parameters.width
            preDelay = repaired.parameters.preDelay
            diffusion = repaired.parameters.diffusion
        }
    }

    private let pending = OSAllocatedUnfairLock<RuntimeParameters?>(initialState: RuntimeParameters())
    private let modelBypass = OSAllocatedUnfairLock<Bool>(initialState: false)
    private var parameters = RuntimeParameters()
    private var sampleRate: Double = 44_100
    private var delayLeft: [Float] = []
    private var delayRight: [Float] = []
    private var writeIndex = 0
    private var lowPassLeft: Float = 0
    private var lowPassRight: Float = 0

    func prepare(sampleRate: Double, channels: Int) {
        self.sampleRate = max(sampleRate, 8_000)
        let capacity = max(Int(self.sampleRate * 2.0) + 1, 2)
        delayLeft = Array(repeating: 0, count: capacity)
        delayRight = Array(repeating: 0, count: capacity)
        writeIndex = 0
        lowPassLeft = 0
        lowPassRight = 0
    }

    func apply(_ settings: StageSettings) {
        pending.withLock { $0 = RuntimeParameters(settings) }
    }

    func setModelBypass(_ enabled: Bool) {
        modelBypass.withLock { $0 = enabled }
    }

    func process(_ buffers: UnsafeMutableAudioBufferListPointer, frames: Int, timestamp: UnsafePointer<AudioTimeStamp>) {
        if modelBypass.withLock({ $0 }) { return }
        if let next = pending.withLockIfAvailable({ value -> RuntimeParameters? in
            defer { value = nil }
            return value
        }) ?? nil {
            parameters = next
            if !next.enabled {
                resetState()
            }
        }

        guard parameters.enabled, frames > 0, !delayLeft.isEmpty, buffers.count > 0,
              let left = buffers[0].mData?.assumingMemoryBound(to: Float.self) else { return }

        let right = (buffers.count > 1 ? buffers[1].mData : buffers[0].mData)?.assumingMemoryBound(to: Float.self)
        let capacity = delayLeft.count
        let preDelay = Int(parameters.preDelay * Float(sampleRate))
        let tapOne = boundedDelay(Int((0.019 + 0.026 * Double(parameters.roomSize)) * sampleRate) + preDelay, capacity: capacity)
        let tapTwo = boundedDelay(Int((0.037 + 0.061 * Double(parameters.roomSize)) * sampleRate) + preDelay, capacity: capacity)
        let tapThree = boundedDelay(Int((0.071 + 0.113 * Double(parameters.roomSize)) * sampleRate) + preDelay, capacity: capacity)
        let feedback = 0.18 + 0.48 * parameters.roomSize
        let damping = 0.015 + 0.30 * parameters.damping

        for frame in 0..<frames {
            let inputLeft = left[frame]
            let inputRight = right?[frame] ?? inputLeft
            let oneIndex = ringIndex(writeIndex - tapOne, capacity: capacity)
            let twoIndex = ringIndex(writeIndex - tapTwo, capacity: capacity)
            let threeIndex = ringIndex(writeIndex - tapThree, capacity: capacity)

            let reflectionsLeft = delayLeft[oneIndex] * 0.48 + delayLeft[twoIndex] * 0.32 + delayLeft[threeIndex] * 0.20
            let reflectionsRight = delayRight[oneIndex] * 0.48 + delayRight[twoIndex] * 0.32 + delayRight[threeIndex] * 0.20
            lowPassLeft += (reflectionsLeft - lowPassLeft) * damping
            lowPassRight += (reflectionsRight - lowPassRight) * damping

            let diffuse = (lowPassLeft + lowPassRight) * 0.5 * parameters.diffusion
            let wetLeft = lowPassLeft * (1 - parameters.diffusion) + diffuse
            let wetRight = lowPassRight * (1 - parameters.diffusion) + diffuse
            delayLeft[writeIndex] = inputLeft + wetLeft * feedback
            delayRight[writeIndex] = inputRight + wetRight * feedback

            let wetMid = (wetLeft + wetRight) * 0.5
            let wetSide = (wetLeft - wetRight) * 0.5 * parameters.width
            let outputLeft = parameters.dryGain * inputLeft + parameters.wetGain * (wetMid + wetSide)
            let outputRight = parameters.dryGain * inputRight + parameters.wetGain * (wetMid - wetSide)
            left[frame] = softClip(outputLeft)
            if let right { right[frame] = softClip(outputRight) }

            writeIndex += 1
            if writeIndex == capacity { writeIndex = 0 }
        }
    }

    private func resetState() {
        delayLeft.withUnsafeMutableBufferPointer { $0.initialize(repeating: 0) }
        delayRight.withUnsafeMutableBufferPointer { $0.initialize(repeating: 0) }
        writeIndex = 0
        lowPassLeft = 0
        lowPassRight = 0
    }

    private func boundedDelay(_ value: Int, capacity: Int) -> Int {
        min(max(value, 1), capacity - 1)
    }

    private func ringIndex(_ value: Int, capacity: Int) -> Int {
        let remainder = value % capacity
        return remainder >= 0 ? remainder : remainder + capacity
    }

    private func softClip(_ value: Float) -> Float {
        guard value.isFinite else { return 0 }
        return value / (1 + abs(value))
    }
}
