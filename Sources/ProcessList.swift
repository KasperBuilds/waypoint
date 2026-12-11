import AppKit
import Darwin

struct RunningProcess: Identifiable {
    struct Identity: Equatable {
        let seconds: UInt64
        let microseconds: UInt64

        static func read(_ pid: pid_t) -> Identity? {
            var info = proc_bsdinfo()
            let size = Int32(MemoryLayout<proc_bsdinfo>.size)
            guard proc_pidinfo(pid, PROC_PIDTBSDINFO, 0, &info, size) == size,
                  info.pbi_uid == geteuid() else { return nil }
            return Identity(seconds: info.pbi_start_tvsec, microseconds: info.pbi_start_tvusec)
        }
    }

    let pid: pid_t
    let path: String
    let cpu: Double
    let memoryKiB: Int64
    let identity: Identity?

    var id: String { "process-\(pid)-\(identity?.seconds ?? 0)-\(identity?.microseconds ?? 0)" }
    var name: String { (path as NSString).lastPathComponent }
    var canStop: Bool { pid > 1 && pid != getpid() && identity != nil }

    func matches(_ text: String) -> Bool {
        if let number = pid_t(text) { return number == pid }
        return text.isEmpty || path.localizedStandardContains(text)
    }

    static func snapshot() async throws -> [RunningProcess] {
        try await Task.detached(priority: .utility) {
            let ps = Process()
            let output = Pipe()
            ps.executableURL = URL(fileURLWithPath: "/bin/ps")
            ps.arguments = ["-axww", "-o", "pid=,uid=,%cpu=,rss=,comm="]
            ps.standardOutput = output
            ps.standardError = FileHandle.nullDevice
            var environment = ProcessInfo.processInfo.environment
            environment["LC_ALL"] = "en_US.UTF-8"
            ps.environment = environment
            try ps.run()
            let bytes = output.fileHandleForReading.readDataToEndOfFile()
            ps.waitUntilExit()
            guard ps.terminationStatus == 0 else {
                throw CocoaError(.fileReadUnknown)
            }
            return String(decoding: bytes, as: UTF8.self).split(separator: "\n").compactMap(parse)
        }.value
    }

    static func parse(_ line: Substring) -> RunningProcess? {
        let fields = line.split(maxSplits: 4, whereSeparator: \.isWhitespace)
        guard fields.count == 5, let pid = pid_t(fields[0]), pid > 0, let uid = uid_t(fields[1]),
              let cpu = Double(fields[2]), cpu.isFinite, let memory = Int64(fields[3]), memory >= 0 else { return nil }
        let identity = uid == geteuid() ? Identity.read(pid) : nil
        let path: String
        if identity != nil {
            var buffer = [CChar](repeating: 0, count: 4096)
            let length = proc_pidpath(pid, &buffer, UInt32(buffer.count))
            path = length > 0 ? String(cString: buffer) : String(fields[4])
        } else {
            path = String(fields[4])
        }
        return RunningProcess(pid: pid, path: path, cpu: cpu, memoryKiB: memory, identity: identity)
    }

    @MainActor
    func stop(force: Bool) async -> String {
        guard canStop, let identity, Identity.read(pid) == identity else { return "Process is no longer available" }
        if !force, let app = NSRunningApplication(processIdentifier: pid), app.bundleURL != nil {
            guard Identity.read(pid) == identity, app.terminate() else { return "Couldn’t quit \(name)" }
        } else {
            guard Darwin.kill(pid, force ? SIGKILL : SIGTERM) == 0 else {
                return String(cString: strerror(errno))
            }
        }
        for _ in 0..<20 {
            if Identity.read(pid) != identity { return "Stopped \(name)" }
            try? await Task.sleep(for: .milliseconds(100))
        }
        return "\(name) is still running"
    }
}

enum ProcessSort: String, CaseIterable {
    case cpu = "CPU", memory = "Memory"

    func precedes(_ lhs: RunningProcess, _ rhs: RunningProcess) -> Bool {
        switch self {
        case .cpu: if lhs.cpu != rhs.cpu { return lhs.cpu > rhs.cpu }
        case .memory: if lhs.memoryKiB != rhs.memoryKiB { return lhs.memoryKiB > rhs.memoryKiB }
        }
        return lhs.pid < rhs.pid
    }
}
