#!/system/bin/sh
# cts.sh check|test [auto|micts|assist|service]   Circle to Search: readiness check and a manual trigger test.
# HyperGSM does not hook the launcher (no framework patch). The long-press gesture itself is done by the ROM or by an
# LSPosed module such as MiCTS / XGoogle. This script only tells you what is missing and lets you fire a test trigger.
#   check  read-only. Lines: CTS|1   CHECK|id|ok/warn/bad/info/unknown|label|detail   VERDICT|ready/partial/unavailable|text
#   test   starts Circle to Search once. auto = MiCTS if installed, else the assistant intent. "service" is the direct
#          contextual_search service call some launchers use; it is never part of auto. Line: TRIGGER|method|rc|note
# Exit codes: 0 ok, 1 trigger failed, 2 bad argument.
MODDIR=${0%/*}
LOG=$MODDIR/hypergsm.log
. "$MODDIR/common.sh"
GSA=com.google.android.googlequicksearchbox
MICTS=com.parallelc.micts

NB=0; NW=0
row() { # id status label detail
  _d=$(printf '%s' "$4" | tr -d '|\r' | tr '\n' ' ' | cut -c1-170)
  case "$2" in bad) NB=$((NB + 1)) ;; warn) NW=$((NW + 1)) ;; esac
  echo "CHECK|$1|$2|$3|$_d"
}

case "$1" in
  check)
    echo "CTS|1"
    if installed "$GSA"; then row google_app ok "Google app" "installed"
    else row google_app bad "Google app" "not installed: Circle to Search is a Google feature"; fi

    feats=$(pm list features 2>/dev/null)
    if [ -z "$feats" ]; then row feature unknown "Contextual search feature" "could not be read"
    elif printf '%s\n' "$feats" | grep -q 'com.google.android.feature.CONTEXTUAL_SEARCH'; then row feature ok "Contextual search feature" "declared by the ROM"
    else row feature warn "Contextual search feature" "not declared by this ROM. Some ROMs need MiCTS (Device spoof for Google) or a feature overlay."; fi

    svc=$(service check contextual_search 2>/dev/null | head -n 1)
    case "$svc" in
      *"not found"*) row service warn "Contextual search service" "the system service is not running on this ROM" ;;
      *found*) row service ok "Contextual search service" "running" ;;
      *) row service unknown "Contextual search service" "could not be read" ;;
    esac

    asst=$(settings get secure assistant 2>/dev/null | head -n 1)
    case "$asst" in
      ""|null) row assistant unknown "Default assistant" "not set or not readable" ;;
      "$GSA"/*) row assistant ok "Default assistant" "Google" ;;
      *) row assistant warn "Default assistant" "$asst. The no-root trigger needs the Google app selected as the digital assistant." ;;
    esac

    for l in com.miui.home com.mi.android.globallauncher; do
      if installed "$l"; then
        lv=$(dumpsys package "$l" 2>/dev/null | sed -n 's/^ *versionName=//p' | head -n 1)
        row launcher info "Launcher" "$l $lv"; break
      fi
    done
    fsg=$(settings get global force_fsg_nav_bar 2>/dev/null | head -n 1)
    case "$fsg" in
      1) row navmode info "Navigation" "gestures: use Settings, System navigation, Press and hold full screen indicator" ;;
      0) row navmode info "Navigation" "buttons: the long-press handle option is not shown (use Press and hold Home button)" ;;
    esac
    installed "$MICTS" && row micts info "MiCTS" "installed: it handles the long-press gesture through LSPosed"
    installed com.miui.voiceassist && row xiaoai info "XiaoAi" "present: some Google-assistant mods route the handle through it, so do not remove it"
    for xp in io.github.leekin2.xapps io.github.leekin2.xgoogle; do
      if installed "$xp"; then row xapps info "XApps / XGoogle" "detected (LSPosed)"; break; fi
    done

    if [ $NB -gt 0 ]; then echo "VERDICT|unavailable|$NB blocker(s)"
    elif [ $NW -gt 0 ]; then echo "VERDICT|partial|$NW item(s) may stop it"
    else echo "VERDICT|ready|nothing known stands in the way (Google's server-side switch cannot be checked here)"; fi
    exit 0 ;;

  test)
    m=${2:-auto}
    case "$m" in auto|micts|assist|service) ;; *) echo "bad method"; exit "$HG_E_USAGE" ;; esac
    if [ "$m" = auto ]; then if installed "$MICTS"; then m=micts; else m=assist; fi; fi
    case "$m" in
      micts)
        installed "$MICTS" || { echo "TRIGGER|micts|1|MiCTS is not installed"; exit "$HG_E_FAIL"; }
        monkey -p "$MICTS" -c android.intent.category.LAUNCHER 1 >/dev/null 2>&1; rc=$?; note="launched MiCTS, which triggers Circle to Search" ;;
      assist)
        am start -a android.intent.action.ASSIST >/dev/null 2>&1; rc=$?; note="sent the assistant intent; Gemini or the assistant may open instead if Circle to Search is not enabled for this device or account" ;;
      service)
        service call contextual_search 1 i32 2 >/dev/null 2>&1; rc=$?; note="called the contextual_search service directly" ;;
    esac
    log "cts: test trigger via $m rc=$rc"
    echo "TRIGGER|$m|$rc|$note"
    [ "$rc" -eq 0 ] && exit 0 || exit "$HG_E_FAIL" ;;
  *) echo "usage: cts.sh check|test [auto|micts|assist|service]"; exit "$HG_E_USAGE" ;;
esac
