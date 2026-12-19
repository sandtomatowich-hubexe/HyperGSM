# orig.sh - original-state recorder (sourced by apply.sh and uninstall.sh). POSIX sh; no awk (toybox has none).
#
# Rule: before HyperGSM changes a user-controllable thing it records what that thing looked like, once. It restores exactly that
# record when it stops managing the thing or when it is uninstalled. It never records a value it set itself, and when the
# current state cannot be read reliably it does NOT change the thing at all.
#
# Recorded kinds:   component  <pkg>/<class>   default | enabled | disabled
#                   appop      <pkg>:<OP>       allow | ignore | deny | default | foreground
#                   whitelist  <pkg>            present | absent      (the user part of the Doze whitelist)
#                   setting    system:<KEY>     <the old value> | __null__   (a value in the system settings table)
# Not recorded (system-managed, recomputed by Android): the app standby bucket.
# Every function uses its own variable names: a shared name would be clobbered by the loops in the functions it calls.
HG_DATA=${HG_DATA:-/data/adb/hypergsm}
ORIG=$HG_DATA/orig.tsv
OTAB=$(printf '\t')
ORIG_FAILED=""
ORIG_WARNS=0
# HG_DRY_RUN=1: probe and report what would change, but never record, change or restore anything.

orig_warn() { ORIG_WARNS=$((ORIG_WARNS + 1)); if command -v log_warn >/dev/null 2>&1; then log_warn "$*"; else echo "WARN $*" >&2; fi; }
orig_init() { mkdir -p "$HG_DATA" 2>/dev/null; [ -f "$ORIG" ] || : > "$ORIG"; }
orig_get() { # kind target -> original value on stdout, status 1 when nothing is recorded
  [ -f "$ORIG" ] || return 1
  while IFS="$OTAB" read -r _gk _gt _go; do
    [ "$_gk" = "$1" ] && [ "$_gt" = "$2" ] && { printf '%s' "$_go"; return 0; }
  done < "$ORIG"
  return 1
}
orig_has() { orig_get "$1" "$2" >/dev/null; }
orig_record() { # kind target original (only when nothing is recorded yet)
  orig_has "$1" "$2" && return 0
  { cat "$ORIG" 2>/dev/null; printf '%s\t%s\t%s\n' "$1" "$2" "$3"; } > "$ORIG.tmp" && mv -f "$ORIG.tmp" "$ORIG"
}
orig_drop() {
  [ -f "$ORIG" ] || return 0
  while IFS="$OTAB" read -r _dk _dt _do; do
    [ "$_dk" = "$1" ] && [ "$_dt" = "$2" ] && continue
    printf '%s\t%s\t%s\n' "$_dk" "$_dt" "$_do"
  done < "$ORIG" > "$ORIG.tmp" && mv -f "$ORIG.tmp" "$ORIG"
}

# ---- probes: read the current state; "unknown" means "do not touch it" ----
probe_component() { # pkg class
  _pcb=$(dumpsys package "$1" 2>/dev/null | sed -n '/^    User 0:/,/^    [^ ]/p' | head -n 20000)
  case "$_pcb" in *"User 0:"*) ;; *) echo unknown; return ;; esac
  _pcd=$(echo "$_pcb" | sed -n '/^      disabledComponents:/,/^      [^ ]/p' | grep '^        ' | tr -d ' ')
  _pce=$(echo "$_pcb" | sed -n '/^      enabledComponents:/,/^      [^ ]/p' | grep '^        ' | tr -d ' ')
  echo "$_pcd" | grep -Fxq "$2" && { echo disabled; return; }
  echo "$_pce" | grep -Fxq "$2" && { echo enabled; return; }
  # named somewhere in the block but not under a layout we understand: do not guess
  echo "$_pcb" | grep -Fq "$2" && { echo unknown; return; }
  echo default
}
probe_appop() { # pkg OP
  _pao=$(cmd appops get "$1" "$2" 2>&1); _parc=$?
  case "$_pao" in *"No operations"*) echo default; return ;; esac
  [ $_parc -eq 0 ] || { echo unknown; return; }
  _pam=$(echo "$_pao" | sed -n "s/^$2: *\([a-z_]*\).*/\1/p" | head -n 1)
  case "$_pam" in allow|ignore|deny|default|foreground) echo "$_pam" ;; *) echo unknown ;; esac
}
probe_setting() { # system KEY -> the value, __null__ when unset, unknown when it cannot be read
  _pso=$(settings get "$1" "$2" 2>/dev/null); _psrc=$?
  [ $_psrc -eq 0 ] || { echo unknown; return; }
  case "$_pso" in ""|null) echo __null__ ;; *) printf '%s\n' "$_pso" | head -n 1 ;; esac
}
probe_whitelist() { # pkg
  _pwo=$(cmd deviceidle whitelist 2>/dev/null)
  [ -n "$_pwo" ] || { echo unknown; return; }
  if echo "$_pwo" | grep -q "^user,$1,"; then echo present; else echo absent; fi
}

# ---- guarded changes: record first, then change; skip when the state cannot be read ----
orig_want() { [ -n "$OWANT" ] && printf '%s\t%s\n' "$1" "$2" >> "$OWANT"; }
orig_disable_component() { # pkg class
  _dct="$1/$2"; orig_want component "$_dct"
  if [ -n "$HG_DRY_RUN" ]; then echo "DRYRUN disable component $_dct (now: $(probe_component "$1" "$2"))"; return 0; fi
  if ! orig_has component "$_dct"; then
    _dcs=$(probe_component "$1" "$2")
    [ "$_dcs" = unknown ] && { orig_warn "state of $_dct cannot be read reliably: left untouched"; return 2; }
    orig_record component "$_dct" "$_dcs"
  fi
  pm disable "$_dct" >/dev/null 2>&1 || { orig_warn "could not disable $_dct"; return 1; }
}
orig_set_appop() { # pkg OP mode
  _sat="$1:$2"; orig_want appop "$_sat"
  if [ -n "$HG_DRY_RUN" ]; then echo "DRYRUN set app-op $_sat to $3 (now: $(probe_appop "$1" "$2"))"; return 0; fi
  if ! orig_has appop "$_sat"; then
    _sas=$(probe_appop "$1" "$2")
    [ "$_sas" = unknown ] && { orig_warn "app-op $_sat cannot be read: left untouched"; return 2; }
    orig_record appop "$_sat" "$_sas"
  fi
  cmd appops set "$1" "$2" "$3" >/dev/null 2>&1 || { orig_warn "could not set app-op $_sat"; return 1; }
}
orig_whitelist() { # pkg add|remove
  orig_want whitelist "$1"
  if [ -n "$HG_DRY_RUN" ]; then echo "DRYRUN $2 $1 in the Doze whitelist (now: $(probe_whitelist "$1"))"; return 0; fi
  if ! orig_has whitelist "$1"; then
    _wls=$(probe_whitelist "$1")
    [ "$_wls" = unknown ] && { orig_warn "idle whitelist of $1 cannot be read: left untouched"; return 2; }
    orig_record whitelist "$1" "$_wls"
  fi
  if [ "$2" = add ]; then cmd deviceidle whitelist +"$1" >/dev/null 2>&1; else cmd deviceidle whitelist -"$1" >/dev/null 2>&1; fi
}

orig_set_setting() { # system KEY value
  _sst="$1:$2"; orig_want setting "$_sst"
  if [ -n "$HG_DRY_RUN" ]; then echo "DRYRUN set setting $_sst to '$3' (now: $(probe_setting "$1" "$2"))"; return 0; fi
  if ! orig_has setting "$_sst"; then
    _sss=$(probe_setting "$1" "$2")
    [ "$_sss" = unknown ] && { orig_warn "setting $_sst cannot be read: left untouched"; return 2; }
    orig_record setting "$_sst" "$_sss"
  fi
  settings put "$1" "$2" "$3" >/dev/null 2>&1 || { orig_warn "could not set $_sst"; return 1; }
}

# ---- restore ----
orig_restore_entry() { # kind target original
  case "$1" in
    component)
      case "$3" in
        default) pm default-state "$2" >/dev/null 2>&1 ;;
        enabled) pm enable "$2" >/dev/null 2>&1 ;;
        disabled) pm disable "$2" >/dev/null 2>&1 ;;
        *) return 1 ;;
      esac ;;
    appop) cmd appops set "${2%%:*}" "${2#*:}" "$3" >/dev/null 2>&1 ;;
    whitelist)
      case "$3" in
        present) cmd deviceidle whitelist +"$2" >/dev/null 2>&1 ;;
        absent) cmd deviceidle whitelist -"$2" >/dev/null 2>&1 ;;
        *) return 1 ;;
      esac ;;
    setting)
      case "$3" in
        __null__) settings delete "${2%%:*}" "${2#*:}" >/dev/null 2>&1 ;;
        *) settings put "${2%%:*}" "${2#*:}" "$3" >/dev/null 2>&1 ;;
      esac ;;
    *) return 1 ;;
  esac
}
orig_restore_unwanted() { # [file listing "kind<TAB>target" that are still wanted]; no file = restore everything
  [ -f "$ORIG" ] || return 0
  ORIG_FAILED=""
  while IFS="$OTAB" read -r _rk _rt _ro; do
    [ -n "$_rk" ] || continue
    if [ -n "$1" ] && [ -f "$1" ] && grep -Fxq "$_rk$OTAB$_rt" "$1"; then continue; fi
    if [ -n "$HG_DRY_RUN" ]; then echo "DRYRUN restore $_rk $_rt to '$_ro'"; continue; fi
    if orig_restore_entry "$_rk" "$_rt" "$_ro"; then orig_drop "$_rk" "$_rt"
    else orig_warn "could not restore $_rk $_rt to '$_ro'"; ORIG_FAILED="$ORIG_FAILED$_rk $_rt $_ro
"; fi
  done < "$ORIG"
  return 0
}
