import Darwin
import Foundation

/// Reads another process's command line, which is how Twinly tells a twin apart from the original app
/// when both run the very same executable.
public enum ProcessArguments {
    public static func arguments(of pid: pid_t) -> [String]? {
        var mib: [Int32] = [CTL_KERN, KERN_PROCARGS2, pid]
        var size = 0
        guard sysctl(&mib, 3, nil, &size, nil, 0) == 0, size > 0 else { return nil }
        var buffer = [UInt8](repeating: 0, count: size)
        guard sysctl(&mib, 3, &buffer, &size, nil, 0) == 0 else { return nil }
        return parse(procargs2: Array(buffer.prefix(size)))
    }

    /// Layout of `KERN_PROCARGS2`: `argc` (Int32), the executable path, NUL padding, then `argc` NUL-terminated
    /// strings. The first of those is `argv[0]`, which is dropped.
    static func parse(procargs2 buffer: [UInt8]) -> [String]? {
        guard buffer.count > MemoryLayout<Int32>.size else { return nil }
        let argc = buffer.withUnsafeBytes { Int($0.loadUnaligned(as: Int32.self)) }
        var index = MemoryLayout<Int32>.size

        // Skip the executable path and the padding after it.
        while index < buffer.count, buffer[index] != 0 { index += 1 }
        while index < buffer.count, buffer[index] == 0 { index += 1 }

        var args: [String] = []
        while args.count < argc, index < buffer.count {
            let start = index
            while index < buffer.count, buffer[index] != 0 { index += 1 }
            args.append(String(decoding: buffer[start..<index], as: UTF8.self))
            index += 1
        }
        return Array(args.dropFirst())
    }
}
