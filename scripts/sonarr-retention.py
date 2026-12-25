#!/usr/bin/env python3
"""Read-only by default; expire episodes only from Sonarr series explicitly tagged."""
import argparse
import datetime as dt
import json
import os
import sys
import urllib.error
import urllib.parse
import urllib.request
import xml.etree.ElementTree as ET
from collections import defaultdict
from dataclasses import dataclass

UTC = dt.timezone.utc
TAG = "retention-28d"


class NoRedirect(urllib.request.HTTPRedirectHandler):
    def redirect_request(self, req, fp, code, msg, headers, newurl):
        return None


class Sonarr:
    def __init__(self, url, key):
        self.base = url.rstrip("/") + "/api/v3/"
        self.key = key
        self.opener = urllib.request.build_opener(NoRedirect())

    def call(self, method, path, params=None, payload=None):
        if params:
            path += "?" + urllib.parse.urlencode(params)
        data = None if payload is None else json.dumps(payload).encode()
        req = urllib.request.Request(
            self.base + path, data=data, method=method,
            headers={"X-Api-Key": self.key, "Content-Type": "application/json"},
        )
        with self.opener.open(req, timeout=60) as response:
            raw = response.read()
            return json.loads(raw) if raw else None


def positive_id(value):
    return type(value) is int and value > 0


def expired(ep, cutoff):
    """A valid UTC air timestamp is authoritative; date-only is conservative."""
    stamp = ep.get("airDateUtc")
    try:
        if stamp:
            aired = dt.datetime.fromisoformat(stamp.replace("Z", "+00:00"))
            return aired.tzinfo is not None and aired < cutoff
        if ep.get("airDate"):
            return dt.date.fromisoformat(ep["airDate"]) < cutoff.date()
    except (ValueError, TypeError, AttributeError):
        pass
    return False


def label(ep):
    return "S{:02}E{:02} {}".format(
        ep.get("seasonNumber", 0), ep.get("episodeNumber", 0),
        ep.get("airDateUtc") or ep.get("airDate") or "unknown",
    )


@dataclass
class Action:
    series_id: int
    title: str
    episodes: list
    file_id: int = 0
    size: int = 0
    path: str = ""


def plan(series, episodes, files, cutoff):
    """Every episode sharing a file must be expired before deleting that file."""
    sid = series["id"]
    groups = defaultdict(list)
    actions = []
    for ep in episodes:
        if ep.get("seriesId") != sid or not positive_id(ep.get("id")):
            raise ValueError("Unexpected episode identity; refusing to plan")
        fid = ep.get("episodeFileId")
        if positive_id(fid):
            groups[fid].append(ep)
        elif ep.get("hasFile") is False and ep.get("monitored") is True and expired(ep, cutoff):
            actions.append(Action(sid, series["title"], [ep]))
    for file in files:
        fid = file.get("id")
        if not positive_id(fid) or file.get("seriesId", sid) != sid:
            raise ValueError("Unexpected file identity; refusing to plan")
        linked = groups.get(fid, [])
        if linked and all(ep.get("hasFile") is True and expired(ep, cutoff) for ep in linked):
            size = file.get("size")
            actions.append(Action(sid, series["title"], linked, fid,
                                  size if type(size) is int and size >= 0 else 0,
                                  file.get("relativePath") or file.get("path") or ""))
    return sorted(actions, key=lambda a: (not bool(a.file_id), a.file_id,
                                          a.episodes[0]["id"]))


def tagged(api):
    matches = [t["id"] for t in api.call("GET", "tag")
               if t.get("label") == TAG and positive_id(t.get("id"))]
    if len(matches) != 1:
        return None
    return matches[0]


def apply_action(api, action, tag_id, cutoff):
    # Recheck the series tag and episode ownership before each mutation.
    series = api.call("GET", f"series/{action.series_id}")
    if tag_id not in series.get("tags", []):
        raise RuntimeError("Retention tag removed; stopping")
    ids = sorted(ep["id"] for ep in action.episodes)
    if action.file_id:
        current = api.call("GET", "episode", {"episodeFileId": action.file_id})
        if sorted(ep["id"] for ep in current) != ids:
            raise RuntimeError("File episode associations changed; stopping")
        if not all(ep.get("seriesId") == action.series_id and
                   ep.get("episodeFileId") == action.file_id and
                   ep.get("hasFile") is True and expired(ep, cutoff) for ep in current):
            raise RuntimeError("File is no longer eligible; stopping")
        file = api.call("GET", f"episodefile/{action.file_id}")
        if file.get("id") != action.file_id or file.get("seriesId", action.series_id) != action.series_id:
            raise RuntimeError("File identity changed; stopping")
        if (file.get("relativePath") or file.get("path") or "") != action.path:
            raise RuntimeError("File path changed; stopping")
    else:
        current = [api.call("GET", f"episode/{ids[0]}")]
        ep = current[0]
        if (ep.get("id") != ids[0] or ep.get("seriesId") != action.series_id or
                ep.get("hasFile") is not False or positive_id(ep.get("episodeFileId")) or
                not expired(ep, cutoff)):
            raise RuntimeError("Missing episode is no longer eligible; stopping")

    if any(ep.get("monitored") is not False for ep in current):
        api.call("PUT", "episode/monitor", payload={"episodeIds": ids, "monitored": False})
    # Confirm the flag was persisted before deletion. If this fails, stop.
    check = (api.call("GET", "episode", {"episodeFileId": action.file_id})
             if action.file_id else [api.call("GET", f"episode/{ids[0]}")])
    if sorted(ep["id"] for ep in check) != ids or not all(
        ep.get("monitored") is False and ep.get("seriesId") == action.series_id
        and expired(ep, cutoff) and
        (not action.file_id or (ep.get("episodeFileId") == action.file_id and ep.get("hasFile") is True))
        for ep in check
    ):
        raise RuntimeError("Unable to confirm unmonitoring and eligibility; stopping")
    if action.file_id:
        api.call("DELETE", f"episodefile/{action.file_id}")


def main():
    p = argparse.ArgumentParser(description=__doc__)
    p.add_argument("--url", default=os.getenv("SONARR_URL", "http://127.0.0.1:8989"))
    p.add_argument("--config", default="/opt/docker/media/sonarr/config.xml",
                   help="Read API key from Sonarr config if SONARR_API_KEY is unset")
    p.add_argument("--apply", action="store_true", help="Actually unmonitor/delete eligible items")
    p.add_argument("--limit", type=int, help="Maximum actions (files first, then missing episodes)")
    args = p.parse_args()
    if args.limit is not None and args.limit < 1:
        p.error("--limit must be positive")
    url = urllib.parse.urlsplit(args.url)
    if url.scheme not in ("http", "https") or not url.hostname or url.username or url.password or url.query or url.fragment:
        p.error("Provide a plain HTTP(S) Sonarr base URL, without credentials or query")
    key = os.getenv("SONARR_API_KEY")
    if not key:
        key = ET.parse(args.config).getroot().findtext("ApiKey")
    if not key or not key.strip():
        p.error("No Sonarr API key found")
    api = Sonarr(args.url, key.strip())
    cutoff = dt.datetime.now(UTC) - dt.timedelta(days=28)
    tag_id = tagged(api)
    if tag_id is None:
        print(f"No unique {TAG!r} tag found; nothing changed.")
        return
    series_list = [s for s in api.call("GET", "series")
                   if tag_id in s.get("tags", [])]
    if not series_list:
        print(f"No series tagged {TAG!r}; nothing changed.")
        return
    actions = []
    for series in sorted(series_list, key=lambda s: s["title"].casefold()):
        sid = series["id"]
        if not positive_id(sid):
            raise ValueError("Invalid series ID")
        episodes = api.call("GET", "episode", {"seriesId": sid})
        files = api.call("GET", "episodefile", {"seriesId": sid})
        actions.extend(plan(series, episodes, files, cutoff))
        print(f"Tagged: {series['title']} ({sid})")
    actions.sort(key=lambda a: (not bool(a.file_id), a.title.casefold(), a.file_id,
                                a.episodes[0]["id"]))
    chosen = actions if args.limit is None else actions[:args.limit]
    file_count = sum(bool(a.file_id) for a in chosen)
    print(f"Mode: {'APPLY' if args.apply else 'DRY RUN'} | air date before {cutoff.isoformat()}")
    print(f"Candidate actions: {len(actions)}; selected: {len(chosen)} | files: {file_count}")
    print(f"Selected file sizes: {sum(a.size for a in chosen) / 1024**3:.2f} GiB (not guaranteed pool space recovered)")
    for a in chosen:
        kind = f"DELETE FILE {a.file_id} ({a.size/1024**3:.2f} GiB) {a.path}" if a.file_id else "UNMONITOR missing episode"
        print(f"{a.title} | {kind} | {', '.join(label(ep) for ep in a.episodes)}")
    if not args.apply:
        print("Dry run complete. No changes made. Use --apply only after reviewing.")
        return
    for a in chosen:
        apply_action(api, a, tag_id, cutoff)
        print(f"Applied: {a.title} | {'file '+str(a.file_id) if a.file_id else 'episode '+str(a.episodes[0]['id'])}", flush=True)
    print("Done. Sonarr recycling-bin settings and filesystem links affect actual space recovery.")


if __name__ == "__main__":
    try:
        main()
    except urllib.error.HTTPError as exc:
        print(f"Sonarr HTTP {exc.code}; stopped. Earlier applied actions may remain.", file=sys.stderr)
        sys.exit(1)
    except (OSError, ValueError, RuntimeError, KeyError, TypeError, ET.ParseError) as exc:
        print(f"Stopped: {exc}. Earlier applied actions may remain.", file=sys.stderr)
        sys.exit(1)
