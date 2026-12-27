import Foundation

extension WorkspaceProfile {
    /// Automation is a preference of this Mac, never a capability granted by a file.
    var portable: Self {
        var item = self
        item.trigger = .manual
        item.triggerDisplay = ""
        item.triggerDisplayName = ""
        item.launch = false
        item.raise = false
        item.hideOthers = false
        return item
    }
}

/// A deletion marker prevents the next Mac to sync from resurrecting a removed profile.
struct WorkspaceArchive: Codable, Equatable {
    var version = 1
    var profiles = [WorkspaceProfile]()
    var deleted = [String: Date]()

    enum Failure: Error { case unsupported, invalid, tooLarge }

    static func decode(_ data: Data) throws -> Self {
        guard data.count <= 16 * 1024 * 1024 else { throw Failure.tooLarge }
        struct Header: Decodable { let version: Int }
        let decoder = JSONDecoder()
        guard try decoder.decode(Header.self, from: data).version == 1 else { throw Failure.unsupported }
        let value = try decoder.decode(Self.self, from: data)
        guard value.profiles.allSatisfy(\.valid),
              Set(value.profiles.map(\.id)).count == value.profiles.count,
              value.profiles.allSatisfy({ value.deleted[$0.id.uuidString] == nil }) else { throw Failure.invalid }
        return value
    }

    func encoded() throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        let data = try encoder.encode(self)
        guard data.count <= 16 * 1024 * 1024 else { throw Failure.tooLarge }
        return data
    }

    func uniqueName(_ base: String, kind: WorkspaceProfile.Kind, excluding id: UUID? = nil) -> String {
        let names = Set(profiles.filter { $0.kind == kind && $0.id != id }.map { $0.name.lowercased() })
        var name = base, n = 2
        while names.contains(name.lowercased()) {
            name = "\(base) \(n)"
            n += 1
        }
        return name
    }

    mutating func save(_ profile: WorkspaceProfile) {
        var item = profile
        // Changing only local permissions must not revoke them on every other Mac.
        if profiles.first(where: { $0.id == item.id })?.portable != item.portable {
            item.modified = Date()
        }
        item.name = uniqueName(profile.name.trimmingCharacters(in: .whitespacesAndNewlines),
                               kind: item.kind, excluding: item.id)
        deleted[item.id.uuidString] = nil
        if let index = profiles.firstIndex(where: { $0.id == item.id }) { profiles[index] = item }
        else { profiles.append(item) }
    }

    mutating func remove(_ id: UUID) {
        profiles.removeAll { $0.id == id }
        deleted[id.uuidString] = Date()
    }

    /// Keep changes to different profiles independently. Resolve equal names in
    /// stable ID order so two machines eventually show the same command names.
    func merged(with other: Self) -> Self {
        var result = Self()
        result.deleted = deleted.merging(other.deleted, uniquingKeysWith: max)
        let grouped = Dictionary(grouping: profiles + other.profiles, by: \.id)
        for id in grouped.keys.sorted(by: { $0.uuidString < $1.uuidString }) {
            guard var item = grouped[id]?.max(by: { $0.modified < $1.modified }) else { continue }
            if let removed = result.deleted[id.uuidString], removed >= item.modified { continue }
            result.deleted[id.uuidString] = nil
            item.name = result.uniqueName(item.name, kind: item.kind)
            result.profiles.append(item)
        }
        return result
    }

    var portable: Self {
        var copy = self
        copy.profiles = profiles.map(\.portable)
        return copy
    }

    /// Keep a Mac's opt-ins only for the exact revision the user reviewed.
    /// Comparing the entire profile protects against reused IDs and timestamps.
    func mergingSynced(_ incoming: Self) -> Self {
        var result = portable.merged(with: incoming.portable)
        let local = Dictionary(uniqueKeysWithValues: profiles.map { ($0.id, $0) })
        let remote = Dictionary(uniqueKeysWithValues: incoming.profiles.map { ($0.id, $0) })
        for i in result.profiles.indices {
            let item = result.profiles[i]
            guard let trusted = local[item.id], trusted.portable == item else { continue }
            if let other = remote[item.id], other.modified >= trusted.modified, other != item { continue }
            result.profiles[i] = trusted
        }
        return result
    }

    static func read(_ file: URL) throws -> Self {
        let handle = try FileHandle(forReadingFrom: file)
        defer { try? handle.close() }
        return try decode(handle.read(upToCount: 16 * 1024 * 1024 + 1) ?? Data())
    }

    /// Coordinate with Finder/iCloud on a utility queue; never wait for the
    /// cloud provider on the app's event loop. An invalid file is left intact.
    static func sync(_ local: Self, file: URL) throws -> Self {
        let coordinator = NSFileCoordinator()
        var coordinationError: NSError?
        var outcome: Result<Self, Error>?
        coordinator.coordinate(writingItemAt: file, options: .forMerging, error: &coordinationError) { url in
            outcome = Result {
                let exists = FileManager.default.fileExists(atPath: url.path)
                let remote = exists ? try Self.read(url) : Self()
                let merged = local.mergingSynced(remote)
                if !exists || remote != merged.portable {
                    try merged.portable.encoded().write(to: url, options: .atomic)
                }
                return merged
            }
        }
        if let coordinationError { throw coordinationError }
        guard let outcome else { throw Failure.invalid }
        return try outcome.get()
    }
}
