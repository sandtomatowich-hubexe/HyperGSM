#!/system/bin/sh
# Restore exactly what HyperGSM recorded before it changed anything (never "enable everything"), then remove its data.
MODDIR=${0%/*}
. "$MODDIR/common.sh"
. "$MODDIR/orig.sh"
orig_restore_unwanted ""
REPORT=${HG_UNINSTALL_REPORT:-/data/adb/hypergsm-uninstall-report.txt}
if [ -n "$ORIG_FAILED" ]; then
  { echo "HyperGSM could not restore these settings during uninstall (kind, target, original state):"; printf '%s' "$ORIG_FAILED"; } > "$REPORT"
else
  rm -f "$REPORT"
fi
# Google component: remove staged downloads, store and state (the payload disappears with the module)
rm -rf "$HG_DATA"
exit 0
