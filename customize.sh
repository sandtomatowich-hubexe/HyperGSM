[ "$API" -lt 34 ] && abort "! Needs Android 14+ (found API $API)"

r=$(getprop ro.miui.build.region)
[ -z "$r" ] && r=$(getprop ro.miui.region)
r=$(echo "$r" | tr 'A-Z' 'a-z')
ui_print "- Region: ${r:-unknown}"

# Which root manager installs this? Recorded for the About page and for bug reports. Documented variables only.
mgr=unknown; mver=""
if [ "$APATCH" = true ]; then mgr=APatch; mver="$APATCH_VER_CODE"
elif [ "$KSU" = true ]; then mgr=KernelSU-family; mver="$KSU_VER_CODE"
elif [ -n "$MAGISK_VER_CODE" ]; then mgr=Magisk; mver="$MAGISK_VER_CODE"; fi
ui_print "- Root manager: $mgr ${mver:+(version code $mver)}"
mkdir -p /data/adb/hypergsm/cache /data/adb/hypergsm/store /data/adb/hypergsm/state /data/adb/hypergsm/webui
{
  echo "MANAGER=$mgr${mver:+ $mver}"
  echo "MANAGER_FAMILY=$mgr"
  echo "ANDROID_API=$API"
  echo "INSTALLED_AT=$(date +%Y-%m-%d_%H:%M)"
} > /data/adb/hypergsm/install.env

# Settings: keep the user's values across updates, add new keys with their defaults (see migrate_conf.sh)
OLD=/data/adb/modules/hypergsm/settings.conf
if [ -f "$OLD" ]; then ui_print "- Keeping existing settings"; else ui_print "- Fresh install: default profile follows the region"; fi
if ! sh "$MODPATH/migrate_conf.sh" "$OLD" "$MODPATH/settings.conf" "$r"; then
  ui_print "! Could not migrate the old settings; using the defaults"
fi
grep -q '^GMS_PROFILE=balanced' "$MODPATH/settings.conf" && ui_print "- Default GMS profile: balanced"

if [ "$r" = "cn" ]; then
  ui_print "- CN ROM: adding sysconfig allowlist for Play Services"
  mkdir -p "$MODPATH/system/product/etc/sysconfig"
  cat > "$MODPATH/system/product/etc/sysconfig/hypergsm.xml" <<'XML'
<?xml version="1.0" encoding="utf-8"?>
<config>
    <allow-in-power-save package="com.google.android.gms" />
    <allow-in-data-usage-save package="com.google.android.gms" />
</config>
XML
fi

set_perm_recursive "$MODPATH" 0 0 0755 0644
for f in apply status diag health repair cts service post-fs-data uninstall customize migrate_conf; do
  set_perm "$MODPATH/$f.sh" 0 0 0755
done
for f in "$MODPATH"/google/*.sh; do set_perm "$f" 0 0 0755; done
