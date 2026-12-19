#!/system/bin/sh
# update.sh refresh [manifest|apps]
# Optionally fetch a newer manifest (opt-in: MANIFEST_URL / APPS_MANIFEST_URL in settings.conf).
# A remote manifest is only used when its "revision" is higher than the bundled one, and it is
# held to exactly the same rules as the bundled one (pins, checksums, certificate pins).
G_DIR=${0%/*}; . "$G_DIR/lib.sh"
[ "$1" = refresh ] || { echo "usage: update.sh refresh [manifest|apps]"; exit 2; }
names=${2:-$MANIFEST_NAMES}
msg=""
for n in $names; do
  case "$n" in manifest) url=$MANIFEST_URL ;; apps) url=$APPS_MANIFEST_URL ;; *) continue ;; esac
  [ -n "$url" ] || { msg="$msg $n: bundled;"; continue; }
  case "$url" in https://*|file://*) ;; *) echo "$n: URL must be https://"; exit 2 ;; esac
  tmp=$STATE/$n.remote.dl; rm -f "$tmp"
  case "$url" in
    file://*) cp "${url#file://}" "$tmp" ;;
    *) if have curl; then curl -fsL --connect-timeout 20 --max-time 60 -o "$tmp" "$url"
       elif have wget; then x wget -q -T 30 -O "$tmp" "$url"
       else echo "no downloader (curl/wget) available"; exit 127; fi ;;
  esac || { echo "$n: download failed"; exit 1; }
  [ -s "$tmp" ] || { echo "$n: empty manifest"; exit 1; }
  jflat "$tmp" "$STATE/mt.flat" || { echo "$n: not valid JSON"; rm -f "$tmp"; exit 1; }
  case "$(jget_f "$STATE/mt.flat" schema)" in 1|2) ;; *) echo "$n: unsupported schema"; rm -f "$tmp"; exit 1 ;; esac
  mv -f "$tmp" "$STATE/$n.remote.json"
  glog "manifest: remote $n revision $(jget_f "$STATE/mt.flat" revision) stored"
  msg="$msg $n: revision $(jget_f "$STATE/mt.flat" revision);"
done
echo "manifests:${msg}"
exit 0
