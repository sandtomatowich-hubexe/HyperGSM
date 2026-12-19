# Parses `dumpsys package <name>` for ONE package. POSIX awk. Output: "<record>.<key>=<value>" lines,
# record = active | hidden (the "Hidden system packages:" section = the system copy under an update).
# Unknown or missing lines simply produce no output; nothing here guesses.
function trim(s) { sub(/^[ \t]+/, "", s); sub(/[ \t\r]+$/, "", s); return s }
function put(k, v) { if (!((rec "." k) in seenkey)) { seenkey[rec "." k] = 1; print rec "." k "=" v } }
BEGIN { sec = ""; rec = "" }
/^[^ \t].*:[ \t\r]*$/ { sec = $0; sub(/:[ \t\r]*$/, "", sec); rec = ""; next }
/^  Package \[/ {
  n = $0; sub(/^  Package \[/, "", n); sub(/\].*$/, "", n)
  if (n == PKG) { rec = (sec ~ /[Hh]idden system packages/) ? "hidden" : "active"; print "seen." rec "=1" } else rec = ""
  next
}
rec == "" { next }
{
  line = trim($0); i = index(line, "="); if (i == 0) next
  k = substr(line, 1, i - 1); v = substr(line, i + 1)
  if (k == "codePath") put("codePath", v)
  else if (k == "versionCode") {
    n2 = split(v, a, " "); put("versionCode", a[1])
    for (j = 2; j <= n2; j++) { m = index(a[j], "="); if (m) put(substr(a[j], 1, m - 1), substr(a[j], m + 1)) }
  }
  else if (k == "versionName") put("versionName", v)
  else if (k == "flags") { gsub(/^\[ *| *\]$/, "", v); put("flags", v) }
  else if (k == "privateFlags") { gsub(/^\[ *| *\]$/, "", v); put("privateFlags", v) }
  else if (k == "installerPackageName") put("installer", v)
  else if (k == "firstInstallTime") put("firstInstall", v)
  else if (k == "lastUpdateTime") put("lastUpdate", v)
  else if (k == "partition") put("partition", v)
  else if (k == "primaryCpuAbi") put("primaryCpuAbi", v)
  else if (k == "splits") { gsub(/^\[|\]$/, "", v); put("splits", split(v, b, ",")) }
}
