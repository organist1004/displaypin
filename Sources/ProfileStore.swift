import Foundation

final class ProfileStore {
    static let shared = ProfileStore()

    private let fileURL: URL
    private let encoder: JSONEncoder
    private let decoder: JSONDecoder

    private(set) var profiles: [LayoutProfile] = []

    private init() {
        let fm = FileManager.default
        let appSupport = fm.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? fm.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support", isDirectory: true)
        let folder = appSupport.appendingPathComponent("DisplayPin", isDirectory: true)
        let targetURL = folder.appendingPathComponent("profiles.json")
        self.fileURL = targetURL

        // Non-destructively copy legacy v0.1 DisplayLayout profiles if DisplayPin store does not exist yet.
        let legacyURL = appSupport
            .appendingPathComponent("DisplayLayout", isDirectory: true)
            .appendingPathComponent("profiles.json")
        if !fm.fileExists(atPath: targetURL.path), fm.fileExists(atPath: legacyURL.path) {
            try? fm.createDirectory(at: folder, withIntermediateDirectories: true)
            try? fm.copyItem(at: legacyURL, to: targetURL)
        }

        let enc = JSONEncoder()
        enc.outputFormatting = [.prettyPrinted, .sortedKeys]
        enc.dateEncodingStrategy = .iso8601
        self.encoder = enc

        let dec = JSONDecoder()
        dec.dateDecodingStrategy = .iso8601
        self.decoder = dec

        load()
    }

    var storagePath: String {
        fileURL.path
    }

    func load() {
        guard FileManager.default.fileExists(atPath: fileURL.path) else {
            profiles = []
            return
        }
        do {
            let data = try Data(contentsOf: fileURL)
            let doc = try decoder.decode(ProfileStoreDocument.self, from: data)
            profiles = doc.profiles.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
        } catch {
            profiles = []
        }
    }

    @discardableResult
    func upsert(_ profile: LayoutProfile) throws -> LayoutProfile {
        if let idx = profiles.firstIndex(where: { $0.id == profile.id }) {
            profiles[idx] = profile
        } else if let idx = profiles.firstIndex(where: { $0.name.caseInsensitiveCompare(profile.name) == .orderedSame }) {
            let updated = LayoutProfile(
                id: profiles[idx].id,
                name: profile.name,
                createdAt: profiles[idx].createdAt,
                updatedAt: Date(),
                displays: profile.displays
            )
            profiles[idx] = updated
            try persist()
            return updated
        } else {
            profiles.append(profile)
        }
        profiles.sort { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
        try persist()
        return profile
    }

    func rename(id: UUID, newName: String) throws {
        let trimmed = newName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, let idx = profiles.firstIndex(where: { $0.id == id }) else {
            return
        }
        profiles[idx].name = trimmed
        profiles[idx].updatedAt = Date()
        profiles.sort { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
        try persist()
    }

    func delete(id: UUID) throws {
        profiles.removeAll { $0.id == id }
        try persist()
    }

    private func persist() throws {
        let folder = fileURL.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let doc = ProfileStoreDocument(schemaVersion: 1, profiles: profiles)
        let data = try encoder.encode(doc)
        try data.write(to: fileURL, options: [.atomic])
    }
}
