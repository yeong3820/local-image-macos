import Darwin
import Foundation

struct MemorySnapshot: Sendable {
    let usedGB: Double
    let totalGB: Double

    var ratio: Double {
        guard totalGB > 0 else { return 0 }
        return min(max(usedGB / totalGB, 0), 1)
    }

    var formatted: String {
        String(format: "%.1f / %.0f GB", usedGB, totalGB)
    }
}

enum SystemMonitor {
    static func currentMemory() -> MemorySnapshot {
        let totalBytes = Double(ProcessInfo.processInfo.physicalMemory)
        let totalGB = totalBytes / (1024 * 1024 * 1024)

        var stats = vm_statistics64()
        var count = mach_msg_type_number_t(MemoryLayout<vm_statistics64_data_t>.stride / MemoryLayout<integer_t>.stride)
        let host = mach_host_self()
        let kr = withUnsafeMutablePointer(to: &stats) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                host_statistics64(host, HOST_VM_INFO64, $0, &count)
            }
        }
        guard kr == KERN_SUCCESS else {
            return MemorySnapshot(usedGB: 0, totalGB: totalGB)
        }

        let pageSize = Double(sysconf(_SC_PAGESIZE))
        let usedPages = Double(stats.active_count)
            + Double(stats.wire_count)
            + Double(stats.compressor_page_count)
        let usedGB = (usedPages * pageSize) / (1024 * 1024 * 1024)
        return MemorySnapshot(usedGB: usedGB, totalGB: totalGB)
    }

    static var totalMemoryGB: Int {
        Int(round(Double(ProcessInfo.processInfo.physicalMemory) / (1024 * 1024 * 1024)))
    }
}
