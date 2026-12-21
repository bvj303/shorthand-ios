import Foundation
import os

enum AppGroup {
    static let id = Bundle.main.object(forInfoDictionaryKey: "AppGroupID") as? String ?? ""
    static var container: URL? {
        FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: id)
    }
}

/// Timings, sizes and errors only. Never pass dictated text or audio here.
///
/// Debug builds also append to a file in the App Group, because a keyboard's
/// log can't be streamed from the command line. `scripts/pull-diagnostics.sh`
/// copies it off the phone.
enum Diagnostics {
    private static let logger = Logger(subsystem: "com.bvj303.shorthand", category: "dictation")

    static func log(_ message: String) {
        logger.notice("\(message, privacy: .public)")
        #if DEBUG
        append(message)
        #endif
    }

    /// phys_footprint, which is what iOS's extension memory limit judges.
    static func memory() -> String {
        var info = task_vm_info_data_t()
        var count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<integer_t>.size)
        let result = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count)
            }
        }
        guard result == KERN_SUCCESS else { return "memory unknown" }
        let used = Double(info.phys_footprint) / 1_048_576
        let free = Double(os_proc_available_memory()) / 1_048_576
        let peak = Double(info.ledger_phys_footprint_peak) / 1_048_576
        return String(format: "%.0f MB used of about %.0f, peak %.0f", used, used + free, peak)
    }

    #if DEBUG
    private static let queue = DispatchQueue(label: "diagnostics")
    private static let maxBytes: UInt64 = 256 * 1024

    private static func append(_ message: String) {
        let process = Bundle.main.bundleIdentifier?.hasSuffix(".keyboard") == true ? "kbd" : "app"
        let line = "\(Date().ISO8601Format(.iso8601(timeZone: .gmt, includingFractionalSeconds: true))) \(process) \(message)\n"
        queue.async {
            // Developer tools can only copy from a container's standard folders.
            guard let folder = AppGroup.container?.appendingPathComponent("Library/Caches") else { return }
            try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            let url = folder.appendingPathComponent("diagnostics.log")
            if !FileManager.default.fileExists(atPath: url.path) {
                FileManager.default.createFile(atPath: url.path, contents: nil)
            }
            guard let file = try? FileHandle(forWritingTo: url) else { return }
            defer { try? file.close() }
            if let size = try? file.seekToEnd(), size > maxBytes { try? file.truncate(atOffset: 0) }
            try? file.write(contentsOf: Data(line.utf8))
        }
    }
    #endif
}
