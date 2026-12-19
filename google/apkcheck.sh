#!/system/bin/sh
# apkcheck.sh cert FILE | manifest FILE | inspect FILE | build ID VARIANT
# Reads package identity, versionCode, split name and the signer certificate FROM THE APK ITSELF and compares them
# with the manifest pins (and with the optional trusted-certificate list) before anything is staged.
#
# Honest limits: the certificate is extracted from the APK Signing Block (v2/v3/v3.1). The signature itself is
# NOT cryptographically verified here; that needs apksigner (done when the manifest is written) or Android's
# PackageManager. This check catches wrong, renamed, mixed-up or differently signed files, not a determined forger
# who also controls the manifest. Remote manifests are therefore off by default.
G_DIR=${0%/*}; . "$G_DIR/lib.sh"
APK_CHECK=${APK_CHECK:-1}
REQUIRE_TRUSTED_CERT=${REQUIRE_TRUSTED_CERT:-0}

tohex() {
  if have od; then x od -An -tx1 -v | tr -d ' \n'
  elif have xxd; then x xxd -p | tr -d '\n'
  else x hexdump -v -e '1/1 "%02x"'; fi
}
hexle() { echo "$1" | x awk -v o="$2" -v n="$3" 'BEGIN { for (i = 0; i < 256; i++) hv[sprintf("%02x", i)] = i } { v = 0; for (k = n - 1; k >= 0; k--) v = v * 256 + hv[substr($0, 2 * (o + k) + 1, 2)]; printf "%.0f", v }'; }
err() { echo "ERR $*"; return 1; }

cmd_cert() { # prints the SHA-256 of every distinct signer certificate, one per line
  f=$1
  sz=$(fsize "$f"); [ "${sz:-0}" -ge 64 ] && [ "$sz" -lt 2147483000 ] || err "unsupported file size" || return 1
  eocd=$(tail -c 22 "$f" | tohex)
  case "$eocd" in 504b0506*) ;; *) err "unsupported zip layout (end record missing or archive comment present)"; return 1 ;; esac
  cdoff=$(hexle "$eocd" 16 4)
  [ "${cdoff:-0}" -gt 32 ] && [ "$cdoff" -lt "$sz" ] || err "bad central directory offset" || return 1
  trailer=$(tail -c +$((cdoff - 23)) "$f" | head -c 24 | tohex)
  [ "$(echo "$trailer" | cut -c17-48)" = "41504b2053696720426c6f636b203432" ] || err "no APK Signing Block (v1-only APKs are not accepted)" || return 1
  bsz=$(hexle "$trailer" 0 8)
  [ "${bsz:-0}" -ge 32 ] && [ "$bsz" -le 8388608 ] && [ $((cdoff - bsz - 8)) -gt 0 ] || err "implausible signing block size" || return 1
  start=$((cdoff - bsz - 8))
  first=$(tail -c +$((start + 1)) "$f" | head -c 8 | tohex)
  [ "$(hexle "$first" 0 8)" = "$bsz" ] || err "signing block size fields disagree" || return 1
  roff=$((start + 8))
  tail -c +$((roff + 1)) "$f" | head -c $((bsz - 24)) | tohex | x awk -v MODE=sig -v BASE="$roff" -f "$G_DIR/apk.awk" > "$STATE/apk.certs" || { cat "$STATE/apk.certs"; return 1; }
  while read -r off len; do
    [ -n "$off" ] || continue
    tail -c +$((off + 1)) "$f" | head -c "$len" | x sha256sum | cut -d' ' -f1
  done < "$STATE/apk.certs" | sort -u
}
cmd_manifest() {
  have unzip || err "unzip is not available" || return 1
  x unzip -p "$1" AndroidManifest.xml 2>/dev/null | tohex | x awk -v MODE=axml -f "$G_DIR/apk.awk"
}

# trusted certificates shipped with the module, independent of the manifest: certs.N.package / certs.N.sha256.M
trusted_for() { # package -> allowed SHA-256 values
  [ -f "$G_DIR/trusted-certs.json" ] || return 0
  jflat "$G_DIR/trusted-certs.json" "$STATE/trust.flat" 2>/dev/null || return 0
  _n=$(jget_f "$STATE/trust.flat" 'certs.#'); _i=0
  while [ "$_i" -lt "${_n:-0}" ]; do
    if [ "$(jget_f "$STATE/trust.flat" "certs.$_i.package")" = "$1" ]; then
      _m=$(jget_f "$STATE/trust.flat" "certs.$_i.sha256.#"); _j=0
      while [ "$_j" -lt "${_m:-0}" ]; do jget_f "$STATE/trust.flat" "certs.$_i.sha256.$_j"; _j=$((_j + 1)); done
    fi
    _i=$((_i + 1))
  done
}

cmd_build() { # every APK of a variant, as cached on the device, must match what the manifest claims
  id=$1; v=$2
  [ "$APK_CHECK" = 0 ] && { echo "apk content check disabled (APK_CHECK=0)"; return 0; }
  manifest_prepare || err "manifest invalid" || return 1
  idx=$(pkg_index "$id"); [ -n "$idx" ] || err "unknown package $id" || return 1
  [ "$(jget "packages.$idx.kind")" = config ] && return 0
  b="packages.$idx.variants.$v"; pk=$(jget "packages.$idx.package"); vc=$(jget "$b.versionCode")
  pin=$(echo "$(jget "$b.cert_sha256")" | tr 'A-F' 'a-f')
  nf=$(jget "$b.files.#"); f=0; roles=0
  while [ "$f" -lt "${nf:-0}" ]; do [ -n "$(jget "$b.files.$f.role")" ] && roles=1; f=$((f + 1)); done
  anchors=$(trusted_for "$pk" | tr 'A-F' 'a-f')
  f=0
  while [ "$f" -lt "${nf:-0}" ]; do
    name=$(jget "$b.files.$f.name"); path=$CACHE/$id/$vc/$name
    case "$name" in *.apk) ;; *) f=$((f + 1)); continue ;; esac
    role=$(jget "$b.files.$f.role"); want_split=$(jget "$b.files.$f.split")
    out=$(cmd_manifest "$path") || err "$name: cannot read the APK manifest ($out)" || return 1
    got_pk=$(echo "$out" | sed -n 's/^package=//p'); got_vc=$(echo "$out" | sed -n 's/^versionCode=//p'); got_sp=$(echo "$out" | sed -n 's/^split=//p')
    [ "$got_pk" = "$pk" ] || err "$name: package is '$got_pk', the manifest pins '$pk'" || return 1
    [ "$got_vc" = "$vc" ] || err "$name: versionCode is '$got_vc', the manifest pins '$vc'" || return 1
    if [ "$role" = split ] || { [ $roles = 0 ] && [ -n "$got_sp" ]; }; then
      [ -n "$want_split" ] && [ "$got_sp" = "$want_split" ] || err "$name: split is '$got_sp', the manifest pins '$want_split'" || return 1
    else
      [ -z "$got_sp" ] || err "$name: is a split ('$got_sp') but the manifest lists it as a base APK" || return 1
    fi
    certs=$(cmd_cert "$path") || err "$name: $certs" || return 1
    [ "$(echo "$certs" | wc -l | tr -d ' ')" = 1 ] || err "$name: more than one signer certificate" || return 1
    if [ -n "$pin" ]; then [ "$certs" = "$pin" ] || err "$name: signed by $certs, the manifest pins $pin" || return 1
    elif [ "$REQUIRE_CERT" = 1 ]; then err "$name: no certificate pin" || return 1; fi
    if [ -n "$anchors" ]; then
      echo "$anchors" | grep -qx "$certs" || err "$name: certificate $certs is not in the trusted list for $pk" || return 1
    elif [ "$REQUIRE_TRUSTED_CERT" = 1 ]; then err "$name: no trusted certificate recorded for $pk" || return 1; fi
    f=$((f + 1))
  done
  echo "ok"
}

case "$1" in
  cert) cmd_cert "$2" ;;
  manifest) cmd_manifest "$2" ;;
  inspect) cmd_manifest "$2"; echo "certs:"; cmd_cert "$2" ;;
  build) cmd_build "$2" "$3" ;;
  *) echo "usage: apkcheck.sh cert FILE | manifest FILE | inspect FILE | build ID VARIANT"; exit 2 ;;
esac
