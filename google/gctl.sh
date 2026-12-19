#!/system/bin/sh
# gctl.sh - the only entry point the WebUI uses.
#   start <action> [arg] | status | cancel | info | list | profiles | log | reboot
# Every command returns quickly; long work happens in job.sh in the background.
G_DIR=${0%/*}; . "$G_DIR/lib.sh"
cmd=$1; shift

job_alive() { # a zombie (killed, not yet reaped) is not a running job
  [ -d "$STATE/lock" ] && _p=$(cat "$STATE/lock/pid" 2>/dev/null) && [ -n "$_p" ] && kill -0 "$_p" 2>/dev/null || return 1
  if [ -r "/proc/$_p/stat" ]; then
    case "$(sed 's/^[^)]*) //' "/proc/$_p/stat" 2>/dev/null | cut -c1)" in Z|X) return 1 ;; esac
  fi
  return 0
}

case "$cmd" in
  start)
    action=$1; arg=$2
    case "$action" in deploy|update|remove|refresh|verify|reset) ;; *) echo "bad action"; exit 2 ;; esac
    case "$arg" in *[!A-Za-z0-9_\ -]*) echo "bad argument"; exit 2 ;; esac
    if job_alive; then echo busy; exit 6; fi
    rm -rf "$STATE/lock"; rm -f "$STATE/cancel"
    : > "$JOBF"
    job_patch ACTION "$action" ARG "$arg" STATUS running STEP queued PCT 0 MSG "Queued"
    nohup sh "$G_DIR/job.sh" "$action" "$arg" >/dev/null 2>&1 </dev/null &
    echo started ;;

  status)
    running=0; job_alive && running=1
    if [ "$(job_get STATUS)" = running ] && [ $running = 0 ]; then
      job_patch STATUS failed STEP failed MSG "The job was interrupted. Retry to continue."
    fi
    { cat "$JOBF" 2>/dev/null
      echo "RUNNING=$running"
      echo "PROFILE=$(cat "$STATE/profile" 2>/dev/null)"
      [ -f "$STATE/pending_reboot" ] && echo "PENDING_REBOOT=1" || echo "PENDING_REBOOT=0"
      if [ -f "$STATE/QUARANTINE" ]; then echo "QUARANTINE=$(head -n 1 "$STATE/QUARANTINE")"; else echo "QUARANTINE="; fi
      echo "LASTJOB=$(cat "$STATE/last.job" 2>/dev/null)"
    } | san ;;

  cancel)
    touch "$STATE/cancel"; [ -f "$STATE/dl.pid" ] && kill "$(cat "$STATE/dl.pid")" 2>/dev/null
    echo cancelling ;;

  plan)
    # dry run: what a deployment of this profile would do. Nothing is downloaded, staged or changed.
    p=$1; case "$p" in ""|*[!a-z0-9_-]*) echo "bad profile"; exit 2 ;; esac
    if job_alive; then echo busy; exit 6; fi
    out=$(sh "$G_DIR/plan.sh" "$p" 2>&1) || { echo "$out" | head -n 1 | san; exit 3; }
    echo "$out" | head -n 1 | sed 's/^/PLAN|/' | san
    while IFS="$TAB" read -r id act v ver vc reason; do echo "PLAN|$id|$act|$ver|$reason"; done < "$STATE/plan.tsv" | san ;;

  info)
    manifest_prepare >/dev/null 2>&1; [ -f "$G_DIR/trusted-certs.json" ] && jflat "$G_DIR/trusted-certs.json" "$STATE/trust.flat" 2>/dev/null
    dl=none; have curl && dl=curl; [ $dl = none ] && have wget && dl=wget
    ok() { have "$1" && echo 1 || echo 0; }
    mgr=$(sed -n 's/^MANAGER=//p' "$HG_DATA/install.env" 2>/dev/null | head -n 1)
    if [ -z "$mgr" ]; then mgr=magisk; [ -x /data/adb/ksu/bin/busybox ] && mgr=ksu; [ -x /data/adb/ap/bin/busybox ] && mgr=apatch; fi
    free=$(df -k /data 2>/dev/null | tail -n 1 | tr -s ' ' | cut -d' ' -f4)
    { echo "ABIS=$(dev_abis)"; echo "SDK=$(dev_sdk)"; echo "REGION=$(region)"; echo "ROOT=$mgr"; echo "PKG_LIST=$(list_method)"; echo "VERSION=$(sed -n 's/^version=//p' "$MODDIR/module.prop")"
      echo "DOWNLOADER=$dl"; echo "AWK=$(ok awk)"; echo "SHA256=$(ok sha256sum)"; echo "UNZIP=$(ok unzip)"
      echo "FREE_MB=$(( ${free:-0} / 1024 ))"
      echo "PRIVAPP_MODE=$(getprop ro.control_privapp_permissions)"; echo "APK_CHECK=$APK_CHECK"; echo "TRUSTED_CERTS=$(jget_f "$STATE/trust.flat" certs.# 2>/dev/null)"; echo "REQUIRE_TRUSTED_CERT=$REQUIRE_TRUSTED_CERT"; echo "REV_CORE=$(jget revision.manifest)"; echo "REV_APPS=$(jget revision.apps)"; echo "REQUIRE_CERT=$REQUIRE_CERT"; echo "IMPORT_DIR=$IMPORT_DIR"
      echo "IMPORT_FILES=$(ls "$IMPORT_DIR" 2>/dev/null | wc -l | tr -d ' ')"
    } | san ;;

  profiles)
    for pf in "$G_DIR"/profiles/*.json; do
      [ -f "$pf" ] || continue
      id=${pf##*/}; id=${id%.json}
      jflat "$pf" "$STATE/pp.flat" || continue
      title=$(jget_f "$STATE/pp.flat" title); desc=$(jget_f "$STATE/pp.flat" description)
      # resolve the extends chain, base first
      chain=""; cur=$id; d=0
      while [ -n "$cur" ] && [ $d -lt 5 ] && [ -f "$G_DIR/profiles/$cur.json" ]; do
        chain="$cur $chain"; jflat "$G_DIR/profiles/$cur.json" "$STATE/pp.flat"; cur=$(jget_f "$STATE/pp.flat" extends); d=$((d + 1))
      done
      ids=""
      for c in $chain; do
        jflat "$G_DIR/profiles/$c.json" "$STATE/pp.flat"; n=$(jget_f "$STATE/pp.flat" 'packages.#'); i=0
        while [ "$i" -lt "${n:-0}" ]; do ids="$ids,$(jget_f "$STATE/pp.flat" "packages.$i")"; i=$((i + 1)); done
      done
      echo "PROFILE|$id|$title|$desc|${ids#,}"
    done | san ;;

  list)
    manifest_prepare || { echo "ERR|manifest invalid"; exit 3; }
    SDK=$(dev_sdk); ABIS=$(dev_abis); installed_list > "$STATE/installed.list"
    LIST_OK=0; list_usable "$STATE/installed.list" && LIST_OK=1
    [ -f "$STATE/verify.report" ] || : > "$STATE/verify.report"
    cut -f2 "$STATE/pkg.idx" | sort -n | while read -r idx; do
      id=$(jget "packages.$idx.id"); name=$(jget "packages.$idx.name"); pname=$(jget "packages.$idx.package")
      core=$(jget "packages.$idx.core"); kind=$(jget "packages.$idx.kind"); [ -n "$kind" ] || kind=app
      part=$(jget "packages.$idx.partition"); [ -n "$part" ] || part=system
      src=$(jget "packages.$idx.source"); pin=$(jget "packages.$idx.selected")
      sel=$(select_variant "$idx"); lver="-"; lvc=0; why=""
      case "$sel" in
        OK\|*) rest=${sel#OK"|"}; rest=${rest#*"|"}; lvc=${rest%%"|"*}; lver=${rest#*"|"}; [ -n "$lver" ] || lver="-" ;;
        *) why=${sel#NO"|"} ;;
      esac
      row=$(pk_row "$id"); mvc=""; mver=""; mst="none"
      if [ -n "$row" ]; then mvc=$(pk_field "$row" 2); mver=$(pk_field "$row" 3); mst=$(pk_field "$row" 6); fi
      dvc=""
      if [ -n "$pname" ] && [ "$kind" = app ]; then
        if [ $LIST_OK = 1 ]; then
          if list_has "$pname" "$STATE/installed.list"; then dvc=$(inst_vcode "$pname" "$STATE/installed.list"); [ -n "$dvc" ] || dvc=present; fi
        elif pm_path_present "$pname"; then dvc=present
        else dvc="?"; fi      # listing unavailable and no positive evidence: state unknown, not "absent"
      fi
      echo "PKG|$id|$name|${pname:--}|$core|$mst|${mver:--}|${dvc:--}|$lver|$lvc|${why:--}|$src|$part|$kind|${pin:--}"
    done | san ;;

  report)
    manifest_prepare >/dev/null 2>&1
    {
      echo "HyperGSM $(sed -n 's/^version=//p' "$MODDIR/module.prop")"
      echo "build: $(getprop ro.build.fingerprint)"
      echo "sdk=$(dev_sdk) abis=$(dev_abis) region=$(region)"
      echo "manifest revisions: core=$(jget revision.manifest) apps=$(jget revision.apps) require_cert=$REQUIRE_CERT"
      echo "profile=$(cat "$STATE/profile" 2>/dev/null) pending_reboot=$([ -f "$STATE/pending_reboot" ] && echo 1 || echo 0) trial=$([ -f "$STATE/TRIAL" ] && echo 1 || echo 0) quarantine=$(head -n 1 "$STATE/QUARANTINE" 2>/dev/null)"
      echo "-- managed packages: id version versionCode partition/location/dir status"
      while IFS="$TAB" read -r id vc ver loc dir st part; do
        [ -n "$id" ] && echo "$id $ver $vc ${part:-system}/$loc/$dir $st"
      done < "$PKGS"
      echo "-- staged files: sha256 size name"
      for f in "$STORE"/*/*; do
        [ -f "$f" ] || continue
        echo "$(sha_of "$f") $(fsize "$f") ${f#$STORE/}"
      done
      echo "-- config files"
      for f in "$STORE"/*/.extras; do [ -d "$f" ] && ( cd "$f" && find . -type f | sed "s#^\./#${f%/.extras}/#; s#^$STORE/##" ); done
      echo "-- grants"; sh "$G_DIR/grants.sh" list
      echo "-- last verify"; cat "$STATE/verify.report" 2>/dev/null
      echo "-- log"; tail -n 30 "$LOGF" 2>/dev/null
    } | san ;;

  verify) sh "$G_DIR/verify.sh" post 2>&1 | san ;;
  inventory) sh "$G_DIR/inventory.sh" report ;;
  inventory-tsv) sh "$G_DIR/inventory.sh" all | san ;;
  inventory-save) sh "$G_DIR/inventory.sh" save ;;
  inventory-diff) sh "$G_DIR/inventory.sh" diff | san ;;
  log) tail -n 80 "$LOGF" 2>/dev/null | san ;;
  reboot) sync; svc power reboot 2>/dev/null || reboot ;;
  *) echo "usage: gctl.sh start|status|cancel|plan|info|list|profiles|verify|report|inventory|inventory-tsv|inventory-save|inventory-diff|log|reboot"; exit 2 ;;
esac
exit 0
