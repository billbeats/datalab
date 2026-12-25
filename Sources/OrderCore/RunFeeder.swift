import AVFoundation

public struct QueueItem: Equatable {
    public let id: UUID
    public let url: URL
    public init(id: UUID, url: URL) { self.id = id; self.url = url }
}

/// Produces one continuous stream of audio from an ordered list of songs, with no gap at the joins,
/// and remembers which song sits where in that stream.
public final class RunFeeder {
    struct Segment {
        let id: UUID
        /// Frame in the stream where this song starts.
        let start: Int
        /// Seconds into the song at that frame.
        let offset: Double
    }

    public let format: AVAudioFormat
    public private(set) var framesFed = 0
    public private(set) var hops: [Hop] = []
    public private(set) var finished = false
    /// Songs that could not be read when their turn came.
    public private(set) var failed: [UUID] = []
    private(set) var segments: [Segment] = []
    private var order: [QueueItem]
    private var reader: SongReader?
    private var meter: HopMeter

    public init(order: [QueueItem], start id: UUID, at seconds: Double) throws {
        guard let item = order.first(where: { $0.id == id }) else { throw CocoaError(.fileNoSuchFile) }
        self.order = order
        let first = try SongReader(url: item.url, startAt: seconds)
        format = first.format
        meter = HopMeter(sampleRate: format.sampleRate)
        reader = first
        segments = [Segment(id: id, start: 0, offset: seconds)]
    }

    public func next() -> AVAudioPCMBuffer? {
        while let current = reader {
            do {
                if let buffer = try current.read() {
                    framesFed += Int(buffer.frameLength)
                    meter.process(buffer) { hops.append($0) }
                    return buffer
                }
            } catch { failed.append(segments.last!.id) }
            openNext()
        }
        return nil
    }

    private func openNext() {
        reader = nil
        var index = order.firstIndex { $0.id == segments.last!.id }.map { $0 + 1 } ?? order.count
        while index < order.count {
            let item = order[index]
            if let opened = try? SongReader(url: item.url, sampleRate: format.sampleRate) {
                reader = opened
                segments.append(Segment(id: item.id, start: framesFed, offset: 0))
                return
            }
            failed.append(item.id)
            index += 1
        }
        finished = true
    }

    /// Which song is heard at a frame of the stream, and how far into it.
    public func song(at frame: Int) -> (id: UUID, seconds: Double) {
        let segment = segments.last { $0.start <= frame } ?? segments[0]
        return (segment.id, segment.offset + Double(max(0, frame - segment.start)) / format.sampleRate)
    }

    /// Takes a new order. Returns false when audio already queued past `frame` no longer matches it,
    /// so the caller has to start again from where it is.
    public func reorder(_ new: [QueueItem], heard frame: Int) -> Bool {
        order = new
        let heard = song(at: frame).id
        guard var index = new.firstIndex(where: { $0.id == heard }) else { return false }
        for segment in segments.drop(while: { $0.start <= frame }) {
            index += 1
            guard index < new.count, new[index].id == segment.id else { return false }
        }
        if finished && index + 1 < new.count { return false }
        return true
    }

    /// Hops up to a frame of the stream.
    public func heardHops(at frame: Int, seconds: Double) -> ArraySlice<Hop> {
        let end = max(0, min(hops.count, frame / meter.hopFrames))
        return hops[max(0, end - Int(seconds * Double(HopMeter.hopsPerSecond)))..<end]
    }
}
