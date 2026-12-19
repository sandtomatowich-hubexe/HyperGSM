# Minimal, reproducible Lite deployment

**Lite** = Google Services Framework + Play Services + Play Store, plus the two config packages that carry their
permission allowlists and sysconfig files. Nothing else. Standard and Full wait until Lite passes real-device testing.

Status: **not yet proven.** The bundled manifests list no builds. Play Services as an APEX is unsupported and a non-APEX
build has not been verified on the target ROM. Do not assume either works.

## Target
Record it with every test: device codename, `ro.build.fingerprint`, Android/SDK level, ABI, and the value of
`ro.control_privapp_permissions` (System info shows it; `enforce` means a wrong allowlist can stop the boot).
First target: Poco X6 Pro (`duchamp`), HyperOS CN 3.0.305, Android 16, `arm64-v8a`.

## What is enforced before anything is staged
| Check | Where | Source of truth |
|---|---|---|
| SHA-256 and size of every file | plan, fetch, verify, deploy (re-checked) | manifest |
| Package name | read from the APK (`apkcheck.sh`) | manifest pin |
| versionCode | read from the APK | manifest pin |
| Split names and base/split roles | read from the APK | manifest pin |
| Signing certificate | extracted from the APK Signing Block | manifest pin **and** `trusted-certs.json` |
| Pinned selection, SDK/ABI, supported type | plan | manifest |
| Privapp allowlist in the app's own partition | plan and deploy | the packages being deployed |
| Dependencies of every package present | deploy, before the commit | manifest |

Limit: the certificate is extracted, not cryptographically verified, on the device. Use `apksigner` when writing the
manifest (the tool does) and keep remote manifests off.

## A failed or interrupted deployment
Deployment is one journaled transaction with a single commit point. Killing the process or cutting power at any step
leaves the environment entirely old or entirely new. Recovery runs at every boot (before modules mount) and at the start
of every job. A boot that does not finish twice disables the payload automatically.

## Maintainer pipeline
1. **Reference.** MindTheGapps is the reference for placement and permission files only (GSF in `system_ext/priv-app`,
   Play Store and Play Services in `product/priv-app`, allowlists in the same partition as their apps).
2. **Before adding any file, record:** exact source URL, retrieval date, version, license or terms, redistribution
   status, and how it was verified. Google's apps are proprietary: treat redistribution as `unknown` (import-only) until
   shown otherwise. Config XMLs shipped inside the zip must be `permitted`.
3. **Inspect.** `tools/hypergsm-manifest.py inspect FILE...` prints package, versionCode, split and certificate. Use
   `apksigner` (Android build-tools) so the certificate is authoritative.
4. **Trust anchor.** `trust manifest.json --package P --sha256 H --source "how it was established"`.
5. **Add.** `add` / `add-config` need `--source-name --source-url --retrieved --license --redistribution` and, for
   builds, `--package-name --version --vcode --abi --min-sdk`. Use `--import-only` when redistribution is not permitted,
   and `--select` to pin.
6. **Validate and document.** `validate manifest.json --release`, `check manifest.json DOWNLOAD_DIR`, `sources manifest.json`.
7. **Release.** Tag, host only what may be hosted, update `update.json`.

## Device procedure
1. Flash HyperGSM, reboot, open the WebUI, go to **Google**.
2. Select **Lite** and apply. Every row of the plan must be `install`; a `blocked` row states why.
3. Reboot when asked. If the boot fails twice the payload is disabled automatically.
4. Save **Tools > Deployment report**.

## Acceptance checklist
- [ ] No blocked row for Lite; the content checks passed for every file.
- [ ] First boot after deployment completes (no second trial boot).
- [ ] `pm path` finds `com.google.android.gsf`, `com.google.android.gms`, `com.android.vending`.
- [ ] Installed versionCodes equal the pinned ones (Verify install shows OK).
- [ ] An open push connection (FCM) appears on Home after a few minutes.
- [ ] Play Store opens, a Google account can be added, an app installs.
- [ ] No repeated Play Services crashes in `logcat`.
- [ ] Interrupted-deployment test: kill the job mid-way, reboot, confirm the previous state is intact.
- [ ] Reset, reboot: the device is back to its original state.
- [ ] Deployment report and `docs/SOURCES.md` attached to the test record.

## Open questions this test must answer
- Does a non-APEX Play Services build work on this ROM? (Record the exact build.)
- Are the reference's init script and fs-verity certificate needed? They cannot be supplied systemlessly.
- Which runtime permissions need `post_boot_grants`?
- Are the reference's overlays needed for location?
