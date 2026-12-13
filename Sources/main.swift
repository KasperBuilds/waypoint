import AppKit
import Carbon
import Quartz
import SwiftUI

enum LauncherUtility {
    case camera, calendar

    var title: String { self == .camera ? "Mini Camera" : "Mini Calendar" }
    var icon: String { self == .camera ? "video" : "calendar" }
    var keyword: String { self == .camera ? "cam" : "month" }

    static func matching(_ text: String) -> Self? {
        switch text.lowercased() {
        case Self.camera.keyword, "camera": .camera
        case Self.calendar.keyword, "mcal": .calendar
        default: nil
        }
    }
}

final class LauncherPanel: NSPanel {
    static let searchSize = CGSize(width: 650, height: 72)

    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { true }
}

final class Launcher: NSObject, NSApplicationDelegate, ObservableObject, QLPreviewPanelDataSource {
    let panel = LauncherPanel(contentRect: NSRect(origin: .zero, size: LauncherPanel.searchSize),
                              styleMask: [.borderless, .fullSizeContentView], backing: .buffered, defer: false)
    @MainActor private lazy var spotifyPlayback = SpotifyPlayback()
    @Published var focusRequest = UUID()
    @Published var fileDropTargeted = false
    @Published private(set) var droppedURLs: [URL] = []
    @Published private(set) var panelVisible = false
    @Published var clockSettingsRequest = UUID()
    @Published private(set) var utilityRequest: LauncherUtility?
    @Published var clipboard: [String] = []
    private var clipboardTimer: Timer?
    private var clipboardChange = NSPasteboard.general.changeCount
    private var statusItem: NSStatusItem?
    private var commandHotkey: EventHotKeyRef?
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
        let host = FileDropHostingView(rootView: LauncherView(launcher: self, spotifyPlayback: spotifyPlayback))
        host.registerForDraggedTypes([.fileURL])
        host.dropTargetChanged = { [weak self] in self?.fileDropTargeted = $0 }
        host.filesReceived = { [weak self] in self?.droppedURLs = $0 }
        host.sizingOptions = []
        host.frame = NSRect(origin: .zero, size: panel.frame.size)
        host.autoresizingMask = [.width, .height]
        panel.contentView = host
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
            if commandHotkey == nil {
                hotkeyTimer = Timer.scheduledTimer(withTimeInterval: 3, repeats: true) { [weak self] _ in
                    self?.registerAvailableHotkeys()
                }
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
        if let handler { RemoveEventHandler(handler) }
    }

    private func registerAvailableHotkeys() {
        if commandHotkey == nil { commandHotkey = registerSpace(modifier: UInt32(cmdKey), id: 1) }
        if commandHotkey != nil {
            showMenuItem?.title = "Show Waypoint (⌘ Space)"
            hotkeyTimer?.invalidate()
            hotkeyTimer = nil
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
            let top = min(frame.maxY - 30, frame.midY + 245)
            panel.setFrameOrigin(NSPoint(x: frame.midX - panel.frame.width / 2, y: top - panel.frame.height))
        }
        NSApp.activate(ignoringOtherApps: true)
        panel.makeKeyAndOrderFront(nil)
        panelVisible = true
        focusRequest = UUID()
        Task { await FilenameIndex.shared.refresh() }
    }

    func resizePanel(to size: CGSize) {
        let frame = panel.frame
        let width = ceil(size.width)
        let height = ceil(size.height)
        guard width > 0, height > 0, frame.width != width || frame.height != height else { return }
        panel.setFrame(NSRect(x: frame.midX - width / 2, y: frame.maxY - height, width: width, height: height),
                       display: true)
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
