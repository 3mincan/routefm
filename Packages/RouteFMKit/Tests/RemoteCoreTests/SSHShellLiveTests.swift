import Foundation
import Testing
@testable import RemoteCore

final class Collected: @unchecked Sendable {
    let lock = NSLock(); var bytes: [UInt8] = []
    func add(_ b: [UInt8]) { lock.withLock { bytes += b } }
    var text: String { lock.withLock { String(decoding: bytes, as: UTF8.self) } }
}

@Suite(.enabled(if: ProcessInfo.processInfo.environment["ROUTEFM_LIVE"] != nil)) struct SSHShellLiveTests {
    @Test func opensAShell() async throws {
        var connection = RemoteConnection(name: "rebex", kind: .sftp)
        connection.host = "test.rebex.net"
        connection.username = "demo"
        let out = Collected()
        let shell = try await SSHShell.open(connection, secret: RemoteSecret(password: "password"), size: .init(columns: 80, rows: 24),
                                            onOutput: { out.add($0) }, onExit: { _ in })
        await shell.write(Array("ls\r".utf8))
        try await Task.sleep(for: .seconds(3))
        print("OUTPUT>>>", out.text, "<<<")
        shell.close()
        #expect(out.text.contains("readme"))
    }
}
