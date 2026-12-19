#!/system/bin/sh
# migrate_conf.sh OLD DEST REGION
# Builds the settings file of this version. DEST already holds the shipped defaults (and the current CONF_VERSION).
# Every value the user had in OLD is kept; keys that no longer exist are kept too (harmless, never read); new keys keep
# their shipped default. Without OLD (first install) the profile default follows the region.
# Exits 0 and rewrites DEST, or exits 1 and leaves DEST untouched.
OLD=$1; DEST=$2; REGION=$3
[ -f "$DEST" ] || exit 1
NEWF="$DEST.mig"; : > "$NEWF" || exit 1
old_get() { sed -n "s/^$1=//p" "$OLD" 2>/dev/null | tail -n 1; }
old_has() { grep -q "^$1=" "$OLD" 2>/dev/null; }

RESET_PROFILE=0
if [ -f "$OLD" ]; then
  # before v0.3 the profile had a different meaning: reset it to the region default
  [ "$(old_get CONF_VERSION)" = "1" ] && RESET_PROFILE=1
else
  RESET_PROFILE=1
fi

while IFS= read -r line || [ -n "$line" ]; do
  case "$line" in
    ""|\#*) printf '%s\n' "$line" >> "$NEWF" ;;
    CONF_VERSION=*|MODE=*) [ "${line%%=*}" = CONF_VERSION ] && printf '%s\n' "$line" >> "$NEWF" ;;
    *=*)
      k=${line%%=*}
      if [ -f "$OLD" ] && old_has "$k"; then printf '%s=%s\n' "$k" "$(old_get "$k")" >> "$NEWF"
      else printf '%s\n' "$line" >> "$NEWF"; fi ;;
    *) printf '%s\n' "$line" >> "$NEWF" ;;
  esac
done < "$DEST"

# keys the old file had that this version does not ship: keep them
if [ -f "$OLD" ]; then
  while IFS= read -r line || [ -n "$line" ]; do
    case "$line" in ""|\#*) continue ;; *=*) ;; *) continue ;; esac
    k=${line%%=*}
    case "$k" in CONF_VERSION|MODE|"") continue ;; esac
    grep -q "^$k=" "$NEWF" || printf '%s\n' "$line" >> "$NEWF"
  done < "$OLD"
fi

if [ $RESET_PROFILE = 1 ]; then
  if [ "$REGION" = cn ]; then p=off; else p=balanced; fi
  sed -i "s/^GMS_PROFILE=.*/GMS_PROFILE=$p/" "$NEWF"
fi
mv -f "$NEWF" "$DEST" || { rm -f "$NEWF"; exit 1; }
exit 0
