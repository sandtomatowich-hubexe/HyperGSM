#!/system/bin/sh
# inventory.sh all | pkg NAME | summary NAME | device | modules | report | save | diff
#
# READ-ONLY observation of what is on the device. Only "save" writes, and only HyperGSM's own state files.
# Observation and ORIGIN are separate facts:
#   OBS     what is seen now (paths, flags, versions, which root module supplies a path, boot-state values)
#   ORIGIN  who put it there. Always "unknown" unless a RECORDED fact says otherwise:
#             hypergsm            the package is in HyperGSM's own managed list
#             module:<id>         the path exists inside an enabled root module
#             declared:<value>    you wrote it in $STATE/baseline.tsv (pkg<TAB>image|installed-by-user|flashed|unknown)
#   Boot state, partition fields, flags, paths and install times NEVER feed ORIGIN.
HG_READONLY=1; export HG_READONLY
G_DIR=${0%/*}; . "$G_DIR/lib.sh"
HG_ADB=${HG_ADB:-/data/adb}
MODS=${HG_MODULES_DIR:-$HG_ADB/modules}
BASELINE=$STATE/baseline.tsv
T=""; command -v timeout >/dev/null 2>&1 && T="timeout 15"

valid_pkg() { case "$1" in ""|*[!A-Za-z0-9_.]*) return 1 ;; *.*) return 0 ;; *) return 1 ;; esac; }
val() { printf %s "$1" | tr '\t\r\n' '   ' | san | cut -c1-200; }
obs() { printf 'OBS\t%s\t%s\t%s\n' "$1" "$2" "$(val "$3")"; }
dev() { printf 'DEV\t%s\t%s\n' "$1" "$(val "$2")"; }
kv() { echo "$1" | x awk -F= -v k="$2" '$1 == k { sub(/^[^=]*=/, ""); print; exit }'; }
has_tok() { case " $1 " in *" $2 "*) return 0 ;; esac; return 1; }
path_class() {
  case "$1" in
    "") echo "" ;;
    /data/*) echo data-app ;;
    /system/*|/system_ext/*|/product/*|/vendor/*|/odm/*|/oem/*) echo partition-dir ;;
    *) echo other ;;
  esac
}
part_tokens() { _o=""; for _t in PRODUCT SYSTEM_EXT VENDOR ODM OEM; do has_tok "$1" "$_t" && _o="$_o $_t"; done; echo "${_o# }"; }
module_rel() {
  case "$1" in
    /system_ext/*) echo "system/system_ext/${1#/system_ext/}" ;;
    /product/*) echo "system/product/${1#/product/}" ;;
    /vendor/*) echo "system/vendor/${1#/vendor/}" ;;
    /odm/*) echo "system/odm/${1#/odm/}" ;;
    /system/*) echo "system/${1#/system/}" ;;
  esac
}
providers() { # path -> "id" or "id(disabled)" for every module whose tree contains it
  _rel=$(module_rel "$1"); [ -n "$_rel" ] || return 0
  for _m in "$MODS"/*/; do
    [ -d "$_m" ] || continue
    if [ -e "${_m}${_rel}" ] || [ -e "${_m}${_rel#system/}" ]; then
      _id=${_m%/}; _id=${_id##*/}
      if [ -e "${_m}disable" ] || [ -e "${_m}remove" ]; then echo "$_id(disabled)"
      elif [ -e "${_m}skip_mount" ]; then echo "$_id(skip_mount)"
      else echo "$_id"; fi
    fi
  done
}

origin_of() { # package providers-list
  if [ -s "$PKGS" ] && grep -q "^$1$TAB" "$PKGS" 2>/dev/null; then echo "hypergsm	managed list"; return; fi
  for _p in $2; do case "$_p" in *"("*")") ;; *) echo "module:$_p	path found in an enabled module"; return ;; esac; done
  if [ -f "$BASELINE" ]; then
    _d=$(x awk -F"$TAB" -v k="$1" '$1 == k { print $2; exit }' "$BASELINE" | tr -d '\r')
    case "$_d" in image|installed-by-user|flashed|unknown) echo "declared:$_d	declared in baseline.tsv"; return ;; esac
  fi
  echo "unknown	no recorded fact"
}

cmd_pkg() {
  p=$1
  valid_pkg "$p" || { echo "ERR	bad package name"; return 1; }
  present=unavailable; basis=""; perr=""; ppaths=""
  if have pm; then
    pout=$(pm path "$p" 2>&1); prc=$?
    case "$pout" in
      package:*) present=yes; basis=pm; ppaths=$(echo "$pout" | sed -n 's/^package://p' | tr '\n' ' ') ;;
      "") if [ $prc -eq 1 ]; then present=no; basis=pm; fi ;;
      *) perr=$(echo "$pout" | head -n 1) ;;
    esac
  fi
  DS=""
  if have dumpsys; then DS=$($T dumpsys package "$p" 2>/dev/null | x awk -v PKG="$p" -f "$G_DIR/inventory.awk" | head -n 80); fi
  [ "$(kv "$DS" seen.active)" = 1 ] && [ "$present" = unavailable ] && { present=yes; basis=dumpsys; }
  obs "$p" present "$present"; [ -n "$basis" ] && obs "$p" present_basis "$basis"; [ -n "$perr" ] && obs "$p" pm_error "$perr"
  [ -n "$ppaths" ] && obs "$p" pm_paths "$ppaths"
  all_paths=""
  for r in active hidden; do
    [ "$(kv "$DS" "seen.$r")" = 1 ] || continue
    for k in codePath versionCode versionName minSdk targetSdk flags privateFlags installer firstInstall lastUpdate partition primaryCpuAbi splits; do
      v=$(kv "$DS" "$r.$k"); [ -n "$v" ] && obs "$p" "$r.$k" "$v"
    done
    cp_=$(kv "$DS" "$r.codePath"); [ -n "$cp_" ] && { obs "$p" "$r.path_class" "$(path_class "$cp_")"; all_paths="$all_paths $cp_"; }
    pt=$(part_tokens "$(kv "$DS" "$r.privateFlags") $(kv "$DS" "$r.flags")"); [ -n "$pt" ] && obs "$p" "$r.partition_flags" "$pt"
  done
  af=$(kv "$DS" active.flags); apf=$(kv "$DS" active.privateFlags)
  if [ -n "$af" ]; then
    if has_tok "$af" SYSTEM; then obs "$p" system_flag yes; else obs "$p" system_flag no; fi
    if has_tok "$af" PRIVILEGED || has_tok "$apf" PRIVILEGED; then obs "$p" privileged_flag yes; else obs "$p" privileged_flag no; fi
  else obs "$p" system_flag unknown; obs "$p" privileged_flag unknown; fi
  if [ "$(kv "$DS" seen.hidden)" = 1 ] || has_tok "$af" UPDATED_SYSTEM_APP; then obs "$p" updated_system_app yes
  elif [ -n "$af" ]; then obs "$p" updated_system_app no
  else obs "$p" updated_system_app unknown; fi
  prov=""
  for pp in $all_paths $ppaths; do
    case "$pp" in /data/*) continue ;; esac
    prov="$prov $(providers "$pp" | tr '\n' ' ')"
  done
  prov=$(echo $prov | tr ' ' '\n' | sort -u | tr '\n' ' ' | sed 's/ $//')
  [ -n "$prov" ] && obs "$p" module_providers "$prov"
  o=$(origin_of "$p" "$prov"); printf 'ORIGIN\t%s\t%s\t%s\n' "$p" "${o%%	*}" "${o#*	}"
}

cmd_summary() { # one ASCII sentence for the planner's reason text; empty when nothing useful is known
  out=$(cmd_pkg "$1") || return 0
  g() { echo "$out" | x awk -F"$TAB" -v p="$1" -v k="$2" '$1 == "OBS" && $2 == p && $3 == k { print $4; exit }'; }
  pr=$(g "$1" present)
  [ "$pr" = unavailable ] && return 0
  [ "$pr" = no ] && { echo "not installed"; return 0; }
  up=$(g "$1" updated_system_app); sf=$(g "$1" system_flag); ac=$(g "$1" active.path_class)
  hp=$(g "$1" hidden.codePath); hv=$(g "$1" hidden.versionName); av=$(g "$1" active.versionName); ap=$(g "$1" active.codePath)
  if [ "$up" = yes ] && [ -n "$hp" ]; then s="updated system app (system copy $hp ${hv:+version $hv}, active ${av:-version unknown})"
  elif [ "$up" = yes ]; then s="updated system app"
  elif [ "$sf" = yes ]; then s="system app at ${ap:-unknown path}"
  elif [ "$ac" = data-app ]; then s="installed under /data/app (no hidden system copy seen)"
  else s="present (details unavailable)"; fi
  o=$(echo "$out" | x awk -F"$TAB" '$1 == "ORIGIN" { print $3; exit }')
  echo "$s; origin ${o:-unknown}" | cut -c1-200
}

manifest_pkgs() {
  for f in "$G_DIR/manifest.json" "$G_DIR/apps.json"; do
    [ -f "$f" ] && x awk -f "$G_DIR/json.awk" "$f" 2>/dev/null | x awk -F"$TAB" '$1 ~ /^packages\.[0-9]+\.package$/ { print $2 }'
  done | sort -u
}

cmd_modules() {
  for m in "$MODS"/*/; do
    [ -d "$m" ] || continue
    id=${m%/}; id=${id##*/}
    ver=$(sed -n 's/^version=//p' "${m}module.prop" 2>/dev/null | head -n 1)
    st=enabled; [ -e "${m}disable" ] && st=disabled; [ -e "${m}remove" ] && st=removing; [ -e "${m}skip_mount" ] && st="$st,skip_mount"
    meta=no; grep -q '^metamodule=1' "${m}module.prop" 2>/dev/null && meta=yes
    sysd=no; [ -d "${m}system" ] && sysd=yes
    web=no; [ -d "${m}webroot" ] && web=yes
    printf 'MOD\t%s\t%s\t%s\tmetamodule=%s\tsystem_dir=%s\twebui=%s\n' "$id" "$(val "${ver:--}")" "$st" "$meta" "$sysd" "$web"
  done
}

cmd_device() {
  dev fingerprint "$(getprop ro.build.fingerprint)"; dev sdk "$(dev_sdk)"; dev abis "$(dev_abis)"
  dev boot.flash_locked "$(getprop ro.boot.flash.locked)"; dev boot.vbmeta_device_state "$(getprop ro.boot.vbmeta.device_state)"
  dev boot.verifiedbootstate "$(getprop ro.boot.verifiedbootstate)"
  dev boot.note "observations about the running image only; never used to infer what was originally shipped or who installed what"
  dev privapp_enforcement "$(getprop ro.control_privapp_permissions)"
  ksu=no; { [ -d "$HG_ADB/ksu" ] || [ -x "$HG_ADB/ksud" ]; } && ksu=yes
  ap=no; { [ -d "$HG_ADB/ap" ] || [ -x "$HG_ADB/apd" ]; } && ap=yes
  mg=no; { [ -d "$HG_ADB/magisk" ] || command -v magisk >/dev/null 2>&1; } && mg=yes
  dev root.kernelsu_family_files "$ksu"; dev root.apatch_files "$ap"; dev root.magisk_files "$mg"
  dev root.note "file-based hints only; forks are not told apart and more than one manager can leave files behind"
  metas=""; metas_on=""
  for m in "$MODS"/*/; do
    [ -d "$m" ] || continue
    grep -q '^metamodule=1' "${m}module.prop" 2>/dev/null || continue
    id=${m%/}; id=${id##*/}; metas="$metas $id"
    [ -e "${m}disable" ] || [ -e "${m}remove" ] || metas_on="$metas_on $id"
  done
  dev metamodules "${metas# }"; dev metamodules_enabled "${metas_on# }"
  am=""; [ -L "$HG_ADB/metamodule" ] && am=$(readlink "$HG_ADB/metamodule" 2>/dev/null); am=${am##*/}
  dev active_metamodule "$am"
  if [ "$ksu" = yes ] && [ "$ap" = no ] && [ "$mg" = no ]; then
    if [ -n "$am" ]; then dev payload_mount "kernelsu family: an active metamodule is linked (it decides how system/ is mounted)"
    elif [ -n "$metas_on" ]; then dev payload_mount "kernelsu family: an enabled metamodule is present (it decides how system/ is mounted)"
    else dev payload_mount "kernelsu family: NO enabled metamodule found; module system/ directories are documented as not mounted without one"; fi
  elif [ "$ap" = yes ] || [ "$mg" = yes ]; then dev payload_mount "manager with built-in mounting expected; not verified here"
  else dev payload_mount unknown; fi
  dev hypergsm_version "$(sed -n 's/^version=//p' "$MODDIR/module.prop" 2>/dev/null | head -n 1)"
}

cmd_all() { cmd_device; cmd_modules; for p in $(manifest_pkgs); do cmd_pkg "$p"; done; }

cmd_report() {
  echo "HyperGSM inventory. Read-only observation; origin is never inferred."
  echo; echo "== Device =="; cmd_device | cut -f2,3 | sed 's/\t/: /'
  echo; echo "== Root modules =="; cmd_modules | cut -f2- | sed 's/\t/  /g'
  echo; echo "== Packages =="
  for p in $(manifest_pkgs); do echo "$p: $(cmd_summary "$p")"; done
  echo; echo "== Limits =="
  echo "- Origin is unknown unless HyperGSM manages the package, an enabled module supplies the path, or baseline.tsv says so."
  echo "- Partition fields, flags, install times and boot state describe the current device only."
  echo "- Fields shown as unavailable could not be read (for example when pm/cmd package fail with a binder error)."
}

case "$1" in
  all) cmd_all | head -c 60000 ;;
  pkg) valid_pkg "$2" || { echo "ERR	bad package name"; exit 2; }; cmd_pkg "$2" | head -c 20000 ;;
  summary) valid_pkg "$2" || { echo "ERR	bad package name"; exit 2; }; cmd_summary "$2" ;;
  device) cmd_device ;;
  modules) cmd_modules ;;
  report) cmd_report | san | head -c 60000 ;;
  save)
    mkdir -p "$STATE" || exit 1
    cmd_all > "$STATE/inventory.last.tmp" && mv -f "$STATE/inventory.last.tmp" "$STATE/inventory.last"
    [ -f "$STATE/inventory.first" ] || cp "$STATE/inventory.last" "$STATE/inventory.first"
    echo "saved (first-seen snapshot kept)" ;;
  diff)
    [ -f "$STATE/inventory.first" ] && [ -f "$STATE/inventory.last" ] || { echo "no snapshots yet (run: inventory.sh save)"; exit 0; }
    echo "== appeared since first seen =="; grep -vxFf "$STATE/inventory.first" "$STATE/inventory.last" | head -n 100
    echo "== gone since first seen =="; grep -vxFf "$STATE/inventory.last" "$STATE/inventory.first" | head -n 100 ;;
  *) echo "usage: inventory.sh all|pkg NAME|summary NAME|device|modules|report|save|diff"; exit 2 ;;
esac
exit 0
