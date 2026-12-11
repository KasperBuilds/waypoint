import Foundation

enum Scope: String, CaseIterable {
    case all = "All", files = "Files", folders = "Folders", apps = "Apps", content = "Content"
}

struct Hit: Identifiable {
    let url: URL
    let folder: Bool
    var app: Bool { url.pathExtension.lowercased() == "app" }
    var id: String { url.path }
    var name: String { url.lastPathComponent }
    var location: String { (url.deletingLastPathComponent().path as NSString).abbreviatingWithTildeInPath }
}

enum Search {
    static func local(_ text: String, scope: Scope, directory: URL?, index: FilenameIndex = .shared) async -> [Hit] {
        guard scope != .content, directory != nil || !text.isEmpty else { return [] }
        let cached = directory == nil ? await index.snapshot() : []
        return await onWorker {
            let entries: [IndexedName]
            if let directory {
                let urls = (try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: [.isDirectoryKey],
                                                                         options: [.skipsHiddenFiles])) ?? []
                entries = urls.compactMap(indexed)
            } else {
                entries = cached
            }
            return ranked(entries, text: text, scope: scope, checkExists: directory == nil)
        }
    }

    static func spotlight(_ text: String, scope: Scope) async -> [Hit] {
        guard !text.isEmpty else { return [] }
        return await onWorker {
            let field = scope == .content ? "kMDItemTextContent" : "kMDItemFSName"
            var filters = text.split(whereSeparator: \.isWhitespace).map { word in
                let escaped = word.replacingOccurrences(of: "\\", with: "\\\\")
                    .replacingOccurrences(of: "'", with: "\\'")
                    .replacingOccurrences(of: "*", with: "\\*")
                    .replacingOccurrences(of: "?", with: "\\?")
                return "\(field) == '*\(escaped)*'cd"
            }
            if scope == .folders { filters.append("kMDItemContentType == 'public.folder'") }
            if scope == .apps { filters.append("kMDItemContentType == 'com.apple.application-bundle'") }

            let pipe = Pipe()
            let process = Process()
            process.executableURL = URL(fileURLWithPath: "/usr/bin/mdfind")
            process.arguments = ["-0", filters.joined(separator: " && ")]
            process.standardOutput = pipe
            process.standardError = FileHandle.nullDevice
            guard (try? process.run()) != nil else { return [] }
            var bytes = Data()
            while !Task.isCancelled {
                let chunk = pipe.fileHandleForReading.availableData
                if chunk.isEmpty { break }
                bytes.append(chunk)
                if bytes.count > 1_000_000 { break }
            }
            if process.isRunning { process.terminate() }
            guard !Task.isCancelled else { return [] }
            let entries = bytes.split(separator: 0).compactMap { part -> IndexedName? in
                guard !Task.isCancelled, let path = String(bytes: part, encoding: .utf8) else { return nil }
                return indexed(URL(fileURLWithPath: path))
            }
            return ranked(entries, text: text, scope: scope, checkExists: false)
        }
    }

    static func merge(_ first: [Hit], _ second: [Hit], text: String) -> [Hit] {
        let input = (first + second).map(IndexedName.init)
        return ranked(input, text: text, scope: .all, checkExists: false, alreadyMatched: true)
    }

    private static func indexed(_ url: URL) -> IndexedName? {
        var directory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: url.path, isDirectory: &directory) else { return nil }
        return IndexedName(Hit(url: url, folder: directory.boolValue && url.pathExtension.lowercased() != "app"))
    }

    private static func ranked(_ entries: [IndexedName], text: String, scope: Scope, checkExists: Bool, alreadyMatched: Bool = false) -> [Hit] {
        let folded = IndexedName.fold(text)
        let words = folded.split(whereSeparator: \.isWhitespace).map(String.init)
        var matches: [(IndexedName, Int)] = []
        for entry in entries {
            if Task.isCancelled { return [] }
            guard alreadyMatched || scope == .content || words.allSatisfy({ entry.folded.contains($0) }) else { continue }
            let hit = entry.hit
            if (scope == .folders && !hit.folder) || (scope == .files && (hit.folder || hit.app))
                || (scope == .apps && !hit.app) || (scope == .content && hit.folder) { continue }
            let score = (entry.stem == folded ? 100 : 0) + (entry.folded.hasPrefix(folded) ? 40 : 0)
            matches.append((entry, score))
        }
        matches.sort {
            if $0.1 != $1.1 { return $0.1 > $1.1 }
            if $0.0.folded != $1.0.folded { return $0.0.folded < $1.0.folded }
            return $0.0.hit.id < $1.0.hit.id
        }
        var seen = Set<String>()
        var hits: [Hit] = []
        for (entry, _) in matches {
            let hit = entry.hit
            guard seen.insert(hit.id).inserted else { continue }
            if checkExists && !FileManager.default.fileExists(atPath: hit.id) { continue }
            hits.append(hit)
            if hits.count == 60 { break }
        }
        return hits
    }

    private static func onWorker(_ operation: @escaping @Sendable () -> [Hit]) async -> [Hit] {
        let worker = Task.detached(priority: .userInitiated, operation: operation)
        return await withTaskCancellationHandler(operation: { await worker.value }, onCancel: { worker.cancel() })
    }
}
