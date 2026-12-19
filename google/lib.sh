# HyperGSM Google component: shared helpers.
# POSIX sh only; must work in Android mksh and busybox ash (no arrays, no [[ ]], no local).
G_DIR=${G_DIR:-${0%/*}}
MODDIR=${MODDIR:-${G_DIR%/*}}
HG_DATA=${HG_DATA:-/data/adb/hypergsm}
CACHE=$HG_DATA/cache
STORE=$HG_DATA/store
STATE=$HG_DATA/state
LOGF=$HG_DATA/google.log
IMPORT_DIR=${IMPORT_DIR:-/sdcard/HyperGSM/import}
PKGS=$STATE/packages.tsv
JOBF=$STATE/job
TAB=$(printf '\t')

# HG_READONLY=1 (used by inventory.sh): this process must not create or change anything.
if [ -z "$HG_READONLY" ]; then
  mkdir -p "$CACHE" "$STORE" "$STATE" 2>/dev/null
  [ -f "$PKGS" ] || : > "$PKGS"
fi
[ -f "$MODDIR/settings.conf" ] && . "$MODDIR/settings.conf"
REQUIRE_CERT=${REQUIRE_CERT:-1}     # 1 = refuse builds that carry no signing-certificate pin
APK_CHECK=${APK_CHECK:-1}           # 1 = read package/versionCode/split/certificate from every APK before staging
REQUIRE_TRUSTED_CERT=${REQUIRE_TRUSTED_CERT:-0}   # 1 = the certificate must also be in trusted-certs.json
MANIFEST_NAMES="manifest apps"      # core (MindTheGapps-based) + separately pinned app manifest

# ---- busybox applets (preferred when present: awk/unzip/wget are not in every toybox) ----
BB=""
for _b in /data/adb/ksu/bin/busybox /data/adb/ap/bin/busybox /data/adb/magisk/busybox; do
  [ -x "$_b" ] && { BB=$_b; break; }
done
[ -n "$HG_BB" ] && BB=$HG_BB
BB_APPLETS=""
[ -n "$BB" ] && BB_APPLETS=" $("$BB" --list 2>/dev/null | tr '\n' ' ') "
have() { case "$BB_APPLETS" in *" $1 "*) return 0 ;; esac; command -v "$1" >/dev/null 2>&1; }
x() {
  _xn=$1; shift
  case "$BB_APPLETS" in *" $_xn "*) "$BB" "$_xn" "$@"; return $? ;; esac
  if command -v "$_xn" >/dev/null 2>&1; then "$_xn" "$@"; return $?; fi
  return 127
}

# ---- logging / sanitising ----
glog() {
  [ -n "$HG_READONLY" ] && return 0
  echo "$(date +%m-%d_%H:%M:%S) $*" >> "$LOGF"
  if [ "$(wc -c < "$LOGF" 2>/dev/null || echo 0)" -gt 131072 ]; then
    tail -n 300 "$LOGF" > "$LOGF.tmp" && mv -f "$LOGF.tmp" "$LOGF"
  fi
}
# Plain ASCII only: everything printed for the WebUI goes through this.
san() { tr -c 'A-Za-z0-9 \t\n._:/=@,()[]<>%+#*|;-' '?'; }

# ---- job state (key=value file, atomically replaced) ----
job_patch() {
  cp "$JOBF" "$JOBF.w" 2>/dev/null || : > "$JOBF.w"
  while [ $# -ge 2 ]; do
    grep -v "^$1=" "$JOBF.w" > "$JOBF.w2"
    printf '%s=%s\n' "$1" "$(printf %s "$2" | tr -d '\n\r' | cut -c1-160)" >> "$JOBF.w2"
    mv -f "$JOBF.w2" "$JOBF.w"
    shift 2
  done
  mv -f "$JOBF.w" "$JOBF"
}
job_get() { sed -n "s/^$1=//p" "$JOBF" 2>/dev/null | head -n 1; }
cancelled() { [ -f "$STATE/cancel" ]; }

# ---- JSON access (flattened files, see json.awk) ----
jflat() { x awk -f "$G_DIR/json.awk" "$1" > "$2.tmp" && mv -f "$2.tmp" "$2"; }
jget_f() { x awk -F"$TAB" -v k="$2" '$1 == k { print $2; exit }' "$1"; }
jget() { jget_f "$FLAT" "$1"; }

# ---- manifests ----
# Two JSON files are merged into one flat view: manifest.json (core GMS) and apps.json (pinned apps).
# For each file the copy with the higher "revision" wins (bundled copy wins ties). Schema 1 and 2 load.
FLAT=$STATE/manifest.flat
manifest_pick() {
  _b=$G_DIR/$1.json; _r=$STATE/$1.remote.json; _use=$_b
  if [ -f "$_r" ] && [ -f "$_b" ]; then
    jflat "$_b" "$STATE/$1.b.flat" 2>/dev/null; jflat "$_r" "$STATE/$1.r.flat" 2>/dev/null
    _rb=$(jget_f "$STATE/$1.b.flat" revision); _rr=$(jget_f "$STATE/$1.r.flat" revision)
    [ "${_rr:-0}" -gt "${_rb:-0}" ] && _use=$_r
  fi
  echo "$_use"
}
manifest_prepare() {
  _sig=""
  for _n in $MANIFEST_NAMES; do
    _f=$(manifest_pick "$_n"); [ -f "$_f" ] || continue
    _sig="$_sig $_f $(sha_of "$_f")"
  done
  if [ -f "$FLAT" ] && [ "$(cat "$STATE/manifest.src" 2>/dev/null)" = "$_sig" ]; then return 0; fi
  : > "$FLAT.tmp"; _off=0
  for _n in $MANIFEST_NAMES; do
    _f=$(manifest_pick "$_n"); [ -f "$_f" ] || continue
    jflat "$_f" "$STATE/m.$_n.flat" || { glog "manifest: invalid JSON in $_f"; rm -f "$FLAT.tmp"; return 1; }
    _sc=$(jget_f "$STATE/m.$_n.flat" schema)
    case "$_sc" in 1|2) ;; *) glog "manifest: $_f has unsupported schema '$_sc'"; rm -f "$FLAT.tmp"; return 1 ;; esac
    _cnt=$(jget_f "$STATE/m.$_n.flat" 'packages.#'); _cnt=${_cnt:-0}
    x awk -F"$TAB" -v off="$_off" 'BEGIN { OFS = "\t" }
      $1 == "packages.#" { next }
      $1 ~ /^packages\.[0-9]+(\.|$)/ { split($1, a, "."); r = substr($1, length("packages." a[2]) + 1); $1 = "packages." (a[2] + off) r; print; next }
      { next }' "$STATE/m.$_n.flat" >> "$FLAT.tmp"
    _i=0
    while [ "$_i" -lt "$_cnt" ]; do
      printf 'packages.%s.source\t%s\npackages.%s.schema\t%s\n' "$((_off + _i))" "$_n" "$((_off + _i))" "$_sc" >> "$FLAT.tmp"
      _i=$((_i + 1))
    done
    printf 'revision.%s\t%s\n' "$_n" "$(jget_f "$STATE/m.$_n.flat" revision)" >> "$FLAT.tmp"
    _off=$((_off + _cnt))
  done
  printf 'packages.#\t%s\n' "$_off" >> "$FLAT.tmp"
  mv -f "$FLAT.tmp" "$FLAT"
  x awk -F"$TAB" '$1 ~ /^packages\.[0-9]+\.id$/ { split($1, a, "."); print $2 "\t" a[2] }' "$FLAT" > "$STATE/pkg.idx"
  if [ -n "$(cut -f1 "$STATE/pkg.idx" | sort | uniq -d)" ]; then
    glog "manifest: duplicate package id across manifests"; rm -f "$FLAT" "$STATE/manifest.src"; return 1
  fi
  echo "$_sig" > "$STATE/manifest.src"
  return 0
}
pkg_index() { x awk -F"$TAB" -v k="$1" '$1 == k { print $2; exit }' "$STATE/pkg.idx"; }

# ---- device facts ----
dev_sdk() { getprop ro.build.version.sdk; }
dev_abis() { getprop ro.product.cpu.abilist; }
region() { r=$(getprop ro.miui.build.region); [ -z "$r" ] && r=$(getprop ro.miui.region); echo "$r" | tr 'A-Z' 'a-z'; }
# Package listing. A listing counts only when it really contains "package:" lines: some contexts make `cmd package list`
# exit 0 with no output, so a plain `a || b` fallback is not enough. Order: with versions first, then without.
_list_run() {
  case "$1" in
    1) cmd package list packages --show-versioncode ;;
    2) pm list packages --show-versioncode ;;
    3) cmd package list packages ;;
    4) pm list packages ;;
  esac 2>/dev/null | tr -d '\r'
}
list_method() { # prints 1-4 (see _list_run) or 0 when no listing works
  for _n in 1 2 3 4; do
    _il=$(_list_run $_n)
    if printf '%s\n' "$_il" | grep -q '^package:'; then echo $_n; return 0; fi
  done
  echo 0; return 1
}
installed_list() { # "package:<name> versionCode:<n>" lines (versionCode part missing when only a plain listing works)
  for _n in 1 2 3 4; do
    _il=$(_list_run $_n)
    if printf '%s\n' "$_il" | grep -q '^package:'; then printf '%s\n' "$_il"; return 0; fi
  done
  return 1
}
# Package-listing helpers. A listing only counts when it actually contains package lines; an empty or error-only
# answer is "unknown", never "nothing is installed".
list_usable() { grep -q '^package:' "$1" 2>/dev/null; }
list_has() { # package list-file -> 0 when the listing names the package (version or not)
  _re=$(printf '%s' "$1" | sed 's/\./\\./g')
  grep -Eq "^package:${_re}( |\$)" "$2" 2>/dev/null
}
pm_path_present() { _o=$(pm path "$1" 2>/dev/null); case "$_o" in package:*) return 0 ;; esac; return 1; }  # positive evidence only
inst_vcode() { # $1 = package name, $2 = optional cached list file
  if [ -n "$2" ] && [ -f "$2" ]; then _l=$(cat "$2"); else _l=$(installed_list); fi
  _v=$(echo "$_l" | sed -n "s/^package:$1 versionCode:\([0-9]*\).*/\1/p" | head -n 1)
  # a plain listing carries no versions: ask dumpsys, but only for a package the listing does name
  if [ -z "$_v" ] && ! echo "$_l" | grep -q ' versionCode:'; then
    _v=$(dumpsys package "$1" 2>/dev/null | sed -n 's/^ *versionCode=\([0-9][0-9]*\).*/\1/p' | head -n 1)
  fi
  echo "$_v"
}
sha_of() { x sha256sum "$1" 2>/dev/null | cut -d' ' -f1; }
fsize() { wc -c < "$1" 2>/dev/null | tr -d ' '; }

# ---- managed packages (packages.tsv): id vcode version location dir status partition ----
# Rows written by v0.4 have no partition column: it reads as empty and means "system".
pk_row() { x awk -F"$TAB" -v k="$1" '$1 == k { print; exit }' "$PKGS"; }
pk_field() { echo "$1" | cut -d"$TAB" -f"$2"; }
pk_drop() { grep -v "^$1$TAB" "$PKGS" > "$PKGS.tmp"; mv -f "$PKGS.tmp" "$PKGS"; }
pk_put() { # id vcode version location dir status [partition]
  pk_drop "$1"
  printf '%s\t%s\t%s\t%s\t%s\t%s\t%s\n' "$1" "$2" "$3" "$4" "$5" "$6" "${7:-system}" >> "$PKGS"
}
part_prefix() { case "$1" in product) echo system/product ;; system_ext) echo system/system_ext ;; *) echo system ;; esac; }
is_hex64() { case "$1" in ""|*[!0-9a-fA-F]*) return 1 ;; esac; [ ${#1} -eq 64 ]; }
# Destination of a config/permission file relative to the module's system/ directory.
etc_rel() {
  case "$1" in
    system/etc/*) _r=${1#system/} ;;
    etc/*|product/etc/*|system_ext/etc/*) _r=$1 ;;
    *) return 1 ;;
  esac
  safe_rel "$_r" || return 1
  echo "$_r"
}

file_ok() { # path sha256 [size]
  [ -f "$1" ] && [ -n "$2" ] || return 1
  [ "$(sha_of "$1")" = "$(echo "$2" | tr 'A-F' 'a-f')" ] || return 1
  if [ -n "$3" ] && [ "$3" != 0 ]; then [ "$(fsize "$1")" = "$3" ] || return 1; fi
  return 0
}
safe_name() { case "$1" in ""|.*|*[!A-Za-z0-9._+-]*) return 1 ;; esac; return 0; }
safe_rel() { case "$1" in ""|/*|*..*|*[!A-Za-z0-9._/+-]*) return 1 ;; esac; return 0; }

# ---- variant selection ----
# A build is only deployable when it is supported, compatible and fully pinned.
# select_variant prints  OK|<index>|<versionCode>|<version>   or   NO|<reason>
abi_rank() { _i=0; for _a in $(echo "$ABIS" | tr ',' ' '); do [ "$_a" = "$1" ] && { echo $_i; return; }; _i=$((_i + 1)); done; echo 99; }

variant_rank() { # pkg-index variant-index -> lowest ABI rank (99 = no match)
  _b="packages.$1.variants.$2"; _na=$(jget "$_b.abi.#"); _rank=99
  if [ -z "$_na" ] || [ "$_na" = 0 ]; then echo 0; return; fi
  _a=0
  while [ "$_a" -lt "$_na" ]; do
    _ab=$(jget "$_b.abi.$_a")
    case "$_ab" in universal|noarch) _r=0 ;; *) _r=$(abi_rank "$_ab") ;; esac
    [ "$_r" -lt "$_rank" ] && _rank=$_r
    _a=$((_a + 1))
  done
  echo "$_rank"
}

# config/permission files a package or variant wants installed: "src<TAB>dst<TAB>sha256"
etc_emit() { # prefix
  _n=$(jget "$1.#"); _e=0
  while [ "$_e" -lt "${_n:-0}" ]; do
    printf '%s\t%s\t%s\n' "$(jget "$1.$_e.src")" "$(jget "$1.$_e.dst")" "$(jget "$1.$_e.sha256")"
    _e=$((_e + 1))
  done
}
etc_all() { # pkg-index variant-index
  etc_emit "packages.$1.etc"; etc_emit "packages.$1.extras"; etc_emit "packages.$1.variants.$2.etc"
}

variant_issue() { # pkg-index variant-index -> reason, or nothing when the build may be deployed
  _b="packages.$1.variants.$2"
  _kind=$(jget "packages.$1.kind"); [ -n "$_kind" ] || _kind=app
  _t=$(jget "$_b.type"); [ -n "$_t" ] || _t=apk
  _u=$(jget "$_b.unsupported"); [ -n "$_u" ] && { echo "unsupported: $_u"; return; }
  [ "$_t" = apex ] && { echo "unsupported: APEX deployment is not supported"; return; }
  case "$_t" in apk|config) ;; *) echo "unknown build type $_t"; return ;; esac
  _mn=$(jget "$_b.min_sdk"); _mx=$(jget "$_b.max_sdk")
  [ -n "$_mn" ] && [ "${SDK:-0}" -lt "$_mn" ] && { echo "needs Android SDK $_mn or newer (device: $SDK)"; return; }
  [ -n "$_mx" ] && [ "${SDK:-0}" -gt "$_mx" ] && { echo "built for SDK $_mx or older (device: $SDK)"; return; }
  _schema=$(jget "packages.$1.schema"); _schema=${_schema:-1}
  if [ "$_kind" != config ]; then
    [ "$(variant_rank "$1" "$2")" -ge 99 ] && { echo "no ABI match (device: $ABIS)"; return; }
    _pk=$(jget "packages.$1.package"); _vp=$(jget "$_b.package")
    if [ -n "$_vp" ] && [ "$_vp" != "$_pk" ]; then echo "package name mismatch ($_vp)"; return; fi
    if [ "$_schema" -ge 2 ] && [ -z "$_vp" ]; then echo "package name is not pinned"; return; fi
    _nf=$(jget "$_b.files.#"); [ "${_nf:-0}" -gt 0 ] || { echo "build lists no files"; return; }
    _f=0; _bases=0; _roles=0
    while [ "$_f" -lt "$_nf" ]; do
      _fn=$(jget "$_b.files.$_f.name"); _fs=$(jget "$_b.files.$_f.sha256"); _fz=$(jget "$_b.files.$_f.size")
      safe_name "$_fn" || { echo "unsafe file name"; return; }
      is_hex64 "$_fs" || { echo "$_fn has no SHA-256"; return; }
      case "$_fz" in ""|0|*[!0-9]*) echo "$_fn has no size"; return ;; esac
      _ro=$(jget "$_b.files.$_f.role")
      if [ -n "$_ro" ]; then _roles=1; [ "$_ro" = base ] && _bases=$((_bases + 1)); fi
      _f=$((_f + 1))
    done
    if [ $_roles = 1 ] && [ $_bases -ne 1 ]; then echo "split set needs exactly one base APK"; return; fi
    _sr=$(jget "$_b.splits_required.#"); _s=0
    while [ "$_s" -lt "${_sr:-0}" ]; do
      _want=$(jget "$_b.splits_required.$_s"); _have=0; _f=0
      while [ "$_f" -lt "$_nf" ]; do [ "$(jget "$_b.files.$_f.split")" = "$_want" ] && _have=1; _f=$((_f + 1)); done
      [ $_have = 1 ] || { echo "required split '$_want' is missing"; return; }
      _s=$((_s + 1))
    done
    if [ "$REQUIRE_CERT" = 1 ]; then
      is_hex64 "$(jget "$_b.cert_sha256")" || { echo "no signing-certificate pin"; return; }
    fi
  fi
  etc_all "$1" "$2" | while IFS="$TAB" read -r _es _ed _eh; do
    [ -n "$_es" ] || continue
    safe_rel "$_es" && etc_rel "$_ed" >/dev/null || { echo "bad config path $_es"; break; }
    if [ "$_schema" -ge 2 ] && ! is_hex64 "$_eh"; then echo "config file $_es has no SHA-256"; break; fi
    [ -f "$G_DIR/files/$_es" ] || { echo "config file $_es is missing from the module"; break; }
    if [ -n "$_eh" ] && [ "$(sha_of "$G_DIR/files/$_es")" != "$(echo "$_eh" | tr 'A-F' 'a-f')" ]; then echo "config file $_es does not match its SHA-256"; break; fi
  done | head -n 1
}

select_variant() { # pkg-index
  SDK=${SDK:-$(dev_sdk)}; ABIS=${ABIS:-$(dev_abis)}
  _idx=$1
  _un=$(jget "packages.$_idx.unsupported"); [ -n "$_un" ] && { echo "NO|unsupported: $_un"; return; }
  _nv=$(jget "packages.$_idx.variants.#")
  [ "${_nv:-0}" -gt 0 ] || { echo "NO|no builds in the manifest"; return; }
  _pin=$(jget "packages.$_idx.selected")
  _first=""; _cands=""; _vcs=""; _v=0
  while [ "$_v" -lt "$_nv" ]; do
    _vc=$(jget "packages.$_idx.variants.$_v.versionCode")
    if [ -z "$_pin" ] || [ "${_vc:-0}" = "$_pin" ]; then
      _iss=$(variant_issue "$_idx" "$_v")
      if [ -n "$_iss" ]; then [ -n "$_first" ] || _first=$_iss
      else
        _cands="$_cands $_v"
        case " $_vcs " in *" ${_vc:-0} "*) ;; *) _vcs="$_vcs ${_vc:-0}" ;; esac
      fi
    fi
    _v=$((_v + 1))
  done
  if [ -z "$_cands" ]; then
    if [ -n "$_pin" ] && [ -z "$_first" ]; then echo "NO|pinned build $_pin is not in the manifest"
    else echo "NO|${_first:-no compatible build}"; fi
    return
  fi
  set -- $_vcs
  if [ -z "$_pin" ] && [ $# -gt 1 ]; then echo "NO|unpinned: $# builds available and none is selected"; return; fi
  _best=""; _brank=99
  for _c in $_cands; do
    _r=$(variant_rank "$_idx" "$_c")
    if [ "$(jget "packages.$_idx.kind")" = config ]; then _r=0; fi
    if [ -z "$_best" ] || [ "$_r" -lt "$_brank" ]; then _best=$_c; _brank=$_r; fi
  done
  echo "OK|$_best|$(jget "packages.$_idx.variants.$_best.versionCode")|$(jget "packages.$_idx.variants.$_best.version")"
}

# ---- fault injection (tests only): HG_CRASH_AT=<name> kills the script dead at that point ----
crash_point() { [ -n "$HG_CRASH_AT" ] && [ "$HG_CRASH_AT" = "$1" ] && kill -9 "$PPID" $$; return 0; }

# fault injection (tests only; inert unless HG_FAIL_AT is set): the named step reports failure.
# HG_FAIL_ONCE=1 makes it fail only the first time, to model a transient fault.
fail_point() {
  [ -n "$HG_FAIL_AT" ] && [ "$HG_FAIL_AT" = "$1" ] || return 0
  if [ -n "$HG_FAIL_ONCE" ]; then [ -f "$HG_DATA/.failed-$1" ] && return 0; : > "$HG_DATA/.failed-$1"; fi
  return 1
}
