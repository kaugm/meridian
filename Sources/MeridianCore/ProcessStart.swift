import Darwin
import Foundation

/// When this process started, from the kernel, so launch time can be
/// measured from the real start (dyld, static initializers and all), not
/// from the first line of Swift that runs (ARCHITECTURE §5: launch to
/// usable window < 400 ms cold, < 150 ms warm).
public enum ProcessStart {
    /// The process's start as a wall-clock date; nil if the kernel won't say.
    public static let date: Date? = {
        var info = kinfo_proc()
        var size = MemoryLayout<kinfo_proc>.stride
        var mib: [Int32] = [CTL_KERN, KERN_PROC, KERN_PROC_PID, getpid()]
        guard sysctl(&mib, u_int(mib.count), &info, &size, nil, 0) == 0, size > 0 else { return nil }
        let start = info.kp_proc.p_un.__p_starttime
        return Date(timeIntervalSince1970: TimeInterval(start.tv_sec) + TimeInterval(start.tv_usec) / 1_000_000)
    }()

    /// Milliseconds since the process started.
    public static func milliseconds(at now: Date = Date()) -> Double? {
        date.map { (now.timeIntervalSince($0) * 1000 * 10).rounded() / 10 }
    }
}
