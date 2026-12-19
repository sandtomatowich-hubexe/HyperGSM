# Architecture: one core, several installation environments

Status: **design.** Nothing in this document changes how HyperGSM installs today. The read-only inventory (v0.7) is the
only code added for it. Every step marked "needs approval" must be approved before anything is implemented.

## Constraints
- Support root-module installation (Magisk, KernelSU and its forks, APatch) and recovery installation (ZIP via ADB sideload or a
  custom recovery such as TWRP, OrangeFox, PBRP) without building around one manager or one method.
- Compatibility follows each manager's documented interfaces. Where a fork's behaviour is not documented, it is "unverified", not "compatible".
- No destructive operation (writing partitions, replacing system files, uninstalling anything not installed by HyperGSM) without explicit approval.
- Observation and origin stay separate (see `INVENTORY.md`).

## Layers
```
core/        environment-neutral logic: manifest, plan, fetch, verify, deploy, materialize, recover, guard, grants, inventory
payload/     what is installed: google/ (scripts, manifests, files), webroot/ (WebUI), settings defaults
adapters/
  env/       detect.sh   -> HG_ENV, HG_MANAGER_FAMILY, capability flags (read-only probes)
  install/
    module/      customize.sh glue for Magisk-format module zips (Magisk, KernelSU family, APatch)
    recovery/    update-binary / updater-script handling for recovery and sideload
  boot/      thin post-fs-data.sh, service.sh (+ optional post-mount.sh, boot-completed.sh) that only call into core/
  ui/        webroot (module WebUI hosts), action.sh (managers that provide an Action button)
```
Rules: `core/` never names a manager and never hard-codes `/data/adb/...` paths; it reads them from the environment contract.
Adapters never contain deployment logic. A manager-specific workaround lives in exactly one adapter file.

## Environment contract (what `core/` may rely on)
| Variable | Meaning |
|---|---|
| `HG_ENV` | `module` (booted, installed by a root manager) or `recovery` (recovery/sideload session) |
| `HG_MANAGER_FAMILY` | `magisk`, `kernelsu`, `apatch` or `unknown`, chosen from documented signals, never from a fork's name |
| `HG_MODDIR`, `HG_DATA`, `HG_BUSYBOX` | resolved paths |
| `HG_CAP_PAYLOAD_MOUNT` | `yes` / `no` / `unknown`: will `system/` in the module be mounted at boot |
| `HG_CAP_WEBUI`, `HG_CAP_ACTION`, `HG_CAP_POST_MOUNT`, `HG_CAP_BOOT_COMPLETED` | optional stages and UI, probed not assumed |
| `HG_CAP_RECOVERY_INSTALL` | whether this manager documents installing modules from recovery |

A missing capability degrades with an explicit message ("payload will not be mounted"), never silently.

## Installation adapters
**Module family (one ZIP).** Magisk-format module (`module.prop`, `customize.sh`, `system/`, boot scripts). The documented
manager differences that matter are listed in `COMPATIBILITY.md`. `customize.sh` only detects the environment and
hands over; for example KernelSU does not mount `system/` unless a metamodule is installed, so the adapter reports that instead of failing later.

**Recovery.** The full design is in `RECOVERY-STAGING.md` (design only). It separates delivery, staging, installation and activation: staging support is not installation support. Two different things are called "recovery install" and must not be mixed:
1. *Staging a module from recovery.* Documented for Magisk's module installer; documented as **not possible** for KernelSU
   modules; unverified for APatch and forks. It needs `/data` readable (decrypted) and an installed root manager. Needs approval to build.
2. *Writing GApps-style files into system partitions.* Destructive, breaks systemless operation, and cannot work on a
   locked bootloader with verified boot. **Not planned.** It would be a separate adapter that needs explicit approval.

ADB sideload and TWRP/OrangeFox/PBRP are delivery paths for adapter 1 or 2, not installers; each has its own constraints
(signature verification settings, encrypted `/data`, dynamic partitions). They are documented, not assumed.

## Boot-time adapters
Lowest common denominator today: `post-fs-data.sh` and `service.sh`, whose semantics KernelSU documents as the same as Magisk's.
The deployment recovery (finish or undo an interrupted commit) must run in `post-fs-data` before modules are mounted.
KernelSU documents that regular modules' `post-fs-data.sh` run before its metamodule mounts everything, which
matches that requirement. `post-mount` and `boot-completed` are KernelSU additions and stay optional.

## Packaging
One build produces the module ZIP (and, only if approved, a recovery ZIP) from the same payload. The build checks that the payload hash is identical in every artifact and records it in the release notes.

## Mapping from today's code (all later steps need approval)
| Today | Target layer |
|---|---|
| `google/*.sh`, manifests, profiles | `core/` and `payload/` |
| `customize.sh` | `adapters/install/module/` |
| `post-fs-data.sh`, `service.sh` | `adapters/boot/` |
| `webroot/` | `adapters/ui/` |
| `google/inventory.sh` (environment hints) | `adapters/env/detect.sh` |

## Tests
Stub-based adapter tests per documented behaviour (variables set, stages available, metamodule present or absent), the inventory tests,
and the deployment crash matrix. A manager or fork gets a "tested" label only after a run on that manager.

## Verification
Compatibility is recorded per manager, per fork and per recovery in the registry at the end of `COMPATIBILITY.md`. A row is verified only after a recorded run.

## Not decided yet
Directory renames, the recovery staging adapter, any support for a manager that is only "unverified" in `COMPATIBILITY.md`.
