#if canImport(RealityKit)
@preconcurrency import Darwin
import Foundation
#if os(iOS)
import os
#endif

/// How often and how fast the viewer draws, and what the app takes in memory.
@available(iOS 18, macOS 15, *)
@MainActor final class Meter {
    var isOn = false { didSet { starts = []; clock.times = nil } }
    private var starts: [Double] = []
    private let clock = Clock()

    /// Told from whichever thread the graphics chip reports on.
    private final class Clock: @unchecked Sendable {
        private let lock = NSLock()
        private var kept: (Double, Double)?
        var times: (Double, Double)? {
            get { lock.withLock { kept } }
            set { lock.withLock { kept = newValue } }
        }
    }

    /// Draws a frame with `draw`, which calls back once it's done.
    func frame(_ draw: ((@Sendable () -> Void)?) throws -> Void) rethrows {
        guard isOn else { return try draw(nil) }
        let start = ProcessInfo.processInfo.systemUptime, main = Once()
        starts.append(start)
        starts.removeAll { $0 < start - 1 }
        try draw { [clock] in
            let end = ProcessInfo.processInfo.systemUptime, handed = main.value ?? start
            clock.times = ((handed - start) * 1000, (end - handed) * 1000)
        }
        main.value = ProcessInfo.processInfo.systemUptime
    }

    private final class Once: @unchecked Sendable {
        private let lock = NSLock()
        private var kept: Double?
        var value: Double? {
            get { lock.withLock { kept } }
            set { lock.withLock { kept = newValue } }
        }
    }

    /// Frames in the last second, or nil when nothing has moved for a moment.
    var rate: Double? {
        guard let first = starts.first, let last = starts.last, starts.count > 2, last > first, ProcessInfo.processInfo.systemUptime - last < 0.3 else { return nil }
        return Double(starts.count - 1) / (last - first)
    }

    /// Milliseconds of the last frame: on the main thread, and from there until it was drawn.
    var times: (main: Double, drawing: Double)? { clock.times.map { ($0.0, $0.1) } }

    /// What iOS counts as the app's, and how much more it can have before iOS closes it. A Mac sets no such limit.
    static func memory() -> (used: Int, left: Int) {
        var info = task_vm_info_data_t(), count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<integer_t>.size)
        let result = withUnsafeMutablePointer(to: &info) { $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count) } }
        #if os(iOS)
        let left = os_proc_available_memory()
        #else
        let left = 0
        #endif
        return (result == KERN_SUCCESS ? Int(info.phys_footprint) : 0, left)
    }
}
#endif
