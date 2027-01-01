# DisplayPin / 화면자리 v1.0.1 (Build 12)

Native macOS menu bar app that saves and restores multi-display arrangements configured in **System Settings → Displays** (pure CoreGraphics, zero `displayplacer` dependency).

- **Official Name**: **DisplayPin** (English UI) / **화면자리** (Korean UI)
- **Bundle ID**: `com.sulhee.displaypin`
- **Version**: `1.0.1` (build `12`)
- **User Manual (EN/KO)**: See [`MANUAL.md`](MANUAL.md) for Sidecar auto-branching criteria, detected third-party apps, menu status meanings, and troubleshooting.

## What Changed in v1.0.1
- **Embedded PinSuite host**: The PinSuite unified-menu host is now embedded in the app itself, replacing the separate PinSuite app. The three Pin apps (DockPin, DisplayPin, WindowPin) share a single unified menu; an app that is running on its own hosts the unified menu by itself.
- **Version bump**: `1.0.1` (`Build 12`). All v1.0.0 behavior remains unchanged.

## What Changed in v1.0.0 (Row 127 macOS 27.3 Wording Correction)
- **Removed nonexistent Sidecar toggle reference**: Confirmed on macOS 27.3 that System Settings does not expose a dedicated Sidecar auto-reconnect switch. Updated the closing sentence in `L10n.swift`, `en`/`ko` `Localizable.strings`, `README.md`, and `MANUAL.md` to instruct users solely to disconnect Sidecar in macOS System Settings.
- **Version bump**: `1.0.0` (`Build 10`). All `v0.1.7` logic (`SidecarNoticeStore`, soft 1-line banner, 3-button sheet) remains unchanged.

## What Changed in v0.1.7 (Row 127 Sidecar Guidance)
- **Soft menu bar banner when excluded Sidecar display is detected (`Sources/SidecarNoticeStore.swift`, `AppDelegate.swift`)**: Stays completely quiet during normal operation (no background popups or forced modals). When an excluded Sidecar display is newly detected, shows a 1-line clickable banner at the top of `statusMenu`.
- **Detail guidance sheet**: Clicking the banner opens an `NSAlert` with the finalized EN/KO wording and three buttons: `Open System Settings` (`x-apple.systempreferences:com.apple.Displays-Settings.extension`), `Dismiss for Now` (session-scoped hide), and `Don't Show Again` (persisted per device key in `UserDefaults` using UUID → `vendor:model:serial` → `vendor:model:name` → `displayID` fallback chain).
- **UpdateChecker packaging note**: `PinSuite_UpdateChecker_macOS_v1.1.zip` is intentionally kept separate from this focused Sidecar-guidance patch for cleaner verification.

### FAQ / Troubleshooting — Sidecar Display Connected
DisplayPin excludes Sidecar displays from layout saving and restoring. When a Sidecar-compatible iPad is also connected through another display app, macOS creates two virtual displays, but the iPad has a single physical screen and shows only one app at a time. Windows placed on the other display do not appear until you switch to that app on the iPad. If you do not use Sidecar, disconnect it in macOS System Settings.

## What Changed in v0.1.6 (Row 105 Fix)
- **OpenDisplay iPad exclusion fix (`DisplaySignature.isOpenDisplayIPad` + `isExcludedWhenThirdPartyActive`)**: In v0.1.5, the `opendisplay` keyword guard prevented real OpenDisplay-provided iPad displays (`OpenDisplay — 윤재원의 iPad Pro 12.9(M1)` / `OpenDisplay — iPad`, vendor `20547` / `0x5043`) from being excluded when OpenDisplay was active. v0.1.6 classifies both **Apple Sidecar** and **OpenDisplay iPad displays** (`vendor 20547` or `OpenDisplay` + `iPad`) into the excluded tier whenever a third-party display app is active, while keeping physical monitors untouched.
- **Auto-branching preserved (`ThirdPartyDisplayDetector` + `SidecarPolicyStatus`)**: Active third-party app/display → excludes Sidecar & OpenDisplay iPad displays (`Sidecar: Excluded (2, OpenDisplay)` + `NSLog` with excluded display names + menu item tooltip). Inactive → includes Sidecar (`Sidecar: Included`).
- **Concise virtual display reason**: `detectActiveVirtualDisplay` returns the app label (e.g. `"OpenDisplay"`) instead of a long localized display name.
- **Base & duplicate warning**: Built strictly from finalized v0.1.5 (`14JTLlfsjwnJHekFd3vCIuiKu1__dF_82`), NOT the earlier draft (`1S0gTq0DsLK1pWcQzCyqEBbVffruIyTlN`). Version bumped to `0.1.6` (`Build 7`).

## What Changed in v0.1.5 (Row 98–99 Decision)
- **Auto-branching Sidecar policy (`ThirdPartyDisplayDetector` + `SidecarPolicyStatus`)**: Detects running third-party virtual display apps (`OpenDisplay`, `BetterDisplay`, `Duet Display`, `Luna Display`, `DisplayLink`, `DeskPad`) or active virtual display markers.
  - Third-party app/display active → **excludes Sidecar** displays automatically (`"Sidecar: Excluded (reason)"`).
  - No third-party app/display active → **keeps Sidecar included** in profiles (`"Sidecar: Included"`).
- **Partitioned capture, compare & apply**: `DisplayManager.snapshotPartitionedDisplays()` excludes Sidecar displays from profile saving, matching, drift/missing checks, and CoreGraphics apply transactions (Safe Abort preserved). Legacy Sidecar entries inside older `profiles.json` files are also filtered out automatically on apply.
- **Transparent menu bar notice**: Shows `"Sidecar excluded: N"` / `"Sidecar 제외됨: N대"` and `"Applied: ... (M displays, N Sidecar excluded)"` when Sidecar displays are present.
- **Version bump**: `0.1.5` (`Build 6`). All v0.1.4 items (`AppIcon.icns`, pure CoreGraphics, persistent `statusMenu`, `MainActor.assumeIsolated`, `/tmp` staging codesign, `en`/`ko` tooltip) remain intact.

## What Changed in v0.1.4
- **App icon bundle integration (Row 61–62)**: Added the finalized `DisplayPin.icns` (`50,122 B`, Drive ID `1gblRIq2zwr19TN9z8Fh6jYHjaRybTa0s`, portrait monitor on the right) as `Resources/AppIcon.icns`, registered `CFBundleIconFile = AppIcon` in `Info.plist`, and copied it into `.app/Contents/Resources/AppIcon.icns` inside `build_app.command`.
- **Version bump**: `0.1.4` (`Build 5`). All Swift sources (`Sources/*.swift`) and v0.1.3 logic are untouched.

## What Changed in v0.1.3
- **Swift `@MainActor` build fix (`Sources/main.swift`)**: Fixed `#ActorIsolatedCall` reported on Mac when `build_app.command` compiled `private let appDelegate = AppDelegate()` outside `MainActor`. Marked `@MainActor private var appDelegate: AppDelegate?` and initialized it inside `MainActor.assumeIsolated { ... }`.
- **Romanization standardization preserved**: `com.sulhee.displaypin` and `Copyright © 2026 Sulhee. All rights reserved.`.

## What Changed in v0.1.2
- **Romanization standardization**: Standardized legacy romanization to `sulhee` / `Sulhee` (bundle ID `com.sulhee.displaypin`, copyright string `Copyright © 2026 Sulhee. All rights reserved.`). All v0.1.1 functional fixes remain intact.

## What Changed in v0.1.1 (Fixes from Row 36 Live Test)

1. **Menu Unresponsive / Grayed-Out Items After Display Reconnect (`Sources/AppDelegate.swift`, `Sources/main.swift`)**:
   - Replaced repeated `statusItem.menu = NSMenu()` swaps with a **single persistent `statusMenu`** updated in place via `NSMenuDelegate` (`menuNeedsUpdate(_:)`).
   - Set `autoenablesItems = false` on the root menu and submenus and explicitly set `item.isEnabled = true` on every actionable item so AppKit responder-chain revalidation can never leave Save / Open System Settings / Quit grayed out.
   - Debounced `didChangeScreenParametersNotification` (0.35s on `DispatchQueue.main`) and deferred refreshes via `pendingMenuRefresh` while the menu is open (`menuWillOpen(_:)` / `menuDidClose(_:)`).
   - Moved `appDelegate` to module-level scope in `main.swift` so the weak `NSApplication.delegate` is guaranteed strongly retained.
2. **File Provider `codesign` Failure (`build_app.command`)**:
   - Staged compilation, `xattr -cr`, `codesign`, `codesign --verify --deep --strict`, and optional notarization/stapling inside `/tmp/displaypin_build.XXXXXX`, then copied the signed bundle to `DEST_DIR` via `ditto` (matching PPT2Pro v0.9.20's staging pattern).
3. **Finalized Branding & Legacy Profile Migration**:
   - Updated bundle/display name to `DisplayPin` / `화면자리` (`com.sulhee.displaypin`) with `LSHasLocalizedDisplayName = true`.
   - `ProfileStore.swift` stores profiles under `~/Library/Application Support/DisplayPin/profiles.json` and non-destructively copies existing `~/Library/Application Support/DisplayLayout/profiles.json` on first run if present.

## Build & Sign on macOS

```bash
chmod +x build_app.command
./build_app.command                 # Signs with Developer ID (Team $TEAM_ID)
ALLOW_ADHOC=1 ./build_app.command   # Local test build without Developer ID
UNIVERSAL=1 ./build_app.command     # Optional arm64 + x86_64 universal build
```

## Focused Mac Re-Test Checklist (v0.1.1)

1. Run `./build_app.command` from a `~/Documents/...` path (File Provider) → confirm `/tmp` staging succeeds and `codesign --verify --deep --strict` passes.
2. Launch app → confirm existing `DisplayLayout` profile migrated into `DisplayPin/profiles.json` (if present), `v0.1.1` label shown, `Displays connected: 5`.
3. **Bug Repro**: Save profile → disconnect iPad M1 in OpenDisplay → click profile (Safe Abort) → reconnect iPad M1 → open menu bar → confirm **Save / Profile / Open System Settings / Quit** remain enabled and clickable with zero grayed-out items.
4. Restore 5-monitor layout after reconnect → verify exact coordinates (TV, HP main, LG 270°, iPad M1, iPad M4).
5. Verify `System Default` / `English` / `한국어` switching (`DisplayPin` ↔ `화면자리`) and `Launch at Login`.

---

# DisplayPin / 화면자리 v1.0.1 (빌드 12)

Row 36 맥 실환경 테스트에서 발견된 **메뉴 무응답 버그**와 **`build_app.command` 파일 프로바이더 서명 결함**을 수정하고, Row 30–32 확정 이름(**DisplayPin / 화면자리**, `com.sulhee.displaypin`)을 반영한 패치 버전입니다.


## v1.0.1 변경 사항
- **PinSuite 호스트 내장**: PinSuite 통합 메뉴 호스트를 앱에 내장했습니다 (기존 별도 PinSuite 앱 방식을 대체합니다). 자리 시리즈 세 앱이 하나의 통합 메뉴를 공유합니다.
- **버전 갱신**: `1.0.1` (`Build 12`). 기존 v1.0.0 기능은 그대로 유지됩니다.

## v1.0.0 변경 사항 (127행 macOS 27.3 사실 정정)
- **존재하지 않는 Sidecar 전용 토글 문구 제거**: macOS 27.3 실측 결과 시스템 설정에 Sidecar 전용 연결 유지 해제 토글이 없음을 확인해, 앱 내 한·영 문구(`L10n.swift`, `en`/`ko` `Localizable.strings`), `README.md` FAQ, `MANUAL.md`의 마지막 문장을 "macOS 시스템 설정에서 연결을 해제하세요."로 정정했습니다.
- **버전 갱신**: `1.0.0` (`Build 10`). 기존 `v0.1.7` 기능(`SidecarNoticeStore`, 상단 1줄 소프트 배너, 3버튼 안내 시트)은 그대로 유지됩니다.

## v0.1.7 변경 사항 (127행 사이드카 안내 개선)
- **제외된 Sidecar 감지 시 1줄 소프트 배너 (`Sources/SidecarNoticeStore.swift`, `AppDelegate.swift`)**: 평소에는 조용하게 유지하며(백그라운드 팝업·강제 모달 없음), 제외된 Sidecar 디스플레이가 새로 감지될 때만 메뉴바 드롭다운 최상단에 1줄 안내 배너를 노출합니다.
- **상세 안내 시트**: 배너 클릭 시 확정된 한·영 단정형 문구와 3개 버튼(`시스템 설정 열기` / `이번만 닫기` / `다시 보지 않기`)을 표시합니다. `다시 보지 않기`는 기기 식별 키 폴백 체인(UUID → `vendor:model:serial` → `vendor:model:name` → `displayID`) 기준으로 `UserDefaults`에 저장합니다.
- **UpdateChecker 분리 메모**: `PinSuite_UpdateChecker_macOS_v1.1.zip`은 본 Sidecar 안내 수정의 독립 검증을 위해 별도 패키지로 유지합니다.

### FAQ / 문제 해결 — Sidecar 디스플레이가 연결되어 있습니다
화면자리는 Sidecar 디스플레이를 창 정렬 프로필의 저장·복원 대상에서 제외합니다. Sidecar를 지원하는 iPad를 다른 디스플레이 앱과 동시에 연결하면 macOS에는 가상 디스플레이가 2개로 잡히지만 iPad의 물리 화면은 1개라, iPad는 한 번에 한쪽 앱만 표시합니다. 다른 디스플레이로 보낸 창은 iPad에서 해당 앱으로 전환하기 전까지 보이지 않습니다. Sidecar를 쓰지 않는다면 macOS 시스템 설정에서 연결을 해제하세요.

## v0.1.6 변경 사항 (105행 수정)
- **OpenDisplay iPad 제외 누락 수정 (`DisplaySignature.isOpenDisplayIPad` + `isExcludedWhenThirdPartyActive`)**: v0.1.5에서는 `opendisplay` 키워드 가드 때문에 실제 `OpenDisplay — 윤재원의 iPad Pro 12.9(M1)` / `OpenDisplay — iPad`(벤더 `20547` / `0x5043`)가 제외되지 않는 결함이 있었습니다. v0.1.6에서는 서드파티 디스플레이 앱이 활성 상태일 때 **Apple Sidecar**와 **OpenDisplay 제공 iPad 디스플레이**(`vendor 20547` 또는 `OpenDisplay` + `iPad` 패턴)를 모두 제외 등급으로 처리하며, 물리 모니터는 오탐지하지 않습니다.
- **자동 분기 유지 (`ThirdPartyDisplayDetector` + `SidecarPolicyStatus`)**: 서드파티 앱 활성 → Sidecar 및 OpenDisplay iPad 제외(`Sidecar: 제외됨 (2대, OpenDisplay)`, `NSLog`에 제외 이름 기록 및 메뉴 항목 툴팁 제공). 미활성 → Sidecar 유지(`Sidecar: 포함됨`).
- **진단 사유 축약**: `detectActiveVirtualDisplay`가 긴 디스플레이 이름 대신 앱 라벨(`OpenDisplay` 등)을 반환하도록 정리했습니다.
- **기준 원본 및 중복 파일 주의**: 최종 v0.1.5(`14JTLlfsjwnJHekFd3vCIuiKu1__dF_82`) 기반(구 초안 `1S0gTq0DsLK1pWcQzCyqEBbVffruIyTlN` 미사용). 버전 `0.1.6` (`Build 7`) 반영.

## v0.1.5 변경 사항 (98~99행 결정)
- **서드파티 앱 진단 기반 Sidecar 자동 분기 (`ThirdPartyDisplayDetector` + `SidecarPolicyStatus`)**: 실행 중인 서드파티 가상 디스플레이 앱(`OpenDisplay`·`BetterDisplay`·`Duet Display`·`Luna Display`·`DisplayLink`·`DeskPad`) 또는 활성 가상 디스플레이 속성을 감지합니다.
  - 서드파티 앱/가상 디스플레이 활성 → **Sidecar 자동 제외** (`"Sidecar: 제외됨 (사유)"`).
  - 서드파티 앱/가상 디스플레이 미활성 → **Sidecar 프로필 유지** (`"Sidecar: 포함됨"`).
- **저장·비교·적용 자동 제외**: `DisplayManager.snapshotPartitionedDisplays()`로 프로필 저장·매칭·Safe Abort·CoreGraphics 적용 대상에서 Sidecar를 자동 제외(구 `profiles.json`에 포함된 레거시 Sidecar 항목도 적용 시 자동 제외).
- **비방해 안내 문구**: Sidecar 연결 시 상태 메뉴에 `"Sidecar 제외됨: N대"` / `"적용 완료: ... (M대, Sidecar N대 제외)"` 표시(`en`/`ko` 동기화).
- **사용자 설명서**: 서드파티 앱 진단 기준·감지 대상 앱 목록·분기 동작·메뉴 표시 의미·주의사항은 [`MANUAL.md`](MANUAL.md)(한/영)를 참고하세요.
- **버전 갱신**: `0.1.5` (`Build 6`). 기존 v0.1.4 사양(`AppIcon.icns`, 순수 CoreGraphics, persistent `statusMenu`, `MainActor.assumeIsolated`, `/tmp` 스테이징 서명, `en`/`ko` 툴팁) 전부 유지.

## v0.1.4 변경 사항
- **앱 아이콘 번들 반영 (61~62행)**: 최종 확정 `DisplayPin.icns`(`50,122 B`, Drive ID `1gblRIq2zwr19TN9z8Fh6jYHjaRybTa0s`, 세로 모니터 오른쪽 정정본)를 `Resources/AppIcon.icns`로 추가하고, `Info.plist`에 `CFBundleIconFile = AppIcon` 등록 및 `build_app.command`에서 `.app/Contents/Resources/`로 복사하도록 반영했습니다.
- **버전 갱신**: `0.1.4` (`Build 5`). 기존 `Sources/*.swift` 및 v0.1.3 로직은 변경하지 않았습니다.

## v0.1.3 변경 사항
- **Swift `@MainActor` 빌드 오류 수정 (`Sources/main.swift`)**: 맥 `build_app.command` 컴파일 시 발생한 `#ActorIsolatedCall` 오류 수정(`@MainActor private var appDelegate: AppDelegate?` 선언 + `MainActor.assumeIsolated` 블록 내 초기화).
- **영문 표기 통일 유지**: `com.sulhee.displaypin`, `Copyright © 2026 Sulhee. All rights reserved.`.

## v0.1.2 변경 사항
- **영문 표기 통일**: 기존 영문 표기를 `sulhee` / `Sulhee`로 통일했습니다(번들 ID `com.sulhee.displaypin`, 저작권 문구 `Copyright © 2026 Sulhee. All rights reserved.`). v0.1.1 기능 수정 사항은 그대로 유지됩니다.
