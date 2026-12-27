# Enterprise TV Library Optimization

Code-driven Tdarr flow for the macOS VideoToolbox and Windows LCARS AMD AMF nodes.
The existing production flow is untouched. Do not swap libraries over until
the test flow has passed on each node and the production integration has been
tested on a backed-up file.

## Import

In Tdarr Flows, create/import a new flow from a JSON flow template using the
contents of `flow-test.json` or `flow.json` (not the JS source). On macOS:

```sh
pbcopy < tdarr/enterprise-tv/flow-test.json
```

The test flow is restricted to copies under server `/work/test/` (Mac
`/Volumes/TdarrWork/test/`, Windows `W:/test/`). **It replaces the test
copies**, not the originals. Create a separate test-only library pointing at
that directory; set its transcode cache to the usual shared cache and disable
automatic scanning of the production library with this flow. Copy two small
representative files there, one AVC + TrueHD and one HEVC + TrueHD. Do not move
them. Test one GPU worker at a time on both nodes. Test output does not contact
Sonarr. Verify streams, playback, permissions, and file size; then try a
non-TrueHD AVC file and an already compliant file.

Import `flow.json` separately for production. Set Tdarr's global user variable
`sonarrApiKey` to the existing **Sonarr** API key; the three Sonarr nodes
reference it without placing it in Git. Confirm they resolve that variable in
your installed version. If substitution is unavailable, use the key in the
three plugin settings locally only. Tdarr may log resolved plugin inputs; do
not share raw logs containing secrets. Confirm the Sonarr URL (port 8989).
Pause/drain workers before changing the production library assignment; don't
clear the active queue just to import a new template. Verify a single backed-up
episode with Sonarr before enabling more workers.

## Policy

* Video: exactly Tdarr's 1080p classification, H.264 or VC-1, greater than 7 Mbps,
  single primary video stream. Existing HEVC and other resolutions are copied.
* Bitrate: ffprobe video bitrate, Matroska BPS/BPS-eng, MediaInfo video bitrate,
  then overall bitrate (includes audio). If no bitrate at all, log and skip
  video encoding; TrueHD handling remains independent. Cropped 1080p follows
  Tdarr's own resolution classification, not an exact height test.
* macOS: VideoToolbox HEVC, hardware decoding, quality 65.
* Windows: AMF HEVC, D3D11VA decoding, CQP I=26/P=28 (corrected from the
  earlier out-of-range P=281 typo). Requires a GPU worker; no CPU HEVC fallback.
  A short synthetic encoder probe verifies the selected hardware.
* VC-1 uses software decoding with the same hardware HEVC encoder and quality
  settings on both nodes. H.264 keeps hardware decoding. No automatic
  deinterlacing is added. Verify interlaced sources separately before rollout.
* Every TrueHD stream: EAC3 640 kbps, up to 6 channels, 48 kHz. Other audio,
  subtitle and attachment streams are mapped and copied. This is lossy and
  removes TrueHD Atmos/7.1; do not apply it to an archival library.
* Duration must be within 99.5–100.5% of the source. Verify expected output
  codecs, stream count/order, known languages, and converted audio settings.
  Reject video-only output if not smaller. TrueHD conversion bypasses the
  size check, but not validation. Validation failures stop before replacement.
* Native Tdarr Execute, Replace Original File and Set File Permissions handle
  cache, progress, cancellation and replacement; use 660 on Unix and leave owner/group unchanged. TrueNAS NFS
  mapall assigns new files to media (1001:1001); restoring legacy SMB UID
  3000 causes EPERM on macOS. Windows enforcement depends on its NFS client/ACL.
* Production preserves existing Sonarr refresh, naming policy, then refresh
  with unmonitor enabled. The test template omits all Sonarr calls.

## Developer workflow

```sh
cd tdarr/enterprise-tv
node build-flow.js
node --test optimization.test.js
```

Edit `plan.js` and `validate.js`; the generator embeds them in both JSON
templates. No npm dependencies. Import the regenerated flow to deploy;
a Git pull alone does not update Tdarr's live database. The tests exercise
the decision logic and generated graph using simulated metadata and encoder
checks. Actual Tdarr 3.14.00 import and hardware execution must be verified
on your nodes before rollout.

The integration uses Tdarr's documented Custom JS Function contract and the
community FFmpeg Command Execute structure. See:
https://docs.tdarr.io/docs/plugins/flow-plugins/index
https://github.com/HaveAGitGat/Tdarr_Plugins/tree/master/FlowPluginsTs/CommunityFlowPlugins
