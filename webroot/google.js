// HyperGSM WebUI: Google Services Manager page
"use strict";
(function () {
  var HG = window.HG;
  var $ = HG.$;
  var CTL = "sh " + HG.MODDIR + "/google/gctl.sh";

  var profiles = [];          // [{id,title,desc,ids:[...]}] plus a synthetic "none"
  var pkgs = [];              // rows from "gctl list"
  var info = {};
  var current = "";           // profile currently deployed
  var selected = "";          // profile picked in the list
  var job = {};
  var pollTimer = null;
  var busyStart = false;

  function parseKv(text) {
    var o = {};
    text.split("\n").forEach(function (l) { var i = l.indexOf("="); if (i > 0) o[l.slice(0, i)] = l.slice(i + 1); });
    return o;
  }
  function rows(text, tag) {
    return text.split("\n").filter(function (l) { return l.indexOf(tag + "|") === 0; })
      .map(function (l) { return l.split("|"); });
  }
  function nameOf(id) {
    for (var i = 0; i < pkgs.length; i++) if (pkgs[i][1] === id) return pkgs[i][2];
    return id;
  }
  function el(tag, cls, text) {
    var e = document.createElement(tag);
    if (cls) e.className = cls;
    if (text !== undefined) e.textContent = text;
    return e;
  }
  // ---- data ---------------------------------------------------------------
  async function loadStatic() {
    var r = await HG.exec(CTL + " profiles");
    profiles = rows(r.stdout, "PROFILE").map(function (p) {
      return { id: p[1], title: p[2], desc: p[3], ids: (p[4] || "").split(",").filter(Boolean) };
    });
    var i = await HG.exec(CTL + " info");
    info = parseKv(i.stdout);
  }
  async function loadList() {
    var r = await HG.exec(CTL + " list", 30000);
    pkgs = rows(r.stdout, "PKG");
    $("gPkgNote").textContent = pkgs.length ? "Installed and available builds. Core packages are removed by choosing None." : "Package list unavailable.";
  }
  async function loadStatus() {
    var r = await HG.exec(CTL + " status");
    job = parseKv(r.stdout);
    current = job.PROFILE || "";
    return job;
  }

  // ---- rendering ----------------------------------------------------------
  function renderBanners() {
    var b = $("gBanners");
    b.innerHTML = "";
    if (job.QUARANTINE) {
      var q = el("div", "banner bad");
      var t = el("span"); t.appendChild(el("b", null, "Deployment rolled back. ")); t.appendChild(document.createTextNode(job.QUARANTINE));
      q.appendChild(t);
      var rb = el("button", "secondary-btn", "Reset and start over");
      rb.addEventListener("click", function () { HG.confirm("Reset and start over?", "All deployed Google packages are removed and the rollback state is cleared.", function () { start("reset", ""); }, "Reset"); });
      q.appendChild(rb);
      b.appendChild(q);
    }
    if (job.PENDING_REBOOT === "1" && !job.QUARANTINE) {
      var p = el("div", "banner");
      var t2 = el("span"); t2.appendChild(el("b", null, "Reboot required. ")); t2.appendChild(document.createTextNode("Changes take effect after a restart. If the boot fails twice, HyperGSM disables the new packages automatically."));
      p.appendChild(t2);
      var bb = el("button", "secondary-btn", "Reboot now");
      bb.addEventListener("click", function () { HG.confirm("Reboot now?", "The device restarts immediately. If the boot fails twice, HyperGSM disables the new packages automatically.", function () { HG.logInfo("Reboot requested"); HG.exec(CTL + " reboot"); }, "Reboot"); });
      p.appendChild(bb);
      b.appendChild(p);
    }
    if (info.DOWNLOADER === "none" && info.IMPORT_FILES === "0") {
      var d = el("div", "banner");
      d.appendChild(el("span", null, "No downloader (curl or wget) was found on this device. Copy the APK files into " + (info.IMPORT_DIR || "/sdcard/HyperGSM/import") + " to install offline."));
      b.appendChild(d);
    }
  }
  function renderProfiles() {
    var list = $("gProfiles");
    list.innerHTML = "";
    var all = [{ id: "none", title: "None", desc: "No Google packages deployed.", ids: [] }].concat(profiles);
    all.forEach(function (p) {
      var row = el("button", "opt" + (p.id === selected ? " active" : ""));
      row.appendChild(el("span", "opt-radio"));
      var body = el("span", "opt-body");
      var title = el("span", "opt-title", p.title);
      if ((p.id === "none" && !current) || p.id === current) title.appendChild(el("span", "opt-tag", "DEPLOYED"));
      body.appendChild(title);
      body.appendChild(el("span", "opt-sub", p.desc));
      if (p.ids.length) body.appendChild(el("span", "opt-sub", p.ids.map(nameOf).join(", ")));
      row.appendChild(body);
      row.addEventListener("click", function () { selected = p.id; renderProfiles(); renderApply(); });
      list.appendChild(row);
    });
  }
  function renderApply() {
    var b = $("gApply");
    var running = job.RUNNING === "1";
    var cur = current || "none";
    var title = selected === "none" ? "None" : (profiles.filter(function (p) { return p.id === selected; })[0] || {}).title || selected;
    var same = selected === cur;
    b.disabled = running || !selected || (same && selected === "none");
    b.textContent = running ? "Working…" : (same ? "Re-check " + title + " (install missing)" : "Apply " + title + " profile");
  }
  function chipFor(r, inProfile) {
    var st = r[5], dvc = r[7];
    if (st === "active") return ["ACTIVE", "good"];
    if (st === "staged") return ["PENDING REBOOT", "warn"];
    if (dvc === "?") return ["STATE UNKNOWN", "warn"];
    if (dvc !== "-" && dvc !== "") return ["ON DEVICE", "dim"];
    if (r[10] !== "-" && r[10] !== "") return ["BLOCKED", "warn"];
    return [inProfile ? "WILL INSTALL" : "NOT INSTALLED", "dim"];
  }
  function renderPkgs() {
    var box = $("gPkgs");
    box.innerHTML = "";
    var sel = profiles.filter(function (p) { return p.id === selected; })[0];
    var inSel = sel ? sel.ids : [];
    pkgs.forEach(function (r) {
      if (r[13] === "config") return;   // support files are not shown as apps
      var id = r[1], core = r[4] === "true", st = r[5], mver = r[6], dvc = r[7], lver = r[8], why = (r[10] === "-" || (dvc !== "-" && dvc !== "" && dvc !== "?")) ? "" : r[10];   // a package already on the device is not "blocked"
      var row = el("div", "pkg");
      var body = el("div", "pkg-body");
      var name = el("div", "pkg-name", r[2]);
      var c = chipFor(r, inSel.indexOf(id) !== -1);
      name.appendChild(el("span", "chip-s " + c[1], c[0]));
      body.appendChild(name);
      var sub = [];
      if (mver !== "-") sub.push("Deployed " + mver);
      if (dvc === "?") sub.push("Installed state unknown (package listing failed)");
      else if (dvc === "present") sub.push("On device (version unknown)");
      else if (dvc !== "-") sub.push("On device (build " + dvc + ")");
      sub.push(lver !== "-" ? "Pinned " + lver : "No deployable build");
      body.appendChild(el("div", "pkg-sub", sub.join("  \u00b7  ")));
      if (why) body.appendChild(el("div", "pkg-sub pkg-why", "Blocked: " + why));
      row.appendChild(body);
      if (st !== "none" && !core) {
        var rm = el("button", "mini-btn danger", "Remove");
        rm.addEventListener("click", function () { HG.confirm("Remove " + r[2] + "?", "It is taken out of the module payload. Your data is not touched. A reboot applies the change.", function () { start("remove", id); }, "Remove"); });
        row.appendChild(rm);
      }
      box.appendChild(row);
    });
  }
  function renderJob() {
    var running = job.RUNNING === "1";
    var status = job.STATUS || "";
    var pct = parseInt(job.PCT || "0", 10) || 0;
    var failed = status === "failed";
    $("gJobTitle").textContent = !status ? "Idle" : (job.ACTION ? job.ACTION.charAt(0).toUpperCase() + job.ACTION.slice(1) : "Job") + " \u00b7 " + status;
    $("gJobPct").textContent = status ? pct + "%" : "";
    $("gBar").style.width = (status ? pct : 0) + "%";
    $("gBar").parentNode.classList.toggle("err", failed);
    $("gJobMsg").textContent = job.MSG || "No job has run yet.";
    $("gCancel").hidden = !running;
    $("gRetry").hidden = !(failed || status === "cancelled") || !job.LASTJOB;
  }
  function renderAll() { renderBanners(); renderProfiles(); renderApply(); renderPkgs(); renderJob(); }

  // ---- jobs ---------------------------------------------------------------
  async function start(action, arg) {
    if (busyStart) return;
    busyStart = true;
    var r = await HG.exec(CTL + " start " + action + " '" + (arg || "") + "'");
    busyStart = false;
    if (r.stdout.indexOf("busy") !== -1) { HG.toast("Another job is running", true); HG.logErr("Google " + action + ": another job is running"); }
    else if (r.errno !== 0) { HG.toast("Could not start the job", true); HG.logErr("Google " + action + " could not start (errno " + r.errno + ")"); }
    else HG.logInfo("Google " + action + (arg ? " " + arg : "") + " started");
    await refresh();
    poll();
  }
  function poll() {
    if (pollTimer) return;
    pollTimer = setInterval(async function () {
      if (document.getElementById("page-google").hidden) { stopPoll(); return; }
      await loadStatus();
      renderBanners(); renderApply(); renderJob();
      if (job.RUNNING !== "1") { stopPoll(); if (job.STATUS === "failed") HG.logErr("Google job failed: " + (job.MSG || "")); else if (job.STATUS === "done") HG.logOk("Google job done: " + (job.MSG || "")); await loadList(); renderAll(); }
    }, 1500);
  }
  function stopPoll() { clearInterval(pollTimer); pollTimer = null; }

  async function refresh() {
    await loadStatus();
    await loadList();
    if (!selected) selected = current || "none";
    renderAll();
  }
  async function show(text) {
    var o = $("gOut"); o.hidden = false; o.textContent = text || "Nothing to show.";
  }

  async function onShow() {
    $("gPkgNote").textContent = "Loading…";
    await loadStatic();
    await refresh();
    if (job.RUNNING === "1") poll();
  }

  function init() {
    HG.onPage.google = onShow;
    $("gApply").addEventListener("click", function () {
      if (!selected) return;
      if (selected === "none") { HG.confirm("Remove all Google packages?", "Everything HyperGSM deployed is taken out of the payload. Apps already on the device before HyperGSM stay as they are. A reboot applies the change.", function () { start("deploy", "none"); }, "Remove all"); return; }
      HG.confirm("Deploy the " + selected + " profile?", "Packages are downloaded, verified and staged. Nothing changes until you reboot, and a failed boot disables the payload.", function () { start("deploy", selected); }, "Deploy");
    });
    $("gCancel").addEventListener("click", function () { HG.exec(CTL + " cancel"); HG.toast("Cancelling"); });
    $("gRetry").addEventListener("click", function () {
      var parts = (job.LASTJOB || "").split(" ");
      if (parts[0]) start(parts[0], parts.slice(1).join(" "));
    });
    $("gUpdate").addEventListener("click", function () { start("update", ""); });
    $("gVerify").addEventListener("click", async function () {
      var r = await HG.exec(CTL + " verify");
      await refresh();
      show(r.stdout.trim() ? r.stdout : "No Google packages are deployed yet.");
    });
    $("gReport").addEventListener("click", async function () {
      var r = await HG.exec(CTL + " report", 30000); show(r.stdout.trim());
    });
    $("gInventory").addEventListener("click", async function () {
      show("Reading the device (read-only)...");
      var r = await HG.exec(CTL + " inventory", 60000); show(r.stdout.trim());
    });
    $("gPlan").addEventListener("click", async function () {
      if (!selected || selected === "none") { show("Pick a profile first. The plan shows what would be installed, kept or blocked. Nothing is changed."); return; }
      show("Planning (nothing is changed)...");
      var r = await HG.exec(CTL + " plan " + selected, 60000);
      show(r.stdout.trim());
    });
    $("gInfoBtn").addEventListener("click", async function () {
      var r = await HG.exec(CTL + " info"); show(r.stdout.trim());
    });
    $("gLogBtn").addEventListener("click", async function () {
      var r = await HG.exec(CTL + " log"); show(r.stdout.trim());
    });
  }
  document.addEventListener("DOMContentLoaded", init);
})();
