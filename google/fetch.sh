#!/system/bin/sh
# fetch.sh <id> <variant> [pct_from pct_to]  - download (or import) and verify every file of a variant
G_DIR=${0%/*}; . "$G_DIR/lib.sh"
id=$1; v=$2; P0=${3:-0}; P1=${4:-100}
manifest_prepare || { echo "manifest invalid"; exit 3; }
idx=$(pkg_index "$id"); [ -n "$idx" ] || { echo "unknown package $id"; exit 2; }
b="packages.$idx.variants.$v"
vc=$(jget "$b.versionCode"); nf=$(jget "$b.files.#")
[ "$(jget "packages.$idx.kind")" = config ] && { job_patch PCT "$P1"; exit 0; }
[ "${nf:-0}" -gt 0 ] || { echo "variant has no files"; exit 2; }
dir=$CACHE/$id/$vc; mkdir -p "$dir"

dl() { # url dest
  case "$1" in
    file://*) cp "${1#file://}" "$2"; return $? ;;
    https://*|http://*) ;;
    *) return 2 ;;
  esac
  if have curl; then curl -fL --connect-timeout 20 --max-time 1800 -C - -o "$2" "$1"
  elif have wget; then x wget -q -T 30 -c -O "$2" "$1"
  else return 127; fi
}

f=0
while [ "$f" -lt "$nf" ]; do
  name=$(jget "$b.files.$f.name"); sha=$(jget "$b.files.$f.sha256"); size=$(jget "$b.files.$f.size")
  safe_name "$name" || { echo "unsafe file name in manifest: $name"; exit 2; }
  [ -n "$sha" ] || { echo "no sha256 for $name: refusing unverified file"; exit 2; }
  dest=$dir/$name; part=$dest.part
  fp0=$((P0 + (P1 - P0) * f / nf)); fp1=$((P0 + (P1 - P0) * (f + 1) / nf))
  job_patch PCT "$fp0" MSG "Fetching $id: $name"
  if file_ok "$dest" "$sha" "$size"; then glog "fetch $id/$name: cached"; f=$((f + 1)); continue; fi
  rm -f "$dest"
  if file_ok "$IMPORT_DIR/$name" "$sha" "$size"; then
    cp "$IMPORT_DIR/$name" "$dest" && glog "fetch $id/$name: imported from $IMPORT_DIR" && { f=$((f + 1)); continue; }
  fi
  nu=$(jget "$b.files.$f.urls.#"); got=0; u=0
  while [ "$u" -lt "${nu:-0}" ] && [ $got = 0 ]; do
    url=$(jget "$b.files.$f.urls.$u"); try=0
    while [ $try -lt 3 ] && [ $got = 0 ]; do
      cancelled && { echo cancelled; exit 130; }
      dl "$url" "$part" >/dev/null 2>&1 &
      dpid=$!; echo $dpid > "$STATE/dl.pid"
      while kill -0 $dpid 2>/dev/null; do
        if [ "${size:-0}" -gt 0 ] && [ -f "$part" ]; then
          cur=$(fsize "$part"); job_patch PCT "$((fp0 + (fp1 - fp0) * cur / size))"
        fi
        cancelled && { kill $dpid 2>/dev/null; echo cancelled; exit 130; }
        sleep 1
      done
      wait $dpid; rc=$?
      if [ $rc -eq 0 ] && file_ok "$part" "$sha" "$size"; then mv -f "$part" "$dest"; got=1
      elif [ $rc -eq 0 ]; then glog "fetch $id/$name: checksum mismatch from $url"; rm -f "$part"; break
      elif [ $rc -eq 127 ]; then echo "no downloader (curl/wget) available"; exit 127
      else glog "fetch $id/$name: attempt $((try + 1)) failed (rc=$rc), keeping partial for resume"; try=$((try + 1)); sleep 2; fi
    done
    u=$((u + 1))
  done
  if [ $got = 0 ] && [ "${nu:-0}" -eq 0 ]; then echo "$name must be placed in $IMPORT_DIR (this build is import-only)"; exit 1; fi
  [ $got = 1 ] || { echo "could not download $name (no source worked)"; exit 1; }
  glog "fetch $id/$name: ok"
  f=$((f + 1))
done
job_patch PCT "$P1"
exit 0
