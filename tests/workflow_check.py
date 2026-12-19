"""Runs the Python snippets embedded in .github/workflows/hypergsm.yml against this repository, so a workflow
mistake is found here and not on a release day. Usage: python3 tests/workflow_check.py REPO_ROOT"""
import json, os, re, shutil, subprocess, sys, tempfile
try:
    import yaml
except ImportError:
    print("SKIP pyyaml not installed"); sys.exit(0)

root = sys.argv[1]
wf = yaml.safe_load(open(os.path.join(root, ".github/workflows/hypergsm.yml"), encoding="utf-8"))
steps = {s["name"]: s for s in wf["jobs"]["build"]["steps"]}
fails = []
def ok(c, m):
    if not c: fails.append(m)

def snippets(name):
    out = []
    for m in re.finditer(r"<<'PY'\n(.*?)\n\s*PY\b", steps[name]["run"], re.S):
        out.append(m.group(1))
    return out

def run_py(code, args=(), env=None, cwd=root):
    e = dict(os.environ); e.update(env or {})
    return subprocess.run([sys.executable, "-"] + list(args), input=code, text=True, capture_output=True, cwd=cwd, env=e)

meta = snippets("Validate metadata")[0]
def meta_run(version, tag, files=None, prop_extra=""):
    d = tempfile.mkdtemp()
    shutil.copy(os.path.join(root, "module.prop"), d); shutil.copy(os.path.join(root, "update.json"), d)
    if files:
        for k, v in files.items(): open(os.path.join(d, k), "w").write(v)
    out = os.path.join(d, "out.txt")
    r = run_py(meta, env={"EVENT_NAME": "push", "REF_NAME": tag, "GITHUB_OUTPUT": out}, cwd=d)
    return r, (open(out).read() if os.path.exists(out) else "")

props = dict(l.split("=", 1) for l in open(os.path.join(root, "module.prop"), encoding="utf-8").read().splitlines() if "=" in l)
ver = props["version"]
# 1. the real repository, tagged correctly
r, out = meta_run(ver, ver); ok(r.returncode == 0, "metadata check fails for the current version: " + r.stderr[-200:])
pre = bool(re.search(r"-(dev|alpha|beta|rc)", ver)); ok(("prerelease=" + ("true" if pre else "false")) in out, "prerelease flag output")
# 2. a tag that does not match the version
r, _ = meta_run(ver, "v9.9.9"); ok(r.returncode != 0, "a mismatching tag must fail")
# 3. a pre-release carrying updateJson must fail; a stable one with a mismatching update.json must fail; a matching one passes
r, _ = meta_run("x", ver, files={"module.prop": "id=hypergsm\nversion=v2.0-beta.1\nversionCode=200\nupdateJson=https://x\n"}); ok(r.returncode != 0, "pre-release with updateJson must fail")
good = {"module.prop": "id=hypergsm\nversion=v2.0\nversionCode=200\nupdateJson=https://x\n",
        "update.json": json.dumps({"version": "v2.0", "versionCode": 200, "zipUrl": "https://github.com/sandtomatowich-hubexe/HyperGSM/releases/download/v2.0/HyperGSM-v2.0.zip"})}
r, _ = meta_run("v2.0", "v2.0", files=good); ok(r.returncode == 0, "a consistent stable release must pass: " + r.stderr[-200:])
bad = dict(good); bad["update.json"] = good["update.json"].replace('"v2.0"', '"v1.9"', 1)
r, _ = meta_run("v2.0", "v2.0", files=bad); ok(r.returncode != 0, "stable release with a stale update.json must fail")

# 4. Telegram message: builds, is a pre-release label, and stays well under message limits
tg = snippets("Send Rich Release to Telegram")[0]
r = run_py(tg, args=[ver, ver, "true" if pre else "false"], env={})
ok(r.returncode == 0, "telegram message fails to build: " + r.stderr[-300:])
if r.returncode == 0:
    payload = json.loads(r.stdout); ok(len(payload["html"]) < 3800, "telegram message is too long: %d" % len(payload["html"]))
    ok(("Pre-release" in payload["html"]) == pre, "telegram channel label")
# 5. release notes: the file for the tag exists, or the changelog has its section
notes = os.path.join(root, "docs/release-notes", ver + ".md")
ok(os.path.exists(notes) or re.search(rf"^## {re.escape(ver)}\s*$", open(os.path.join(root, "CHANGELOG.md"), encoding="utf-8").read(), re.M), "no release notes for " + ver)
# 6. the build step uses the shared script and the release step flags pre-releases
ok("tools/build-zip.sh" in steps["Build Flashable ZIP"]["run"], "build step must use tools/build-zip.sh")
ok("--prerelease" in steps["Create GitHub Release"]["run"], "release step must pass --prerelease")
ok("bash tests/run.sh" in steps["Run tests"]["run"], "tests must gate the release")
print("workflow: " + ("%d problem(s): %s" % (len(fails), "; ".join(fails)) if fails else "all checks passed"))
sys.exit(1 if fails else 0)
