# Native Apple Silicon Tdarr node

The MacBook Pro M4 Max can be an on-demand native arm64 mapped processing
node. MediaManager remains the server and scheduler; TrueNAS supplies the
shared source and workspace. Do not install another Tdarr server on the Mac.

## MediaManager: install the Docker server first

For a fresh deployment, complete the [Docker server installation guide](tdarr.md)
first, including creating the TrueNAS NFS export, starting the Tdarr container,
initializing /work/cache and /work/test inside it, and creating the admin account.
Do not mount NFS on MediaManager itself: Compose mounts the named volumes
and the server sees /mnt/MediaLibrary and /work inside its container.
The Mac commands below are only for the separate native macOS node.

For secure remote-node commissioning, the node API is published on the Linux
host's loopback address only. Access it through an SSH local-forwarding
tunnel, not Nginx Proxy Manager. No public or LAN-wide node API listener is
needed. The existing web UI route is unchanged.

If the server is already installed but its Compose lacks the loopback
node API mapping, pause/finish any active Tdarr work on MediaManager. Review the Compose diff
before installing the updated file:

```bash
cd /opt/homelab
sudo git pull --ff-only https://github.com/intellectualrockstar/homelab.git main
sudo diff -u /opt/docker/media/compose.yaml compose/media/compose.yaml
```

If the diff is as expected and both TrueNAS NFS shares are available:

```bash
sudo cp -a /opt/docker/media/compose.yaml "/opt/docker/media/compose.yaml.bak.$(date +%Y%m%d-%H%M%S)"
sudo install -m 0640 compose/media/compose.yaml /opt/docker/media/compose.yaml
cd /opt/docker/media
sudo docker compose config --quiet
sudo docker compose up -d --no-deps tdarr
sudo docker compose ps tdarr
```

Log into the Tdarr UI at https://tdarr.intellectualrockstar.com (or the
trusted-network address http://192.168.51.15:8265 if proxy setup is pending).
Record the running Tdarr version and create a separate API key at
Tools -> API Keys for the Mac. Keep the value private.

## Mac: mount the NFS shares

Use Terminal on the Mac only. These are temporary mounts, not local cache
directories. The source is deliberately read-only on BOTH machines while
commissioning.

```bash
sudo mkdir -p /Volumes/TdarrMedia /Volumes/TdarrWork
sudo mount -t nfs -o vers=4,resvport,ro 192.168.10.8:/mnt/MediaStorage/PlexLibrary /Volumes/TdarrMedia
sudo mount -t nfs -o vers=4,resvport,rw 192.168.10.8:/mnt/MediaStorage/Tdarr /Volumes/TdarrWork
mount | grep -E '/Volumes/Tdarr(Media|Work)'
df -h /Volumes/TdarrMedia /Volumes/TdarrWork
id
ls -ld /Volumes/TdarrMedia /Volumes/TdarrWork/{cache,test}
```

Run access checks as the actual Mac user (not sudo):

```bash
ls /Volumes/TdarrMedia/TV_Shows >/dev/null &&
for dir in /Volumes/TdarrWork/cache /Volumes/TdarrWork/test; do
    probe=$(mktemp "$dir/.mac-node-test.XXXXXX") || break
    rm -- "$probe" || break
    echo "Writable: $dir"
done
```

Both directories must report Writable, and the mounts must be verified as
NFS before working. If access fails, stop; the Mac UID/GID may differ from
MediaManager's 1001:1001. Check TrueNAS export restrictions and permissions
for this Mac, granting the least privileges required. Do not make the
production share world-writable or run the node as root to bypass access
checks. Do not enable any worker until these checks pass.

## Mac: SSH tunnel

In a dedicated terminal, keep this running while the node is connected:

```bash
ssh -NT -o ExitOnForwardFailure=yes -o ServerAliveInterval=30 -L 127.0.0.1:8266:127.0.0.1:8266 charles@192.168.51.15
```

In another terminal:

```bash
curl -fsS http://127.0.0.1:8266/api/v2/status
```

If the status endpoint requires authentication, an HTTP 401 still establishes
that the tunnel can reach the API. Resolve connection failures before starting
the node. Keep SSH access limited to trusted clients.

## Mac: install the matching native node

Use the [official release selector](https://docs.tdarr.io/docs/releases/changing-version/)
to obtain the same server version, platform darwin_arm64, Tdarr_Node (not
Tdarr_Server). Alternatively the
[official Apple Silicon updater](https://docs.tdarr.io/docs/installation/windows-linux-macos/)
can install native binaries; ensure versions match after running it. Place
the extracted app in a dedicated directory, e.g. ~/tdarr. Follow macOS
Gatekeeper's standard verification flow for software from the official
source; do not disable system-wide protection.

Run the node once from the installation directory to initialize configuration,
then stop it with Ctrl+C:

```bash
cd ~/tdarr
./Tdarr_Node/Tdarr_Node
```

Edit configs/Tdarr_Node_Config.json alongside the binaries (if using an
alternate layout, use the generated config location). Preserve any other
existing settings; merge these fields, using the actual API key locally:

```json
{
  "nodeName": "M4-Max-MBP",
  "serverURL": "http://127.0.0.1:8266",
  "nodeType": "mapped",
  "startPaused": true,
  "apiKey": "YOUR_PRIVATE_NODE_KEY",
  "pathTranslators": [
    {"server": "/mnt/MediaLibrary", "node": "/Volumes/TdarrMedia"},
    {"server": "/work", "node": "/Volumes/TdarrWork"}
  ]
}
```

Restrict config file permissions (chmod 600) and do not commit the local key.
Restart the node and confirm M4-Max-MBP appears in the server's Nodes panel.
Keep CPU and GPU transcode worker counts at zero until the test flow is ready.
The server and node need the same shared cache and source, even though paths
differ. See [path translators](https://docs.tdarr.io/docs/nodes/path-translators/).

## Test encoding

Use the separate /work/test server library and /work/cache on NFS. The
production library must remain read-only. Verify the node detects
hevc_videotoolbox via Tdarr's hardware encoder check and confirm the job
report actually uses it. Test a copied, representative H.264 episode with
one hardware transcode worker, keeping audio and subtitles and resolution
unchanged. Compare output quality, size, duration and playback before
considering production processing. Do not convert reference-quality films,
already-HEVC streams or HDR/Dolby Vision in the initial video workflow.

Pause and finish active jobs before disconnecting the tunnel or unmounting
the NFS shares. Use wired Ethernet and keep the Mac awake during work.
The VM internal node remains available when the Mac is disconnected.
