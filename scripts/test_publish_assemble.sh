#!/usr/bin/env bash
# Shape of job `assemble` in publish.yml. Usage: test_publish_assemble.sh [WORKFLOW.yml]  (default .github/workflows/publish.yml)
# Rules: assemble needs sign and carry-crates, has exactly permissions contents: read + actions: read, no secrets, no environment, no checkout, only actions/* uses; it is the ONLY job with
# upload-pages-artifact; deploy is deploy-pages alone and the only job with id-token; job recheck-crates (contents: read) re-checks the live crates/ right before it; the workflow holds the pages group for a deploy run; sign has none; rpm-index-gate and deploy need assemble; every `uses:` of the workflow is pinned by a full 40-hex sha; the inputs
# crates_run_id (string, default "") and with_crates (boolean, default false) exist; the crates steps run only with with_crates; the Pages upload runs only with deploy.
# It also RUNS the verify step of assemble on fixtures (good tree with and without MANIFEST.sha256; extra/missing .crate, wrong cksum, extra/missing/wrong index file,
# bad paths, symlink, existing site/crates must be red). Fixtures live in a Python temporary directory below the current directory (never /tmp).
# Honest limit: this protects against MISTAKES in the shape, not against someone who can change the workflow and this test.
set -euo pipefail
wf=${1:-.github/workflows/publish.yml}
exec python3 -I - "$wf" <<'PY'
import re, sys, yaml
w = yaml.safe_load(open(sys.argv[1]))
errs = []
def bad(m): errs.append(m)
jobs = w["jobs"]
on = w.get(True, w.get("on"))  # PyYAML reads the key `on` as True
inp = on["workflow_dispatch"]["inputs"]
if inp.get("crates_run_id", {}).get("type") != "string" or inp["crates_run_id"].get("default") != "":
    bad("input crates_run_id must be a string with default \"\"")
if inp.get("with_crates", {}).get("type") != "boolean" or inp["with_crates"].get("default") is not False:
    bad("input with_crates must be a boolean with default false (the false path is the default)")
a = jobs.get("assemble")
if a is None:
    bad("job assemble is missing")
else:
    if a.get("permissions") != {"contents": "read", "actions": "read"}:
        bad("assemble permissions must be exactly contents: read and actions: read, got %r" % (a.get("permissions"),))
    if "environment" in a: bad("assemble must have no environment")
    if "secrets" in yaml.dump(a): bad("assemble mentions secrets")
    if a.get("needs") != ["sign", "carry-crates"]: bad("assemble must need exactly sign and carry-crates")
    for s in a["steps"]:
        u = s.get("uses", "")
        if "checkout" in u: bad("assemble must not check out code")
        if u and not u.startswith("actions/"): bad("assemble uses a non-actions step: " + u)
        if "crates" in (s.get("name", "") + str(s.get("with", ""))) and "inputs.with_crates" not in str(s.get("if", "")):
            bad("crates step without `if: inputs.with_crates`: " + s.get("name", ""))
        if "upload-pages-artifact" in u and "inputs.deploy" not in str(s.get("if", "")):
            bad("pages upload must run only with inputs.deploy")
    if a.get("env", {}).get("CRATES_SOURCE_REPO") != "FreeSynergy-Net/fs-tool-release": bad("data block CRATES_SOURCE_REPO of assemble is missing or changed")
    dl = [s for s in a["steps"] if s.get("with", {}).get("name") == "crates-site"]
    if len(dl) != 1 or dl[0]["with"].get("repository") != "${{ env.CRATES_SOURCE_REPO }}" or not dl[0]["with"].get("run-id"):
        bad("assemble needs exactly one crates-site download from FreeSynergy-Net/fs-tool-release with run-id")
pages = [j for j, d in jobs.items() for s in d.get("steps", []) if "upload-pages-artifact" in s.get("uses", "")]
if pages != ["assemble"]: bad("upload-pages-artifact must be used by assemble only, found in %r" % (pages,))
def needs(j):
    n = jobs[j].get("needs", [])
    return [n] if isinstance(n, str) else n
for j in ("rpm-index-gate", "deploy"):
    if "assemble" not in needs(j): bad(j + " must need assemble")
if "rpm-index-gate" not in needs("deploy"): bad("deploy must keep rpm-index-gate in needs")
# the race guard: deploy is deploy-pages alone (the only job with id-token), recheck-crates runs right before it in the same workflow-level pages group
dp = jobs["deploy"]
if len(dp.get("steps", [])) != 1 or not str(dp["steps"][0].get("uses", "")).startswith("actions/deploy-pages@") or "run" in dp["steps"][0]:
    bad("deploy must be exactly one deploy-pages step (no checkout, no run step)")
if "concurrency" in dp: bad("deploy must not have its own concurrency group (the workflow holds the pages group)")
cc = str((w.get("concurrency") or {}).get("group", ""))
if "'pages'" not in cc or "inputs.deploy" not in cc or (w.get("concurrency") or {}).get("cancel-in-progress") is not False:
    bad("the workflow must hold the concurrency group pages for a deploy run (without cancel), got %r" % (w.get("concurrency"),))
for j, d in jobs.items():
    if j != "deploy" and "id-token" in str(d.get("permissions")): bad("job %s holds id-token (only deploy may)" % j)
if "recheck-crates" not in needs("deploy"): bad("deploy must need recheck-crates")
rcj = jobs.get("recheck-crates")
if rcj is None: bad("job recheck-crates is missing")
else:
    if rcj.get("permissions") != {"contents": "read"}: bad("recheck-crates permissions must be exactly contents: read, got %r" % (rcj.get("permissions"),))
    if "environment" in rcj or "secrets" in yaml.dump(rcj): bad("recheck-crates must have no environment and no secrets")
    if sorted(needs("recheck-crates")) != ["carry-crates", "rpm-index-gate"]: bad("recheck-crates must need carry-crates and rpm-index-gate")
    runs_ = [s.get("run", "") for s in rcj.get("steps", [])]
    if not any("scripts/recheck-live-crates.sh" in r_ and "needs.carry-crates.outputs" in yaml.dump(rcj) for r_ in runs_): bad("recheck-crates must run scripts/recheck-live-crates.sh with the outputs of carry-crates")
    if rcj["steps"][-1].get("if") != "${{ !inputs.with_crates }}": bad("the re-check step must be the last step and run without with_crates")
for jn, d in jobs.items():
    for s in d.get("steps", []):
        u = s.get("uses")
        if u and not re.fullmatch(r"[\w.-]+/[\w./-]+@[0-9a-f]{40}", u): bad("%s: uses not pinned by a full sha: %s" % (jn, u))
if errs:
    print("\n".join("error: " + e for e in errs)); sys.exit(1)
# ---- behaviour of the verify step ----
import hashlib, json, os, subprocess, tempfile
vs = [s for s in jobs["assemble"]["steps"] if s.get("name", "").startswith("Verify crates-site")]
rs = [s for s in jobs["assemble"]["steps"] if s.get("name", "").startswith("Crates run id")]
if len(rs) != 1: print("error: assemble needs exactly one Crates run id step"); sys.exit(1)
if len(vs) != 1: print("error: assemble needs exactly one Verify crates-site step"); sys.exit(1)
script = vs[0]["run"]
H = lambda b: hashlib.sha256(b).hexdigest()
def build(root, manifest=True):
    os.makedirs(root + "/crates-in/fs/-l", exist_ok=True); os.makedirs(root + "/crates-in/crates/fs-lib", exist_ok=True); os.makedirs(root + "/site")
    crate = b"crate-bytes"
    idx = json.dumps({"name": "fs-lib", "vers": "1.0.0", "cksum": H(crate)}) + "\n"
    files = {"config.json": b"{}", "fs/-l/fs-lib": idx.encode()}
    for k, v in files.items():
        os.makedirs(os.path.dirname(root + "/crates-in/" + k), exist_ok=True); open(root + "/crates-in/" + k, "wb").write(v)
    open(root + "/crates-in/crates/fs-lib/fs-lib-1.0.0.crate", "wb").write(crate)
    if manifest:
        open(root + "/crates-in/MANIFEST.sha256", "w").write("".join("%s  %s\n" % (H(v), k) for k, v in files.items()))
def run(mutate, manifest=True):
    with tempfile.TemporaryDirectory(dir=os.getcwd()) as root:
        build(root, manifest); mutate(root + "/crates-in", root)
        os.makedirs(root + "/rt")
        r = subprocess.run(["bash", "-e", "-c", script], cwd=root, capture_output=True, text=True, env={"PATH": os.environ["PATH"], "RUNNER_TEMP": root + "/rt"})
        return r.returncode, (r.stdout + r.stderr).strip().splitlines()[-1:], os.path.isdir(root + "/site/crates")
def w(path, data, mode="wb"):
    os.makedirs(os.path.dirname(path), exist_ok=True); open(path, mode).write(data)
def idxline(name, vers, ck): return (json.dumps({"name": name, "vers": vers, "cksum": ck}) + "\n").encode()
cases = [
  ("good, manifest present", lambda c, r: None, True, 0),
  ("good, manifest absent (row cksums only)", lambda c, r: os.unlink(c + "/MANIFEST.sha256"), True, 0),
  (".crate at the root-level <name>/ instead of crates/<name>/", lambda c, r: os.renames(c + "/crates/fs-lib/fs-lib-1.0.0.crate", c + "/fs-lib/fs-lib-1.0.0.crate"), True, 1),
  ("extra .crate", lambda c, r: w(c + "/crates/fs-lib/fs-lib-2.0.0.crate", b"x"), True, 1),
  ("missing .crate", lambda c, r: os.unlink(c + "/crates/fs-lib/fs-lib-1.0.0.crate"), True, 1),
  ("wrong cksum (crate bytes changed)", lambda c, r: w(c + "/crates/fs-lib/fs-lib-1.0.0.crate", b"other"), True, 1),
  ("wrong cksum in the row, manifest absent", lambda c, r: (os.unlink(c + "/MANIFEST.sha256"), w(c + "/fs/-l/fs-lib", idxline("fs-lib", "1.0.0", "0" * 64))), True, 1),
  ("extra non-.crate file, manifest present", lambda c, r: w(c + "/extra", b"x"), True, 1),
  ("extra non-index file, manifest absent", lambda c, r: (os.unlink(c + "/MANIFEST.sha256"), w(c + "/evil.sh", b"x")), True, 1),
  ("index file at a wrong layout path, manifest absent", lambda c, r: (os.unlink(c + "/MANIFEST.sha256"), os.rename(c + "/fs/-l/fs-lib", c + "/fs-lib-index")), True, 1),
  ("index file changed, manifest present", lambda c, r: w(c + "/fs/-l/fs-lib", b"\n", "ab"), True, 1),
  ("index file missing, manifest present", lambda c, r: (os.unlink(c + "/fs/-l/fs-lib")), True, 1),
  ("manifest lists a .crate", lambda c, r: w(c + "/MANIFEST.sha256", H(b"crate-bytes") + "  crates/fs-lib/fs-lib-1.0.0.crate\n", "a"), True, 1),
  ("manifest path with ..", lambda c, r: w(c + "/MANIFEST.sha256", H(b"x") + "  ../x\n", "a"), True, 1),
  ("symlink", lambda c, r: os.symlink("config.json", c + "/ln"), True, 1),
  ("site/crates already exists", lambda c, r: os.mkdir(r + "/site/crates"), True, 1),
]
bad_cases = []
for name, mut, man, want in cases:
    rc, last, made = run(mut)
    ok = (rc == 0) == (want == 0)
    print(("PASS" if ok else "FAIL") + ": verify step %s (exit %d) %s" % (name, rc, " ".join(last)))
    if not ok: bad_cases.append(name)
# size bound and uppercase rows: the constants are data at the top of the step, so a small bound is set on a copy of the script
script_small = script.replace("MAX_FILES = 20000", "MAX_FILES = 2")
script_tiny = script.replace("MAX_BYTES = 2 * 1024 ** 3", "MAX_BYTES = 10")
def run_script(sc, mutate):
    global script
    old, script = script, sc
    try: return run(mutate)
    finally: script = old
def upper(c, r):
    os.unlink(c + "/MANIFEST.sha256"); w(c + "/fs/-l/fs-lib", idxline("Fs-Lib", "1.0.0", H(b"crate-bytes")))
for name, sc, mut, want in [
    ("too many files (MAX_FILES lowered to 2)", script_small, lambda c, r: None, 1),
    ("too many bytes (MAX_BYTES lowered to 10)", script_tiny, lambda c, r: None, 1),
    ("uppercase letters in an index row name", script, upper, 1)]:
    rc, last, made = run_script(sc, mut)
    ok = (rc == 0) == (want == 0) and (not name.startswith("uppercase") or "uppercase" in " ".join(last))
    print(("PASS" if ok else "FAIL") + ": verify step %s (exit %d) %s" % (name, rc, " ".join(last)))
    if not ok: bad_cases.append(name)
# the run check: the REAL step script, with a fake `gh` that prints a fixture
GOOD = {"name": "index-nightly", "path": ".github/workflows/index-nightly.yml", "conclusion": "success", "head_branch": "main", "event": "schedule",
        "head_repository": {"full_name": "FreeSynergy-Net/fs-tool-release"}, "repository": {"full_name": "FreeSynergy-Net/fs-tool-release"}}
def without(d, *path):
    d = json.loads(json.dumps(d)); t = d
    for k in path[:-1]: t = t[k]
    del t[path[-1]]; return d
def setv(d, v, *path):
    d = json.loads(json.dumps(d)); t = d
    for k in path[:-1]: t = t[k]
    t[path[-1]] = v; return d
runs = [("good run (schedule)", GOOD, 0), ("good run (workflow_dispatch)", setv(GOOD, "workflow_dispatch", "event"), 0),
  ("wrong path", setv(GOOD, ".github/workflows/evil.yml", "path"), 1), ("event pull_request", setv(GOOD, "pull_request", "event"), 1),
  ("event push", setv(GOOD, "push", "event"), 1),
  ("fork head_repository (pull_request from a fork branch main)", setv(setv(GOOD, "pull_request", "event"), "evil/fs-tool-release", "head_repository", "full_name"), 1),
  ("fork head_repository only", setv(GOOD, "evil/fs-tool-release", "head_repository", "full_name"), 1),
  ("wrong repository", setv(GOOD, "evil/fs-tool-release", "repository", "full_name"), 1),
  ("wrong branch", setv(GOOD, "feature", "head_branch"), 1), ("wrong name", setv(GOOD, "other", "name"), 1),
  ("not success", setv(GOOD, "failure", "conclusion"), 1), ("conclusion null (running)", setv(GOOD, None, "conclusion"), 1),
  ("missing path", without(GOOD, "path"), 1), ("missing event", without(GOOD, "event"), 1),
  ("missing head_repository", without(GOOD, "head_repository"), 1), ("missing repository", without(GOOD, "repository"), 1),
  ("head_repository null (deleted fork)", setv(GOOD, None, "head_repository"), 1), ("not JSON", "not json", 1), ("JSON list", [GOOD], 1)]
a_env = dict(jobs["assemble"]["env"])
for name, meta, want in runs:
    with tempfile.TemporaryDirectory(dir=os.getcwd()) as root:
        os.makedirs(root + "/bin"); os.makedirs(root + "/rt")
        open(root + "/meta.json", "w").write(meta if isinstance(meta, str) else json.dumps(meta))
        open(root + "/bin/gh", "w").write("#!/bin/sh\ncat '%s/meta.json'\n" % root); os.chmod(root + "/bin/gh", 0o755)
        env = dict(a_env, PATH=root + "/bin:" + os.environ["PATH"], RUNNER_TEMP=root + "/rt", CRATES_RUN_ID="123", GH_TOKEN="x")
        r = subprocess.run(["bash", "-e", "-c", rs[0]["run"]], capture_output=True, text=True, env=env)
        ok = (r.returncode == 0) == (want == 0)
        print(("PASS" if ok else "FAIL") + ": run check %s (exit %d) %s" % (name, r.returncode, " ".join((r.stdout + r.stderr).strip().splitlines()[-1:])[:150]))
        if not ok: bad_cases.append("run check " + name)
if bad_cases: print("FAILED: " + "; ".join(bad_cases)); sys.exit(1)
print("ok: assemble is the only Pages uploader, no secrets, exact permissions, gate and deploy need it, all uses pinned, with_crates defaults to false")
PY
