// Unit tests for webroot/monet.js (run by tests/run.sh through node)
const M = require("../webroot/monet.js");
let fail = 0;
function ok(c, m) { if (!c) { fail++; console.log("FAIL " + m); } }
const seeds = Object.assign({ default: "#16B8FA" }, M.SEEDS);
let n = 0, minText = 99, minDim = 99;
for (const [sn, sh] of Object.entries(seeds)) for (const v of M.VARIANTS) for (const sp of ["2021", "2025"]) for (const dark of [false, true]) {
  const t = M.generate(sh, v, sp, dark).vars; n++;
  for (const k of ["--bg", "--card", "--card-2", "--text", "--text-dim", "--text-faint", "--accent-1", "--accent-2"]) ok(/^#[0-9A-F]{6}$/.test(t[k]), `${sn} ${v} ${sp} ${dark} ${k} = ${t[k]}`);
  ok(/^color-mix\(/.test(t["--border"]), "border token");
  minText = Math.min(minText, M.contrast(t["--text"], t["--bg"]));
  minDim = Math.min(minDim, M.contrast(t["--text-dim"], t["--card"]));
}
ok(n === Object.keys(seeds).length * 32, "combination count " + n);
ok(minText >= 12, "body text contrast " + minText);
ok(minDim >= 4.5, "secondary text contrast " + minDim);
// the custom hue slider: every hue gives a valid seed and a valid palette
for (let h = 0; h < 360; h += 15) {
  const sd = M.fromHue(h); ok(/^#[0-9A-F]{6}$/.test(sd), "fromHue " + h + " = " + sd);
  const t = M.generate(sd, "tonal_spot", "2021", true).vars; ok(M.contrast(t["--text"], t["--bg"]) >= 12, "custom hue " + h);
}
ok(M.fromHue(10) !== M.fromHue(200), "hue changes the seed");
// monochrome has no hue
const mono = M.generate("#EC4899", "monochrome", "2021", true).vars;
for (const k of ["--bg", "--card", "--text", "--accent-1", "--accent-2"]) { const c = M.parseHex(mono[k]); ok(Math.max(...c) - Math.min(...c) <= 2, "monochrome is grey: " + k + " " + mono[k]); }
// light and dark differ, seeds differ, styles differ, spec changes the colours
const a = M.generate("#16B8FA", "tonal_spot", "2021", false).vars, b = M.generate("#16B8FA", "tonal_spot", "2021", true).vars;
ok(a["--bg"] !== b["--bg"] && M.contrast(a["--bg"], "#000000") > M.contrast(b["--bg"], "#000000"), "light is lighter than dark");
ok(M.generate("#EC4899", "tonal_spot", "2021", false).vars["--accent-1"] !== M.generate("#22C55E", "tonal_spot", "2021", false).vars["--accent-1"], "seed changes accent");
ok(M.generate("#16B8FA", "tonal_spot", "2021", false).vars["--accent-1"] !== M.generate("#16B8FA", "expressive", "2021", false).vars["--accent-1"], "style changes accent");
ok(M.generate("#16B8FA", "tonal_spot", "2021", false).vars["--accent-1"] !== M.generate("#16B8FA", "tonal_spot", "2025", false).vars["--accent-1"], "spec changes accent");
// bad input never throws and still yields a palette
ok(M.generate("not a colour", "nope", "9999", false).vars["--accent-1"].length === 7, "bad input falls back");
// deterministic
ok(JSON.stringify(M.generate("#EF4444", "fidelity", "2025", true)) === JSON.stringify(M.generate("#EF4444", "fidelity", "2025", true)), "deterministic");
console.log(fail ? "monet: " + fail + " failure(s)" : "monet: all checks passed (" + n + " palettes)");
process.exit(fail ? 1 : 0);
