# Compatibility matrix (documented behaviour vs what is verified)

"Documented" = stated by the manager's own documentation. "Unverified" = not documented in a source I could read, or
only seen in third-party material. Nothing here is a guarantee; HyperGSM itself has so far only been run on one KernelSU-family device.

| Environment | Documented facts | HyperGSM status | Limitation |
|---|---|---|---|
| **KernelSU (upstream)** | Module ZIP format and `/data/adb/modules` as Magisk; `post-fs-data.sh` and `service.sh` same semantics; `KSU=true` set for module scripts; **modules cannot be installed in recovery**; **without a metamodule, modules are not mounted** (a module's `system/` is mounted only by an installed metamodule such as `meta-overlayfs`); only one metamodule; `post-mount` and `boot-completed` stages added; `.replace` unsupported (use `REPLACE`/`REMOVE` variables or `mknod c 0 0`); BusyBox at `/data/adb/ksu/bin/busybox` is internal and may change; `metamodule=1` in `module.prop` marks a metamodule; the active one is linked at `/data/adb/metamodule`; WebUI supported | Primary development target (one device, a KernelSU-family manager) | Payload is not mounted without a metamodule. Recovery install impossible |
| **KernelSU forks (KernelSU Next, SukiSU, BakaSU, others)** | Not read from their own documentation | Treated as the KernelSU family only for what upstream documents; not told apart by name | Interfaces may differ; "unverified" until tested per fork |
| **Magisk** | Module installer template installs straight into `modules` when run in recovery and stages into `modules_update` when run from the manager; needs a minimum Magisk version code for the installer helper; mounting is built in | Same module ZIP is expected to work; **not tested** | Behaviour must be checked against the Magisk release in use |
| **APatch** | Third-party summary only: Magisk-style modules, its own environment variables | Not tested | Unverified |
| **WebUI hosts** | KernelSU documents module WebUI (`webroot/`, `ksu.exec`). Magisk has no documented module WebUI | The WebUI needs a host that provides `ksu.exec`; third-party hosts exist for Magisk | Without a host, use the scripts directly |
| **Recovery (TWRP, OrangeFox, PBRP) and ADB sideload** | Delivery of a flashable ZIP (`update-binary`, `updater-script`) | Not implemented | Locked bootloader and verified boot rule out custom recovery on some devices (the development device reports locked and green). KernelSU modules cannot be installed this way |

## Sources
- KernelSU, Difference with Magisk: https://kernelsu.org/guide/difference-with-magisk.html
- KernelSU, Metamodule: https://kernelsu.org/guide/metamodule.md
- KernelSU, Module guide: https://kernelsu.org/guide/module.html
- Magisk module installer template (as used by module repositories): https://github.com/topjohnwu/magisk-module-installer
- APatch module system (third-party summary): https://deepwiki.com/bmax121/APatch/7-module-system

## Consequence for HyperGSM
- On KernelSU-family managers the inventory reports whether an active metamodule is present, because without one the Google payload would not be mounted.
- Recovery support, if ever built, is a Magisk-only staging adapter plus documentation; it needs approval first.

## Verification registry (each environment is verified individually)
A row becomes **verified** only with a recorded run: manager and version, recovery and version (if any), device, date, procedure, result and evidence. Everything else stays **unverified**, including every fork.

| Environment | Install as a module | Boot hooks and mounting | Staging from recovery | Status |
|---|---|---|---|---|
| KernelSU-family manager on the development device (module list observed, v0.3 installed) | observed to list the module | HyperGSM Google component never run | refuse (documented for upstream) | partly observed, otherwise unverified |
| KernelSU upstream | not run | documented, not run | refuse (documented) | unverified |
| KernelSU Next | not run | not read | not read | unverified |
| SukiSU | not run | not read | not read | unverified |
| BakaSU | not run | not read | not read | unverified |
| Magisk | not run | not run | documented in the installer template, not run | unverified |
| APatch | not run | not run | not read | unverified |
| TWRP, OrangeFox, PBRP (recovery) | n/a | n/a | not designed beyond `RECOVERY-STAGING.md` | unverified |
| ADB sideload | n/a | n/a | not run | unverified |
