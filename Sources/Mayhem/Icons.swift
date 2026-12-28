import CoreGraphics
import Foundation
import MayhemCore

/// Item and champion icons for the views. Views ask for an icon and draw a placeholder until it
/// arrives; loading happens in Core's `IconStore`, off the main thread, and never holds up a frame.
@MainActor
final class IconCache: ObservableObject {
    enum Key: Hashable {
        case item(Int)
        case champion(String)
    }

    @Published private(set) var images: [Key: CGImage] = [:]

    private let store: IconStore?
    private var requested: Set<Key> = []

    /// `store` nil means offline: every icon stays a placeholder.
    init(store: IconStore?) {
        self.store = store
    }

    nonisolated static var cacheDirectory: URL {
        (FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first ?? FileManager.default.temporaryDirectory)
            .appendingPathComponent("app.mayhem.overlay", isDirectory: true)
    }

    static func standard(for content: ContentStore) -> IconCache {
        IconCache(store: IconStore(version: content.dataDragonVersion, cacheDirectory: cacheDirectory))
    }

    /// The icon if it has loaded. Asking also starts loading it.
    func image(_ key: Key?) -> CGImage? {
        guard let key else { return nil }
        if let image = images[key] { return image }
        load(key)
        return nil
    }

    func preload(_ keys: [Key]) {
        keys.forEach(load)
    }

    /// Waits until every requested icon has either loaded or failed; the screenshot flag uses it.
    func settle(_ keys: [Key]) async {
        await withTaskGroup(of: Void.self) { group in
            for key in keys {
                group.addTask { await self.fetch(key) }
            }
        }
    }

    nonisolated static func keys(for content: OverlayContent) -> [Key] {
        ((content.champion?.id).map { [Key.champion($0)] } ?? []) + content.builds.flatMap(\.items).compactMap { $0.id.map(Key.item) }
    }

    private func load(_ key: Key) {
        guard store != nil, !requested.contains(key) else { return }
        Task { await fetch(key) }
    }

    private func fetch(_ key: Key) async {
        guard let store, images[key] == nil else { return }
        requested.insert(key)
        let image: CGImage?
        switch key {
        case .item(let id): image = await store.item(id: id)
        case .champion(let id): image = await store.champion(id: id)
        }
        if let image {
            images[key] = image
        }
    }
}
