"""Offline retention safety tests; no Sonarr server required."""
import datetime as dt
import importlib.util
from pathlib import Path
import sys
import unittest
from unittest.mock import patch

path = Path(__file__).resolve().parents[1] / "scripts" / "sonarr-retention.py"
spec = importlib.util.spec_from_file_location("sonarr_retention", path)
r = importlib.util.module_from_spec(spec)
sys.modules[spec.name] = r
spec.loader.exec_module(r)

CUT = dt.datetime(2026, 12, 1, tzinfo=dt.timezone.utc)
SERIES = {"id": 1, "title": "Test series", "tags": [7]}
FILE = {"id": 10, "seriesId": 1, "size": 1024, "relativePath": "old.mkv"}


def ep(i, date="2026-11-01T00:00:00Z", fid=10):
    return {"id": i, "seriesId": 1, "airDateUtc": date, "episodeFileId": fid,
            "hasFile": bool(fid), "monitored": True, "seasonNumber": 1, "episodeNumber": i}


class FakeApi:
    def __init__(self, episodes, tags=True):
        self.episodes = episodes
        self.tags = tags
        self.calls = []

    def call(self, method, path, params=None, payload=None):
        self.calls.append((method, path))
        if path == "series/1":
            return {"id": 1, "tags": [7] if self.tags else []}
        if method == "GET" and path == "episode":
            return self.episodes
        if method == "GET" and path == "episodefile/10":
            return FILE
        if method == "PUT" and path == "episode/monitor":
            for e in self.episodes:
                e["monitored"] = payload["monitored"]
            return self.episodes
        if method == "DELETE":
            return None
        raise AssertionError((method, path))


class RetentionTests(unittest.TestCase):
    def test_old_file(self):
        a = r.plan(SERIES, [ep(1)], [FILE], CUT)
        self.assertEqual([x.file_id for x in a], [10])

    def test_multi_episode_with_recent_or_unknown_is_protected(self):
        for date in ("2026-12-02T00:00:00Z", "2026-12-01T00:00:00Z", None, "bad"):
            self.assertEqual(r.plan(SERIES, [ep(1), ep(2, date)], [FILE], CUT), [])

    def test_orphan_file_is_protected(self):
        self.assertEqual(r.plan(SERIES, [], [FILE], CUT), [])

    def test_missing_old_episode_is_unmonitor_only(self):
        actions = r.plan(SERIES, [ep(1, fid=0)], [], CUT)
        self.assertEqual(len(actions), 1)
        self.assertEqual(actions[0].file_id, 0)

    def test_unmonitor_before_delete(self):
        e = ep(1)
        a = r.plan(SERIES, [e], [FILE], CUT)[0]
        api = FakeApi([e])
        r.apply_action(api, a, 7, CUT)
        self.assertLess(api.calls.index(("PUT", "episode/monitor")),
                        api.calls.index(("DELETE", "episodefile/10")))
        self.assertFalse(e["monitored"])

    def test_removed_tag_stops(self):
        e = ep(1)
        a = r.plan(SERIES, [e], [FILE], CUT)[0]
        api = FakeApi([e], tags=False)
        with self.assertRaises(RuntimeError):
            r.apply_action(api, a, 7, CUT)
        self.assertFalse(any(method != "GET" for method, _ in api.calls))

    def test_changed_association_stops(self):
        e = ep(1)
        a = r.plan(SERIES, [e], [FILE], CUT)[0]
        api = FakeApi([e, ep(2, "2026-12-02T00:00:00Z")])
        with self.assertRaises(RuntimeError):
            r.apply_action(api, a, 7, CUT)
        self.assertFalse(any(method != "GET" for method, _ in api.calls))

    def test_date_only_is_conservative(self):
        self.assertTrue(r.expired({"airDate": "2026-11-30"}, CUT))
        self.assertFalse(r.expired({"airDate": "2026-12-01"}, CUT))

    def test_dry_run_never_calls_mutation(self):
        calls = []
        class AuditApi:
            def __init__(self, *_): pass
            def call(self, method, path, params=None, payload=None):
                calls.append(method)
                return {"tag": [{"id": 7, "label": r.TAG}], "series": [SERIES, {"id": 2, "title": "untagged", "tags": []}],
                        "episode": [ep(1)], "episodefile": [FILE]}[path]
        with patch.object(r, "Sonarr", AuditApi), patch.dict("os.environ", {"SONARR_API_KEY": "test"}), patch.object(sys, "argv", ["script"]), patch("builtins.print"):
            r.main()
        self.assertEqual(calls, ["GET"] * 4)


if __name__ == "__main__":
    unittest.main()
