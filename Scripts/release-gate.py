#!/usr/bin/env python3
"""TestFlight gate: the commit being uploaded must have passed CI's full regression.

Finds the newest successful CI run on main whose `full-regression` job passed. Allowed: that very
commit, or a later one whose changes since then are documentation only (CI skips those). Anything
else fails, so a build that was only partly tested (targeted run, failure, cancelled) never ships.

  release-gate.py <sha>          (GITHUB_REPOSITORY and GH_TOKEN from the workflow)
"""
import json, os, re, subprocess, sys, urllib.request

API = "https://api.github.com/repos/" + os.environ["GITHUB_REPOSITORY"]
# Files that never change the app: docs, and the release tooling itself (TestFlight workflow, this
# gate, the signing helper). CI skips the same paths.
DOCS = re.compile(r"^(docs/.*|.*\.md|\.github/workflows/testflight\.yml|Scripts/release-gate\.py"
                  r"|Scripts/make-ci-signing-cert\.ps1)$")


def get(path):
    req = urllib.request.Request(API + path, headers={
        "Authorization": "Bearer " + os.environ["GH_TOKEN"], "Accept": "application/vnd.github+json"})
    with urllib.request.urlopen(req, timeout=30) as r:
        return json.load(r)


def main():
    target = sys.argv[1]
    runs = get("/actions/workflows/ci.yml/runs?branch=main&status=success&per_page=40")["workflow_runs"]
    for run in runs:
        jobs = get(f"/actions/runs/{run['id']}/jobs?per_page=50")["jobs"]
        if not any(j["name"] == "full-regression" and j["conclusion"] == "success" for j in jobs):
            continue
        tested = run["head_sha"]
        print(f"Full regression passed: CI run #{run['run_number']} on {tested[:7]}")
        if tested == target:
            return
        if subprocess.run(["git", "merge-base", "--is-ancestor", tested, target]).returncode != 0:
            continue  # not an ancestor of the commit being uploaded
        changed = subprocess.run(["git", "diff", "--name-only", tested, target],
                                 capture_output=True, text=True, check=True).stdout.split()
        code = [f for f in changed if not DOCS.match(f)]
        if not code:
            print(f"{target[:7]} adds documentation only since then: allowed")
            return
        sys.exit("::error::Code changed after the last full regression (" + ", ".join(code[:10]) +
                 "). Run CI on this commit first.")
    sys.exit("::error::No full-regression CI run found for this commit. Run CI first.")


if __name__ == "__main__":
    main()
