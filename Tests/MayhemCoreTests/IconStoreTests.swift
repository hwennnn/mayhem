import ImageIO
import UniformTypeIdentifiers
import XCTest
@testable import MayhemCore

final class IconStoreTests: XCTestCase {
    private final class Network: @unchecked Sendable {
        private let lock = NSLock()
        private var requested: [URL] = []
        var respond: @Sendable (URL) throws -> (Data, Int) = { _ in throw URLError(.notConnectedToInternet) }

        var requests: [URL] {
            lock.lock()
            defer { lock.unlock() }
            return requested
        }

        private func record(_ url: URL) {
            lock.lock()
            requested.append(url)
            lock.unlock()
        }

        var loader: IconStore.Loader {
            { [self] url in
                record(url)
                try await Task.sleep(nanoseconds: 20_000_000)
                let (data, status) = try respond(url)
                return (data, HTTPURLResponse(url: url, statusCode: status, httpVersion: nil, headerFields: nil)!)
            }
        }
    }

    private var directory: URL!
    private var network: Network!

    override func setUpWithError() throws {
        directory = FileManager.default.temporaryDirectory.appendingPathComponent("mayhem-icons-\(UUID().uuidString)")
        network = Network()
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: directory)
    }

    private func png(side: Int = 8) -> Data {
        let image = MockPicker.render(.combat, size: CGSize(width: side, height: side))
        let data = NSMutableData()
        let destination = CGImageDestinationCreateWithData(data, UTType.png.identifier as CFString, 1, nil)!
        CGImageDestinationAddImage(destination, image, nil)
        CGImageDestinationFinalize(destination)
        return data as Data
    }

    private func store() -> IconStore {
        IconStore(version: "16.24.1", cacheDirectory: directory, loader: network.loader)
    }

    func testBuildsAURLForEveryItemAndChampion() throws {
        let content = try ContentStore.bundled()
        let icons = IconStore(version: content.dataDragonVersion, cacheDirectory: directory, loader: network.loader)
        for item in content.itemList {
            XCTAssertEqual(icons.itemURL(id: item.id)?.absoluteString, "https://ddragon.leagueoflegends.com/cdn/16.24.1/img/item/\(item.id).png")
        }
        for champion in content.champions {
            XCTAssertEqual(icons.championURL(id: champion.id)?.absoluteString, "https://ddragon.leagueoflegends.com/cdn/16.24.1/img/champion/\(champion.id).png")
        }
        XCTAssertEqual(icons.championURL(id: "MonkeyKing")?.host, IconStore.host)
        for bad in ["", "../../etc/passwd", "Ahri.png", "Ahri?x=1", "Kai'Sa", "a/b", "evil.example.com/x"] {
            XCTAssertNil(icons.championURL(id: bad), bad)
        }
        XCTAssertNil(IconStore(version: "16.24.1/../x", cacheDirectory: directory).itemURL(id: 1))
    }

    func testLoadsOnceThenServesFromMemoryAndDisk() async throws {
        let bytes = png()
        network.respond = { _ in (bytes, 200) }
        let first = store()
        let loaded = await first.item(id: 3089)
        XCTAssertEqual(loaded?.width, 8)
        let again = await first.item(id: 3089)
        XCTAssertNotNil(again)
        let cached = await first.cached(first.itemURL(id: 3089))
        XCTAssertNotNil(cached)
        XCTAssertEqual(network.requests.count, 1)
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: directory.path), ["16.24.1-img-item-3089.png"])

        network.respond = { _ in throw URLError(.notConnectedToInternet) }
        let offline = await store().item(id: 3089)
        XCTAssertEqual(offline?.width, 8)
        XCTAssertEqual(network.requests.count, 1)
    }

    func testDuplicateRequestsShareOneDownload() async {
        let bytes = png()
        network.respond = { _ in (bytes, 200) }
        let icons = store()
        let images = await withTaskGroup(of: CGImage?.self) { group -> [CGImage?] in
            for _ in 0..<20 {
                group.addTask { await icons.champion(id: "Ahri") }
            }
            return await group.reduce(into: []) { $0.append($1) }
        }
        XCTAssertEqual(images.compactMap { $0 }.count, 20)
        XCTAssertEqual(network.requests.map(\.absoluteString), ["https://ddragon.leagueoflegends.com/cdn/16.24.1/img/champion/Ahri.png"])
    }

    func testOfflineReturnsNilAndTriesAgainLater() async {
        let icons = store()
        let missing = await icons.item(id: 1001)
        XCTAssertNil(missing)
        let bytes = png()
        network.respond = { _ in (bytes, 200) }
        let later = await icons.item(id: 1001)
        XCTAssertNotNil(later)
        XCTAssertEqual(network.requests.count, 2)
    }

    func testBadResponsesAreRejectedAndNotCached() async throws {
        let bytes = png()
        let responses: [(Data, Int)] = [
            (Data("<html>not found</html>".utf8), 200), (Data(), 200), (bytes, 404), (bytes, 500),
            (bytes + Data(count: IconStore.maxBytes), 200), (Data(bytes.prefix(20)), 200),
        ]
        for (index, response) in responses.enumerated() {
            network.respond = { _ in response }
            let image = await store().item(id: 2000 + index)
            XCTAssertNil(image, "\(index)")
        }
        XCTAssertFalse(FileManager.default.fileExists(atPath: directory.path))
    }

    func testCorruptCacheFileIsReplaced() async throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let file = directory.appendingPathComponent("16.24.1-img-item-3089.png")
        try Data("garbage".utf8).write(to: file)
        let bytes = png()
        network.respond = { _ in (bytes, 200) }
        let image = await store().item(id: 3089)
        XCTAssertNotNil(image)
        XCTAssertEqual(try Data(contentsOf: file), bytes)
    }
}
