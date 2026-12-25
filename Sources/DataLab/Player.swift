import AVFoundation
import DataLabCore

/// Everything the window shows about playback, refreshed about 30 times a second while playing.
struct PlayState {
    var songID: UUID?
    var seconds = 0.0
    var isPlaying = false
    var peakL = silenceFloor, peakR = silenceFloor
    var momentary = silenceFloor, shortTerm = silenceFloor
    var failed: [UUID] = []
    /// The latest jump that has taken effect; see `Player.seek`.
    var jump = 0
    /// Nothing will change until the next command, so there is no need to look again.
    var idle = true
}

/// Plays the run. All work happens on one private queue so a busy window can never starve the sound.
final class Player: @unchecked Sendable {
    private let queue = DispatchQueue(label: "datalab.player", qos: .userInteractive)
    private let engine = AVAudioEngine()
    private let node = AVAudioPlayerNode()
    private var feeder: RunFeeder?
    private var jumps = 0
    private var order: [QueueItem] = []
    private var timer: DispatchSourceTimer?
    private var frame = 0
    private var lastHop = 0
    private var state = PlayState()
    private var activity: NSObjectProtocol?
    private var visible = true
    /// Seconds since anything last moved.
    private var still = 0.0
    private var step: Double { visible ? 1.0 / 30 : 0.25 }
    /// Called on the player's queue when there is something new to show.
    private let changed: @Sendable () -> Void

    private let lock = NSLock()
    private var published = PlayState()
    var snapshot: PlayState { lock.withLock { published } }

    init(changed: @escaping @Sendable () -> Void) {
        self.changed = changed
        engine.attach(node)
        // For testing without making noise in the room.
        if ProcessInfo.processInfo.environment["DATALAB_MUTE"] != nil { engine.mainMixerNode.outputVolume = 0 }
        NotificationCenter.default.addObserver(forName: .AVAudioEngineConfigurationChange,
                                               object: engine, queue: nil) { [weak self] _ in
            // Headphones plugged in, output switched and so on: carry on from the same spot.
            self?.command { $0.restart() }
        }
    }

    /// Does something on the queue, and keeps the clock going until everything is still again.
    private func command(_ body: @escaping (Player) -> Void) {
        queue.async { [self] in
            body(self)
            still = 0
            state.idle = false
            if timer == nil { startClock() }
            publish()
            changed()
        }
    }

    /// A window nobody can see needs no moving meters, only enough care to keep the music fed.
    func setVisible(_ on: Bool) {
        queue.async { [self] in
            guard visible != on else { return }
            visible = on
            if timer != nil { startClock() }
        }
    }

    private func startClock() {
        timer?.cancel()
        let new = DispatchSource.makeTimerSource(queue: queue)
        new.schedule(deadline: .now(), repeating: step, leeway: .milliseconds(visible ? 5 : 50))
        new.setEventHandler { [weak self] in self?.tick() }
        new.resume()
        timer = new
    }
    private func publish() { lock.withLock { published = state } }

    func play(_ id: UUID, at seconds: Double = 0) { command { $0.start(id, seconds, playing: true) } }

    /// Moves to a spot, playing on only if already playing.
    /// Returns the jump's number, which shows up in `PlayState.jump` once the position is the new one.
    @discardableResult func seek(_ id: UUID, to seconds: Double) -> Int {
        let number = lock.withLock { jumps += 1; return jumps }
        command {
            $0.state.jump = number
            $0.start(id, seconds, playing: $0.state.isPlaying)
        }
        return number
    }

    func toggle() {
        command { [self] _ in
            if state.isPlaying {
                updateFrame()
                node.pause()
                setPlaying(false)
            } else if let id = state.songID {
                if feeder != nil && engine.isRunning {
                    node.play()
                    setPlaying(true)
                } else {
                    start(id, state.seconds, playing: true)
                }
            } else if let first = order.first {
                start(first.id, 0, playing: true)
            }
        }
    }

    func setOrder(_ new: [QueueItem]) {
        command { [self] _ in
            let old = order
            order = new
            guard let id = state.songID else { return }
            guard new.contains(where: { $0.id == id }) else {
                // The song being heard was removed: move on to the one after it.
                let after = old.drop { $0.id != id }.dropFirst().first { new.contains($0) }
                if let after { start(after.id, 0, playing: state.isPlaying) } else { reset() }
                return
            }
            updateFrame()
            if let feeder, !feeder.reorder(new, heard: frame) { restart() }
        }
    }

    // MARK: On the queue

    private func start(_ id: UUID, _ seconds: Double, playing: Bool) {
        node.stop()
        feeder = nil
        frame = 0
        lastHop = 0
        state.songID = id
        state.seconds = seconds
        guard playing else { setPlaying(false); return }
        do {
            let new = try RunFeeder(order: order, start: id, at: seconds)
            engine.connect(node, to: engine.mainMixerNode, format: new.format)
            if !engine.isRunning { try engine.start() }
            feeder = new
            topUp()
            node.play()
            setPlaying(true)
        } catch {
            state.failed.append(id)
            setPlaying(false)
        }
    }

    private func restart() {
        guard let id = state.songID else { return }
        start(id, state.seconds, playing: state.isPlaying)
    }

    private func reset() {
        node.stop()
        feeder = nil
        state.songID = nil
        state.seconds = 0
        setPlaying(false)
    }

    private func setPlaying(_ on: Bool) {
        state.isPlaying = on
        if on, activity == nil {
            activity = ProcessInfo.processInfo.beginActivity(
                options: [.userInitiated, .idleSystemSleepDisabled], reason: "Playing music")
        } else if !on, let held = activity {
            ProcessInfo.processInfo.endActivity(held)
            activity = nil
        }
        if !on {
            state.momentary = silenceFloor
            state.shortTerm = silenceFloor
        }
    }

    private func topUp() {
        guard let feeder else { return }
        let ahead = Int(feeder.format.sampleRate)
        while feeder.framesFed < frame + ahead, let buffer = feeder.next() {
            node.scheduleBuffer(buffer, completionHandler: nil)
        }
        for id in feeder.failed where !state.failed.contains(id) { state.failed.append(id) }
    }

    private func updateFrame() {
        guard let feeder, state.isPlaying, let render = node.lastRenderTime,
              let time = node.playerTime(forNodeTime: render) else { return }
        frame = max(frame, min(Int(time.sampleTime), feeder.framesFed))
        let now = feeder.song(at: frame)
        state.songID = now.id
        state.seconds = now.seconds
    }

    private func tick() {
        // Meter bars jump up at once and fall at 24 dB a second.
        func fall(_ db: Double) -> Double { db < -60 ? silenceFloor : db - 24 * step }
        state.peakL = fall(state.peakL)
        state.peakR = fall(state.peakR)
        still = state.isPlaying || state.peakL > silenceFloor || state.peakR > silenceFloor ? 0 : still + step
        if let feeder, state.isPlaying {
            updateFrame()
            topUp()
            let hop = feeder.heardHops(at: frame, seconds: 0).endIndex
            for new in feeder.hops[min(lastHop, hop)..<hop] {
                state.peakL = max(state.peakL, 20 * log10(Double(max(new.peakL, 1e-6))))
                state.peakR = max(state.peakR, 20 * log10(Double(max(new.peakR, 1e-6))))
            }
            lastHop = hop
            state.momentary = windowLoudness(feeder.heardHops(at: frame, seconds: 0.4))
            state.shortTerm = windowLoudness(feeder.heardHops(at: frame, seconds: 3))
            if feeder.finished && frame >= feeder.framesFed {
                // End of the run: rewind to the top.
                if let first = order.first { start(first.id, 0, playing: false) } else { reset() }
            }
        }
        if still > 2 {
            // Paused for a while: let go of the sound output and the file, and stop the clock. Playing starts them again.
            node.stop()
            engine.stop()
            feeder = nil
            timer?.cancel()
            timer = nil
            state.idle = true
        }
        publish()
    }
}
