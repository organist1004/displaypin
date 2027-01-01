import AppKit
import ServiceManagement

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    private var statusItem: NSStatusItem!
    private var pinSuiteEmbedded: PinSuiteEmbedded?
    /// Single persistent NSMenu reused across the entire app lifetime.
    /// Avoids swapping statusItem.menu during display reconfiguration / menu tracking.
    private let statusMenu = NSMenu()
    private var lastStatusLine: String?
    private var isMenuOpen = false
    private var pendingMenuRefresh = false
    private var screenChangeWorkItem: DispatchWorkItem?
    private var pendingSidecarNoticeDisplays: [ActiveDisplay] = []

    func applicationDidFinishLaunching(_ notification: Notification) {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        updateStatusButton()

        statusMenu.autoenablesItems = false
        statusMenu.delegate = self
        populateMenu(statusMenu)
        pinSuiteEmbedded = PinSuiteEmbedded(
            appId: "displaypin",
            bundleId: "com.sulhee.displaypin",
            version: "1.0.1",
            ownStatusItem: statusItem,
            ownMenu: statusMenu,
            refreshMenuBlock: { [weak self] in
                guard let self = self else { return }
                self.populateMenu(self.statusMenu)
                self.pinSuiteEmbedded?.publishMenuSnapshot()
            },
            isKoreanProvider: { Settings.shared.language.resolved == .ko }
        )
        statusItem.menu = statusMenu

        NotificationCenter.default.addObserver(
            self,
            selector: #selector(handleScreenParametersChanged),
            name: NSApplication.didChangeScreenParametersNotification,
            object: nil
        )
    }

    func applicationWillTerminate(_ notification: Notification) {
        pinSuiteEmbedded?.handleWillTerminate()
        screenChangeWorkItem?.cancel()
        screenChangeWorkItem = nil
        NotificationCenter.default.removeObserver(self)
    }

    private func updateStatusButton() {
        guard let button = statusItem?.button else { return }
        if let img = Bundle.main.image(forResource: "MenuBarIcon")
            ?? NSImage(systemSymbolName: "rectangle.3.group", accessibilityDescription: L10n.appName) {
            img.size = NSSize(width: 18, height: 18)
            img.isTemplate = true
            img.accessibilityDescription = L10n.appName
            button.image = img
        } else {
            button.title = "DP"
        }
        button.toolTip = L10n.appName
    }

    // MARK: - NSMenuDelegate

    func menuNeedsUpdate(_ menu: NSMenu) {
        guard menu === statusMenu else { return }
        populateMenu(menu)
    }

    func menuWillOpen(_ menu: NSMenu) {
        guard menu === statusMenu else { return }
        isMenuOpen = true
        pinSuiteEmbedded?.verifyStateOnMenuOpen()
    }

    func menuDidClose(_ menu: NSMenu) {
        guard menu === statusMenu else { return }
        isMenuOpen = false
        if pendingMenuRefresh {
            pendingMenuRefresh = false
            populateMenu(statusMenu)
            pinSuiteEmbedded?.publishMenuSnapshot()
        }
    }

    // MARK: - Display Change Handling (Debounced on Main Thread)

    @objc private func handleScreenParametersChanged() {
        screenChangeWorkItem?.cancel()
        let workItem = DispatchWorkItem { [weak self] in
            Task { @MainActor in
                guard let self else { return }
                self.updateStatusButton()
                if self.isMenuOpen {
                    self.pendingMenuRefresh = true
                } else {
                    self.populateMenu(self.statusMenu)
                }
            }
        }
        screenChangeWorkItem = workItem
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.35, execute: workItem)
    }

    private func refreshMenuIfIdle() {
        updateStatusButton()
        if isMenuOpen {
            pendingMenuRefresh = true
        } else {
            populateMenu(statusMenu)
            pinSuiteEmbedded?.publishMenuSnapshot()
        }
    }

    private func makeActionItem(
        title: String,
        action: Selector,
        keyEquivalent: String = "",
        representedObject: Any? = nil,
        state: NSControl.StateValue = .off
    ) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: action, keyEquivalent: keyEquivalent)
        item.target = self
        item.isEnabled = true
        item.representedObject = representedObject
        item.state = state
        return item
    }

    private func makeLabelItem(title: String) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: nil, keyEquivalent: "")
        item.isEnabled = false
        return item
    }

    private func populateMenu(_ menu: NSMenu) {
        menu.removeAllItems()
        let partition = DisplayManager.shared.snapshotPartitionedDisplays()
        let activeCount = partition.managed.count
        let excludedSidecarCount = partition.excludedSidecar.count
        let policy = partition.policy

        pendingSidecarNoticeDisplays = policy.shouldExcludeSidecar
            ? SidecarNoticeStore.shared.pendingSidecarDisplays(from: partition.excludedSidecar)
            : []
        if !pendingSidecarNoticeDisplays.isEmpty {
            let noticeBanner = makeActionItem(
                title: "⚠︎ \(L10n.sidecarNoticeBanner)",
                action: #selector(sidecarNoticeBannerClicked)
            )
            noticeBanner.toolTip = pendingSidecarNoticeDisplays.map { $0.signature.shortLabel }.joined(separator: ", ")
            menu.addItem(noticeBanner)
            menu.addItem(.separator())
        }

        menu.addItem(makeLabelItem(title: L10n.appVersionLine))
        let statusText = lastStatusLine ?? L10n.statusDisplaysConnected(activeCount)
        menu.addItem(makeLabelItem(title: statusText))
        let policyLine: String
        let policyTooltip: String?
        if policy.shouldExcludeSidecar {
            let reason = policy.reason ?? L10n.sidecarReasonThirdParty
            policyLine = L10n.statusSidecarExcludedWithReason(reason, excludedSidecarCount)
            if excludedSidecarCount > 0 {
                policyTooltip = partition.excludedSidecar.map { $0.signature.shortLabel }.joined(separator: ", ")
            } else {
                policyTooltip = nil
            }
        } else {
            policyLine = L10n.statusSidecarIncluded
            policyTooltip = nil
        }
        let policyItem = makeLabelItem(title: policyLine)
        policyItem.toolTip = policyTooltip
        menu.addItem(policyItem)
        menu.addItem(.separator())

        menu.addItem(makeLabelItem(title: L10n.menuProfilesHeader))

        let profiles = ProfileStore.shared.profiles
        if profiles.isEmpty {
            menu.addItem(makeLabelItem(title: L10n.menuNoProfiles))
        } else {
            for profile in profiles {
                let managedCount = policy.shouldExcludeSidecar
                    ? profile.displays.filter { !DisplaySignature.isExcludedWhenThirdPartyActive($0.signature) }.count
                    : profile.displays.count
                let item = makeActionItem(
                    title: "\(profile.name) (\(L10n.profileDisplayCount(managedCount)))",
                    action: #selector(applyProfileClicked(_:)),
                    representedObject: profile.id,
                    state: (Settings.shared.lastAppliedProfileID == profile.id) ? .on : .off
                )
                menu.addItem(item)
            }
        }

        menu.addItem(.separator())

        menu.addItem(makeActionItem(
            title: L10n.menuSaveCurrent,
            action: #selector(saveCurrentClicked),
            keyEquivalent: "s"
        ))

        if !profiles.isEmpty {
            let manageItem = NSMenuItem(title: L10n.menuManageProfiles, action: nil, keyEquivalent: "")
            manageItem.isEnabled = true
            let manageSub = NSMenu()
            manageSub.autoenablesItems = false
            for profile in profiles {
                let profileSubItem = NSMenuItem(title: profile.name, action: nil, keyEquivalent: "")
                profileSubItem.isEnabled = true
                let actionsMenu = NSMenu()
                actionsMenu.autoenablesItems = false

                actionsMenu.addItem(makeActionItem(
                    title: L10n.menuOverwriteProfile,
                    action: #selector(overwriteProfileClicked(_:)),
                    representedObject: profile.id
                ))
                actionsMenu.addItem(makeActionItem(
                    title: L10n.menuRenameProfile,
                    action: #selector(renameProfileClicked(_:)),
                    representedObject: profile.id
                ))
                actionsMenu.addItem(.separator())
                actionsMenu.addItem(makeActionItem(
                    title: L10n.menuDeleteProfile,
                    action: #selector(deleteProfileClicked(_:)),
                    representedObject: profile.id
                ))

                profileSubItem.submenu = actionsMenu
                manageSub.addItem(profileSubItem)
            }
            manageItem.submenu = manageSub
            menu.addItem(manageItem)
        }

        menu.addItem(makeActionItem(
            title: L10n.menuOpenDisplaySettings,
            action: #selector(openDisplaySettingsClicked)
        ))

        menu.addItem(.separator())

        menu.addItem(makeActionItem(
            title: L10n.menuLaunchAtLogin,
            action: #selector(toggleLaunchAtLogin),
            state: (SMAppService.mainApp.status == .enabled) ? .on : .off
        ))

        let langItem = NSMenuItem(title: L10n.menuLanguage, action: nil, keyEquivalent: "")
        langItem.isEnabled = true
        let langSub = NSMenu()
        langSub.autoenablesItems = false
        for lang in AppLanguage.allCases {
            let label: String
            switch lang {
            case .auto: label = L10n.languageAuto
            case .en: label = L10n.languageEnglish
            case .ko: label = L10n.languageKorean
            }
            langSub.addItem(makeActionItem(
                title: label,
                action: #selector(selectLanguage(_:)),
                representedObject: lang.rawValue,
                state: (Settings.shared.language == lang) ? .on : .off
            ))
        }
        langItem.submenu = langSub
        menu.addItem(langItem)

        menu.addItem(.separator())

        menu.addItem(makeActionItem(
            title: L10n.menuQuit,
            action: #selector(quitClicked),
            keyEquivalent: "q"
        ))
    }

    // MARK: - Actions

    @objc private func applyProfileClicked(_ sender: NSMenuItem) {
        guard let id = sender.representedObject as? UUID,
              let profile = ProfileStore.shared.profiles.first(where: { $0.id == id }) else {
            return
        }

        switch DisplayManager.shared.applyProfile(profile) {
        case .success(let name, let count, let excludedSidecarCount, let policy):
            Settings.shared.lastAppliedProfileID = id
            if policy.shouldExcludeSidecar && excludedSidecarCount > 0 {
                lastStatusLine = L10n.statusAppliedSidecarExcluded(name, count, excludedSidecarCount)
            } else {
                lastStatusLine = L10n.statusApplied(name, count)
            }
            refreshMenuIfIdle()
        case .abortedEmptyProfile:
            showAlert(title: L10n.alertAbortTitle, body: L10n.alertAbortEmpty)
        case .abortedMissingDisplays(let names):
            showAlert(title: L10n.alertAbortTitle, body: L10n.alertAbortMissing(names.joined(separator: ", ")))
        case .abortedAmbiguousDisplays(let names):
            showAlert(title: L10n.alertAbortTitle, body: L10n.alertAbortAmbiguous(names.joined(separator: ", ")))
        case .abortedDuplicateTarget(let name):
            showAlert(title: L10n.alertAbortTitle, body: L10n.alertAbortDuplicate(name))
        case .abortedMissingMainOrigin:
            showAlert(title: L10n.alertAbortTitle, body: L10n.alertAbortMainOrigin)
        case .abortedMirrorMasterUnresolved(let name):
            showAlert(title: L10n.alertAbortTitle, body: L10n.alertAbortMirror(name))
        case .coreGraphicsError(let step, let code):
            showAlert(title: L10n.alertAbortTitle, body: L10n.alertCGError(step, code))
        }
    }

    @objc private func saveCurrentClicked() {
        NSApp.activate(ignoringOtherApps: true)
        let alert = NSAlert()
        alert.messageText = L10n.alertSaveTitle
        alert.informativeText = L10n.alertSaveBody
        alert.addButton(withTitle: L10n.alertSaveButton)
        alert.addButton(withTitle: L10n.alertCancelButton)

        let field = NSTextField(frame: NSRect(x: 0, y: 0, width: 280, height: 24))
        field.placeholderString = L10n.alertSavePlaceholder
        alert.accessoryView = field
        alert.window.initialFirstResponder = field

        guard alert.runModal() == .alertFirstButtonReturn else { return }
        let name = field.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { return }

        let profile = DisplayManager.shared.captureProfile(named: name)
        do {
            let saved = try ProfileStore.shared.upsert(profile)
            Settings.shared.lastAppliedProfileID = saved.id
            lastStatusLine = L10n.statusDisplaysConnected(saved.displays.count)
            refreshMenuIfIdle()
        } catch {
            showAlert(title: L10n.alertAbortTitle, body: L10n.alertFileError(error.localizedDescription))
        }
    }

    @objc private func overwriteProfileClicked(_ sender: NSMenuItem) {
        guard let id = sender.representedObject as? UUID,
              let existing = ProfileStore.shared.profiles.first(where: { $0.id == id }) else {
            return
        }
        let updated = DisplayManager.shared.captureProfile(
            named: existing.name,
            existingID: existing.id,
            createdAt: existing.createdAt
        )
        do {
            try ProfileStore.shared.upsert(updated)
            lastStatusLine = L10n.statusDisplaysConnected(updated.displays.count)
            refreshMenuIfIdle()
        } catch {
            showAlert(title: L10n.alertAbortTitle, body: L10n.alertFileError(error.localizedDescription))
        }
    }

    @objc private func renameProfileClicked(_ sender: NSMenuItem) {
        guard let id = sender.representedObject as? UUID,
              let existing = ProfileStore.shared.profiles.first(where: { $0.id == id }) else {
            return
        }
        NSApp.activate(ignoringOtherApps: true)
        let alert = NSAlert()
        alert.messageText = L10n.alertRenameTitle
        alert.addButton(withTitle: L10n.alertSaveButton)
        alert.addButton(withTitle: L10n.alertCancelButton)

        let field = NSTextField(frame: NSRect(x: 0, y: 0, width: 280, height: 24))
        field.stringValue = existing.name
        alert.accessoryView = field
        alert.window.initialFirstResponder = field

        guard alert.runModal() == .alertFirstButtonReturn else { return }
        do {
            try ProfileStore.shared.rename(id: id, newName: field.stringValue)
            refreshMenuIfIdle()
        } catch {
            showAlert(title: L10n.alertAbortTitle, body: L10n.alertFileError(error.localizedDescription))
        }
    }

    @objc private func deleteProfileClicked(_ sender: NSMenuItem) {
        guard let id = sender.representedObject as? UUID else { return }
        do {
            try ProfileStore.shared.delete(id: id)
            if Settings.shared.lastAppliedProfileID == id {
                Settings.shared.lastAppliedProfileID = nil
            }
            lastStatusLine = nil
            refreshMenuIfIdle()
        } catch {
            showAlert(title: L10n.alertAbortTitle, body: L10n.alertFileError(error.localizedDescription))
        }
    }

    @objc private func openDisplaySettingsClicked() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.Displays-Settings.extension") {
            NSWorkspace.shared.open(url)
        }
    }

    @objc private func toggleLaunchAtLogin() {
        do {
            if SMAppService.mainApp.status == .enabled {
                try SMAppService.mainApp.unregister()
            } else {
                try SMAppService.mainApp.register()
            }
            refreshMenuIfIdle()
        } catch {
            showAlert(title: L10n.loginItemErrorTitle, body: L10n.loginItemErrorBody)
        }
    }

    @objc private func selectLanguage(_ sender: NSMenuItem) {
        guard let raw = sender.representedObject as? String,
              let lang = AppLanguage(rawValue: raw) else {
            return
        }
        Settings.shared.language = lang
        lastStatusLine = nil
        refreshMenuIfIdle()
    }

    @objc private func sidecarNoticeBannerClicked() {
        let targets = pendingSidecarNoticeDisplays
        guard !targets.isEmpty else { return }
        NSApp.activate(ignoringOtherApps: true)
        let alert = NSAlert()
        alert.alertStyle = .informational
        alert.messageText = L10n.sidecarNoticeTitle
        alert.informativeText = L10n.sidecarNoticeBody
        alert.addButton(withTitle: L10n.sidecarNoticeOpenSettings)
        alert.addButton(withTitle: L10n.sidecarNoticeDismissNow)
        alert.addButton(withTitle: L10n.sidecarNoticeDontShowAgain)

        let response = alert.runModal()
        switch response {
        case .alertFirstButtonReturn:
            openDisplaySettingsClicked()
        case .alertSecondButtonReturn:
            SidecarNoticeStore.shared.dismissForSession(targets)
            refreshMenuIfIdle()
        case .alertThirdButtonReturn:
            SidecarNoticeStore.shared.mutePermanently(targets)
            refreshMenuIfIdle()
        default:
            break
        }
    }

    @objc private func quitClicked() {
        NSApp.terminate(nil)
    }

    private func showAlert(title: String, body: String) {
        NSApp.activate(ignoringOtherApps: true)
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = title
        alert.informativeText = body
        alert.addButton(withTitle: L10n.alertOkButton)
        alert.runModal()
    }
}
