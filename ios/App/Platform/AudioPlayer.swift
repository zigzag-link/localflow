import AVFoundation
import MediaPlayer

/// Plays one file from the computer, also with the screen locked.
@MainActor @Observable final class AudioPlayer {
    struct Playing: Equatable {
        var id: UUID
        var name: String
        var isPlaying = false
        var time = 0.0
        /// 0 until it is known.
        var duration = 0.0
        /// iOS cannot play this file.
        var isBroken = false
    }
    private(set) var playing: Playing?
    private let player = AVPlayer()
    private var watches: [NSKeyValueObservation] = []
    private var clock: Any?

    func play(_ file: URL, id: UUID, name: String) {
        stop()
        playing = Playing(id: id, name: name)
        let item = AVPlayerItem(url: file)
        watches = [
            item.observe(\.status) { [weak self] item, _ in
                let isBroken = item.status == .failed, duration = item.duration.seconds
                Task { @MainActor in self?.ready(item, duration: duration, isBroken: isBroken) }
            },
            player.observe(\.timeControlStatus) { [weak self] player, _ in
                let isPlaying = player.timeControlStatus != .paused // also set by a phone call, or headphones pulled out
                Task { @MainActor in self?.changed { $0.isPlaying = isPlaying } }
            },
        ]
        clock = player.addPeriodicTimeObserver(forInterval: CMTime(seconds: 0.5, preferredTimescale: 600), queue: .main) { [weak self] time in
            let seconds = time.seconds
            MainActor.assumeIsolated { self?.passed(seconds) }
        }
        takeCommands()
        try? AVAudioSession.sharedInstance().setCategory(.playback)
        player.replaceCurrentItem(with: item)
        resume()
    }

    func toggle() { if playing?.isPlaying == true { player.pause() } else { resume() } }

    func seek(to time: Double) {
        changed { $0.time = time }
        player.seek(to: CMTime(seconds: time, preferredTimescale: 600), toleranceBefore: .zero, toleranceAfter: .zero)
        tellTheLockScreen()
    }

    func stop() {
        guard playing != nil else { return }
        if let clock { player.removeTimeObserver(clock) }
        clock = nil
        watches = []
        player.replaceCurrentItem(with: nil)
        playing = nil
        let commands = MPRemoteCommandCenter.shared()
        for command in [commands.playCommand, commands.pauseCommand, commands.togglePlayPauseCommand, commands.changePlaybackPositionCommand] { command.removeTarget(nil) }
        MPNowPlayingInfoCenter.default().nowPlayingInfo = nil
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
    }

    private func resume() {
        guard let playing, !playing.isBroken else { return }
        if playing.duration > 0, playing.time >= playing.duration - 1 { seek(to: 0) } // it was played to its end
        try? AVAudioSession.sharedInstance().setActive(true)
        player.play()
    }

    private func ready(_ item: AVPlayerItem, duration: Double, isBroken: Bool) {
        guard item === player.currentItem else { return } // another one was chosen meanwhile
        changed {
            $0.isBroken = isBroken
            if duration.isFinite { $0.duration = duration }
        }
    }

    private func passed(_ seconds: Double) {
        if playing?.isPlaying == true, seconds.isFinite { playing?.time = seconds }
    }

    private func changed(_ change: (inout Playing) -> Void) {
        guard var new = playing else { return }
        change(&new)
        guard new != playing else { return }
        playing = new
        tellTheLockScreen()
    }

    private func tellTheLockScreen() {
        guard let playing else { return }
        MPNowPlayingInfoCenter.default().nowPlayingInfo = [
            MPMediaItemPropertyTitle: playing.name,
            MPMediaItemPropertyPlaybackDuration: playing.duration,
            MPNowPlayingInfoPropertyElapsedPlaybackTime: playing.time,
            MPNowPlayingInfoPropertyPlaybackRate: playing.isPlaying ? 1.0 : 0.0,
        ]
    }

    /// The buttons of the lock screen and of headphones. They may be pressed on any thread.
    private func takeCommands() {
        let commands = MPRemoteCommandCenter.shared()
        func on(_ command: MPRemoteCommand, _ act: @escaping @MainActor @Sendable (AudioPlayer) -> Void) {
            command.addTarget { @Sendable [weak self] _ in
                Task { @MainActor in if let self { act(self) } }
                return .success
            }
        }
        on(commands.playCommand) { $0.resume() }
        on(commands.pauseCommand) { $0.player.pause() }
        on(commands.togglePlayPauseCommand) { $0.toggle() }
        commands.changePlaybackPositionCommand.addTarget { @Sendable [weak self] event in
            guard let time = (event as? MPChangePlaybackPositionCommandEvent)?.positionTime else { return .commandFailed }
            Task { @MainActor in self?.seek(to: time) }
            return .success
        }
    }
}
