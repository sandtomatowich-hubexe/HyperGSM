// HyperGSM WebUI
// The look, motion and appearance settings are carried over from the HyperTouch WebUI.
"use strict";
(function () {
  var MODDIR = "/data/adb/modules/hypergsm";
  var DATA = "/data/adb/hypergsm";
  var CONF = MODDIR + "/settings.conf";
  var UIDIR = DATA + "/webui";
  var UICONF = UIDIR + "/ui.conf";
  var LOGFILE = UIDIR + "/activity.log";
  var PKG_RE = /^[A-Za-z0-9_]+(\.[A-Za-z0-9_]+)+$/;
  var PROFILES = [
    { id: "off", title: "Off", sub: "Nothing is disabled. Google services are kept unrestricted for the fastest push." },
    { id: "balanced", title: "Balanced", sub: "Disables Play Services analytics and measurement. Push, location and sync are untouched." },
    { id: "aggressive", title: "Aggressive", sub: "Balanced, plus removes Play Services from the Doze whitelist. Saves more, push can arrive late." }
  ];
  var PAGES = {
    home: ["Home", "GMS and notification fixes."],
    notify: ["Notify", "Priority apps and diagnostics."],
    battery: ["Battery", "GMS battery profile."],
    google: ["Package", "Deploy and manage Google packages."],
    settings: ["Settings", "Appearance, motion and reset."],
    about: ["About", "Module info and recent log."]
  };
  var pageOrder = ["home", "notify", "battery", "google", "settings", "about"];
  var currentPage = "home";

  // settings.conf (module behaviour). Every key the shell side reads must be listed here so a save never drops it.
  var state = {
    NOTIF_FIX: "1", PRIORITY_APPS: "", GMS_PROFILE: "off", KEEP_APPLIED: "1",
    MANIFEST_URL: "", APPS_MANIFEST_URL: "", REQUIRE_CERT: "1", APK_CHECK: "1", REQUIRE_TRUSTED_CERT: "0",
    LOG_LEVEL: "info", CONF_VERSION: "6"
  };
  var selected = "off";      // profile picked in the list (not yet applied)
  var confLoaded = false;
  var busy = false;
  var cbSeq = 0;

  // ui.conf (WebUI appearance only; the shell side never reads it)
  var DEFAULT_UI = {
    MODE: "light",          // light | dark | system
    ACCENT_SOURCE: "fixed", // fixed (HyperGSM colours) | monet
    SEED: "default",        // default (system colour) | one of the named seeds | custom (uses SEED_HUE)
    SEED_HUE: "210",        // 0 to 359, used when SEED is custom
    PALETTE: "tonal_spot",  // tonal_spot | neutral | vibrant | expressive | rainbow | fruit_salad | monochrome | fidelity
    SPEC: "2021",           // 2021 | 2025
    WALLPAPER: "none",      // none | signal | aurora | grid
    ANIM: "full",           // full | reduced | off
    TRANSITION: "coloros",  // coloros | miuix | aosp | scale | none
    EXIT_DIR: "gesture",    // gesture | right | left
    BLUR: "1", FLOAT_NAV: "1", LIQUID: "1", PREDICTIVE_BACK: "1", SWIPE_BACK: "1",   // 1 = on
    SCALE: "100"            // page scale in percent, 80 to 130
  };
  var uiState = JSON.parse(JSON.stringify(DEFAULT_UI));
  var UI_VALUES = {
    MODE: ["light", "dark", "system"], ACCENT_SOURCE: ["fixed", "monet"],
    SEED: ["default", "pink", "red", "orange", "amber", "yellow", "lime", "green", "teal", "cyan", "blue", "indigo", "purple", "brown", "grey", "custom"],
    PALETTE: ["tonal_spot", "neutral", "vibrant", "expressive", "rainbow", "fruit_salad", "monochrome", "fidelity"],
    SPEC: ["2021", "2025"],
    WALLPAPER: ["none", "signal", "aurora", "grid"], ANIM: ["full", "reduced", "off"],
    TRANSITION: ["coloros", "miuix", "aosp", "scale", "none"], EXIT_DIR: ["gesture", "right", "left"],
    BLUR: ["0", "1"], FLOAT_NAV: ["0", "1"], LIQUID: ["0", "1"], PREDICTIVE_BACK: ["0", "1"], SWIPE_BACK: ["0", "1"]
  };
  function PS() { var n = parseInt(uiState.SCALE, 10); return (n >= 80 && n <= 130 ? n : 100) / 100; }   // page scale factor

  function $(id) { return document.getElementById(id); }
  function sleep(ms) { return new Promise(function (r) { setTimeout(r, ms); }); }
  function escapeHtml(s) { return String(s).replace(/&/g, "&amp;").replace(/</g, "&lt;").replace(/>/g, "&gt;"); }

  // ---- root bridge -------------------------------------------------------
  function ksuExec(cmd, timeoutMs) {
    return new Promise(function (resolve) {
      if (!window.ksu || typeof window.ksu.exec !== "function") {
        resolve({ errno: -1, stdout: "", stderr: "bridge unavailable" });
        return;
      }
      var name = "__hg_cb_" + (cbSeq++);
      var timer = setTimeout(function () {
        window[name] = function () { delete window[name]; };
        resolve({ errno: -3, stdout: "", stderr: "timeout" });
      }, timeoutMs || 20000);
      window[name] = function (code, stdout, stderr) {
        clearTimeout(timer);
        delete window[name];
        resolve({ errno: code, stdout: stdout || "", stderr: stderr || "" });
      };
      try { window.ksu.exec(cmd, name); }
      catch (e) { clearTimeout(timer); delete window[name]; resolve({ errno: -1, stdout: "", stderr: String(e) }); }
    });
  }

  // ---- activity log (session + small rotating file) ----------------------
  var LOG_MAX = 200;
  var logEntries = [];
  var logLoaded = false;
  var persistTimer = null;
  function fmtTime(ts) {
    var d = new Date(ts);
    function pad(n) { return (n < 10 ? "0" : "") + n; }
    return pad(d.getHours()) + ":" + pad(d.getMinutes()) + ":" + pad(d.getSeconds());
  }
  function renderLog() {
    var body = $("shellBody");
    if (!body) return;
    if (!logEntries.length) { body.innerHTML = '<div class="shell-empty">No activity yet.</div>'; return; }
    var html = "";
    for (var i = logEntries.length - 1; i >= 0; i--) {
      var e = logEntries[i];
      html += '<div class="shell-entry lvl-' + e.level + '"><span class="dotmark"></span><span class="t">' + fmtTime(e.ts) +
        '</span><span class="m">' + escapeHtml(e.msg) + "</span></div>";
    }
    body.innerHTML = html;
  }
  function persistLog() {
    if (persistTimer) clearTimeout(persistTimer);
    persistTimer = setTimeout(function () {
      var lines = logEntries.map(function (e) {
        return e.ts + "\t" + e.level + "\t" + e.msg.replace(/[\r\n']/g, " ");
      }).join("\n");
      var tmp = LOGFILE + ".tmp";
      ksuExec("mkdir -p " + UIDIR + " 2>/dev/null; cat > '" + tmp + "' << 'HG_LOG_EOF'\n" + lines + "\nHG_LOG_EOF\nmv -f '" + tmp + "' '" + LOGFILE + "'");
    }, 500);
  }
  function logLine(level, msg) {
    logEntries.push({ ts: Date.now(), level: level, msg: String(msg) });
    if (logEntries.length > LOG_MAX) logEntries.shift();
    renderLog();
    persistLog();
    var b = $("shellBtn");
    if (b) b.classList.add("has-activity");
  }
  function logOk(m) { logLine("ok", m); }
  function logErr(m) { logLine("err", m); }
  function logInfo(m) { logLine("info", m); }
  async function loadPersistedLog() {
    if (logLoaded) return;
    logLoaded = true;
    var r = await ksuExec("cat " + LOGFILE + " 2>/dev/null");
    if (r.errno === 0 && r.stdout) {
      var parsed = r.stdout.split("\n").filter(Boolean).map(function (line) {
        var p = line.split("\t");
        return { ts: parseInt(p[0], 10), level: /^(ok|err|info)$/.test(p[1]) ? p[1] : "info", msg: p.slice(2).join("\t") };
      }).filter(function (e) { return !isNaN(e.ts); });
      logEntries = parsed.slice(-LOG_MAX).concat(logEntries).slice(-LOG_MAX);
      renderLog();
    }
  }
  function openShell() {
    pushLayer("shell", function () { closeShell(); });
    $("shellScrim").hidden = false;
    $("shellPanel").hidden = false;
    requestAnimationFrame(function () { $("shellScrim").classList.add("open"); $("shellPanel").classList.add("open"); });
    loadPersistedLog();
  }
  function closeShell() {
    dropLayer("shell");
    $("shellScrim").classList.remove("open");
    $("shellPanel").classList.remove("open");
    setTimeout(function () { $("shellScrim").hidden = true; $("shellPanel").hidden = true; }, 240);
  }

  // ---- key=value files ----------------------------------------------------
  function parseKv(text) {
    var out = {};
    text.split("\n").forEach(function (line) {
      line = line.trim();
      if (!line || line.charAt(0) === "#") return;
      var i = line.indexOf("=");
      if (i > 0) out[line.slice(0, i).trim()] = line.slice(i + 1).trim();
    });
    return out;
  }
  function unquote(v) { return String(v).replace(/^[\s"']+|[\s"']+$/g, ""); }

  // ---- appearance (ui.conf) -----------------------------------------------
  var darkMQ = window.matchMedia("(prefers-color-scheme: dark)");
  function resolvedMode() { return uiState.MODE === "system" ? (darkMQ.matches ? "dark" : "light") : uiState.MODE; }
  function applyMode() { document.documentElement.dataset.mode = resolvedMode(); }
  function applyWallpaper() {
    document.documentElement.dataset.wallpaper = uiState.WALLPAPER;
    var layer = $("wallpaperLayer");
    if (layer) layer.className = "wallpaper wp-" + uiState.WALLPAPER;
  }
  function applyAnim() { document.documentElement.dataset.anim = uiState.ANIM; }
  function applyTransition() { document.documentElement.dataset.transition = uiState.TRANSITION; }

  // Monet: the palette is generated here (monet.js) from a seed, a style and a spec version, then written over the theme tokens.
  var THEME_VARS = ["--bg", "--card", "--card-2", "--text", "--text-dim", "--text-faint", "--border", "--accent-1", "--accent-2"];
  var sysSeed = null;   // the system accent colour, read once through the root bridge
  function currentSeed() {
    if (uiState.SEED === "custom" && window.HGColor) return HGColor.fromHue(uiState.SEED_HUE);
    if (uiState.SEED !== "default" && window.HGColor && HGColor.SEEDS[uiState.SEED]) return HGColor.SEEDS[uiState.SEED];
    return sysSeed || "#16B8FA";
  }
  function applyTokens() {
    var st = document.documentElement.style;
    if (uiState.ACCENT_SOURCE !== "monet" || !window.HGColor) { THEME_VARS.forEach(function (k) { st.removeProperty(k); }); return; }
    var t = HGColor.generate(currentSeed(), uiState.PALETTE, uiState.SPEC, resolvedMode() === "dark");
    Object.keys(t.vars).forEach(function (k) { st.setProperty(k, t.vars[k]); });
  }
  function applyTheme() { applyMode(); applyTokens(); }
  async function loadSystemSeed() {
    var r = await ksuExec("cmd overlay lookup android android:color/system_accent1_500 2>/dev/null");
    var m = r.errno === 0 && r.stdout ? r.stdout.match(/([0-9a-fA-F]{6,8})/) : null;
    if (m) sysSeed = "#" + m[1].slice(-6);
  }
  function applyScale() {
    var z = PS(), st = document.documentElement.style;
    if (z === 1) st.removeProperty("zoom"); else st.zoom = String(z);
  }
  function applyFlags() {
    var d = document.documentElement.dataset;
    d.blur = uiState.BLUR; d.floatnav = uiState.FLOAT_NAV; d.liquid = uiState.LIQUID;
    applyScale();
  }
  function applyAll() { applyTheme(); applyWallpaper(); applyAnim(); applyTransition(); applyFlags(); }
  darkMQ.addEventListener("change", function () { if (uiState.MODE === "system") withThemeReveal(applyTheme); });

  function renderUiConf() {
    return ["# HyperGSM WebUI preferences. Cosmetic only; the shell scripts never read this file."]
      .concat(Object.keys(uiState).map(function (k) { return k + "=" + uiState[k]; })).join("\n");
  }
  async function loadUiConf() {
    var r = await ksuExec("mkdir -p " + UIDIR + " 2>/dev/null; cat " + UICONF + " 2>/dev/null");
    if (r.errno === 0 && r.stdout) {
      var p = parseKv(r.stdout);
      Object.keys(uiState).forEach(function (k) {
        if (!(k in p)) return;
        if (k === "SCALE") { var n = parseInt(p[k], 10); if (n >= 80 && n <= 130) uiState[k] = String(n); }
        else if (k === "SEED_HUE") { var hn = parseInt(p[k], 10); if (hn >= 0 && hn <= 359) uiState[k] = String(hn); }
        else if (UI_VALUES[k].indexOf(p[k]) !== -1) uiState[k] = p[k];
      });
    }
    if (uiState.ACCENT_SOURCE === "monet" && uiState.SEED === "default") await loadSystemSeed();
    applyAll();
    renderSettingsSegments();
  }
  function saveUiConf() {
    var tmp = UICONF + ".tmp";
    return ksuExec("mkdir -p " + UIDIR + " 2>/dev/null; cat > '" + tmp + "' << 'HG_EOF'\n" + renderUiConf() + "\nHG_EOF\nmv -f '" + tmp + "' '" + UICONF + "'");
  }
  // Theme change: soft-edged circular reveal from the tap point (View Transitions API), the ColorOS-style splash.
  var lastTap = { x: window.innerWidth / 2, y: window.innerHeight };
  document.addEventListener("pointerdown", function (e) { lastTap = { x: e.clientX, y: e.clientY }; }, true);
  function withThemeReveal(change) {
    var reduce = window.matchMedia && window.matchMedia("(prefers-reduced-motion: reduce)").matches;
    if (!document.startViewTransition || uiState.ANIM === "off" || reduce) { change(); return; }
    var x = lastTap.x, y = lastTap.y;
    var R = Math.hypot(Math.max(x, window.innerWidth - x), Math.max(y, window.innerHeight - y)) + 130;
    var root = document.documentElement;
    root.style.setProperty("--hg-x", x + "px");
    root.style.setProperty("--hg-y", y + "px");
    var vt;
    try { vt = document.startViewTransition(change); } catch (e) { change(); return; }
    vt.ready.then(function () {
      root.animate({ "--hg-r": ["0px", R + "px"] },
        { duration: uiState.ANIM === "reduced" ? 260 : 640, easing: "cubic-bezier(.25,.8,.25,1)", pseudoElement: "::view-transition-new(root)" });
    }).catch(function () {});
  }
  var THEME_KEYS = ["MODE", "ACCENT_SOURCE", "SEED", "SEED_HUE", "PALETTE", "SPEC"];
  var MONET_KEYS = ["SEED", "SEED_HUE", "PALETTE", "SPEC"];
  var LAYOUT_KEYS = ["BLUR", "FLOAT_NAV", "LIQUID", "SCALE"];
  async function updateUiPref(key, val) {
    var note = "";
    if (MONET_KEYS.indexOf(key) !== -1 && uiState.ACCENT_SOURCE !== "monet") { uiState.ACCENT_SOURCE = "monet"; note = " (accent switched to Monet)"; }
    uiState[key] = val;
    if (THEME_KEYS.indexOf(key) !== -1) {
      if (uiState.ACCENT_SOURCE === "monet" && uiState.SEED === "default" && !sysSeed) await loadSystemSeed();
      withThemeReveal(applyTheme);      // every colour change gets the splash, not only light/dark
      applyWallpaper();
    } else { applyWallpaper(); applyAnim(); applyTransition(); applyFlags(); }
    if (LAYOUT_KEYS.indexOf(key) !== -1) requestAnimationFrame(function () { movePill(false); });
    renderSettingsSegments();
    if (note) toast("Accent switched to Monet");
    logInfo("Appearance " + key + " = " + val + note);
    var r = await saveUiConf();
    if (r.errno !== 0) { logErr("Could not save appearance (errno " + r.errno + ")"); }
  }
  function setSeg(container, val) {
    if (!container) return;
    container.querySelectorAll(".seg-btn").forEach(function (b) { b.classList.toggle("active", b.dataset.val === val); });
  }
  function renderSettingsSegments() {
    setSeg($("segMode"), uiState.MODE);
    setSeg($("segAccent"), uiState.ACCENT_SOURCE);
    setSeg($("segPalette"), uiState.PALETTE);
    setSeg($("segSpec"), uiState.SPEC);
    setSeg($("segAnim"), uiState.ANIM);
    setSeg($("segTransition"), uiState.TRANSITION);
    setSeg($("segExitDir"), uiState.EXIT_DIR);
    document.querySelectorAll(".wallpaper-swatch").forEach(function (sw) { sw.classList.toggle("active", sw.dataset.val === uiState.WALLPAPER); });
    document.querySelectorAll(".seed-dot").forEach(function (d) { d.classList.toggle("active", d.dataset.val === uiState.SEED); });
    var hr = $("hueRow"); if (hr) hr.hidden = uiState.SEED !== "custom";
    var rh = $("rngHue"); if (rh && rh.value !== uiState.SEED_HUE) rh.value = uiState.SEED_HUE;
    var cd = document.querySelector(".seed-custom"); if (cd && window.HGColor) cd.style.setProperty("--custom-seed", HGColor.fromHue(uiState.SEED_HUE));
    var monet = uiState.ACCENT_SOURCE === "monet";
    ["seedRow", "segPalette", "segSpec"].forEach(function (id) { var el = $(id); if (el) el.parentNode.classList.toggle("dim", !monet); });
    [["swBlur", "BLUR"], ["swFloat", "FLOAT_NAV"], ["swLiquid", "LIQUID"], ["swPredict", "PREDICTIVE_BACK"], ["swSwipe", "SWIPE_BACK"]].forEach(function (p) {
      var el = $(p[0]); if (el) el.classList.toggle("on", uiState[p[1]] === "1");
    });
    var liquidRow = $("swLiquid"); if (liquidRow) liquidRow.parentNode.classList.toggle("dim", uiState.FLOAT_NAV !== "1");
    var pbRow = $("swPredict"); if (pbRow) pbRow.parentNode.classList.toggle("dim", uiState.SWIPE_BACK !== "1");
    var rng = $("rngScale"); if (rng && rng.value !== uiState.SCALE) rng.value = uiState.SCALE;
    var sv = $("scaleVal"); if (sv) sv.textContent = uiState.SCALE + "%";
  }

  // ---- settings.conf ------------------------------------------------------
  function renderConf() {
    return [
      "# HyperGSM settings. Edit from the WebUI or by hand, then run apply.sh.",
      "NOTIF_FIX=" + state.NOTIF_FIX,
      "PRIORITY_APPS=\"" + state.PRIORITY_APPS + "\"",
      "GMS_PROFILE=" + state.GMS_PROFILE,
      "KEEP_APPLIED=" + state.KEEP_APPLIED,
      "MANIFEST_URL=\"" + state.MANIFEST_URL + "\"",
      "APPS_MANIFEST_URL=\"" + state.APPS_MANIFEST_URL + "\"",
      "REQUIRE_CERT=" + state.REQUIRE_CERT,
      "APK_CHECK=" + state.APK_CHECK,
      "REQUIRE_TRUSTED_CERT=" + state.REQUIRE_TRUSTED_CERT,
      "LOG_LEVEL=" + state.LOG_LEVEL,
      "CONF_VERSION=" + state.CONF_VERSION
    ].join("\n");
  }
  async function loadConf() {
    var r = await ksuExec("cat " + CONF);
    setLive(r.errno === 0);
    if (r.errno === 0) {
      var p = parseKv(r.stdout);
      Object.keys(state).forEach(function (k) { if (k in p) state[k] = unquote(p[k]); });
      state.PRIORITY_APPS = state.PRIORITY_APPS.split(/\s+/).filter(function (x) { return PKG_RE.test(x); }).join(" ");
      if (!PROFILES.some(function (q) { return q.id === state.GMS_PROFILE; })) state.GMS_PROFILE = "off";
      if (["error", "warn", "info"].indexOf(state.LOG_LEVEL) === -1) state.LOG_LEVEL = "info";
      selected = state.GMS_PROFILE;
      confLoaded = true;
      setStatus("Settings loaded.");
    } else {
      confLoaded = false;
      setStatus(window.ksu ? "Could not read settings.conf." : "Open this from your root manager.", true);
      logErr("Could not read settings.conf (errno " + r.errno + ")");
    }
    render();
  }
  async function saveConf() {
    if (!confLoaded) return { errno: -2, stderr: "settings not loaded" };
    var tmp = CONF + ".tmp";
    return ksuExec("cat > '" + tmp + "' << 'HG_EOF' && mv -f '" + tmp + "' '" + CONF + "'\n" + renderConf() + "\nHG_EOF");
  }

  // ---- apply ----------------------------------------------------------------
  async function applyNow(showToast, why) {
    if (busy) return;
    busy = true;
    [$("applyBtn"), $("applyProfile")].forEach(function (b) { b.disabled = true; });
    $("applyBtn").textContent = "Applying…";
    var r = await saveConf();
    if (r.errno === 0) r = await ksuExec("sh " + MODDIR + "/apply.sh 2>&1", 60000);
    $("applyBtn").textContent = "Apply now";
    busy = false;
    if (r.errno === 0 || r.errno === 8) {
      var warn = r.errno === 8;   // applied, but some single steps were skipped (see the About log)
      setStatus("Applied at " + new Date().toLocaleTimeString() + (warn ? " with warnings. See About > Recent log." : "."), warn);
      logOk("Applied" + (why ? ": " + why : "") + " (profile " + state.GMS_PROFILE + ")" + (warn ? " with warnings" : ""));
      if (showToast || warn) toast(warn ? "Applied with warnings" : "Applied", warn);
    } else {
      setStatus("Failed (errno " + r.errno + "). " + (r.stderr || r.stdout || ""), true);
      logErr("Apply failed (errno " + r.errno + ")");
      toast("Apply failed", true);
    }
    render();
    loadStatus();
  }
  function applyProfile() {
    if (selected === state.GMS_PROFILE) return;
    var go = function () { state.GMS_PROFILE = selected; applyNow(true, "profile " + selected); };
    if (selected === "aggressive") {
      showDialog("Use the Aggressive profile?",
        "Play Services leaves the Doze whitelist. This saves the most battery, but push notifications can arrive late.", go);
    } else go();
  }

  // ---- status / log / diagnostics ------------------------------------------
  async function loadStatus() {
    var r = await ksuExec("sh " + MODDIR + "/status.sh");
    if (r.errno !== 0) return;
    var s = parseKv(r.stdout);
    var gms = s.GMS === "1";
    var fcm = parseInt(s.FCM_CONN || "0", 10) || 0;
    $("devCode").textContent = s.DEVICE || "—";
    $("romEyebrow").textContent = (s.ROMTYPE || "—").toUpperCase();
    $("stRegion").textContent = (s.REGION || "—").toUpperCase();
    $("stGms").textContent = gms ? "Installed" : "Not installed";
    $("stRom").textContent = s.ROM || "—";
    $("mDevice").textContent = s.DEVICE || "—";
    $("mRom").textContent = s.ROM || "—";
    $("mManager").textContent = s.MANAGER || "—";
    if (s.VERSION) $("mVersion").textContent = s.VERSION;
    $("heroFcm").textContent = !gms ? "No Play Services" : (fcm > 0 ? "Connected (" + fcm + ")" : "No connection");
    $("heroFcmSub").textContent = !gms ? "Install Play Services first"
      : (fcm > 0 ? "Play Services holds an open push socket" : "Push socket is down or sleeping. Run diagnostics.");
  }
  async function loadLog() {
    var r = await ksuExec("tail -n 60 " + MODDIR + "/hypergsm.log 2>/dev/null");
    $("logOut").textContent = (r.stdout || "").trim() || "No log yet.";
  }
  async function runDiag() {
    var btn = $("diagBtn"), out = $("diagOut");
    btn.disabled = true;
    btn.textContent = "Collecting…";
    out.hidden = false;
    out.textContent = "Collecting, this can take up to 30 seconds.";
    logInfo("Diagnostics started");
    var r = await ksuExec("sh " + MODDIR + "/diag.sh start");
    if (r.errno !== 0) {
      out.textContent = "Could not start diagnostics (errno " + r.errno + ").";
      logErr("Diagnostics could not start");
    } else {
      var done = false;
      for (var i = 0; i < 30 && !done; i++) {
        await sleep(1500);
        var s = await ksuExec("sh " + MODDIR + "/diag.sh state");
        done = s.stdout.indexOf("DONE") !== -1;
      }
      var res = await ksuExec("sh " + MODDIR + "/diag.sh read");
      out.textContent = (res.stdout || "").trim() || (done ? "No output." : "Timed out. Try again.");
      logOk("Diagnostics " + (done ? "finished" : "timed out"));
    }
    btn.disabled = false;
    btn.textContent = "Run diagnostics";
  }

  // ---- health check (read-only) ----------------------------------------------------------------------------
  var VERDICT_TEXT = { healthy: "Healthy", degraded: "Needs attention", broken: "Problem found", unknown: "Could not tell" };
  async function runHealth() {
    var btn = $("healthBtn");
    btn.disabled = true; btn.textContent = "Checking…";
    logInfo("Health check started");
    var r = await ksuExec("sh " + MODDIR + "/health.sh", 40000);
    btn.disabled = false; btn.textContent = "Check now";
    if (r.errno !== 0 || r.stdout.indexOf("HEALTH|") === -1) {
      $("healthStatus").textContent = "Health check failed (errno " + r.errno + ").";
      $("healthStatus").classList.add("err");
      logErr("Health check failed (errno " + r.errno + ")");
      return;
    }
    $("healthStatus").classList.remove("err"); $("healthStatus").textContent = "Checked at " + new Date().toLocaleTimeString() + ".";
    var rows = $("healthRows"); rows.innerHTML = "";
    var verdict = ["unknown", ""];
    r.stdout.split("\n").forEach(function (line) {
      var f = line.split("|");
      if (f[0] === "VERDICT") { verdict = [f[1], f[2] || ""]; return; }
      if (f[0] !== "CHECK" || f.length < 5) return;
      var row = document.createElement("div"); row.className = "hc-row";
      var dot = document.createElement("span"); dot.className = "hc-dot hc-" + f[2];
      var body = document.createElement("span"); body.className = "hc-body";
      var t = document.createElement("span"); t.className = "hc-title"; t.textContent = f[3];
      var d = document.createElement("span"); d.className = "hc-detail"; d.textContent = f[4];
      body.appendChild(t); body.appendChild(d); row.appendChild(dot); row.appendChild(body); rows.appendChild(row);
    });
    var v = $("healthVerdict");
    v.className = "health-verdict hv-" + verdict[0];
    v.textContent = (VERDICT_TEXT[verdict[0]] || "Could not tell") + (verdict[1] ? " · " + verdict[1] : "");
    $("healthCard").hidden = false;
    refreshRepairButtons(rows.querySelectorAll(".hc-warn, .hc-bad").length);
    logOk("Health check: " + verdict[0] + (verdict[1] ? " (" + verdict[1] + ")" : ""));
  }

  // ---- Circle to Search: readiness check and a manual trigger (HyperGSM never hooks the launcher itself) -------------
  var CTS_VERDICT = { ready: ["Ready", "healthy"], partial: ["May need attention", "degraded"], unavailable: ["Not available", "broken"] };
  async function runCts() {
    var btn = $("ctsBtn");
    btn.disabled = true; btn.textContent = "Checking…";
    logInfo("Circle to Search check started");
    var r = await ksuExec("sh " + MODDIR + "/cts.sh check", 30000);
    btn.disabled = false; btn.textContent = "Check Circle to Search";
    if (r.errno !== 0 || r.stdout.indexOf("CTS|") === -1) {
      $("ctsStatus").textContent = "Check failed (errno " + r.errno + ")."; $("ctsStatus").classList.add("err"); logErr("Circle to Search check failed"); return;
    }
    $("ctsStatus").classList.remove("err"); $("ctsStatus").textContent = "Checked at " + new Date().toLocaleTimeString() + ".";
    var rows = $("ctsRows"); rows.innerHTML = ""; var verdict = ["unavailable", ""];
    r.stdout.split("\n").forEach(function (line) {
      var f = line.split("|");
      if (f[0] === "VERDICT") { verdict = [f[1], f[2] || ""]; return; }
      if (f[0] !== "CHECK" || f.length < 5) return;
      var row = document.createElement("div"); row.className = "hc-row";
      var dot = document.createElement("span"); dot.className = "hc-dot hc-" + f[2];
      var body = document.createElement("span"); body.className = "hc-body";
      var t = document.createElement("span"); t.className = "hc-title"; t.textContent = f[3];
      var d = document.createElement("span"); d.className = "hc-detail"; d.textContent = f[4];
      body.appendChild(t); body.appendChild(d); row.appendChild(dot); row.appendChild(body); rows.appendChild(row);
    });
    var vm = CTS_VERDICT[verdict[0]] || ["Could not tell", "unknown"], v = $("ctsVerdict");
    v.className = "health-verdict hv-" + vm[1]; v.textContent = vm[0];   // the detail goes under the buttons, the header stays short
    $("ctsStatus").textContent = "Checked at " + new Date().toLocaleTimeString() + (verdict[1] ? ". " + verdict[1] : ".");
    $("ctsCard").hidden = false; $("ctsAdvBtn").hidden = false;
    logOk("Circle to Search check: " + verdict[0]);
  }
  async function testCts(method) {
    logInfo("Circle to Search test trigger (" + method + ")");
    var r = await ksuExec("sh " + MODDIR + "/cts.sh test " + method, 15000);
    var line = (r.stdout.split("\n").filter(function (l) { return l.indexOf("TRIGGER|") === 0; })[0] || "").split("|");
    if (r.errno === 0 && line.length >= 4) { toast("Sent via " + line[1]); logOk("Test trigger sent via " + line[1] + ": " + line[3]); $("ctsStatus").textContent = line[3] + "."; $("ctsStatus").classList.remove("err"); }
    else { toast("Trigger failed", true); logErr("Test trigger failed" + (line[3] ? ": " + line[3] : " (errno " + r.errno + ")")); $("ctsStatus").textContent = line[3] || "The trigger could not be sent."; $("ctsStatus").classList.add("err"); }
  }

  // ---- repairs (step 2): only what the health check flagged, shown first, recorded, undoable -----------------------
  async function refreshRepairButtons(flagged) {
    $("repairBtn").hidden = !(flagged > 0);
    var r = await ksuExec("sh " + MODDIR + "/repair.sh list");
    var n = (r.stdout.match(/^ACTIVE\|/gm) || []).length;
    $("undoRepairBtn").hidden = n === 0;
    $("undoRepairBtn").textContent = "Undo repairs (" + n + ")";
  }
  async function planRepair() {
    var r = await ksuExec("sh " + MODDIR + "/repair.sh plan", 40000);
    var items = [];
    r.stdout.split("\n").forEach(function (line) { var f = line.split("|"); if (f[0] === "REPAIR" && f.length >= 5) items.push(f[4]); });
    if (r.errno !== 0) { toast("Could not plan repairs", true); logErr("Repair plan failed (errno " + r.errno + ")"); return; }
    if (!items.length) { toast("Nothing here can be repaired automatically"); logInfo("Repair plan: nothing to repair"); return; }
    showDialog("Apply " + items.length + " repair" + (items.length > 1 ? "s" : "") + "?",
      items.map(function (t) { return "\u2022 " + t; }).join("\n") + "\n\nThe original state is recorded first and Undo restores it.",
      async function () {
        logInfo("Applying " + items.length + " repair(s)");
        var a = await ksuExec("sh " + MODDIR + "/repair.sh apply", 90000);
        if (a.errno === 0 || a.errno === 8) { logOk("Repairs applied" + (a.errno === 8 ? " with warnings" : "")); toast(a.errno === 8 ? "Repaired with warnings" : "Repaired", a.errno === 8); }
        else { logErr("Repair failed (errno " + a.errno + ")"); toast("Repair failed", true); }
        runHealth();
      }, "Repair");
  }
  function undoRepairs() {
    showDialog("Undo all repairs?", "Everything HyperGSM repaired goes back to what it was before.", async function () {
      var a = await ksuExec("sh " + MODDIR + "/repair.sh undo", 90000);
      if (a.errno === 0 || a.errno === 8) { logOk("Repairs undone"); toast("Repairs undone"); } else { logErr("Undo failed (errno " + a.errno + ")"); toast("Undo failed", true); }
      runHealth();
    }, "Undo");
  }

  // ---- small ui helpers ------------------------------------------------------
  function setStatus(msg, isErr) {
    document.querySelectorAll(".status-line").forEach(function (el) {
      el.textContent = msg;
      el.classList.toggle("err", !!isErr);
    });
  }
  function setLive(ok) {
    $("livePill").classList.toggle("err", !ok);
    $("livePillText").textContent = ok ? "Bridge Online" : "Bridge Offline";
  }
  function toast(msg, isErr) {
    var t = document.createElement("div");
    t.className = "toast" + (isErr ? " err" : "");
    t.textContent = msg;
    $("toastStack").appendChild(t);
    setTimeout(function () { t.remove(); }, 2400);
  }
  function profileTitle(id) {
    for (var i = 0; i < PROFILES.length; i++) if (PROFILES[i].id === id) return PROFILES[i].title;
    return id;
  }
  function render() {
    $("swNotif").classList.remove("skel");
    $("swKeep").classList.remove("skel");
    $("swNotif").classList.toggle("on", state.NOTIF_FIX === "1");
    $("swKeep").classList.toggle("on", state.KEEP_APPLIED === "1");
    $("stProfile").textContent = profileTitle(state.GMS_PROFILE);

    var list = $("profileList");
    list.innerHTML = "";
    PROFILES.forEach(function (p) {
      var row = document.createElement("button");
      row.className = "opt" + (p.id === selected ? " active" : "");
      var radio = document.createElement("span"); radio.className = "opt-radio";
      var body = document.createElement("span"); body.className = "opt-body";
      var title = document.createElement("span"); title.className = "opt-title"; title.textContent = p.title;
      if (p.id === state.GMS_PROFILE) {
        var tag = document.createElement("span"); tag.className = "opt-tag"; tag.textContent = "ACTIVE";
        title.appendChild(tag);
      }
      var sub = document.createElement("span"); sub.className = "opt-sub"; sub.textContent = p.sub;
      body.appendChild(title); body.appendChild(sub);
      row.appendChild(radio); row.appendChild(body);
      row.addEventListener("click", function () { selected = p.id; render(); });
      list.appendChild(row);
    });
    var changed = selected !== state.GMS_PROFILE;
    var ab = $("applyProfile");
    ab.disabled = busy || !confLoaded || !changed;
    ab.textContent = changed ? "Apply " + profileTitle(selected) + " profile" : "Profile applied";

    var chips = $("chipList");
    chips.innerHTML = "";
    state.PRIORITY_APPS.split(" ").filter(Boolean).forEach(function (pkg) {
      var chip = document.createElement("div"); chip.className = "chip";
      var label = document.createElement("span"); label.textContent = pkg;
      var del = document.createElement("button"); del.textContent = "\u00d7"; del.setAttribute("aria-label", "Remove " + pkg);
      del.addEventListener("click", function () {
        state.PRIORITY_APPS = state.PRIORITY_APPS.split(" ").filter(function (x) { return x && x !== pkg; }).join(" ");
        render(); applyNow(false, "removed " + pkg);
      });
      chip.appendChild(label); chip.appendChild(del); chips.appendChild(chip);
    });
  }

  // ---- pages and navigation -----------------------------------------------------
  // Back handling: dialogs and the log panel are "layers" that the back gesture closes first; then pages go back in the order visited.
  var navStack = [], layerStack = [], ignorePops = 0;
  function histPush(tag) { try { history.pushState({ hg: tag }, ""); } catch (e) {} }
  function histBack() { ignorePops++; try { history.back(); } catch (e) { ignorePops--; } }
  function pushLayer(id, closeFn) { if (layerStack.some(function (l) { return l.id === id; })) return; layerStack.push({ id: id, close: closeFn }); histPush(id); }
  function dropLayer(id) {
    var i = -1; layerStack.forEach(function (l, n) { if (l.id === id) i = n; });
    if (i === -1) return;           // already removed by the back gesture itself
    layerStack.splice(i, 1); histBack();
  }
  function pushNav(name) { navStack.push(name); if (navStack.length > 20) navStack.shift(); histPush("page"); }
  function goBack(fromPop) {
    if (!navStack.length) return false;
    var name = navStack.pop();
    if (!fromPop) histBack();
    switchPage(name, -1, { fromBack: true });
    return true;
  }
  window.addEventListener("popstate", function () {
    if (ignorePops > 0) { ignorePops--; return; }
    if (layerStack.length) { var l = layerStack.pop(); l.close(true); return; }
    goBack(true);
  });
  try { history.replaceState({ hg: "root" }, ""); } catch (e) {}

  function switchPage(name, dir, opts) {
    opts = opts || {};
    if (name === currentPage || !PAGES[name]) return;
    if (!opts.fromBack) pushNav(currentPage);
    // dir: +1 = new page enters from the right, -1 = from the left (used by the sliding transitions)
    if (dir === undefined) {
      if (uiState.EXIT_DIR === "right") dir = 1;
      else if (uiState.EXIT_DIR === "left") dir = -1;
      else {
        var from = pageOrder.indexOf(currentPage), to = pageOrder.indexOf(name);
        dir = (from === -1 || to === -1 || to >= from) ? 1 : -1;
      }
    }
    document.documentElement.style.setProperty("--exit-dir", dir);
    var slide = uiState.TRANSITION === "coloros" && uiState.ANIM !== "off";
    var ghost = slide ? makeGhost(currentPage) : null;

    document.querySelectorAll(".page").forEach(function (p) { p.hidden = p.id !== "page-" + name; });
    document.querySelectorAll(".navitem").forEach(function (b) { b.classList.toggle("active", b.dataset.page === name); });
    movePill(true);
    $("pageTitle").textContent = PAGES[name][0];
    $("pageSub").textContent = PAGES[name][1];
    currentPage = name;
    window.scrollTo(0, 0);
    if (name === "about") loadLog();
    if (window.HG.onPage[name]) window.HG.onPage[name]();
    if (slide) slidePages(ghost, $("page-" + name), dir);
  }
  // The outgoing page is cloned into a fixed ghost so it can slide away while the new page slides in.
  function makeGhost(pageName) {
    var old = $("page-" + pageName);
    if (!old || old.hidden) return null;
    var r = old.getBoundingClientRect();
    if (r.width < 2 || r.bottom < 0) return null;
    var g = old.cloneNode(true);
    g.removeAttribute("id");
    g.querySelectorAll("[id]").forEach(function (n) { n.removeAttribute("id"); });
    g.className = "page page-ghost";
    g.hidden = false;
    g.setAttribute("aria-hidden", "true");
    var z = PS();   // the page may be zoomed: rectangles are in screen pixels, styles in zoomed pixels
    g.style.left = r.left / z + "px";
    g.style.top = Math.max(r.top, 0) / z + "px";
    g.style.width = r.width / z + "px";
    g.style.height = Math.max(40, Math.min(r.height, window.innerHeight - Math.max(r.top, 0))) / z + "px";
    if (r.top < 0) g.style.marginTop = "0";
    document.body.appendChild(g);
    return g;
  }
  function slidePages(ghost, incoming, dir) {
    var slow = uiState.ANIM === "reduced" ? 0.5 : 1;
    var w = window.innerWidth / PS();
    var d = dir >= 0 ? 1 : -1;
    if (incoming && incoming.animate) {
      incoming.animate([
        { transform: "translateX(" + (d * w) + "px)", opacity: 0.6 },
        { transform: "translateX(0)", opacity: 1 }
      ], { duration: 440 * slow, easing: "cubic-bezier(.22,1,.36,1)" });
    }
    if (ghost) {
      if (!ghost.animate) { ghost.remove(); return; }
      var a = ghost.animate([
        { transform: "translateX(0)", opacity: 1, filter: "brightness(1)" },
        { transform: "translateX(" + (-d * w * 0.32) + "px)", opacity: 0, filter: "brightness(.7)" }
      ], { duration: 400 * slow, easing: "cubic-bezier(.3,.7,.2,1)", fill: "forwards" });
      a.onfinish = a.oncancel = function () { if (ghost.parentNode) ghost.parentNode.removeChild(ghost); };
    }
  }
  // The liquid lens is a rounded pill a little wider than its tab; the classic one fits the tab exactly.
  function lensBox(tab) {
    var pad = (uiState.LIQUID === "1" && uiState.FLOAT_NAV === "1") ? 5 : 0;
    return { left: tab.offsetLeft - pad, width: tab.offsetWidth + 2 * pad };
  }
  // Glass lens under the active tab.
  function movePill(animate) {
    var bar = $("tabbarInner"), pill = $("tabPill");
    if (!bar || !pill) return;
    var act = bar.querySelector(".tab.active");
    if (!act) { pill.style.opacity = "0"; return; }
    pill.style.opacity = "1";
    bar.classList.add("has-pill");
    if (animate) { pill.classList.add("lens-move"); clearTimeout(movePill.t); movePill.t = setTimeout(function () { pill.classList.remove("lens-move"); }, 480); }
    if (!animate) pill.classList.add("no-anim");
    var box = lensBox(act); pill.style.left = box.left + "px"; pill.style.width = box.width + "px";
    if (!animate) { void pill.offsetWidth; pill.classList.remove("no-anim"); }
  }
  // The app bar blur grows once content has scrolled under it.
  function initScrollChrome() {
    var appbar = document.querySelector(".appbar");
    function onScroll() { appbar.classList.toggle("scrolled", (window.scrollY || document.documentElement.scrollTop) > 4); }
    window.addEventListener("scroll", onScroll, { passive: true });
    onScroll();
  }
  // Horizontal swipe between pages (vertical scrolling is untouched), and the edge swipe that goes back.
  function initSwipe() {
    var startX = 0, startY = 0, curX = 0, t0 = 0, dragging = false, decided = false, horizontal = false, width = 360, mode = "tab";
    function pageEl() { return $("page-" + currentPage); }
    function clearDrag() {
      var p = pageEl(); if (!p) return;
      p.classList.remove("dragging", "pb-drag", "pb-plain"); p.style.transform = ""; p.style.opacity = ""; p.style.transition = "";
    }
    document.addEventListener("touchstart", function (e) {
      var tg = e.target && e.target.closest ? e.target : document.body;
      if (e.touches.length !== 1 || tg.closest("pre, input, textarea, .overlay, .shell-panel")) { dragging = false; return; }
      startX = curX = e.touches[0].clientX; startY = e.touches[0].clientY; t0 = Date.now();
      width = document.documentElement.clientWidth || 360;
      mode = (uiState.SWIPE_BACK === "1" && startX <= 24 && navStack.length > 0) ? "back" : "tab";
      if (mode === "tab" && !tg.closest("main")) { dragging = false; return; }
      dragging = true; decided = false; horizontal = false;
    }, { passive: true });
    document.addEventListener("touchmove", function (e) {
      if (!dragging) return;
      var dx = e.touches[0].clientX - startX, dy = e.touches[0].clientY - startY;
      if (!decided) {
        if (Math.abs(dx) < 8 && Math.abs(dy) < 8) return;
        horizontal = Math.abs(dx) > Math.abs(dy) * 1.3;
        decided = true;
        if (horizontal && mode === "back" && dx < 0) horizontal = false;
        if (horizontal) pageEl().classList.add("dragging", mode === "back" ? (uiState.PREDICTIVE_BACK === "1" ? "pb-drag" : "pb-plain") : "dragging");
      }
      if (!horizontal) return;
      var page = pageEl(), idx = pageOrder.indexOf(currentPage), z = PS();
      if (mode === "back") {
        dx = Math.max(0, dx); curX = startX + dx;
        var p = Math.min(dx / width, 1);
        page.style.transform = uiState.PREDICTIVE_BACK === "1"
          ? "translateX(" + (dx * 0.5 / z) + "px) scale(" + (1 - 0.12 * p) + ")"
          : "translateX(" + (dx / z) + "px)";
        page.style.opacity = String(1 - p * 0.35);
      } else {
        var edge = (idx <= 0 && dx > 0) || (idx >= pageOrder.length - 1 && dx < 0);
        curX = startX + (edge ? dx * 0.28 : dx);
        page.style.transform = "translateX(" + ((curX - startX) / z) + "px)";
        page.style.opacity = String(1 - Math.min(Math.abs(curX - startX) / width, 1) * 0.5);
      }
      e.preventDefault();
    }, { passive: false });
    function endDrag() {
      if (!dragging) return;
      dragging = false;
      if (!horizontal) { decided = false; return; }
      var delta = curX - startX, idx = pageOrder.indexOf(currentPage), v = Math.abs(delta) / Math.max(Date.now() - t0, 1);
      if (mode === "back") {
        if (delta >= width * 0.3 || (delta > 40 && v > 0.6)) { clearDrag(); goBack(false); }
        else {   // spring back
          var pg = pageEl(); pg.style.transition = "transform .28s cubic-bezier(.2,.9,.3,1.15), opacity .2s"; pg.style.transform = ""; pg.style.opacity = "";
          setTimeout(clearDrag, 300);
        }
      } else {
        clearDrag();
        var fwd = uiState.EXIT_DIR === "left" ? -1 : 1;
        if (delta <= -width * 0.22 && idx < pageOrder.length - 1) switchPage(pageOrder[idx + 1], uiState.EXIT_DIR === "gesture" ? 1 : fwd);
        else if (delta >= width * 0.22 && idx > 0) switchPage(pageOrder[idx - 1], uiState.EXIT_DIR === "gesture" ? -1 : fwd);
      }
      decided = false; horizontal = false;
    }
    document.addEventListener("touchend", endDrag, { passive: true });
    document.addEventListener("touchcancel", endDrag, { passive: true });
  }

  // Liquid glass: press and drag on the bar and the lens follows the finger; releasing opens the tab it is over.
  function initLens() {
    var bar = $("tabbarInner"), pill = $("tabPill"), drag = null;
    function tabAt(x) {
      var tabs = bar.querySelectorAll(".tab"), best = null;
      tabs.forEach(function (t) { var r = t.getBoundingClientRect(); if (x >= r.left && x <= r.right) best = t; });
      if (!best) { var br = bar.getBoundingClientRect(); best = x < br.left ? tabs[0] : tabs[tabs.length - 1]; }
      return best;
    }
    function place(t) { var bx = lensBox(t); pill.style.left = bx.left + "px"; pill.style.width = bx.width + "px"; }
    bar.addEventListener("pointerdown", function (e) {
      if (uiState.LIQUID !== "1" || uiState.FLOAT_NAV !== "1" || (e.pointerType === "mouse" && e.button !== 0)) return;
      drag = { x0: e.clientX, moved: false, id: e.pointerId };
      pill.classList.add("lens-hold");
    });
    bar.addEventListener("pointermove", function (e) {
      if (!drag || e.pointerId !== drag.id) return;
      if (!drag.moved && Math.abs(e.clientX - drag.x0) > 6) { drag.moved = true; try { bar.setPointerCapture(e.pointerId); } catch (x) {} }
      if (drag.moved) place(tabAt(e.clientX));
    });
    function end(e) {
      if (!drag || e.pointerId !== drag.id) return;
      var d = drag; drag = null; pill.classList.remove("lens-hold");
      if (d.moved) { var t = tabAt(e.clientX); if (t && t.dataset.page !== currentPage) switchPage(t.dataset.page); else movePill(true); }
    }
    bar.addEventListener("pointerup", end); bar.addEventListener("pointercancel", end);
  }

  // ---- dialogs (frosted sheet, pull down to dismiss) ------------------------------
  var sheetToken = 0;
  function sheetAnimOn() { return uiState.ANIM !== "off"; }
  function openSheet() {
    var overlay = $("overlay"), dlg = overlay.querySelector(".dialog"), hint = $("dlgHint");
    sheetToken++;
    pushLayer("dlg", function () { $("dlgCancel").click(); });
    overlay.hidden = false;
    dlg.style.transform = ""; dlg.style.opacity = "";
    if (!sheetAnimOn() || !dlg.animate) return;
    overlay.animate([{ opacity: 0 }, { opacity: 1 }], { duration: 240, easing: "ease-out" });
    dlg.animate([{ transform: "translateY(70px) scale(.9)", opacity: 0 }, { transform: "translateY(0) scale(1)", opacity: 1 }],
      { duration: 460, easing: "cubic-bezier(.2,.95,.25,1.08)" });
    hint.animate([{ opacity: 0 }, { opacity: 0, offset: 0.5 }, { opacity: 1 }], { duration: 560, easing: "ease-out" });
  }
  function closeSheet() {
    var overlay = $("overlay"), dlg = overlay.querySelector(".dialog");
    var token = ++sheetToken;
    dropLayer("dlg");
    function done() { if (token === sheetToken) { overlay.hidden = true; dlg.style.transform = ""; dlg.style.opacity = ""; } }
    if (!sheetAnimOn() || !dlg.animate) { done(); return; }
    var from = dlg.style.transform || "translateY(0) scale(1)";
    dlg.animate([{ transform: from, opacity: Number(dlg.style.opacity || 1) }, { transform: "translateY(90px) scale(.9)", opacity: 0 }],
      { duration: 240, easing: "cubic-bezier(.4,0,.8,.4)", fill: "forwards" });
    var o = overlay.animate([{ opacity: 1 }, { opacity: 0 }], { duration: 240, easing: "ease-in", fill: "forwards" });
    o.onfinish = o.oncancel = done;
  }
  function initSheet() {
    var overlay = $("overlay"), dlg = overlay.querySelector(".dialog");
    var y0 = 0, dy = 0, t0 = 0, active = false;
    dlg.addEventListener("touchstart", function (e) {
      if (e.touches.length !== 1 || e.target.closest("button")) return;
      active = true; y0 = e.touches[0].clientY; dy = 0; t0 = Date.now();
    }, { passive: true });
    dlg.addEventListener("touchmove", function (e) {
      if (!active) return;
      dy = Math.max(0, e.touches[0].clientY - y0);
      dlg.style.transform = "translateY(" + dy * 0.9 + "px) scale(" + (1 - Math.min(dy / 900, 0.12)) + ")";
      dlg.style.opacity = String(1 - Math.min(dy / 420, 0.7));
      $("dlgHint").style.opacity = String(Math.max(0, 1 - dy / 40));
      e.preventDefault();
    }, { passive: false });
    function end() {
      if (!active) return;
      active = false;
      $("dlgHint").style.opacity = "";
      var v = dy / Math.max(Date.now() - t0, 1);
      if (dy > 110 || (dy > 40 && v > 0.6)) { $("dlgCancel").click(); }
      else {
        if (dlg.animate) dlg.animate([{ transform: dlg.style.transform, opacity: Number(dlg.style.opacity || 1) }, { transform: "translateY(0) scale(1)", opacity: 1 }],
          { duration: 360, easing: "cubic-bezier(.2,.95,.25,1.2)" });
        dlg.style.transform = ""; dlg.style.opacity = "";
      }
    }
    dlg.addEventListener("touchend", end, { passive: true });
    dlg.addEventListener("touchcancel", end, { passive: true });
    overlay.addEventListener("click", function (e) { if (e.target === overlay) $("dlgCancel").click(); });
  }
  function showDialog(title, body, onConfirm, confirmLabel) {
    $("dlgTitle").textContent = title;
    $("dlgBody").textContent = body;
    $("dlgConfirm").textContent = confirmLabel || "Confirm";
    openSheet();
    var ok = $("dlgConfirm"), cancel = $("dlgCancel");
    function cleanup() { closeSheet(); ok.removeEventListener("click", onOk); cancel.removeEventListener("click", onCancel); }
    function onOk() { cleanup(); onConfirm(); }
    function onCancel() { cleanup(); }
    ok.addEventListener("click", onOk);
    cancel.addEventListener("click", onCancel);
  }

  // ---- actions ---------------------------------------------------------------------
  function toggle(key, label) {
    state[key] = state[key] === "1" ? "0" : "1";
    render();
    applyNow(false, label + (state[key] === "1" ? " on" : " off"));
  }
  function addPkg() {
    var v = $("pkgInput").value.trim();
    if (!PKG_RE.test(v) || v.length > 255) { toast("Not a valid package name", true); return; }
    var list = state.PRIORITY_APPS.split(" ").filter(Boolean);
    if (list.indexOf(v) === -1) list.push(v);
    state.PRIORITY_APPS = list.join(" ");
    $("pkgInput").value = "";
    render();
    applyNow(false, "added " + v);
  }
  function resetAppearance() {
    showDialog("Reset appearance?", "Theme, colours, wallpaper, bars, gestures and motion go back to their defaults. Module settings are not touched.", async function () {
      uiState = JSON.parse(JSON.stringify(DEFAULT_UI));
      withThemeReveal(applyTheme); applyWallpaper(); applyAnim(); applyTransition(); applyFlags();
      requestAnimationFrame(function () { movePill(false); });
      renderSettingsSegments();
      var r = await saveUiConf();
      logInfo("Appearance reset to defaults");
      setStatus(r.errno === 0 ? "Appearance reset." : "Could not save appearance.", r.errno !== 0);
    }, "Reset");
  }

  // Liquid glass refraction: a displacement map (strong near the edges, neutral inside) fed to an SVG filter that the lens
  // uses as backdrop-filter. Chromium only; elsewhere the lens falls back to blur and tint (see style.css).
  function initLensFilter() {
    try {
      var w = 160, h = 64, r = 30, bevel = 16, c = document.createElement("canvas");
      c.width = w; c.height = h;
      var ctx = c.getContext("2d"), img = ctx.createImageData(w, h), cx = w / 2, cy = h / 2, hw = w / 2 - r, hh = h / 2 - r;
      for (var y = 0; y < h; y++) for (var x = 0; x < w; x++) {
        var px = x + 0.5 - cx, py = y + 0.5 - cy, qx = Math.abs(px) - hw, qy = Math.abs(py) - hh;
        var ox = Math.max(qx, 0), oy = Math.max(qy, 0);
        var depth = -(Math.sqrt(ox * ox + oy * oy) + Math.min(Math.max(qx, qy), 0) - r);
        var m = depth <= 0 ? 1 : Math.max(0, 1 - depth / bevel); m = m * m;
        var gx, gy;
        if (ox > 0 || oy > 0) { gx = (px < 0 ? -1 : 1) * ox; gy = (py < 0 ? -1 : 1) * oy; }
        else if (qx > qy) { gx = px < 0 ? -1 : 1; gy = 0; } else { gx = 0; gy = py < 0 ? -1 : 1; }
        var gl = Math.hypot(gx, gy) || 1, i = (y * w + x) * 4;
        img.data[i] = 128 + 127 * (-gx / gl) * m; img.data[i + 1] = 128 + 127 * (-gy / gl) * m; img.data[i + 2] = 128; img.data[i + 3] = 255;
      }
      ctx.putImageData(img, 0, 0);
      var holder = document.createElement("div");
      holder.setAttribute("aria-hidden", "true");
      holder.style.cssText = "position:absolute;width:0;height:0;overflow:hidden";
      holder.innerHTML = '<svg width="0" height="0"><filter id="hgLens" x="0" y="0" width="100%" height="100%" color-interpolation-filters="sRGB">' +
        '<feImage href="' + c.toDataURL("image/png") + '" x="0" y="0" width="100%" height="100%" preserveAspectRatio="none" result="map"/>' +
        '<feDisplacementMap in="SourceGraphic" in2="map" scale="12" xChannelSelector="R" yChannelSelector="G"/></filter></svg>';
      document.body.appendChild(holder);
    } catch (e) {}
  }

  window.HG = {
    MODDIR: MODDIR, DATA: DATA, exec: ksuExec, toast: toast, sleep: sleep, $: $, onPage: {},
    confirm: showDialog, logOk: logOk, logErr: logErr, logInfo: logInfo
  };

  function init() {
    document.querySelectorAll(".navitem").forEach(function (t) { t.addEventListener("click", function () { switchPage(t.dataset.page); }); });
    $("swNotif").addEventListener("click", function () { toggle("NOTIF_FIX", "Notification fix"); });
    $("swKeep").addEventListener("click", function () { toggle("KEEP_APPLIED", "Keep applied"); });
    $("applyBtn").addEventListener("click", function () { applyNow(true, "manual"); });
    $("applyProfile").addEventListener("click", applyProfile);
    $("pkgAdd").addEventListener("click", addPkg);
    $("pkgInput").addEventListener("keydown", function (e) { if (e.key === "Enter") addPkg(); });
    $("diagBtn").addEventListener("click", runDiag);
    $("healthBtn").addEventListener("click", runHealth);
    $("ctsBtn").addEventListener("click", runCts);
    $("ctsTestBtn").addEventListener("click", function () {
      showDialog("Test Circle to Search?", "Circle to Search opens on top of this screen, through MiCTS if it is installed, otherwise through the assistant intent. Nothing is changed.", function () { testCts("auto"); }, "Test");
    });
    $("ctsAdvBtn").addEventListener("click", function () {
      showDialog("Direct service call?", "Calls the system's contextual_search service directly, the way some launchers do. It only starts the feature. If your ROM does not support it, nothing happens.", function () { testCts("service"); }, "Call");
    });
    $("repairBtn").addEventListener("click", planRepair);
    $("undoRepairBtn").addEventListener("click", undoRepairs);

    $("shellBtn").addEventListener("click", openShell);
    $("shellClose").addEventListener("click", closeShell);
    $("shellScrim").addEventListener("click", closeShell);
    $("shellClear").addEventListener("click", function () {
      logEntries = []; renderLog(); persistLog(); $("shellBtn").classList.remove("has-activity");
    });

    [["segMode", "MODE"], ["segAccent", "ACCENT_SOURCE"], ["segPalette", "PALETTE"], ["segSpec", "SPEC"], ["segAnim", "ANIM"], ["segTransition", "TRANSITION"], ["segExitDir", "EXIT_DIR"]].forEach(function (p) {
      var c = $(p[0]);
      if (c) c.querySelectorAll(".seg-btn").forEach(function (b) { b.addEventListener("click", function () { updateUiPref(p[1], b.dataset.val); }); });
    });
    document.querySelectorAll(".wallpaper-swatch").forEach(function (sw) { sw.addEventListener("click", function () { updateUiPref("WALLPAPER", sw.dataset.val); }); });
    document.querySelectorAll(".seed-dot").forEach(function (d) {
      if (d.dataset.val !== "default" && d.dataset.val !== "custom" && window.HGColor) d.style.background = HGColor.SEEDS[d.dataset.val];
      d.addEventListener("click", function () { updateUiPref("SEED", d.dataset.val); });
    });
    [["swBlur", "BLUR"], ["swFloat", "FLOAT_NAV"], ["swLiquid", "LIQUID"], ["swPredict", "PREDICTIVE_BACK"], ["swSwipe", "SWIPE_BACK"]].forEach(function (p) {
      $(p[0]).addEventListener("click", function () { updateUiPref(p[1], uiState[p[1]] === "1" ? "0" : "1"); });
    });
    var rng = $("rngScale");
    rng.addEventListener("input", function () { uiState.SCALE = rng.value; $("scaleVal").textContent = rng.value + "%"; applyScale(); requestAnimationFrame(function () { movePill(false); }); });
    rng.addEventListener("change", function () { updateUiPref("SCALE", rng.value); });
    var rhue = $("rngHue");
    rhue.addEventListener("input", function () {   // live preview while the slider moves, saved on release
      uiState.SEED = "custom"; uiState.SEED_HUE = rhue.value;
      if (uiState.ACCENT_SOURCE !== "monet") uiState.ACCENT_SOURCE = "monet";
      applyTheme(); renderSettingsSegments();
    });
    rhue.addEventListener("change", function () { updateUiPref("SEED_HUE", rhue.value); });
    $("resetBtn").addEventListener("click", resetAppearance);

    initScrollChrome();
    initSwipe();
    initSheet();
    initLens();
    initLensFilter();
    window.addEventListener("resize", function () { movePill(false); });
    requestAnimationFrame(function () { movePill(false); });

    loadUiConf().then(function () { movePill(false); });
    loadConf().then(loadStatus);
  }
  document.addEventListener("DOMContentLoaded", init);
})();
