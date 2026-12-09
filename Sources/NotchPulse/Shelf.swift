import AppKit
import SwiftUI
import UniformTypeIdentifiers

/// Files parked on the notch. Stores references (bookmarks), never copies.
@MainActor
final class ShelfStore: ObservableObject {
    struct Item: Identifiable, Equatable {
        let id = UUID()
        let url: URL
        static func == (a: Item, b: Item) -> Bool { a.url == b.url }
    }

    @Published private(set) var items: [Item] = []
    private static let key = "shelfBookmarks"

    init() {
        let datas = UserDefaults.standard.array(forKey: Self.key) as? [Data] ?? []
        items = datas.compactMap { data in
            var stale = false
            guard let url = try? URL(resolvingBookmarkData: data, options: [.withoutUI], bookmarkDataIsStale: &stale),
                  FileManager.default.fileExists(atPath: url.path)
            else { return nil }
            return Item(url: url)
        }
    }

    func add(_ urls: [URL]) {
        for url in urls where !items.contains(where: { $0.url == url }) {
            items.append(Item(url: url))
        }
        save()
    }

    func remove(_ item: Item) {
        items.removeAll { $0.id == item.id }
        save()
    }

    func clear() {
        items.removeAll()
        save()
    }

    private func save() {
        let datas = items.compactMap { try? $0.url.bookmarkData() }
        UserDefaults.standard.set(datas, forKey: Self.key)
    }

    /// Loads file URLs from dropped item providers.
    nonisolated static func loadURLs(from providers: [NSItemProvider], completion: @escaping @MainActor ([URL]) -> Void) {
        let group = DispatchGroup()
        let lock = NSLock()
        var urls: [URL] = []
        for p in providers where p.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier) {
            group.enter()
            _ = p.loadObject(ofClass: URL.self) { url, _ in
                if let url, url.isFileURL {
                    lock.lock(); urls.append(url); lock.unlock()
                }
                group.leave()
            }
        }
        group.notify(queue: .main) {
            MainActor.assumeIsolated { completion(urls) }
        }
    }
}
