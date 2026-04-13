import AppKit
import Foundation
import IOKit

final class WorkspaceSleepMonitor: SleepMonitoring {
    private let notificationCenter = NSWorkspace.shared.notificationCenter
    private var connection: IOPMConnection?
    private var callbackContext: SleepMonitorCallbackContext?
    private var scheduledRunLoop: ScheduledRunLoop?
    private var onStateChange: ((SleepStateSnapshot) -> Void)?
    private var sleepObserver: NSObjectProtocol?
    private var wakeObserver: NSObjectProtocol?

    func start(onStateChange: @escaping (SleepStateSnapshot) -> Void) {
        stop()
        self.onStateChange = onStateChange

        if startPowerManagementMonitoring() {
            emit(
                SleepStateSnapshot(
                    state: Self.state(for: IOPMConnectionGetSystemCapabilitiesShim()),
                    observedAt: Date(),
                    source: .powerManagement
                )
            )
            return
        }

        startWorkspaceFallback()
    }

    func stop() {
        onStateChange = nil
        removeWorkspaceFallbackObservers()

        let callbackContext = self.callbackContext
        self.callbackContext = nil

        let scheduledRunLoop = self.scheduledRunLoop
        self.scheduledRunLoop = nil

        callbackContext?.invalidate()
        if let callbackContext {
            RetiredSleepMonitorCallbackContexts.retain(callbackContext)
        }

        if let connection {
            if let scheduledRunLoop {
                _ = IOPMConnectionUnscheduleFromRunLoopShim(
                    connection,
                    scheduledRunLoop.runLoop,
                    scheduledRunLoop.runLoopMode
                )
            }
            _ = IOPMConnectionReleaseShim(connection)
            self.connection = nil
        }
    }

    deinit {
        stop()
    }

    private func startPowerManagementMonitoring() -> Bool {
        var connection: IOPMConnection?
        let creationResult = IOPMConnectionCreateShim("Astra Sleep Monitoring" as CFString, kPMSleepWakeInterest, &connection)
        guard creationResult == kIOReturnSuccess, let connection else {
            return false
        }

        let callbackContext = SleepMonitorCallbackContext(monitor: self)
        let context = Unmanaged.passUnretained(callbackContext).toOpaque()

        let notificationResult = IOPMConnectionSetNotificationShim(connection, context, Self.powerManagementCallback)
        guard notificationResult == kIOReturnSuccess else {
            _ = IOPMConnectionReleaseShim(connection)
            return false
        }

        guard let runLoop = CFRunLoopGetCurrent() else {
            _ = IOPMConnectionReleaseShim(connection)
            return false
        }

        let runLoopMode = CFRunLoopMode.defaultMode.rawValue
        let scheduleResult = IOPMConnectionScheduleWithRunLoopShim(connection, runLoop, runLoopMode)
        guard scheduleResult == kIOReturnSuccess else {
            _ = IOPMConnectionReleaseShim(connection)
            return false
        }

        callbackContext.activate()
        self.connection = connection
        self.callbackContext = callbackContext
        self.scheduledRunLoop = ScheduledRunLoop(
            runLoop: runLoop,
            runLoopMode: runLoopMode
        )
        return true
    }

    private func startWorkspaceFallback() {
        sleepObserver = notificationCenter.addObserver(
            forName: NSWorkspace.willSleepNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            self?.emit(
                SleepStateSnapshot(
                    state: .sleeping,
                    observedAt: Date(),
                    source: .workspaceFallback
                )
            )
        }

        wakeObserver = notificationCenter.addObserver(
            forName: NSWorkspace.didWakeNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            self?.emit(
                SleepStateSnapshot(
                    state: .awake,
                    observedAt: Date(),
                    source: .workspaceFallback
                )
            )
        }
    }

    private func removeWorkspaceFallbackObservers() {
        if let sleepObserver {
            notificationCenter.removeObserver(sleepObserver)
            self.sleepObserver = nil
        }

        if let wakeObserver {
            notificationCenter.removeObserver(wakeObserver)
            self.wakeObserver = nil
        }
    }

    fileprivate func handlePowerManagementEvent(
        connection: IOPMConnection?,
        token: IOPMConnectionMessageToken,
        capabilities: IOPMCapabilityBits
    ) {
        if let connection {
            _ = IOPMConnectionAcknowledgeEventShim(connection, token)
        }

        emit(
            SleepStateSnapshot(
                state: Self.state(for: capabilities),
                observedAt: Date(),
                source: .powerManagement
            )
        )
    }

    private func emit(_ snapshot: SleepStateSnapshot) {
        guard let onStateChange else { return }

        if Thread.isMainThread {
            onStateChange(snapshot)
            return
        }

        DispatchQueue.main.async { [weak self] in
            guard let onStateChange = self?.onStateChange else { return }
            onStateChange(snapshot)
        }
    }

    static func state(for capabilities: UInt32) -> SleepPowerState {
        if (capabilities & kPMCapabilityCPU) == 0 {
            return .sleeping
        }

        if (capabilities & (kPMCapabilityVideo | kPMCapabilityAudio)) != 0 {
            return .awake
        }

        return .darkWake
    }

    private static let powerManagementCallback: IOPMEventHandlerType = { context, connection, token, capabilities in
        guard let context else { return }

        let callbackContext = Unmanaged<SleepMonitorCallbackContext>.fromOpaque(context).takeUnretainedValue()
        callbackContext.handlePowerManagementEvent(
            connection: connection,
            token: token,
            capabilities: capabilities
        )
    }
}

private final class SleepMonitorCallbackContext {
    private let lock = NSLock()
    private(set) var isActive = false
    private weak var monitor: WorkspaceSleepMonitor?

    init(monitor: WorkspaceSleepMonitor) {
        self.monitor = monitor
    }

    func activate() {
        lock.lock()
        isActive = true
        lock.unlock()
    }

    func invalidate() {
        lock.lock()
        isActive = false
        monitor = nil
        lock.unlock()
    }

    func handlePowerManagementEvent(
        connection: IOPMConnection?,
        token: IOPMConnectionMessageToken,
        capabilities: IOPMCapabilityBits
    ) {
        let monitor: WorkspaceSleepMonitor? = lock.withLock {
            guard isActive else { return nil }
            return self.monitor
        }
        monitor?.handlePowerManagementEvent(
            connection: connection,
            token: token,
            capabilities: capabilities
        )
    }
}

private enum RetiredSleepMonitorCallbackContexts {
    private static let lock = NSLock()
    private static var contexts: [SleepMonitorCallbackContext] = []

    static func retain(_ context: SleepMonitorCallbackContext) {
        // IOPM may still deliver already-queued callbacks with the old raw pointer after stop().
        lock.withLock {
            contexts.append(context)
        }
    }
}

private struct ScheduledRunLoop {
    let runLoop: CFRunLoop
    let runLoopMode: CFString
}

private extension NSLock {
    func withLock<T>(_ execute: () -> T) -> T {
        lock()
        defer { unlock() }
        return execute()
    }
}

private typealias IOPMCapabilityBits = UInt32
private typealias IOPMConnection = OpaquePointer
private typealias IOPMConnectionMessageToken = UInt32
private typealias IOPMEventHandlerType = @convention(c) (
    UnsafeMutableRawPointer?,
    IOPMConnection?,
    IOPMConnectionMessageToken,
    IOPMCapabilityBits
) -> Void

private let kPMCapabilityCPU: IOPMCapabilityBits = 0x1
private let kPMCapabilityVideo: IOPMCapabilityBits = 0x2
private let kPMCapabilityAudio: IOPMCapabilityBits = 0x4
private let kPMSleepWakeInterest: IOPMCapabilityBits = 0x1F

@_silgen_name("IOPMConnectionGetSystemCapabilities")
private func IOPMConnectionGetSystemCapabilitiesShim() -> IOPMCapabilityBits

@_silgen_name("IOPMConnectionCreate")
private func IOPMConnectionCreateShim(
    _ name: CFString,
    _ interests: IOPMCapabilityBits,
    _ newConnection: UnsafeMutablePointer<IOPMConnection?>
) -> IOReturn

@_silgen_name("IOPMConnectionSetNotification")
private func IOPMConnectionSetNotificationShim(
    _ connection: IOPMConnection,
    _ context: UnsafeMutableRawPointer?,
    _ handler: IOPMEventHandlerType?
) -> IOReturn

@_silgen_name("IOPMConnectionScheduleWithRunLoop")
private func IOPMConnectionScheduleWithRunLoopShim(
    _ connection: IOPMConnection,
    _ runLoop: CFRunLoop,
    _ runLoopMode: CFString
) -> IOReturn

@_silgen_name("IOPMConnectionUnscheduleFromRunLoop")
private func IOPMConnectionUnscheduleFromRunLoopShim(
    _ connection: IOPMConnection,
    _ runLoop: CFRunLoop,
    _ runLoopMode: CFString
) -> IOReturn

@_silgen_name("IOPMConnectionRelease")
private func IOPMConnectionReleaseShim(_ connection: IOPMConnection) -> IOReturn

@_silgen_name("IOPMConnectionAcknowledgeEvent")
private func IOPMConnectionAcknowledgeEventShim(
    _ connection: IOPMConnection,
    _ token: IOPMConnectionMessageToken
) -> IOReturn
