import AppKit

/// Watch both the files and their directory. Editors may write in place or
/// atomically swap a temporary file into place, invalidating a file descriptor.
@MainActor
final class SceneWatcher {
    private var sources = [DispatchSourceFileSystemObject]()
    private var pending: DispatchWorkItem?
    private var directory: URL?
    private var changed: (() -> Void)?

    func watch(_ url: URL?, changed: @escaping () -> Void) {
        self.changed = changed
        guard url != directory else { return }
        stop()
        guard let url else { return }
        directory = url
        for path in [url] + ScenePackage.limits.keys.map({ url.appendingPathComponent($0) }) {
            let descriptor = open(path.path, O_EVTONLY | O_NOFOLLOW)
            guard descriptor >= 0 else { continue }
            let source = DispatchSource.makeFileSystemObjectSource(fileDescriptor: descriptor,
                eventMask: [.write, .rename, .delete, .extend, .revoke], queue: .main)
            source.setCancelHandler { close(descriptor) }
            source.setEventHandler { [weak self] in self?.debounce() }
            source.resume()
            sources.append(source)
        }
    }

    private func debounce() {
        pending?.cancel()
        let next = DispatchWorkItem { [weak self] in
            guard let self, let directory = self.directory, let changed = self.changed else { return }
            self.stop()
            self.watch(directory, changed: changed)
            changed()
        }
        pending = next
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4, execute: next)
    }

    func stop() {
        directory = nil
        pending?.cancel()
        for source in sources { source.cancel() }
        sources.removeAll()
    }
}

/// Only a package that produced a complete frame can become a recovery point.
/// Retain the prior version too, so reverting a valid (but unwanted) edit works.
actor SceneHistory {
    struct Version: Codable, Equatable {
        let manifest: Data, script: Data, poster: Data

        init(_ package: ScenePackage) {
            manifest = package.manifestBytes
            script = Data(package.source.utf8)
            poster = package.preview
        }

        func files() throws -> [String: Data] {
            _ = try ScenePackage(manifest: manifest, script: script, poster: poster)
            return ["manifest.json": manifest, "scene.js": script, "preview.png": poster]
        }
    }

    struct Pair: Codable {
        let last: Version
        let previous: Version?
    }

    static let shared = SceneHistory(folder: URL.applicationSupportDirectory
        .appendingPathComponent(Bundle.main.bundleIdentifier ?? "Paneo")
        .appendingPathComponent("SceneHistory"))
    private let folder: URL

    init(folder: URL) { self.folder = folder }

    private func url(_ id: UUID) -> URL { folder.appendingPathComponent(id.uuidString + ".json") }

    private func versions(_ id: UUID) -> Pair? {
        guard let data = try? ScenePackage.read(url(id), limit: 9 * 1024 * 1024) else { return nil }
        return try? JSONDecoder().decode(Pair.self, from: data)
    }

    func record(_ package: ScenePackage, for id: UUID) throws {
        let value = Version(package)
        let previous = versions(id)
        guard previous?.last != value else { return }
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let data = try JSONEncoder().encode(Pair(last: value, previous: previous?.last))
        try data.write(to: url(id), options: .atomic)
    }

    func forget(_ id: UUID) { try? FileManager.default.removeItem(at: url(id)) }

    func restore(_ item: WallpaperItem) throws -> URL {
        let root = item.url
        let manager = FileManager.default
        guard item.kind == .scene, !item.example, root.isFileURL,
              try root.resourceValues(forKeys: [.isSymbolicLinkKey]).isSymbolicLink != true,
              let history = versions(item.id) else { throw WallpaperError.invalidPackage }
        let current = try? Version(ScenePackage(root))
        guard let saved = current == history.last ? history.previous : history.last else {
            throw NSError(domain: "Paneo.SceneHistory", code: 1, userInfo: [NSLocalizedDescriptionKey:
                paneText("This is already the last working version.", "Уже используется последняя рабочая версия.")])
        }
        let files = try saved.files()
        let backup = folder.appendingPathComponent("Backups").appendingPathComponent(UUID().uuidString)
        try manager.createDirectory(at: backup, withIntermediateDirectories: true)
        // Back up all affected files before touching a single original, even if
        // the editor has left an empty or malformed manifest on disk.
        for name in files.keys {
            let source = root.appendingPathComponent(name)
            guard manager.fileExists(atPath: source.path) else { continue }
            let info = try source.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey])
            guard info.isSymbolicLink != true, info.isRegularFile == true, (info.fileSize ?? 0) <= 4 * 1024 * 1024
            else { throw WallpaperError.invalidPackage }
            try manager.copyItem(at: source, to: backup.appendingPathComponent(name))
        }
        for (name, data) in files {
            try data.write(to: root.appendingPathComponent(name), options: .atomic)
        }
        return backup
    }
}
