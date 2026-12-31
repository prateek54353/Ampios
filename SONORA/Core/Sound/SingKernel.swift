import AudioToolbox
import AVFoundation
import Foundation
import os

/// Lightweight fallback for Sing before the optional Core ML separator is downloaded.
/// It uses the stereo centre/side relationship, which is useful for ordinary stereo
/// masters and keeps the effect sample-synchronous and allocation-free.
final class SingKernel: RenderKernel, @unchecked Sendable {
    enum Mode: String, Sendable {
        case original
        case singAlong
        case vocalsOnly
    }

    private let pending = OSAllocatedUnfairLock<Mode?>(initialState: .original)
    private let modelBypass = OSAllocatedUnfairLock<Bool>(initialState: false)
    private var mode: Mode = .original

    func prepare(sampleRate: Double, channels: Int) {}

    func apply(_ mode: Mode) {
        pending.withLock { $0 = mode }
    }

    func setModelBypass(_ enabled: Bool) {
        modelBypass.withLock { $0 = enabled }
    }

    func process(_ buffers: UnsafeMutableAudioBufferListPointer, frames: Int, timestamp: UnsafePointer<AudioTimeStamp>) {
        if modelBypass.withLock({ $0 }) { return }
        if let next = pending.withLockIfAvailable({ value -> Mode? in
            defer { value = nil }
            return value
        }) ?? nil {
            mode = next
        }
        guard mode != .original, frames > 0, buffers.count > 0,
              let left = buffers[0].mData?.assumingMemoryBound(to: Float.self) else { return }
        let right = (buffers.count > 1 ? buffers[1].mData : buffers[0].mData)?.assumingMemoryBound(to: Float.self)
        guard let right else { return }

        for frame in 0..<frames {
        let l: Swift.Float = left[frame]
        let r: Swift.Float = right[frame]
        let mid: Swift.Float = (l + r) * Swift.Float(0.5)
        let side: Swift.Float = (l - r) * Swift.Float(0.5)
            switch mode {
            case .original:
                break
            case .singAlong:
                // Reduce centred vocals while preserving stereo instruments.
                left[frame] = side
                right[frame] = -side
            case .vocalsOnly:
                left[frame] = mid
                right[frame] = mid
            }
        }
    }
}
