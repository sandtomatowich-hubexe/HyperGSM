# Shared test helpers. Run through run.sh (bash). Every test works on a private copy of the module and private fake /data.
T_PASS=0; T_FAIL=0; T_NAME=""
SRC=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)

new_env() { # builds $W (work dir), $M (module copy), $D (HG_DATA), $S (stub state) and exports the environment
  W=$(mktemp -d /tmp/hgtest.XXXXXX); M=$W/module; D=$W/data; S=$W/stub
  mkdir -p "$M" "$D/state" "$D/cache" "$D/store" "$S"
  cp -r "$SRC"/. "$M"/ && rm -rf "$M/tests"
  echo "android 36" > "$S/installed"; : > "$S/disabled"; : > "$S/appops"; : > "$S/whitelist"; : > "$S/calls"
  printf 'ro.build.version.sdk=36\nro.product.cpu.abilist=arm64-v8a,armeabi-v7a\nro.miui.build.region=cn\nro.product.mod_device=duchamp\n' > "$S/props"
  export HG_STUB=$S HG_DATA=$D MODDIR=$M PATH="$SRC/tests/stubs:$PATH" IMPORT_DIR=$W/import TMPDIR=$W
  export HG_UNINSTALL_REPORT=$W/uninstall-report.txt
  unset HG_CRASH_AT HG_FAIL_AT HG_FAIL_ONCE HG_DRY_RUN G_DIR LOG LOG_LEVEL
  cd "$M"
}
end_env() { cd /; rm -rf "$W"; }
test_start() { T_NAME=$1; }
pass() { T_PASS=$((T_PASS + 1)); echo "  ok   $T_NAME${1:+ - $1}"; }
fail() { T_FAIL=$((T_FAIL + 1)); echo "  FAIL $T_NAME - $*"; }
check() { # description, then a command; passes when it succeeds
  local d=$1; shift
  if "$@" >/dev/null 2>&1; then pass "$d"; else fail "$d"; fi
}
eq() { if [ "$2" = "$3" ]; then pass "$1"; else fail "$1 (expected '$3', got '$2')"; fi; }
contains() { case "$2" in *"$3"*) pass "$1" ;; *) fail "$1 (missing '$3' in: $(echo "$2" | head -c 300))" ;; esac; }
lacks() { case "$2" in *"$3"*) fail "$1 (found '$3')" ;; *) pass "$1" ;; esac; }
calls() { cat "$S/calls" 2>/dev/null; }

# ---- manifest fixtures for the Google engine -------------------------------------------------------------------------
sha() { sha256sum "$1" | cut -d' ' -f1; }
make_fixture() { # writes a one-app test manifest (config + priv-app + a package that is already on the device)
  mkdir -p "$M/google/files" "$D/cache/t-app/5"
  printf '<permissions><privapp-permissions package="com.test.app"/></permissions>\n' > "$M/google/files/t.xml"
  python3 - "$W/TestApp.apk" <<'PYZ'
import sys,zipfile,os
with zipfile.ZipFile(sys.argv[1],'w') as z:
    z.writestr('AndroidManifest.xml', os.urandom(512)); z.writestr('classes.dex', os.urandom(1024))
PYZ
  APK_SHA=$(sha "$W/TestApp.apk"); APK_SIZE=$(wc -c < "$W/TestApp.apk" | tr -d ' ')
  XML_SHA=$(sha "$M/google/files/t.xml")
  cat > "$M/google/manifest.json" <<JSON
{"schema":2,"revision":1,"packages":[
 {"id":"t-cfg","name":"Test config","kind":"config","partition":"product","core":true,"requires":[],
  "variants":[{"versionCode":1,"version":"1","type":"config","etc":[{"src":"t.xml","dst":"product/etc/permissions/privapp-permissions-t.xml","sha256":"$XML_SHA"}]}]},
 {"id":"t-app","name":"Test app","package":"com.test.app","dir":"TestApp","partition":"product","location":"priv-app","core":true,
  "requires":["t-cfg"],"conflicts":[],"post_boot_grants":[],"selected":5,
  "variants":[{"versionCode":5,"version":"1.0","package":"com.test.app","abi":["arm64-v8a"],"min_sdk":34,
    "files":[{"name":"TestApp.apk","sha256":"$APK_SHA","size":$APK_SIZE,"urls":[]}]}]},
 {"id":"t-ext","name":"Already there","package":"com.test.ext","dir":"TestExt","partition":"product","location":"app","core":false,
  "requires":[],"conflicts":[],"variants":[]},
 {"id":"t-ext2","name":"Already there, has build","package":"com.test.ext2","dir":"TestExt2","partition":"product","location":"app","core":false,
  "requires":["t-cfg"],"conflicts":[],"selected":9,
  "variants":[{"versionCode":9,"version":"2.0","package":"com.test.ext2","abi":["arm64-v8a"],"min_sdk":34,
    "files":[{"name":"Ext2.apk","sha256":"$APK_SHA","size":$APK_SIZE,"urls":[]}]}]}
]}
JSON
  echo '{"schema":2,"revision":1,"packages":[]}' > "$M/google/apps.json"
  cat > "$M/google/profiles/t.json" <<JSON
{"id":"t","title":"Test","description":"test","packages":["t-app"]}
JSON
  cat > "$M/google/profiles/t-ext.json" <<JSON
{"id":"t-ext","title":"TestExt","description":"test","packages":["t-ext","t-ext2"]}
JSON
  cp "$W/TestApp.apk" "$D/cache/t-app/5/TestApp.apk"
  export APK_CHECK=0 REQUIRE_CERT=0
  printf 'APK_CHECK=0\nREQUIRE_CERT=0\n' >> "$M/settings.conf"
}
installed() { echo "$1 ${2:-1}" >> "$S/installed"; }
plan_of() { sh "$M/google/plan.sh" "$1" >/dev/null 2>&1; cat "$D/state/plan.tsv"; }
act_of() { printf '%s\n' "$1" | awk -F'\t' -v k="$2" '$1==k{print $2}'; }
