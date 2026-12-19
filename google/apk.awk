# Reads one line of lowercase hex (a binary file as `od` prints it) and extracts facts. POSIX awk.
#   -v MODE=sig  -v BASE=<file offset of the data>   APK signing block pairs -> "<file-offset> <length>" of each signer certificate
#   -v MODE=axml                                       binary AndroidManifest.xml -> package=, versionCode=, versionName=, split=
# Fails closed: any structure it does not understand ends with "ERR ..." and exit status 2.
BEGIN { for (i = 0; i < 256; i++) hv[sprintf("%02x", i)] = i }
{ s = s $0 }
function b(o) { if (o < 0 || o >= n) { bad = 1; return 0 } return hv[substr(s, 2 * o + 1, 2)] + 0 }
function u16(o) { return b(o) + b(o + 1) * 256 }
function u32(o) { return b(o) + b(o + 1) * 256 + b(o + 2) * 65536 + b(o + 3) * 16777216 }
function u64(o) { return u32(o) + u32(o + 4) * 4294967296 }
function fail(m) { print "ERR " m; exit 2 }
function str(i,   off, p, l, o, c, k, bl) {
  if (i == 4294967295 || i >= cnt) return ""
  off = u32(sp + sph + 4 * i); p = sp + ss + off; o = ""
  if (utf8) {
    l = b(p); p += (l >= 128) ? 2 : 1
    bl = b(p); if (bl >= 128) { bl = (bl % 128) * 256 + b(p + 1); p += 2 } else p += 1
    for (k = 0; k < bl; k++) { c = b(p + k); o = o ((c >= 32 && c < 127) ? sprintf("%c", c) : "?") }
  } else {
    l = u16(p); p += 2
    if (l >= 32768) { l = (l % 32768) * 65536 + u16(p); p += 2 }
    for (k = 0; k < l; k++) { c = u16(p + 2 * k); o = o ((c >= 32 && c < 127) ? sprintf("%c", c) : "?") }
  }
  return o
}
END {
  n = length(s) / 2
  if (MODE == "sig") {
    pos = 0; found = 0
    while (pos + 12 <= n && !bad) {
      plen = u64(pos); idh = substr(s, 2 * (pos + 8) + 1, 8)
      if (plen < 4 || pos + 8 + plen > n) fail("corrupt signing-block entry")
      if (idh == "1a870971" || idh == "c06853f0" || idh == "61ad931b") {   # v2, v3, v3.1
        v = pos + 12; slen = u32(v); p = v + 4; e = p + slen
        if (e > pos + 8 + plen) fail("corrupt signer list")
        while (p < e && !bad) {
          ln = u32(p); sg = p + 4; sd = sg + 4
          dl = u32(sd); q = sd + 4 + dl; cl = u32(q); q += 4
          if (cl < 4) fail("signer without certificate")
          c = u32(q); if (c < 1 || q + 4 + c > n) fail("corrupt certificate")
          printf "%d %d\n", BASE + q + 4, c; found++
          p += 4 + ln
        }
      }
      pos += 8 + plen
    }
    if (bad) fail("truncated signing block")
    if (!found) fail("no v2/v3 signer found")
    exit 0
  }
  if (MODE == "axml") {
    if (u16(0) != 3) fail("not a binary AndroidManifest.xml")
    pos = 8; sp = -1
    while (pos + 8 <= n && !bad) {
      t = u16(pos); sz = u32(pos + 4)
      if (sz < 8) fail("corrupt chunk")
      if (t == 1 && sp < 0) { sp = pos; sph = u16(pos + 2); cnt = u32(pos + 8); fl = u32(pos + 16); ss = u32(pos + 20); utf8 = (int(fl / 256) % 2) }
      else if (t == 258) {
        if (sp < 0) fail("element before string pool")
        if (str(u32(pos + 20)) != "manifest") fail("first element is not <manifest>")
        as = u16(pos + 24); asz = u16(pos + 26); ac = u16(pos + 28)
        if (asz < 20) fail("bad attribute size")
        for (k = 0; k < ac; k++) {
          a = pos + 16 + as + k * asz
          an = str(u32(a + 4)); rv = u32(a + 8); dt = u32(a + 16)
          if (an == "package") print "package=" str(rv)
          else if (an == "versionCode") print "versionCode=" dt
          else if (an == "versionName") print "versionName=" str(rv)
          else if (an == "split") print "split=" str(rv)
        }
        if (bad) fail("truncated manifest")
        exit 0
      }
      pos += sz
    }
    fail("no <manifest> element")
  }
  fail("bad mode")
}
