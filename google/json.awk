# Flatten JSON into "path<TAB>value" lines. Arrays also emit "path.#<TAB>count".
# Usage: awk -f json.awk file.json
function err(m) { printf "json error near char %d: %s\n", pos, m > "/dev/stderr"; bad = 1 }
function ws(   c) {
  while (pos <= n) {
    c = substr(s, pos, 1)
    if (c == " " || c == "\t" || c == "\n" || c == "\r") pos++; else break
  }
}
function pstr(   o, c, e) {
  if (substr(s, pos, 1) != "\"") { err("string expected"); return "" }
  pos++; o = ""
  while (pos <= n) {
    c = substr(s, pos, 1)
    if (c == "\"") { pos++; return o }
    if (c == "\\") {
      pos++; e = substr(s, pos, 1)
      if (e == "n" || e == "t" || e == "r") o = o " "
      else if (e == "u") { o = o "?"; pos += 4 }
      else o = o e
    } else o = o c
    pos++
  }
  err("unterminated string"); return o
}
function val(path,   c, key, i, tok) {
  ws(); c = substr(s, pos, 1)
  if (c == "{") {
    pos++; ws()
    if (substr(s, pos, 1) == "}") { pos++; return }
    while (!bad) {
      ws(); key = pstr(); ws()
      if (substr(s, pos, 1) != ":") { err("':' expected"); return }
      pos++
      val(path (path == "" ? "" : ".") key)
      ws(); c = substr(s, pos, 1)
      if (c == ",") { pos++; continue }
      if (c == "}") { pos++; return }
      err("',' or '}' expected"); return
    }
  } else if (c == "[") {
    pos++; ws(); i = 0
    if (substr(s, pos, 1) == "]") { pos++; print path ".#\t0"; return }
    while (!bad) {
      val(path "." i); i++
      ws(); c = substr(s, pos, 1)
      if (c == ",") { pos++; continue }
      if (c == "]") { pos++; print path ".#\t" i; return }
      err("',' or ']' expected"); return
    }
  } else if (c == "\"") {
    print path "\t" pstr()
  } else {
    tok = ""
    while (pos <= n) {
      c = substr(s, pos, 1)
      if (c == "," || c == "}" || c == "]" || c == " " || c == "\n" || c == "\r" || c == "\t") break
      tok = tok c; pos++
    }
    if (tok == "") err("value expected"); else print path "\t" tok
  }
}
{ s = s $0 "\n" }
END { n = length(s); pos = 1; val(""); ws(); if (pos <= n) err("trailing data"); if (bad) exit 1 }
