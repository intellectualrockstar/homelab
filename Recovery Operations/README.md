# Recovery Operations

## RO-20261229 — Tdarr / Sonarr file-replacement incident

During regular TV library HEVC conversion, Sonarr logged permanent deletion of Tdarr's temporary replacement files while Tdarr was replacing originals. A subsequent audit reported missing original paths. A missing pathname does not establish that an episode has been permanently lost.

### Evidence (2026-12-29)

| Evidence | Count |
|---|---:|
| Sonarr deletion audit: affected paths | 85 |
| Original paths reported missing and explicitly listed | 82 |
| Original paths reported present but not individually listed | 3 |
| Tdarr export: replacement-related errors | 94 |
| Paths common to the 82 listed missing paths and 94 replacement errors | 75 |
| Unique individually identified recovery candidates | 101 |
| Logged rollback-file deletions | 1 |

The 203-row Tdarr error export also contained 63 bitrate errors and 46 stale paths from deliberate library migrations. These were not included as replacement-incident evidence. The three unnamed present paths cannot be assigned to particular rows from the summary alone.

For Mushoku Tensei S01E06, both the temporary file and original rollback file were logged as deleted. A later filename search returned no results. No snapshots of the PlexLibrary dataset were listed at the time of investigation.

### Inventory

[recovery-inventory.csv](recovery-inventory.csv) is the appendable incident register. Paths are relative to the regular TV root, with Markdown escapes removed. Each distinct original path has one row with an immutable incident ID. Previous evidence is kept even when a file is recovered. Empty fields mean unknown, not zero or false. The timestamp and original size columns are copied from Tdarr's reported metadata where available.

Add newly affected paths with unique IDs; for repeat errors on an existing path, update evidence / notes without replacing its ID. Use recovery status values such as pending_recovery_audit, candidate_found, verified_restored, and unresolved. Keep each dated audit output separately, then update the register after physically verifying recovery. This is a public repository: do not include credentials, tokens, private backup data, or full application logs.

### Read-only rollback audit

Run on the storage host against the actual regular TV library root:

```bash
sudo python3 audit-rollback.py \
  --root /mnt/MediaStorage/PlexLibrary/TV_Shows \
  --inventory recovery-inventory.csv \
  --output "/tmp/recovery-audit-$(date +%Y%m%d-%H%M%S).csv"
```

The script walks the regular TV library once. It verifies original path presence and size, checks for matching .partial.old, .tmp and .partial names anywhere under that root, and checks regular media files in the same series folder with matching explicit episode tokens. It outputs a new CSV outside the media library and never renames, deletes, copies, or replaces media. It aborts on scan errors; rerun if the library changes during the scan. It does not search PPS, Tdarr cache, other datasets, or backups. Alternative names without a matching episode token may not be identified.

Nonzero length is not proof that a candidate is complete. Before restoring anything, stop conflicting processes, verify episode identity, codecs, duration and integrity (including a full decode if practicable), and preserve any surviving original. Recover from owned backups or other authorized copies when no usable candidate exists. After restoration, reconcile Sonarr/Plex records.

### Prevention and closeout

- Keep Sonarr from scanning or changing files during bulk replacements until a safe handoff is implemented.
- Configure a recycle location and dataset snapshot policy before allowing automated deletion again.
- Test the replacement workflow and application scanning together on disposable media before resuming overlapping operations.
- Reaudit every inventory row; do not mark unresolved files as recovered solely from an application database.
