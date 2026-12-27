# Tdarr: TV HEVC processing and Sony Plex audio compatibility

Tdarr is deployed as part of the media stack on the management VM.
Production access is restricted to the TV_Shows subdirectory of the existing
NFS volume. Movies are not mounted in Tdarr. New or changed flows must be
tested on copies; leave production library processing off until commissioning
is complete.

## Deployment layout

| Component | Value |
| --- | --- |
| Runtime Compose | /opt/docker/media/compose.yaml |
| Image | ghcr.io/haveagitgat/tdarr:latest |
| Web UI | TCP 8265 |
| Node API | TCP 8266, published for direct authenticated native-node connections on trusted networks; restrict via firewall |
| Processing node | Internal CPU node (MediaNode) |
| User/group | 1001:1001 |
| Production library (inside Tdarr container) | media-library subpath TV_Shows at /mnt/MediaLibrary/TV_Shows (read-write) |
| NFS workspace (inside Tdarr container) | media-scratch-tdarr-cache volume mounted at /work |
| Test source (inside Tdarr container) | /work/test |
| Remux cache (inside Tdarr container) | /work/cache |
| State | /opt/docker/media/tdarr/{server,configs,logs} |
| Proxy | https://tdarr.intellectualrockstar.com (see [proxy guide](../compose/proxy/tdarr.md)) |

No GPU or downloads volume is required for an audio-only remux.
The existing media NFS volume is reused without changing its driver options.
The separate workspace NFS volume holds both test copies and remux outputs;
only Tdarr application state remains on the VM root disk.

### Storage path ownership

| TrueNAS NFS export (192.168.10.8) | Docker named volume | Path inside the Tdarr container |
| --- | --- | --- |
| /mnt/MediaStorage/PlexLibrary | media-library (TV_Shows subpath) | /mnt/MediaLibrary/TV_Shows (read-write) |
| /mnt/MediaScratch/Tdarr | media-scratch-tdarr-cache | /work (read-write) |

Docker's local volume driver mounts NFS and exposes it to the container.
Neither /mnt/MediaLibrary nor /work is a host-level mount on MediaManager;
never create these paths or mount NFS manually on the VM. Use docker compose
exec tdarr for file access, directory creation and capacity checks. The
Tdarr Web UI must use the container paths. The optional native Mac node is
a separate machine and mounts the same datasets over NFS, using path translators.
Only /opt/docker/media/tdarr/{server,configs,logs} are local bind mounts.
The VM root filesystem holds Docker images and application state only; NFS
capacity must be checked inside the running container.

## Prepare TrueNAS storage

Create a dedicated dataset at /mnt/MediaScratch/Tdarr on 192.168.10.8.
Suggested configuration: 500 GiB quota (verify actual available pool capacity),
LZ4 compression and 1 MiB record size. Use the existing media-share NFSv4
permissions and network restrictions, ensuring UID/GID 1001:1001 can create,
rename and delete files in the dataset. Exclude disposable cache/test data
from scheduled snapshots/backups if consistent with local policy.
Export the dataset itself via NFS and create cache and test subdirectories
writable by 1001:1001. Do not use the production Plex library as a cache.
Docker mounts the export directly; no host fstab or additional VM disk
is needed. If the NFS export is unavailable, deployment must fail rather
than fall back to local disk.

## Install on an existing media VM

These steps are for a fresh Tdarr installation on an existing MediaManager
Docker host. Tdarr does not need to be installed or running yet. Pull the
latest repository and compare the current, deployed media stack Compose with
its updated repository version. The diff should show the Tdarr addition and
its NFS workspace; preserve any unrelated local changes.

```bash
cd /opt/homelab
sudo git pull --ff-only https://github.com/intellectualrockstar/homelab.git main
sudo diff -u /opt/docker/media/compose.yaml compose/media/compose.yaml
```

Do not use a host filesystem capacity check to size the NFS workspace. The
actual NFS capacity is checked inside the Tdarr container after it starts,
as shown below.

The largest currently identified movie is about 128 GiB. A full remux requires
temporary storage for the entire output, not just the audio. Allow room for the
copied test source, output, possible staging, and filesystem overhead. For a
single worker, 300-500 GiB free is a useful starting target, not a guarantee.
The media VM has only about 15 GiB of free root space, so never select a local
cache path. Verify the mounted NFS workspace and its available capacity before
enabling workers. If upgrading the original local-cache deployment, pause and
finish existing jobs before recreating Tdarr. Change existing Tdarr library
paths from /test and /temp to /work/test and /work/cache; do not delete old
local test files or cache until they have been reviewed.

After reviewing the diff, create directories, back up the deployed Compose
file, validate the repository configuration, install it, and start only Tdarr:

```bash
sudo install -d -m 0750 -o 1001 -g 1001 /opt/docker/media/tdarr
for dir in server configs logs; do
    sudo install -d -m 0750 -o 1001 -g 1001 "/opt/docker/media/tdarr/$dir"
done

sudo cp -a /opt/docker/media/compose.yaml "/opt/docker/media/compose.yaml.bak.$(date +%Y%m%d-%H%M%S)"
sudo docker compose -f compose/media/compose.yaml config --quiet
sudo install -m 0640 compose/media/compose.yaml /opt/docker/media/compose.yaml

cd /opt/docker/media
sudo docker compose config --quiet
sudo docker compose pull tdarr
sudo docker compose up -d --no-deps tdarr
sudo docker compose ps tdarr
sudo docker compose logs --tail=80 tdarr
```

Check the mounted NFS volume and initialize the workspace as the application
identity. Stop if the mount/options are not as expected, capacity is too low,
or write tests fail:

```bash
sudo docker volume inspect media-scratch-tdarr-cache
sudo docker compose exec -u 1001:1001 tdarr sh -ec 'mkdir -p /work/cache /work/test; df -h /work /work/cache /work/test; for dir in /work/cache /work/test; do p=$(mktemp "$dir/.tdarr-write-test.XXXXXX"); rm -- "$p"; done'
```

The volume must report the NFS driver options for the dedicated dataset.
In the Tdarr Web UI, explicitly set every library cache to /work/cache (never the
container-local /temp or any local folder) before enabling processing.

For new VMs, the media bootstrap creates the Tdarr directories and starts the
service as part of the stack. For day-two image updates, use the existing
update-stack.sh media command after finishing active jobs.

Open the Web UI from the trusted management network and immediately create
the initial admin account. Until that account exists, a reachable client could
register as the first administrator. Keep ports off the public Internet.
The internal node gets its own API key; do not commit credentials or runtime
state. See [authentication](https://docs.tdarr.io/docs/other/authentication/).

For an optional Apple Silicon processing node, see the [macOS node guide](tdarr-macos-node.md).

## Audio-only policy

The Sony XR-77A80J native Plex application has been observed to reject TrueHD
passthrough and sometimes fall back from DTS-HD MA to transcoded FLAC, resulting
in stereo at the receiver. The target is reliable discrete surround without
replacing high-quality existing video or discarding lossless audio.

- Keep every original video stream; use stream copy, never a video encoder.
- Keep original TrueHD/Atmos, DTS-HD MA/DTS:X, other audio, subtitles,
  attachments, chapters, and metadata. Verify Dolby Vision and HDR survive
  the remux rather than assuming that they do.
- Prefer a verified existing compatible primary-language surround track.
  Do not use commentary, descriptive audio, or unrelated languages as the
  source. Add one fallback only if no suitable compatible track exists.
- Candidate fallback: EAC3 5.1 (six channels), 640 kbps, 48 kHz.
  Test AC3 5.1 at 640 kbps as an alternative if EAC3 does not behave reliably.
  Do not upmix stereo-only material. A normal FFmpeg EAC3 encode does not
  preserve TrueHD Atmos object metadata; keep the original track.
- Set the verified compatible track as default in production, not merely
  the first six-channel stream. Preserve other disposition flags.
- Skip already-compliant files and verify a second pass makes no changes.

## Commissioning in Tdarr

1. Create a separate library with source /work/test and cache /work/cache. Do not enable
   production transcodes or select a community video-transcode preset.
   Set all workers to zero until the test flow is configured.
2. Copy a small, representative, locally owned/authorized MKV into /work/test
   (never move the original). Include later tests of both 5.1 and 7.1 sources
   and Dolby Vision. For example, after locating the actual file path inside
   the container:

   ```bash
   sudo docker compose exec -u 1001:1001 tdarr sh -c 'df -h /work/test /work/cache'
   sudo docker compose exec -u 1001:1001 tdarr cp -- "/mnt/MediaLibrary/TV_Shows/PATH/TO/EPISODE.mkv" "/work/test/test.mkv"
   ```

   For a movie test, copy an authorized file to the disposable workspace over SMB;
   movies are intentionally outside the container's production mount.

3. Create a test Flow based on Input File -> Begin Command -> Ensure Audio
   Stream -> Execute -> Replace Original File. Only use this flow in /work/test.
   Set Ensure Audio Stream to the candidate encoder (eac3), appropriate
   primary language (eng for tagged English titles), channels 6, bitrate 640k
   and samplerate 48000. Inspect the plugin's source/stream selection and
   generated FFmpeg command; if a compatible AC3/EAC3 track already exists,
   or the source language/channel layout is ambiguous, skip the file for now.
   Do not add stream-removal, video-encoding, or force-conform steps.
   The basic test flow is not yet the fully automated production policy:
   codec-aware default disposition, commentary exclusion and skipping existing
   compatible alternatives must be validated/configured before rollout.
4. Enable one CPU transcode worker (zero GPU workers) and process one test
   copy. Inspect the job report to confirm original streams are copied and
   only the newly added audio is encoded. Pause on unexpected commands.
5. Compare the original and processed files with FFprobe/MediaInfo, check
   stream count/language/title/dispositions, chapters, duration, video packet
   integrity and DV/HDR metadata. The test output should contain all original
   streams plus at most one fallback track; container metadata can change
   during remux. Check a second pass does not create duplicates.
6. Make the test result available to a temporary Plex library (copy to a
   separate test location accessible to Plex; do not overwrite the original).
   Select the new track manually. Confirm Direct Play/passthrough, discrete
   5.1 on the Denon, and HDR/Dolby Vision playback. Confirm the final default
   track selection with a fresh playback session.

Plugin reference:
[Ensure Audio Stream](https://docs.tdarr.io/docs/plugins/flow-plugins/index/ffmpegCommand/Ensure%20Audio%20Stream/).
Use [official Docker instructions](https://docs.tdarr.io/docs/installation/docker/run-compose/)
for image and node options.

## Production TV HEVC (Apple Silicon)

Docker Compose uses the existing media-library NFS named volume with
`volume.subpath: TV_Shows` and `nocopy: true`. Verify the Docker Engine and
Compose versions support volume subpaths, and check the runtime mounts before
enabling workers. The Mac sees the same TV directory through the existing
PlexLibrary NFS export. See the [Mac node guide](tdarr-macos-node.md).

Keep the HEVC Test library separate. Create the production TV Shows library
with source `/mnt/MediaLibrary/TV_Shows`, cache `/work/cache`, output folder
disabled, health checks off, and folder watch and automatic scans off initially.
Keep Process Library off until validation is complete.

The intended flow is Input File (file access checks and pause on failure)
-> Check Video Codec (h264, output 1) -> Check Video Resolution (1080p,
output 4 only) -> Check Node Hardware Encoder (hevc_videotoolbox, output 1)
-> Begin Command -> Set Video Encoder (HEVC, VideoToolbox, hardware
encoding/decoding enabled, preset and built-in quality disabled, force
encoding off) -> Custom Arguments (output: `-q:v 65`) -> Execute ->
Compare File Duration Ratio (99.5–100.5%) -> Compare File Size.
Only a smaller, duration-validated working file may reach Replace Original
File. Rejected outputs must go to Set Working File with source originalFile;
nonmatching input codecs/resolutions must not reach the encoder. Keep
audio/subtitle streams, container, filename, resolution and frame rate.
Reject HDR/Dolby Vision or unusual streams until independently validated.
A smaller file is not proof of equivalent picture quality.

The December 2026 copied Dexter test produced 2.90 GiB from 8.02 GiB
in approximately 10m 39s using the M4 Max; this is not a guarantee of
compression or quality on other episodes.

Before processing:
- Pause workers and conflicting upgrades/imports. Verify the same source and
  cache are mounted on both systems, and verify read/create/rename/delete as
  their actual users in a representative series directory. Do not recursively
  change production permissions or run the node as root.
- Verify the scoped Docker mount (Movies must not be available), available
  NAS capacity and a recovery plan. A ZFS snapshot retains replaced blocks
  and can delay space recovery; use bounded batches, check remaining capacity,
  and manage snapshot lifetime intentionally.
- Start with one small series/selected episode and one Mac GPU worker.
  Validate playback, duration, stream inventory, file readability and exact
  replacement path. Avoid processing files actively being played or imported.
- In Sonarr enable Analyse video files and Rescan Series Folder after Refresh
  (Always); check a manual series refresh after the pilot, including codec,
  size, episode association and quality/custom-format upgrade policies.
  Do not assume unchanged filenames or a rescan alone always refresh all
  media metadata. Verify before expanding.
- In Plex disable automatic trash emptying during migration; use periodic
  scans for NAS media, then verify changed episodes and analyze if needed.
  Keep source paths unchanged; do not recreate the library.
- Increase workers only after measuring aggregate FPS, cache usage, NAS
  load and playback. Expand to all eligible 1080p H.264 episodes only after
  the production pilot succeeds.

## Movie audio production gate

Do not grant Tdarr movie write access until the audio-only tests pass and
a separate, intentionally scoped production policy and recovery plan exist.
The 122 TrueHD titles found by Radarr's metadata audit are candidates, not a
complete stream-level inventory; some already have compatible audio.
Do not initiate bulk replacement searches during commissioning.
