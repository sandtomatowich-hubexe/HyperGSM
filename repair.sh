#!/system/bin/sh
# repair.sh plan|apply|undo|list [--vendor]
# Repairs only what health.sh flags. Nothing here is automatic and nothing is hidden:
#   plan   prints what would be done and why (changes nothing)
#   apply  stores the repairs in $HG_DATA/repairs.tsv and runs apply.sh, which records the original state first
#   undo   forgets every repair and runs apply.sh, which puts the recorded originals back
#   list   shows the repairs in force
# The Xiaomi no-restrict list is a vendor setting with a community-reported effect: it is never touched unless --vendor is
# given AND push is not connected AND the stored value has a format this script understands.
# Output lines: REPAIR|kind|target|value|why   SKIP|id|why   PLAN|<n>   APPLIED|<n>   NOTHING|text   UNDONE   ACTIVE|kind|target|value
MODDIR=${0%/*}
LOG=$MODDIR/hypergsm.log
. "$MODDIR/common.sh"
. "$MODDIR/orig.sh"
[ -f "$MODDIR/settings.conf" ] && . "$MODDIR/settings.conf"
REPAIRS=$HG_DATA/repairs.tsv
ACTION=$1; VENDOR=0; [ "$2" = "--vendor" ] && VENDOR=1
TMP=${TMPDIR:-/data/local/tmp}
HOUT=$TMP/hg.health.$$; PLAN=$TMP/hg.plan.$$
trap 'rm -f "$HOUT" "$PLAN" "$PLAN.n"' EXIT

add() { printf '%s\t%s\t%s\t%s\n' "$1" "$2" "$3" "$4" >> "$PLAN"; }
skip() { echo "SKIP|$1|$2"; }

make_plan() {
  : > "$PLAN"
  sh "$MODDIR/health.sh" > "$HOUT" 2>/dev/null
  grep -q '^HEALTH|' "$HOUT" || { echo "health check failed"; return 1; }
  FCM=unknown
  while IFS='|' read -r tag id st label detail; do
    [ "$tag" = CHECK ] && [ "$id" = fcm ] && FCM=$st
  done < "$HOUT"
  while IFS='|' read -r tag id st label detail; do
    [ "$tag" = CHECK ] || continue
    case "$id:$st" in
      idle_gms:warn) add whitelist "$GMS" add "Play Services was not exempt from Doze" ;;
      bg_gms:bad) add appop "$GMS:RUN_ANY_IN_BACKGROUND" allow "background execution was blocked for Play Services" ;;
      autostart_gms:warn) add appop "$GMS:AUTO_START" allow "autostart was blocked for Play Services" ;;
      bucket_gms:warn|bucket_gms:bad) add bucket "$GMS" active "standby bucket limited Play Services" ;;
      app:*:warn)
        ap=${id#app:}
        valid_pkg "$ap" || continue
        for iss in $(echo "$detail" | tr ',' ' '); do
          case "$iss" in
            not-in-doze-whitelist) add whitelist "$ap" add "$ap was not exempt from Doze" ;;
            background-blocked) add appop "$ap:RUN_ANY_IN_BACKGROUND" allow "background execution was blocked for $ap" ;;
            autostart-blocked) add appop "$ap:AUTO_START" allow "autostart was blocked for $ap" ;;
            standby-*) add bucket "$ap" active "standby bucket limited $ap" ;;
          esac
        done ;;
      millet:warn)
        if [ "$FCM" = ok ]; then skip millet "push works, so this vendor cause does not apply"
        elif [ $VENDOR -ne 1 ]; then skip millet "vendor setting: only changed when you ask for it (--vendor)"
        else
          cur=$(settings get system MILLET_NO_RESTRICT_APP 2>/dev/null | head -n 1)
          case "$cur" in
            ""|null|*[!A-Za-z0-9._,]*) skip millet "stored value has a format this script does not understand" ;;
            *) add setting system:MILLET_NO_RESTRICT_APP "$cur,$GMS" "Play Services added to Xiaomi's no-restrict list" ;;
          esac
        fi ;;
    esac
  done < "$HOUT"
  return 0
}

show_plan() {
  n=0
  while IFS="$OTAB" read -r k t v w; do
    [ -n "$k" ] || continue
    n=$((n + 1)); echo "REPAIR|$k|$t|$v|$w"
  done < "$PLAN"
  echo "PLAN|$n"
}

case "$ACTION" in
  plan)
    make_plan || { echo "FAIL|$?"; exit "$HG_E_FAIL"; }
    show_plan ;;
  apply)
    make_plan || exit "$HG_E_FAIL"
    show_plan
    [ -s "$PLAN" ] || { echo "NOTHING|no repair needed"; exit 0; }
    mkdir -p "$HG_DATA" 2>/dev/null
    : > "$PLAN.n"
    # keep what is already in force unless the new plan names the same kind and target
    if [ -f "$REPAIRS" ]; then
      while IFS="$OTAB" read -r k t v; do
        [ -n "$k" ] || continue
        grep -q "^$k$OTAB$t$OTAB" "$PLAN" && continue
        printf '%s\t%s\t%s\n' "$k" "$t" "$v" >> "$PLAN.n"
      done < "$REPAIRS"
    fi
    while IFS="$OTAB" read -r k t v w; do
      [ -n "$k" ] && printf '%s\t%s\t%s\n' "$k" "$t" "$v" >> "$PLAN.n"
    done < "$PLAN"
    mv -f "$PLAN.n" "$REPAIRS" || exit "$HG_E_FAIL"
    log "repair: $(grep -c . "$REPAIRS") repair(s) in force"
    sh "$MODDIR/apply.sh" >/dev/null 2>&1; rc=$?
    echo "APPLIED|$(grep -c . "$REPAIRS")"
    exit $rc ;;
  undo)
    rm -f "$REPAIRS"
    sh "$MODDIR/apply.sh" >/dev/null 2>&1; rc=$?
    log "repair: all repairs undone"
    echo "UNDONE"; exit $rc ;;
  list)
    [ -f "$REPAIRS" ] && while IFS="$OTAB" read -r k t v; do [ -n "$k" ] && echo "ACTIVE|$k|$t|$v"; done < "$REPAIRS"
    exit 0 ;;
  *) echo "usage: repair.sh plan|apply|undo|list [--vendor]"; exit "$HG_E_USAGE" ;;
esac
