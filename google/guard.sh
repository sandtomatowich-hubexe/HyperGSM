#!/system/bin/sh
# guard.sh pre | ok
# Boot-loop protection for freshly deployed payloads.
#   pre : post-fs-data, before modules are mounted. 2nd consecutive trial boot => quarantine payload.
#   ok  : after a completed boot. Ends the trial.
G_DIR=${0%/*}; . "$G_DIR/lib.sh"
case "$1" in
  pre)
    [ -f "$STATE/TRIAL" ] || exit 0
    # a boot that could not build the payload mounts nothing, so it says nothing about the payload: not counted
    [ -f "$STATE/materialize.pending" ] && { glog "guard: payload not built this boot; trial boot not counted"; exit 0; }
    n=$(cat "$HG_DATA/boot.count" 2>/dev/null); n=$(( ${n:-0} + 1 )); echo $n > "$HG_DATA/boot.count"
    if [ $n -ge 2 ]; then
      echo "Boot did not complete after deploying Google packages. Payload was disabled automatically." > "$STATE/QUARANTINE"
      rm -f "$STATE/TRIAL" "$STATE/pending_reboot"; echo 0 > "$HG_DATA/boot.count"
      glog "guard: boot-loop detected, payload quarantined"
    fi ;;
  ok)
    # the trial only ends once the payload is really in place
    [ -f "$STATE/materialize.pending" ] && { glog "guard: payload still pending; trial stays armed"; exit 0; }
    rm -f "$STATE/TRIAL" "$STATE/pending_reboot"; echo 0 > "$HG_DATA/boot.count" ;;
  *) echo "usage: guard.sh pre|ok"; exit 2 ;;
esac
exit 0
