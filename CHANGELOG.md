# Changelog

## v1.1.0-beta.1
Pre-release. Useful today for push-notification health and the WebUI. Google package deployment does not work yet: the manifests list no builds. v1.0 was never published; this release includes its changes.
- Health check of the push chain: Play Services, FCM socket, Doze, background app-op, standby bucket, each priority app
- Repair and Undo: fixes only what the check flags, recorded first and reversible
- Circle to Search card: readiness check and a manual test trigger
- New Settings: Monet seed, palette style and colour spec, blur, floating liquid-glass bar, back gestures, page scale
- Smoother WebUI motion, circular reveal on every colour change, calmer navigation lens
- The Google tab is now called Package; all three profiles (Lite, Standard, Full) are listed
- Fixed the Package tab showing "Blocked: NO" and the package listing failing on Android's shell
- Fixed the FCM socket count missing sockets on some `ss` output
- Dry run (`apply.sh --dry-run`, Plan), confirmations, exit codes, log levels, diagnostics redaction, settings migration
- 294 stub-based tests; nothing here replaces testing on more devices

  Details:
  - `health.sh` is read-only. Unreadable state is reported as unknown, never guessed.
  - `repair.sh plan|apply|undo|list`: repairs are managed state that `apply.sh` re-applies; only a fixed allow-list can be written. Xiaomi's no-restrict list is touched only with `--vendor`.
  - `cts.sh check|test`: HyperGSM does not hook the launcher. The long-press gesture comes from the ROM or an LSPosed module such as MiCTS or XGoogle.
  - Monet palettes come from `monet.js`, an approximation of Material 3 (CIE L* tones, not Google's HCT).
  - Dialogs and the log panel close with the back gesture first, then pages go back in the order visited.
  - See `docs/V1.1-STATUS.md` for what ran on a real device and what only ran against stubs.

## v1.0 (never published, included in v1.1.0-beta.1)
First stable release candidate. Bug fixes, validation, reliability and release preparation; the WebUI now carries the HyperTouch motion and appearance work.

**Fixes**
- Planner: a package that is installed but not managed by HyperGSM is `external`, whether or not the manifest has a usable build for it (it used to show as blocked).
- Uninstall restores the state HyperGSM recorded before it changed anything (components, app-ops, Doze whitelist). It never "enables everything", so a component you disabled yourself stays disabled. Whatever cannot be restored is listed in `/data/adb/hypergsm-uninstall-report.txt`.
- A failed payload build could leave untracked partial files that a later rebuild never removed. Paths are now recorded before they are created and cleaned up by the next successful build.
- The boot-loop guard counted a boot whose payload build had failed and then quarantined the payload on the next boot, the first that really mounted it. Only boots where the payload is in place are counted.
- A killed job could be reported as still running when its process was a zombie.
- **Android shell compatibility (found on a real device):** the Google tab showed "Blocked: NO" and shifted columns. The shell on Android (mksh) reads an unquoted `|` inside `${var#pattern}` as alternation, so `${sel#NO|}` stripped nothing. The four affected lines in `gctl.sh` and `plan.sh` now quote the pipe, and a lint test keeps it that way.
- **Package listing** had no real fallback: `cmd package list` could exit 0 with no output and the engine reported "package listing failed". It now tries four listings (with and without `--show-versioncode`, through `cmd` and `pm`), accepts one only if it contains `package:` lines, and reads a missing version from `dumpsys`. `gctl.sh info` reports which one works (`PKG_LIST`). `list_has` no longer needs awk.
- A package that is already on the device no longer shows a "Blocked" line in the Google tab.
- Settings migration no longer treats `CONF_VERSION=10` (or any value starting with 1) as version 1.

**Release hardening**
- `apply.sh --dry-run`, `gctl.sh plan <profile>` and Google > Tools > Plan show what would happen and change nothing.
- Confirmation sheets for the Aggressive profile, deploying or removing Google packages, reset and reboot.
- Documented exit codes (`docs/ERROR-CODES.md`). `apply.sh` exits 8 when it finished but skipped single steps; the WebUI shows that as a warning. A busy job returns 6.
- `LOG_LEVEL` (`error`, `warn`, `info`) for the module log.
- Diagnostics are redacted at collection time (IPv4/IPv6, MAC, e-mail, device ids).
- Configuration migration (`migrate_conf.sh`, `CONF_VERSION=6`) keeps every value, adds new keys, keeps unknown keys, and resets the profile only for pre-v0.3 files.
- The installer records the root manager and its version code (About page, System info, bug reports) from documented variables only.
- Release metadata points at https://github.com/sandtomatowich-hubexe/HyperGSM.

**WebUI**
- New look and motion from the HyperTouch WebUI: page slide with parallax, glass lens under the active tab, swipe between pages, circular theme reveal, frosted pull-down sheets, activity log panel.
- New Settings page: theme, accent (HyperGSM or Monet), wallpaper, motion, page transition, exit direction.
- HyperGSM icon (transparent background) in the top bar, About page and favicon, with a soft accent glow. Default colours follow the banner (cyan to violet). The log button is accent-coloured and shows a dot when there is activity.

**Tests**
- `tests/run.sh`: stub-based suite (original-state restore, planner, deployment crash matrix and injected faults, boot-loop guard, jobs, redaction, migration, WebUI consistency). No device is touched.

**Not changed**
- Still no Google builds in the manifests. Lite stays unproven until a verified build is added and tested on a device (`docs/LITE.md`).
- No framework patch, no overlays, no APEX.

## v0.8
- **Planner fix 1 (config vs app):** config packages (permission/sysconfig files) are classified separately from Android packages. They are planned only when something that needs them is being deployed, when the profile lists them, or when an already-managed one has a newer pinned build; otherwise the action is `unneeded`. Unknown package kinds are refused; a stray `package` field on a config entry is ignored.
- **Planner fix 2 (unknown is not absent):** if neither package listing returns package lines, the installed state is unknown and no install or update is planned from it (positive `pm path` evidence still counts). A listing that names a package without a versionCode now counts as present. The WebUI shows "State unknown".
- All other planner decisions are unchanged, verified against the v0.6 planner.
- Docs: `RECOVERY-STAGING.md` (design only; staging support is not installation support), verification registry in `COMPATIBILITY.md`, updated `KNOWN-GAPS.md`.
- No installation, recovery or system change was made. v0.7 was never released; use v0.8.

## v0.7
- **Read-only inventory** (`google/inventory.sh`, `gctl.sh inventory`, WebUI Google > Tools > Inventory). Observation and origin are separate: origin is `unknown` unless HyperGSM manages the package, an enabled root module supplies the path, or you declared it in `baseline.tsv`. Boot state, partition fields, flags, paths and install times never feed origin. See `docs/INVENTORY.md`.
- `pm path` falls back to `dumpsys package` (the binder error seen on the development device is handled); unreadable fields are `unavailable`, never guessed.
- The planner's reason text for packages that are already installed now includes what was observed. **Decisions are unchanged**, verified against the v0.6 planner.
- KernelSU-family hints: active metamodule (documented `/data/adb/metamodule` link), and whether the Google payload would be mounted.
- Architecture and compatibility documents for multiple installation environments (design only): `docs/ARCHITECTURE.md`, `docs/COMPATIBILITY.md`. Known gaps awaiting approval: `docs/KNOWN-GAPS.md`.
- No installation, deployment or system change was made in this version.

## v0.6
- **Content checks before staging.** `apkcheck.sh` reads the package name, versionCode, split name and signing certificate from every APK itself and compares them with the manifest pins (and with the optional `google/trusted-certs.json`) before anything is staged. Garbage or unsupported input fails closed. The certificate is extracted from the APK Signing Block; the signature itself is not cryptographically verified on the device. `APK_CHECK=0` disables it, `REQUIRE_TRUSTED_CERT=1` makes a trusted-certificate entry mandatory.
- **Crash-safe deployment.** A deployment is one journaled transaction with a single commit point. A power cut or kill at any step leaves the Google environment entirely old or entirely new, never mixed. `post-fs-data.sh` finishes or undoes an interrupted deployment before modules are mounted. Removal and payload rebuilds are journaled too, orphaned store directories are cleaned up, and a dependency and allowlist completeness check runs before anything live changes.
- **Provenance is mandatory for every build added:** source name and URL, retrieval date, license, redistribution terms and verification data. Builds that may not be redistributed are import-only (no download URL). Config files bundled in the zip must have redistributable terms. `docs/SOURCES.md` is generated from the manifests.
- Maintainer tool: reads package and versionCode from the APK and refuses mismatches, new `inspect`, `trust`, `sources` commands, and `validate --release` (provenance and trusted certificates mandatory).
- Full profile skeletons for Gemini, Google Clock and Google Weather (no builds). Quick Share is a Play Services feature and is tracked in `docs/UNVERIFIED.md` until an example is available.
- Schema stays 2 and v0.5 manifests and settings still load. Provenance is documentation, not a device gate.
- System info shows the ROM's privileged-permission enforcement mode.

## v0.5
- Manifest schema 2 (schema 1 definitions still load): `partition` (system, product, system_ext), explicit config/XML destinations (`etc`), `post_boot_grants`, `unsupported`, `kind: config`, `selected` (pin), per-file `role`/`split`, `splits_required`, `cert_sha256`, `package`, `type`.
- Placement now follows the MindTheGapps layout: product and system_ext payloads go to `system/product` and `system/system_ext`, and each privileged app needs a privapp-permissions allowlist in its own partition or it is refused.
- Strict deployment gate. A build is deployed only when it is supported, compatible (SDK, ABI), pinned, and fully verified (package name, SHA-256 and size per file, signing-certificate SHA-256, complete split set). Otherwise the package shows as blocked with the reason.
- Versions are never picked automatically: with several builds a package must be pinned, and a pin that points to an older build never downgrades what is deployed.
- Play Services as an APEX is refused. A non-APEX build must be verified on the target ROM before it is listed.
- Separate pinned app manifest `google/apps.json` (Chrome, Gmail, Maps, Photos, Drive, Contacts, Calendar). The core manifest holds only the MindTheGapps-based components. Optional remote manifests per file (`MANIFEST_URL`, `APPS_MANIFEST_URL`) are used only with a higher revision and follow the same rules.
- `grants.sh`: applies a package's `post_boot_grants` once per build after boot, never re-granting what the user revoked.
- New "Deployment report" tool and `gctl report`: build fingerprint, manifest revisions, pinned versions, staged file hashes.
- Maintainer tool rewritten: certificate pinning (apksigner or signing-block parser), split sets, config packages, `pin`, `check` (re-hash downloads against the manifest) and strict `validate`.
- Docs: `docs/LITE.md` (reproducible Lite procedure and acceptance checklist) and `docs/UNVERIFIED.md` (research findings kept out of the code, including the FCM Guard finding).
- The WebUI shows the pinned version and why a package is blocked.
- The bundled manifests list no builds, so nothing can be deployed until verified builds are added.

## v0.4
- New: **Google Services Manager**, a modular component under `google/` with its own WebUI page.
  - Profiles: Lite (Play Services, Services Framework, Play Store), Standard (+ Chrome, Gmail, Maps, Photos), Full (+ Contacts, Calendar, Drive). Profiles and packages are plain JSON and easy to extend.
  - Manifest-driven packages: per-package variants (ABI, minimum/maximum SDK, versionCode), dependencies (`requires`), conflicts, and a mandatory SHA-256 for every file.
  - Compatible variant selection from the device ABI list and SDK. Split APKs are supported (all files of a variant go into one app folder).
  - Download engine with retries and resume (curl or wget), plus an offline import folder (`/sdcard/HyperGSM/import`). Files without a checksum are refused.
  - Systemless deployment into the module's `system/app` and `system/priv-app`. The system partition is never modified. Permission allowlists and sysconfig files are shipped per package.
  - Never downgrades, never replaces a build that is already on the device, and skips packages that are already present but not managed by HyperGSM.
  - Background jobs with live progress, cancel and retry. Interrupted deployments are rolled back automatically on the next run.
  - Boot-loop guard: if the first boot after a deployment does not finish, the next boot disables the Google payload automatically.
  - Update check (optional remote manifest via `MANIFEST_URL`), post-boot verification, per-package removal for optional apps.
- New: `tools/hypergsm-manifest.py` (maintainers) to add verified packages to the manifest and validate it.
- New: `post-fs-data.sh` for the boot guard and payload rebuild after module updates.
- Settings are kept when updating, and `MANIFEST_URL` was added to `settings.conf`.
- The manifest ships with no package builds. Add verified builds before deploying (see README).

## v0.3
- Fixed: the Diagnostics button froze the WebUI and crashed the root manager. Diagnostics now run in the background, the WebUI polls for the result, and the output is limited to 20 KB of plain ASCII.
- Fixed: the Battery page had no clear way to set a profile. Profiles are now a selectable list with an explicit "Apply profile" button and an ACTIVE tag.
- Changed: GMS profiles now apply on any ROM, including CN. Previously they were ignored on CN. The default is Off on CN and Balanced on Global, chosen at install.
- Changed: with the Off profile, Google services are kept unrestricted. Balanced and Aggressive leave them to the battery profile.
- Removed: the ROM mode override (it is no longer needed) and the duplicate Apply buttons.
- Removed: about 8 KB of unused CSS and dead code inherited from the sample UI.
- Settings are kept when updating from an older version.
- Shell scripts and WebUI cleaned up and checked.

## v0.2
- Fixed: the WebUI button was missing in the root manager. The WebUI folder is now `webroot`, which is where KernelSU, APatch and MMRL look for it.
- Fixed: the author tag in `module.prop` now reads Sep.
- Diagnostics output now writes to `webroot/diag.txt`.
- README updated for the WebUI location.

## v0.1
- First test build.
- Notification fix for GMS and priority apps without framework patching.
- CN sysconfig allowlist for Play Services.
- Global GMS battery profiles (Off / Balanced / Aggressive).
- WebUI with status, priority apps, profiles and diagnostics.
