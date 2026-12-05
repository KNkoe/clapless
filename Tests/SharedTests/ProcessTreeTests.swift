#if os(macOS)
import XCTest
@testable import ClaplessKit

final class ProcessTreeTests: XCTestCase {
    func testStopReachesAChildThatLeftTheProcessGroup() throws {
        let parent = Process()
        parent.executableURL = URL(fileURLWithPath: "/bin/sh")
        parent.arguments = ["-c", "/usr/bin/perl -e 'use POSIX; POSIX::setsid(); sleep 30' & wait"]
        try parent.run()
        defer { if parent.isRunning { parent.terminate() } }
        var child: pid_t?
        for _ in 0..<50 where child == nil {
            Thread.sleep(forTimeInterval: 0.1)
            child = ProcessTree.descendants(of: parent.processIdentifier).first { getsid($0) == $0 }
        }
        let escaped = try XCTUnwrap(child, "the child should be found, in a session of its own")
        ProcessTree.stop(parent.processIdentifier)
        for _ in 0..<50 where kill(escaped, 0) == 0 { Thread.sleep(forTimeInterval: 0.1) }
        XCTAssertNotEqual(kill(escaped, 0), 0, "it should be gone")
    }
}
#endif
