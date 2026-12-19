#!/system/bin/sh
# apply.sh [--dry-run]   --dry-run prints what would change and changes nothing.
MODDIR=${0%/*}
LOG=$MODDIR/hypergsm.log
[ "$1" = "--dry-run" ] && { HG_DRY_RUN=1; LOG=""; }
. "$MODDIR/common.sh"
. "$MODDIR/orig.sh"
[ -f "$MODDIR/settings.conf" ] && . "$MODDIR/settings.conf"

if [ -f "$LOG" ] && [ "$(wc -c < "$LOG")" -gt 65536 ]; then
  tail -n 100 "$LOG" > "$LOG.tmp" && mv "$LOG.tmp" "$LOG"
fi

# Analytics / measurement components of Play Services. Missing ones fail quietly.
COMPONENTS="
com.google.android.gms.analytics.AnalyticsService
com.google.android.gms.analytics.AnalyticsReceiver
com.google.android.gms.analytics.AnalyticsJobService
com.google.android.gms.measurement.AppMeasurementService
com.google.android.gms.measurement.AppMeasurementReceiver
com.google.android.gms.measurement.AppMeasurementJobService
com.google.android.gms.measurement.AppMeasurementInstallReferrerReceiver
"

disable_components(){
  for c in $COMPONENTS; do orig_disable_component "$GMS" "$c"; done
}

unrestrict(){
  p=$1
  installed "$p" || return 0
  orig_whitelist "$p" add
  orig_set_appop "$p" RUN_IN_BACKGROUND allow
  orig_set_appop "$p" RUN_ANY_IN_BACKGROUND allow
  orig_set_appop "$p" AUTO_START allow          # MIUI autostart; skipped when the device does not know it
  if [ -n "$HG_DRY_RUN" ]; then echo "DRYRUN set standby bucket of $p to active"; return 0; fi
  am set-standby-bucket "$p" active >/dev/null 2>&1   # system-managed, recomputed by Android: not recorded
  log "unrestricted $p"
}

# Repairs the user approved from the health check (repair.sh). They are managed like everything else here: recorded first,
# re-applied on every run, and undone by `repair.sh undo`. Only these exact things can ever be written.
REPAIRS=$HG_DATA/repairs.tsv
apply_repairs(){
  [ -f "$REPAIRS" ] || return 0
  while IFS="$OTAB" read -r rk rt rv; do
    case "$rk" in
      whitelist) valid_pkg "$rt" && installed "$rt" && orig_whitelist "$rt" add ;;
      appop)
        rp=${rt%%:*}; ro=${rt#*:}
        valid_pkg "$rp" || continue
        installed "$rp" || continue
        case "$ro" in RUN_IN_BACKGROUND|RUN_ANY_IN_BACKGROUND|AUTO_START) ;; *) continue ;; esac
        case "$rv" in allow|default) ;; *) continue ;; esac
        orig_set_appop "$rp" "$ro" "$rv" ;;
      bucket)
        valid_pkg "$rt" || continue
        installed "$rt" || continue
        if [ -n "$HG_DRY_RUN" ]; then echo "DRYRUN set standby bucket of $rt to active"
        else am set-standby-bucket "$rt" active >/dev/null 2>&1; fi ;;
      setting)
        [ "${rt%%:*}" = system ] || continue
        rkey=${rt#*:}
        case "$rkey" in MILLET_NO_RESTRICT_APP) ;; *) continue ;; esac
        case "$rv" in ""|*[!A-Za-z0-9._,]*) continue ;; esac
        orig_set_setting system "$rkey" "$rv" ;;
    esac
  done < "$REPAIRS"
}

PROFILE=$GMS_PROFILE
case "$PROFILE" in off|balanced|aggressive) ;; *) PROFILE=off ;; esac
log "apply: region=$(detect_region) profile=$PROFILE notif_fix=$NOTIF_FIX"

if [ -n "$HG_DRY_RUN" ]; then
  OWANT=${TMPDIR:-/data/local/tmp}/hg.want.$$; : > "$OWANT" 2>/dev/null || OWANT=/dev/null
  echo "DRYRUN profile=$PROFILE notif_fix=$NOTIF_FIX (nothing is changed)"
else
  orig_init
  OWANT=$HG_DATA/orig.want.$$; : > "$OWANT"
fi

# GMS battery profile. "off" changes nothing: whatever was recorded is restored below.
case "$PROFILE" in
  balanced)   disable_components ;;
  aggressive) disable_components; orig_whitelist "$GMS" remove ;;
esac

# Notification fix (no framework patch)
if [ "$NOTIF_FIX" = "1" ]; then
  if [ "$PROFILE" = "off" ]; then
    for p in $GMS com.google.android.gsf com.android.vending; do unrestrict "$p"; done
  fi
  for p in $PRIORITY_APPS; do
    valid_pkg "$p" && unrestrict "$p"
  done
fi

apply_repairs

# Everything HyperGSM changed earlier but no longer wants goes back to what it was before HyperGSM touched it.
orig_restore_unwanted "$OWANT"
[ -n "$ORIG_FAILED" ] && log_warn "some entries could not be restored; they stay recorded"
[ "$OWANT" != /dev/null ] && rm -f "$OWANT"
if [ -n "$HG_DRY_RUN" ]; then echo "DRYRUN done"; exit 0; fi
# exit 8 = applied, but some single steps were skipped or failed (see the log); the WebUI shows this as a warning
if [ "$ORIG_WARNS" -gt 0 ]; then log_warn "apply finished with $ORIG_WARNS warning(s)"; exit "$HG_E_PARTIAL"; fi
log_ok "apply finished"
exit 0
