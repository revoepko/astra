import AppKit
import Foundation
import OSLog

enum EnergyUsageMetric: CaseIterable, Hashable, Identifiable {
    case todayUsage
    case weekUsage
    case monthUsage

    var id: Self { self }

    var title: String {
        switch self {
        case .todayUsage:
            return "오늘 사용량"
        case .weekUsage:
            return "이번주 사용량"
        case .monthUsage:
            return "이번달 사용량"
        }
    }
}

enum CurrentPowerQualityStatus: String {
    case normal = "정상"
    case warning = "주의"
    case unavailable = "읽기 불가"
}

@MainActor
final class AppModel: ObservableObject {
    @Published var currentPowerWatts: Double?
    @Published private(set) var currentPowerQualityStatus: CurrentPowerQualityStatus = .normal
    @Published private(set) var currentReadFailureCount = 0
    @Published var energyUsage: PowerEnergyUsage = .empty
    @Published var recentSleepSummary = "최근 슬립 기록 없음"
    @Published private(set) var recentSleepDetails: RecentSleepDetails?
    @Published private(set) var observedPowerUsage = ObservedPowerUsageWindows.empty
    @Published private(set) var observedPowerUsageNote = "관측 데이터가 쌓이면 전기 사용 시간이 표시됩니다."
    @Published var selectedEnergyUsageMetric: EnergyUsageMetric = .todayUsage
    @Published var thresholdState: ThresholdPolicyState = .insufficientData
    @Published var thresholdAction: ThresholdPolicyAction = .none

    private let powerReader: PowerReading
    private let sampleStore: SampleStore
    private let sleepEventStore: SleepEventStore
    private let observedPowerIntervalStore: ObservedPowerIntervalStore
    private let statsService: PowerStatsService
    private let sleepMonitor: SleepMonitoring
    private let thresholdSettings: ThresholdMonitoringSettings
    private let updateChecker: UpdateChecking

    private var displayTimer: Timer?
    private var storageTimer: Timer?
    private var currentSleepState: SleepPowerState = .unknown
    private var activeSleepSession: ActiveSleepSession?
    private var activeObservedPowerInterval: ActiveObservedPowerInterval?
    private var lastRetentionPurgeDate: Date?
    private var thresholdPolicy: ThresholdPolicy?
    private var thresholdSampleCount = 0
    private let observedSessionID = UUID()
    private var appLifecycleObservers: [NSObjectProtocol] = []
    private var workspaceLifecycleObservers: [NSObjectProtocol] = []
    private var didFinalizeObservedSession = false
    private var didShutdown = false
    nonisolated private static let logger = Logger(subsystem: "com.epko.astra", category: "AppModel")

    init(
        powerReader: PowerReading,
        sampleStore: SampleStore,
        sleepEventStore: SleepEventStore,
        observedPowerIntervalStore: ObservedPowerIntervalStore = DiscardingObservedPowerIntervalStore(),
        statsService: PowerStatsService,
        sleepMonitor: SleepMonitoring,
        thresholdSettings: ThresholdMonitoringSettings = .default,
        updateChecker: UpdateChecking? = nil
    ) {
        self.powerReader = powerReader
        self.sampleStore = sampleStore
        self.sleepEventStore = sleepEventStore
        self.observedPowerIntervalStore = observedPowerIntervalStore
        self.statsService = statsService
        self.sleepMonitor = sleepMonitor
        self.thresholdSettings = thresholdSettings
        self.updateChecker = updateChecker ?? DisabledUpdateChecker()
        self.thresholdPolicy = thresholdSettings.makePolicy()

        let now = Date()
        let reading = refreshCurrentPower(referenceDate: now)
        let watts = reading.watts
        enforceRetentionIfNeeded(referenceDate: now, force: true)
        refreshEnergyUsage(referenceDate: now)
        refreshThresholdStatus(referenceDate: now, powerWatts: watts)
        refreshSleepSummary()
        refreshObservedPowerUsage(referenceDate: now)
        registerLifecycleObservers()
        startTimers()
        startSleepMonitoring()
    }

    deinit {
        if !didFinalizeObservedSession {
            didFinalizeObservedSession = true
            let endAt = Date()

            if let activeObservedPowerInterval,
               endAt > activeObservedPowerInterval.startAt {
                let interval = ObservedPowerInterval(
                    startAt: activeObservedPowerInterval.startAt,
                    endAt: endAt,
                    state: activeObservedPowerInterval.state,
                    source: activeObservedPowerInterval.source,
                    observedSessionID: activeObservedPowerInterval.observedSessionID
                )
                do {
                    try observedPowerIntervalStore.append(interval)
                } catch {
                    Self.logger.error("observedPowerIntervalStore.append during deinit failed: \(error.localizedDescription)")
                }
            }

            if let activeSleepSession,
               endAt > activeSleepSession.startAt {
                let event = SleepEvent(
                    startAt: activeSleepSession.startAt,
                    endAt: endAt,
                    type: activeSleepSession.type,
                    source: activeSleepSession.source
                )
                do {
                    try sleepEventStore.append(event)
                } catch {
                    Self.logger.error("sleepEventStore.append during deinit failed: \(error.localizedDescription)")
                }
            }
        }

        appLifecycleObservers.forEach(NotificationCenter.default.removeObserver)
        workspaceLifecycleObservers.forEach(NSWorkspace.shared.notificationCenter.removeObserver)
        displayTimer?.invalidate()
        storageTimer?.invalidate()
        sleepMonitor.stop()
    }

    static func live() -> AppModel {
        let bootstrap = LegacyStoreBootstrap()

        return AppModel(
            powerReader: SMCPowerReader(),
            sampleStore: bootstrap.makeSampleStore(),
            sleepEventStore: bootstrap.makeSleepEventStore(),
            observedPowerIntervalStore: JSONObservedPowerIntervalStore(url: AppPaths.observedPowerIntervalsURL()),
            statsService: PowerStatsService(),
            sleepMonitor: WorkspaceSleepMonitor(),
            updateChecker: LiveUpdateCheckerFactory.make()
        )
    }

    var currentPowerDisplay: String {
        formatNumber(currentPowerWatts)
    }

    var todayEnergyUsageDisplay: String { formatEnergyUsageText(energyUsage.today) }
    var weekEnergyUsageDisplay: String { formatEnergyUsageText(energyUsage.week) }
    var monthEnergyUsageDisplay: String { formatEnergyUsageText(energyUsage.month) }
    var selectedEnergyUsageMetricTitle: String { selectedEnergyUsageMetric.title }

    var selectedEnergyUsageMetricValueDisplay: String {
        formatEnergy(selectedEnergyUsageValue).value
    }

    var selectedEnergyUsageMetricUnitDisplay: String {
        formatEnergy(selectedEnergyUsageValue).unit
    }

    var energyUsageStatusDisplay: String {
        if hasEnergyUsageData {
            return "오늘, 이번주, 이번달 관측 사용량"
        }

        return "저장된 샘플이 쌓이면 사용량이 표시됩니다."
    }

    var hasEnergyUsageData: Bool {
        energyUsage.today != nil || energyUsage.week != nil || energyUsage.month != nil
    }

    var todayObservedPowerUsageDisplay: String {
        formatObservedDuration(observedPowerUsage.today)
    }

    var weekObservedPowerUsageDisplay: String {
        formatObservedDuration(observedPowerUsage.week)
    }

    var monthObservedPowerUsageDisplay: String {
        formatObservedDuration(observedPowerUsage.month)
    }

    var hasObservedPowerUsageData: Bool {
        observedPowerUsage.today != nil || observedPowerUsage.week != nil || observedPowerUsage.month != nil
    }

    var isUpdateCheckingAvailable: Bool {
        updateChecker.isUpdateCheckingAvailable
    }

    var thresholdStatusTitle: String {
        guard thresholdSettings.isEnabled else {
            return "임계치 모니터링 꺼짐"
        }

        switch thresholdState {
        case .insufficientData:
            return "임계치 판단 대기 중"
        case .normal:
            return thresholdAction == .recovered ? "임계치 회복" : "임계치 여유 있음"
        case .approaching:
            return "임계치 근접"
        case .exceeded:
            return "임계치 초과"
        }
    }

    var currentPowerQualityStatusTitle: String {
        currentPowerQualityStatus.rawValue
    }

    var currentPowerQualityAccessory: String {
        switch currentPowerQualityStatus {
        case .normal:
            return "추정치"
        case .warning:
            if (latestPowerReadingStateFlags & PowerSample.QualityFlags.invalidValue) != 0 {
                return "비정상 값 감지"
            }

            if (latestPowerReadingStateFlags & PowerSample.QualityFlags.suspectJump) != 0 {
                return "급격한 변화 감지"
            }

            return "주의"
        case .unavailable:
            if currentReadFailureCount > 0 {
                return "연속 읽기 실패 \(currentReadFailureCount)회"
            }
            return "읽기 불가"
        }
    }

    var thresholdStatusDetail: String {
        guard let configuration = thresholdSettings.manualConfiguration else {
            return "설정을 켜면 수동 임계치 기준으로 현재 전력을 평가합니다."
        }

        switch thresholdState {
        case .insufficientData:
            return "판정에 필요한 샘플이 아직 부족합니다."
        case .normal:
            if thresholdAction == .recovered {
                return "최근 경고 구간에서 회복했습니다."
            }
            return "경고 \(formatWatts(configuration.warningThreshold)), 초과 \(formatWatts(configuration.exceededThreshold)) 기준"
        case .approaching:
            return "경고 기준 \(formatWatts(configuration.warningThreshold)) 근처입니다."
        case .exceeded:
            return "초과 기준 \(formatWatts(configuration.exceededThreshold))를 넘었습니다."
        }
    }

    func manualRefresh() {
        let now = Date()
        let reading = refreshCurrentPower(referenceDate: now)
        persistCurrentPowerSample(referenceDate: now)
        let watts = reading.watts
        refreshEnergyUsage(referenceDate: now)
        refreshThresholdStatus(referenceDate: now, powerWatts: watts)
        refreshSleepSummary()
    }

    func checkForUpdates() {
        guard updateChecker.isUpdateCheckingAvailable else { return }
        updateChecker.checkForUpdates()
    }

    func quit() {
        performShutdown(at: Date())
        NSApp.terminate(nil)
    }

    private func startTimers() {
        displayTimer = Timer.scheduledTimer(withTimeInterval: 1.0, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                let now = Date()
                let watts = self.refreshCurrentPower(referenceDate: now).watts
                self.refreshObservedPowerUsage(referenceDate: now)
                self.refreshThresholdStatus(referenceDate: now, powerWatts: watts)
            }
        }

        storageTimer = Timer.scheduledTimer(withTimeInterval: 5.0, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                let now = Date()
                self.persistCurrentPowerSample(referenceDate: now)
                self.refreshEnergyUsage(referenceDate: now)
                self.refreshObservedPowerUsage(referenceDate: now)
                self.refreshThresholdStatus(referenceDate: now, powerWatts: self.currentPowerWatts)
            }
        }
    }

    private func registerLifecycleObservers() {
        let appObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.willTerminateNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.performShutdown(at: Date())
            }
        }
        appLifecycleObservers.append(appObserver)

        let powerOffObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.willPowerOffNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.performShutdown(at: Date())
            }
        }
        workspaceLifecycleObservers.append(powerOffObserver)
    }

    private func startSleepMonitoring() {
        sleepMonitor.start { [weak self] snapshot in
            self?.handleSleepStateChangeFromMonitor(snapshot)
        }
    }

    private func handleSleepStateChangeFromMonitor(_ snapshot: SleepStateSnapshot) {
        if Thread.isMainThread {
            MainActor.assumeIsolated {
                handleSleepStateChange(snapshot)
            }
            return
        }

        DispatchQueue.main.async { [weak self] in
            MainActor.assumeIsolated {
                self?.handleSleepStateChange(snapshot)
            }
        }
    }

    private func performShutdown(at endAt: Date) {
        guard !didShutdown else { return }
        didShutdown = true

        finalizeObservedSession(at: endAt)
        removeLifecycleObservers()
        invalidateTimers()
        sleepMonitor.stop()
    }

    private func removeLifecycleObservers() {
        appLifecycleObservers.forEach(NotificationCenter.default.removeObserver)
        appLifecycleObservers.removeAll()
        workspaceLifecycleObservers.forEach(NSWorkspace.shared.notificationCenter.removeObserver)
        workspaceLifecycleObservers.removeAll()
    }

    private func invalidateTimers() {
        displayTimer?.invalidate()
        displayTimer = nil
        storageTimer?.invalidate()
        storageTimer = nil
    }

    @discardableResult
    private func refreshCurrentPower(referenceDate: Date) -> PowerReadingResult {
        let result = powerReader.readSystemPowerWatts()

        let flags: UInt8
        let displayWatts: Double?

        switch result {
        case .readFailed:
            flags = PowerSample.QualityFlags.readFailed
            displayWatts = nil
            currentReadFailureCount += 1
            lastValidWattsForJump = nil
            currentPowerQualityStatus = .unavailable
        case .invalidValue:
            flags = PowerSample.QualityFlags.invalidValue
            displayWatts = nil
            lastValidWattsForJump = nil
            currentReadFailureCount = 0
            currentPowerQualityStatus = .warning
        case .success(let watts):
            let suspectFlags = suspectJumpFlag(for: watts)
            flags = suspectFlags
            displayWatts = watts
            currentReadFailureCount = 0
            currentPowerWatts = watts
            currentPowerQualityStatus = suspectFlags == 0 ? .normal : .warning
            lastValidWattsForJump = watts
        }

        let persistedStateFlags: UInt8 = flags
        latestPowerReadingStateFlags = persistedStateFlags
        latestPowerReadingTimestamp = referenceDate
        currentPowerWatts = displayWatts

        return result
    }

    private func persistCurrentPowerSample(referenceDate: Date) {
        let sampleTimestamp = latestPowerReadingTimestamp ?? referenceDate
        let sample = PowerSample(
            timestamp: sampleTimestamp,
            watts: currentPowerWatts ?? .nan,
            stateFlags: latestPowerReadingStateFlags
        )
        do {
            try sampleStore.append(sample)
        } catch {
            Self.logger.error("sampleStore.append failed: \(error.localizedDescription)")
        }
        enforceRetentionIfNeeded(referenceDate: referenceDate)
    }

    private func refreshEnergyUsage(referenceDate: Date) {
        let cutoff = statsService.energyUsageSampleCutoff(now: referenceDate)
        let recentSamples: [PowerSample]
        do {
            recentSamples = try sampleStore.loadSamples(since: cutoff)
        } catch {
            Self.logger.error("sampleStore.loadSamples(since:) failed: \(error.localizedDescription)")
            recentSamples = []
        }
        thresholdSampleCount = recentSamples.filter(\.isUsableForIntegration).count
        var displaySamples = recentSamples

        if let transientSample = transientPowerSample(at: referenceDate, persistedSamples: recentSamples) {
            displaySamples.append(transientSample)
        }

        energyUsage = statsService.energyUsage(from: displaySamples, now: referenceDate)
    }

    private func refreshObservedPowerUsage(referenceDate: Date) {
        let persistedIntervals: [ObservedPowerInterval]
        do {
            persistedIntervals = try observedPowerIntervalStore.loadAllIntervals()
        } catch {
            Self.logger.error("observedPowerIntervalStore.loadAllIntervals failed: \(error.localizedDescription)")
            persistedIntervals = []
        }
        var intervals = persistedIntervals

        if let activeObservedPowerInterval,
           referenceDate > activeObservedPowerInterval.startAt {
            intervals.append(
                ObservedPowerInterval(
                    startAt: activeObservedPowerInterval.startAt,
                    endAt: referenceDate,
                    state: activeObservedPowerInterval.state,
                    source: activeObservedPowerInterval.source,
                    observedSessionID: activeObservedPowerInterval.observedSessionID
                )
            )
        }

        observedPowerUsage = statsService.observedPowerUsage(from: intervals, now: referenceDate)

        if hasObservedPowerUsageData {
            observedPowerUsageNote = "관측 기준 집계입니다. 앱이 실행되지 않은 구간은 버립니다."
        } else {
            observedPowerUsageNote = "관측 데이터가 쌓이면 전기 사용 시간이 표시됩니다."
        }
    }

    private func refreshThresholdStatus(referenceDate: Date, powerWatts: Double?) {
        guard var thresholdPolicy else {
            thresholdState = .normal
            thresholdAction = .none
            return
        }

        guard let powerWatts else {
            self.thresholdPolicy = thresholdPolicy
            thresholdState = thresholdPolicy.state.status
            thresholdAction = .none
            return
        }

        let effectiveSampleCount = max(thresholdSampleCount, 1)
        let output = thresholdPolicy.update(
            ThresholdPolicyInput(
                timestamp: referenceDate,
                value: powerWatts,
                sampleCount: effectiveSampleCount
            )
        )
        self.thresholdPolicy = thresholdPolicy
        thresholdState = output.state
        thresholdAction = output.action
    }

    private func refreshSleepSummary() {
        if let activeSleepSession {
            let start = Self.dateFormatter.string(from: activeSleepSession.startAt)
            recentSleepSummary = "현재 \(activeSleepSession.type.displayName) 중 (\(start) 시작)"
            recentSleepDetails = nil
            return
        }

        let events: [SleepEvent]
        do {
            events = try sleepEventStore.loadAllEvents()
        } catch {
            Self.logger.error("sleepEventStore.loadAllEvents failed: \(error.localizedDescription)")
            events = []
        }
        guard let recentSession = recentSleepSession(from: events) else {
            recentSleepSummary = "최근 슬립 기록 없음"
            recentSleepDetails = nil
            return
        }

        let durationString = formatSleepDuration(recentSession.duration)
        let start = Self.dateFormatter.string(from: recentSession.startAt)
        let end = Self.dateFormatter.string(from: recentSession.endAt)
        let range = "\(start) - \(end)"

        if recentSession.darkWakeDuration > 0 {
            let darkWakeDuration = formatSleepDuration(recentSession.darkWakeDuration)
            recentSleepSummary = "\(recentSession.title) \(durationString) (\(range))\n백그라운드 활성 \(darkWakeDuration) 포함"
            recentSleepDetails = RecentSleepDetails(
                title: recentSession.title,
                duration: durationString,
                range: range,
                supplementalTitle: "백그라운드 활성",
                supplementalDuration: darkWakeDuration
            )
            return
        }

        recentSleepSummary = "\(recentSession.title) \(durationString) (\(range))"
        recentSleepDetails = RecentSleepDetails(
            title: recentSession.title,
            duration: durationString,
            range: range
        )
    }

    private func handleSleepStateChange(_ snapshot: SleepStateSnapshot) {
        guard let observedState = snapshot.observedIntervalState else {
            return
        }

        transitionObservedPowerInterval(to: observedState, at: snapshot.observedAt, source: snapshot.source)

        guard snapshot.state != currentSleepState else {
            return
        }

        switch snapshot.persistedEventType {
        case .sleep, .darkWake:
            transitionToIntervalState(snapshot)
        case nil:
            finishActiveSleepSession(at: snapshot.observedAt)
        }

        currentSleepState = snapshot.state
        refreshSleepSummary()
        refreshObservedPowerUsage(referenceDate: snapshot.observedAt)
    }

    private func transitionObservedPowerInterval(
        to state: ObservedPowerIntervalState,
        at observedAt: Date,
        source: SleepEventSource
    ) {
        if let activeObservedPowerInterval,
           activeObservedPowerInterval.state == state,
           activeObservedPowerInterval.source == source {
            return
        }

        finishActiveObservedPowerInterval(at: observedAt)
        activeObservedPowerInterval = ActiveObservedPowerInterval(
            startAt: observedAt,
            state: state,
            source: source,
            observedSessionID: observedSessionID
        )
    }

    private func transitionToIntervalState(_ snapshot: SleepStateSnapshot) {
        guard let nextType = snapshot.persistedEventType else { return }

        if let activeSleepSession,
           activeSleepSession.type == nextType,
           activeSleepSession.source == snapshot.source {
            return
        }

        finishActiveSleepSession(at: snapshot.observedAt)
        activeSleepSession = ActiveSleepSession(
            startAt: snapshot.observedAt,
            type: nextType,
            source: snapshot.source
        )
    }

    private func finishActiveSleepSession(at endAt: Date) {
        guard let activeSleepSession else { return }
        self.activeSleepSession = nil

        guard endAt > activeSleepSession.startAt else { return }

        let event = SleepEvent(
            startAt: activeSleepSession.startAt,
            endAt: endAt,
            type: activeSleepSession.type,
            source: activeSleepSession.source
        )
        do {
            try sleepEventStore.append(event)
        } catch {
            Self.logger.error("sleepEventStore.append failed: \(error.localizedDescription)")
        }
    }

    private func finishActiveObservedPowerInterval(at endAt: Date) {
        guard let activeObservedPowerInterval else { return }
        self.activeObservedPowerInterval = nil

        guard endAt > activeObservedPowerInterval.startAt else { return }

        let interval = ObservedPowerInterval(
            startAt: activeObservedPowerInterval.startAt,
            endAt: endAt,
            state: activeObservedPowerInterval.state,
            source: activeObservedPowerInterval.source,
            observedSessionID: activeObservedPowerInterval.observedSessionID
        )
        do {
            try observedPowerIntervalStore.append(interval)
        } catch {
            Self.logger.error("observedPowerIntervalStore.append failed: \(error.localizedDescription)")
        }
    }

    private func finalizeActiveIntervals(at endAt: Date) {
        finishActiveObservedPowerInterval(at: endAt)
        finishActiveSleepSession(at: endAt)
    }

    private func finalizeObservedSession(at endAt: Date) {
        guard !didFinalizeObservedSession else { return }
        didFinalizeObservedSession = true
        finalizeActiveIntervals(at: endAt)
    }

    private func enforceRetentionIfNeeded(referenceDate: Date, force: Bool = false) {
        let shouldPurge: Bool
        if force {
            shouldPurge = true
        } else if let lastRetentionPurgeDate {
            shouldPurge = referenceDate.timeIntervalSince(lastRetentionPurgeDate) >= Self.retentionPurgeInterval
        } else {
            shouldPurge = true
        }

        guard shouldPurge else { return }

        do {
            try sampleStore.purgeOldSamples(referenceDate: referenceDate)
        } catch {
            Self.logger.error("sampleStore.purgeOldSamples failed: \(error.localizedDescription)")
        }
        lastRetentionPurgeDate = referenceDate
    }

    private func formatObservedDuration(_ value: TimeInterval?) -> String {
        guard let value else { return "관측 대기 중" }
        return Self.observedDurationFormatter.string(from: value) ?? "0분"
    }

    private func formatNumber(_ value: Double?) -> String {
        guard let value else { return "--.-" }
        return Self.numberFormatter.string(from: NSNumber(value: value)) ?? "--.-"
    }

    private func formatWatts(_ value: Double) -> String {
        let text = formatNumber(value)
        return "\(text) W"
    }

    private var selectedEnergyUsageValue: Double? {
        switch selectedEnergyUsageMetric {
        case .todayUsage:
            return energyUsage.today
        case .weekUsage:
            return energyUsage.week
        case .monthUsage:
            return energyUsage.month
        }
    }

    private func transientPowerSample(at referenceDate: Date, persistedSamples: [PowerSample]) -> PowerSample? {
        guard let lastSample = persistedSamples.last, referenceDate > lastSample.timestamp else {
            return nil
        }

        let flags = latestPowerReadingStateFlags
        let watts = currentPowerWatts ?? .nan
        return PowerSample(timestamp: referenceDate, watts: watts, stateFlags: flags)
    }

    private func suspectJumpFlag(for watts: Double) -> UInt8 {
        guard let lastWatts = lastValidWattsForJump else { return 0 }
        let delta = abs(watts - lastWatts)
        let threshold = max(25.0, lastWatts * 1.5)
        return delta >= threshold ? PowerSample.QualityFlags.suspectJump : 0
    }

    private func formatEnergyUsageText(_ value: Double?) -> String {
        guard value != nil else {
            return "샘플 대기 중"
        }

        let formatted = formatEnergy(value)
        return "\(formatted.value) \(formatted.unit)"
    }

    private func formatEnergy(_ value: Double?) -> (value: String, unit: String) {
        guard let value else {
            return ("--.-", "Wh")
        }

        if value >= 1000 {
            let kilowattHours = value / 1000
            let text = Self.kilowattHourFormatter.string(from: NSNumber(value: kilowattHours)) ?? "--.-"
            return (text, "kWh")
        }

        let text = Self.wattHourFormatter.string(from: NSNumber(value: value)) ?? "--.-"
        return (text, "Wh")
    }

    private func recentSleepSession(from events: [SleepEvent]) -> SleepSessionSummary? {
        guard let lastEvent = events.last else { return nil }

        var sessionStart = lastEvent.startAt
        let sessionEnd = lastEvent.endAt
        var sleepDuration: TimeInterval = lastEvent.type == .sleep ? lastEvent.duration : 0
        var darkWakeDuration: TimeInterval = lastEvent.type == .darkWake ? lastEvent.duration : 0

        for event in events.dropLast().reversed() {
            let gap = sessionStart.timeIntervalSince(event.endAt)
            guard abs(gap) <= Self.sleepSessionContinuityTolerance else {
                break
            }

            sessionStart = event.startAt
            switch event.type {
            case .sleep:
                sleepDuration += event.duration
            case .darkWake:
                darkWakeDuration += event.duration
            }
        }

        let title: String = sleepDuration > 0 ? SleepEventType.sleep.displayName : lastEvent.type.displayName
        return SleepSessionSummary(
            startAt: sessionStart,
            endAt: sessionEnd,
            title: title,
            darkWakeDuration: darkWakeDuration
        )
    }

    private func formatSleepDuration(_ value: TimeInterval) -> String {
        if let text = Self.durationFormatter.string(from: value), !text.isEmpty {
            return text
        }

        return Self.shortDurationFormatter.string(from: value) ?? "0초"
    }

    private static let numberFormatter: NumberFormatter = {
        let formatter = NumberFormatter()
        formatter.minimumFractionDigits = 1
        formatter.maximumFractionDigits = 1
        formatter.minimumIntegerDigits = 1
        return formatter
    }()

    private static let wattHourFormatter: NumberFormatter = {
        let formatter = NumberFormatter()
        formatter.minimumFractionDigits = 1
        formatter.maximumFractionDigits = 1
        formatter.minimumIntegerDigits = 1
        return formatter
    }()

    private static let kilowattHourFormatter: NumberFormatter = {
        let formatter = NumberFormatter()
        formatter.minimumFractionDigits = 2
        formatter.maximumFractionDigits = 2
        formatter.minimumIntegerDigits = 1
        return formatter
    }()

    private static let durationFormatter: DateComponentsFormatter = {
        let formatter = DateComponentsFormatter()
        formatter.allowedUnits = [.hour, .minute]
        formatter.unitsStyle = .abbreviated
        formatter.zeroFormattingBehavior = .dropAll
        return formatter
    }()

    private static let shortDurationFormatter: DateComponentsFormatter = {
        let formatter = DateComponentsFormatter()
        formatter.allowedUnits = [.minute, .second]
        formatter.unitsStyle = .abbreviated
        formatter.zeroFormattingBehavior = .dropAll
        return formatter
    }()

    private static let observedDurationFormatter: DateComponentsFormatter = {
        let formatter = DateComponentsFormatter()
        formatter.allowedUnits = [.day, .hour, .minute]
        formatter.unitsStyle = .abbreviated
        formatter.zeroFormattingBehavior = .dropAll
        return formatter
    }()

    private static let dateFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateFormat = "MM/dd HH:mm"
        return formatter
    }()

    private static let retentionPurgeInterval: TimeInterval = 6 * 60 * 60
    private static let sleepSessionContinuityTolerance: TimeInterval = 1

    private(set) var latestPowerReadingStateFlags: UInt8 = 0
    private(set) var latestPowerReadingTimestamp: Date?
    private var lastValidWattsForJump: Double?
}

private struct ActiveSleepSession {
    let startAt: Date
    let type: SleepEventType
    let source: SleepEventSource
}

private struct ActiveObservedPowerInterval {
    let startAt: Date
    let state: ObservedPowerIntervalState
    let source: SleepEventSource
    let observedSessionID: UUID
}

private struct SleepSessionSummary {
    let startAt: Date
    let endAt: Date
    let title: String
    let darkWakeDuration: TimeInterval

    var duration: TimeInterval {
        endAt.timeIntervalSince(startAt)
    }
}

struct RecentSleepDetails {
    let title: String
    let duration: String
    let range: String
    let supplementalTitle: String?
    let supplementalDuration: String?

    init(
        title: String,
        duration: String,
        range: String,
        supplementalTitle: String? = nil,
        supplementalDuration: String? = nil
    ) {
        self.title = title
        self.duration = duration
        self.range = range
        self.supplementalTitle = supplementalTitle
        self.supplementalDuration = supplementalDuration
    }
}
