import Foundation

enum AppLanguage: String, CaseIterable {
    case auto
    case en
    case ko

    static func normalizeLocale(_ raw: String) -> String {
        raw.trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased()
            .replacingOccurrences(of: "-", with: "_")
    }

    static func detectLanguageCode(from candidates: [String]) -> AppLanguage? {
        for candidate in candidates {
            let normalized = normalizeLocale(candidate)
            if normalized == "ko" || normalized.hasPrefix("ko_") {
                return .ko
            }
            if normalized == "en" || normalized.hasPrefix("en_") {
                return .en
            }
        }
        return nil
    }

    static func detectSystemLanguage(
        perAppLanguages: [String]? = UserDefaults.standard.stringArray(forKey: "AppleLanguages"),
        bundlePreferred: [String] = Bundle.main.preferredLocalizations,
        localePreferred: [String] = Locale.preferredLanguages
    ) -> AppLanguage {
        if let perAppLanguages, let match = detectLanguageCode(from: perAppLanguages) {
            return match
        }
        if let match = detectLanguageCode(from: bundlePreferred) {
            return match
        }
        if let match = detectLanguageCode(from: localePreferred) {
            return match
        }
        return .en
    }

    var resolved: AppLanguage {
        switch self {
        case .auto:
            return Self.detectSystemLanguage()
        case .en, .ko:
            return self
        }
    }
}

enum L10n {
    private static var currentBundle: Bundle {
        let code = Settings.shared.language.resolved.rawValue
        if let path = Bundle.main.path(forResource: code, ofType: "lproj"),
           let bundle = Bundle(path: path) {
            return bundle
        }
        return .main
    }

    private static func tr(_ key: String, fallback: String) -> String {
        currentBundle.localizedString(forKey: key, value: fallback, table: "Localizable")
    }

    private static func trFmt(_ key: String, fallback: String, _ args: CVarArg...) -> String {
        String(format: tr(key, fallback: fallback), arguments: args)
    }

    static var appName: String { tr("app.name", fallback: "DisplayPin") }
    static var appVersionLine: String { tr("app.version_line", fallback: "DisplayPin v0.1.8") }
    static var unknownDisplay: String { tr("display.unknown", fallback: "Display") }

    static func statusDisplaysConnected(_ count: Int) -> String {
        trFmt("status.displays_connected", fallback: "Displays connected: %d", count)
    }

    static var statusSidecarIncluded: String {
        tr("status.sidecar_included", fallback: "Sidecar: Included")
    }

    static var sidecarReasonThirdParty: String {
        tr("status.sidecar_reason_third_party", fallback: "third-party app active")
    }

    static func statusSidecarExcludedWithReason(_ reason: String, _ count: Int) -> String {
        if count > 0 {
            return trFmt("status.sidecar_excluded_count_reason", fallback: "Sidecar: Excluded (%d, %@)", count, reason)
        }
        return trFmt("status.sidecar_excluded_reason", fallback: "Sidecar: Excluded (%@)", reason)
    }

    static func statusApplied(_ name: String, _ count: Int) -> String {
        trFmt("status.applied", fallback: "Applied: %@ (%d displays)", name, count)
    }

    static func statusAppliedSidecarExcluded(_ name: String, _ count: Int, _ excluded: Int) -> String {
        trFmt("status.applied_sidecar_excluded", fallback: "Applied: %@ (%d displays, %d Sidecar excluded)", name, count, excluded)
    }

    static var menuProfilesHeader: String { tr("menu.profiles_header", fallback: "Saved Profiles") }
    static var menuNoProfiles: String { tr("menu.no_profiles", fallback: "No profiles saved yet") }
    static var menuSaveCurrent: String { tr("menu.save_current", fallback: "Save Current Arrangement...") }
    static var menuManageProfiles: String { tr("menu.manage_profiles", fallback: "Manage Profiles") }
    static var menuRenameProfile: String { tr("menu.rename_profile", fallback: "Rename...") }
    static var menuOverwriteProfile: String { tr("menu.overwrite_profile", fallback: "Update with Current Arrangement") }
    static var menuDeleteProfile: String { tr("menu.delete_profile", fallback: "Delete") }
    static var menuOpenDisplaySettings: String { tr("menu.open_display_settings", fallback: "Open System Settings → Displays...") }
    static var menuLaunchAtLogin: String { tr("menu.launch_at_login", fallback: "Launch at Login") }
    static var menuLanguage: String { tr("menu.language", fallback: "Language") }
    static var languageAuto: String { tr("language.auto", fallback: "System Default") }
    static var languageEnglish: String { "English" }
    static var languageKorean: String { "한국어" }
    static var menuQuit: String { tr("menu.quit", fallback: "Quit DisplayPin") }

    static var alertSaveTitle: String { tr("alert.save.title", fallback: "Save Display Profile") }
    static var alertSaveBody: String { tr("alert.save.body", fallback: "Arrange your monitors in System Settings first, then name this profile:") }
    static var alertSavePlaceholder: String { tr("alert.save.placeholder", fallback: "e.g. Desk 5-Monitor") }
    static var alertRenameTitle: String { tr("alert.rename.title", fallback: "Rename Profile") }
    static var alertSaveButton: String { tr("alert.button.save", fallback: "Save") }
    static var alertCancelButton: String { tr("alert.button.cancel", fallback: "Cancel") }
    static var alertOkButton: String { tr("alert.button.ok", fallback: "OK") }

    static var alertAbortTitle: String { tr("alert.abort.title", fallback: "Layout Restore Aborted") }
    static var alertAbortEmpty: String { tr("alert.abort.empty", fallback: "This profile contains no displays.") }
    static func alertAbortMissing(_ names: String) -> String {
        trFmt("alert.abort.missing", fallback: "Missing target display(s): %@. Nothing was changed to prevent off-screen windows.", names)
    }
    static func alertAbortAmbiguous(_ names: String) -> String {
        trFmt("alert.abort.ambiguous", fallback: "Ambiguous display match: %@. Nothing was changed.", names)
    }
    static func alertAbortDuplicate(_ name: String) -> String {
        trFmt("alert.abort.duplicate", fallback: "Two saved displays matched the same connected screen (%@). Nothing was changed.", name)
    }
    static var alertAbortMainOrigin: String {
        tr("alert.abort.main_origin", fallback: "Saved profile does not contain a main display at origin (0, 0). Nothing was changed.")
    }
    static func alertAbortMirror(_ name: String) -> String {
        trFmt("alert.abort.mirror", fallback: "Mirror master could not be resolved for %@. Nothing was changed.", name)
    }
    static func alertCGError(_ step: String, _ code: Int32) -> String {
        trFmt("alert.abort.cg_error", fallback: "CoreGraphics error during %@ (code %d). No partial layout was applied.", step, code)
    }
    static func alertFileError(_ detail: String) -> String {
        trFmt("alert.file_error", fallback: "Failed to save profiles: %@", detail)
    }
    static var loginItemErrorTitle: String { tr("alert.login_error.title", fallback: "Launch at Login Unavailable") }
    static var loginItemErrorBody: String { tr("alert.login_error.body", fallback: "Please move DisplayPin.app to /Applications and try again.") }
    static func profileDisplayCount(_ count: Int) -> String {
        trFmt("profile.display_count", fallback: "%d displays", count)
    }

    // MARK: - Sidecar Guidance (Row 127)
    static var sidecarNoticeBanner: String {
        tr("sidecar.notice.banner", fallback: "Sidecar Display Connected")
    }
    static var sidecarNoticeTitle: String {
        tr("sidecar.notice.title", fallback: "Sidecar Display Connected")
    }
    static var sidecarNoticeBody: String {
        tr(
            "sidecar.notice.body",
            fallback: "DisplayPin excludes Sidecar displays from layout saving and restoring. When a Sidecar-compatible iPad is also connected through another display app, macOS creates two virtual displays, but the iPad has a single physical screen and shows only one app at a time. Windows placed on the other display do not appear until you switch to that app on the iPad. If you do not use Sidecar, disconnect it in macOS System Settings."
        )
    }
    static var sidecarNoticeOpenSettings: String {
        tr("sidecar.notice.open_settings", fallback: "Open System Settings")
    }
    static var sidecarNoticeDismissNow: String {
        tr("sidecar.notice.dismiss_now", fallback: "Dismiss for Now")
    }
    static var sidecarNoticeDontShowAgain: String {
        tr("sidecar.notice.dont_show_again", fallback: "Don't Show Again")
    }
}
