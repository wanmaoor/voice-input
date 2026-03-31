import AppKit
import CoreGraphics
import ApplicationServices

final class FnKeyMonitor {

    var onFnDown: (() -> Void)?
    var onFnUp: (() -> Void)?

    private var eventTap: CFMachPort?
    private var runLoopSource: CFRunLoopSource?
    private var fnIsDown = false

    func start() {
        let selfPtr = Unmanaged.passUnretained(self).toOpaque()

        let callback: CGEventTapCallBack = { proxy, type, event, userInfo in
            guard let userInfo = userInfo else { return Unmanaged.passRetained(event) }
            let monitor = Unmanaged<FnKeyMonitor>.fromOpaque(userInfo).takeUnretainedValue()

            if type == .tapDisabledByTimeout {
                if let tap = monitor.eventTap {
                    CGEvent.tapEnable(tap: tap, enable: true)
                }
                return Unmanaged.passRetained(event)
            }

            guard type == .flagsChanged else {
                return Unmanaged.passRetained(event)
            }

            let flags = event.flags
            let fnDown = flags.contains(.maskSecondaryFn)

            if fnDown && !monitor.fnIsDown {
                monitor.fnIsDown = true
                debugLog("Fn DOWN detected")
                DispatchQueue.main.async { monitor.onFnDown?() }
                return nil // suppress — prevent emoji picker
            } else if !fnDown && monitor.fnIsDown {
                monitor.fnIsDown = false
                debugLog("Fn UP detected")
                DispatchQueue.main.async { monitor.onFnUp?() }
                return nil // suppress release too
            }

            return Unmanaged.passRetained(event)
        }

        let eventsOfInterest: CGEventMask = (1 << CGEventType.flagsChanged.rawValue)

        guard let tap = CGEvent.tapCreate(
            tap: .cgSessionEventTap,
            place: .headInsertEventTap,
            options: .defaultTap,
            eventsOfInterest: eventsOfInterest,
            callback: callback,
            userInfo: selfPtr
        ) else {
            requestAccessibility()
            return
        }

        eventTap = tap
        debugLog("Event tap created successfully")

        let source = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, tap, 0)
        runLoopSource = source
        CFRunLoopAddSource(CFRunLoopGetCurrent(), source, .commonModes)
        CGEvent.tapEnable(tap: tap, enable: true)
    }

    func stop() {
        if let tap = eventTap {
            CGEvent.tapEnable(tap: tap, enable: false)
        }
        if let source = runLoopSource {
            CFRunLoopRemoveSource(CFRunLoopGetCurrent(), source, .commonModes)
        }
        eventTap = nil
        runLoopSource = nil
        fnIsDown = false
    }

    private func requestAccessibility() {
        let options = [kAXTrustedCheckOptionPrompt.takeUnretainedValue(): true] as CFDictionary
        let trusted = AXIsProcessTrustedWithOptions(options)
        debugLog("Accessibility check: trusted=\(trusted), requesting permission")
    }
}
