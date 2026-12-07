import AVFoundation
import Foundation

/// Dossiers de samples ajoutés une fois (signets à portée de sécurité), parcours, favoris et préécoute.
final class SampleBrowser: ObservableObject {
    struct Root: Codable, Identifiable, Equatable {
        let id: UUID
        var name: String
        var bookmark: Data
    }

    struct Fav: Codable, Hashable {
        let root: UUID
        let path: String
    }

    struct Entry: Identifiable, Equatable {
        let path: String      // relatif à la racine
        let name: String
        let isDir: Bool
        var id: String { path }
    }

    static let audioExtensions: Set<String> = ["wav", "wave", "aif", "aiff", "aifc", "caf", "mp3", "m4a", "aac", "flac"]

    @Published private(set) var roots: [Root] = []
    @Published private(set) var favs: [Fav] = []
    @Published private(set) var previewing: String?

    private var opened: [UUID: URL] = [:]
    private var player: AVAudioPlayer?
    private var durations: [String: Double] = [:]

    init() {
        let d = UserDefaults.standard
        if let data = d.data(forKey: "browserRoots"), let r = try? JSONDecoder().decode([Root].self, from: data) { roots = r }
        if let data = d.data(forKey: "browserFavs"), let f = try? JSONDecoder().decode([Fav].self, from: data) { favs = f }
    }

    private func persist() {
        let d = UserDefaults.standard
        d.set(try? JSONEncoder().encode(roots), forKey: "browserRoots")
        d.set(try? JSONEncoder().encode(favs), forKey: "browserFavs")
    }

    // MARK: dossiers

    @discardableResult
    func addRoot(_ url: URL) -> UUID? {
        let scoped = url.startAccessingSecurityScopedResource()
        guard let bookmark = try? url.bookmarkData(options: [], includingResourceValuesForKeys: nil, relativeTo: nil) else {
            if scoped { url.stopAccessingSecurityScopedResource() }
            Log.write("Dossier refusé : \(url.path)")
            return nil
        }
        if let existing = roots.first(where: { resolve($0)?.standardizedFileURL == url.standardizedFileURL }) {
            if scoped { url.stopAccessingSecurityScopedResource() }
            return existing.id
        }
        let root = Root(id: UUID(), name: url.lastPathComponent, bookmark: bookmark)
        roots.append(root)
        opened[root.id] = url  // l'accès reste ouvert tant que l'appli tourne
        persist()
        return root.id
    }

    func removeRoot(_ id: UUID) {
        if let url = opened.removeValue(forKey: id) { url.stopAccessingSecurityScopedResource() }
        roots.removeAll { $0.id == id }
        favs.removeAll { $0.root == id }
        persist()
    }

    func rootName(_ id: UUID) -> String { roots.first { $0.id == id }?.name ?? "?" }

    private func resolve(_ root: Root) -> URL? { opened[root.id] }

    /// URL du dossier racine, accès ouvert (signet résolu au premier usage).
    func rootURL(_ id: UUID) -> URL? {
        if let url = opened[id] { return url }
        guard let i = roots.firstIndex(where: { $0.id == id }) else { return nil }
        var stale = false
        guard let url = try? URL(resolvingBookmarkData: roots[i].bookmark, options: [], relativeTo: nil,
                                 bookmarkDataIsStale: &stale) else {
            Log.write("Dossier introuvable : \(roots[i].name)")
            return nil
        }
        _ = url.startAccessingSecurityScopedResource()
        if stale, let fresh = try? url.bookmarkData(options: [], includingResourceValuesForKeys: nil, relativeTo: nil) {
            roots[i].bookmark = fresh
            persist()
        }
        opened[id] = url
        return url
    }

    func fileURL(root: UUID, path: String) -> URL? {
        rootURL(root)?.appendingPathComponent(path)
    }

    /// Contenu d'un dossier : sous-dossiers puis fichiers audio, triés comme dans Fichiers.
    func list(root: UUID, dir: String) -> [Entry] {
        guard let base = rootURL(root) else { return [] }
        let url = dir.isEmpty ? base : base.appendingPathComponent(dir, isDirectory: true)
        let keys: [URLResourceKey] = [.isDirectoryKey]
        guard let items = try? FileManager.default.contentsOfDirectory(at: url, includingPropertiesForKeys: keys,
                                                                       options: [.skipsHiddenFiles]) else { return [] }
        var dirs: [Entry] = [], files: [Entry] = []
        for item in items {
            let name = item.lastPathComponent
            let rel = dir.isEmpty ? name : dir + "/" + name
            if (try? item.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true {
                dirs.append(Entry(path: rel, name: name, isDir: true))
            } else if Self.audioExtensions.contains(item.pathExtension.lowercased()) {
                files.append(Entry(path: rel, name: name, isDir: false))
            }
        }
        let order: (Entry, Entry) -> Bool = { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
        return dirs.sorted(by: order) + files.sorted(by: order)
    }

    /// Fichiers audio du même dossier, pour ◀ ▶.
    func siblings(root: UUID, path: String) -> [String] {
        let dir = (path as NSString).deletingLastPathComponent
        return list(root: root, dir: dir).filter { !$0.isDir }.map(\.path)
    }

    func duration(root: UUID, path: String) -> Double? {
        let key = root.uuidString + "/" + path
        if let d = durations[key] { return d }
        guard let url = fileURL(root: root, path: path), let f = try? AVAudioFile(forReading: url) else { return nil }
        let d = Double(f.length) / f.processingFormat.sampleRate
        durations[key] = d
        return d
    }

    // MARK: favoris

    func isFav(root: UUID, path: String) -> Bool { favs.contains(Fav(root: root, path: path)) }

    func toggleFav(root: UUID, path: String) {
        let f = Fav(root: root, path: path)
        if let i = favs.firstIndex(of: f) { favs.remove(at: i) } else { favs.append(f) }
        persist()
    }

    // MARK: préécoute

    func preview(root: UUID, path: String) {
        stopPreview()
        guard let url = fileURL(root: root, path: path), let p = try? AVAudioPlayer(contentsOf: url) else { return }
        player = p
        p.play()
        previewing = root.uuidString + "/" + path
    }

    func stopPreview() {
        player?.stop()
        player = nil
        previewing = nil
    }
}
