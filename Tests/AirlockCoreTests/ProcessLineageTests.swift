import Foundation
import XCTest
@testable import AirlockCore

/// AGT-23: the hook reads its own parents from the kernel instead of running
/// `ps` over every process. It must read the same fields `ps` printed.
final class ProcessLineageTests: XCTestCase {
    func testTheLineageAgreesWithPs() throws {
        let me = getpid()
        let full = try XCTUnwrap(ProcessSnapshot.capture())
        let lineage = try XCTUnwrap(ProcessSnapshot.lineage(of: me))
        var pid = me
        for _ in 0..<4 {
            guard pid > 1, let fromPs = full.entry(pid) else { break }
            let fromKernel = try XCTUnwrap(lineage.entry(pid), "pid \(pid) missing from the lineage")
            XCTAssertEqual(fromKernel.ppid, fromPs.ppid)
            XCTAssertEqual(fromKernel.tty, fromPs.tty)
            // ps pads and may cut very long lines; the start is what matchers read.
            let words = fromPs.command.split(separator: " ").prefix(2).joined(separator: " ")
            XCTAssertTrue(fromKernel.command.hasPrefix(words),
                          "\(fromKernel.command) does not start like ps's \(fromPs.command)")
            pid = fromPs.ppid
        }
    }

    func testAncestorsAreTheParentChain() {
        let chain = ProcessLineage.ancestors(of: getpid())
        XCTAssertEqual(chain.first, getppid())
        XCTAssertFalse(chain.contains(1), "launchd is left out")
        XCTAssertFalse(chain.contains(getpid()))
    }

    func testAliveAndGone() throws {
        XCTAssertTrue(ProcessLineage.isAlive(getpid()))
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/true")
        try process.run()
        process.waitUntilExit()
        XCTAssertFalse(ProcessLineage.isAlive(process.processIdentifier))
        XCTAssertNil(ProcessSnapshot.lineage(of: process.processIdentifier))
    }

    func testArgumentsAreReadFromTheKernelsLayout() {
        var bytes: [UInt8] = []
        withUnsafeBytes(of: Int32(3)) { bytes += $0 }
        bytes += Array("/usr/local/bin/node".utf8) + [0, 0, 0]
        for argument in ["node", "/opt/claude", "--resume"] { bytes += Array(argument.utf8) + [0] }
        bytes += Array("HOME=/Users/x".utf8) + [0]
        XCTAssertEqual(ProcessLineage.parseArguments(bytes), "node /opt/claude --resume")
        XCTAssertNil(ProcessLineage.parseArguments([1, 0]))
    }
}
