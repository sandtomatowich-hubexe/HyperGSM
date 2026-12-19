# Known gaps

## Fixed in v0.8 (approved)
1. **Config packages planned when every app is external.** Fixed. Config packages (permission and sysconfig files) are classified separately from Android
   packages and are planned only when a package that needs them is being deployed, when the profile lists them itself, or when an already-managed one
   has a newer pinned build. Otherwise their action is `unneeded`. Unknown package kinds are refused. A stray `package` field on a config entry is ignored.
2. **Failing package listing read as "absent".** Fixed. If neither listing method returns package lines (error, binder failure or an empty answer), the
   installed state is **unknown**: only positive evidence counts (the listing, or `pm path` finding the package). Unknown never becomes an install or an update
   decision; the package is blocked with the reason. A listing that names a package without a versionCode now counts as present.
   Display: the WebUI shows "State unknown" and `gctl list` prints `?`.

## Remaining
3. **Certificates are extracted, not verified, on the device.** Pin at manifest time with `apksigner`; optional trusted list.
4. **The on-device AndroidManifest parser has only been tested on synthetic APKs.** It fails closed.
5. **Path collisions are not checked at directory level.** Example: Play Store's hidden system copy lives in `GooglePlayServicesUpdater`, the manifest deploys to `Phonesky`. The installed-package check already stops the same-package case.
6. **An installed app with no build in the manifest is reported as blocked, not external.** With the shipped (empty) manifests, Lite on a device that already has the apps
   fails on the first app ("no builds in the manifest") although nothing needs deploying. This is unchanged v0.6 behaviour, outside the two approved fixes. Proposed fix: if the app is present and
   unmanaged, plan it as external regardless of builds. Needs approval.
7. **The planner needs a healthy package listing.** An empty listing is treated as a failure, by design.
8. **Recovery staging is design only** (`RECOVERY-STAGING.md`). No manager or recovery other than the one development device has been run.
9. **The inventory's `dumpsys` fixtures are partly synthetic** (flag lines were not in the supplied evidence).

## Added for v1.0
10. **No Google build is listed in either manifest**, so nothing can be deployed from a fresh install. A maintainer adds verified builds (`tools/hypergsm-manifest.py`) or the user imports their own files.
11. **Real-device validation of the Google deployment has not been done.** The deployment engine is covered by the stub-based suite (`tests/run.sh`), including crash and fault injection, but never ran against a real PackageManager or a real boot.
12. **The WebUI motion needs the View Transitions API and the Web Animations API.** On a WebView without them the UI falls back to instant changes (nothing breaks).
13. **The test suite runs under dash, not mksh.** Android's shell differs (it already broke once, see V1.0-STATUS bug 5). The suite has a lint for the known pattern, but only a run on a device proves the rest.
14. **Manager fields** (name and version code) are read from the documented installer variables only. A fork that does not set them shows "unknown".

## Added for v1.1.0-beta.1
15. **Circle to Search:** HyperGSM only checks readiness and sends a test trigger. The long-press gesture needs the ROM or an LSPosed module (MiCTS, XGoogle). The service-call trigger and the check's reading of the navigation mode (`force_fsg_nav_bar`) are unverified on HyperOS 4.
16. **Repairs** have only run against stubs. The Xiaomi no-restrict list is a community-reported mechanism and is touched only with `--vendor`.
17. **Page scale** uses browser zoom and has not been checked on a real WebView above or below 100%.
18. **System back button:** whether the root manager's WebUI window passes it to the page is unknown. The edge swipe does not depend on it.
