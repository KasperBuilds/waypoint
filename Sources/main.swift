import AppKit
import Carbon
import Quartz
import SwiftUI

enum LauncherUtility: String {
    case camera, calendar

    var title: String { self == .camera ? "Mini Camera" : "Mini Calendar" }
    var icon: String { self == .camera ? "video" : "calendar" }
}

final class LauncherPanel: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { true }
}

final class Launcher: NSObject, NSApplicationDelegate, ObservableObject, QLPreviewPanelDataSource {
    let panel = LauncherPanel(contentRect: NSRect(x: 0, y: 0, width: 610, height: 360),
                              styleMask: [.borderless, .fullSizeContentView], backing: .buffered, defer: false)
    @Published var focusRequest = UUID()
    @Published private(set) var panelVisible = false
    @Published var clockSettingsRequest = UUID()
    @Published private(set) var utilityRequest: LauncherUtility?
    @Published var clipboard: [String] = []
    private var clipboardTimer: Timer?
    private var clipboardChange = NSPasteboard.general.changeCount
    private var statusItem: NSStatusItem?
    private var commandHotkey: EventHotKeyRef?
    private var optionHotkey: EventHotKeyRef?
    private var hotkeyTimer: Timer?
    private weak var showMenuItem: NSMenuItem?
    private var handler: EventHandlerRef?
    private var previewURL: URL?

    func applicationDidFinishLaunching(_ notification: Notification) {
        panel.level = .floating
        panel.collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary]
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.isReleasedWhenClosed = false
        panel.contentView = NSHostingView(rootView: LauncherView(launcher: self))
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        item.button?.image = NSImage(systemSymbolName: "location.magnifyingglass", accessibilityDescription: "Waypoint")
            ?? NSImage(systemSymbolName: "magnifyingglass", accessibilityDescription: "Waypoint")
        let menu = NSMenu()
        let show = menu.addItem(withTitle: "Show Waypoint", action: #selector(toggle), keyEquivalent: "")
        show.target = self
        showMenuItem = show
        let clock = menu.addItem(withTitle: "Time Zone Settings…", action: #selector(openClockSettings), keyEquivalent: "")
        clock.target = self
        let calendar = menu.addItem(withTitle: LauncherUtility.calendar.title, action: #selector(openMiniCalendar), keyEquivalent: "")
        calendar.target = self
        let camera = menu.addItem(withTitle: LauncherUtility.camera.title, action: #selector(openMiniCamera), keyEquivalent: "")
        camera.target = self
        menu.addItem(.separator())
        menu.addItem(withTitle: "Quit Waypoint", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        item.menu = menu
        statusItem = item

        var spec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        let result = InstallEventHandler(GetApplicationEventTarget(), { _, _, context in
            guard let context else { return OSStatus(eventNotHandledErr) }
            Unmanaged<Launcher>.fromOpaque(context).takeUnretainedValue().toggle()
            return noErr
        }, 1, &spec, Unmanaged.passUnretained(self).toOpaque(), &handler)
        if result == noErr {
            registerAvailableHotkeys()
            hotkeyTimer = Timer.scheduledTimer(withTimeInterval: 3, repeats: true) { [weak self] _ in
                self?.registerAvailableHotkeys()
            }
        }

        clipboardTimer = Timer.scheduledTimer(withTimeInterval: 0.6, repeats: true) { [weak self] _ in
            self?.pollClipboard()
        }
        showPanel()
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        showPanel()
        return false
    }

    func applicationWillTerminate(_ notification: Notification) {
        clipboardTimer?.invalidate()
        hotkeyTimer?.invalidate()
        if let commandHotkey { UnregisterEventHotKey(commandHotkey) }
        if let optionHotkey { UnregisterEventHotKey(optionHotkey) }
        if let handler { RemoveEventHandler(handler) }
    }

    private func registerAvailableHotkeys() {
        if commandHotkey == nil { commandHotkey = registerSpace(modifier: UInt32(cmdKey), id: 1) }
        if optionHotkey == nil { optionHotkey = registerSpace(modifier: UInt32(optionKey), id: 2) }
        if commandHotkey != nil {
            showMenuItem?.title = "Show Waypoint (⌘ Space)"
        } else if optionHotkey != nil {
            showMenuItem?.title = "Show Waypoint (⌥ Space)"
        }
    }

    private func registerSpace(modifier: UInt32, id: UInt32) -> EventHotKeyRef? {
        var reference: EventHotKeyRef?
        let status = RegisterEventHotKey(UInt32(kVK_Space), modifier, EventHotKeyID(signature: 0x57415950, id: id),
                                         GetApplicationEventTarget(), OptionBits(kEventHotKeyExclusive), &reference)
        return status == noErr ? reference : nil
    }

    @objc private func openMiniCalendar() {
        showPanel()
        utilityRequest = .calendar
    }

    @objc private func openMiniCamera() {
        showPanel()
        utilityRequest = .camera
    }

    @objc private func openClockSettings() {
        showPanel()
        DispatchQueue.main.async { self.clockSettingsRequest = UUID() }
    }

    @objc func toggle() {
        if panel.isKeyWindow { hide() } else { showPanel() }
    }

    func showPanel() {
        if let screen = NSScreen.screens.first(where: { $0.frame.contains(NSEvent.mouseLocation) }) ?? NSScreen.main {
            let frame = screen.visibleFrame
            panel.setFrameOrigin(NSPoint(x: frame.midX - panel.frame.width / 2, y: frame.midY - panel.frame.height * 0.32))
        }
        NSApp.activate(ignoringOtherApps: true)
        panel.makeKeyAndOrderFront(nil)
        panelVisible = true
        focusRequest = UUID()
        Task { await FilenameIndex.shared.refresh() }
    }

    func hide() {
        if QLPreviewPanel.sharedPreviewPanelExists(), let preview = QLPreviewPanel.shared(), preview.dataSource === self {
            preview.orderOut(nil)
        }
        panel.orderOut(nil)
        panelVisible = false
    }

    func copy(_ string: String) {
        let board = NSPasteboard.general
        board.clearContents()
        board.setString(string, forType: .string)
        clipboardChange = board.changeCount
    }

    func pollClipboard() {
        let board = NSPasteboard.general
        guard board.changeCount != clipboardChange else { return }
        clipboardChange = board.changeCount
        guard UserDefaults.standard.bool(forKey: "captureClipboard") else { return }
        let excluded = ["org.nspasteboard.ConcealedType", "org.nspasteboard.TransientType", "org.nspasteboard.AutoGeneratedType"]
        guard !(board.types ?? []).contains(where: { excluded.contains($0.rawValue) }) else { return }
        guard let value = board.string(forType: .string), !value.isEmpty, value.utf8.count <= 100_000 else { return }
        var values = clipboard.filter { $0 != value }
        values.insert(value, at: 0)
        clipboard = Array(values.prefix(80))
    }

    func preview(_ url: URL) {
        previewURL = url
        guard let preview = QLPreviewPanel.shared() else { return }
        preview.dataSource = self
        preview.reloadData()
        preview.makeKeyAndOrderFront(nil)
    }

    func numberOfPreviewItems(in panel: QLPreviewPanel!) -> Int { previewURL == nil ? 0 : 1 }

    func previewPanel(_ panel: QLPreviewPanel!, previewItemAt index: Int) -> (any QLPreviewItem)! {
        guard let previewURL else { return nil }
        return previewURL as NSURL
    }
}

let app = NSApplication.shared
let launcher = Launcher()
app.delegate = launcher
app.setActivationPolicy(.accessory)
app.run()
