import AppKit
import Carbon
import Carbon.HIToolbox

final class TextInjector {

    private let cjkInputSourceIDs: [String] = [
        "com.apple.inputmethod.SCIM",
        "com.apple.inputmethod.TCIM",
        "com.apple.inputmethod.Japanese",
        "com.apple.inputmethod.Korean",
        "com.sogou.inputmethod",
        "com.baidu.inputmethod",
        "com.tencent.inputmethod",
        "im.rime.inputmethod.Squirrel",
    ]

    func inject(text: String) {
        let pasteboard = NSPasteboard.general

        // 1. Save original pasteboard content
        let savedItems = savePasteboardContent(pasteboard)

        // 2. Set text to pasteboard
        pasteboard.clearContents()
        pasteboard.setString(text, forType: .string)

        // 3. Check and switch input source if CJK
        let originalSource = TISCopyCurrentKeyboardInputSource().takeRetainedValue()
        var didSwitchSource = false

        if isCJKInputSource(originalSource) {
            if let asciiSource = findASCIIInputSource() {
                TISSelectInputSource(asciiSource)
                didSwitchSource = true
                usleep(50_000) // 50ms for input source switch
            }
        }

        // 4. Simulate Cmd+V
        simulatePaste()

        // 5. Restore original input source after 100ms
        if didSwitchSource {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) {
                TISSelectInputSource(originalSource)
            }
        }

        // 6. Restore original pasteboard content after 300ms
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) {
            self.restorePasteboardContent(pasteboard, items: savedItems)
        }
    }

    // MARK: - Pasteboard save/restore

    private struct SavedPasteboardItem {
        let types: [NSPasteboard.PasteboardType]
        let data: [(NSPasteboard.PasteboardType, Data)]
    }

    private func savePasteboardContent(_ pasteboard: NSPasteboard) -> [SavedPasteboardItem] {
        guard let items = pasteboard.pasteboardItems else { return [] }
        var savedItems: [SavedPasteboardItem] = []
        for item in items {
            let types = item.types
            var dataArray: [(NSPasteboard.PasteboardType, Data)] = []
            for type in types {
                if let data = item.data(forType: type) {
                    dataArray.append((type, data))
                }
            }
            savedItems.append(SavedPasteboardItem(types: types, data: dataArray))
        }
        return savedItems
    }

    private func restorePasteboardContent(_ pasteboard: NSPasteboard, items: [SavedPasteboardItem]) {
        guard !items.isEmpty else { return }
        pasteboard.clearContents()
        var pbItems: [NSPasteboardItem] = []
        for saved in items {
            let item = NSPasteboardItem()
            for (type, data) in saved.data {
                item.setData(data, forType: type)
            }
            pbItems.append(item)
        }
        pasteboard.writeObjects(pbItems)
    }

    // MARK: - Input source handling

    private func isCJKInputSource(_ source: TISInputSource) -> Bool {
        guard let idPtr = TISGetInputSourceProperty(source, kTISPropertyInputSourceID) else {
            return false
        }
        let sourceID = Unmanaged<CFString>.fromOpaque(idPtr).takeUnretainedValue() as String
        return cjkInputSourceIDs.contains(where: { sourceID.hasPrefix($0) })
    }

    private func findASCIIInputSource() -> TISInputSource? {
        let targetIDs = ["com.apple.keylayout.ABC", "com.apple.keylayout.US"]

        let properties = [
            kTISPropertyInputSourceCategory: kTISCategoryKeyboardInputSource
        ] as CFDictionary

        guard let sourceList = TISCreateInputSourceList(properties, false)?.takeRetainedValue() as? [TISInputSource] else {
            return nil
        }

        for source in sourceList {
            guard let idPtr = TISGetInputSourceProperty(source, kTISPropertyInputSourceID) else {
                continue
            }
            let sourceID = Unmanaged<CFString>.fromOpaque(idPtr).takeUnretainedValue() as String
            if targetIDs.contains(sourceID) {
                return source
            }
        }
        return nil
    }

    // MARK: - Simulate Cmd+V

    private func simulatePaste() {
        let source = CGEventSource(stateID: .hidSystemState)

        // Key code 0x09 = V
        let keyDown = CGEvent(keyboardEventSource: source, virtualKey: 0x09, keyDown: true)
        keyDown?.flags = .maskCommand
        keyDown?.post(tap: .cghidEventTap)

        let keyUp = CGEvent(keyboardEventSource: source, virtualKey: 0x09, keyDown: false)
        keyUp?.flags = .maskCommand
        keyUp?.post(tap: .cghidEventTap)
    }
}
