#!/system/bin/sh
# health.sh - READ-ONLY health check of the Google / push / background-restriction chain.
# Changes nothing. Prints one line per check, then a verdict:
#   HEALTH|1
#   CHECK|<id>|<ok|warn|bad|info|unknown>|<label>|<detail>
#   VERDICT|<healthy|degraded|broken|unknown>|<summary>
# Rules: a value that cannot be read is "unknown", never "bad" and never "ok". Vendor (Xiaomi) checks are
# community-reported behaviour and are labelled as such; they are not verified on HyperOS 4.
MODDIR=${0%/*}
. "$MODDIR/common.sh"
. "$MODDIR/orig.sh"           # read-only probes: probe_appop, probe_whitelist
[ -f "$MODDIR/settings.conf" ] && . "$MODDIR/settings.conf"

NB=0; NW=0; NU=0; NK=0
row() { # id status label detail
  _d=$(printf '%s' "$4" | tr -d '|\r' | tr '\n' ' ' | cut -c1-160)
  case "$2" in bad) NB=$((NB + 1)) ;; warn) NW=$((NW + 1)) ;; unknown) NU=$((NU + 1)) ;; ok) NK=$((NK + 1)) ;; esac
  echo "CHECK|$1|$2|$3|$_d"
}
bucket_name() { # number or name -> name
  case "$1" in
    5|exempted|EXEMPTED) echo exempted ;;
    10|active|ACTIVE) echo active ;;
    20|working_set|WORKING_SET) echo working_set ;;
    30|frequent|FREQUENT) echo frequent ;;
    40|rare|RARE) echo rare ;;
    45|restricted|RESTRICTED) echo restricted ;;
    50|never|NEVER) echo never ;;
    *) echo unknown ;;
  esac
}
bucket_of() { _b=$(am get-standby-bucket "$1" 2>/dev/null | head -n 1 | tr -d '\r '); bucket_name "$_b"; }

echo "HEALTH|1"

# ---- 1. the Google environment is there -------------------------------------------------------------------------
if installed "$GMS"; then row gms ok "Play Services" "installed"; GMS_OK=1
else row gms bad "Play Services" "not installed: push cannot work"; GMS_OK=0; fi
if installed com.google.android.gsf; then row gsf ok "Services Framework" "installed"
else row gsf warn "Services Framework" "not installed: some Google apps will not register"; fi
if installed com.android.vending; then row vending ok "Play Store" "installed"
else row vending info "Play Store" "not installed (not needed for push)"; fi

# ---- 2. the push transport ------------------------------------------------------------------------------------------
FCM_ST=unknown
if [ "$GMS_OK" = 1 ]; then
  _s=$( (ss -tn 2>/dev/null || netstat -tn 2>/dev/null) )
  if [ -z "$_s" ]; then row fcm unknown "Push connection (FCM)" "no tool to list connections (ss/netstat)"
  else
    n=$(printf '%s\n' "$_s" | grep -E ':(5228|5229|5230)([[:space:]]|$)' | grep -ci estab)
    if [ "${n:-0}" -gt 0 ]; then FCM_ST=ok; row fcm ok "Push connection (FCM)" "$n open socket(s) to Google on 5228-5230"
    else FCM_ST=warn; row fcm warn "Push connection (FCM)" "no open socket now; it may be asleep or interrupted. Check again with the screen on."; fi
  fi
else row fcm unknown "Push connection (FCM)" "Play Services missing"; fi

# ---- 3. Play Services against the restrictions that are known to stop it ---------------------------------------
if [ "$GMS_OK" = 1 ]; then
  w=$(probe_whitelist "$GMS")
  case "$w" in
    present) row idle_gms ok "Doze whitelist" "Play Services is exempt from Doze" ;;
    absent) if [ "$GMS_PROFILE" = aggressive ]; then row idle_gms info "Doze whitelist" "removed on purpose by the Aggressive profile; push may arrive late"
            else row idle_gms warn "Doze whitelist" "Play Services is not exempt from Doze"; fi ;;
    *) row idle_gms unknown "Doze whitelist" "could not be read" ;;
  esac
  m=$(probe_appop "$GMS" RUN_ANY_IN_BACKGROUND)
  case "$m" in
    allow|default|foreground) row bg_gms ok "Background execution" "app-op is $m" ;;
    ignore|deny) row bg_gms bad "Background execution" "app-op is $m: Android blocks background work" ;;
    *) row bg_gms unknown "Background execution" "could not be read" ;;
  esac
  b=$(bucket_of "$GMS")
  case "$b" in
    exempted|active|working_set) row bucket_gms ok "Standby bucket" "$b" ;;
    frequent) row bucket_gms warn "Standby bucket" "frequent: background work is rate-limited" ;;
    rare|restricted|never) row bucket_gms bad "Standby bucket" "$b: background work is heavily limited" ;;
    *) row bucket_gms unknown "Standby bucket" "could not be read" ;;
  esac
  # Xiaomi vendor state (community-reported, not verified on HyperOS 4)
  a=$(probe_appop "$GMS" AUTO_START)
  case "$a" in
    allow) row autostart_gms ok "Autostart (Xiaomi)" "allowed" ;;
    ignore|deny) row autostart_gms warn "Autostart (Xiaomi)" "blocked for Play Services" ;;
    default) row autostart_gms info "Autostart (Xiaomi)" "no explicit setting" ;;
    *) row autostart_gms unknown "Autostart (Xiaomi)" "this ROM does not expose it, or it could not be read" ;;
  esac
  ml=$(settings get system MILLET_NO_RESTRICT_APP 2>/dev/null | head -n 1)
  case "$ml" in
    ""|null) row millet unknown "Xiaomi no-restrict list" "setting not present or not readable on this ROM (community-reported mechanism)" ;;
    *"$GMS"*) row millet ok "Xiaomi no-restrict list" "Play Services is listed (community-reported mechanism)" ;;
    *) if [ "$FCM_ST" = ok ]; then row millet info "Xiaomi no-restrict list" "Play Services is not listed, but the push connection is open, so this may not apply on this ROM (community-reported mechanism)"
       else row millet warn "Xiaomi no-restrict list" "Play Services is missing from the list and push is not connected (community-reported cause of dropped push)"; fi ;;
  esac
fi

# ---- 3b. is the deployed payload really visible to the system? ------------------------------------------------
# A systemless payload only exists for Android when the root manager mounts it. KernelSU without a mount module
# (for example Hybrid Mount or meta-overlayfs) leaves the files unmounted. HG_LIVE_ROOT exists for the tests only.
PAYLOAD=$MODDIR/system
PF=$(find "$PAYLOAD" -type f 2>/dev/null | head -n 8)
if [ -n "$PF" ]; then
  pt=0; pm=0
  for f in $PF; do
    rel=${f#"$PAYLOAD"/}; pt=$((pt + 1))
    if [ ! -e "${HG_LIVE_ROOT:-}/system/$rel" ] && [ ! -e "${HG_LIVE_ROOT:-}/$rel" ]; then pm=$((pm + 1)); fi
  done
  if [ $pm -eq 0 ]; then row payload ok "Deployed payload" "visible to the system"
  else row payload warn "Deployed payload" "$pm of $pt file(s) not visible yet. Reboot after a deployment; if it stays so, your root manager may need a mount module (for example Hybrid Mount)."; fi
fi

# ---- 3c. other modules that change the same area ------------------------------------------------------------------
for xp in io.github.leekin2.xapps io.github.leekin2.xgoogle io.github.leekin2.xsecurity io.github.leekin2.xnotify; do
  if installed "$xp"; then row xapps info "XApps (LSPosed)" "detected: it also changes Google-related behaviour on this ROM. Mention it when reporting a problem."; break; fi
done

# ---- 4. priority apps: each one reported on its own -------------------------------------------------------------
for p in $PRIORITY_APPS; do
  valid_pkg "$p" || continue
  installed "$p" || { row "app:$p" info "$p" "not installed"; continue; }
  issues=""; unread=0
  case $(probe_whitelist "$p") in present) ;; absent) issues="$issues not-in-doze-whitelist" ;; *) unread=$((unread + 1)) ;; esac
  case $(probe_appop "$p" RUN_ANY_IN_BACKGROUND) in allow|default|foreground) ;; ignore|deny) issues="$issues background-blocked" ;; *) unread=$((unread + 1)) ;; esac
  case $(probe_appop "$p" AUTO_START) in allow|default) ;; ignore|deny) issues="$issues autostart-blocked" ;; *) ;; esac
  case $(bucket_of "$p") in exempted|active|working_set|frequent) ;; rare|restricted|never) issues="$issues standby-$(bucket_of "$p")" ;; *) unread=$((unread + 1)) ;; esac
  if [ -n "$issues" ]; then row "app:$p" warn "$p" "$(echo $issues | tr ' ' ',')"
  elif [ "$unread" -ge 3 ]; then row "app:$p" unknown "$p" "state could not be read"
  else row "app:$p" ok "$p" "no restriction found"; fi
done

# ---- verdict ----------------------------------------------------------------------------------------------------------
if [ $NB -gt 0 ]; then echo "VERDICT|broken|$NB problem(s), $NW warning(s)"
elif [ $NW -gt 0 ]; then echo "VERDICT|degraded|$NW warning(s)"
elif [ $NK -eq 0 ]; then echo "VERDICT|unknown|nothing could be read"
elif [ $NU -gt 0 ]; then echo "VERDICT|healthy|no problem found ($NU item(s) could not be read)"
else echo "VERDICT|healthy|no problem found"; fi
exit 0
