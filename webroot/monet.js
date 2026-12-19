// HyperGSM Monet palette engine.
// Builds a UI palette from a seed colour, a palette style and a colour-spec version, in the spirit of Material 3.
// It is an APPROXIMATION: tones are CIE L*, hue and chroma are CIE LCh(ab), not Google's CAM16-based HCT, so colours are
// close to, not identical with, what Material Color Utilities would produce. No network, no dependencies.
(function (root) {
  "use strict";
  var Xn = 0.95047, Yn = 1.0, Zn = 1.08883;

  function toLin(c) { c /= 255; return c <= 0.04045 ? c / 12.92 : Math.pow((c + 0.055) / 1.055, 2.4); }
  function fromLin(c) { c = Math.max(0, Math.min(1, c)); return Math.round(255 * (c <= 0.0031308 ? 12.92 * c : 1.055 * Math.pow(c, 1 / 2.4) - 0.055)); }
  function f(t) { return t > 216 / 24389 ? Math.cbrt(t) : (24389 / 27 * t + 16) / 116; }
  function finv(t) { var t3 = t * t * t; return t3 > 216 / 24389 ? t3 : (116 * t - 16) / (24389 / 27); }
  function parseHex(h) {
    var m = /^#?([0-9a-f]{6})$/i.exec(String(h || "").trim());
    if (!m) return null;
    var n = parseInt(m[1], 16);
    return [(n >> 16) & 255, (n >> 8) & 255, n & 255];
  }
  function hex(r, g, b) { return "#" + [r, g, b].map(function (v) { return (v < 16 ? "0" : "") + v.toString(16); }).join("").toUpperCase(); }
  function rgbToLch(rgb) {
    var R = toLin(rgb[0]), G = toLin(rgb[1]), B = toLin(rgb[2]);
    var X = 0.4124564 * R + 0.3575761 * G + 0.1804375 * B, Y = 0.2126729 * R + 0.7151522 * G + 0.0721750 * B, Z = 0.0193339 * R + 0.1191920 * G + 0.9503041 * B;
    var fx = f(X / Xn), fy = f(Y / Yn), fz = f(Z / Zn);
    var L = 116 * fy - 16, a = 500 * (fx - fy), b = 200 * (fy - fz);
    var h = Math.atan2(b, a) * 180 / Math.PI; if (h < 0) h += 360;
    return { L: L, C: Math.sqrt(a * a + b * b), h: h };
  }
  function lchToLin(L, C, h) {
    var a = C * Math.cos(h * Math.PI / 180), b = C * Math.sin(h * Math.PI / 180);
    var fy = (L + 16) / 116, fx = fy + a / 500, fz = fy - b / 200;
    var X = Xn * finv(fx), Y = Yn * finv(fy), Z = Zn * finv(fz);
    return [3.2404542 * X - 1.5371385 * Y - 0.4985314 * Z, -0.9692660 * X + 1.8760108 * Y + 0.0415560 * Z, 0.0556434 * X - 0.2040259 * Y + 1.0572252 * Z];
  }
  function inGamut(v) { return v[0] >= -0.0004 && v[0] <= 1.0004 && v[1] >= -0.0004 && v[1] <= 1.0004 && v[2] >= -0.0004 && v[2] <= 1.0004; }
  // A colour at tone L* with the requested hue; chroma is reduced until it fits in sRGB.
  function tone(h, C, L) {
    if (L >= 100) return "#FFFFFF";
    if (L <= 0) return "#000000";
    var lin = lchToLin(L, C, h);
    if (!inGamut(lin)) {
      var lo = 0, hi = C;
      for (var i = 0; i < 24; i++) { var mid = (lo + hi) / 2; if (inGamut(lchToLin(L, mid, h))) lo = mid; else hi = mid; }
      lin = lchToLin(L, lo, h);
    }
    return hex(fromLin(lin[0]), fromLin(lin[1]), fromLin(lin[2]));
  }
  function lum(hx) { var c = parseHex(hx); return 0.2126 * toLin(c[0]) + 0.7152 * toLin(c[1]) + 0.0722 * toLin(c[2]); }
  function contrast(a, b) { var x = lum(a), y = lum(b), hi = Math.max(x, y), lo = Math.min(x, y); return (hi + 0.05) / (lo + 0.05); }
  function rot(h, d) { return ((h + d) % 360 + 360) % 360; }

  var SEEDS = { pink: "#EC4899", red: "#EF4444", orange: "#F97316", amber: "#F59E0B", yellow: "#EAB308", lime: "#84CC16", green: "#22C55E",
    teal: "#14B8A6", cyan: "#06B6D4", blue: "#3B82F6", indigo: "#6366F1", purple: "#A855F7", brown: "#A47551", grey: "#9CA3AF" };
  var VARIANTS = ["tonal_spot", "neutral", "vibrant", "expressive", "rainbow", "fruit_salad", "monochrome", "fidelity"];

  // [hue, chroma] for the five key palettes: primary, secondary, tertiary, neutral, neutral variant.
  function palettes(variant, spec, h, c) {
    var P, S, T, N, V;
    switch (variant) {
      case "neutral": P = [h, 12]; S = [h, 8]; T = [rot(h, 60), 16]; N = [h, 2]; V = [h, 2]; break;
      case "vibrant": P = [h, 90]; S = [rot(h, 25), 24]; T = [rot(h, 70), 32]; N = [h, 10]; V = [h, 12]; break;
      case "expressive": P = [rot(h, 240), 40]; S = [rot(h, 15), 24]; T = [rot(h, 120), 32]; N = [h, 8]; V = [h, 12]; break;
      case "rainbow": P = [h, 48]; S = [h, 16]; T = [rot(h, 60), 24]; N = [h, 0]; V = [h, 0]; break;
      case "fruit_salad": P = [rot(h, -50), 48]; S = [rot(h, -50), 36]; T = [h, 36]; N = [h, 10]; V = [h, 16]; break;
      case "monochrome": P = [h, 0]; S = [h, 0]; T = [h, 0]; N = [h, 0]; V = [h, 0]; break;
      case "fidelity": { var pc = Math.max(48, c); P = [h, pc]; S = [h, Math.max(pc - 32, pc * 0.5)]; T = [rot(h, 150), Math.max(pc * 0.6, 24)]; N = [h, c / 8]; V = [h, c / 8 + 4]; break; }
      default: P = [h, 36]; S = [h, 16]; T = [rot(h, 60), 24]; N = [h, 6]; V = [h, 8];   // tonal_spot
    }
    if (spec === "2025" && variant !== "monochrome") {   // the 2025 spec is the bolder one
      P[1] *= 1.18; S[1] *= 1.25; T[1] *= 1.2; N[1] += 1.5; V[1] += 1.5;
    }
    return { P: P, S: S, T: T, N: N, V: V };
  }

  // seedHex, variant, spec ("2021" | "2025"), dark -> { vars: {...css custom properties}, primary, tertiary }
  function generate(seedHex, variant, spec, dark) {
    var rgb = parseHex(seedHex) || parseHex("#16B8FA");
    var lch = rgbToLch(rgb);
    var p = palettes(VARIANTS.indexOf(variant) === -1 ? "tonal_spot" : variant, spec === "2025" ? "2025" : "2021", lch.h, lch.C);
    function at(k, t) { return tone(p[k][0], p[k][1], t); }
    var v = {}, x = spec === "2025";   // the 2025 spec: bolder accents (lighter in dark mode, deeper in light) and more tinted surfaces
    if (dark) {
      v["--bg"] = at("N", x ? 5 : 6); v["--card"] = at("N", x ? 10 : 11); v["--card-2"] = at("N", x ? 15 : 16);
      v["--text"] = at("N", 93); v["--text-dim"] = at("V", 68); v["--text-faint"] = at("V", 45);
      v["--border"] = "color-mix(in srgb, " + at("V", 70) + " 16%, transparent)";
      v["--accent-1"] = at("P", x ? 72 : 66); v["--accent-2"] = at("T", x ? 64 : 58);
    } else {
      v["--bg"] = at("N", x ? 95 : 97); v["--card"] = x ? at("N", 99) : "#FFFFFF"; v["--card-2"] = at("N", x ? 92 : 95);
      v["--text"] = at("N", 10); v["--text-dim"] = at("V", 42); v["--text-faint"] = at("V", 72);
      v["--border"] = "color-mix(in srgb, " + at("V", 40) + " 14%, transparent)";
      v["--accent-1"] = at("P", x ? 40 : 44); v["--accent-2"] = at("T", x ? 38 : 42);
    }
    return { vars: v, primary: v["--accent-1"], tertiary: v["--accent-2"] };
  }

  function fromHue(h) { return tone(((+h % 360) + 360) % 360, 58, 55); }   // a vivid seed for any hue (the custom slider)
  var api = { fromHue: fromHue, SEEDS: SEEDS, VARIANTS: VARIANTS, generate: generate, contrast: contrast, parseHex: parseHex, rgbToLch: rgbToLch, tone: tone };
  if (typeof module !== "undefined" && module.exports) module.exports = api; else root.HGColor = api;
})(typeof window !== "undefined" ? window : this);
