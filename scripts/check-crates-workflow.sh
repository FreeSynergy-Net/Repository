#!/usr/bin/env bash
# Shape of the crates-only deploy workflow (check.yml). Usage: check-crates-workflow.sh [CRATES.yml [PUBLISH.yml]]
# Rules: trigger workflow_dispatch only, with the inputs crates_run_id, key_ref, crates_artifact and dry_run (boolean, default TRUE); top permissions exactly
# contents: read; NO `secrets.` and NO `environment:` anywhere; jobs exactly fetch-signed, fetch-crates, assemble, deploy with exactly their permissions;
# id-token: write and pages: write only in deploy, and deploy is `deploy-pages` ALONE (one step, no checkout, no run step); assemble (the job that runs the repo's
# scripts over downloaded data) has contents: read only and is the only job with upload-pages-artifact; every `uses:` pinned by a full 40-hex sha; the WORKFLOW
# holds the concurrency group `pages` without cancel (no job-level group), so the unchanged check and the deploy are not split by another deploy; deploy needs
# assemble and runs only on main and only without dry_run; the Pages upload carries exactly `if: ${{ !inputs.dry_run }}` (the dry-run artifact
# `if: ${{ inputs.dry_run }}`); the inputs are validated; the run check and the data block are the same as in publish.yml; the test-only switches
# (FS_FETCH_SITE_TEST_HTTP, FS_TEST_MUTANT) appear in no workflow.
# Threat model (honest): this protects against MISTAKES, not against someone who can change the workflow and this check.
set -euo pipefail
here=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
wf=${1:-$here/../.github/workflows/crates.yml}; pub=${2:-$(dirname "$wf")/publish.yml}
exec python3 -I - "$wf" "$pub" <<'PY'
import glob, hashlib, os, re, sys, yaml
wf, pub = sys.argv[1], sys.argv[2]
text = open(wf).read()
w, p = yaml.safe_load(text), yaml.safe_load(open(pub))
errs = []
def bad(m): errs.append(m)
on = w.get(True, w.get("on"))
if not isinstance(on, dict) or list(on) != ["workflow_dispatch"]: bad("trigger must be workflow_dispatch only, got %r" % (on,))
inp = ((on or {}).get("workflow_dispatch") or {}).get("inputs") or {}
if set(inp) != {"crates_run_id", "key_ref", "crates_artifact", "dry_run"}: bad("inputs must be exactly crates_run_id, key_ref, crates_artifact, dry_run, got %r" % sorted(inp))
for k in ("crates_run_id", "key_ref"):
    if inp.get(k, {}).get("type") != "string" or inp.get(k, {}).get("required") is not True: bad("input %s must be a required string" % k)
if inp.get("crates_artifact", {}).get("default") != "crates-site": bad("input crates_artifact must default to crates-site")
if inp.get("dry_run", {}).get("type") != "boolean" or inp.get("dry_run", {}).get("default") is not True: bad("input dry_run must be a boolean with default true")
if w.get("permissions") != {"contents": "read"}: bad("top permissions must be exactly contents: read, got %r" % (w.get("permissions"),))
for i, line in enumerate(text.splitlines(), 1):
    if re.search(r"\bsecrets\s*(\.\s*\w|\[)|\$\{\{[^}]*\bsecrets\b|\bsecrets\s*:", line): bad("line %d names secrets: %s" % (i, line.strip()))
    if re.match(r"\s*(-\s+)?environment\s*:", line): bad("line %d has an environment: %s" % (i, line.strip()))
    if re.search(r"apt-signing|GPG_", line): bad("line %d names the signing environment or key: %s" % (i, line.strip()))
jobs = w.get("jobs") or {}
want_perm = {"fetch-signed": {"contents": "read"}, "fetch-crates": {"contents": "read", "actions": "read", "attestations": "read"},
             "assemble": {"contents": "read"}, "deploy": {"pages": "write", "id-token": "write"}}
if set(jobs) != set(want_perm): bad("jobs must be exactly %s, got %r" % (sorted(want_perm), sorted(jobs)))
for j, d in jobs.items():
    if "environment" in d: bad("job %s has an environment" % j)
    if "uses" in d: bad("job %s calls a reusable workflow" % j)
    if "concurrency" in d: bad("job %s has its own concurrency group (the workflow holds the group)" % j)
    if d.get("permissions") != want_perm.get(j): bad("job %s permissions must be %r, got %r" % (j, want_perm.get(j), d.get("permissions")))
    if j != "deploy" and "id-token" in str(d.get("permissions")): bad("job %s holds id-token (only deploy may)" % j)
    for s in d.get("steps", []):
        u = s.get("uses")
        if u and not re.fullmatch(r"[\w.-]+/[\w./-]+@[0-9a-f]{40}", u): bad("%s: uses not pinned by a full 40-hex sha: %s" % (j, u))
        if u and not u.startswith("actions/"): bad("%s: only actions/* may be used: %s" % (j, u))
        if j != "deploy" and u and re.search(r"deploy-pages", u): bad("%s uses %s (only deploy may)" % (j, u))
        if j != "assemble" and u and re.search(r"upload-pages-artifact", u): bad("%s uses %s (only assemble may)" % (j, u))
if (w.get("concurrency") or {}) != {"group": "pages", "cancel-in-progress": False}: bad("the workflow must hold concurrency group pages with cancel-in-progress false, got %r" % (w.get("concurrency"),))
dep = jobs.get("deploy") or {}
dsteps = dep.get("steps") or []
if len(dsteps) != 1 or not str(dsteps[0].get("uses", "")).startswith("actions/deploy-pages@") or set(dsteps[0]) - {"id", "uses", "name"}:
    bad("deploy must be exactly one deploy-pages step (no checkout, no run step, no with, no if), got %r" % (dsteps,))
if dep.get("needs") not in (["assemble"], "assemble"): bad("deploy must need exactly assemble")
if "github.ref == 'refs/heads/main'" not in str(dep.get("if", "")): bad("deploy must run only on main")
if "!inputs.dry_run" not in str(dep.get("if", "")): bad("deploy must run only without dry_run: its job condition must carry !inputs.dry_run")
asm = jobs.get("assemble") or {}
if sorted(asm.get("needs") or []) != ["fetch-crates", "fetch-signed"]: bad("assemble must need fetch-signed and fetch-crates")
if "github.ref == 'refs/heads/main'" not in str(asm.get("if", "")): bad("assemble must run only on main")
pages = [s for s in asm.get("steps", []) if re.search(r"upload-pages-artifact", s.get("uses", ""))]
if len(pages) != 1: bad("assemble must have exactly one upload-pages-artifact step")
for s in pages:
    if s.get("if") != "${{ !inputs.dry_run }}": bad("%s must carry exactly `if: ${{ !inputs.dry_run }}`, got %r" % (s.get("uses"), s.get("if")))
dry = [s for s in asm.get("steps", []) if "upload-artifact@" in s.get("uses", "")]
if len(dry) != 1 or dry[0].get("if") != "${{ inputs.dry_run }}": bad("assemble must have exactly one ordinary upload with `if: ${{ inputs.dry_run }}`")
if not any("--check-unchanged" in s.get("run", "") for s in asm.get("steps", [])): bad("assemble must run the unchanged check of the live signed roots")
runs = "\n".join(s.get("run", "") for d in jobs.values() for s in d.get("steps", []))
if "[[ ${CRATES_RUN_ID:-} =~ ^[0-9]+$ ]]" not in open(os.path.join(os.path.dirname(wf), "..", "..", "scripts", "check-crates-run.sh")).read(): bad("crates_run_id is not validated as digits only in scripts/check-crates-run.sh")
if "[[ $KEY_REF =~ ^[0-9a-f]{40}$ ]]" not in runs: bad("key_ref is not validated as a full sha")
pa = p["jobs"]["assemble"]
fc = jobs.get("fetch-crates") or {}
if not any(st.get("run", "").strip() == "scripts/check-crates-run.sh" for st in fc.get("steps", [])): bad("fetch-crates must run the run check as scripts/check-crates-run.sh (one implementation, no inline copy)")
if any("<<'PY'" in st.get("run", "") for st in fc.get("steps", [])): bad("fetch-crates carries an inline copy of the run check")
# publish.yml job assemble has no checkout by design, so it keeps an inline copy of the run check until the crates part of publish.yml is removed (R4/R5 card). The copy is pinned: any edit is red.
PINNED_ASSEMBLY_COPY = "8bac5d07dec7261d5dad92f689538266059d5b69571bfa869355e358ec849ff3"
copies = [m.group(1) for st in pa.get("steps", []) for m in [re.search(r"<<'PY'\n(.*?)\nPY\n", st.get("run", ""), re.S)] if m and "check-run.py" in st.get("run", "")]
if len(copies) != 1 or hashlib.sha256(copies[0].encode()).hexdigest() != PINNED_ASSEMBLY_COPY: bad("the inline run check of publish.yml (job assemble) changed: change scripts/check-crates-run.sh and remove this copy instead")
if (jobs.get("fetch-crates") or {}).get("env") != pa.get("env"): bad("the data block of fetch-crates differs from the one of publish.yml (job assemble)")
for k in ("KEY_FPR", "BASE_URL", "PAGES_URL"):
    if (w.get("env") or {}).get(k) != p["env"].get(k): bad("env %s differs from publish.yml" % k)
for f in sorted(glob.glob(os.path.join(os.path.dirname(wf), "*.y*ml"))):
    if re.search(r"FS_FETCH_SITE_TEST_HTTP|FS_TEST_MUTANT", open(f).read()): bad("%s names a test-only switch" % os.path.basename(f))
if errs:
    print("\n".join("error: " + e for e in errs)); sys.exit(1)
print("ok: crates workflow: workflow_dispatch only, no secrets, no environment, exact permissions, all uses pinned, assemble without id-token, deploy-pages alone, workflow-level pages group, deploy only on main and only without dry_run")
PY
