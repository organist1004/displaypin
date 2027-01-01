import AppKit
import Darwin
import Foundation

// MARK: - PinSuite Embedded Shared Module (v1.0.1 fix1)
//
// Embedded directly inside DockPin, DisplayPin, and WindowPin.
// Standalone PinSuite.app is removed; the earliest-launched live Pin app
// deterministically elects itself as the temporary menu bar host.
//
// Coordination protocol (Option 1: shared Application Support folder, no App Group):
// - Shared folder: ~/Library/Application Support/PinSuite
// - Member snapshots: state_<appId>.json (atomic writes; decode failure treated as empty)
// - Separate host claim: host_claim.json (created atomically via POSIX O_CREAT | O_EXCL)
// - Event-driven liveness & failover (zero polling):
//     1) NSWorkspace.shared.notificationCenter (launch, terminate, wake)
//     2) kqueue DispatchSourceProcess (.exit) for every live peer PID (instant SIGKILL failover)
//     3) DistributedNotificationCenter (stateUpdated, hostChanged, requestRefresh, invokeAction)
// - Liveness check: POSIX kill(pid, 0) + NSRunningApplication PID check + launchTime match
// - Solo rule: whenever live member count <= 1, remove stale host_claim.json,
//   release host status item, and restore the remaining app's own icon.

struct PinMemberSpec {
    let appId: String
    let bundleId: String
    let iconResourceName: String
    let fallbackSymbol: String
}

enum PinSuiteEmbeddedConstants {
    static let suiteVersion = "1.0.1"
    static let sharedFolderName = "PinSuite"
    static let hostClaimFileName = "host_claim.json"
    static let launchTimeTolerance: TimeInterval = 2.0

    static let stateUpdatedNotification = Notification.Name("com.sulhee.pinseries.embedded.stateUpdated")
    static let invokeActionNotification = Notification.Name("com.sulhee.pinseries.embedded.invokeAction")
    static let hostChangedNotification = Notification.Name("com.sulhee.pinseries.embedded.hostChanged")
    static let requestRefreshNotification = Notification.Name("com.sulhee.pinseries.embedded.requestRefresh")

    static let memberSpecs: [PinMemberSpec] = [
        PinMemberSpec(appId: "dockpin", bundleId: "com.sulhee.dockpin", iconResourceName: "DockPinTemplate", fallbackSymbol: "pin.fill"),
        PinMemberSpec(appId: "displaypin", bundleId: "com.sulhee.displaypin", iconResourceName: "DisplayPinTemplate", fallbackSymbol: "rectangle.3.group"),
        PinMemberSpec(appId: "windowpin", bundleId: "com.sulhee.windowpin", iconResourceName: "WindowPinTemplate", fallbackSymbol: "macwindow.on.rectangle")
    ]

    static let watchedBundleIDs: Set<String> = Set(memberSpecs.map { $0.bundleId })
}

struct RemoteMenuItem: Codable {
    let kind: String // "item" or "separator"
    let title: String
    let enabled: Bool
    let state: String // "on", "off", "mixed"
    let actionId: String?
    let toolTip: String?
    let keyEquivalent: String?
    let submenu: [RemoteMenuItem]?
}

struct RemoteMenuSnapshot: Codable {
    let appId: String
    let bundleId: String
    let pid: Int32
    let launchTime: TimeInterval
    let version: String
    let updatedAt: String
    let items: [RemoteMenuItem]
}

struct HostClaim: Codable {
    let appId: String
    let bundleId: String
    let pid: Int32
    let launchTime: TimeInterval
    let claimedAt: TimeInterval
    let version: String
}

private struct LiveMemberEntry {
    let spec: PinMemberSpec
    let pid: Int32
    let launchTime: TimeInterval
}

private enum ClaimAttemptResult {
    case won
    case alreadyExists
    case failed
}

@MainActor
public final class PinSuiteEmbedded: NSObject, NSMenuDelegate {
    public enum Role: String {
        case solo
        case host
        case member
    }

    public let appId: String
    public let bundleId: String
    public let version: String
    public let selfPid: Int32
    public let selfLaunchTime: TimeInterval

    private weak var ownStatusItem: NSStatusItem?
    private weak var ownMenu: NSMenu?
    private let refreshMenuBlock: () -> Void
    private let isKoreanProvider: () -> Bool

    private var hostStatusItem: NSStatusItem?
    private let hostMenu = NSMenu()
    private var isHostMenuOpen = false
    private var needsHostRebuildAfterClose = false
    private var deferredVisibilityWorkItem: DispatchWorkItem?

    private var currentRole: Role = .solo
    private var snapshotCache: [String: RemoteMenuSnapshot] = [:]
    private var actionRegistry: [String: NSMenuItem] = [:]
    private var isPublishing = false
    private var isTerminating = false

    private var wsObservers: [NSObjectProtocol] = []
    private var distObservers: [NSObjectProtocol] = []
    // Kernel kqueue process-exit watchers retained per live peer PID (instant SIGKILL failover, zero polling).
    private var peerExitWatchers: [Int32: DispatchSourceProcess] = [:]
    private var watchedPidToBundleID: [Int32: String] = [:]

    private static let isoFormatter: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime]
        return f
    }()

    public init(
        appId: String,
        bundleId: String,
        version: String,
        ownStatusItem: NSStatusItem,
        ownMenu: NSMenu,
        refreshMenuBlock: @escaping () -> Void,
        isKoreanProvider: @escaping () -> Bool = { Locale.preferredLanguages.first?.lowercased().hasPrefix("ko") ?? false }
    ) {
        self.appId = appId
        self.bundleId = bundleId
        self.version = version
        self.selfPid = ProcessInfo.processInfo.processIdentifier
        self.selfLaunchTime = NSRunningApplication.current.launchDate?.timeIntervalSince1970 ?? Date().timeIntervalSince1970
        self.ownStatusItem = ownStatusItem
        self.ownMenu = ownMenu
        self.refreshMenuBlock = refreshMenuBlock
        self.isKoreanProvider = isKoreanProvider

        super.init()

        hostMenu.autoenablesItems = false
        hostMenu.delegate = self

        startObserving()
        reapDeadEntries()
        publishMenuSnapshot(triggerElection: false)
        runElection(reason: "launch")
        requestAllMemberRefreshes()
        appendLifecycleLog("Started v\(version) (pid=\(selfPid), role=\(currentRole.rawValue))")
    }

    // MARK: - Public Lifecycle & Snapshot API

    public func publishMenuSnapshot(triggerElection: Bool = false) {
        guard !isPublishing, !isTerminating, let menu = self.ownMenu else { return }
        isPublishing = true
        defer { isPublishing = false }

        var nextRegistry: [String: NSMenuItem] = [:]
        var counter = 0

        func encodeItems(from sourceMenu: NSMenu) -> [RemoteMenuItem] {
            var result: [RemoteMenuItem] = []
            for item in sourceMenu.items {
                if item.isSeparatorItem {
                    result.append(RemoteMenuItem(
                        kind: "separator",
                        title: "",
                        enabled: false,
                        state: "off",
                        actionId: nil,
                        toolTip: nil,
                        keyEquivalent: nil,
                        submenu: nil
                    ))
                    continue
                }

                let actionId: String?
                if item.action != nil && item.isEnabled {
                    counter += 1
                    let key = "m_\(counter)"
                    nextRegistry[key] = item
                    actionId = key
                } else {
                    actionId = nil
                }

                let stateString: String
                switch item.state {
                case .on: stateString = "on"
                case .mixed: stateString = "mixed"
                default: stateString = "off"
                }

                let childItems: [RemoteMenuItem]?
                if let sub = item.submenu, !sub.items.isEmpty {
                    childItems = encodeItems(from: sub)
                } else {
                    childItems = nil
                }

                result.append(RemoteMenuItem(
                    kind: "item",
                    title: item.title,
                    enabled: item.isEnabled,
                    state: stateString,
                    actionId: actionId,
                    toolTip: item.toolTip,
                    keyEquivalent: item.keyEquivalent.isEmpty ? nil : item.keyEquivalent,
                    submenu: childItems
                ))
            }
            return result
        }

        let snapshot = RemoteMenuSnapshot(
            appId: appId,
            bundleId: bundleId,
            pid: selfPid,
            launchTime: selfLaunchTime,
            version: version,
            updatedAt: Self.isoFormatter.string(from: Date()),
            items: encodeItems(from: menu)
        )
        self.actionRegistry = nextRegistry
        self.snapshotCache[appId] = snapshot

        do {
            let fileURL = try stateFileURL(for: appId)
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            let data = try encoder.encode(snapshot)
            try data.write(to: fileURL, options: .atomic)
            postNotification(PinSuiteEmbeddedConstants.stateUpdatedNotification, object: appId)
        } catch {
            appendLifecycleLog("Snapshot write failed: \(error.localizedDescription)")
        }

        if triggerElection {
            runElection(reason: "snapshot")
        } else if currentRole == .host {
            if isHostMenuOpen {
                needsHostRebuildAfterClose = true
            } else {
                rebuildHostMenu(for: liveMembers())
            }
        }
    }

    public func verifyStateOnMenuOpen() {
        runElection(reason: "ownMenuOpen")
    }

    public func handleWillTerminate() {
        guard !isTerminating else { return }
        isTerminating = true
        deferredVisibilityWorkItem?.cancel()
        deferredVisibilityWorkItem = nil

        let releasedHost = releaseHostClaimIfOwned()
        removeStateFile(for: appId)
        cancelAllPeerExitWatchers()
        stopObserving()
        removeHostStatusItemImmediately()

        postNotification(PinSuiteEmbeddedConstants.stateUpdatedNotification, object: appId)
        if releasedHost {
            postNotification(PinSuiteEmbeddedConstants.hostChangedNotification, object: "released:\(bundleId)")
        }
        appendLifecycleLog("Terminated cleanly (releasedHost=\(releasedHost))")
    }

    public func stopObserving() {
        let wsCenter = NSWorkspace.shared.notificationCenter
        for obs in wsObservers { wsCenter.removeObserver(obs) }
        wsObservers.removeAll()

        let distCenter = DistributedNotificationCenter.default()
        for obs in distObservers { distCenter.removeObserver(obs) }
        distObservers.removeAll()
    }

    // MARK: - NSMenuDelegate (Embedded Host Menu + Hover Guard)

    public func menuWillOpen(_ menu: NSMenu) {
        guard menu === hostMenu else { return }
        // Refresh & verify liveness strictly once BEFORE setting isHostMenuOpen.
        reapDeadEntries()
        loadAllLiveSnapshots()
        let members = liveMembers()
        syncPeerExitWatchers(with: members)

        if members.count <= 1 {
            isHostMenuOpen = false
            needsHostRebuildAfterClose = false
            removeHostClaimIfNotOwnedByLivePeer(liveMembers: members)
            applyRole(.solo, members: members, deferOwnIconRestore: false, reason: "hostMenuOpenSolo")
            return
        }

        rebuildHostMenu(for: members)
        isHostMenuOpen = true
        needsHostRebuildAfterClose = false
        requestAllMemberRefreshes()
    }

    public func menuDidClose(_ menu: NSMenu) {
        guard menu === hostMenu else { return }
        isHostMenuOpen = false
        if needsHostRebuildAfterClose {
            needsHostRebuildAfterClose = false
            runElection(reason: "postMenuClose")
        }
    }

    // MARK: - Election & Liveness

    private func runElection(
        reason: String,
        excludingBundleID excludedBundleID: String? = nil,
        excludingPid excludedPid: Int32? = nil
    ) {
        guard !isTerminating else { return }

        // Always verify live PIDs (OS kill(pid, 0) + NSRunningApplication + launchTime) and reap dead entries.
        reapDeadEntries(excludingBundleID: excludedBundleID, excludingPid: excludedPid)
        let members = liveMembers(excludingBundleID: excludedBundleID, excludingPid: excludedPid)
        syncPeerExitWatchers(with: members)

        // Fewer than or equal to 1 live Pin app -> guaranteed solo transition.
        if members.count <= 1 {
            let removed = removeHostClaimIfNotOwnedByLivePeer(liveMembers: members)
            if removed {
                postNotification(PinSuiteEmbeddedConstants.hostChangedNotification, object: "solo:\(bundleId)")
            }
            applyRole(.solo, members: members, deferOwnIconRestore: false, reason: reason)
            return
        }

        // Deterministic earliest-launched election: minimum launchTime, tie-break bundleId lexicographically.
        let sorted = members.sorted { lhs, rhs in
            if abs(lhs.launchTime - rhs.launchTime) > 0.001 {
                return lhs.launchTime < rhs.launchTime
            }
            return lhs.spec.bundleId < rhs.spec.bundleId
        }
        guard let deterministicWinner = sorted.first else {
            removeHostClaimFile()
            applyRole(.solo, members: members, deferOwnIconRestore: false, reason: reason)
            return
        }

        var targetRole: Role = .member
        if let activeClaim = readValidHostClaim(excludingBundleID: excludedBundleID, excludingPid: excludedPid) {
            let claimMatchesWinner = (activeClaim.bundleId == deterministicWinner.spec.bundleId && activeClaim.pid == deterministicWinner.pid)
            if claimMatchesWinner {
                targetRole = (activeClaim.bundleId == bundleId && activeClaim.pid == selfPid) ? .host : .member
            } else if deterministicWinner.spec.bundleId == bundleId && deterministicWinner.pid == selfPid {
                // Only the deterministic earliest-launched winner may supersede a later-launched racing claim.
                writeHostClaimAtomically()
                if let confirmed = readValidHostClaim(excludingBundleID: excludedBundleID, excludingPid: excludedPid),
                   confirmed.bundleId == bundleId && confirmed.pid == selfPid {
                    postNotification(PinSuiteEmbeddedConstants.hostChangedNotification, object: "host:\(bundleId)")
                    targetRole = .host
                } else {
                    targetRole = .member
                }
            } else {
                // Follow the valid active claim until deterministic winner assumes ownership.
                targetRole = (activeClaim.bundleId == bundleId && activeClaim.pid == selfPid) ? .host : .member
            }
        } else {
            // No valid host claim exists -> race atomically via POSIX O_EXCL.
            var attempts = 0
            while attempts < 3 {
                attempts += 1
                let result = tryAtomicCreateHostClaim()
                switch result {
                case .won:
                    // Confirm our claim won and survived any race before showing host icon.
                    if let confirmed = readValidHostClaim(excludingBundleID: excludedBundleID, excludingPid: excludedPid),
                       confirmed.bundleId == bundleId && confirmed.pid == selfPid {
                        postNotification(PinSuiteEmbeddedConstants.hostChangedNotification, object: "host:\(bundleId)")
                        targetRole = .host
                    } else {
                        targetRole = .member
                    }
                    attempts = 3
                case .alreadyExists:
                    // Loser re-reads winner and joins as member (or retries if winner died/corrupted).
                    if let winnerClaim = readValidHostClaim(excludingBundleID: excludedBundleID, excludingPid: excludedPid) {
                        targetRole = (winnerClaim.bundleId == bundleId && winnerClaim.pid == selfPid) ? .host : .member
                        attempts = 3
                    } else {
                        removeHostClaimFile()
                    }
                case .failed:
                    targetRole = (deterministicWinner.spec.bundleId == bundleId && deterministicWinner.pid == selfPid) ? .host : .member
                    attempts = 3
                }
            }
        }

        // Prevent flicker only when stepping down from member before election settles.
        let deferRestore = (currentRole == .member && targetRole == .solo)
        applyRole(targetRole, members: members, deferOwnIconRestore: deferRestore, reason: reason)
    }

    private func applyRole(_ newRole: Role, members: [LiveMemberEntry], deferOwnIconRestore: Bool, reason: String) {
        let previousRole = currentRole
        currentRole = newRole

        if previousRole != newRole {
            appendLifecycleLog("Role \(previousRole.rawValue) -> \(newRole.rawValue) (reason=\(reason), live=\(members.count))")
        }

        switch newRole {
        case .host:
            deferredVisibilityWorkItem?.cancel()
            deferredVisibilityWorkItem = nil
            ownStatusItem?.isVisible = false
            ensureHostStatusItem()
            hostStatusItem?.isVisible = true
            loadAllLiveSnapshots()
            if isHostMenuOpen {
                needsHostRebuildAfterClose = true
            } else {
                rebuildHostMenu(for: members)
            }

        case .member:
            deferredVisibilityWorkItem?.cancel()
            deferredVisibilityWorkItem = nil
            if isHostMenuOpen {
                needsHostRebuildAfterClose = true
            } else {
                removeHostStatusItemImmediately()
            }
            ownStatusItem?.isVisible = false

        case .solo:
            if isHostMenuOpen {
                needsHostRebuildAfterClose = true
            } else {
                removeHostStatusItemImmediately()
            }
            if deferOwnIconRestore {
                deferredVisibilityWorkItem?.cancel()
                let work = DispatchWorkItem { [weak self] in
                    guard let self = self, !self.isTerminating else { return }
                    if self.currentRole == .solo {
                        self.removeHostStatusItemImmediately()
                        self.ownStatusItem?.isVisible = true
                    }
                }
                deferredVisibilityWorkItem = work
                DispatchQueue.main.async(execute: work)
            } else {
                deferredVisibilityWorkItem?.cancel()
                deferredVisibilityWorkItem = nil
                ownStatusItem?.isVisible = true
            }
        }
    }

    private func isPidAliveInOS(_ pid: Int32) -> Bool {
        guard pid > 0 else { return false }
        if Darwin.kill(pid, 0) == 0 {
            return true
        }
        return errno == EPERM
    }

    private func isProcessAlive(bundleId: String, pid: Int32, launchTime: TimeInterval) -> Bool {
        guard isPidAliveInOS(pid) else {
            return false
        }
        guard let app = NSRunningApplication(processIdentifier: pid),
              !app.isTerminated,
              app.bundleIdentifier == bundleId else {
            return false
        }
        if let liveLaunchDate = app.launchDate {
            return abs(liveLaunchDate.timeIntervalSince1970 - launchTime) <= PinSuiteEmbeddedConstants.launchTimeTolerance
        }
        return true
    }

    private func liveMembers(excludingBundleID excludedBundleID: String? = nil, excludingPid excludedPid: Int32? = nil) -> [LiveMemberEntry] {
        var result: [LiveMemberEntry] = []
        for spec in PinSuiteEmbeddedConstants.memberSpecs {
            if let excludedBundleID = excludedBundleID, spec.bundleId == excludedBundleID {
                continue
            }
            // Always include self if not terminating.
            if spec.bundleId == bundleId {
                if !isTerminating && excludedPid != selfPid {
                    result.append(LiveMemberEntry(spec: spec, pid: selfPid, launchTime: selfLaunchTime))
                }
                continue
            }
            let running = NSRunningApplication.runningApplications(withBundleIdentifier: spec.bundleId)
                .filter { app in
                    if app.isTerminated { return false }
                    if let excludedPid = excludedPid, app.processIdentifier == excludedPid { return false }
                    if !isPidAliveInOS(app.processIdentifier) { return false }
                    return true
                }
            if let app = running.first {
                let launchTime = app.launchDate?.timeIntervalSince1970 ?? Date().timeIntervalSince1970
                result.append(LiveMemberEntry(spec: spec, pid: app.processIdentifier, launchTime: launchTime))
            }
        }
        return result
    }

    private func reapDeadEntries(excludingBundleID excludedBundleID: String? = nil, excludingPid excludedPid: Int32? = nil) {
        // Reap dead or corrupt member snapshot files.
        for spec in PinSuiteEmbeddedConstants.memberSpecs {
            guard let url = try? stateFileURL(for: spec.appId),
                  FileManager.default.fileExists(atPath: url.path) else {
                continue
            }
            guard let data = try? Data(contentsOf: url),
                  let snapshot = try? JSONDecoder().decode(RemoteMenuSnapshot.self, from: data) else {
                try? FileManager.default.removeItem(at: url)
                snapshotCache.removeValue(forKey: spec.appId)
                continue
            }
            if (excludedBundleID != nil && snapshot.bundleId == excludedBundleID) ||
                (excludedPid != nil && snapshot.pid == excludedPid) ||
                !isProcessAlive(bundleId: snapshot.bundleId, pid: snapshot.pid, launchTime: snapshot.launchTime) {
                try? FileManager.default.removeItem(at: url)
                snapshotCache.removeValue(forKey: spec.appId)
            }
        }

        // Reap dead or corrupt host claim file.
        if let claimURL = try? hostClaimFileURL(),
           FileManager.default.fileExists(atPath: claimURL.path) {
            guard let data = try? Data(contentsOf: claimURL),
                  let claim = try? JSONDecoder().decode(HostClaim.self, from: data) else {
                try? FileManager.default.removeItem(at: claimURL)
                return
            }
            if (excludedBundleID != nil && claim.bundleId == excludedBundleID) ||
                (excludedPid != nil && claim.pid == excludedPid) ||
                !isProcessAlive(bundleId: claim.bundleId, pid: claim.pid, launchTime: claim.launchTime) {
                try? FileManager.default.removeItem(at: claimURL)
            }
        }
    }

    // MARK: - Kernel Process-Exit Watchers (kqueue, Zero Polling)

    private func syncPeerExitWatchers(with members: [LiveMemberEntry]) {
        let peerEntries = members.filter { $0.pid != selfPid }
        let livePeerPids = Set(peerEntries.map { $0.pid })

        // Cancel watchers for peers that are no longer live.
        for (pid, source) in peerExitWatchers where !livePeerPids.contains(pid) {
            source.cancel()
            peerExitWatchers.removeValue(forKey: pid)
            watchedPidToBundleID.removeValue(forKey: pid)
        }

        // Register watchers for newly discovered live peers.
        for peer in peerEntries where peerExitWatchers[peer.pid] == nil {
            let pid = peer.pid
            let peerBundleId = peer.spec.bundleId
            let peerAppId = peer.spec.appId

            let source = DispatchSource.makeProcessSource(identifier: pid, eventMask: .exit, queue: .main)
            source.setEventHandler { [weak self] in
                guard let self = self, !self.isTerminating else { return }
                self.peerExitWatchers[pid]?.cancel()
                self.peerExitWatchers.removeValue(forKey: pid)
                self.watchedPidToBundleID.removeValue(forKey: pid)
                self.snapshotCache.removeValue(forKey: peerAppId)
                self.removeStateFile(for: peerAppId)
                self.removeHostClaimIfMatches(pid: pid, bundleId: peerBundleId)
                self.runElection(reason: "kqueueExit:\(peerAppId):\(pid)", excludingBundleID: peerBundleId, excludingPid: pid)
            }
            source.resume()
            peerExitWatchers[pid] = source
            watchedPidToBundleID[pid] = peerBundleId
        }
    }

    private func cancelAllPeerExitWatchers() {
        for (_, source) in peerExitWatchers {
            source.cancel()
        }
        peerExitWatchers.removeAll()
        watchedPidToBundleID.removeAll()
    }

    // MARK: - Host Claim File (Atomic O_EXCL)

    private func readValidHostClaim(excludingBundleID excludedBundleID: String? = nil, excludingPid excludedPid: Int32? = nil) -> HostClaim? {
        guard let url = try? hostClaimFileURL(),
              let data = try? Data(contentsOf: url),
              let claim = try? JSONDecoder().decode(HostClaim.self, from: data) else {
            return nil
        }
        if let excludedBundleID = excludedBundleID, claim.bundleId == excludedBundleID {
            return nil
        }
        if let excludedPid = excludedPid, claim.pid == excludedPid {
            return nil
        }
        guard isProcessAlive(bundleId: claim.bundleId, pid: claim.pid, launchTime: claim.launchTime) else {
            return nil
        }
        return claim
    }

    private func makeCurrentHostClaim() -> HostClaim {
        HostClaim(
            appId: appId,
            bundleId: bundleId,
            pid: selfPid,
            launchTime: selfLaunchTime,
            claimedAt: Date().timeIntervalSince1970,
            version: version
        )
    }

    private func tryAtomicCreateHostClaim() -> ClaimAttemptResult {
        do {
            let url = try hostClaimFileURL()
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            let data = try encoder.encode(makeCurrentHostClaim())

            let fd = url.path.withCString { cPath in
                Darwin.open(cPath, O_CREAT | O_EXCL | O_WRONLY, S_IRUSR | S_IWUSR | S_IRGRP | S_IROTH)
            }
            if fd < 0 {
                if errno == EEXIST {
                    return .alreadyExists
                }
                return .failed
            }

            defer { Darwin.close(fd) }
            let written: Bool = data.withUnsafeBytes { rawBuffer in
                guard let base = rawBuffer.baseAddress else { return true }
                var total = 0
                let count = rawBuffer.count
                while total < count {
                    let result = Darwin.write(fd, base.advanced(by: total), count - total)
                    if result <= 0 {
                        return false
                    }
                    total += result
                }
                return true
            }
            if !written {
                try? FileManager.default.removeItem(at: url)
                return .failed
            }
            return .won
        } catch {
            appendLifecycleLog("Host claim O_EXCL failed: \(error.localizedDescription)")
            return .failed
        }
    }

    private func writeHostClaimAtomically() {
        do {
            let url = try hostClaimFileURL()
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            let data = try encoder.encode(makeCurrentHostClaim())
            try data.write(to: url, options: .atomic)
        } catch {
            appendLifecycleLog("Host claim atomic write failed: \(error.localizedDescription)")
        }
    }

    @discardableResult
    private func releaseHostClaimIfOwned() -> Bool {
        guard let url = try? hostClaimFileURL(),
              let data = try? Data(contentsOf: url),
              let claim = try? JSONDecoder().decode(HostClaim.self, from: data) else {
            return false
        }
        if claim.bundleId == bundleId && claim.pid == selfPid {
            try? FileManager.default.removeItem(at: url)
            return true
        }
        return false
    }

    @discardableResult
    private func removeHostClaimIfNotOwnedByLivePeer(liveMembers: [LiveMemberEntry]) -> Bool {
        guard let url = try? hostClaimFileURL(),
              FileManager.default.fileExists(atPath: url.path) else {
            return false
        }
        guard let data = try? Data(contentsOf: url),
              let claim = try? JSONDecoder().decode(HostClaim.self, from: data) else {
            try? FileManager.default.removeItem(at: url)
            return true
        }
        // In solo mode (<= 1 live app), always remove host_claim.json regardless of owner.
        if liveMembers.count <= 1 {
            try? FileManager.default.removeItem(at: url)
            return true
        }
        let matchesLivePeer = liveMembers.contains { $0.spec.bundleId == claim.bundleId && $0.pid == claim.pid }
        if !matchesLivePeer || !isProcessAlive(bundleId: claim.bundleId, pid: claim.pid, launchTime: claim.launchTime) {
            try? FileManager.default.removeItem(at: url)
            return true
        }
        return false
    }

    private func removeHostClaimIfMatches(pid: Int32, bundleId targetBundleId: String) {
        guard let url = try? hostClaimFileURL(),
              let data = try? Data(contentsOf: url),
              let claim = try? JSONDecoder().decode(HostClaim.self, from: data) else {
            return
        }
        if claim.pid == pid || claim.bundleId == targetBundleId {
            try? FileManager.default.removeItem(at: url)
        }
    }

    private func removeHostClaimFile() {
        if let url = try? hostClaimFileURL() {
            try? FileManager.default.removeItem(at: url)
        }
    }

    // MARK: - Embedded Host Status Item & Menu Rendering (macOS 26 Verified)

    private func ensureHostStatusItem() {
        if hostStatusItem != nil { return }
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        if let button = item.button {
            if let img = Bundle.main.image(forResource: "PinSuiteMenuBarIcon")
                ?? NSImage(systemSymbolName: "pin.fill", accessibilityDescription: localizedSuiteName()) {
                img.size = NSSize(width: 18, height: 18)
                img.isTemplate = true
                img.accessibilityDescription = localizedSuiteName()
                button.image = img
            } else {
                button.title = localizedSuiteName()
            }
            button.toolTip = localizedSuiteName()
        }
        item.menu = hostMenu
        hostStatusItem = item
    }

    private func removeHostStatusItemImmediately() {
        guard let item = hostStatusItem else { return }
        item.isVisible = false
        NSStatusBar.system.removeStatusItem(item)
        hostStatusItem = nil
    }

    private func rebuildHostMenu(for members: [LiveMemberEntry]) {
        guard !isHostMenuOpen else {
            needsHostRebuildAfterClose = true
            return
        }

        hostMenu.removeAllItems()

        let header = NSMenuItem(title: "\(localizedSuiteName()) v\(PinSuiteEmbeddedConstants.suiteVersion)", action: nil, keyEquivalent: "")
        header.isEnabled = false
        hostMenu.addItem(header)
        hostMenu.addItem(NSMenuItem.separator())

        for member in members {
            addChildSubmenu(spec: member.spec, title: localizedTitle(for: member.spec.appId))
        }

        hostMenu.addItem(NSMenuItem.separator())

        let quitLabel = isKoreanProvider()
            ? "종료 (\(localizedTitle(for: appId)))"
            : "Quit \(localizedTitle(for: appId))"
        let quitItem = NSMenuItem(title: quitLabel, action: #selector(quitHostApp), keyEquivalent: "q")
        quitItem.target = self
        hostMenu.addItem(quitItem)
    }

    // Concrete NSBitmapImageRep rasterized template icon (32x32px @2x -> 14x14pt logical).
    // Safe across macOS 14-26 Liquid Glass menu compositing with isTemplate = true.
    private func rasterizedChildTemplateIcon(for appId: String, fallbackResource: String) -> NSImage? {
        let logicalSize = NSSize(width: 14, height: 14)
        let pixelSide = 32

        guard let rep = NSBitmapImageRep(
            bitmapDataPlanes: nil,
            pixelsWide: pixelSide,
            pixelsHigh: pixelSide,
            bitsPerSample: 8,
            samplesPerPixel: 4,
            hasAlpha: true,
            isPlanar: false,
            colorSpaceName: .deviceRGB,
            bytesPerRow: 0,
            bitsPerPixel: 0
        ) else {
            if let png = Bundle.main.image(forResource: fallbackResource) {
                let copy = (png.copy() as? NSImage) ?? png
                copy.size = logicalSize
                copy.isTemplate = true
                return copy
            }
            return nil
        }

        rep.size = logicalSize

        NSGraphicsContext.saveGraphicsState()
        guard let ctx = NSGraphicsContext(bitmapImageRep: rep) else {
            NSGraphicsContext.restoreGraphicsState()
            return nil
        }
        NSGraphicsContext.current = ctx
        let cg = ctx.cgContext
        cg.clear(CGRect(x: 0, y: 0, width: logicalSize.width, height: logicalSize.height))
        cg.setAllowsAntialiasing(true)
        cg.setShouldAntialias(true)
        NSColor.black.setFill()
        NSColor.black.setStroke()

        var drew = false
        switch appId {
        case "dockpin":
            let dock = NSBezierPath(roundedRect: NSRect(x: 1.0, y: 1.3, width: 12.0, height: 3.0), xRadius: 1.1, yRadius: 1.1)
            dock.fill()
            let cap = NSBezierPath(roundedRect: NSRect(x: 4.5, y: 10.0, width: 5.0, height: 2.0), xRadius: 0.9, yRadius: 0.9)
            cap.fill()
            let neck = NSBezierPath(rect: NSRect(x: 5.6, y: 7.7, width: 2.8, height: 2.5))
            neck.fill()
            let flange = NSBezierPath(roundedRect: NSRect(x: 3.9, y: 6.7, width: 6.2, height: 1.3), xRadius: 0.65, yRadius: 0.65)
            flange.fill()
            let needle = NSBezierPath()
            needle.move(to: NSPoint(x: 6.3, y: 6.9))
            needle.line(to: NSPoint(x: 7.7, y: 6.9))
            needle.line(to: NSPoint(x: 7.0, y: 4.4))
            needle.close()
            needle.fill()
            drew = true

        case "displaypin":
            let screen = NSBezierPath(roundedRect: NSRect(x: 1.4, y: 3.9, width: 11.2, height: 8.1), xRadius: 1.3, yRadius: 1.3)
            screen.lineWidth = 1.3
            screen.stroke()
            let stand = NSBezierPath(rect: NSRect(x: 6.3, y: 1.9, width: 1.4, height: 2.0))
            stand.fill()
            let base = NSBezierPath(roundedRect: NSRect(x: 4.1, y: 1.1, width: 5.8, height: 1.1), xRadius: 0.55, yRadius: 0.55)
            base.fill()
            let head = NSBezierPath(ovalIn: NSRect(x: 5.5, y: 7.5, width: 3.0, height: 3.0))
            head.fill()
            let pinStem = NSBezierPath(rect: NSRect(x: 6.5, y: 5.3, width: 1.0, height: 2.4))
            pinStem.fill()
            drew = true

        case "windowpin":
            let win = NSBezierPath(roundedRect: NSRect(x: 1.4, y: 1.9, width: 11.2, height: 10.2), xRadius: 1.4, yRadius: 1.4)
            win.lineWidth = 1.3
            win.stroke()
            let titleLine = NSBezierPath()
            titleLine.move(to: NSPoint(x: 1.6, y: 9.0))
            titleLine.line(to: NSPoint(x: 12.4, y: 9.0))
            titleLine.lineWidth = 1.1
            titleLine.stroke()
            let head = NSBezierPath(ovalIn: NSRect(x: 5.5, y: 5.1, width: 3.0, height: 2.8))
            head.fill()
            let pinStem = NSBezierPath(rect: NSRect(x: 6.5, y: 3.1, width: 1.0, height: 2.2))
            pinStem.fill()
            drew = true

        default:
            break
        }
        ctx.flushGraphics()
        NSGraphicsContext.restoreGraphicsState()

        if !drew {
            return nil
        }

        let image = NSImage(size: logicalSize)
        image.addRepresentation(rep)
        image.isTemplate = true
        return image
    }

    // Inline attributedTitle + NSTextAttachment verified on macOS 26.
    // rootItem.image is explicitly nil to prevent duplicate icons.
    private func makeAttributedMenuTitle(title: String, icon: NSImage?) -> NSAttributedString {
        let font = NSFont.menuFont(ofSize: 0)
        let attr = NSMutableAttributedString()
        if let icon = icon {
            let attachment = NSTextAttachment()
            attachment.image = icon
            attachment.bounds = CGRect(x: 0, y: -2.5, width: 14, height: 14)
            attr.append(NSAttributedString(attachment: attachment))
            attr.append(NSAttributedString(string: "\u{00A0}\u{00A0}", attributes: [.font: font]))
        }
        attr.append(NSAttributedString(string: title, attributes: [.font: font]))
        return attr
    }

    private func addChildSubmenu(spec: PinMemberSpec, title: String) {
        let rootItem = NSMenuItem(title: title, action: nil, keyEquivalent: "")
        rootItem.image = nil
        let icon = rasterizedChildTemplateIcon(for: spec.appId, fallbackResource: spec.iconResourceName)
        rootItem.attributedTitle = makeAttributedMenuTitle(title: title, icon: icon)

        let submenu = NSMenu(title: title)
        submenu.autoenablesItems = false

        if let snapshot = snapshotCache[spec.appId], !snapshot.items.isEmpty {
            populateSubmenu(submenu, with: snapshot.items, appId: spec.appId)
        } else {
            let waiting = NSMenuItem(title: localizedWaitingTitle(), action: nil, keyEquivalent: "")
            waiting.isEnabled = false
            submenu.addItem(waiting)
        }

        rootItem.submenu = submenu
        hostMenu.addItem(rootItem)
    }

    private func populateSubmenu(_ menu: NSMenu, with items: [RemoteMenuItem], appId: String) {
        for item in items {
            if item.kind == "separator" {
                menu.addItem(NSMenuItem.separator())
                continue
            }

            let nsItem = NSMenuItem(
                title: item.title,
                action: item.actionId != nil ? #selector(invokeMemberAction(_:)) : nil,
                keyEquivalent: item.keyEquivalent ?? ""
            )
            nsItem.isEnabled = item.enabled
            nsItem.toolTip = item.toolTip
            switch item.state {
            case "on": nsItem.state = .on
            case "mixed": nsItem.state = .mixed
            default: nsItem.state = .off
            }

            if let actionId = item.actionId {
                nsItem.target = self
                nsItem.representedObject = [
                    "appId": appId,
                    "actionId": actionId
                ]
            }

            if let childItems = item.submenu, !childItems.isEmpty {
                let childMenu = NSMenu(title: item.title)
                childMenu.autoenablesItems = false
                populateSubmenu(childMenu, with: childItems, appId: appId)
                nsItem.submenu = childMenu
                nsItem.action = nil
                nsItem.target = nil
            }

            menu.addItem(nsItem)
        }
    }

    @objc private func invokeMemberAction(_ sender: NSMenuItem) {
        guard let payload = sender.representedObject as? [String: String],
              let targetAppId = payload["appId"],
              let actionId = payload["actionId"] else { return }

        if targetAppId == appId {
            executeLocalAction(actionId: actionId)
        } else {
            DistributedNotificationCenter.default().postNotificationName(
                PinSuiteEmbeddedConstants.invokeActionNotification,
                object: targetAppId,
                userInfo: ["actionId": actionId],
                deliverImmediately: true
            )
        }
    }

    private func executeLocalAction(actionId: String) {
        guard let menuItem = actionRegistry[actionId],
              let action = menuItem.action else { return }
        NSApp.sendAction(action, to: menuItem.target, from: menuItem)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.12) { [weak self] in
            self?.refreshMenuBlock()
        }
    }

    @objc private func quitHostApp() {
        NSApp.terminate(nil)
    }

    // MARK: - Observers (Event-Driven, No Polling)

    private func startObserving() {
        let wsCenter = NSWorkspace.shared.notificationCenter
        wsObservers.append(wsCenter.addObserver(
            forName: NSWorkspace.didLaunchApplicationNotification,
            object: nil,
            queue: .main
        ) { [weak self] note in
            guard let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication,
                  let bid = app.bundleIdentifier,
                  PinSuiteEmbeddedConstants.watchedBundleIDs.contains(bid) else { return }
            Task { @MainActor [weak self] in
                guard let self = self, !self.isTerminating else { return }
                self.runElection(reason: "peerLaunch:\(bid)")
                self.publishMenuSnapshot(triggerElection: false)
            }
        })

        wsObservers.append(wsCenter.addObserver(
            forName: NSWorkspace.didTerminateApplicationNotification,
            object: nil,
            queue: .main
        ) { [weak self] note in
            guard let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication else { return }
            let terminatedPid = app.processIdentifier
            let rawBundleId = app.bundleIdentifier
            Task { @MainActor [weak self] in
                guard let self = self, !self.isTerminating else { return }
                // Match by bundleIdentifier OR fallback to tracked PID (covers SIGKILL where bundleIdentifier may be nil).
                let resolvedBundleId = rawBundleId ?? self.watchedPidToBundleID[terminatedPid]
                guard let bid = resolvedBundleId,
                      PinSuiteEmbeddedConstants.watchedBundleIDs.contains(bid) else {
                    // Always re-evaluate if a watched PID exited unexpectedly.
                    if self.peerExitWatchers[terminatedPid] != nil {
                        self.runElection(reason: "peerTerminatePid:\(terminatedPid)", excludingPid: terminatedPid)
                    }
                    return
                }
                if let spec = PinSuiteEmbeddedConstants.memberSpecs.first(where: { $0.bundleId == bid }) {
                    self.snapshotCache.removeValue(forKey: spec.appId)
                    self.removeStateFile(for: spec.appId)
                }
                self.removeHostClaimIfMatches(pid: terminatedPid, bundleId: bid)
                self.runElection(reason: "peerTerminate:\(bid)", excludingBundleID: bid, excludingPid: terminatedPid)
            }
        })

        wsObservers.append(wsCenter.addObserver(
            forName: NSWorkspace.didWakeNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self = self, !self.isTerminating else { return }
                self.runElection(reason: "systemWake")
            }
        })

        let distCenter = DistributedNotificationCenter.default()
        distObservers.append(distCenter.addObserver(
            forName: PinSuiteEmbeddedConstants.stateUpdatedNotification,
            object: nil,
            queue: .main
        ) { [weak self] note in
            let changedAppId = note.object as? String
            Task { @MainActor [weak self] in
                guard let self = self, !self.isTerminating else { return }
                if let changedAppId = changedAppId {
                    self.loadSnapshot(for: changedAppId)
                } else {
                    self.loadAllLiveSnapshots()
                }
                // Re-evaluate election on every state update so staggered launches converge immediately.
                self.runElection(reason: "stateUpdated:\(changedAppId ?? "all")")
            }
        })

        distObservers.append(distCenter.addObserver(
            forName: PinSuiteEmbeddedConstants.hostChangedNotification,
            object: nil,
            queue: .main
        ) { [weak self] note in
            let payload = (note.object as? String) ?? "unknown"
            Task { @MainActor [weak self] in
                guard let self = self, !self.isTerminating else { return }
                self.runElection(reason: "hostChanged:\(payload)")
            }
        })

        distObservers.append(distCenter.addObserver(
            forName: PinSuiteEmbeddedConstants.requestRefreshNotification,
            object: nil,
            queue: .main
        ) { [weak self] note in
            let target = note.object as? String
            Task { @MainActor [weak self] in
                guard let self = self, !self.isTerminating else { return }
                if target == nil || target == "all" || target == self.appId {
                    self.runElection(reason: "requestRefresh")
                    self.refreshMenuBlock()
                }
            }
        })

        distObservers.append(distCenter.addObserver(
            forName: PinSuiteEmbeddedConstants.invokeActionNotification,
            object: appId,
            queue: .main
        ) { [weak self] note in
            guard let actionId = note.userInfo?["actionId"] as? String else { return }
            Task { @MainActor [weak self] in
                guard let self = self, !self.isTerminating else { return }
                self.executeLocalAction(actionId: actionId)
            }
        })
    }

    private func postNotification(_ name: Notification.Name, object: String?) {
        DistributedNotificationCenter.default().postNotificationName(
            name,
            object: object,
            userInfo: nil,
            deliverImmediately: true
        )
    }

    private func requestAllMemberRefreshes() {
        postNotification(PinSuiteEmbeddedConstants.requestRefreshNotification, object: "all")
    }

    // MARK: - Snapshots & Storage (~/Library/Application Support/PinSuite)

    private func stateDirectoryURL() throws -> URL {
        let fm = FileManager.default
        let appSupport = fm.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!
        let dir = appSupport.appendingPathComponent(PinSuiteEmbeddedConstants.sharedFolderName, isDirectory: true)
        if !fm.fileExists(atPath: dir.path) {
            try fm.createDirectory(at: dir, withIntermediateDirectories: true)
        }
        return dir
    }

    private func stateFileURL(for appId: String) throws -> URL {
        try stateDirectoryURL().appendingPathComponent("state_\(appId).json")
    }

    private func hostClaimFileURL() throws -> URL {
        try stateDirectoryURL().appendingPathComponent(PinSuiteEmbeddedConstants.hostClaimFileName)
    }

    private func removeStateFile(for appId: String) {
        if let url = try? stateFileURL(for: appId) {
            try? FileManager.default.removeItem(at: url)
        }
    }

    private func loadAllLiveSnapshots() {
        for spec in PinSuiteEmbeddedConstants.memberSpecs {
            loadSnapshot(for: spec.appId)
        }
    }

    private func loadSnapshot(for targetAppId: String) {
        if targetAppId == appId { return }
        guard let spec = PinSuiteEmbeddedConstants.memberSpecs.first(where: { $0.appId == targetAppId }),
              let url = try? stateFileURL(for: targetAppId) else {
            return
        }
        guard let data = try? Data(contentsOf: url),
              let snapshot = try? JSONDecoder().decode(RemoteMenuSnapshot.self, from: data) else {
            snapshotCache.removeValue(forKey: targetAppId)
            if FileManager.default.fileExists(atPath: url.path) {
                try? FileManager.default.removeItem(at: url)
            }
            return
        }
        guard isProcessAlive(bundleId: spec.bundleId, pid: snapshot.pid, launchTime: snapshot.launchTime) else {
            snapshotCache.removeValue(forKey: targetAppId)
            try? FileManager.default.removeItem(at: url)
            return
        }
        snapshotCache[targetAppId] = snapshot
    }

    // MARK: - Localization

    private func localizedSuiteName() -> String {
        isKoreanProvider() ? "자리 시리즈" : "Pin Suite"
    }

    private func localizedTitle(for targetAppId: String) -> String {
        let ko = isKoreanProvider()
        switch targetAppId {
        case "dockpin": return ko ? "독자리" : "DockPin"
        case "displaypin": return ko ? "화면자리" : "DisplayPin"
        case "windowpin": return ko ? "제자리" : "WindowPin"
        default: return targetAppId
        }
    }

    private func localizedWaitingTitle() -> String {
        isKoreanProvider() ? "메뉴 동기화 중..." : "Syncing menu..."
    }

    // MARK: - Minimal Lifecycle Logging (Row 136: no periodic diagnostic spam)

    private func appendLifecycleLog(_ message: String) {
        let fm = FileManager.default
        let logDir = fm.homeDirectoryForCurrentUser.appendingPathComponent("Library/Logs/PinSuite", isDirectory: true)
        try? fm.createDirectory(at: logDir, withIntermediateDirectories: true)
        let logFile = logDir.appendingPathComponent("embedded_\(appId).log")
        let line = "[\(Self.isoFormatter.string(from: Date()))] \(message)\n"
        guard let data = line.data(using: .utf8) else { return }
        if fm.fileExists(atPath: logFile.path), let handle = try? FileHandle(forWritingTo: logFile) {
            handle.seekToEndOfFile()
            handle.write(data)
            try? handle.close()
        } else {
            try? data.write(to: logFile, options: .atomic)
        }
    }
}
