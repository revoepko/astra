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
            return AppLocalization.localized("energyMetric.today")
        case .weekUsage:
            return AppLocalization.localized("energyMetric.week")
        case .monthUsage:
            return AppLocalization.localized("energyMetric.month")
        }
    }
}

enum CurrentPowerQualityStatus {
    case normal
    case warning
    case unavailable

    var title: String {
        switch self {
        case .normal:
            return AppLocalization.localized("currentPower.status.normal")
        case .warning:
            return AppLocalization.localized("currentPower.status.warning")
        case .unavailable:
            return AppLocalization.localized("currentPower.status.unavailable")
        }
    }
}

@MainActor
final class AppModel: ObservableObject {
    @Published var currentPowerWatts: Double?
    @Published private(set) var currentPowerQualityStatus: CurrentPowerQualityStatus = .normal
    @Published private(set) var currentReadFailureCount = 0
    @Published var energyUsage: PowerEnergyUsage = .empty
    @Published var recentSleepSummary = AppLocalization.localized("sleep.none")
    @Published private(set) var recentSleepDetails: RecentSleepDetails?
    @Published private(set) var observedPowerUsage = ObservedPowerUsageWindows.empty
    @Published private(set) var observedPowerUsageNote = AppLocalization.localized("observed.note.empty")
    @Published var selectedEnergyUsageMetric: EnergyUsageMetric = .todayUsage
    @Published var thresholdState: ThresholdPolicyState = .insufficientData
    @Published var thresholdAction: ThresholdPolicyAction = .none
    @Published private(set) var thermalState: ThermalState = .unknown
    @Published private(set) var recentThermalChanges: [ThermalStateChange] = []

    private let powerReader: PowerReading
    private let sampleStore: SampleStore
    private let sleepEventStore: SleepEventStore
    private let observedPowerIntervalStore: ObservedPowerIntervalStore
    private let statsService: PowerStatsService
    private let sleepMonitor: SleepMonitoring
    private let thermalMonitor: ThermalMonitoring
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
    private var hasReceivedInitialThermalSnapshot = false
    nonisolated private static let logger = Logger(subsystem: "com.epko.astra", category: "AppModel")

    init(
        powerReader: PowerReading,
        sampleStore: SampleStore,
        sleepEventStore: SleepEventStore,
        observedPowerIntervalStore: ObservedPowerIntervalStore = DiscardingObservedPowerIntervalStore(),
        statsService: PowerStatsService,
        sleepMonitor: SleepMonitoring,
        thermalMonitor: ThermalMonitoring = DisabledThermalMonitor(),
        thresholdSettings: ThresholdMonitoringSettings = .default,
        updateChecker: UpdateChecking? = nil
    ) {
        self.powerReader = powerReader
        self.sampleStore = sampleStore
        self.sleepEventStore = sleepEventStore
        self.observedPowerIntervalStore = observedPowerIntervalStore
        self.statsService = statsService
        self.sleepMonitor = sleepMonitor
        self.thermalMonitor = thermalMonitor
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
        startThermalMonitoring()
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
        thermalMonitor.stop()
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
            thermalMonitor: ProcessThermalMonitor(),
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
            return AppLocalization.localized("energy.status.available")
        }

        return AppLocalization.localized("energy.status.empty")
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
            return AppLocalization.localized("threshold.title.disabled")
        }

        switch thresholdState {
        case .insufficientData:
            return AppLocalization.localized("threshold.title.insufficientData")
        case .normal:
            return thresholdAction == .recovered
                ? AppLocalization.localized("threshold.title.recovered")
                : AppLocalization.localized("threshold.title.normal")
        case .approaching:
            return AppLocalization.localized("threshold.title.approaching")
        case .exceeded:
            return AppLocalization.localized("threshold.title.exceeded")
        }
    }

    var currentPowerQualityStatusTitle: String {
        currentPowerQualityStatus.title
    }

    var thermalStateTitle: String {
        AppLocalization.localized(thermalState.titleKey)
    }

    var thermalStateDetail: String {
        AppLocalization.localized("thermal.detail.scope")
    }

    func thermalChangeSummary(_ change: ThermalStateChange) -> String {
        let transition = "\(AppLocalization.localized(change.from.titleKey)) → \(AppLocalization.localized(change.to.titleKey))"
        guard change.to == .nominal,
              change.from != .unknown,
              change.from != .nominal else {
            return transition
        }
        let recovered = AppLocalization.localized("thermal.change.recovered")
        return "\(transition) · \(recovered)"
    }

    func thermalChangeObservationDetail(_ change: ThermalStateChange) -> String? {
        guard change.reason == .wake else { return nil }
        return AppLocalization.localized("thermal.change.wake")
    }

    var currentPowerQualityAccessory: String {
        switch currentPowerQualityStatus {
        case .normal:
            return AppLocalization.localized("currentPower.estimate")
        case .warning:
            if (latestPowerReadingStateFlags & PowerSample.QualityFlags.invalidValue) != 0 {
                return AppLocalization.localized("currentPower.accessory.invalidValue")
            }

            if (latestPowerReadingStateFlags & PowerSample.QualityFlags.suspectJump) != 0 {
                return AppLocalization.localized("currentPower.accessory.suspectJump")
            }

            return AppLocalization.localized("currentPower.status.warning")
        case .unavailable:
            if currentReadFailureCount > 0 {
                return AppLocalization.localized("currentPower.accessory.readFailures", currentReadFailureCount)
            }
            return AppLocalization.localized("currentPower.status.unavailable")
        }
    }

    var thresholdStatusDetail: String {
        guard let configuration = thresholdSettings.manualConfiguration else {
            return AppLocalization.localized("threshold.detail.disabled")
        }

        switch thresholdState {
        case .insufficientData:
            return AppLocalization.localized("threshold.detail.insufficientData")
        case .normal:
            if thresholdAction == .recovered {
                return AppLocalization.localized("threshold.detail.recovered")
            }
            return AppLocalization.localized(
                "threshold.detail.normal",
                formatWatts(configuration.warningThreshold),
                formatWatts(configuration.exceededThreshold)
            )
        case .approaching:
            return AppLocalization.localized(
                "threshold.detail.approaching",
                formatWatts(configuration.warningThreshold)
            )
        case .exceeded:
            return AppLocalization.localized(
                "threshold.detail.exceeded",
                formatWatts(configuration.exceededThreshold)
            )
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
        thermalMonitor.refresh()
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

    private func startThermalMonitoring() {
        thermalMonitor.start { [weak self] snapshot in
            self?.handleThermalStateChangeFromMonitor(snapshot)
        }
    }

    private func handleThermalStateChangeFromMonitor(_ snapshot: ThermalStateSnapshot) {
        if Thread.isMainThread {
            MainActor.assumeIsolated {
                handleThermalStateChange(snapshot)
            }
            return
        }

        DispatchQueue.main.async { [weak self] in
            MainActor.assumeIsolated {
                self?.handleThermalStateChange(snapshot)
            }
        }
    }

    private func handleThermalStateChange(_ snapshot: ThermalStateSnapshot) {
        guard !didShutdown else { return }

        if !hasReceivedInitialThermalSnapshot {
            hasReceivedInitialThermalSnapshot = true
            thermalState = snapshot.state
            return
        }

        guard snapshot.state != thermalState else { return }

        recentThermalChanges.insert(
            ThermalStateChange(
                from: thermalState,
                to: snapshot.state,
                observedAt: snapshot.observedAt,
                reason: snapshot.reason
            ),
            at: 0
        )
        if recentThermalChanges.count > 3 {
            recentThermalChanges.removeLast(recentThermalChanges.count - 3)
        }
        thermalState = snapshot.state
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
        thermalMonitor.stop()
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
            observedPowerUsageNote = AppLocalization.localized("observed.note.available")
        } else {
            observedPowerUsageNote = AppLocalization.localized("observed.note.empty")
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
            recentSleepSummary = AppLocalization.localized("sleep.current", activeSleepSession.type.displayName, start)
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
            recentSleepSummary = AppLocalization.localized("sleep.none")
            recentSleepDetails = nil
            return
        }

        let durationString = formatSleepDuration(recentSession.duration)
        let start = Self.dateFormatter.string(from: recentSession.startAt)
        let end = Self.dateFormatter.string(from: recentSession.endAt)
        let range = "\(start) - \(end)"

        if recentSession.darkWakeDuration > 0 {
            let darkWakeDuration = formatSleepDuration(recentSession.darkWakeDuration)
            recentSleepSummary = "\(recentSession.title) \(durationString) (\(range))\n\(AppLocalization.localized("sleep.darkWake")) \(AppLocalization.localized("sleep.durationIncluded", darkWakeDuration))"
            recentSleepDetails = RecentSleepDetails(
                title: recentSession.title,
                duration: durationString,
                range: range,
                supplementalTitle: AppLocalization.localized("sleep.darkWake"),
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
        guard let value else { return AppLocalization.localized("observed.waiting") }
        return AppLocalization.duration(value, allowedUnits: [.day, .hour, .minute], zeroUnit: .minute)
    }

    private func formatNumber(_ value: Double?) -> String {
        guard let value else { return "--.-" }
        return Self.numberFormatter().string(from: NSNumber(value: value)) ?? "--.-"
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
            return AppLocalization.localized("sample.waiting")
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
            let text = Self.kilowattHourFormatter().string(from: NSNumber(value: kilowattHours)) ?? "--.-"
            return (text, "kWh")
        }

        let text = Self.wattHourFormatter().string(from: NSNumber(value: value)) ?? "--.-"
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
        if value >= 60 {
            return AppLocalization.duration(value, allowedUnits: [.hour, .minute], zeroUnit: .minute)
        }

        return AppLocalization.duration(value, allowedUnits: [.minute, .second], zeroUnit: .second)
    }

    private static func numberFormatter() -> NumberFormatter {
        let formatter = NumberFormatter()
        formatter.locale = AppLocalization.language.locale
        formatter.minimumFractionDigits = 1
        formatter.maximumFractionDigits = 1
        formatter.minimumIntegerDigits = 1
        return formatter
    }

    private static func wattHourFormatter() -> NumberFormatter {
        let formatter = NumberFormatter()
        formatter.locale = AppLocalization.language.locale
        formatter.minimumFractionDigits = 1
        formatter.maximumFractionDigits = 1
        formatter.minimumIntegerDigits = 1
        return formatter
    }

    private static func kilowattHourFormatter() -> NumberFormatter {
        let formatter = NumberFormatter()
        formatter.locale = AppLocalization.language.locale
        formatter.minimumFractionDigits = 2
        formatter.maximumFractionDigits = 2
        formatter.minimumIntegerDigits = 1
        return formatter
    }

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
