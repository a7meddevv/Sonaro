import Synchronization

/// Lock-free single-producer / single-consumer ring of interleaved float samples.
/// Producer: the input tap. Consumer: the capture writer queue.
/// Memory is allocated once; neither side allocates, locks or blocks.
final class SampleRingBuffer: @unchecked Sendable {
    let channelCount: Int
    /// Capacity in samples (a multiple of `channelCount`).
    let capacity: Int
    private let storage: UnsafeMutablePointer<Float>
    /// Total samples ever written / read. Monotonic; difference = fill level.
    private let head = Atomic<Int>(0)
    private let tail = Atomic<Int>(0)
    private let droppedSamples = Atomic<Int>(0)
    /// `head` value at the first drop since the last `takeDrops()`, or -1.
    private let firstDropAt = Atomic<Int>(-1)

    init(channelCount: Int, capacityFrames: Int) {
        precondition(channelCount > 0 && capacityFrames > 0)
        self.channelCount = channelCount
        self.capacity = channelCount * capacityFrames
        storage = .allocate(capacity: capacity)
        storage.initialize(repeating: 0, count: capacity)
    }

    deinit {
        storage.deinitialize(count: capacity)
        storage.deallocate()
    }

    var availableToRead: Int {
        head.load(ordering: .acquiring) - tail.load(ordering: .acquiring)
    }

    /// Total samples accepted so far (excludes dropped ones).
    var totalWritten: Int { head.load(ordering: .acquiring) }

    /// Writes one non-interleaved buffer (AVAudioPCMBuffer.floatChannelData layout).
    /// Returns false and records a drop if there is not enough space — never partial writes.
    @discardableResult
    func write(channels: UnsafePointer<UnsafeMutablePointer<Float>>, frames: Int) -> Bool {
        let samples = frames * channelCount
        let h = head.load(ordering: .relaxed)
        guard capacity - (h - tail.load(ordering: .acquiring)) >= samples else {
            recordDrop(at: h, samples: samples)
            return false
        }
        var index = h % capacity
        for frame in 0..<frames {
            for channel in 0..<channelCount {
                storage[index] = channels[channel][frame]
                index += 1
                if index == capacity { index = 0 }
            }
        }
        head.store(h + samples, ordering: .releasing)
        return true
    }

    /// Writes already-interleaved samples.
    @discardableResult
    func write(interleaved source: UnsafePointer<Float>, frames: Int) -> Bool {
        let samples = frames * channelCount
        let h = head.load(ordering: .relaxed)
        guard capacity - (h - tail.load(ordering: .acquiring)) >= samples else {
            recordDrop(at: h, samples: samples)
            return false
        }
        let start = h % capacity
        let first = min(samples, capacity - start)
        (storage + start).update(from: source, count: first)
        if samples > first { storage.update(from: source + first, count: samples - first) }
        head.store(h + samples, ordering: .releasing)
        return true
    }

    /// Reads up to `maxSamples` (rounded down to whole frames). Returns the number of samples read.
    func read(into destination: UnsafeMutablePointer<Float>, maxSamples: Int) -> Int {
        let t = tail.load(ordering: .relaxed)
        let available = head.load(ordering: .acquiring) - t
        var count = min(available, maxSamples)
        count -= count % channelCount
        guard count > 0 else { return 0 }
        let start = t % capacity
        let first = min(count, capacity - start)
        destination.update(from: storage + start, count: first)
        if count > first { (destination + first).update(from: storage, count: count - first) }
        tail.store(t + count, ordering: .releasing)
        return count
    }

    /// Returns and clears drop information: dropped frames and the frame position (in written frames)
    /// where the first drop happened.
    func takeDrops() -> (frames: Int, atFrame: Int)? {
        let dropped = droppedSamples.exchange(0, ordering: .acquiringAndReleasing)
        let at = firstDropAt.exchange(-1, ordering: .acquiringAndReleasing)
        guard dropped > 0 else { return nil }
        return (dropped / channelCount, max(at, 0) / channelCount)
    }

    /// Reports input that could not be stored at all (e.g. an unexpected buffer format).
    func reportDrop(frames: Int) {
        recordDrop(at: head.load(ordering: .relaxed), samples: frames * channelCount)
    }

    private func recordDrop(at position: Int, samples: Int) {
        _ = firstDropAt.compareExchange(expected: -1, desired: position, ordering: .acquiringAndReleasing)
        droppedSamples.wrappingAdd(samples, ordering: .relaxed)
    }
}
