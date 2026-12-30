import AVFoundation
import SwiftUI
import UIKit

/// Muted, looping HLS artwork rendered by AVPlayerLayer without transport controls.
struct AnimatedArtworkVideoView: UIViewRepresentable {
    let url: URL
    let isPlaying: Bool
    var videoGravity: AVLayerVideoGravity = .resizeAspectFill

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeUIView(context: Context) -> PlayerLayerView {
        let view = PlayerLayerView()
        view.playerLayer.videoGravity = videoGravity
        context.coordinator.update(url: url, isPlaying: isPlaying, layer: view.playerLayer)
        return view
    }

    func updateUIView(_ view: PlayerLayerView, context: Context) {
        view.playerLayer.videoGravity = videoGravity
        context.coordinator.update(url: url, isPlaying: isPlaying, layer: view.playerLayer)
    }

    static func dismantleUIView(_ view: PlayerLayerView, coordinator: Coordinator) {
        coordinator.stop()
        view.playerLayer.player = nil
    }

    final class PlayerLayerView: UIView {
        override class var layerClass: AnyClass { AVPlayerLayer.self }
        var playerLayer: AVPlayerLayer { layer as! AVPlayerLayer }
        override func layoutSubviews() {
            super.layoutSubviews()
            playerLayer.frame = bounds
        }
    }

    final class Coordinator {
        private var currentURL: URL?
        private var player: AVQueuePlayer?
        private var looper: AVPlayerLooper?
        private var shouldPlay = false
        private var observers: [NSObjectProtocol] = []
        private var recoveryTimer: DispatchSourceTimer?

        func update(url: URL, isPlaying: Bool, layer: AVPlayerLayer) {
            shouldPlay = isPlaying
            if currentURL != url {
                stop()
                currentURL = url
                let item = AVPlayerItem(url: url)
                let queue = AVQueuePlayer()
                queue.isMuted = true
                queue.volume = 0
                queue.automaticallyWaitsToMinimizeStalling = true
                looper = AVPlayerLooper(player: queue, templateItem: item)
                player = queue
                layer.player = queue
                installRecovery(for: item, player: queue)
            }
            if isPlaying {
                resumeIfNeeded()
            } else {
                player?.pause()
            }
        }

        func stop() {
            shouldPlay = false
            recoveryTimer?.cancel()
            recoveryTimer = nil
            observers.forEach(NotificationCenter.default.removeObserver)
            observers.removeAll()
            player?.pause()
            player?.removeAllItems()
            looper = nil
            player = nil
            currentURL = nil
        }

        private func installRecovery(for item: AVPlayerItem, player: AVQueuePlayer) {
            let center = NotificationCenter.default
            let stalled = center.addObserver(
                forName: .AVPlayerItemPlaybackStalled,
                object: item,
                queue: .main
            ) { [weak self] _ in
                self?.scheduleRecovery()
            }
            let failed = center.addObserver(
                forName: .AVPlayerItemFailedToPlayToEndTime,
                object: item,
                queue: .main
            ) { [weak self] _ in
                self?.scheduleRecovery()
            }
            observers = [stalled, failed]

            recoveryTimer = DispatchSource.makeTimerSource(queue: .main)
            recoveryTimer?.schedule(deadline: .now() + 1, repeating: .seconds(1))
            recoveryTimer?.setEventHandler { [weak self] in
                self?.resumeIfNeeded()
            }
            recoveryTimer?.resume()
        }

        private func scheduleRecovery() {
            guard shouldPlay else { return }
            player?.play()
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { [weak self] in
                self?.resumeIfNeeded()
            }
        }

        private func resumeIfNeeded() {
            guard shouldPlay, let player else { return }
            switch player.timeControlStatus {
            case .paused:
                player.play()
            case .waitingToPlayAtSpecifiedRate:
                // A stalled item can remain in the waiting state after the
                // network has recovered. Re-issuing play lets AVFoundation
                // re-evaluate the current queue item without rebuilding it.
                player.play()
            case .playing:
                break
            @unknown default:
                player.play()
            }
        }
    }
}
