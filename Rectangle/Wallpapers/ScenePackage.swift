import AppKit
import ImageIO
import UniformTypeIdentifiers

enum SceneValue: Codable, Equatable {
    case number(Double), boolean(Bool), color(String)

    init(from decoder: Decoder) throws {
        let value = try decoder.singleValueContainer()
        if let n = try? value.decode(Double.self) { self = .number(n) }
        else if let b = try? value.decode(Bool.self) { self = .boolean(b) }
        else { self = .color(try value.decode(String.self)) }
    }

    func encode(to encoder: Encoder) throws {
        var value = encoder.singleValueContainer()
        switch self {
        case .number(let n): try value.encode(n)
        case .boolean(let b): try value.encode(b)
        case .color(let c): try value.encode(c)
        }
    }
}

struct SceneParameter: Codable, Identifiable {
    enum Kind: String, Codable { case number, boolean, color }
    let id: String
    let label: String
    let labelRu: String?
    let type: Kind
    let min: Double?, max: Double?, step: Double?
    let `default`: SceneValue

    var title: String { paneText(label, labelRu ?? label) }
    var valid: Bool {
        guard id.range(of: "^[a-zA-Z][a-zA-Z0-9_]{0,31}$", options: .regularExpression) != nil,
              !["constructor", "prototype", "__proto__"].contains(id),
              (1...80).contains(label.count), (labelRu?.count ?? 0) <= 80 else { return false }
        if type == .number {
            guard let min, let max, let step, min >= -1e6, max <= 1e6, min < max, step > 0 else { return false }
        }
        return accepts(self.default)
    }

    func accepts(_ value: SceneValue) -> Bool {
        switch (type, value) {
        case (.boolean, .boolean): return true
        case (.color, .color(let c)): return c.count == 7 && c.first == "#" && c.dropFirst().allSatisfy(\.isHexDigit)
        case (.number, .number(let n)): return n >= (min ?? 0) && n <= (max ?? 0)
        default: return false
        }
    }
}

struct SceneManifest: Codable {
    let schemaVersion: Int
    var id: String, name: String, nameRu: String?
    let description: String?, descriptionRu: String?
    let entry: String, preview: String
    let parameters: [SceneParameter]
    var subtitle: String { paneText(description ?? "", descriptionRu ?? description ?? "") }

    var valid: Bool {
        schemaVersion == 1 && id.range(of: "^[a-z][a-z0-9._-]{0,63}$", options: .regularExpression) != nil
            && (1...80).contains(name.count) && (nameRu?.count ?? 0) <= 80
            && (description?.count ?? 0) <= 512 && (descriptionRu?.count ?? 0) <= 512
            && entry == "scene.js" && preview == "preview.png" && parameters.count <= 32
            && Set(parameters.map(\.id)).count == parameters.count && parameters.allSatisfy(\.valid)
    }

    // Reconcile edits in the external editor with saved values from an older manifest.
    func values(_ saved: [String: SceneValue]) -> [String: SceneValue] {
        var output = [String: SceneValue]()
        for param in parameters {
            if let value = saved[param.id], param.accepts(value) { output[param.id] = value }
            else { output[param.id] = param.default }
        }
        return output
    }
}

struct ScenePackage {
    let manifest: SceneManifest
    let source: String
    let preview: Data
    let manifestBytes: Data

    static let limits = ["manifest.json": 65536, "scene.js": 524288, "preview.png": 2097152]

    init(_ url: URL) throws {
        guard url.isFileURL, try url.resourceValues(forKeys: [.isSymbolicLinkKey]).isSymbolicLink != true
        else { throw WallpaperError.invalidPackage }
        let files = try FileManager.default.contentsOfDirectory(at: url, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles])
        guard Set(files.map(\.lastPathComponent)) == Set(Self.limits.keys) else { throw WallpaperError.invalidPackage }
        func read(_ name: String) throws -> Data {
            try Self.read(url.appendingPathComponent(name), limit: Self.limits[name] ?? 0)
        }
        try self.init(manifest: read("manifest.json"), script: read("scene.js"), poster: read("preview.png"))
    }

    init(manifest bytes: Data, script: Data, poster: Data) throws {
        guard bytes.count <= 65536, script.count <= 524288, poster.count <= 2097152 else {
            throw WallpaperError.invalidPackage
        }
        manifestBytes = bytes
        manifest = try JSONDecoder().decode(SceneManifest.self, from: bytes)
        preview = poster
        guard manifest.valid, let text = String(data: script, encoding: .utf8), !text.isEmpty, !text.contains("\0"),
              let image = CGImageSourceCreateWithData(preview as CFData, nil), CGImageSourceGetType(image) as String? == UTType.png.identifier,
              let info = CGImageSourceCopyPropertiesAtIndex(image, 0, nil) as? [CFString: Any],
              let w = info[kCGImagePropertyPixelWidth] as? Int, let h = info[kCGImagePropertyPixelHeight] as? Int,
              (1...2048).contains(w), (1...2048).contains(h) else { throw WallpaperError.invalidPackage }
        source = text
    }

    static func read(_ url: URL, limit: Int) throws -> Data {
        let metadata = try url.resourceValues(forKeys: [.isSymbolicLinkKey, .isRegularFileKey, .fileSizeKey])
        guard url.isFileURL, metadata.isSymbolicLink != true, metadata.isRegularFile == true,
              let length = metadata.fileSize, length > 0, length <= limit else { throw WallpaperError.invalidPackage }
        let file = try FileHandle(forReadingFrom: url)
        defer { try? file.close() }
        guard let data = try file.read(upToCount: limit + 1), data.count == length else { throw WallpaperError.invalidPackage }
        return data
    }

    static func create(files: [String: Data], named name: String, in directory: URL) throws -> URL {
        let root = directory.appendingPathComponent(name, isDirectory: true)
        guard Set(files.keys) == Set(limits.keys), name == root.lastPathComponent, !["", ".", ".."].contains(name)
        else { throw WallpaperError.invalidPackage }
        let manager = FileManager.default
        try manager.createDirectory(at: root, withIntermediateDirectories: false)
        do {
            for (file, data) in files { try data.write(to: root.appendingPathComponent(file), options: .withoutOverwriting) }
            _ = try ScenePackage(root)
            return root
        } catch {
            try? manager.removeItem(at: root)
            throw error
        }
    }

    func duplicate(in directory: URL, name: String) throws -> URL {
        var copy = manifest
        copy.id = "local." + UUID().uuidString.lowercased()
        copy.name = name
        copy.nameRu = nil
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        return try Self.create(files: ["manifest.json": encoder.encode(copy), "scene.js": Data(source.utf8), "preview.png": preview],
                               named: name, in: directory)
    }
}
