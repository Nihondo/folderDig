// MARK: - MainRunLoop.swift

import Foundation

enum MainRunLoop {
    /// Runs `block` on the main thread from any thread, also while a menu is tracking. Unlike the main
    /// queue, this works even if the menu was opened from a main-queue block.
    static func perform(_ block: @escaping @MainActor @Sendable () -> Void) {
        RunLoop.main.perform(inModes: [.common]) {
            MainActor.assumeIsolated(block)
        }
        CFRunLoopWakeUp(CFRunLoopGetMain())
    }
}
