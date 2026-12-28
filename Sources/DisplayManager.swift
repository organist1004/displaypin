import AppKit
import CoreGraphics
import Foundation

struct PartitionedDisplays {
    let managed: [ActiveDisplay]
    let excludedSidecar: [ActiveDisplay]
    let policy: SidecarPolicyStatus
}

enum ApplyLayoutResult {
    case success(profileName: String, displayCount: Int, excludedSidecarCount: Int, policy: SidecarPolicyStatus)
    case abortedEmptyProfile
    case abortedMissingDisplays([String])
    case abortedAmbiguousDisplays([String])
    case abortedDuplicateTarget(String)
    case abortedMissingMainOrigin
    case abortedMirrorMasterUnresolved(String)
    case coreGraphicsError(step: String, code: Int32)
}

final class DisplayManager {
    static let shared = DisplayManager()

    private init() {}

    /// Reads all active displays, evaluates third-party display app activity, and auto-branches
    /// Sidecar inclusion/exclusion (Row 99 final design).
    func snapshotPartitionedDisplays() -> PartitionedDisplays {
        var displayCount: UInt32 = 0
        guard CGGetActiveDisplayList(0, nil, &displayCount) == .success, displayCount > 0 else {
            let policy = SidecarPolicyStatus.evaluateLive(activeDisplayNames: [])
            return PartitionedDisplays(managed: [], excludedSidecar: [], policy: policy)
        }

        var displayIDs = [CGDirectDisplayID](repeating: 0, count: Int(displayCount))
        guard CGGetActiveDisplayList(displayCount, &displayIDs, &displayCount) == .success else {
            let policy = SidecarPolicyStatus.evaluateLive(activeDisplayNames: [])
            return PartitionedDisplays(managed: [], excludedSidecar: [], policy: policy)
        }

        let screenByID = Self.mapScreensByDisplayID()
        let rawDisplays: [ActiveDisplay] = displayIDs.prefix(Int(displayCount)).map { id in
            let screen = screenByID[id]
            let localizedName = screen?.localizedName ?? L10n.unknownDisplay
            let bounds = CGDisplayBounds(id)
            let mirrorRaw = CGDisplayMirrorsDisplay(id)
            let mirrorMaster: CGDirectDisplayID? = (mirrorRaw != kCGNullDirectDisplay && mirrorRaw != id) ? mirrorRaw : nil

            return ActiveDisplay(
                displayID: id,
                signature: DisplaySignature.capture(for: id, localizedName: localizedName),
                originX: Int32(bounds.origin.x.rounded()),
                originY: Int32(bounds.origin.y.rounded()),
                pixelWidth: CGDisplayPixelsWide(id),
                pixelHeight: CGDisplayPixelsHigh(id),
                rotationDegrees: CGDisplayRotation(id),
                isMain: CGDisplayIsMain(id) != 0,
                mirrorMasterID: mirrorMaster,
                backingScaleFactor: Double(screen?.backingScaleFactor ?? 1.0)
            )
        }

        let policy = SidecarPolicyStatus.evaluateLive(
            activeDisplayNames: rawDisplays.map { $0.signature.localizedName }
        )

        var managed: [ActiveDisplay] = []
        var excludedSidecar: [ActiveDisplay] = []

        for item in rawDisplays {
            if policy.shouldExcludeSidecar && item.isExcludedWhenThirdPartyActive {
                excludedSidecar.append(item)
            } else {
                managed.append(item)
            }
        }

        if policy.shouldExcludeSidecar {
            let reason = policy.reason ?? "third-party"
            let names = excludedSidecar.map { $0.signature.shortLabel }.joined(separator: ", ")
            NSLog("DisplayPin: Sidecar excluded (%d, %@) — [%@]", excludedSidecar.count, reason, names)
        } else {
            NSLog("DisplayPin: Sidecar included (no third-party display app active)")
        }

        return PartitionedDisplays(
            managed: managed,
            excludedSidecar: excludedSidecar,
            policy: policy
        )
    }

    /// Reads currently managed displays under the active Sidecar policy.
    func snapshotActiveDisplays() -> [ActiveDisplay] {
        snapshotPartitionedDisplays().managed
    }

    /// Captures the active managed arrangement (Sidecar excluded only when a third-party display app is active).
    func captureProfile(named name: String, existingID: UUID? = nil, createdAt: Date? = nil) -> LayoutProfile {
        let managed = snapshotActiveDisplays()
        let activeByID = Dictionary(uniqueKeysWithValues: managed.map { ($0.displayID, $0) })
        let now = Date()

        let snapshots: [DisplaySnapshot] = managed.map { item in
            let masterSig: DisplaySignature?
            if let masterID = item.mirrorMasterID, let master = activeByID[masterID] {
                masterSig = master.signature
            } else {
                masterSig = nil
            }
            return DisplaySnapshot(
                signature: item.signature,
                originX: item.originX,
                originY: item.originY,
                pixelWidth: item.pixelWidth,
                pixelHeight: item.pixelHeight,
                rotationDegrees: item.rotationDegrees,
                isMain: item.isMain,
                mirrorMasterSignature: masterSig,
                backingScaleFactor: item.backingScaleFactor
            )
        }

        return LayoutProfile(
            id: existingID ?? UUID(),
            name: name.trimmingCharacters(in: .whitespacesAndNewlines),
            createdAt: createdAt ?? now,
            updatedAt: now,
            displays: snapshots
        )
    }

    /// Atomically applies a saved profile using CoreGraphics.
    /// Auto-branches Sidecar targets according to active third-party display app detection.
    /// Safe Abort: if any managed target display is missing or ambiguous, aborts BEFORE beginning a CG transaction.
    func applyProfile(_ profile: LayoutProfile) -> ApplyLayoutResult {
        let partition = snapshotPartitionedDisplays()
        let active = partition.managed
        let policy = partition.policy

        let targetDisplays: [DisplaySnapshot]
        let excludedFromProfileCount: Int
        if policy.shouldExcludeSidecar {
            targetDisplays = profile.displays.filter { !DisplaySignature.isExcludedWhenThirdPartyActive($0.signature) }
            excludedFromProfileCount = profile.displays.count - targetDisplays.count
        } else {
            targetDisplays = profile.displays
            excludedFromProfileCount = 0
        }
        let totalExcludedSidecarCount = policy.shouldExcludeSidecar
            ? max(partition.excludedSidecar.count, excludedFromProfileCount)
            : 0

        guard !targetDisplays.isEmpty else {
            return .abortedEmptyProfile
        }

        var resolvedPairs: [(snapshot: DisplaySnapshot, active: ActiveDisplay)] = []
        var missingNames: [String] = []
        var ambiguousNames: [String] = []
        var usedDisplayIDs = Set<CGDirectDisplayID>()

        for saved in targetDisplays {
            switch DisplayMatcher.match(saved: saved, among: active) {
            case .matched(let target):
                if usedDisplayIDs.contains(target.displayID) {
                    return .abortedDuplicateTarget(saved.signature.shortLabel)
                }
                usedDisplayIDs.insert(target.displayID)
                resolvedPairs.append((snapshot: saved, active: target))
            case .missing:
                missingNames.append(saved.signature.shortLabel)
            case .ambiguous(let count):
                ambiguousNames.append("\(saved.signature.shortLabel) (x\(count))")
            }
        }

        if !missingNames.isEmpty {
            return .abortedMissingDisplays(missingNames)
        }
        if !ambiguousNames.isEmpty {
            return .abortedAmbiguousDisplays(ambiguousNames)
        }

        let hasMainOrigin = resolvedPairs.contains { $0.snapshot.originX == 0 && $0.snapshot.originY == 0 }
        guard hasMainOrigin else {
            return .abortedMissingMainOrigin
        }

        // Pre-validate mirror targets before opening CoreGraphics transaction.
        var mirrorMasterIDForDisplay: [CGDirectDisplayID: CGDirectDisplayID] = [:]
        for pair in resolvedPairs {
            guard let masterSig = pair.snapshot.mirrorMasterSignature,
                  !(policy.shouldExcludeSidecar && DisplaySignature.isExcludedWhenThirdPartyActive(masterSig)) else {
                mirrorMasterIDForDisplay[pair.active.displayID] = kCGNullDirectDisplay
                continue
            }
            if let masterPair = resolvedPairs.first(where: { $0.snapshot.signature == masterSig }) {
                mirrorMasterIDForDisplay[pair.active.displayID] = masterPair.active.displayID
            } else {
                return .abortedMirrorMasterUnresolved(pair.snapshot.signature.shortLabel)
            }
        }

        var configRef: CGDisplayConfigRef?
        let beginErr = CGBeginDisplayConfiguration(&configRef)
        guard beginErr == .success, let config = configRef else {
            return .coreGraphicsError(step: "CGBeginDisplayConfiguration", code: beginErr.rawValue)
        }

        // Configure mirror groups first (unmirror or mirror to target master).
        for pair in resolvedPairs {
            let targetMaster = mirrorMasterIDForDisplay[pair.active.displayID] ?? kCGNullDirectDisplay
            let mirrorErr = CGConfigureDisplayMirrorOfDisplay(config, pair.active.displayID, targetMaster)
            if mirrorErr != .success {
                CGCancelDisplayConfiguration(config)
                return .coreGraphicsError(step: "CGConfigureDisplayMirrorOfDisplay", code: mirrorErr.rawValue)
            }
        }

        // Configure main display (0,0) first, then all remaining displays.
        let orderedPairs = resolvedPairs.sorted { lhs, rhs in
            let lMain = (lhs.snapshot.originX == 0 && lhs.snapshot.originY == 0)
            let rMain = (rhs.snapshot.originX == 0 && rhs.snapshot.originY == 0)
            return lMain && !rMain
        }

        for pair in orderedPairs {
            let originErr = CGConfigureDisplayOrigin(
                config,
                pair.active.displayID,
                pair.snapshot.originX,
                pair.snapshot.originY
            )
            if originErr != .success {
                CGCancelDisplayConfiguration(config)
                return .coreGraphicsError(step: "CGConfigureDisplayOrigin", code: originErr.rawValue)
            }
        }

        let completeErr = CGCompleteDisplayConfiguration(config, .permanently)
        if completeErr != .success {
            return .coreGraphicsError(step: "CGCompleteDisplayConfiguration", code: completeErr.rawValue)
        }

        return .success(
            profileName: profile.name,
            displayCount: resolvedPairs.count,
            excludedSidecarCount: totalExcludedSidecarCount,
            policy: policy
        )
    }

    private static func mapScreensByDisplayID() -> [CGDirectDisplayID: NSScreen] {
        var result: [CGDirectDisplayID: NSScreen] = [:]
        for screen in NSScreen.screens {
            if let num = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber {
                result[CGDirectDisplayID(num.uint32Value)] = screen
            }
        }
        return result
    }
}
