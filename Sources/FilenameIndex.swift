import Foundation

struct IndexedName {
    let hit: Hit
    let folded: String
    let stem: String

    init(_ hit: Hit) {
        self.hit = hit
        folded = Self.fold(hit.name)
        stem = Self.fold(hit.url.deletingPathExtension().lastPathComponent)
    }

    static func fold(_ value: String) -> String {
        value.folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: .current)
    }
}

actor FilenameIndex {
    static let shared = FilenameIndex(home: FileManager.default.homeDirectoryForCurrentUser, includeVolumes: true)

    private let home: URL
    private let includeVolumes: Bool
    private var entries: [IndexedName]?
    private var updatedAt = ContinuousClock.now
    private var build: Task<[IndexedName], Never>?

    init(home: URL, includeVolumes: Bool = false) {
        self.home = home
        self.includeVolumes = includeVolumes
    }

    func snapshot() async -> [IndexedName] {
        if let entries { return entries }
        await refresh()
        return entries ?? []
    }

    func refresh() async {
        if entries != nil, ContinuousClock.now - updatedAt < .seconds(60) { return }
        if let build {
            entries = await build.value
            return
        }
        let root = home
        let scanVolumes = includeVolumes
        let worker = Task.detached(priority: .utility) { Self.collect(home: root, includeVolumes: scanVolumes) }
        build = worker
        entries = await worker.value
        updatedAt = ContinuousClock.now
        build = nil
    }

    private static func collect(home: URL, includeVolumes: Bool) -> [IndexedName] {
        let manager = FileManager.default
        let preferred = ["Desktop", "Documents", "Downloads", "Projects", "Pictures", "Movies", "Music"]
        let ignored: Set<String> = ["Library", "node_modules", "vendor", "build", "DerivedData"]
        let keys: Set<URLResourceKey> = [.isDirectoryKey, .isPackageKey, .isSymbolicLinkKey]
        let options: FileManager.DirectoryEnumerationOptions = [.skipsHiddenFiles, .skipsPackageDescendants]
        let children = (try? manager.contentsOfDirectory(at: home, includingPropertiesForKeys: Array(keys), options: options)) ?? []
        var entries: [IndexedName] = []
        var otherRoots: [URL] = []
        var known = Set<String>()

        func add(_ url: URL, folder: Bool) {
            guard known.insert(url.path).inserted else { return }
            entries.append(IndexedName(Hit(url: url, folder: folder && url.pathExtension.lowercased() != "app")))
        }

        for path in ["/Applications", "/System/Applications", "/System/Applications/Utilities", "/System/Library/CoreServices", home.appendingPathComponent("Applications").path] {
            let parent = URL(fileURLWithPath: path)
            for url in (try? manager.contentsOfDirectory(at: parent, includingPropertiesForKeys: nil, options: options)) ?? [] {
                if url.pathExtension.lowercased() == "app" { add(url, folder: false) }
            }
        }
        for url in children {
            guard !ignored.contains(url.lastPathComponent), let values = try? url.resourceValues(forKeys: keys) else { continue }
            add(url, folder: values.isDirectory == true)
            if values.isDirectory == true, values.isPackage != true, values.isSymbolicLink != true,
               !preferred.contains(url.lastPathComponent) {
                otherRoots.append(url)
            }
        }

        var roots = preferred.map { home.appendingPathComponent($0, isDirectory: true) } + otherRoots
        if includeVolumes {
            let cloud = home.appendingPathComponent("Library/Mobile Documents/com~apple~CloudDocs", isDirectory: true)
            roots.append(cloud)
            let root = URL(fileURLWithPath: "/", isDirectory: true)
            let systemRoots = (try? manager.contentsOfDirectory(at: root, includingPropertiesForKeys: Array(keys), options: options)) ?? []
            roots += systemRoots.filter { !["Users", "Volumes", "System", "Applications", "private"].contains($0.lastPathComponent) }
            roots += [URL(fileURLWithPath: "/System/Library"), URL(fileURLWithPath: "/Users/Shared")]
            let volumes = manager.mountedVolumeURLs(includingResourceValuesForKeys: [.volumeIsBrowsableKey], options: [.skipHiddenVolumes]) ?? []
            roots += volumes.filter {
                $0.path != "/" && (try? $0.resourceValues(forKeys: [.volumeIsBrowsableKey]).volumeIsBrowsable) == true
            }
        }
        let enumerators = roots.compactMap {
            root -> FileManager.DirectoryEnumerator? in
            var directory: ObjCBool = false
            guard manager.fileExists(atPath: root.path, isDirectory: &directory), directory.boolValue else { return nil }
            add(root, folder: true)
            return manager.enumerator(at: root, includingPropertiesForKeys: Array(keys), options: options, errorHandler: { _, _ in true })
        }
        var active = enumerators
        while !active.isEmpty, entries.count < 250_000 {
            var remaining: [FileManager.DirectoryEnumerator] = []
            for stream in active {
                var exhausted = false
                for _ in 0..<256 {
                    guard entries.count < 250_000, let url = stream.nextObject() as? URL else {
                        exhausted = true
                        break
                    }
                    if ignored.contains(url.lastPathComponent) {
                        stream.skipDescendants()
                    } else if let values = try? url.resourceValues(forKeys: keys) {
                        add(url, folder: values.isDirectory == true)
                    }
                }
                if !exhausted { remaining.append(stream) }
            }
            active = remaining
        }
        return entries
    }
}
