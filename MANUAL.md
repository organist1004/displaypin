# DisplayPin / 화면자리 User Manual (v1.0.1 · Build 12)

---

## English

### 1. Automatic Sidecar Handling (Third-Party Display App Diagnosis)

Starting with **v0.1.5** (and refined in **v0.1.6**), DisplayPin no longer blindly excludes Apple Sidecar displays. Instead, it diagnoses whether a third-party virtual or USB display app is active on your Mac and branches automatically:

- **Third-party display app or virtual display detected** → **Sidecar displays are automatically excluded** from profile saving, comparison, Safe Abort checks, and layout restoration. This prevents unstable auto-connecting/disconnecting Sidecar iPads from breaking cursor flow or triggering false aborts while you use a third-party multi-display setup.
- **No third-party display app or virtual display detected** → **Sidecar displays remain included** in profiles just like any other display.

### 2. Detection Criteria & Known Apps / Virtual Displays

DisplayPin checks two signals before evaluating a profile:

1. **Running processes / bundle IDs** (`NSWorkspace.shared.runningApplications`):
   - **OpenDisplay** (`com.opendisplay`, `app.opendisplay`, `io.opendisplay` / keyword `opendisplay`)
   - **BetterDisplay** (`pro.betterdisplay`, `me.waydabber.betterdisplay`, `com.betterdisplay` / keywords `betterdisplay`, `betterdummy`)
   - **Duet Display** (`com.kairos.duet`, `com.duetdisplay` / keywords `duet display`, `duet`)
   - **Luna Display** (`com.astropad.luna`, `com.astrohq.luna` / keywords `luna display`, `lunadisplay`)
   - **DisplayLink** (`com.displaylink` / keyword `displaylink`)
   - **DeskPad** (`com.stengo.deskpad` / keyword `deskpad`)
2. **Active virtual display names** (even if the helper app process name is hidden):
   - Keywords: `opendisplay`, `betterdisplay`, `duet`, `luna`, `displaylink`, `deskpad`, `dummy`

### 3. How Sidecar Displays Are Identified (Anti-False-Positive Rules)

A connected display is classified as Sidecar **only** when all checks pass:
- `CGDisplayIsBuiltin(displayID) == false` (Mac built-in screens are never excluded)
- Its localized name does **not** match any third-party virtual display keyword above (OpenDisplay, BetterDisplay, Duet, Luna, DisplayLink, DeskPad, Dummy)
- **Either** its name contains `"sidecar"`, **or** its vendor ID is Apple (`0x0610` / `0x05AC`) and its name contains `"ipad"` (supports localized names such as `"iPad Pro"` or `"재원의 iPad"`).


### 3a. OpenDisplay iPad Display Rule (v0.1.6, Row 105)

When a third-party display app is active, DisplayPin also excludes **OpenDisplay-provided iPad displays** (confirmed hardware vendor ID `20547` / `0x5043`, or names matching both `"opendisplay"` and `"ipad"` such as `OpenDisplay — 윤재원의 iPad Pro 12.9(M1)` and `OpenDisplay — iPad`). Built-in Mac displays and physical external monitors are never excluded. Excluded display names are logged via `NSLog` and attached as a tooltip on the status menu line.

### 4. Status Menu Indicators

| Menu Line | Meaning |
| --- | --- |
| `Sidecar: Included` | No third-party display app/display was detected. Sidecar displays are included in saving, comparing, and applying profiles. |
| `Sidecar: Excluded (OpenDisplay)` | A third-party display app or virtual display (shown in parentheses) was detected. Sidecar displays are ignored. |
| `Sidecar: Excluded (2, OpenDisplay)` | Same as above, plus `2` currently connected Sidecar displays were filtered out. |
| `Applied: Desk (3 displays, 2 Sidecar excluded)` | Profile applied to 3 managed displays while leaving 2 Sidecar displays untouched. |

### 5. Notes & Limitations

- If a third-party display app is closed completely and no third-party virtual display remains active, DisplayPin automatically switches back to `Sidecar: Included` on the next menu open or display-change event.
- Older `profiles.json` files saved with Sidecar entries stay compatible: legacy Sidecar entries are filtered automatically only when a third-party app is detected.
- **DisplayPin** never edits display coordinates inside the app; arrange monitors in **System Settings → Displays** first, then save a profile.
- **Sidecar notice (v1.0.0 / macOS 27.3)**: If you do not use Sidecar, disconnect it in macOS System Settings. (macOS 27.3 does not provide a separate Sidecar-only toggle.)
- **Safe Abort**: If any *managed* display in the selected profile is missing or ambiguous, DisplayPin aborts without changing any display.

---

## 한국어

### 1. Sidecar 자동 분기 처리 (서드파티 디스플레이 앱 진단)

**v0.1.5**(및 **v0.1.6** 실측 수정)부터 화면자리(DisplayPin)는 Apple Sidecar 디스플레이를 무조건 제외하지 않고, 맥에서 **서드파티 가상·USB 디스플레이 앱을 사용 중인지 자동 진단해 분기**합니다.

- **서드파티 앱 또는 가상 디스플레이 사용 감지됨** → **Sidecar 디스플레이를 자동 제외**합니다. 서드파티 다중 모니터 환경에서 자동 연결·해제되는 Sidecar iPad가 마우스 동선을 꼬이게 하거나 Safe Abort를 유발하는 문제를 방지합니다.
- **서드파티 앱·가상 디스플레이 미사용** → **Sidecar 디스플레이를 프로필에 계속 유지**합니다.

### 2. 판별 기준 및 감지 대상 앱 · 가상 디스플레이 목록

화면자리는 프로필 저장·비교·적용 전에 아래 두 가지 신호를 확인합니다.

1. **실행 중인 앱 번들 ID / 프로세스명** (`NSWorkspace.shared.runningApplications`):
   - **OpenDisplay** (`com.opendisplay`, `app.opendisplay`, `io.opendisplay` / 키워드 `opendisplay`)
   - **BetterDisplay** (`pro.betterdisplay`, `me.waydabber.betterdisplay`, `com.betterdisplay` / 키워드 `betterdisplay`, `betterdummy`)
   - **Duet Display** (`com.kairos.duet`, `com.duetdisplay` / 키워드 `duet display`, `duet`)
   - **Luna Display** (`com.astropad.luna`, `com.astrohq.luna` / 키워드 `luna display`, `lunadisplay`)
   - **DisplayLink** (`com.displaylink` / 키워드 `displaylink`)
   - **DeskPad** (`com.stengo.deskpad` / 키워드 `deskpad`)
2. **활성 가상 디스플레이 이름** (백그라운드 헬퍼 이름이 달라도 감지):
   - 키워드: `opendisplay`, `betterdisplay`, `duet`, `luna`, `displaylink`, `deskpad`, `dummy`

### 3. Sidecar 식별 규칙 및 오탐지 방지

아래 조건을 **모두** 만족할 때만 Sidecar로 판별합니다.
- `CGDisplayIsBuiltin(displayID) == false` (맥 내장 디스플레이는 제외하지 않음)
- 이름에 위 서드파티 가상 디스플레이 키워드가 **포함되지 않을 것** (OpenDisplay·BetterDisplay 등 오탐지 방지)
- 이름에 `"sidecar"`가 포함되거나, Apple 벤더 ID(`0x0610`/`0x05AC`)이면서 이름에 `"ipad"`가 포함될 것 (`"iPad Pro"`, `"재원의 iPad"` 등 현지화 이름 지원)


### 3a. OpenDisplay 제공 iPad 디스플레이 제외 규칙 (v0.1.6, 105행)

서드파티 디스플레이 앱이 활성화된 경우, 화면자리는 Apple Sidecar뿐 아니라 **OpenDisplay 제공 iPad 디스플레이**(실측 벤더 ID `20547` / `0x5043`, 또는 이름에 `"opendisplay"`와 `"ipad"`가 함께 포함된 `OpenDisplay — 윤재원의 iPad Pro 12.9(M1)`·`OpenDisplay — iPad`)도 제외 등급으로 분류합니다. 맥 내장 화면과 물리 외부 모니터는 오탐지하지 않으며, 제외된 디스플레이 이름은 `NSLog`와 상태 메뉴 항목 툴팁으로 투명하게 확인할 수 있습니다.

### 4. 메뉴 바 진단 표시 의미

| 메뉴 표시 문구 | 의미 |
| --- | --- |
| `Sidecar: 포함됨` | 서드파티 디스플레이 앱·가상 디스플레이가 감지되지 않았습니다. Sidecar가 프로필 저장·비교·적용에 포함됩니다. |
| `Sidecar: 제외됨 (OpenDisplay)` | 괄호 안의 서드파티 앱 또는 가상 디스플레이가 감지되어 Sidecar를 자동 제외 중입니다. |
| `Sidecar: 제외됨 (2대, OpenDisplay)` | 위와 동일하며, 현재 연결된 Sidecar 2대가 관리 대상에서 제외되었습니다. |
| `적용 완료: 정본 (3대, Sidecar 2대 제외)` | 관리 대상 3대에 프로필을 적용하고, Sidecar 2대는 건드리지 않았습니다. |

### 5. 주의사항

- 서드파티 디스플레이 앱을 완전히 종료하고 활성 가상 디스플레이가 사라지면, 다음 메뉴 열기 또는 디스플레이 변경 이벤트 시 자동으로 `Sidecar: 포함됨`으로 전환됩니다.
- 이전 버전에서 Sidecar가 포함된 상태로 저장된 `profiles.json`도 호환되며, 서드파티 앱이 활성화된 경우에만 레거시 Sidecar 항목이 자동으로 제외됩니다.
- 화면자리 앱 안에서는 좌표를 편집하지 않습니다. **시스템 설정 → 디스플레이**에서 배치를 맞춘 뒤 프로필로 저장해 주세요.
- **Sidecar 안내 (v1.0.0 / macOS 27.3)**: Sidecar를 쓰지 않는다면 macOS 시스템 설정에서 연결을 해제하세요. (macOS 27.3에는 Sidecar 전용 별도 토글이 없습니다.)
- **Safe Abort**: 관리 대상 모니터 중 하나라도 미연결 또는 중복 식별되면 어떤 화면도 변경하지 않고 안전하게 중단합니다.
