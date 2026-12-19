#!/system/bin/sh
# Runs before modules are mounted: finish or undo any interrupted deployment, make sure the payload is complete,
# then apply boot-loop protection. A half-built Google environment is never mounted.
MODDIR=${0%/*}
sh "$MODDIR/google/deploy.sh" recover
sh "$MODDIR/google/materialize.sh" --boot
sh "$MODDIR/google/guard.sh" pre
# the guard may have just quarantined the payload: take it out again before the manager mounts anything
if [ -f /data/adb/hypergsm/state/QUARANTINE ] || [ -f "${HG_DATA:-/data/adb/hypergsm}/state/QUARANTINE" ]; then
  sh "$MODDIR/google/materialize.sh" --boot
fi
exit 0
