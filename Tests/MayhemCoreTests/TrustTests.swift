import XCTest
@testable import MayhemCore

final class TrustTests: XCTestCase {
    private static let openssl = "/usr/bin/openssl"
    private static let python = "/usr/bin/python3"
    private static let server = """
    import http.server, ssl, sys
    body = open(sys.argv[2], "rb").read()
    class Handler(http.server.BaseHTTPRequestHandler):
        def do_GET(self):
            self.send_response(200)
            self.send_header("Content-Type", "application/json")
            self.send_header("Content-Length", str(len(body)))
            self.end_headers()
            self.wfile.write(body)
        def log_message(self, *args):
            pass
    httpd = http.server.HTTPServer(("127.0.0.1", int(sys.argv[1])), Handler)
    if len(sys.argv) > 3:
        context = ssl.SSLContext(ssl.PROTOCOL_TLS_SERVER)
        context.load_cert_chain(sys.argv[3], sys.argv[4])
        httpd.socket = context.wrap_socket(httpd.socket, server_side=True)
    print("ready", flush=True)
    httpd.serve_forever()
    """

    private var directory: URL!
    private var servers: [Process] = []

    override func setUpWithError() throws {
        try XCTSkipUnless(FileManager.default.isExecutableFile(atPath: Self.openssl), "openssl is not installed; certificate chain tests did not run")
        directory = FileManager.default.temporaryDirectory.appendingPathComponent("mayhem-trust-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try makeRoot("root")
        try makeRoot("other")
        try run(Self.openssl, "req", "-newkey", "rsa:2048", "-nodes", "-keyout", "leaf.key", "-out", "leaf.csr", "-subj", "/CN=127.0.0.1")
        try Data("basicConstraints=CA:FALSE\nkeyUsage=digitalSignature,keyEncipherment\nextendedKeyUsage=serverAuth\n".utf8)
            .write(to: directory.appendingPathComponent("leaf.ext"))
        try run(Self.openssl, "x509", "-req", "-in", "leaf.csr", "-CA", "root.pem", "-CAkey", "root.key", "-CAcreateserial",
                "-out", "leaf.pem", "-days", "30", "-sha256", "-extfile", "leaf.ext")
    }

    override func tearDownWithError() throws {
        for server in servers {
            server.terminate()
        }
        if let directory {
            try FileManager.default.removeItem(at: directory)
        }
    }

    private func makeRoot(_ name: String) throws {
        try run(Self.openssl, "req", "-x509", "-newkey", "rsa:2048", "-nodes", "-keyout", "\(name).key", "-out", "\(name).pem",
                "-days", "30", "-sha256", "-subj", "/CN=Mayhem Test \(name)")
    }

    private func run(_ tool: String, _ arguments: String...) throws {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: tool)
        process.arguments = arguments
        process.currentDirectoryURL = directory
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        try process.run()
        process.waitUntilExit()
        XCTAssertEqual(process.terminationStatus, 0, arguments.joined(separator: " "))
    }

    private func certificate(_ name: String) throws -> SecCertificate {
        try run(Self.openssl, "x509", "-in", "\(name).pem", "-outform", "der", "-out", "\(name).der")
        let data = try Data(contentsOf: directory.appendingPathComponent("\(name).der"))
        return try XCTUnwrap(SecCertificateCreateWithData(nil, data as CFData))
    }

    private func trust(_ certificates: [SecCertificate]) throws -> SecTrust {
        var trust: SecTrust?
        XCTAssertEqual(SecTrustCreateWithCertificates(certificates as CFArray, SecPolicyCreateSSL(true, "127.0.0.1" as CFString), &trust), errSecSuccess)
        return try XCTUnwrap(trust)
    }

    private func serve(port: Int, tls: Bool) throws {
        try XCTSkipUnless(FileManager.default.isExecutableFile(atPath: Self.python), "python3 is not installed; the local server tests did not run")
        let fixture = try XCTUnwrap(Bundle.module.url(forResource: "Fixtures/in_game.json", withExtension: nil))
        let process = Process()
        process.executableURL = URL(fileURLWithPath: Self.python)
        process.arguments = ["-I", "-c", Self.server, String(port), fixture.path] + (tls ? ["leaf.pem", "leaf.key"] : [])
        process.currentDirectoryURL = directory
        let output = Pipe()
        process.standardOutput = output
        process.standardError = FileHandle.nullDevice
        try process.run()
        servers.append(process)
        let ready = String(decoding: output.fileHandleForReading.availableData, as: UTF8.self)
        try XCTSkipUnless(ready.hasPrefix("ready"), "could not listen on 127.0.0.1:\(port) (already in use?); this server test did not run")
    }

    private func freePort() -> Int {
        let socket = Darwin.socket(AF_INET, SOCK_STREAM, 0)
        defer { close(socket) }
        var address = sockaddr_in()
        address.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        address.sin_family = sa_family_t(AF_INET)
        address.sin_addr.s_addr = inet_addr("127.0.0.1")
        var length = socklen_t(MemoryLayout<sockaddr_in>.size)
        _ = withUnsafeMutablePointer(to: &address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { pointer in
                Darwin.bind(socket, pointer, length) == 0 && getsockname(socket, pointer, &length) == 0
            }
        }
        return Int(UInt16(bigEndian: address.sin_port))
    }

    func testChainIsAcceptedOnlyUnderItsOwnRoot() throws {
        let root = try certificate("root")
        let other = try certificate("other")
        let leaf = try certificate("leaf")

        XCTAssertTrue(LoopbackTrust.chain(try trust([leaf]), isAnchoredBy: [root]))
        XCTAssertTrue(LoopbackTrust.chain(try trust([leaf, root]), isAnchoredBy: [root]))
        XCTAssertFalse(LoopbackTrust.chain(try trust([leaf]), isAnchoredBy: [other]))
        XCTAssertFalse(LoopbackTrust.chain(try trust([leaf, root]), isAnchoredBy: [other]))
        XCTAssertFalse(LoopbackTrust.chain(try trust([leaf]), isAnchoredBy: []))
        XCTAssertFalse(LoopbackTrust.chain(try trust([other]), isAnchoredBy: [root]))
        XCTAssertFalse(LoopbackTrust.chain(try trust([leaf]), isAnchoredBy: [try XCTUnwrap(LoopbackTrust.riotRoot)]))
        XCTAssertFalse(SecTrustEvaluateWithError(try trust([leaf]), nil))
    }

    func testSelfSignedServerOnPort2999IsAcceptedAsLoopbackOnly() async throws {
        try serve(port: 2999, tls: true)
        let result = await LiveClient.fetchDetailed()
        XCTAssertEqual(result.outcome, .ok)
        XCTAssertEqual(result.trust, .loopbackOnly)
        guard case let .inGame(snapshot) = result.state else { return XCTFail("\(result.state)") }
        XCTAssertEqual(snapshot.championName, "Wukong")
        let state = await LiveClient.fetch()
        XCTAssertEqual(state, result.state)
    }

    func testSelfSignedServerOnAnotherPortIsRejected() async throws {
        let port = freePort()
        try serve(port: port, tls: true)
        let endpoint = try XCTUnwrap(LiveEndpoint(baseURL: try XCTUnwrap(URL(string: "https://127.0.0.1:\(port)"))))
        let result = await LiveClient.fetchDetailed(from: endpoint)
        XCTAssertEqual(result.state, .noGame)
        XCTAssertEqual(result.outcome, .transportError(URLError.Code.serverCertificateUntrusted.rawValue))
        XCTAssertNil(result.trust)
    }

    func testPlainHTTPRehearsalServerWorksOnAnotherPort() async throws {
        let port = freePort()
        try serve(port: port, tls: false)
        let endpoint = try XCTUnwrap(LiveEndpoint(baseURL: try XCTUnwrap(URL(string: "http://127.0.0.1:\(port)"))))
        let result = await LiveClient.fetchDetailed(from: endpoint)
        XCTAssertEqual(result.outcome, .ok)
        XCTAssertNil(result.trust)
        guard case let .inGame(snapshot) = result.state else { return XCTFail("\(result.state)") }
        XCTAssertEqual(snapshot.level, 7)
    }
}
