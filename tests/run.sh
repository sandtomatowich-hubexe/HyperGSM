#!/bin/bash
# HyperGSM test suite. Runs on a PC with stub Android commands (tests/stubs). It never touches a device.
# Usage: bash tests/run.sh [pattern]      Exit status 0 only when every test passes.
cd "$(dirname "$0")" || exit 2
. ./lib.sh
FILTER=$1
GMS=com.google.android.gms
want() { [ -z "$FILTER" ] || [[ "$1" == *$FILTER* ]]; }
APPLY() { sh "$M/apply.sh" "$@" >"$W/apply.out" 2>&1; return $?; }

# =====================================================================================================================
echo "== apply.sh / orig.sh: original state is recorded and restored"
if want apply; then
  new_env; installed $GMS 100
  printf 'NOTIF_FIX=0\nGMS_PROFILE=balanced\nKEEP_APPLIED=0\nPRIORITY_APPS=""\n' > "$M/settings.conf"
  test_start "balanced disables analytics, records default"
  APPLY; eq "exit code" $? 0
  contains "component disabled" "$(calls)" "disable com.google.android.gms/com.google.android.gms.analytics.AnalyticsService"
  contains "original recorded as default" "$(cat "$D/orig.tsv")" "default"
  : > "$S/calls"
  test_start "switching to off restores the recorded state"
  sed -i 's/^GMS_PROFILE=.*/GMS_PROFILE=off/' "$M/settings.conf"; APPLY
  contains "default-state used (not enable)" "$(calls)" "default-state com.google.android.gms/com.google.android.gms.analytics.AnalyticsService"
  lacks "never 'enable everything'" "$(calls)" "enable com.google"
  eq "nothing left recorded" "$(grep -c . "$D/orig.tsv")" 0
  end_env

  new_env; installed $GMS 100
  echo "com.google.android.gms/com.google.android.gms.analytics.AnalyticsService" > "$S/disabled"
  printf 'NOTIF_FIX=0\nGMS_PROFILE=balanced\nPRIORITY_APPS=""\n' > "$M/settings.conf"
  test_start "a component the user had already disabled stays disabled"
  APPLY; contains "recorded as disabled" "$(cat "$D/orig.tsv")" "AnalyticsService$(printf '\t')disabled"
  sed -i 's/^GMS_PROFILE=.*/GMS_PROFILE=off/' "$M/settings.conf"; : > "$S/calls"; APPLY
  contains "restored to disabled" "$(calls)" "disable com.google.android.gms/com.google.android.gms.analytics.AnalyticsService"
  lacks "not enabled" "$(calls)" "enable com.google"
  end_env

  new_env; installed $GMS 100; : > "$S/dumpsys_x"; touch "$S/dumpsys_broken"
  printf 'NOTIF_FIX=0\nGMS_PROFILE=balanced\nPRIORITY_APPS=""\n' > "$M/settings.conf"
  test_start "unreadable state: component left untouched, warning exit code"
  APPLY; eq "exit code 8 (applied with warnings)" $? 8
  lacks "no pm disable issued" "$(calls)" "disable com.google"
  eq "nothing recorded" "$(grep -c . "$D/orig.tsv")" 0
  end_env

  new_env; installed org.telegram.messenger 1; echo com.other.app > "$S/whitelist"
  printf 'NOTIF_FIX=1\nGMS_PROFILE=balanced\nPRIORITY_APPS="org.telegram.messenger"\n' > "$M/settings.conf"
  test_start "priority app: whitelist and app-ops recorded and restored"
  APPLY
  contains "whitelist added" "$(calls)" "whitelist add org.telegram.messenger"
  contains "appop set" "$(calls)" "appops org.telegram.messenger RUN_ANY_IN_BACKGROUND allow"
  contains "standby bucket set" "$(calls)" "am set-standby-bucket org.telegram.messenger active"
  sed -i 's/^PRIORITY_APPS=.*/PRIORITY_APPS=""/' "$M/settings.conf"; : > "$S/calls"; APPLY
  contains "whitelist restored to absent" "$(calls)" "whitelist remove org.telegram.messenger"
  contains "appop restored to default" "$(calls)" "appops org.telegram.messenger RUN_ANY_IN_BACKGROUND default"
  end_env

  new_env; installed org.telegram.messenger 1; printf 'com.other.app\norg.telegram.messenger\n' > "$S/whitelist"; echo "org.telegram.messenger RUN_ANY_IN_BACKGROUND ignore" > "$S/appops"
  printf 'NOTIF_FIX=1\nGMS_PROFILE=balanced\nPRIORITY_APPS="org.telegram.messenger"\n' > "$M/settings.conf"
  test_start "user's own whitelist entry and app-op survive"
  APPLY; sed -i 's/^PRIORITY_APPS=.*/PRIORITY_APPS=""/' "$M/settings.conf"; : > "$S/calls"; APPLY
  contains "whitelist stays present" "$(calls)" "whitelist add org.telegram.messenger"
  lacks "not removed" "$(calls)" "whitelist remove org.telegram.messenger"
  contains "appop back to ignore" "$(calls)" "appops org.telegram.messenger RUN_ANY_IN_BACKGROUND ignore"
  end_env

  new_env; installed $GMS 100
  printf 'NOTIF_FIX=0\nGMS_PROFILE=aggressive\nPRIORITY_APPS=""\n' > "$M/settings.conf"; echo $GMS > "$S/whitelist"
  test_start "aggressive removes GMS from Doze whitelist; off puts it back"
  APPLY; contains "removed" "$(calls)" "whitelist remove $GMS"
  sed -i 's/^GMS_PROFILE=.*/GMS_PROFILE=off/' "$M/settings.conf"; : > "$S/calls"; APPLY
  contains "restored" "$(calls)" "whitelist add $GMS"
  end_env

  new_env; installed $GMS 100; installed org.telegram.messenger 1
  printf 'NOTIF_FIX=1\nGMS_PROFILE=balanced\nPRIORITY_APPS="org.telegram.messenger"\n' > "$M/settings.conf"
  test_start "dry run changes and records nothing"
  APPLY --dry-run; eq "exit code" $? 0
  contains "reports" "$(cat "$W/apply.out")" "DRYRUN disable component"
  eq "no changing call" "$(grep -vc '^$' "$S/calls")" 0
  check "no orig.tsv" test ! -s "$D/orig.tsv"
  check "no log written" test ! -f "$M/hypergsm.log"
  end_env

  new_env; installed $GMS 100
  printf 'NOTIF_FIX=0\nGMS_PROFILE=balanced\nPRIORITY_APPS=""\nLOG_LEVEL=error\n' > "$M/settings.conf"
  test_start "log level error keeps the log quiet"
  APPLY; check "no INFO lines" bash -c "! grep -q ' INFO \| OK ' '$M/hypergsm.log' 2>/dev/null"
  sed -i 's/^LOG_LEVEL=.*/LOG_LEVEL=info/' "$M/settings.conf"; APPLY
  check "INFO lines at level info" grep -q ' OK ' "$M/hypergsm.log"
  end_env
fi

# =====================================================================================================================
echo "== uninstall.sh"
if want uninstall; then
  new_env; installed $GMS 100; installed org.telegram.messenger 1; echo com.other.app > "$S/whitelist"
  echo "com.google.android.gms/com.google.android.gms.measurement.AppMeasurementService" > "$S/disabled"
  printf 'NOTIF_FIX=1\nGMS_PROFILE=balanced\nPRIORITY_APPS="org.telegram.messenger"\n' > "$M/settings.conf"
  APPLY; : > "$S/calls"
  test_start "uninstall restores the recorded state and removes data"
  sh "$M/uninstall.sh"; eq "exit" $? 0
  contains "user-disabled component stays disabled" "$(calls)" "disable com.google.android.gms/com.google.android.gms.measurement.AppMeasurementService"
  lacks "no blanket enable" "$(calls)" "enable com.google"
  contains "whitelist restored" "$(calls)" "whitelist remove org.telegram.messenger"
  check "data directory removed" test ! -d "$D"
  check "no failure report" test ! -f "$HG_UNINSTALL_REPORT"
  end_env
fi

# =====================================================================================================================
echo "== plan.sh: classification"
if want plan; then
  new_env; make_fixture
  test_start "not installed + valid build -> install"
  P=$(plan_of t); eq "t-app" "$(act_of "$P" t-app)" install
  eq "config needed" "$(act_of "$P" t-cfg)" install
  end_env

  new_env; make_fixture; installed com.test.app 3
  test_start "installed, unmanaged, build available -> external (not install)"
  P=$(plan_of t); eq "t-app" "$(act_of "$P" t-app)" external
  eq "config not needed when every app is external" "$(act_of "$P" t-cfg)" unneeded
  end_env

  new_env; make_fixture; installed com.test.ext 7
  test_start "installed, unmanaged, NO build in the manifest -> external (not blocked)"
  P=$(plan_of t-ext); eq "t-ext" "$(act_of "$P" t-ext)" external
  end_env

  new_env; make_fixture
  test_start "absent and no build -> blocked"
  P=$(plan_of t-ext); eq "t-ext" "$(act_of "$P" t-ext)" blocked
  end_env

  new_env; make_fixture; touch "$S/pm_broken" "$S/pm_path_broken"
  test_start "package listing fails and pm path finds nothing -> state unknown, never install"
  P=$(plan_of t); eq "t-app is blocked" "$(act_of "$P" t-app)" blocked
  contains "reason says unknown" "$P" "unknown"
  end_env

  new_env; make_fixture; installed com.test.app 3; touch "$S/pm_broken"
  test_start "listing fails but pm path finds it -> external"
  P=$(plan_of t); eq "t-app" "$(act_of "$P" t-app)" external
  end_env

  new_env; make_fixture; installed com.test.app 3; touch "$S/cmd_empty"
  test_start "cmd package list exits 0 with no output: pm list takes over"
  P=$(plan_of t); eq "t-app" "$(act_of "$P" t-app)" external
  end_env

  new_env; make_fixture; installed com.test.app 3; touch "$S/pm_nover"
  test_start "listing without --show-versioncode still gives a usable state"
  P=$(plan_of t); eq "t-app is external, not unknown" "$(act_of "$P" t-app)" external
  end_env

  new_env; make_fixture; installed com.test.app 3; touch "$S/pm_empty"
  test_start "every listing empty but pm path works -> external"
  P=$(plan_of t); eq "t-app" "$(act_of "$P" t-app)" external
  end_env

  new_env; make_fixture; installed com.test.app 3; installed com.test.ext 7
  test_start "gctl list: fields are intact (no shifted columns); a package on the device has no block reason"
  L=$(sh "$M/google/gctl.sh" list | grep '^PKG|t-app|'); E=$(sh "$M/google/gctl.sh" list | grep '^PKG|t-ext|')
  eq "t-app: 15 fields" "$(printf '%s' "$L" | awk -F'|' '{print NF}')" 15
  eq "t-app: no reason" "$(printf '%s' "$L" | cut -d'|' -f11)" "-"
  eq "t-app: deployable build" "$(printf '%s' "$L" | cut -d'|' -f9)" "1.0"
  eq "t-app: build code" "$(printf '%s' "$L" | cut -d'|' -f10)" "5"
  eq "t-app: device state is the version" "$(printf '%s' "$L" | cut -d'|' -f8)" "3"
  eq "t-ext: 15 fields" "$(printf '%s' "$E" | awk -F'|' '{print NF}')" 15
  eq "t-ext: reason text intact" "$(printf '%s' "$E" | cut -d'|' -f11)" "no builds in the manifest"
  eq "t-ext: device state" "$(printf '%s' "$E" | cut -d'|' -f8)" "7"
  end_env

  new_env; make_fixture
  test_start "gctl info reports which package listing works"
  contains "method 1" "$(sh "$M/google/gctl.sh" info)" "PKG_LIST=1"
  touch "$S/cmd_empty"; contains "falls back" "$(sh "$M/google/gctl.sh" info)" "PKG_LIST=2"
  end_env

  new_env; make_fixture; touch "$S/apks"
  printf 'ro.build.version.sdk=33\nro.product.cpu.abilist=arm64-v8a\n' > "$S/props"
  test_start "SDK below the build's minimum -> blocked"
  P=$(plan_of t); eq "t-app" "$(act_of "$P" t-app)" blocked
  end_env

  new_env; make_fixture
  printf 'ro.build.version.sdk=36\nro.product.cpu.abilist=x86_64\n' > "$S/props"
  test_start "ABI mismatch -> blocked"
  P=$(plan_of t); eq "t-app" "$(act_of "$P" t-app)" blocked
  end_env
fi

# =====================================================================================================================
echo "== deploy.sh: transactions, crashes, rollback, idempotency"
deploy_job() { # plan + commit in the way job.sh does
  sh "$M/google/plan.sh" t >/dev/null 2>&1 && sh "$M/google/deploy.sh" commit >"$W/deploy.out" 2>&1
}
state_ok() { # the environment is entirely old (nothing deployed) or entirely new (t-app + config deployed, payload complete)
  local rows; rows=$(grep -c . "$D/state/packages.tsv" 2>/dev/null)
  if [ "${rows:-0}" -eq 0 ]; then
    [ ! -d "$D/store/t-app" ] && [ ! -d "$M/system/product/priv-app/TestApp" ] && [ ! -f "$M/system/product/etc/permissions/privapp-permissions-t.xml" ] && [ ! -e "$D/state/journal" ] && echo OLD && return
    echo "MIXED(old): store/payload left behind"; return
  fi
  [ -f "$D/store/t-app/TestApp.apk" ] && [ -f "$M/system/product/priv-app/TestApp/TestApp.apk" ] && [ -f "$M/system/product/etc/permissions/privapp-permissions-t.xml" ] \
    && [ ! -e "$D/state/journal" ] && [ ! -e "$D/state/materialize.pending" ] && echo NEW && return
  echo "MIXED(new)"
}
if want deploy; then
  new_env; make_fixture
  test_start "clean commit builds the payload"
  deploy_job; eq "exit" $? 0
  eq "state" "$(state_ok)" NEW
  check "TRIAL armed for the boot-loop guard" test -f "$D/state/TRIAL"
  test_start "idempotent: second commit changes nothing"
  H1=$(cd "$M/system" && find . -type f | sort | xargs sha256sum | sha256sum)
  deploy_job; contains "reports no change" "$(cat "$W/deploy.out")" "changed=0"
  H2=$(cd "$M/system" && find . -type f | sort | xargs sha256sum | sha256sum)
  eq "payload identical" "$H1" "$H2"
  end_env

  for cp in prepared journaled swap1 swap2 swapped committed materialize_mid materialized; do
    new_env; make_fixture
    test_start "crash at '$cp' then recover"
    ( HG_CRASH_AT=$cp deploy_job; true ) >/dev/null 2>&1
    sh "$M/google/deploy.sh" recover >/dev/null 2>&1
    sh "$M/google/materialize.sh" --pending >/dev/null 2>&1
    S1=$(state_ok); case "$S1" in OLD|NEW) pass "environment is $S1" ;; *) fail "environment is $S1" ;; esac
    # recovery must be idempotent and a retry must always end in the new state
    sh "$M/google/deploy.sh" recover >/dev/null 2>&1
    deploy_job; eq "retry converges" "$(state_ok)" NEW
    end_env
  done

  for fp in prepare_copy swap_mv materialize_mid; do
    new_env; make_fixture
    test_start "injected failure '$fp' rolls back to the old state"
    ( HG_FAIL_AT=$fp deploy_job ); R=$?
    check "reports failure" test $R -ne 0
    sh "$M/google/deploy.sh" recover >/dev/null 2>&1; sh "$M/google/materialize.sh" --pending >/dev/null 2>&1
    eq "environment" "$(state_ok)" OLD
    deploy_job; eq "retry without the fault succeeds" "$(state_ok)" NEW
    end_env
  done

  new_env; make_fixture
  test_start "transient failure: first try fails, second succeeds"
  ( HG_FAIL_AT=swap_mv HG_FAIL_ONCE=1 deploy_job ); deploy_job
  eq "converges" "$(state_ok)" NEW
  end_env

  new_env; make_fixture; deploy_job
  test_start "removing a package is journaled and leaves no payload"
  sh "$M/google/remove.sh" --all >/dev/null 2>&1; sh "$M/google/materialize.sh" --pending >/dev/null 2>&1
  eq "environment" "$(state_ok)" OLD
  end_env

  new_env; make_fixture; deploy_job
  test_start "kill during removal recovers to a consistent state"
  ( HG_CRASH_AT=remove_mid sh "$M/google/remove.sh" --all; true ) >/dev/null 2>&1
  sh "$M/google/deploy.sh" recover >/dev/null 2>&1; sh "$M/google/materialize.sh" --pending >/dev/null 2>&1
  S1=$(state_ok); case "$S1" in OLD|NEW) pass "environment is $S1" ;; *) fail "environment is $S1" ;; esac
  end_env

  new_env; make_fixture
  test_start "a cached file that no longer matches its SHA-256 aborts before anything live changes"
  echo tampered >> "$D/cache/t-app/5/TestApp.apk"
  deploy_job; check "refused" test $? -ne 0
  eq "environment" "$(state_ok)" OLD
  end_env

  new_env; make_fixture
  test_start "failed payload build leaves no untracked partial files (bug 1)"
  ( HG_FAIL_AT=materialize_mid deploy_job ) >/dev/null 2>&1
  sh "$M/google/deploy.sh" recover >/dev/null 2>&1; sh "$M/google/materialize.sh" --pending >/dev/null 2>&1
  eq "no leftovers" "$(find "$M/system" -type f 2>/dev/null | wc -l | tr -d ' ')" 0
  end_env
fi

# =====================================================================================================================
echo "== guard.sh: boot-loop protection"
if want guard; then
  new_env; make_fixture; deploy_job
  test_start "first trial boot is counted, second quarantines the payload"
  sh "$M/google/guard.sh" pre; eq "count after 1st" "$(cat "$D/boot.count")" 1
  check "not quarantined yet" test ! -f "$D/state/QUARANTINE"
  sh "$M/google/guard.sh" pre
  check "quarantined after the 2nd boot" test -f "$D/state/QUARANTINE"
  sh "$M/google/materialize.sh" --boot
  eq "payload taken out" "$(find "$M/system" -type f 2>/dev/null | wc -l | tr -d ' ')" 0
  end_env

  new_env; make_fixture; deploy_job
  test_start "a boot that completes ends the trial"
  sh "$M/google/guard.sh" pre; sh "$M/google/guard.sh" ok
  check "trial ended" test ! -f "$D/state/TRIAL"
  eq "counter reset" "$(cat "$D/boot.count")" 0
  end_env

  new_env; make_fixture; deploy_job
  test_start "a boot whose payload build failed is not counted (bug 2)"
  touch "$D/state/materialize.pending"
  sh "$M/google/guard.sh" pre; sh "$M/google/guard.sh" pre; sh "$M/google/guard.sh" pre
  check "no quarantine from boots that mounted nothing" test ! -f "$D/state/QUARANTINE"
  end_env

  new_env; make_fixture; deploy_job
  test_start "post-fs-data.sh runs the whole boot sequence"
  sh "$M/post-fs-data.sh"; eq "exit" $? 0
  eq "environment" "$(state_ok)" NEW
  end_env
fi

# =====================================================================================================================
echo "== gctl.sh / job.sh"
if want gctl; then
  new_env; make_fixture
  test_start "status: a job whose process died is reported as interrupted"
  mkdir -p "$D/state/lock"; echo 999999 > "$D/state/lock/pid"
  printf 'STATUS=running\nACTION=deploy\n' > "$D/state/job"
  OUT=$(sh "$M/google/gctl.sh" status); contains "failed" "$OUT" "STATUS=failed"; contains "RUNNING=0" "$OUT" "RUNNING=0"
  end_env

  new_env; make_fixture
  test_start "a live job makes start and plan return busy with exit code 6"
  mkdir -p "$D/state/lock"; sleep 30 & SP=$!; echo $SP > "$D/state/lock/pid"
  OUT=$(sh "$M/google/gctl.sh" start verify ''); R=$?; eq "start exit" $R 6; contains "busy" "$OUT" busy
  OUT=$(sh "$M/google/gctl.sh" plan t); R=$?; eq "plan exit" $R 6
  kill $SP 2>/dev/null
  end_env

  new_env; make_fixture
  test_start "plan is a dry run: reports actions, stages nothing"
  OUT=$(sh "$M/google/gctl.sh" plan t); contains "t-app install" "$OUT" "PLAN|t-app|install"
  eq "environment" "$(state_ok)" OLD
  end_env

  new_env; make_fixture
  test_start "bad arguments are refused with exit code 2"
  sh "$M/google/gctl.sh" start 'rm -rf' '' >/dev/null 2>&1; eq "bad action" $? 2
  sh "$M/google/gctl.sh" start deploy 'a;b' >/dev/null 2>&1; eq "bad argument" $? 2
  sh "$M/google/gctl.sh" plan '../x' >/dev/null 2>&1; eq "bad profile" $? 2
  end_env

  new_env; make_fixture
  test_start "full job: deploy runs end to end in the background"
  sh "$M/google/gctl.sh" start deploy t >/dev/null
  for i in 1 2 3 4 5 6 7 8 9 10 11 12 13 14 15; do sleep 1; sh "$M/google/gctl.sh" status | grep -q 'RUNNING=0' && break; done
  OUT=$(sh "$M/google/gctl.sh" status); contains "done" "$OUT" "STATUS=done"; contains "reboot pending" "$OUT" "PENDING_REBOOT=1"
  eq "environment" "$(state_ok)" NEW
  end_env
fi

# =====================================================================================================================
echo "== diag.sh: redaction"
if want diag; then
  new_env
  test_start "personal identifiers are removed, ports and times stay"
  # shellcheck disable=SC1090
  eval "$(sed -n '/^redact(){/,/^}/p' "$M/diag.sh")"
  IN='tcp 192.168.1.23:51234 142.250.74.188:5228 ESTAB
dev aa:bb:cc:dd:ee:ff user me@example.com v6 2001:0db8:0000:0000:0000:0000:0000:0001 and 2001:db8::1
12-14 10:23:45.123 GCM androidid 0123456789abcdef imei 123456789012345 version 1.2.3.4'
  OUT=$(printf '%s\n' "$IN" | redact)
  lacks "ipv4" "$OUT" "192.168.1.23"; lacks "public ipv4" "$OUT" "142.250.74.188"
  contains "port kept" "$OUT" ":5228"; lacks "mac" "$OUT" "aa:bb:cc"; lacks "email" "$OUT" "me@example.com"
  lacks "ipv6 full" "$OUT" "2001:0db8"; lacks "ipv6 short" "$OUT" "2001:db8::1"
  contains "time kept" "$OUT" "10:23:45.123"; lacks "android id" "$OUT" "0123456789abcdef"; lacks "imei" "$OUT" "123456789012345"
  end_env
fi

# =====================================================================================================================
echo "== migrate_conf.sh: configuration migration"
if want migrate; then
  mig() { sh "$SRC/migrate_conf.sh" "$1" "$2" "$3"; }
  new_env
  test_start "v5 -> v6 keeps every value, adds LOG_LEVEL, bumps CONF_VERSION"
  cp "$SRC/settings.conf" "$W/new.conf"
  cat > "$W/old.conf" <<'CONF'
NOTIF_FIX=0
PRIORITY_APPS="org.a.b com.c.d"
GMS_PROFILE=aggressive
KEEP_APPLIED=0
MANIFEST_URL="https://example.org/m.json"
APK_CHECK=1
CONF_VERSION=5
CONF
  mig "$W/old.conf" "$W/new.conf" global
  C=$(cat "$W/new.conf")
  contains "profile kept" "$C" "GMS_PROFILE=aggressive"; contains "apps kept" "$C" 'PRIORITY_APPS="org.a.b com.c.d"'
  contains "url kept" "$C" 'MANIFEST_URL="https://example.org/m.json"'; contains "notif kept" "$C" "NOTIF_FIX=0"
  contains "new key present" "$C" "LOG_LEVEL=info"; contains "version bumped" "$C" "CONF_VERSION=6"
  eq "single CONF_VERSION" "$(grep -c '^CONF_VERSION=' "$W/new.conf")" 1
  test_start "v1 settings reset the profile to the region default"
  cp "$SRC/settings.conf" "$W/new.conf"; printf 'GMS_PROFILE=aggressive\nCONF_VERSION=1\nMODE=cn\n' > "$W/old.conf"
  mig "$W/old.conf" "$W/new.conf" global; C=$(cat "$W/new.conf")
  contains "balanced on global" "$C" "GMS_PROFILE=balanced"; lacks "MODE dropped" "$C" "MODE="
  test_start "CONF_VERSION=10 is not mistaken for 1"
  cp "$SRC/settings.conf" "$W/new.conf"; printf 'GMS_PROFILE=aggressive\nCONF_VERSION=10\n' > "$W/old.conf"
  mig "$W/old.conf" "$W/new.conf" global; contains "profile untouched" "$(cat "$W/new.conf")" "GMS_PROFILE=aggressive"
  test_start "fresh install: off on CN, balanced on Global"
  cp "$SRC/settings.conf" "$W/new.conf"; mig /nonexistent "$W/new.conf" cn; contains "cn" "$(cat "$W/new.conf")" "GMS_PROFILE=off"
  cp "$SRC/settings.conf" "$W/new.conf"; mig /nonexistent "$W/new.conf" global; contains "global" "$(cat "$W/new.conf")" "GMS_PROFILE=balanced"
  test_start "unknown keys from a newer or hand-edited file survive"
  cp "$SRC/settings.conf" "$W/new.conf"; printf 'MY_KEY=1\nCONF_VERSION=5\n' > "$W/old.conf"
  mig "$W/old.conf" "$W/new.conf" cn; contains "kept" "$(cat "$W/new.conf")" "MY_KEY=1"
  test_start "the migrated file can be sourced by the scripts"
  cp "$SRC/settings.conf" "$W/new.conf"; mig /nonexistent "$W/new.conf" cn
  OUT=$(sh -c ". '$W/new.conf'; echo \"\$GMS_PROFILE|\$LOG_LEVEL|\$CONF_VERSION\""); eq "values" "$OUT" "off|info|6"
  end_env
fi

# =====================================================================================================================
echo "== health.sh: read-only health model"
healthy_env() {
  new_env; installed $GMS 100; installed com.google.android.gsf 1; installed com.android.vending 1
  printf 'com.other.app\n%s\n' "$GMS" > "$S/whitelist"
  echo "ESTAB 0 0 10.0.0.2:44444 142.250.1.1:5228" > "$S/conns"
  echo "MILLET_NO_RESTRICT_APP=$GMS,com.x" > "$S/settings"
  echo "$GMS AUTO_START allow" > "$S/appops"; echo "$GMS 10" > "$S/buckets"
  printf 'GMS_PROFILE=balanced\nPRIORITY_APPS=""\n' > "$M/settings.conf"
}
HEALTH() { sh "$M/health.sh" 2>&1; }
if want health; then
  healthy_env
  test_start "everything fine -> healthy, one row per check"
  O=$(HEALTH); contains "verdict" "$O" "VERDICT|healthy"; contains "fcm ok" "$O" "CHECK|fcm|ok"
  contains "millet ok" "$O" "CHECK|millet|ok"; contains "bucket ok" "$O" "CHECK|bucket_gms|ok"
  eq "every CHECK line has 5 fields" "$(printf '%s\n' "$O" | grep '^CHECK|' | awk -F'|' 'NF!=5' | wc -l | tr -d ' ')" 0
  test_start "read-only: no change is made while checking"
  eq "no changing call" "$(grep -vc '^$' "$S/calls")" 0
  end_env

  healthy_env
  test_start "status.sh counts an ss line that ends at the port (regression)"
  contains "FCM_CONN=1" "$(sh "$M/status.sh")" "FCM_CONN=1"
  end_env

  healthy_env
  test_start "payload check: not visible -> warning, visible -> ok, nothing deployed -> no row"
  lacks "no payload, no row" "$(HEALTH)" "CHECK|payload|"
  mkdir -p "$M/system/product/priv-app/X"; echo x > "$M/system/product/priv-app/X/X.apk"; mkdir -p "$W/live"
  O=$(HG_LIVE_ROOT=$W/live HEALTH); contains "warn" "$O" "CHECK|payload|warn"; contains "mount module hint" "$O" "mount module"
  mkdir -p "$W/live/system/product/priv-app/X"; echo x > "$W/live/system/product/priv-app/X/X.apk"
  O=$(HG_LIVE_ROOT=$W/live HEALTH); contains "ok" "$O" "CHECK|payload|ok"
  end_env

  healthy_env; installed io.github.leekin2.xapps 1
  test_start "XApps detected -> info row, never a failure"
  O=$(HEALTH); contains "info" "$O" "CHECK|xapps|info"; contains "still healthy" "$O" "VERDICT|healthy"
  end_env

  healthy_env; echo "MILLET_NO_RESTRICT_APP=com.x" > "$S/settings"
  test_start "Xiaomi list lacks Play Services but push works -> info only (observed on a real device)"
  O=$(HEALTH); contains "millet info" "$O" "CHECK|millet|info"; contains "healthy" "$O" "VERDICT|healthy"
  end_env

  healthy_env; echo "MILLET_NO_RESTRICT_APP=com.x" > "$S/settings"; : > "$S/conns"
  test_start "Xiaomi list lacks Play Services and push is down -> degraded with a named cause"
  O=$(HEALTH); contains "verdict" "$O" "VERDICT|degraded"; contains "millet warn" "$O" "CHECK|millet|warn"
  eq "setting not written" "$(cat "$S/settings")" "MILLET_NO_RESTRICT_APP=com.x"
  end_env

  healthy_env; : > "$S/installed"; echo "android 36" > "$S/installed"
  test_start "Play Services not installed -> broken, push state unknown (not bad)"
  O=$(HEALTH); contains "verdict" "$O" "VERDICT|broken"; contains "gms bad" "$O" "CHECK|gms|bad"; contains "fcm unknown" "$O" "CHECK|fcm|unknown"
  end_env

  healthy_env; touch "$S/no_conn_tool"
  test_start "no tool to list connections -> unknown, not a false alarm"
  O=$(HEALTH); contains "fcm unknown" "$O" "CHECK|fcm|unknown"; contains "still healthy" "$O" "VERDICT|healthy"
  end_env

  healthy_env; echo "$GMS 45" > "$S/buckets"; echo "$GMS RUN_ANY_IN_BACKGROUND ignore" >> "$S/appops"
  test_start "restricted bucket and blocked background app-op -> broken"
  O=$(HEALTH); contains "bucket bad" "$O" "CHECK|bucket_gms|bad"; contains "appop bad" "$O" "CHECK|bg_gms|bad"; contains "verdict" "$O" "VERDICT|broken"
  end_env

  healthy_env; printf 'com.other.app\n' > "$S/whitelist"
  test_start "Doze whitelist missing: warning, but intended under the Aggressive profile"
  O=$(HEALTH); contains "warn" "$O" "CHECK|idle_gms|warn"
  printf 'GMS_PROFILE=aggressive\nPRIORITY_APPS=""\n' > "$M/settings.conf"
  O=$(HEALTH); contains "info" "$O" "CHECK|idle_gms|info"; lacks "no warning" "$O" "CHECK|idle_gms|warn"
  end_env

  healthy_env; installed org.telegram.messenger 1
  printf 'GMS_PROFILE=balanced\nPRIORITY_APPS="org.telegram.messenger"\n' > "$M/settings.conf"
  test_start "priority app is reported on its own with the specific issue"
  O=$(HEALTH); contains "app row" "$O" "CHECK|app:org.telegram.messenger|warn"; contains "issue named" "$O" "not-in-doze-whitelist"
  end_env
fi

# =====================================================================================================================
echo "== repair.sh: repair only what the health check flags"
REPAIR() { sh "$M/repair.sh" "$@" 2>&1; }
APPLYQ() { sh "$M/apply.sh" >/dev/null 2>&1; }
if want repair; then
  healthy_env
  test_start "healthy device: nothing to repair"
  O=$(REPAIR apply); contains "nothing" "$O" "NOTHING|"; check "no repairs file" test ! -f "$D/repairs.tsv"
  end_env

  healthy_env; printf 'com.other.app\n' > "$S/whitelist"
  test_start "plan names the repair and changes nothing"
  O=$(REPAIR plan); contains "whitelist repair" "$O" "REPAIR|whitelist|$GMS|add"
  eq "no changing call" "$(grep -vc '^$' "$S/calls")" 0
  check "no repairs file" test ! -f "$D/repairs.tsv"
  test_start "apply stores it, records the original, and survives the next apply run"
  REPAIR apply >/dev/null; contains "stored" "$(cat "$D/repairs.tsv")" "whitelist"
  contains "added" "$(calls)" "whitelist add $GMS"
  contains "original recorded as absent" "$(cat "$D/orig.tsv")" "absent"
  : > "$S/calls"; APPLYQ
  lacks "keep-applied run does not undo the repair" "$(calls)" "whitelist remove $GMS"
  test_start "undo puts the recorded original back"
  REPAIR undo >/dev/null; check "repairs gone" test ! -f "$D/repairs.tsv"
  contains "restored to absent" "$(calls)" "whitelist remove $GMS"
  end_env

  healthy_env; echo "$GMS RUN_ANY_IN_BACKGROUND ignore" >> "$S/appops"
  test_start "blocked background app-op: repaired to allow, undone back to ignore"
  contains "planned" "$(REPAIR plan)" "REPAIR|appop|$GMS:RUN_ANY_IN_BACKGROUND|allow"
  REPAIR apply >/dev/null; contains "set" "$(cat "$S/appops")" "$GMS RUN_ANY_IN_BACKGROUND allow"
  REPAIR undo >/dev/null; contains "back to ignore" "$(cat "$S/appops")" "$GMS RUN_ANY_IN_BACKGROUND ignore"
  end_env

  healthy_env; echo "$GMS 45" > "$S/buckets"
  test_start "limited standby bucket: set to active"
  REPAIR apply >/dev/null; contains "bucket set" "$(calls)" "am set-standby-bucket $GMS active"
  end_env

  healthy_env; installed org.telegram.messenger 1
  printf 'GMS_PROFILE=balanced\nPRIORITY_APPS="org.telegram.messenger"\n' > "$M/settings.conf"
  test_start "priority app issue is repaired on that app only"
  O=$(REPAIR plan); contains "app whitelist" "$O" "REPAIR|whitelist|org.telegram.messenger|add"; lacks "not Play Services" "$O" "REPAIR|whitelist|$GMS"
  end_env

  healthy_env; echo "MILLET_NO_RESTRICT_APP=com.x" > "$S/settings"
  test_start "vendor list: never touched while push works"
  O=$(REPAIR plan --vendor); contains "nothing planned" "$O" "PLAN|0"; REPAIR apply --vendor >/dev/null
  eq "setting unchanged" "$(cat "$S/settings")" "MILLET_NO_RESTRICT_APP=com.x"
  end_env

  healthy_env; echo "MILLET_NO_RESTRICT_APP=com.x" > "$S/settings"; : > "$S/conns"
  test_start "vendor list: needs --vendor even when push is down"
  O=$(REPAIR plan); contains "skipped" "$O" "SKIP|millet|vendor setting"; REPAIR apply >/dev/null
  eq "setting unchanged" "$(cat "$S/settings")" "MILLET_NO_RESTRICT_APP=com.x"
  test_start "vendor list: with --vendor it is edited, recorded and restored"
  REPAIR apply --vendor >/dev/null
  eq "value extended" "$(cat "$S/settings")" "MILLET_NO_RESTRICT_APP=com.x,$GMS"
  contains "original recorded" "$(cat "$D/orig.tsv")" "setting"
  REPAIR undo >/dev/null; eq "original restored" "$(cat "$S/settings")" "MILLET_NO_RESTRICT_APP=com.x"
  end_env

  healthy_env; echo "MILLET_NO_RESTRICT_APP={\"a\":1}" > "$S/settings"; : > "$S/conns"
  test_start "vendor list with a format we do not understand is left alone"
  O=$(REPAIR plan --vendor); contains "skipped" "$O" "SKIP|millet|stored value has a format"
  end_env

  healthy_env
  test_start "a hand-edited repairs file cannot make apply.sh write anything outside the allowed set"
  printf 'appop\t%s:RUN_ANY_IN_BACKGROUND\tdeny\nsetting\tsystem:OTHER_KEY\tx\nwhitelist\ta;b\tadd\nsetting\tglobal:MILLET_NO_RESTRICT_APP\tx\nsetting\tsystem:MILLET_NO_RESTRICT_APP\ta b\n' "$GMS" > "$D/repairs.tsv"
  APPLYQ; eq "no changing call" "$(grep -vc '^$' "$S/calls" | tr -d ' ')" "$(grep -c 'disable com.google.android.gms' "$S/calls")"
  lacks "no settings write" "$(calls)" "settings put"; lacks "no deny" "$(calls)" "appops $GMS RUN_ANY_IN_BACKGROUND deny"
  end_env

  healthy_env
  test_start "usage errors"
  REPAIR bogus >/dev/null; eq "exit 2" $? 2
  end_env
fi

# =====================================================================================================================
echo "== cts.sh: Circle to Search readiness and manual trigger"
cts_env() {
  new_env; installed com.google.android.googlequicksearchbox 1; installed com.miui.home 1
  echo "com.google.android.feature.CONTEXTUAL_SEARCH" > "$S/features"
  printf 'assistant=com.google.android.googlequicksearchbox/com.google.android.voiceinteraction.GsaVoiceInteractionService\nforce_fsg_nav_bar=1\n' > "$S/settings"
}
CTS() { sh "$M/cts.sh" "$@" 2>&1; }
if want cts; then
  cts_env
  test_start "everything in place -> ready, read-only, well-formed rows"
  O=$(CTS check); contains "ready" "$O" "VERDICT|ready"; contains "google ok" "$O" "CHECK|google_app|ok"; contains "feature ok" "$O" "CHECK|feature|ok"
  contains "service ok" "$O" "CHECK|service|ok"; contains "assistant ok" "$O" "CHECK|assistant|ok"; contains "gestures noted" "$O" "CHECK|navmode|info"
  eq "5 fields per row" "$(printf '%s\n' "$O" | grep '^CHECK|' | awk -F'|' 'NF!=5' | wc -l | tr -d ' ')" 0
  eq "no changing call" "$(grep -vc '^$' "$S/calls")" 0
  end_env

  cts_env; : > "$S/installed"; echo "android 36" > "$S/installed"
  test_start "Google app missing -> unavailable"
  O=$(CTS check); contains "bad" "$O" "CHECK|google_app|bad"; contains "unavailable" "$O" "VERDICT|unavailable"
  end_env

  cts_env; : > "$S/features"; echo "android.hardware.touchscreen" > "$S/features"
  test_start "feature not declared -> partial, names the way out"
  O=$(CTS check); contains "warn" "$O" "CHECK|feature|warn"; contains "partial" "$O" "VERDICT|partial"; contains "hint" "$O" "MiCTS"
  end_env

  cts_env; touch "$S/svc_missing"
  test_start "service not running -> warning"
  contains "warn" "$(CTS check)" "CHECK|service|warn"
  end_env

  cts_env; echo "assistant=com.miui.voiceassist/com.xiaomi.voiceassistant.Service" > "$S/settings"
  test_start "another default assistant -> warning"
  contains "warn" "$(CTS check)" "CHECK|assistant|warn"
  end_env

  cts_env; installed com.parallelc.micts 1; installed io.github.leekin2.xgoogle 1
  test_start "MiCTS and XGoogle are recognised"
  O=$(CTS check); contains "micts" "$O" "CHECK|micts|info"; contains "xapps" "$O" "CHECK|xapps|info"
  end_env

  cts_env; installed com.parallelc.micts 1
  test_start "test trigger: auto uses MiCTS when installed"
  O=$(CTS test); contains "line" "$O" "TRIGGER|micts|0"; contains "monkey" "$(calls)" "monkey -p com.parallelc.micts"; lacks "no service call" "$(calls)" "service call"
  end_env

  cts_env
  test_start "test trigger: auto falls back to the assistant intent and never uses the service call"
  O=$(CTS test auto); contains "line" "$O" "TRIGGER|assist|0"; contains "am start" "$(calls)" "am start -a android.intent.action.ASSIST"; lacks "no service call" "$(calls)" "service call"
  end_env

  cts_env
  test_start "test trigger: the direct service call only on request"
  CTS test service >/dev/null; contains "service call" "$(calls)" "service call contextual_search 1 i32 2"
  O=$(CTS test micts); R=$?; contains "micts missing is reported" "$O" "TRIGGER|micts|1"
  CTS test bogus >/dev/null; eq "bad method exit 2" $? 2
  end_env
fi

# =====================================================================================================================
echo "== monet.js: palette engine and the new interface options"
if want monet; then
  new_env; cd "$SRC"
  test_start "palettes: valid, readable, deterministic across every seed, style, spec and mode"
  OUT=$(node tests/monet.test.js 2>&1); R=$?; if [ $R -eq 0 ]; then pass "$OUT"; else fail "$OUT"; fi
  test_start "Settings page offers every option from the reference"
  for k in 'id="seedRow"' 'id="segPalette"' 'id="segSpec"' 'id="swBlur"' 'id="swFloat"' 'id="swLiquid"' 'id="swPredict"' 'id="swSwipe"' 'id="rngScale"'; do check "has $k" grep -q "$k" webroot/index.html; done
  for v in tonal_spot neutral vibrant expressive rainbow fruit_salad monochrome fidelity; do check "palette style $v" grep -q "data-val=\"$v\"" webroot/index.html; done
  for v in default pink red orange amber yellow lime green teal cyan blue indigo purple brown grey custom; do check "seed $v" grep -q "data-val=\"$v\"" webroot/index.html; done
  test_start "custom hue slider exists"
  check "hue slider" grep -q 'id="rngHue"' webroot/index.html
  test_start "liquid lens is a pill, not a bubble, and has no overshoot"
  check "no overshoot curve" bash -c "! grep -q 'cubic-bezier(.3,1.35,.5,1)' webroot/style.css"
  check "pill radius" grep -q 'top:6px; bottom:6px; border-radius:22px' webroot/style.css
  test_start "navigation tab is labelled Package"
  check "tab label" bash -c "grep -A3 'data-page=\"google\"' webroot/index.html | grep -q '<span>Package</span>'"
  test_start "ui.conf keys are all validated on load"
  for k in SEED SEED_HUE PALETTE SPEC BLUR FLOAT_NAV LIQUID PREDICTIVE_BACK SWIPE_BACK SCALE; do check "$k" grep -q "$k" webroot/app.js; done
  cd /; end_env
fi

# =====================================================================================================================
echo "== release package and workflow"
if want package; then
  new_env
  test_start "the flashable zip is built by tools/build-zip.sh with everything a module needs"
  Z=$(cd "$M" && bash tools/build-zip.sh t 2>/dev/null); R=$?; eq "build exit" $R 0
  NAMES=$(unzip -Z1 "$M/$Z" 2>/dev/null)
  for f in module.prop customize.sh apply.sh common.sh orig.sh health.sh repair.sh cts.sh status.sh diag.sh service.sh post-fs-data.sh uninstall.sh migrate_conf.sh settings.conf META-INF/com/google/android/update-binary google/gctl.sh google/lib.sh webroot/index.html webroot/app.js webroot/monet.js LICENSE README.md CHANGELOG.md; do
    contains "zip has $f" "$NAMES" "$f"
  done
  for f in "tests/" ".github/" "assets/" ".git/"; do lacks "zip leaves out $f" "$NAMES" "$f"; done
  test_start "every script a script sources or runs is inside the zip"
  MISSING=$(python3 - "$M" "$M/$Z" <<'PYX'
import re,sys,glob,os,zipfile
root,zp=sys.argv[1:3]
names=set(zipfile.ZipFile(zp).namelist()); miss=[]
for f in glob.glob(root+"/*.sh")+glob.glob(root+"/google/*.sh"):
    t=open(f,encoding="utf-8").read()
    for m in re.finditer(r'\$MODDIR/([A-Za-z0-9_./-]+\.(?:sh|json|conf|prop))\b',t):   # shipped files only, not runtime data
        p=m.group(1)
        if p not in names: miss.append(os.path.basename(f)+" -> "+p)
    for m in re.finditer(r'\$G_DIR/([A-Za-z0-9_./-]+\.sh)',t):
        p="google/"+m.group(1)
        if p not in names: miss.append(os.path.basename(f)+" -> "+p)
print("\n".join(sorted(set(miss))))
PYX
)
  eq "nothing missing" "$MISSING" ""
  end_env
  test_start "the GitHub workflow: metadata rules, release notes, Telegram message, pre-release flag"
  if python3 -c "import yaml" 2>/dev/null; then
    OUT=$(python3 "$SRC/tests/workflow_check.py" "$SRC" 2>&1); R=$?; if [ $R -eq 0 ]; then pass "$OUT"; else fail "$OUT"; fi
  else pass "skipped: pyyaml not installed"; fi
fi

# =====================================================================================================================
echo "== release hygiene"
if want release; then
  new_env; cd "$SRC"
  test_start "every shell script parses (dash and bash)"
  BAD=""; for f in *.sh google/*.sh META-INF/com/google/android/update-binary; do
    dash -n "$f" 2>/dev/null || BAD="$BAD $f"
  done; eq "no syntax errors" "$BAD" ""
  test_start "portability: no unquoted | inside a \${var#pattern} (mksh reads it as alternation)"
  BADPIPE=$(grep -nE '\$\{[A-Za-z_0-9]+(#|##|%|%%)[^}"]*\|[^}]*\}' *.sh google/*.sh | head -5); eq "none found" "$BADPIPE" ""
  test_start "portability: scripts avoid awk where the device may have none"
  AWK=$(grep -nE '(^|[^a-z_])awk ' *.sh google/lib.sh google/plan.sh google/gctl.sh | grep -vE '^[^:]+:[0-9]+:[[:space:]]*#' | grep -v 'x awk' | head -5); eq "no bare awk" "$AWK" ""
  test_start "all JSON parses"
  if python3 -c "
import glob,json
for f in glob.glob('google/**/*.json',recursive=True)+['update.json']: json.load(open(f))"; then pass; else fail "invalid JSON"; fi
  test_start "version metadata is consistent and has no placeholders"
  V=$(sed -n 's/^version=//p' module.prop); VC=$(sed -n 's/^versionCode=//p' module.prop)
  case "$V" in
    *-dev|*-beta*) check "a dev or beta build has no updateJson (managers must not offer it as an update)" bash -c "! grep -q '^updateJson=' module.prop" ;;
    *) eq "update.json version" "$(python3 -c "import json;print(json.load(open('update.json'))['version'])")" "$V"
       eq "update.json versionCode" "$(python3 -c "import json;print(json.load(open('update.json'))['versionCode'])")" "$VC"
       check "README names this version" grep -q "$V" README.md ;;
  esac
  check "CHANGELOG has an entry for this version" grep -q "^## $V" CHANGELOG.md
  check "no YOUR_USER / OWNER/REPO placeholders" bash -c "! grep -rIl 'YOUR_USER\|OWNER/REPO' . --exclude-dir=tests"
  check "update.json points at the real repository" grep -q 'sandtomatowich-hubexe/HyperGSM' update.json
  case "$V" in *-dev|*-beta*) ;; *) check "stable build is not labelled as a test build" bash -c "! echo '$V' | grep -qiE 'rc|beta|test|wip'" ;; esac
  test_start "WebUI: every id used by the scripts exists in index.html, no duplicate ids"
  if python3 - <<'PY'
import re,sys
html=open('webroot/index.html',encoding='utf-8').read()
ids=re.findall(r'\bid="([^"]+)"',html)
dups={i for i in ids if ids.count(i)>1}
bad=[]
for js in ('webroot/app.js','webroot/google.js'):
    src=open(js,encoding='utf-8').read()
    for m in re.finditer(r'\$\("([A-Za-z0-9_-]+)"\)|getElementById\("([A-Za-z0-9_-]+)"\)',src):
        i=m.group(1) or m.group(2)
        if i not in ids and not i.startswith('page-'): bad.append((js,i))
for p in re.findall(r'data-page="(\w+)"',html):
    if 'id="page-%s"'%p not in html: bad.append(('html','page-'+p))
if dups or bad: print('dups',dups,'missing',bad); sys.exit(1)
PY
  then pass; else fail "WebUI id mismatch"; fi
  check "app.js parses" node --check webroot/app.js
  check "monet.js parses" node --check webroot/monet.js
  check "google.js parses" node --check webroot/google.js
  test_start "WebUI: the HyperTouch motion pieces are present"
  for k in "tab-pill" "page-ghost" "startViewTransition" "wallpaper-swatch" "shell-panel" "dialog-hint" "data-anim"; do
    check "uses $k" bash -c "cd '$SRC' && grep -q '$k' webroot/index.html webroot/app.js webroot/style.css webroot/theme.css"
  done
  cd /; end_env
fi

echo
echo "passed: $T_PASS   failed: $T_FAIL"
[ "$T_FAIL" -eq 0 ]
