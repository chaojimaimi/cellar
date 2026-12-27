[English](README.en.md) | [简体中文](README.md)

# Cellar

> Cell + Cellar — a climate-controlled storage environment for your MacBook battery.

[![CI](https://github.com/chaojimaimi/cellar/actions/workflows/ci.yml/badge.svg)](https://github.com/chaojimaimi/cellar/actions/workflows/ci.yml)

**An open-source battery management tool for Apple Silicon Macs**: keeps your battery within a range you define, avoiding long-term degradation from sitting at full charge on the adapter. Menu-bar resident + CLI control. Free, open source, no telemetry; network traffic = the Sparkle update channel (a daily appcast check plus the update package download only after your confirmation, EdDSA-verified — see [SECURITY.md](SECURITY.md)).

> Status: **0.23.0-alpha** (simplification batch) — all Phase 5 capabilities in place: any-limit charge capping (60–100%) with hysteresis hold, charge-side thermal pause (configurable thresholds), smart fan cooling (synchronized left/right takeover on dual-fan machines), one-click battery calibration with scheduled calibration, charge schedules, “Charge Once to Full” / “Discharge to Limit”, native charge-limit coordination (macOS 26.4+), MagSafe LED control, and in-app update notices (Sparkle/EdDSA) — plus three UI themes, a statistics dashboard, the menu-bar battery glyph (fill level / percentage / low-battery red), and zh/en bilingual UI. This is the simplification batch: the **auto-discharge automaton is retired** (the manual “Discharge to Limit” button and the opt-in CHIE hysteresis fallback remain), the **Shortcuts fallback channel is retired** (the App's built-in rootless set path is the only execution channel), the sub-80% enforcement sheds its “experimental” label, and the degraded-state write value is unified to `max(target, 80)`. Core charge limiting and the menu-bar GUI completed end-to-end acceptance on real hardware (macOS 26 / Apple Silicon): install → limit → discharge recovery → sleep/wake → uninstall; macOS 27 capabilities were validated on GA hardware (see CHANGELOG and docs/SMC-NOTES.md §11). Feedback and trial are welcome; interfaces and behavior may change.

## Features

- **Any charge limit (60–100%)**: on macOS 26 via the control backend; on macOS 27, 80–100% via the App's built-in rootless limit execution (immediate read-back verification — the only execution channel, no shortcut needed) and sub-80% genuinely enforced via the system-native charge-limit channel (relies on a system private preferences domain and may break with a macOS update — automatic fallback to 80% with a banner, plus hourly self-healing probes)
- **Hysteresis**: charging stops at the limit and only resumes after self-discharge down to the recovery threshold (default: limit −2%), avoiding frequent on/off cycling
- **Charge-side thermal pause**: by default charging pauses automatically at battery ≥ 40 °C and resumes below 37 °C (hysteresis debounce), with thresholds configurable on the General page; no hot restart of charging after a thermally terminated discharge. On macOS 27 (since 0.23.30-alpha) the pause is enforced through the charge-limit domain: the limit is temporarily lowered to the current charge level while hot and restored after cooling — the system charging agent follows with a delay of a few minutes, and Cellar does not intervene during system-initiated maintenance charge-to-full / calibration sessions
- **Smart fan cooling** (new in v1.1, off by default): automatically boosts the fan when the temperature exceeds a configurable threshold (adjustable threshold/speed; constant-speed, two-stage and full-speed strategies; since v1.12 both left and right fans are taken over in sync on dual-fan machines, single-fan machines unchanged); exiting or any anomaly restores system fan control automatically, with write-read-back verification and runtime capability checks (auto-disables on unsupported machines)
- **In-app updates** (since 0.23.3, Sparkle 2): checks for new versions automatically once a day; the About page's “Check for Updates” button triggers a manual check anytime. When a new version exists, Sparkle shows its standard update window (Install / Skip This Version / Remind Me Later); the update package is **verified against an EdDSA signature** before it can be installed, and nothing is downloaded or installed automatically
- **Charge schedule** (new in v1.6, off by default): automatically switches the charge limit or fully unlimited charging by weekday and time window (up to 8 entries, 30-minute granularity); edge-triggered — the policy is snapshotted when a window opens and restored when it closes, so manual changes inside a window only last until it ends
- **Charge to Full once**: temporarily charges to 100% (e.g., for a full battery before a trip); automatically restores the charge limit on completion; for full battery calibration use one-click calibration (below)
- **Discharge to Limit**: temporarily disconnects the adapter and runs on battery until the charge drops to the limit target, then automatically restores (real-time supply power visualization; support conditions below)
- **Root-free read-only monitoring**: charge level, charging/discharging state, voltage, current, temperature, cycle count, battery health, design/full charge capacity, cell voltages, adapter details
- **CLI + root daemon**: one install, automatic management at boot; `doctor` one-command nineteen-point diagnostics (device compatibility, native-limit coexistence, MagSafe LED, charge-limit execution channel (restore/reconciliation) and MCL reconciliation)

## GUI (App)

A menu-bar icon resident GUI (App/CellarApp.xcodeproj), sharing the same core and daemon as the CLI.

### Feature overview

- **Menu-bar battery panel**: charge arc, limit range, live status line (level / charging state / temperature / cycles / health / adapter / CPU surface temperature / left & right fan speeds); limit and hysteresis adjustable directly in the panel
- **Menu-bar battery glyph**: self-drawn fill-level form (continuous proportional fill + charging bolt / maintenance plug badge + low-battery red) with a percentage toggle; plug/unplug badges switch instantly from the live system power state
- **Power-flow graph**: real-time visualization of three states — adapter supply / floating at stop / battery supply — including measured battery-side power and live adapter wattage
- **One-shot actions**: “Charge to Full once” (charges to 100% then automatically restores the limit) and “Discharge to Limit” (adapter off, automatically restores when the level drops to the target)
- **Battery calibration**: one-click four-phase calibration (full charge → rest/balance → discharge to 10% → restore limit), fully notified, cancellable anytime, auto-aborted on reboot
- **Automation page (v1.6)**: charge-schedule card — master switch, entry add/edit/delete (seven-weekday picker / 30-minute-granularity start/end / charge limit or unlimited charging), an “Active” badge on the currently matching entry; local notifications on schedule entry / restore
- **Themes**: native minimal / Cellar Amber / Industrial Gauge themes with instant switching, light/dark adaptive; zh/en bilingual
- **Settings window**: appearance switch, launch at login, login-item repair, update check (About page), notifications entry
- **First-launch 4-step onboarding**: welcome → environment check (conflict gate) → daemon install authorization → set limit
- **Notifications**: limit reached, write failures, external writer conflict, action complete / safe abort, calibration progress, and more (action-class exempt from cooldown)
- **Launch-at-login item**: resident in the menu bar at login
- **Embedded root daemon**: registered and managed together with the App by the system framework (SMAppService)

### Updating the App (important)

- **In-app updates (from 0.23.4)**: About page → “Check for Updates” → Sparkle's standard update window → after your confirmation, download, EdDSA verification and installation happen automatically (**nothing is downloaded without your confirmation**). First-release bootstrap note: when 0.23.3 ships there are no existing users to serve yet, so **starting from 0.23.4** earlier versions begin receiving update prompts via the appcast; before that, upgrade manually per the routes below. Note: daemon updates still require “Uninstall daemon → replace the App → reinstall the daemon” or a CLI reinstall (an in-app update replaces the App bundle while the daemon registration still points at the old one — open the panel after updating and confirm the daemon version line).
- **App-managed route (panel install)**: first “Uninstall daemon” in the panel → replace Cellar.app → open it → “Install daemon” in the panel. **Overwriting the App directly with `rm`/`cp` can prevent the daemon from starting** (stale system registration cache; symptom: repeatedly failing daemon spawns). If it already happened: restart the Mac and reinstall, or switch to the manual route per the matrix below to restore charge limiting (the panel pending state also offers a “remove stale registration” exit).
- **Manual route (CLI install)**: replacing Cellar.app does not affect the daemon; but a daemon upgrade requires re-running `sudo .build/release/cellar install`.
- When both routes coexist, the panel shows migration guidance; `cellar doctor` item 9 reports the daemon registration state.

**Dual-route choice matrix**:

| Scenario                                        | Recommended route     | Reason                                                                          |
| ----------------------------------------------- | --------------------- | ------------------------------------------------------------------------------- |
| Regular everyday use                            | App-managed (panel)   | Installs/uninstalls together with the App; managed uniformly in System Settings |
| Developers/testers replacing the App frequently | Manual (CLI)          | Daemon decoupled from the App bundle; replacing the App has zero impact         |
| Repeated spawn failures on the managed route    | Manual (CLI)          | Deterministic recovery, bypasses system registration-cache issues               |
| Manual-route users returning to managed         | Panel migration guide | Clean up manual residue first, then install via the panel                       |

### Discharge to Limit (support conditions and safety notes)

- **Support conditions**: macOS 26+ (Tahoe control backend; macOS 27 uses the CHIE discharge control plane, restored in 0.20.0) and firmware with a discharge-control key (`cellar doctor` item 11); the panel hides the feature otherwise.
- **Behavior**: temporarily disconnects adapter supply (the system switches to battery power) and automatically restores the adapter and charge limit once the level drops to the limit target. During discharge, a 60% charge-level hard floor and a 40 °C auto-abort apply; a daemon crash automatically restores charging; discharge is refused while the lid is closed and auto-aborted (with restore) if the lid closes mid-run.
- **Warning**: during discharge, **all USB / external devices lose power momentarily** (external drives being written to can lose data — remove them first); an external display with the lid closed may fall asleep.

### Install requirements (must)

**Cellar.app must be placed in `/Applications`**. The embedded root daemon is launched by launchd; empirically, launchd refuses to spawn the process from deep paths such as the home directory (repeated spawn failures, while the same binary runs fine as a user-space process); installed in `/Applications`, the daemon persists normally. Do not run the App directly from the Downloads folder or similar locations.

### First launch of the unsigned app

The App is ad-hoc signed and not notarized; on first launch, if it reports “App is damaged” or cannot be opened:

1. **Primary path (GUI)**: try opening it once (it may be blocked) → open **System Settings → Privacy & Security**, find the “**Open Anyway**” prompt for Cellar in the Security section → click it, confirm, then launch the App again
2. **Note (command line)**: if no such prompt appears, run `xattr -cr /Applications/Cellar.app` in Terminal to clear the quarantine flag, then reopen

(The right-click → “Open” bypass has been removed since macOS 15; do not attempt it.)

### First-launch onboarding (4 steps)

1. **Welcome**: what Cellar is; it will install a root daemon and take over charge limiting (60% floor explained)
2. **Environment check**: scans the machine for other charge-management software/daemons; exact hits block installation, suspected hits require confirmation to continue
3. **Install daemon**: click Install → authorize in the System Settings “Login Items” prompt → continues automatically after authorization
4. **Set limit**: choose the limit target (60–100%) and hysteresis bandwidth; done

Closing the panel mid-flow loses no progress; reopening continues the onboarding.

### Uninstall

Panel → Uninstall (deregisters the daemon, restores default system charging), then move Cellar.app to Trash. On machines where a manual LaunchDaemon was previously installed via CLI, the panel first shows migration guidance.

### Mutual exclusion with other charge-management tools

Cellar must be used exclusively with other charge-management tools/daemons: both sides may write the same charging-control key, and running simultaneously interferes (Cellar’s write-after-read verification detects external writers and explicitly warns). Stop or uninstall other charge-management software before installing; `cellar doctor` also scans installed similar tools (installed directories and running processes, two levels).

## System requirements

| Component   | Requirement                                                                                                                                                                                                                                              |
| ----------- | -------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| Machine     | Apple Silicon MacBook                                                                                                                                                                                                                                    |
| OS          | macOS 26+ (26 validated on real hardware; 27 GA validated on real hardware — discharge via CHIE, sub-80% via the native charge-limit channel, power-telemetry fields honestly absent); earlier systems use the experimental Legacy backend (unvalidated) |
| GUI (App)   | macOS 26+ (hard requirement)                                                                                                                                                                                                                             |
| Permissions | Reads need no privileges; writes go through the root daemon (CLI needs `sudo`; App is authorized via System Settings, admin account required)                                                                                                            |

## Build & install

Requires the Swift 6 toolchain (Xcode or Command Line Tools); building the GUI App requires Xcode 26.

```bash
git clone https://github.com/chaojimaimi/cellar.git
cd cellar
swift build -c release

# Install the root daemon (copies the binary + registers the LaunchDaemon + starts it)
sudo .build/release/cellar install
```

GUI route: open `App/CellarApp.xcodeproj` in Xcode and build; place the resulting **Cellar.app into /Applications** and run it (install requirements under “GUI (App)”).

**Release maintainer note (Sparkle update signing private key, since 0.23.3)**: the EdDSA private key for in-app updates lives in the **login keychain** of the release machine (generated by `generate_keys` from `sparkle-project/Sparkle`). **Losing the private key breaks the update chain** — old clients only trust the original public key, and rotating it requires shipping an extra transitional release. Back it up: Keychain Access → login keychain → search for “Sparkle_EDSA (ed25519)” → export and store offline; the release script `Tools/package-release.sh` step 8 signs the zip with `sign_update` from the same keychain and generates appcast.xml (three-assertion release discipline in `docs/SMC-NOTES.md` §11.18).

## Usage

```bash
cellar status          # status overview (backend, level, charging state, control key, daemon state)
cellar status --json   # same, machine-readable JSON (daemon/route/local sections, for scripting)
cellar doctor          # nineteen-point diagnostic report (exit codes 0/1/2 usable in scripts)
cellar doctor --devices  # single-line device compatibility output (welcome in issue reports)
sudo cellar set 80     # set limit 80% (range 60–100; --hysteresis n available)
sudo cellar disable    # stop limit management, restore default system charging
sudo cellar enable     # restore limit management
sudo cellar uninstall  # uninstall and restore default system charging
```

- `cellar status` / `doctor` give trustworthy conclusions without `sudo`
- `cellar status --json` emits single-line JSON (readable by `jq`): `.daemon` is the daemon state (keys mirror the internal status struct; extension fields absent on older daemons are omitted; `.daemon.scheduleJson` holds the schedule config as a nested JSON string), `.route` is the install route, `.local` holds local battery readings; when the daemon is unreachable `.daemon` is `null` and exit codes are unchanged. Example: `cellar status --json | jq -r '.daemon.upperLimit'`
- after either the daemon or the CLI is updated, re-run `sudo .build/release/cellar install` to upgrade
- `cellar doctor` detects other charge-management tools on the machine (installed directories and running processes, two levels) and warns about coexistence

## Security & design

- **60% hard floor on the limit**: enforced at three layers (CLI parameter validation / XPC permission and re-check / daemon policy construction); persisted files cannot bypass it
- **Recoverability**: SIGTERM, `disable`, and `uninstall` all automatically restore default system charging; a daemon crash is re-pulled by launchd, which immediately reconciles state
- **Least privilege**: reads need no privileges; writes converge on a single root daemon; XPC mutation commands accept only root, or (non-root) admin-group (gid 80) membership **plus code-identity pinning** (0.23.13+: App-route deployments verify the client's code identity against the daemon's self-derived App-bundle anchor — exact main-executable path + bundle identifier + valid signature, fail-closed; manual CLI-route installs have no trusted anchor and keep the plain admin gate), with a type whitelist and rate limiting
- **No silent failures**: write-after-read verification; verification failures (including external writer conflicts) are reported as typed errors
- **System Settings charge limit vs. Cellar (macOS 27, three-branch model)**: a concrete value in System Settings → the native limit dominates (stop Cellar if you only want the native one); while Cellar enforces → the system limit is released to 100% and Cellar's target takes over the stop point (the normal prerequisite); **dragging System Settings to 100% by hand is NOT an off switch — it disables the native mechanism entirely** (the battery then charges freely to 100%). Use Cellar's stop button to disable limiting; the Cellar slider is the single source of intent, any System Settings override is surfaced on the readback line, and a disabled mechanism is detected and restored within 30 seconds (see [FAQ Q16](docs/FAQ.md))
- **No telemetry**; outbound network = the Sparkle update channel (one read-only appcast GET per day + the update package download after you confirm an install; `SUSendSystemProfile=false` — no system profile is sent with any request). The first third-party runtime dependency is [Sparkle 2](https://sparkle-project.org) (MIT-licensed, used only by the App for update checks/EdDSA verification; the CLI and daemon remain third-party-dependency-free)

## Validation

```bash
swift run CellarCoreCheck   # 942 scenarios, hundreds of checks: exhaustive decision-matrix
                            # enumeration (800+ boundary combinations), packing/parsing,
                            # XPC validation, policy persistence, action state machine,
                            # notification classification, discharge safety gating,
                            # topoff sub-80% channel, localization completeness
bash Tools/coverage.sh      # state-machine line-coverage gate (scoped to Control/Daemon
                            # pure logic, ≥80% · currently 92.11%)
swift run CellarUICheck     # UI snapshot comparisons (three-style matrix; currently 426
                            # authoritative cases)
                            # + localization gate (477 keys × en/zh-Hans)
```

Hardware-in-the-loop acceptance (install → limit → discharge recovery → sleep/wake → uninstall) is performed with each version release; recorded in CHANGELOG.

## Roadmap

- ✅ **Phase 2 (0.2.0-alpha)**: menu-bar App (GUI); `install` via the system framework
- ✅ **Phase 3 (0.3.1-alpha)**: theme system, Charge to Full once, Discharge to Limit, power flow, battery health, zh/en bilingual, snapshot matrix, eleven-check `doctor`
- ✅ **Phase 4 (0.4.0-alpha)**: battery protection round — charge-side thermal pause, optional auto-discharge, one-click battery calibration, instant enforcement on plug/unplug
- ✅ **Phase 5 · v1.1 (0.5.0-alpha)**: smart fan cooling (released) — automatic fan boost above the temperature threshold, opt-in off by default, three speed strategies, runtime capability verification, automatic restoration of system control on anomalies
- ✅ **Phase 5 · v1.2 polish batch (0.6.0-alpha / 0.6.1-alpha)**: low-corner lightweight panel footer + adaptive settings window height and sectioned visual polish (released)
- ✅ **Phase 5 · v1.2 dashboard (0.7.0-alpha)**: live dashboard main window + sidebar navigation (power flow / charge gauge / time estimates / health profile) + charge control / general / appearance / about pages + settings window retirement (released)
- ✅ **Phase 5 · v1.3 statistics (0.8.0-alpha)**: SQLite periodic sampling + battery level / temperature / power history charts + max capacity trend (released)
- ✅ **Phase 5 · v1.4 calibration scheduling (0.9.0-alpha)**: calibration page with status / schedule / last-run cards + automatic periodic calibration — overnight window, opt-in off by default, deferred when conditions unmet, cancellable anytime (released)
- ✅ **Phase 5 · v1.5 thermal protection completion (0.10.0-alpha)**: configurable charge-side thermal thresholds (pause 35–45 °C / hysteresis 1–8 °C, defaults 40/37 unchanged) + derived resume point + thermal guard extended to charging-enable paths (Charge-to-Full / calibration) (released)
- ✅ **Phase 5 · v1.6 automation (0.11.0-alpha)**: charge schedule (auto-switch limit / unlimited charging by weekday and time, edge-triggered with enter-window snapshot restore) + `status --json` CLI scripting (released) — Shortcuts integration discontinued: AppIntents hard-requires a signing Team ID, and the project stays ad-hoc-signed by decision
- ✅ **Phase 5 · v1.7 native charge-limit coordination (0.13.0-alpha)**: detection and coexistence with the macOS 26.4 native Charge Limit — registration-state detection (read-only powerd ChargeCtrlPolicy parsing), dashboard note & conflict banner (deep link to System Settings), calibration/charge-to-full guards, `doctor` coexistence check #15 + `status` native section; enforcement path unchanged (released)
- ✅ **Phase 5 · v1.8 MagSafe LED control (0.14.0-alpha)**: take over the MagSafe 3 charging-indicator LED (follow system / off / green / amber) — daemon tick correction + conflict latching (detection of MagHue-class tools) + restore on exit; same-batch walkthrough polish (released)
- ✅ **Phase 5 · Style C Tier 2 polish + action vocabulary shrink (0.15.0-alpha)**: gauge inner tick ring, fine panel grid background, expanded monospaced numerals; “step-up boost” one-shot action retired (zero config migration) (released)
- ✅ **Maintenance batch (0.16.0-alpha)**: menu-bar percentage toggle, MagSafe LED switching flicker fix, onboarding guard copy alignment, unsigned-app Gatekeeper guidance (released)
- ✅ **Phase 5 · v1.11 telemetry batch (0.17.0-alpha)**: live adapter wattage (power-flow live numbers), dual fan temperature sources (battery / CPU surface temperature), window title-bar battery icon (released)
- ✅ **Maintenance batches (0.18.x-alpha)**: deployment walkthrough fixes (schedule all-day windows, in-panel time picker, left/right fan status rows, etc.) + six rounds of menu-bar battery glyph iteration (self-drawn bitmap final form: continuous proportional fill + charging/maintenance badges + low-battery red) (released)
- ✅ **Phase 5 · v1.12 dual-fan synchronized takeover (0.19.0-alpha)**: smart fan cooling extended to per-fan slot state machines for left and right fans (F1 write-path spike verified first), doctor fan section dual-row expansion, backward-compatible XPC payload; single-fan machines unchanged (released)
- ✅ **Maintenance batch (0.19.1-alpha)**: menu-bar battery badge freeze fix — badges now switch instantly on plug/unplug (live system power state) instead of requiring a panel click to refresh (released)
- ✅ **Maintenance batch (0.19.2-alpha)**: CPU optimization while the main window is visible — power-flow diagram flow-dot animation capped at 30 fps (halves per-frame cost on 60 Hz displays, quarters it on 120 Hz) with unchanged dot period and identical visuals (released)
- ✅ **Maintenance batch (0.19.3-alpha)**: power-flow semantics fix — the three external-power triangle figures now come from one telemetry snapshot (the triangle closes exactly), a new “battery assist” form renders an undersized adapter supplemented by the battery, battery-card signs follow measured flow, and the adapter’s “rated” wording becomes “negotiated” (PD contract tier) (released)
- ✅ **Maintenance batch (0.19.4-alpha)**: battery-assist display unification (closing the known form registered in 0.19.3) — the panel flow row, power-segment wording, current-direction word, header badge, adapter-card status word, and gauge bolt badge now all follow the measured FlowDiagramKind verdict (the three-state PowerFlow enum is retired); no more false “Charging” during battery assist, and the unplug-transient direction word now reads “discharging” (a registered semantic correction) (released)
- ✅ **Maintenance batch (0.19.5-alpha)**: flow-verdict staleness guard — “battery assist” requires two consecutive frames of negative measured BatteryPower with a confirmed telemetry generation change (latched); charge/start transients no longer reverse direction from ~30 s stale telemetry (calibration charge-phase incident close-out); the unconfirmed window honestly shows fewer figures and direction words follow the freshest policy state (released)
- ✅ **Maintenance batch (0.19.6-alpha)**: auto-discharge replug-gate re-arm — after schedule-window or slider limit decreases, auto-discharge takes over automatically (an intentional limit decrease now clears the “replug adapter required” re-trigger gate); the battery no longer floats at the old limit (released)
- ✅ **Maintenance batch (0.19.7-alpha)**: General-page fan section polish — controls re-seed when daemon status arrives (fixes the stale 37 °C battery-source display after cold launches), parameter commits switch to fine-grained pending (only the touched control dims; the whole section no longer flickers), and mid-flight commits are queued in a single slot and re-sent automatically (released)
- ✅ **Maintenance batch (0.19.8-alpha)**: macOS 27 compatibility — battery temperature source moved to SMC sensors (macOS 27 removed the ioreg Temperature key; telemetry/statistics no longer fail wholesale), doctor states honestly that charge enforcement is unavailable on macOS 27, CFBundleVersion increments with every release (released)
- ✅ **Hotfix (0.19.9-alpha)**: macOS 27 compatibility completion — parser cross-dictionary fallback (DesignCapacity/NominalChargeCapacity and the gauge field family moved into the BatteryData sub-dictionary on macOS 27); monitoring fully restored on macOS 27 (released)
- ✅ **Maintenance batches (0.19.10–0.19.20-alpha)**: macOS 27 capability honesty + the charge orchestration channel (Shortcuts enforcement for ≥80%) + a series of menu-bar and power-flow polish rounds (released)
- ✅ **Phase 5 · macOS 27 capability restore (0.20.0-alpha)**: discharge control plane revived (CHIE backend + clamshell rejection gate), sub-80% limiting genuinely enforced via the system-native charge-limit channel (experimental; automatic fallback to 80% + hourly self-healing), orchestration readback verification (immediate read-back confirmation + mismatch backoff), and “Stopped” rendering for 0 rpm panel fans (released)
- ✅ **Robustness hotfix (0.20.1-alpha)**: subprocess reaping discipline eliminating the main-thread RunLoop reentrancy deadlock (real-hardware wedge events, sample-stack diagnosed) + heartbeat-stall self-restart watchdog + discharge events persisted to disk + install/doctor BTM corrupted-registration guidance (released)
- ✅ **Observation consistency & recovery (0.20.2-alpha)**: topoff state honesty persistence (degraded/strikes/off across restarts) + over-band lightweight reassertion (5 min cooled notify) + doctor/status current-enforcement wording alignment + package-release migrated to the built-in mount layout gate (released)
- ✅ **Simplification batch (0.23.0-alpha)**: auto-discharge automaton retired (manual “Discharge to Limit” + opt-in CHIE hysteresis fallback kept), Shortcuts fallback channel retired (built-in rootless set path is the only execution channel), sub-80% sheds the “experimental” label, degraded write value unified to max(target, 80), in-app update notices (read-only api.github.com at 0.23.0; Sparkle/EdDSA since 0.23.3) — zero wire changes
- 🚧 **Rootless execution & backup backend batch (0.21.0-alpha, this batch, in progress)**: charge-limit execution moved to the App-side rootless set path (80–100% without building a shortcut; the shortcut becomes a fallback; fullOnce revived + shutdown-residual reconciliation) + CHIE hysteresis backup backend (second lifeline when topoff fails; experimental opt-in, off by default) + calibration coexistence (pattern fingerprint “≥95% ∧ external ∧ charging ∧ target ≤90 sustained 5 min” → three-arm suppression — strikes/lightweight reassertion/App set assertions/domain follow-write hygiene all paused; auto-resume when calibration ends) + temperature Pack-layer parsing (macOS 27 GA exposes Temperature only at the Pack layer — parse chain “top level → Pack → SMC” defense-in-depth fallback) + GUI sub80 status detail (overview page four states + self-heal progress)
- 🎯 **v1.0 (graduation bar, not yet due)**: all three artifacts (CLI / daemon / App GUI) pass real-hardware walkthroughs + 30 days of observation without regression — upon passing, the feature surface freezes and the release cadence stabilizes

The full roadmap and design documents are published in the release notes.

## Contributing

Issues and PRs are welcome. Before submitting, run `swift run CellarCoreCheck` and `swift run CellarUICheck` to confirm all scenarios pass; building the App (GUI) requires Xcode 26. When reporting device compatibility, attach the `cellar doctor --devices` output (it contains no privacy fields such as serial numbers).

## License

[GPL-3.0](LICENSE)

## Disclaimer

This software is provided “as is” (see the LICENSE disclaimer). Battery charge/discharge behavior varies by hardware; please assess the risks yourself and keep a system recovery path available.
