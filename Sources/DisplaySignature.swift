import AppKit
import CoreGraphics
import Foundation

/// Known third-party virtual / USB display app signatures used for auto-branching Sidecar handling.
enum ThirdPartyDisplayDetector {
    struct KnownApp {
        let label: String
        let bundleIDPrefixes: [String]
        let processKeywords: [String]
    }

    static let knownApps: [KnownApp] = [
        KnownApp(
            label: "OpenDisplay",
            bundleIDPrefixes: ["com.opendisplay", "app.opendisplay", "io.opendisplay"],
            processKeywords: ["opendisplay"]
        ),
        KnownApp(
            label: "BetterDisplay",
            bundleIDPrefixes: ["pro.betterdisplay", "me.waydabber.betterdisplay", "com.betterdisplay"],
            processKeywords: ["betterdisplay", "betterdummy"]
        ),
        KnownApp(
            label: "Duet Display",
            bundleIDPrefixes: ["com.kairos.duet", "com.duetdisplay"],
            processKeywords: ["duet display", "duet"]
        ),
        KnownApp(
            label: "Luna Display",
            bundleIDPrefixes: ["com.astropad.luna", "com.astrohq.luna"],
            processKeywords: ["luna display", "lunadisplay"]
        ),
        KnownApp(
            label: "DisplayLink",
            bundleIDPrefixes: ["com.displaylink"],
            processKeywords: ["displaylink"]
        ),
        KnownApp(
            label: "DeskPad",
            bundleIDPrefixes: ["com.stengo.deskpad"],
            processKeywords: ["deskpad"]
        )
    ]

    static let virtualDisplayKeywords: [String] = [
        "opendisplay",
        "betterdisplay",
        "duet",
        "luna",
        "displaylink",
        "deskpad",
        "dummy"
    ]

    /// Checks running GUI/agent apps via NSWorkspace and returns the first matched app label.
    static func detectRunningApp(
        runningApps: [(bundleID: String?, localizedName: String?)]
    ) -> String? {
        for app in runningApps {
            let bid = (app.bundleID ?? "").lowercased()
            let name = (app.localizedName ?? "").lowercased()

            for known in knownApps {
                if !bid.isEmpty && known.bundleIDPrefixes.contains(where: { bid.hasPrefix($0) }) {
                    return known.label
                }
                if !name.isEmpty && known.processKeywords.contains(where: { name == $0 || name.contains($0) }) {
                    return known.label
                }
            }
        }
        return nil
    }

    /// Checks live running applications via NSWorkspace.
    static func detectRunningAppFromSystem() -> String? {
        let apps = NSWorkspace.shared.runningApplications.map {
            (bundleID: $0.bundleIdentifier, localizedName: $0.localizedName)
        }
        return detectRunningApp(runningApps: apps)
    }

    /// Checks active display names for known third-party virtual display markers.
    /// Returns the concise app label when matched (e.g. "OpenDisplay"), otherwise the display name.
    static func detectActiveVirtualDisplay(localizedNames: [String]) -> String? {
        for name in localizedNames {
            let lower = name.lowercased()
            for known in knownApps {
                if known.processKeywords.contains(where: { lower.contains($0) }) {
                    return known.label
                }
            }
            if lower.contains("dummy") {
                return name
            }
        }
        return nil
    }
}

/// Auto-branching Sidecar policy (Row 99 final design):
/// - If a third-party display app or virtual display is active -> exclude Sidecar displays.
/// - Otherwise -> keep Sidecar displays included in profiles.
struct SidecarPolicyStatus: Equatable {
    let shouldExcludeSidecar: Bool
    let reason: String?

    var hasThirdPartyDisplayApp: Bool { shouldExcludeSidecar }

    static func evaluate(
        runningAppLabel: String?,
        activeDisplayNames: [String]
    ) -> SidecarPolicyStatus {
        if let app = runningAppLabel, !app.isEmpty {
            return SidecarPolicyStatus(shouldExcludeSidecar: true, reason: app)
        }
        if let vDisplay = ThirdPartyDisplayDetector.detectActiveVirtualDisplay(localizedNames: activeDisplayNames) {
            return SidecarPolicyStatus(shouldExcludeSidecar: true, reason: vDisplay)
        }
        return SidecarPolicyStatus(shouldExcludeSidecar: false, reason: nil)
    }

    static func evaluateLive(activeDisplayNames: [String]) -> SidecarPolicyStatus {
        let appLabel = ThirdPartyDisplayDetector.detectRunningAppFromSystem()
        return evaluate(runningAppLabel: appLabel, activeDisplayNames: activeDisplayNames)
    }
}

/// Hardware- and system-level identity for a physical or virtual display.
/// No display serials or resolutions are hardcoded anywhere in this app.
struct DisplaySignature: Codable, Equatable, Hashable {
    let vendorNumber: UInt32
    let modelNumber: UInt32
    let serialNumber: UInt32
    let unitNumber: UInt32
    let localizedName: String
    /// Persistent UUID string returned by CGDisplayCreateUUIDFromDisplayID when available.
    /// Useful for distinguishing virtual / OpenDisplay screens whose serial number is 0 or shared.
    let persistentUUID: String?
    /// Indicates likely virtual/tablet display (heuristic only; never overrides UUID or unique hardware keys).
    let isLikelyVirtual: Bool
    /// True when the display was identified as an Apple Sidecar display at capture time.
    /// Optional for backward compatibility with v0.1.4 and earlier profiles.json files.
    let isSidecar: Bool?

    init(
        vendorNumber: UInt32,
        modelNumber: UInt32,
        serialNumber: UInt32,
        unitNumber: UInt32,
        localizedName: String,
        persistentUUID: String?,
        isLikelyVirtual: Bool,
        isSidecar: Bool? = nil
    ) {
        self.vendorNumber = vendorNumber
        self.modelNumber = modelNumber
        self.serialNumber = serialNumber
        self.unitNumber = unitNumber
        self.localizedName = localizedName
        self.persistentUUID = persistentUUID
        self.isLikelyVirtual = isLikelyVirtual
        self.isSidecar = isSidecar
    }

    var shortLabel: String {
        let trimmed = localizedName.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? "Display" : trimmed
    }

    /// Apple EDID display vendor IDs observed on Apple-managed displays / Sidecar.
    static let appleDisplayVendorIDs: Set<UInt32> = [0x0610, 0x05AC]

    /// OpenDisplay virtual display EDID vendor ID confirmed on macOS live hardware (Row 105: 20547 / 0x5043).
    static let openDisplayVendorIDs: Set<UInt32> = [20547]

    /// Identifies OpenDisplay-provided iPad virtual displays (e.g.,
    /// "OpenDisplay — 윤재원의 iPad Pro 12.9(M1)" / "OpenDisplay — iPad", vendor 20547).
    /// Never matches Mac built-in screens or physical external monitors.
    static func isOpenDisplayIPad(
        vendorNumber: UInt32,
        localizedName: String,
        isBuiltin: Bool
    ) -> Bool {
        if isBuiltin {
            return false
        }
        let lowerName = localizedName.lowercased()
        if openDisplayVendorIDs.contains(vendorNumber) {
            return true
        }
        if lowerName.contains("opendisplay") && lowerName.contains("ipad") {
            return true
        }
        return false
    }

    /// Safe multi-signal Sidecar detector.
    /// Explicitly rejects built-in panels, third-party virtual displays (OpenDisplay / BetterDisplay /
    /// Duet / Luna / DisplayLink / DeskPad / Dummy), and physical external monitors.
    static func isSidecarDisplay(
        vendorNumber: UInt32,
        modelNumber _: UInt32,
        localizedName: String,
        isBuiltin: Bool
    ) -> Bool {
        if isBuiltin {
            return false
        }

        let lowerName = localizedName.lowercased()

        // Explicit anti-false-positive guard for third-party virtual monitors.
        if ThirdPartyDisplayDetector.virtualDisplayKeywords.contains(where: { lowerName.contains($0) }) {
            return false
        }

        // Direct Sidecar name match.
        if lowerName.contains("sidecar") {
            return true
        }

        // Apple-vendor + iPad display name match (covers localized names like "iPad Pro", "재원의 iPad").
        if appleDisplayVendorIDs.contains(vendorNumber) && lowerName.contains("ipad") {
            return true
        }

        return false
    }

    /// Convenience helper using a live CGDirectDisplayID.
    static func isSidecarDisplay(displayID: CGDirectDisplayID, localizedName: String) -> Bool {
        let isBuiltin = CGDisplayIsBuiltin(displayID) != 0
        let vendor = CGDisplayVendorNumber(displayID)
        let model = CGDisplayModelNumber(displayID)
        return isSidecarDisplay(
            vendorNumber: vendor,
            modelNumber: model,
            localizedName: localizedName,
            isBuiltin: isBuiltin
        )
    }

    /// Evaluates whether a stored or captured DisplaySignature represents an Apple Sidecar display.
    static func isSidecar(_ signature: DisplaySignature) -> Bool {
        if signature.isSidecar == true {
            return true
        }
        return isSidecarDisplay(
            vendorNumber: signature.vendorNumber,
            modelNumber: signature.modelNumber,
            localizedName: signature.localizedName,
            isBuiltin: false
        )
    }

    /// Evaluates whether a display should be excluded when a third-party display app is active (v0.1.6, Row 105).
    /// Covers both Apple Sidecar displays and OpenDisplay-provided iPad displays (vendor 20547 or OpenDisplay+iPad).
    static func isExcludedWhenThirdPartyActive(
        vendorNumber: UInt32,
        modelNumber: UInt32,
        localizedName: String,
        isBuiltin: Bool
    ) -> Bool {
        if isSidecarDisplay(
            vendorNumber: vendorNumber,
            modelNumber: modelNumber,
            localizedName: localizedName,
            isBuiltin: isBuiltin
        ) {
            return true
        }
        return isOpenDisplayIPad(
            vendorNumber: vendorNumber,
            localizedName: localizedName,
            isBuiltin: isBuiltin
        )
    }

    /// Convenience helper for DisplaySignature values (captured or loaded from profiles.json).
    static func isExcludedWhenThirdPartyActive(_ signature: DisplaySignature) -> Bool {
        if signature.isSidecar == true {
            return true
        }
        return isExcludedWhenThirdPartyActive(
            vendorNumber: signature.vendorNumber,
            modelNumber: signature.modelNumber,
            localizedName: signature.localizedName,
            isBuiltin: false
        )
    }

    static func capture(for displayID: CGDirectDisplayID, localizedName: String) -> DisplaySignature {
        let vendor = CGDisplayVendorNumber(displayID)
        let model = CGDisplayModelNumber(displayID)
        let serial = CGDisplaySerialNumber(displayID)
        let unit = CGDisplayUnitNumber(displayID)
        let isBuiltin = CGDisplayIsBuiltin(displayID) != 0

        var uuidString: String?
        if let cfUUID = CGDisplayCreateUUIDFromDisplayID(displayID)?.takeRetainedValue(),
           let str = CFUUIDCreateString(kCFAllocatorDefault, cfUUID) as String? {
            uuidString = str
        }

        let sidecar = isSidecarDisplay(
            vendorNumber: vendor,
            modelNumber: model,
            localizedName: localizedName,
            isBuiltin: isBuiltin
        )

        let lowerName = localizedName.lowercased()
        let likelyVirtual = sidecar
            || lowerName.contains("ipad")
            || lowerName.contains("opendisplay")
            || lowerName.contains("sidecar")
            || lowerName.contains("virtual")
            || serial == 0

        return DisplaySignature(
            vendorNumber: vendor,
            modelNumber: model,
            serialNumber: serial,
            unitNumber: unit,
            localizedName: localizedName,
            persistentUUID: uuidString,
            isLikelyVirtual: likelyVirtual,
            isSidecar: sidecar
        )
    }
}

/// Snapshot of a single currently connected display.
struct ActiveDisplay {
    let displayID: CGDirectDisplayID
    let signature: DisplaySignature
    let originX: Int32
    let originY: Int32
    let pixelWidth: Int
    let pixelHeight: Int
    let rotationDegrees: Double
    let isMain: Bool
    let mirrorMasterID: CGDirectDisplayID?
    let backingScaleFactor: Double

    var isSidecar: Bool {
        DisplaySignature.isSidecar(signature)
    }

    var isExcludedWhenThirdPartyActive: Bool {
        DisplaySignature.isExcludedWhenThirdPartyActive(signature)
    }
}

enum MatchResult {
    case matched(ActiveDisplay)
    case missing
    case ambiguous(Int)
}

enum DisplayMatcher {
    /// Matches a saved display snapshot against active displays using strict uniqueness guards.
    /// Priority:
    /// 1. Persistent UUID (exact unique match)
    /// 2. Composite hardware key: vendor + model + serial + unit (when serial != 0)
    /// 3. Composite vendor + model + localizedName
    /// 4. Composite vendor + model + pixel resolution (only when unique)
    static func match(saved: DisplaySnapshot, among active: [ActiveDisplay]) -> MatchResult {
        let sig = saved.signature

        if let savedUUID = sig.persistentUUID, !savedUUID.isEmpty {
            let uuidHits = active.filter { $0.signature.persistentUUID == savedUUID }
            if uuidHits.count == 1 { return .matched(uuidHits[0]) }
            if uuidHits.count > 1 { return .ambiguous(uuidHits.count) }
        }

        if sig.serialNumber != 0 {
            let hwHits = active.filter {
                $0.signature.vendorNumber == sig.vendorNumber
                    && $0.signature.modelNumber == sig.modelNumber
                    && $0.signature.serialNumber == sig.serialNumber
                    && $0.signature.unitNumber == sig.unitNumber
            }
            if hwHits.count == 1 { return .matched(hwHits[0]) }
            if hwHits.count > 1 { return .ambiguous(hwHits.count) }

            let serialHits = active.filter {
                $0.signature.vendorNumber == sig.vendorNumber
                    && $0.signature.modelNumber == sig.modelNumber
                    && $0.signature.serialNumber == sig.serialNumber
            }
            if serialHits.count == 1 { return .matched(serialHits[0]) }
            if serialHits.count > 1 { return .ambiguous(serialHits.count) }
        }

        if !sig.localizedName.isEmpty {
            let nameHits = active.filter {
                $0.signature.vendorNumber == sig.vendorNumber
                    && $0.signature.modelNumber == sig.modelNumber
                    && $0.signature.localizedName == sig.localizedName
            }
            if nameHits.count == 1 { return .matched(nameHits[0]) }
            if nameHits.count > 1 { return .ambiguous(nameHits.count) }
        }

        let resHits = active.filter {
            $0.signature.vendorNumber == sig.vendorNumber
                && $0.signature.modelNumber == sig.modelNumber
                && $0.pixelWidth == saved.pixelWidth
                && $0.pixelHeight == saved.pixelHeight
        }
        if resHits.count == 1 { return .matched(resHits[0]) }
        if resHits.count > 1 { return .ambiguous(resHits.count) }

        return .missing
    }
}
