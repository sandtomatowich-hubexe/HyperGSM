# Shared helpers (sourced by the other scripts)
GMS=com.google.android.gms

detect_region(){
  r=$(getprop ro.miui.build.region)
  [ -z "$r" ] && r=$(getprop ro.miui.region)
  echo "$r" | tr 'A-Z' 'a-z'
}

valid_pkg(){
  case "$1" in
    ""|*[!A-Za-z0-9_.]*) return 1 ;;
    *.*) return 0 ;;
    *) return 1 ;;
  esac
}

installed(){ pm path "$1" >/dev/null 2>&1; }

# Exit codes shared by apply.sh, gctl.sh and job.sh (documented in docs/ERROR-CODES.md)
HG_OK=0; HG_E_FAIL=1; HG_E_USAGE=2; HG_E_MANIFEST=3; HG_E_CORE=4; HG_E_NEEDED=5; HG_E_BUSY=6; HG_E_ENV=7; HG_E_PARTIAL=8

# Levelled log (INFO / OK / WARN / ERROR). The caller sets LOG; without it nothing is written.
# LOG_LEVEL (settings.conf): error = errors only, warn = warnings and errors, info (default) = everything.
_logw(){
  [ -n "$LOG" ] || return 0
  case "$LOG_LEVEL:$1" in
    error:ERROR|warn:ERROR|warn:WARN|info:*|:*) ;;
    *:ERROR) ;;
    *) return 0 ;;
  esac
  echo "$(date +%m-%d_%H:%M:%S) $1 $2" >> "$LOG"; return 0
}
log(){ _logw INFO "$*"; }
log_ok(){ _logw OK "$*"; }
log_warn(){ _logw WARN "$*"; }
log_err(){ _logw ERROR "$*"; }
