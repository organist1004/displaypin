import Foundation

struct DisplaySnapshot: Codable, Equatable {
    let signature: DisplaySignature
    let originX: Int32
    let originY: Int32
    let pixelWidth: Int
    let pixelHeight: Int
    let rotationDegrees: Double
    let isMain: Bool
    let mirrorMasterSignature: DisplaySignature?
    let backingScaleFactor: Double
}

struct LayoutProfile: Codable, Identifiable, Equatable {
    let id: UUID
    var name: String
    let createdAt: Date
    var updatedAt: Date
    var displays: [DisplaySnapshot]
}

struct ProfileStoreDocument: Codable {
    var schemaVersion: Int
    var profiles: [LayoutProfile]

    init(schemaVersion: Int = 1, profiles: [LayoutProfile] = []) {
        self.schemaVersion = schemaVersion
        self.profiles = profiles
    }
}
