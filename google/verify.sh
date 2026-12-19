#!/system/bin/sh
# verify.sh pre <id> <variant>   check cached files against the manifest (sha256 + size + APK sanity)
# verify.sh post                 after boot: compare managed packages with what PackageManager reports
G_DIR=${0%/*}; . "$G_DIR/lib.sh"
case "$1" in
  pre)
    id=$2; v=$3
    manifest_prepare || exit 3
    idx=$(pkg_index "$id"); [ -n "$idx" ] || exit 2
    b="packages.$idx.variants.$v"; vc=$(jget "$b.versionCode"); nf=$(jget "$b.files.#"); f=0
    [ "$(jget "packages.$idx.kind")" = config ] && nf=0
    etc_all "$idx" "$v" > "$STATE/etc.list"
    while IFS="$TAB" read -r es ed eh; do
      [ -n "$es" ] || continue
      etc_rel "$ed" >/dev/null || { echo "bad config destination: $ed"; exit 1; }
      [ -z "$eh" ] || file_ok "$G_DIR/files/$es" "$eh" || { echo "config file changed: $es"; exit 1; }
      [ -f "$G_DIR/files/$es" ] || { echo "config file missing: $es"; exit 1; }
    done < "$STATE/etc.list"
    while [ "$f" -lt "${nf:-0}" ]; do
      name=$(jget "$b.files.$f.name"); sha=$(jget "$b.files.$f.sha256"); size=$(jget "$b.files.$f.size")
      safe_name "$name" || { echo "unsafe name $name"; exit 1; }
      file_ok "$CACHE/$id/$vc/$name" "$sha" "$size" || { echo "verification failed: $name"; exit 1; }
      case "$name" in
        *.apk) if have unzip; then
                 x unzip -l "$CACHE/$id/$vc/$name" 2>/dev/null | grep -q AndroidManifest.xml || { echo "not an APK: $name"; exit 1; }
               fi ;;
      esac
      f=$((f + 1))
    done
    # package identity, versionCode, split names and signer certificate are read from the APKs themselves
    out=$(sh "$G_DIR/apkcheck.sh" build "$id" "$v" 2>&1) || { echo "$out" | tail -n 1; exit 1; }
    echo ok ;;
  post)
    installed_list > "$STATE/installed.list"
    : > "$STATE/verify.report"
    manifest_prepare
    while IFS="$TAB" read -r id vc ver loc dir status part; do
      [ -n "$id" ] || continue
      idx=$(pkg_index "$id"); pname=$(jget "packages.$idx.package"); dvc=""
      if [ "$loc" = "-" ] || [ -z "$pname" ]; then st=OK     # config-only package: nothing to query
      else
        dvc=$(inst_vcode "$pname" "$STATE/installed.list")
        if [ -z "$dvc" ]; then st=MISSING
        elif [ "$dvc" -lt "$vc" ]; then st=OLDER
        else st=OK; fi
      fi
      echo "$id $st ${dvc:--}" >> "$STATE/verify.report"
      [ "$st" = OK ] && [ "$status" = staged ] && pk_put "$id" "$vc" "$ver" "$loc" "$dir" active "$part"
    done < "$PKGS"
    cat "$STATE/verify.report" ;;
  *) echo "usage: verify.sh pre <id> <variant> | post"; exit 2 ;;
esac
exit 0
