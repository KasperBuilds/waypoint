import AppKit
import SwiftUI

enum FileDragging {
    static func urls(from pasteboard: NSPasteboard) -> [URL] {
        let objects = pasteboard.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) ?? []
        return objects.compactMap { ($0 as? NSURL).map { $0 as URL } }.filter(\.isFileURL)
    }
}

final class FileDropHostingView: NSHostingView<LauncherView> {
    var dropTargetChanged: ((Bool) -> Void)?
    var filesReceived: (([URL]) -> Void)?

    override func draggingEntered(_ sender: any NSDraggingInfo) -> NSDragOperation {
        let acceptsFiles = !(sender.draggingSource is FileDraggingView)
            && sender.draggingSourceOperationMask.contains(.copy)
            && sender.draggingPasteboard.availableType(from: [.fileURL]) != nil
        dropTargetChanged?(acceptsFiles)
        return acceptsFiles ? .copy : []
    }

    override func draggingExited(_ sender: (any NSDraggingInfo)?) {
        dropTargetChanged?(false)
    }

    override func draggingEnded(_ sender: any NSDraggingInfo) {
        dropTargetChanged?(false)
    }

    override func performDragOperation(_ sender: any NSDraggingInfo) -> Bool {
        dropTargetChanged?(false)
        let urls = FileDragging.urls(from: sender.draggingPasteboard)
        guard !urls.isEmpty, let filesReceived else { return false }
        filesReceived(urls)
        return true
    }
}

struct FileDragSurface: NSViewRepresentable {
    let url: URL
    let click: () -> Void

    func makeNSView(context: Context) -> FileDraggingView {
        let view = FileDraggingView()
        updateNSView(view, context: context)
        return view
    }

    func updateNSView(_ view: FileDraggingView, context: Context) {
        view.url = url
        view.click = click
    }
}

final class FileDraggingView: NSView, NSDraggingSource {
    var url: URL?
    var click: (() -> Void)?
    private var pressLocation: NSPoint?

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func mouseDown(with event: NSEvent) {
        pressLocation = event.locationInWindow
    }

    override func mouseDragged(with event: NSEvent) {
        guard let pressLocation, let url, url.isFileURL,
              FileManager.default.fileExists(atPath: url.path) else { return }
        let location = event.locationInWindow
        guard hypot(location.x - pressLocation.x, location.y - pressLocation.y) >= 4 else { return }
        self.pressLocation = nil
        let image = NSWorkspace.shared.icon(forFile: url.path)
        let point = convert(location, from: nil)
        let item = NSDraggingItem(pasteboardWriter: url as NSURL)
        item.setDraggingFrame(NSRect(x: point.x - 16, y: point.y - 16, width: 32, height: 32), contents: image)
        beginDraggingSession(with: [item], event: event, source: self)
    }

    override func mouseUp(with event: NSEvent) {
        guard pressLocation != nil else { return }
        pressLocation = nil
        if bounds.contains(convert(event.locationInWindow, from: nil)) { click?() }
    }

    func draggingSession(_ session: NSDraggingSession, sourceOperationMaskFor context: NSDraggingContext) -> NSDragOperation {
        .copy
    }
}
