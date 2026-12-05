import Foundation
import CoreMedia

/// A take's pause intervals, expressed in the capture device's host clock.
/// Pause and resume are scheduled at matching instants on both devices.
struct PauseTimeline {
    struct Interval {
        var start: Double
        var end: Double?
    }
    private(set) var intervals: [Interval] = []

    mutating func schedule(paused: Bool, at time: Double) -> Bool {
        guard time.isFinite else { return false }
        if paused {
            if let last = intervals.last {
                guard let end = last.end, time >= end else { return false }
            }
            intervals.append(Interval(start: time, end: nil))
        } else {
            guard let last = intervals.last, last.end == nil, time > last.start else { return false }
            intervals[intervals.count - 1].end = time
        }
        return true
    }

    func removed(at time: Double) -> Double {
        intervals.reduce(0) { total, interval in
            total + max(0, min(time, interval.end ?? time) - interval.start)
        }
    }

    func isPaused(at time: Double) -> Bool {
        intervals.contains { time >= $0.start && time < ($0.end ?? .infinity) }
    }

    /// Drop any audio buffer intersecting a pause, including buffers straddling a boundary.
    /// A video frame is treated as a point. This avoids recording speech from the pause itself.
    func accepts(start: Double, duration: Double = 0) -> Bool {
        guard start.isFinite, duration.isFinite else { return false }
        if isPaused(at: start) { return false }
        return !intervals.contains { start < $0.start && start + max(0, duration) > $0.start }
    }

    func compressed(_ time: Double) -> Double { time - removed(at: time) }

    static func retime(_ sample: CMSampleBuffer, removing seconds: Double) -> CMSampleBuffer? {
        guard seconds > 0.000001 else { return sample }
        var count = 0
        guard CMSampleBufferGetSampleTimingInfoArray(sample, entryCount: 0, arrayToFill: nil,
                                                     entriesNeededOut: &count) == noErr, count > 0 else { return nil }
        var entries = Array(repeating: CMSampleTimingInfo(), count: count)
        guard CMSampleBufferGetSampleTimingInfoArray(sample, entryCount: count, arrayToFill: &entries,
                                                     entriesNeededOut: &count) == noErr else { return nil }
        let shift = CMTime(seconds: seconds, preferredTimescale: 1_000_000_000)
        for i in entries.indices {
            if entries[i].presentationTimeStamp.isValid { entries[i].presentationTimeStamp = entries[i].presentationTimeStamp - shift }
            if entries[i].decodeTimeStamp.isValid { entries[i].decodeTimeStamp = entries[i].decodeTimeStamp - shift }
        }
        var out: CMSampleBuffer?
        guard CMSampleBufferCreateCopyWithNewTiming(allocator: nil, sampleBuffer: sample,
            sampleTimingEntryCount: count, sampleTimingArray: &entries, sampleBufferOut: &out) == noErr else { return nil }
        return out
    }
}
