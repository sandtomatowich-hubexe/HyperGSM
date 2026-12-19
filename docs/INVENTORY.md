# Inventory (read-only)

`gctl.sh inventory` (WebUI: Google > Tools > Inventory) reports what is on the device. It does not change anything.

## Observation and origin
- **Observation:** paths, system/privileged/updated-system flags, hidden system copy and its version, reported partition, installer, versions, install times, which root module supplies a path, boot-state values, active metamodule.
- **Origin** is `unknown` unless a recorded fact says otherwise:
  | Value | Recorded fact |
  |---|---|
  | `hypergsm` | the package is in HyperGSM's managed list |
  | `module:<id>` | the path exists inside an enabled root module (a disabled module, a `skip_mount` module or one marked for removal does not count) |
  | `declared:<value>` | you wrote it in `/data/adb/hypergsm/state/baseline.tsv` as `package<TAB>image|installed-by-user|flashed|unknown` |
  Precedence: managed, then module, then declared. Boot state, the reported partition, flags, paths and install times never feed origin.
- A reported `partition=` field is shown as reported. It does not make an app a system app.

## Commands
`inventory.sh all | pkg NAME | summary NAME | device | modules | report`: read-only. `save` and `diff` use two files in HyperGSM's own state directory (`inventory.first`, written once, and `inventory.last`).

## Fallbacks
`pm path` is tried first; if it fails (for example with the binder error seen on the development device), presence comes from `dumpsys package`, and if that is also unreadable the field is `unavailable`, never guessed.

## Limits
- The `dumpsys` parser was tested on fixtures that wrap verbatim lines from the development device in the standard layout; the flag lines were not in the supplied evidence and are synthetic.
- Root-manager detection uses file hints and the documented metamodule symlink; forks are not told apart.
