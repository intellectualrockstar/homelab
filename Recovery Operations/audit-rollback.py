#!/usr/bin/env python3
"""Read-only recovery inventory audit. Never changes media or the source CSV."""
import argparse
import collections
import csv
import datetime
import json
import os
from pathlib import Path
import re
import stat

EP = re.compile(r"S\d{2}E\d{2,3}(?:E\d{2,3})*", re.I)
MEDIA = {".mkv", ".mp4", ".avi", ".mov", ".m4v", ".ts", ".wmv", ".mpg", ".mpeg"}
SUFFIXES = (".partial.old", ".tmp", ".partial")

def describe(path, size):
    return {"path": path, "bytes": size}

def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--root", type=Path, required=True, help="Regular TV library root")
    parser.add_argument("--inventory", type=Path, default=Path(__file__).with_name("recovery-inventory.csv"))
    parser.add_argument("--output", type=Path, required=True, help="New CSV path outside the media root")
    args = parser.parse_args()
    root = args.root.resolve(strict=True)
    if not root.is_dir():
        parser.error("Media root is not a directory")
    out = args.output.resolve()
    if out == root or root in out.parents:
        parser.error("Output must be outside the media root")
    if out == args.inventory.resolve() or out.exists():
        parser.error("Output must be a new file; inventory is never overwritten")
    with args.inventory.open(newline="", encoding="utf-8-sig") as f:
        rows = list(csv.DictReader(f))
    paths = set()
    for row in rows:
        p = Path(row["relative_path"])
        if p.is_absolute() or ".." in p.parts or len(p.parts) < 2:
            parser.error(f"Invalid relative path: {p}")
        paths.add(p.as_posix())
    if not rows or len(paths) != len(rows):
        parser.error("Empty inventory or duplicate relative paths")

    wanted = {Path(p).name.casefold() for p in paths}
    wanted_series = {Path(p).parts[0] for p in paths}
    artifacts = collections.defaultdict(list)
    episodes = collections.defaultdict(list)
    originals = {}
    errors = []
    def walk_error(exc):
        errors.append(str(exc))
    print(f"Scanning {root} without modifying media ...", flush=True)
    for directory, dirs, files in os.walk(root, onerror=walk_error, followlinks=False):
        dirs[:] = [d for d in dirs if d not in {".zfs", ".AppleDouble", "@eaDir"}]
        for name in files:
            p = Path(directory) / name
            rel = p.relative_to(root).as_posix()
            lower = name.casefold()
            suffix = next((s for s in SUFFIXES if lower.endswith(s)), "")
            base = lower[:-len(suffix)] if suffix else lower
            match = EP.search(name)
            series = Path(rel).parts[0]
            is_alternate = not suffix and match and series in wanted_series and p.suffix.lower() in MEDIA
            if rel not in paths and not (suffix and base in wanted) and not is_alternate:
                continue
            try:
                st = p.lstat()
            except OSError as exc:
                errors.append(str(exc))
                continue
            if not stat.S_ISREG(st.st_mode):
                continue
            item = describe(rel, st.st_size)
            if rel in paths:
                originals[rel] = st.st_size
            if suffix and base in wanted:
                artifacts[(base, suffix)].append(item)
            if is_alternate and st.st_size > 0:
                episodes[(series, match.group(0).upper())].append(item)

    if errors:
        for err in errors[:20]:
            print("SCAN ERROR:", err)
        raise SystemExit(f"Aborted: {len(errors)} scan errors. No output written; absence is not reliable.")
    fields = ["incident_id", "relative_path", "checked_at_utc", "original_path_status",
              "original_bytes", "rollback_candidates", "temp_candidates",
              "alternate_media_candidates", "audit_status"]
    counts = collections.Counter()
    checked = datetime.datetime.now(datetime.timezone.utc).isoformat(timespec="seconds")
    with out.open("x", newline="", encoding="utf-8") as f:
        writer = csv.DictWriter(f, fieldnames=fields)
        writer.writeheader()
        for row in rows:
            rel = row["relative_path"]
            p = Path(rel)
            base = p.name.casefold()
            size = originals.get(rel)
            rollback = artifacts[(base, ".partial.old")]
            temp = artifacts[(base, ".tmp")] + artifacts[(base, ".partial")]
            match = EP.search(p.name)
            alternates = [x for x in episodes[(p.parts[0], match.group(0).upper())]
                          if x["path"] != rel] if match else []
            status = ("original_present" if size else
                      "rollback_candidate" if any(x["bytes"] > 0 for x in rollback) else
                      "temp_candidate" if any(x["bytes"] > 0 for x in temp) else
                      "alternate_candidate" if alternates else "not_found")
            counts[status] += 1
            writer.writerow(dict(incident_id=row["incident_id"], relative_path=rel, checked_at_utc=checked,
                                 original_path_status="missing" if size is None else ("present" if size else "zero_bytes"),
                                 original_bytes="" if size is None else size,
                                 rollback_candidates=json.dumps(rollback, ensure_ascii=False),
                                 temp_candidates=json.dumps(temp, ensure_ascii=False),
                                 alternate_media_candidates=json.dumps(alternates, ensure_ascii=False),
                                 audit_status=status))
            if status != "original_present":
                print(f"{status.upper()}: {rel}")
    print("\n========== RECOVERY AUDIT SUMMARY ==========")
    for key in ("original_present", "rollback_candidate", "temp_candidate", "alternate_candidate", "not_found"):
        print(f"{key}: {counts[key]}")
    print(f"Total: {len(rows)}")
    print(f"Report: {out}")
    print("No media files modified. All candidates require validation before recovery.")

if __name__ == "__main__":
    main()
