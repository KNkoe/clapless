#if os(macOS)
import Darwin
import Foundation

/// A process and everything it started, even children that moved to a group or session of their own.
enum ProcessTree {
    static func descendants(of root: pid_t) -> [pid_t] {
        var mib: [Int32] = [CTL_KERN, KERN_PROC, KERN_PROC_ALL]
        var size = 0
        guard sysctl(&mib, 3, nil, &size, nil, 0) == 0 else { return [] }
        var procs = [kinfo_proc](repeating: kinfo_proc(), count: size / MemoryLayout<kinfo_proc>.stride + 32)
        size = procs.count * MemoryLayout<kinfo_proc>.stride
        guard sysctl(&mib, 3, &procs, &size, nil, 0) == 0 else { return [] }
        var children: [pid_t: [pid_t]] = [:]
        for proc in procs.prefix(size / MemoryLayout<kinfo_proc>.stride) {
            children[proc.kp_eproc.e_ppid, default: []].append(proc.kp_proc.p_pid)
        }
        var found: [pid_t] = [], waiting = [root]
        while let next = waiting.popLast() {
            for child in children[next] ?? [] where child > 1 && child != root && !found.contains(child) {
                found.append(child)
                waiting.append(child)
            }
        }
        return found
    }

    /// Ask the whole tree and the root's process group to end; force whatever is left after `grace`.
    static func stop(_ root: pid_t, grace: TimeInterval = 5) {
        // Listed first: once a parent dies, its children can no longer be traced to it.
        let tree = descendants(of: root)
        func send(_ signal: Int32) {
            killpg(root, signal)
            kill(root, signal)
            tree.forEach { _ = kill($0, signal) }
        }
        send(SIGCONT)   // a paused process cannot act on SIGTERM until it runs again
        send(SIGTERM)
        DispatchQueue.global().asyncAfter(deadline: .now() + grace) { send(SIGKILL) }
    }
}
#endif
