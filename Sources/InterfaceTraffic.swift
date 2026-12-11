import Darwin
import Foundation
import SystemConfiguration

struct InterfaceTraffic {
    let download: UInt32
    let upload: UInt32

    static func primaryInterface() -> String? {
        for key in ["State:/Network/Global/IPv4", "State:/Network/Global/IPv6"] {
            if let state = SCDynamicStoreCopyValue(nil, key as CFString) as? [String: Any],
               let name = state["PrimaryInterface"] as? String {
                return name
            }
        }
        return nil
    }

    static func read(_ interface: String) -> InterfaceTraffic? {
        var head: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&head) == 0, let head else { return nil }
        defer { freeifaddrs(head) }
        var entry: UnsafeMutablePointer<ifaddrs>? = head
        while let current = entry {
            let item = current.pointee
            if item.ifa_addr?.pointee.sa_family == UInt8(AF_LINK),
               String(cString: item.ifa_name) == interface,
               let address = item.ifa_data {
                let data = address.assumingMemoryBound(to: if_data.self).pointee
                return InterfaceTraffic(download: data.ifi_ibytes, upload: data.ifi_obytes)
            }
            entry = item.ifa_next
        }
        return nil
    }

    func rate(since earlier: InterfaceTraffic, seconds: Double) -> (download: Double, upload: Double) {
        (Double(download &- earlier.download) * 8 / (seconds * 1_000_000),
         Double(upload &- earlier.upload) * 8 / (seconds * 1_000_000))
    }
}
