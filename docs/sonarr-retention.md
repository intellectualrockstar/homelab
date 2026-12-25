# Sonarr: rolling 28-day episode retention

For topical shows such as The Daily Show, keep only episodes that aired during
the last 28 days. Opt in by assigning the exact Sonarr series tag
`retention-28d`. Other series are untouched.

The script uses Sonarr's API; Plex can remain read-only and no additional
container is required. It uses only Python 3's standard library. It never
deletes a series, submits a search, or removes unmanaged files directly.

## Deploy and test on MediaManager

Pull the latest homelab checkout:

```bash
cd /opt/homelab
sudo git pull --ff-only https://github.com/intellectualrockstar/homelab.git main
```

In Sonarr, edit **The Daily Show** and add the tag `retention-28d`. Keep the
series monitored for future episodes. For topical series where you only want
new releases, use the appropriate future-episode monitoring option; avoid
bulk re-monitoring old episodes after the retention job has run.

Run the default read-only audit:

```bash
sudo python3 /opt/homelab/scripts/sonarr-retention.py
```

It reads the local API key directly from
`/opt/docker/media/sonarr/config.xml`, by default, without printing it.
Alternatively supply SONARR_API_KEY in the environment or specify
`--config /path/to/config.xml`. If Sonarr is not on localhost:8989 or has a URL
base, use `--url http://127.0.0.1:8989/your-base` (or SONARR_URL).

Review every candidate and the reported logical file size. Before deleting,
review Sonarr's recycle-bin configuration, backup/recovery policy and whether
old downloads or hardlinks will keep storage allocated. Deletion may be
irreversible without a backup or recycle bin.

Try a small batch after reviewing the audit:

```bash
sudo python3 /opt/homelab/scripts/sonarr-retention.py --apply --limit 5
```

A limit counts actions (eligible files first, then missing old episodes).
Verify the episodes are gone from Sonarr, unmonitored, and disappear after a
Plex library scan. Once satisfied, run the complete cleanup:

```bash
sudo python3 /opt/homelab/scripts/sonarr-retention.py --apply
```

## Nightly maintenance

Only after validating the first batch, use `sudo crontab -e` and add:

```cron
30 3 * * * flock -n /run/lock/sonarr-retention.lock /usr/bin/python3 /opt/homelab/scripts/sonarr-retention.py --apply >> /var/log/sonarr-retention.log 2>&1
```

This runs at 3:30 AM on the media VM, before the existing 4 AM stack update.
Keep the log rotated using your usual log-management policy. Remove the cron
entry or remove the series tag to stop future cleanup. Do not run during an
active import/upgrade/other job touching the same series.

## Safety and behavior

- Default is dry run (GET requests only); `--apply` explicitly enables changes.
- Exact tag match; no matching tag or series means no work.
- Uses air date in UTC, NOT download date or file modification time. Unknown
  or malformed dates are skipped. Date-only metadata uses a conservative cutoff.
- A shared multi-episode file is eligible only if all associated episodes are
  older than 28 days. Unassociated files are skipped.
- Unmonitor old episodes before deleting each file through Sonarr's API.
  Old monitored episodes without files are unmonitored too, so they do not
  become future backlog requests. Recent/future episodes are left unchanged.
- Rechecks tag, episode associations, air date and monitoring before deletion.
  Stops on API errors or changed associations; changes already applied remain.
  If a deletion fails after unmonitoring, the episode stays unmonitored and can
  be retried. There is no transactional lock across Sonarr's API, so avoid
  simultaneous imports/upgrades for the tagged series.
- Files are removed according to Sonarr's configured recycling-bin policy.
  A retained recycle-bin file, ZFS snapshot, or hardlink can prevent immediate
  recovery of the reported space.
- No live-server test has been performed. Offline safety tests can be run
  with `python3 -m unittest discover -s tests -p test_sonarr_retention.py`.
