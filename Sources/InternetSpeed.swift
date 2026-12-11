import Foundation
import Combine

enum SpeedProvider: String {
    case apple = "Apple Network Quality"
    case ookla = "Ookla Speedtest"

    static var ooklaExecutable: String? {
        ["/opt/homebrew/bin/speedtest", "/usr/local/bin/speedtest"]
            .first { FileManager.default.isExecutableFile(atPath: $0) }
    }
}

struct SpeedResult {
    let provider: SpeedProvider
    let download: Double
    let upload: Double
    let latency: Double?
    var responsiveness: Double?
    var jitter: Double?
    var packetLoss: Double?
    var server: String?
    var isp: String?
    var resultURL: URL?

    var metrics: [(label: String, value: String)] {
        var metrics = [("Download", Self.format(download, "Mbps")), ("Upload", Self.format(upload, "Mbps"))]
        if let latency { metrics.append(("Idle latency", Self.format(latency, "ms"))) }
        if let responsiveness { metrics.append(("Responsiveness under load", Self.format(responsiveness, "RPM"))) }
        if let jitter { metrics.append(("Jitter", Self.format(jitter, "ms"))) }
        if let packetLoss { metrics.append(("Packet loss", Self.format(packetLoss, "%"))) }
        if let isp { metrics.append(("ISP", isp)) }
        if let server { metrics.append(("Server", server)) }
        return metrics
    }

    var summary: String {
        ([provider.rawValue] + metrics.map { "\($0.label): \($0.value)" } + [resultURL?.absoluteString].compactMap { $0 })
            .joined(separator: "\n")
    }

    private static func format(_ value: Double, _ unit: String) -> String {
        value.formatted(.number.precision(.fractionLength(0...1))) + " " + unit
    }

    static func decode(_ data: Data, provider: SpeedProvider) -> SpeedResult? {
        guard let json = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else { return nil }
        switch provider {
        case .apple:
            guard let download = json["dl_throughput"] as? Double, download >= 0,
                  let upload = json["ul_throughput"] as? Double, upload >= 0 else { return nil }
            return SpeedResult(provider: provider, download: download / 1_000_000, upload: upload / 1_000_000,
                               latency: json["base_rtt"] as? Double, responsiveness: json["responsiveness"] as? Double,
                               server: json["test_endpoint"] as? String)
        case .ookla:
            let download = (json["download"] as? [String: Any])?["bandwidth"] as? Double
            let upload = (json["upload"] as? [String: Any])?["bandwidth"] as? Double
            guard let download, let upload, download >= 0, upload >= 0 else { return nil }
            let ping = json["ping"] as? [String: Any]
            let result = json["result"] as? [String: Any]
            let url = (result?["url"] as? String).flatMap(URL.init(string:))
            let server = json["server"] as? [String: Any]
            return SpeedResult(provider: provider, download: download * 8 / 1_000_000, upload: upload * 8 / 1_000_000,
                               latency: ping?["latency"] as? Double, jitter: ping?["jitter"] as? Double,
                               packetLoss: json["packetLoss"] as? Double, server: server?["name"] as? String,
                               isp: json["isp"] as? String, resultURL: url?.scheme == "https" ? url : nil)
        }
    }
}

@MainActor
final class InternetSpeed: ObservableObject {
    @Published private(set) var progress: SpeedProvider?
    @Published private(set) var result: SpeedResult?
    @Published private(set) var error: String?
    @Published private(set) var downloadSamples: [Double] = []
    @Published private(set) var uploadSamples: [Double] = []
    private var sampleTask: Task<Void, Never>?
    private var running: Process?

    func start(_ provider: SpeedProvider) {
        guard running == nil else { return }
        let task = Process()
        let pipe = Pipe()
        let errors = Pipe()
        switch provider {
        case .apple:
            task.executableURL = URL(fileURLWithPath: "/usr/bin/networkQuality")
            task.arguments = ["-c", "-M", "12"]
        case .ookla:
            guard let path = SpeedProvider.ooklaExecutable else {
                error = "Install the Ookla CLI to use this provider."
                return
            }
            task.executableURL = URL(fileURLWithPath: path)
            task.arguments = ["--format=json"]
        }
        task.standardInput = FileHandle.nullDevice
        task.standardOutput = pipe
        task.standardError = errors
        result = nil
        error = nil
        downloadSamples = []
        uploadSamples = []
        do {
            try task.run()
        } catch {
            self.error = error.localizedDescription
            return
        }
        running = task
        progress = provider
        if let interface = InterfaceTraffic.primaryInterface() {
            sampleTask = Task { [weak self] in
                let clock = ContinuousClock()
                var previous = InterfaceTraffic.read(interface)
                var timestamp = clock.now
                while !Task.isCancelled {
                    do { try await Task.sleep(for: .milliseconds(350)) } catch { return }
                    let current = InterfaceTraffic.read(interface)
                    let now = clock.now
                    if let previous, let current {
                        let time = (now - timestamp).components
                        let seconds = Double(time.seconds) + Double(time.attoseconds) / 1e18
                        let rates = current.rate(since: previous, seconds: seconds)
                        self?.downloadSamples.append(rates.download)
                        self?.uploadSamples.append(rates.upload)
                        if let self, self.downloadSamples.count > 90 {
                            self.downloadSamples.removeFirst()
                            self.uploadSamples.removeFirst()
                        }
                    }
                    previous = current
                    timestamp = now
                }
            }
        }
        let errorReader = Task.detached { errors.fileHandleForReading.readDataToEndOfFile() }
        Task.detached { [weak self] in
            let data = pipe.fileHandleForReading.readDataToEndOfFile()
            let diagnostic = await errorReader.value
            task.waitUntilExit()
            let result = task.terminationStatus == 0 ? SpeedResult.decode(data, provider: provider) : nil
            let detail = String(decoding: diagnostic, as: UTF8.self)
                .split(whereSeparator: \.isNewline).last.map(String.init)
            await self?.finish(task, result: result, detail: detail, provider: provider)
        }
    }

    func cancel() {
        guard let running, progress != nil else { return }
        progress = nil
        sampleTask?.cancel()
        sampleTask = nil
        if running.isRunning { running.terminate() }
        error = "Test cancelled."
    }

    private func finish(_ task: Process, result: SpeedResult?, detail: String?, provider: SpeedProvider) {
        guard running === task else { return }
        running = nil
        guard progress != nil else { return }
        sampleTask?.cancel()
        sampleTask = nil
        progress = nil
        self.result = result
        if result == nil {
            if provider == .ookla, detail == nil || detail?.localizedCaseInsensitiveContains("license") == true {
                error = "Run speedtest in Terminal once to review Ookla’s terms."
            } else {
                error = detail ?? "The network test did not return a result."
            }
        }
    }
}
