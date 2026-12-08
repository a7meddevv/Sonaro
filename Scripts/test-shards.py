#!/usr/bin/env python3
"""Splits the UI tests into balanced CI shards (no test is ever dropped).

  test-shards.py --shards 4 --index 2          -only-testing args for UI shard 2 of 4
  test-shards.py --unit                        -only-testing args for the unit job
  test-shards.py ... --only "A/B/testX,..."   restrict to the named tests (targeted debugging run)
  test-shards.py --shards 4 --check           prints the plan; fails if any test is lost or doubled

Tests are found in the sources (every `func test…` in SonaroUITests), so a new test joins a shard
automatically. Weights are rough minutes measured in CI run 60 (full tours are the longest).
"""
import argparse, pathlib, re, sys

ROOT = pathlib.Path(__file__).resolve().parent.parent
UI_TARGET = "SonaroUITests"
UNIT_TARGETS = ["SonaroTests", "SonaroWidgetSnapshots"]
WEIGHTS = [(r"^testTour", 5.0), (r"^testManyRecordings", 4.0), (r"^testShortTour", 1.5),
           (r"^testFaceID", 3.0), (r"^testStartLatency", 3.0)]


def ui_tests():
    tests = []
    for path in sorted((ROOT / UI_TARGET).glob("*.swift")):
        cls = None
        for line in path.read_text(encoding="utf-8").splitlines():
            m = re.search(r"\bclass\s+(\w+)\s*:", line)
            if m:
                cls = m.group(1)
            m = re.search(r"\bfunc\s+(test\w+)\s*\(", line)
            if m and cls:
                tests.append(f"{UI_TARGET}/{cls}/{m.group(1)}")
    return tests


def weight(test):
    name = test.rsplit("/", 1)[-1]
    return next((w for pattern, w in WEIGHTS if re.search(pattern, name)), 2.0)


def shards(tests, count):
    buckets = [[] for _ in range(count)]
    loads = [0.0] * count
    for test in sorted(tests, key=lambda t: (-weight(t), t)):  # longest first, then fill the lightest
        i = loads.index(min(loads))
        buckets[i].append(test)
        loads[i] += weight(test)
    return buckets, loads


def matches(test, only):
    return any(test == o or test.startswith(o + "/") for o in only)


def emit(tests):
    # Nothing at all for an empty shard: one blank line made CI think there were tests to run, and
    # xcodebuild without -only-testing then ran the whole suite (run 66).
    if tests:
        print("\n".join(f"-only-testing:{t}" for t in tests))


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--shards", type=int, default=4)
    ap.add_argument("--index", type=int)
    ap.add_argument("--unit", action="store_true")
    ap.add_argument("--only", default="")
    ap.add_argument("--check", action="store_true")
    a = ap.parse_args()
    only = [o.strip() for o in re.split(r"[,\s]+", a.only) if o.strip()]

    if a.unit:
        targets = [t for t in UNIT_TARGETS if not only or any(o.split("/")[0] == t for o in only)]
        picked = [o for o in only if o.split("/")[0] in UNIT_TARGETS] or targets
        emit(picked)
        return

    tests = ui_tests()
    if not tests:
        sys.exit("no UI tests found")
    if only:
        tests = [t for t in tests if matches(t, only)]
    buckets, loads = shards(tests, a.shards)
    flat = [t for b in buckets for t in b]
    if sorted(flat) != sorted(tests) or len(set(flat)) != len(flat):
        sys.exit("sharding lost or doubled a test")
    if a.check:
        for i, (b, load) in enumerate(zip(buckets, loads)):
            print(f"shard {i}: {len(b)} tests, weight {load}")
        print(f"{len(tests)} UI tests in {a.shards} shards")
        return
    emit(buckets[a.index])


if __name__ == "__main__":
    main()
