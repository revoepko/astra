import AppKit
import Foundation

protocol ThermalMonitoring: AnyObject {
    func start(onStateChange: @escaping (ThermalStateSnapshot) -> Void)
    func stop()
    func refresh()
}

final class ProcessThermalMonitor: ThermalMonitoring {
    private let stateProvider: () -> ThermalState
    private let notificationCenter: NotificationCenter
    private let workspaceNotificationCenter: NotificationCenter
    private let notificationQueue: OperationQueue?
    private let lock = NSLock()

    private var thermalObserver: NSObjectProtocol?
    private var wakeObserver: NSObjectProtocol?
    private var onStateChange: ((ThermalStateSnapshot) -> Void)?
    private var isActive = false
    private var generation = 0

    init(
        stateProvider: @escaping () -> ThermalState = {
            ThermalState(systemThermalState: ProcessInfo.processInfo.thermalState)
        },
        notificationCenter: NotificationCenter = .default,
        workspaceNotificationCenter: NotificationCenter = NSWorkspace.shared.notificationCenter,
        notificationQueue: OperationQueue? = .main
    ) {
        self.stateProvider = stateProvider
        self.notificationCenter = notificationCenter
        self.workspaceNotificationCenter = workspaceNotificationCenter
        self.notificationQueue = notificationQueue
    }

    func start(onStateChange: @escaping (ThermalStateSnapshot) -> Void) {
        stop()

        // Apple requires the current value to be read before subscribing in order
        // to receive subsequent thermal-state notifications. This read is not a
        // user-visible snapshot and must not create a transition history entry.
        _ = stateProvider()

        let newGeneration: Int = lock.withLock {
            generation &+= 1
            isActive = true
            self.onStateChange = onStateChange
            return generation
        }

        thermalObserver = notificationCenter.addObserver(
            forName: ProcessInfo.thermalStateDidChangeNotification,
            object: nil,
            queue: notificationQueue
        ) { [weak self] _ in
            self?.observe(reason: .thermalStateDidChange, generation: newGeneration)
        }

        wakeObserver = workspaceNotificationCenter.addObserver(
            forName: NSWorkspace.didWakeNotification,
            object: nil,
            queue: notificationQueue
        ) { [weak self] _ in
            self?.observe(reason: .wake, generation: newGeneration)
        }

        // Read once more after observers are installed. This is the sole initial
        // snapshot even if the state changed while observers were registered.
        observe(reason: .initial, generation: newGeneration)
    }

    func stop() {
        let observers: (NSObjectProtocol?, NSObjectProtocol?) = lock.withLock {
            generation &+= 1
            isActive = false
            onStateChange = nil
            let result = (thermalObserver, wakeObserver)
            thermalObserver = nil
            wakeObserver = nil
            return result
        }

        if let thermalObserver = observers.0 {
            notificationCenter.removeObserver(thermalObserver)
        }
        if let wakeObserver = observers.1 {
            workspaceNotificationCenter.removeObserver(wakeObserver)
        }
    }

    func refresh() {
        let activeGeneration = lock.withLock { isActive ? generation : nil }
        guard let activeGeneration else { return }
        observe(reason: .manualRefresh, generation: activeGeneration)
    }

    deinit {
        stop()
    }

    private func observe(reason: ThermalObservationReason, generation: Int) {
        let snapshot = ThermalStateSnapshot(
            state: stateProvider(),
            observedAt: Date(),
            reason: reason
        )

        let callback: ((ThermalStateSnapshot) -> Void)? = lock.withLock {
            guard isActive, self.generation == generation else { return nil }
            return onStateChange
        }
        callback?(snapshot)
    }
}

final class DisabledThermalMonitor: ThermalMonitoring {
    func start(onStateChange: @escaping (ThermalStateSnapshot) -> Void) {}
    func stop() {}
    func refresh() {}
}

private extension NSLock {
    func withLock<T>(_ body: () -> T) -> T {
        lock()
        defer { unlock() }
        return body()
    }
}
