# Native Apple Silicon Tdarr node

The MacBook Pro M4 Max can be an on-demand native arm64 mapped processing
node. MediaManager remains the server and scheduler; TrueNAS supplies the
shared source and workspace. Do not install another Tdarr server on the Mac.

## MediaManager: install the Docker server first

For a fresh deployment, complete the [Docker server installation guide](tdarr.md)
first, including creating the TrueNAS NFS export, starting the Tdarr container,
initializing /work/cache and /work/test inside it, and creating the admin account.
Do not mount NFS on MediaManager itself: Compose mounts the named volumes
and the server sees /mnt/MediaLibrary/TV_Shows and /work inside its container.
The Mac commands below are only for the separate native macOS node.

The node API is published on TCP 8266 on the MediaManager host without a
specific interface binding, consistent with the media stack. Native nodes
connect directly over the trusted network, not through an SSH tunnel or
Nginx Proxy Manager. Restrict TCP 8266 to authorized clients at the network
firewall and keep it off the public Internet. The web UI route is unchanged.

If the server is already installed but its Compose still binds the node API
to loopback or does not publish it, pause/finish any active Tdarr work on
MediaManager. Review the Compose diff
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

## Mac: mount the SMB shares

The TrueNAS storage NFS VLAN (192.168.10.0/24) is isolated from the Mac.
Use the existing authenticated SMB shares from the client network instead.
Mount PlexLibrary and tdarr via Finder -> Go -> Connect to Server using
the actual TrueNAS LAN hostname/address and the authorized SMB user.
Verify the actual mount points; the deployed Mac uses
`/Volumes/PlexLibrary` and `/Volumes/tdarr`.

```bash
mount | grep -i smbfs
df -h /Volumes/PlexLibrary /Volumes/tdarr
ls -ld /Volumes/PlexLibrary/TV_Shows /Volumes/tdarr/{cache,test}
```

Never create local substitute directories if a share is unavailable.
Run access tests as the normal Mac user, not sudo:

```bash
for dir in /Volumes/tdarr/cache /Volumes/tdarr/test; do
    probe=$(mktemp "$dir/.mac-node-test.XXXXXX") || break
    mv -- "$probe" "$probe.renamed" || break
    rm -- "$probe.renamed" || break
    echo "Writable: $dir"
done
```

Before production work, verify the same read/create/rename/delete access
in representative TV series directories. The SMB account belongs to the
media group; verify TrueNAS ACLs where needed. Files copied from restrictive
sources may need group access on the disposable test copies. Do not apply
recursive chmod/chown to the production library or disable Gatekeeper.
The Mac's existing PlexLibrary share may also expose Movies; the Tdarr
production library must point only at TV_Shows and must not be enabled
until the pilot is validated.

## Mac: direct node API connection

From an authorized home-network client, verify the MediaManager node API:

```bash
curl -fsS --connect-timeout 5 http://192.168.51.15:8266/api/v2/status
```

If the endpoint requires authentication, HTTP 401 also confirms that the
server is reachable. Resolve connection failures before starting the node.
No SSH tunnel is required. Keep the node API inaccessible from untrusted
networks and the Internet.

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
  "nodeName": "DBI-CJMBP",
  "serverURL": "http://192.168.51.15:8266",
  "nodeType": "mapped",
  "startPaused": true,
  "apiKey": "YOUR_PRIVATE_NODE_KEY",
  "pathTranslators": [
    {"server": "/mnt/MediaLibrary/TV_Shows", "node": "/Volumes/PlexLibrary/TV_Shows"},
    {"server": "/work", "node": "/Volumes/tdarr"}
  ]
}
```

Restrict config file permissions (chmod 600) and do not commit the local key.
Restart the node and confirm DBI-CJMBP appears in the server's Nodes panel.
Keep CPU and GPU transcode worker counts at zero until the test flow is ready.
The server and node need the same shared cache and source, even though paths
differ. See [path translators](https://docs.tdarr.io/docs/nodes/path-translators/).

## Test encoding

Use the separate /work/test server library and /work/cache on NFS. The
production library processing must remain disabled during testing. Verify the node detects
hevc_videotoolbox via Tdarr's hardware encoder check and confirm the job
report actually uses it. Test a copied, representative H.264 episode with
one hardware transcode worker, keeping audio and subtitles and resolution
unchanged. Compare output quality, size, duration and playback before
considering production processing. Do not convert reference-quality films,
already-HEVC streams or HDR/Dolby Vision in the initial video workflow.

Pause and finish active jobs before stopping the node or unmounting
the SMB shares. Use wired Ethernet and keep the Mac awake during work.
The VM internal node remains available when the Mac is disconnected.
