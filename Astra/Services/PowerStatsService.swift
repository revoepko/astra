import Foundation

struct ObservedPowerUsageWindows: Equatable {
    let today: TimeInterval?
    let week: TimeInterval?
    let month: TimeInterval?

    static let empty = ObservedPowerUsageWindows(today: nil, week: nil, month: nil)
}

struct ObservedPowerDurations: Equatable {
    let awake: TimeInterval
    let sleep: TimeInterval
    let darkWake: TimeInterval

    static let zero = ObservedPowerDurations(awake: 0, sleep: 0, darkWake: 0)

    var totalElectricUsage: TimeInterval {
        awake + sleep + darkWake
    }
}

private struct ActiveCalendarIntervals {
    let today: DateInterval?
    let week: DateInterval?
    let month: DateInterval?
}

struct PowerStatsService {
    private static let contiguousSampleTolerance: TimeInterval = 15
    private let calendar: Calendar

    init(calendar: Calendar = .autoupdatingCurrent) {
        self.calendar = calendar
    }

    func energyUsage(from samples: [PowerSample], now: Date) -> PowerEnergyUsage {
        let intervals = activeIntervals(containing: now)

        return PowerEnergyUsage(
            today: energyUsage(samples: samples, in: intervals.today),
            week: energyUsage(samples: samples, in: intervals.week),
            month: energyUsage(samples: samples, in: intervals.month)
        )
    }

    func energyUsageSampleCutoff(now: Date) -> Date {
        let intervals = activeIntervals(containing: now)
        let earliestStart = [intervals.today?.start, intervals.week?.start, intervals.month?.start]
            .compactMap { $0 }
            .min() ?? now
        return earliestStart.addingTimeInterval(-Self.contiguousSampleTolerance)
    }

    func observedPowerUsage(from intervals: [ObservedPowerInterval], now: Date) -> ObservedPowerUsageWindows {
        let windows = activeIntervals(containing: now)

        return ObservedPowerUsageWindows(
            today: electricUsage(from: intervals, in: windows.today),
            week: electricUsage(from: intervals, in: windows.week),
            month: electricUsage(from: intervals, in: windows.month)
        )
    }

    func observedPowerDurations(from intervals: [ObservedPowerInterval], in interval: DateInterval) -> ObservedPowerDurations {
        intervals.reduce(.zero) { partialResult, current in
            guard let overlap = overlappingDuration(of: current, with: interval), overlap > 0 else {
                return partialResult
            }

            switch current.state {
            case .awake:
                return ObservedPowerDurations(
                    awake: partialResult.awake + overlap,
                    sleep: partialResult.sleep,
                    darkWake: partialResult.darkWake
                )
            case .sleep:
                return ObservedPowerDurations(
                    awake: partialResult.awake,
                    sleep: partialResult.sleep + overlap,
                    darkWake: partialResult.darkWake
                )
            case .darkWake:
                return ObservedPowerDurations(
                    awake: partialResult.awake,
                    sleep: partialResult.sleep,
                    darkWake: partialResult.darkWake + overlap
                )
            }
        }
    }

    private func energyUsage(samples: [PowerSample], in interval: DateInterval?) -> Double? {
        guard let interval else { return nil }

        let orderedSamples = samples
            .filter { $0.timestamp <= interval.end }
            .sorted { $0.timestamp < $1.timestamp }

        guard orderedSamples.count >= 2 else {
            return nil
        }

        var totalWattSeconds = 0.0
        var anchorSample: PowerSample?

        for sample in orderedSamples {
            guard let anchor = anchorSample else {
                anchorSample = sample
                continue
            }

            let gap = sample.timestamp.timeIntervalSince(anchor.timestamp)
            if gap <= 0 {
                anchorSample = sample
                continue
            }

            if gap <= Self.contiguousSampleTolerance && anchor.isUsableForIntegration {
                let start = max(interval.start, anchor.timestamp)
                let end = min(interval.end, sample.timestamp)
                if end > start {
                    totalWattSeconds += anchor.watts * end.timeIntervalSince(start)
                }
            }

            if sample.isUsableForIntegration {
                anchorSample = sample
                continue
            }

            anchorSample = nil
        }

        guard totalWattSeconds > 0 else {
            return nil
        }

        return totalWattSeconds / 3600.0
    }

    private func overlappingDuration(of observedInterval: ObservedPowerInterval, with window: DateInterval) -> TimeInterval? {
        let start = max(observedInterval.startAt, window.start)
        let end = min(observedInterval.endAt, window.end)
        guard end > start else { return nil }
        return end.timeIntervalSince(start)
    }

    private func electricUsage(from intervals: [ObservedPowerInterval], in interval: DateInterval?) -> TimeInterval? {
        guard let interval else { return nil }

        let durations = observedPowerDurations(from: intervals, in: interval)
        let total = durations.totalElectricUsage
        return total > 0 ? total : nil
    }

    private func activeIntervals(containing now: Date) -> ActiveCalendarIntervals {
        ActiveCalendarIntervals(
            today: activeInterval(containing: now, component: .day),
            week: activeInterval(containing: now, component: .weekOfYear),
            month: activeInterval(containing: now, component: .month)
        )
    }

    private func activeInterval(containing now: Date, component: Calendar.Component) -> DateInterval? {
        guard let fullInterval = calendar.dateInterval(of: component, for: now) else {
            return nil
        }

        let end = min(fullInterval.end, now)
        guard end >= fullInterval.start else {
            return nil
        }

        return DateInterval(start: fullInterval.start, end: end)
    }
}
