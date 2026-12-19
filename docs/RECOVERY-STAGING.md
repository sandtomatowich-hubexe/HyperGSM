# Recovery-staging adapter: design only

Status: **design. Nothing described here is implemented.** No partition writes, deployment changes or system changes are
approved. This document exists so the shared core and payload stay independent from recovery-specific logic, and so
compatibility is verified one environment at a time.

## 1. Four different things
| Term | Meaning | Who performs it |
|---|---|---|
| **Delivery** | Getting a ZIP into a recovery session: ADB sideload, or flashing a file from storage in TWRP, OrangeFox, PBRP | the user and the recovery |
| **Staging** | Copying HyperGSM's module files into the place a root manager reads modules from, **without** booting Android | the recovery adapter (this design) |
| **Installation** | The root manager registering the module, running its install logic and, at boot, mounting it | the root manager |
| **Activation** | The module's boot hooks running on a booted system | the root manager, then HyperGSM's core |

**Staging support is not installation support.** An adapter can stage files into a directory and still have the manager ignore or
reject them at boot. "Supported" is only claimed for a manager when that manager is documented, and later tested, to complete
installation of a module that was staged from recovery. Until then the adapter's answer for that manager is **refuse** or **unverified**.

## 2. Boundaries
- Staging writes only into `/data` (module directory and HyperGSM's own state). It never writes to `system`, `product`,
  `system_ext`, `vendor`, `boot` or any other partition, and never modifies a file it did not create.
- Partition-writing, GApps-style installation is a different, destructive adapter. It is **not designed here** and would need its own explicit approval.
- The shared core (`google/`, manifests, profiles, WebUI) contains no recovery code. The adapter is the only place that knows it runs in a recovery.
- The core never runs from recovery: it runs at boot through the manager's hooks.

## 3. What is known per manager (documented vs unverified)
| Manager | Staging from recovery | Basis |
|---|---|---|
| Magisk | **Unverified here.** Its module installer template is documented to install straight into the live module directory when run in recovery, and to stage into a pending directory when run from the manager | module installer template; check against the Magisk release in use |
| KernelSU (upstream) | **Refuse.** Documented: modules cannot be installed in recovery mode | KernelSU documentation |
| SukiSU, BakaSU, KernelSU Next and other KernelSU-based forks | **Unverified**, each separately. Not assumed to behave like upstream or like each other | no fork documentation reviewed |
| APatch | **Unverified** | third-party summary only |

Default for anything not documented and tested: refuse, with a message that says why.

## 4. Adapter design
```
adapters/install/recovery/
  update-binary      recovery entry point (api version, output fd, zip path)
  updater-script     placeholder required by recovery
  detect.sh          is this a recovery session, which manager's files are present (probes, not names)
  stage.sh           preflight -> verify payload -> stage -> mark
  payload.tar        the same payload the module ZIP carries
  payload.sha256     expected hash of payload.tar
```
Interface (shell functions, each independently testable):
`recovery_detect`, `manager_probe <family>`, `manager_stage_policy <family>` (returns `stage`, `refuse` or `unverified`),
`recovery_preflight`, `recovery_stage`, `recovery_report`.
`manager_stage_policy` is a table, one entry per manager family and per fork, so adding or changing one never touches the others.

## 5. Facts about a recovery session the design has to respect
- No Android userspace. Tools such as BusyBox vary by recovery. The adapter may only rely on what its own preflight finds.
- `update-binary` is called with the recovery updater interface (API version, output descriptor, ZIP path) and reports progress as `ui_print` lines on that descriptor.
- `/data` must be mounted and decrypted. If a recovery cannot unlock it, `/data/adb` is not the real directory. The adapter must detect that and abort. It must never write into an empty or temporary view of `/data`.
- ADB sideload hands the ZIP to the recovery from the PC; where the recovery keeps it, how large it may be and whether it is signature-checked depend on the recovery and its settings. Unverified per recovery.
- A device with a locked bootloader cannot run a custom recovery, and a stock recovery only accepts ZIPs signed with the vendor's keys, which HyperGSM's are not. Such devices are out of scope for this adapter. (The development device reports locked and green.)
- Menu names, detection properties and SELinux behaviour for TWRP, OrangeFox and PBRP are not assumed. Recovery detection is for reporting only and never decides a safety question.

## 6. Safety rules for `recovery_stage`
1. **Preflight** (abort with a clear message on any failure): real `/data` mount, writable, free space, manager family probed, `manager_stage_policy` is `stage` (or the user opted in to an unverified one, see section 9).
2. **Verify** `payload.tar` against `payload.sha256` before anything is written.
3. **Never downgrade** and never overwrite a newer installed HyperGSM version.
4. **Stage atomically:** unpack to a temporary directory on the same filesystem, write `module.prop` last, then rename into place. A failure at any point leaves the previous module directory untouched.
5. **Keep user data:** never replace `settings.conf`, `baseline.tsv`, the store, the state directory or the journal.
6. **Leave a marker** in HyperGSM's state (time, payload hash, manager family) so the booted core can report what happened.
7. **Idempotent:** staging the same payload twice changes nothing.

## 7. Packaging
One build produces the module ZIP and, only if approved, a recovery ZIP from the **same payload**. The build fails unless the payload hash is identical in both and is recorded in the release notes. Whether to ship a separate recovery ZIP, or rely on the module ZIP being flashable on managers that document it, is an open decision.

## 8. Verification plan (individual, never assumed)
Stub-based tests (mock recovery: fake `/data` tree, fake properties, fake descriptor):
refuses KernelSU upstream; refuses every unverified manager by default; stages into the documented layout for a mock Magisk-style tree;
payload-hash mismatch refused; downgrade refused; undecryptable or fake `/data` refused; kill during staging leaves the old module intact;
second run is a no-op; hash of mock `system`, `product`, `vendor` trees identical before and after; user files untouched.
Manual checklist per recovery and per manager (TWRP, OrangeFox, PBRP; Magisk, each fork, APatch): result recorded in the registry in `COMPATIBILITY.md`.
Nothing is labelled "verified" without a recorded run.

## 9. Open questions (each with the smallest check)
| Question | Smallest check |
|---|---|
| Does a given manager finish installing a module staged from recovery? | One staging run on that manager, then read its module list after reboot |
| Which properties identify TWRP, OrangeFox and PBRP? | Read `getprop` output once in each recovery |
| Where does each recovery put a sideloaded ZIP? | Run a harmless `ls` script via a test ZIP once |
| Do staged files get correct SELinux contexts? | Compare contexts after the first boot of a staged test module |
| May a user opt in to staging for an unverified manager? | A decision for you; default is no |

## 10. Needs approval before any implementation
Building the adapter; shipping a second ZIP; allowing opt-in staging for unverified managers; any test on a real device.
