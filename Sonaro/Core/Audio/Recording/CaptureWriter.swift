import CryptoKit
import Dispatch
import Foundation
import Synchronization

/// Drains the ring buffer on its own serial queue, encrypts fixed-size chunks and appends them to
/// the current segment. Owns the recording key for the lifetime of the recording only.
final class CaptureWriter: @unchecked Sendable {
    struct Format: Equatable, Sendable {
        var sampleRate: Double
        var channelCount: Int
    }

    let recordingID: UUID
    /// Called on the main queue if writing fails (e.g. disk full). Everything written before is kept.
    var onFailure: (@Sendable (Error) -> Void)?

    private let queue = DispatchQueue(label: "com.sonaro.capture-writer", qos: .userInitiated)
    private let store: RecordingStore
    private let wrappedKey: WrappedKey
    private var key: SymmetricKey?
    private var timer: DispatchSourceTimer?
    private var segment: SegmentWriter?
    private var segmentIndex: UInt32 = 0
    private var timelineFrame: UInt64 = 0
    private var completedSeconds: Double = 0
    private var format: Format
    private var ring: SampleRingBuffer
    private var scratch: UnsafeMutablePointer<Float>
    private var scratchCapacity: Int
    private var lastSync = DispatchTime.now()
    private var failed = false
    private let durationMicros = Atomic<Int>(0)
    /// Duration of all segments before the current one (frames written / their sample rate).
    private let completedMicros = Atomic<Int>(0)
    private let droppedTotal = Atomic<Int>(0)

    /// Frames lost so far in this recording (each loss is also logged in the file as an event).
    var droppedFrames: Int { droppedTotal.load(ordering: .relaxed) }

    /// Half a second per encrypted chunk: small loss window, modest per-chunk overhead.
    private static let chunkSeconds = 0.5
    /// About ten seconds of headroom between capture and disk.
    private static let ringSeconds = 10.0
    private static let syncInterval: UInt64 = 2_000_000_000

    init(recordingID: UUID, store: RecordingStore, publicKey: P256.KeyAgreement.PublicKey,
         format: Format, metadata: RecordingMetadata) throws {
        self.recordingID = recordingID
        self.store = store
        self.format = format
        let key = SymmetricKey(size: .bits256)
        self.key = key
        self.wrappedKey = try KeyWrapping.wrap(key, for: publicKey, recordingID: recordingID)
        self.ring = Self.makeRing(format)
        let scratch = Self.makeScratch(format)
        self.scratch = scratch.pointer
        self.scratchCapacity = scratch.samples
        _ = try store.createRecordingDirectory(recordingID)
        try openSegment()
        try segment?.appendMetadata(metadata)
        try segment?.synchronize()
    }

    deinit {
        scratch.deallocate()
    }

    /// The ring the input tap must write into. Changes when the format changes.
    var currentRing: SampleRingBuffer { queue.sync { ring } }

    /// Duration of the segments before the current ring, lock-free for the UI.
    var completedSegmentsSeconds: TimeInterval {
        Double(completedMicros.load(ordering: .acquiring)) / 1_000_000
    }

    /// Recorded duration from frames actually written, lock-free for the UI.
    var recordedSeconds: TimeInterval {
        Double(durationMicros.load(ordering: .relaxed)) / 1_000_000
    }

    func start() {
        queue.async { [self] in
            let t = DispatchSource.makeTimerSource(queue: queue)
            t.schedule(deadline: .now() + .milliseconds(100), repeating: .milliseconds(100), leeway: .milliseconds(20))
            t.setEventHandler { [weak self] in self?.drain(flush: false) }
            t.resume()
            timer = t
        }
    }

    func record(_ kind: RecordingEvent.Kind, detail: String? = nil) {
        queue.async { [self] in
            drain(flush: true)
            write(RecordingEvent(kind: kind, frame: timelineFrameNow(), date: Date(), detail: detail))
        }
    }

    /// Drains the old ring into the current segment, closes it, and opens a new segment for `newFormat`.
    /// Must be called while the input tap is removed. Returns the ring for the new tap.
    func rollSegment(to newFormat: Format, reason: RecordingEvent.Kind, detail: String?) -> SampleRingBuffer {
        queue.sync {
            drain(flush: true)
            if newFormat != format {
                timelineFrame += segment?.framesWritten ?? 0
                completedSeconds += Double(segment?.framesWritten ?? 0) / format.sampleRate
                completedMicros.store(Int(completedSeconds * 1_000_000), ordering: .releasing)
                do { try segment?.finalize(recordingComplete: false) } catch { fail(error) }
                segment = nil
                format = newFormat
                ring = Self.makeRing(newFormat)
                scratch.deallocate()
                let newScratch = Self.makeScratch(newFormat)
                scratch = newScratch.pointer
                scratchCapacity = newScratch.samples
                segmentIndex += 1
                do { try openSegment() } catch { fail(error) }
            }
            write(RecordingEvent(kind: reason, frame: timelineFrameNow(), date: Date(), detail: detail))
            return ring
        }
    }

    /// Flushes everything, writes the final chunk and forgets the key.
    func finish(completion: @escaping @Sendable () -> Void) {
        queue.async { [self] in
            timer?.cancel()
            timer = nil
            drain(flush: true)
            if !failed {
                do { try segment?.finalize(recordingComplete: true) } catch { segment?.abandon() }
            } else {
                segment?.abandon()
            }
            segment = nil
            key = nil
            completion()
        }
    }

    // MARK: - Queue-confined

    private func openSegment() throws {
        guard let key else { return }
        let header = SegmentHeader(recordingID: recordingID, segmentIndex: segmentIndex, startFrame: timelineFrame,
                                   sampleRate: format.sampleRate, channelCount: UInt32(format.channelCount),
                                   encoding: .float32LittleEndianInterleaved, wrappedKey: wrappedKey)
        segment = try SegmentWriter(url: store.segmentURL(recordingID, index: segmentIndex), header: header, key: key)
    }

    /// Segment-relative frame position including samples still waiting in the ring.
    private func timelineFrameNow() -> UInt64 {
        (segment?.framesWritten ?? 0) + UInt64(ring.availableToRead / format.channelCount)
    }

    private func drain(flush: Bool) {
        guard !failed, let segment else { return }
        let chunkSamples = scratchCapacity
        while true {
            let available = ring.availableToRead
            if available == 0 || (!flush && available < chunkSamples) { break }
            let count = ring.read(into: scratch, maxSamples: chunkSamples)
            if count == 0 { break }
            do {
                try segment.appendAudio(UnsafeBufferPointer(start: scratch, count: count))
            } catch {
                fail(error); return
            }
        }
        let seconds = completedSeconds + Double(segment.framesWritten) / format.sampleRate
        durationMicros.store(Int(seconds * 1_000_000), ordering: .relaxed)

        if let drops = ring.takeDrops() {
            droppedTotal.add(drops.frames, ordering: .relaxed)
            write(RecordingEvent(kind: .droppedFrames, frame: UInt64(drops.atFrame), date: Date(),
                                 droppedFrames: UInt64(drops.frames)))
        }
        let now = DispatchTime.now()
        if flush || now.uptimeNanoseconds - lastSync.uptimeNanoseconds >= Self.syncInterval {
            do { try segment.synchronize() } catch { fail(error) }
            lastSync = now
        }
    }

    private func write(_ event: RecordingEvent) {
        guard !failed else { return }
        do { try segment?.appendEvent(event) } catch { fail(error) }
    }

    private func fail(_ error: Error) {
        guard !failed else { return }
        failed = true
        segment?.abandon()
        timer?.cancel()
        timer = nil
        let handler = onFailure
        DispatchQueue.main.async { handler?(error) }
    }

    private static func makeRing(_ format: Format) -> SampleRingBuffer {
        SampleRingBuffer(channelCount: format.channelCount,
                         capacityFrames: Int(format.sampleRate * ringSeconds))
    }

    private static func makeScratch(_ format: Format) -> (pointer: UnsafeMutablePointer<Float>, samples: Int) {
        let samples = Int(format.sampleRate * chunkSeconds) * format.channelCount
        return (UnsafeMutablePointer<Float>.allocate(capacity: samples), samples)
    }
}
