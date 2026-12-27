import AppKit
import AVFoundation
import UniformTypeIdentifiers

@MainActor
enum WallpaperFiles {
    static func choose() -> [URL] {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = true
        panel.allowsMultipleSelection = true
        panel.allowedContentTypes = [.movie, .gif, .zip, .folder, UTType(filenameExtension: "paneowallpaper") ?? .data]
        panel.message = paneText("Choose videos, GIFs or a scene folder or archive.",
                                 "Выберите видео, GIF, папку или архив сцены.")
        return panel.runModal() == .OK ? panel.urls : []
    }

    nonisolated static func sources(_ file: URL) throws -> [WallpaperItem] {
        let properties = try file.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey])
        guard properties.isDirectory == true,
              !FileManager.default.fileExists(atPath: file.appendingPathComponent("manifest.json").path)
        else { return [try load(file)] }
        guard properties.isSymbolicLink != true else { throw WallpaperError.unsupported }
        let keys: [URLResourceKey] = [.isRegularFileKey, .isSymbolicLinkKey]
        let urls = try FileManager.default.contentsOfDirectory(at: file, includingPropertiesForKeys: keys, options: [.skipsHiddenFiles])
        let media = urls.sorted { $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending }
            .compactMap { url -> WallpaperItem? in
                guard let info = try? url.resourceValues(forKeys: Set(keys)), info.isRegularFile == true, info.isSymbolicLink != true
                else { return nil }
                return try? WallpaperItem.load(url)
            }
        guard !media.isEmpty else { throw WallpaperError.unsupported }
        return media
    }

    nonisolated static func load(_ file: URL) throws -> WallpaperItem {
        let isArchive = ["paneowallpaper", "zip"].contains(file.pathExtension.lowercased())
        if isArchive, try file.resourceValues(forKeys: [.isDirectoryKey]).isDirectory != true {
            let contents = try SceneArchive(url: file).contents()
            let directory = try FileManager.default.url(for: .applicationSupportDirectory, in: .userDomainMask,
                                                         appropriateFor: nil, create: true).appendingPathComponent(Bundle.main.bundleIdentifier ?? "Paneo").appendingPathComponent("Scenes")
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            let root = try ScenePackage.create(files: contents, named: UUID().uuidString, in: directory)
            return try WallpaperItem.load(root)
        }
        return try WallpaperItem.load(file)
    }

    static func copyScene(from url: URL) throws -> WallpaperItem? {
        let panel = NSSavePanel()
        panel.title = paneText("Create editable scene folder", "Создать папку для редактирования")
        panel.nameFieldStringValue = paneText("My scene", "Моя сцена")
        panel.canCreateDirectories = true
        guard panel.runModal() == .OK, let destination = panel.url else { return nil }
        let root = try ScenePackage(url).duplicate(in: destination.deletingLastPathComponent(), name: destination.lastPathComponent)
        return try WallpaperItem.load(root)
    }

    static func edit(_ item: WallpaperItem, file: String = "scene.js") throws {
        let root = item.url
        guard !item.example, item.kind == .scene else { throw WallpaperError.invalidPackage }
        let source = root.appendingPathComponent(file)
        let workspace = NSWorkspace.shared
        let editors = ["com.microsoft.VSCode", "com.todesktop.230313mzl4w4u92", "com.sublimetext.4", "com.apple.TextEdit"]
        guard let editor = editors.lazy.compactMap({ workspace.urlForApplication(withBundleIdentifier: $0) }).first else {
            workspace.activateFileViewerSelecting([source])
            return
        }
        workspace.open([source], withApplicationAt: editor, configuration: NSWorkspace.OpenConfiguration()) { _, error in
            if error != nil { DispatchQueue.main.async { NSWorkspace.shared.activateFileViewerSelecting([source]) } }
        }
    }

    static func copyInstructions() throws {
        let name = paneText("Agent.en.md", "Agent.ru.md")
        let instructions = try String(contentsOf: WallpaperItem.resources.appendingPathComponent(name), encoding: .utf8)
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(instructions, forType: .string)
    }

    nonisolated static func poster(_ item: WallpaperItem) async -> CGImage? {
        switch item.kind {
        case .scene, .gif:
            let source: CGImageSource?
            if item.kind == .scene {
                guard let data = try? ScenePackage(item.url).preview else { return nil }
                source = CGImageSourceCreateWithData(data as CFData, nil)
            } else {
                source = CGImageSourceCreateWithURL(item.url as CFURL, nil)
            }
            guard let source else { return nil }
            let options: [CFString: Any] = [kCGImageSourceCreateThumbnailFromImageAlways: true,
                                            kCGImageSourceThumbnailMaxPixelSize: 220,
                                            kCGImageSourceCreateThumbnailWithTransform: true]
            return CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary)
        case .video:
            let generator = AVAssetImageGenerator(asset: AVURLAsset(url: item.url))
            generator.appliesPreferredTrackTransform = true
            generator.maximumSize = CGSize(width: 220, height: 140)
            return try? await generator.image(at: CMTime(seconds: item.settings.start, preferredTimescale: 600)).image
        }
    }
}
