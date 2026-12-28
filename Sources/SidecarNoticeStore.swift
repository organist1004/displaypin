import Foundation

/// Tracks session-level and persistent ("Don't Show Again") dismissal state for the
/// Sidecar guidance soft banner (Row 127).
///
/// Device identity key fallback chain:
/// 1. Persistent display UUID (`CGDisplayCreateUUIDFromDisplayID`) — preferred across ports/reboots.
/// 2. Hardware composite key (`vendor:model:serial`) when `serialNumber != 0`.
/// 3. Name composite (`vendor:model:name:<localizedName>`) when localizedName is non-empty.
/// 4. Runtime `displayID:<id>` fallback if none of the above are available.
final class SidecarNoticeStore {
    static let shared = SidecarNoticeStore()

    private let userDefaults: UserDefaults
    private let mutedKeysStorageKey = "com.sulhee.displaypin.sidecar_notice_muted_keys"
    private var dismissedForSession = Set<String>()

    init(userDefaults: UserDefaults = .standard) {
        self.userDefaults = userDefaults
    }

    static func deviceKey(for display: ActiveDisplay) -> String {
        let sig = display.signature
        if let uuid = sig.persistentUUID?.trimmingCharacters(in: .whitespacesAndNewlines), !uuid.isEmpty {
            return "uuid:\(uuid)"
        }
        if sig.serialNumber != 0 {
            return "hw:\(sig.vendorNumber):\(sig.modelNumber):\(sig.serialNumber)"
        }
        let name = sig.localizedName.trimmingCharacters(in: .whitespacesAndNewlines)
        if !name.isEmpty {
            return "name:\(sig.vendorNumber):\(sig.modelNumber):\(name)"
        }
        return "displayID:\(display.displayID)"
    }

    var mutedKeys: Set<String> {
        Set(userDefaults.stringArray(forKey: mutedKeysStorageKey) ?? [])
    }

    /// Returns excluded Sidecar displays that should currently show the soft banner.
    /// Quiet by default: returns empty when no excluded Sidecar display is connected
    /// or all connected Sidecar displays were dismissed for this session / permanently.
    func pendingSidecarDisplays(from excludedDisplays: [ActiveDisplay]) -> [ActiveDisplay] {
        let muted = mutedKeys
        return excludedDisplays.filter { display in
            guard display.isSidecar else { return false }
            let key = Self.deviceKey(for: display)
            return !dismissedForSession.contains(key) && !muted.contains(key)
        }
    }

    func dismissForSession(_ displays: [ActiveDisplay]) {
        for display in displays {
            dismissedForSession.insert(Self.deviceKey(for: display))
        }
    }

    func mutePermanently(_ displays: [ActiveDisplay]) {
        var muted = mutedKeys
        for display in displays {
            let key = Self.deviceKey(for: display)
            muted.insert(key)
            dismissedForSession.insert(key)
        }
        userDefaults.set(Array(muted), forKey: mutedKeysStorageKey)
    }

    func resetAllDismissals() {
        dismissedForSession.removeAll()
        userDefaults.removeObject(forKey: mutedKeysStorageKey)
    }
}
