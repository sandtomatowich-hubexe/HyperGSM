#!/system/bin/sh
MODDIR=${0%/*}
while [ "$(getprop sys.boot_completed)" != "1" ]; do sleep 5; done
sleep 25
sh "$MODDIR/google/guard.sh" ok
sh "$MODDIR/apply.sh"
sh "$MODDIR/google/verify.sh" post >/dev/null 2>&1
sh "$MODDIR/google/grants.sh" run >/dev/null 2>&1
while :; do
  sleep 900
  KEEP_APPLIED=1
  [ -f "$MODDIR/settings.conf" ] && . "$MODDIR/settings.conf"
  [ "$KEEP_APPLIED" = "1" ] && sh "$MODDIR/apply.sh"
done
