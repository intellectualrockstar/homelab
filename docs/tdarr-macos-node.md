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

## Mac: mount the NFS shares

The Mac now uses direct NFS over the trusted client network, not SMB or an
SSH tunnel. On TrueNAS, restrict the PlexLibrary and Tdarr exports to the
existing storage network and the authorized Mac/worker addresses. Configure
both exports with mapall user/group `media` (1001:1001); do not create a
password for this service account. On this deployment the wired dock is
en13, 192.168.52.62, and TrueNAS is 192.168.52.8.

The manager script explicitly requests hard NFSv4 mounts with reserved source
ports and verifies the negotiated settings before starting the node:

| NFS export | Mac mount point | Mount options |
| --- | --- | --- |
| `192.168.52.8:/mnt/MediaStorage/PlexLibrary` | `/Volumes/TdarrMedia` | `vers=4,resvport,hard,noac,nonegnamecache` |
| `192.168.52.8:/mnt/MediaScratch/Tdarr` | `/Volumes/TdarrWork` | `vers=4,resvport,hard` |

Disabling attribute and negative-name caching on the media mount is a
diagnostic mitigation for intermittent temporary-file visibility failures
during replacement. It is not yet a confirmed root-cause fix and may increase
metadata traffic. The workspace retains default caching; transfer buffer
sizes are unchanged. If a previously mounted share has incompatible options,
gracefully stop the node and restart to mount it correctly. Do not remount
while jobs are active. Inspect the negotiated settings with `nfsstat -m`.

Set home dock Ethernet above Wi-Fi in macOS network service order and verify
that TrueNAS traffic takes the dock. Do not mount over a directory containing
local files or an unrelated filesystem.

```bash
ipconfig getifaddr en13
route -n get 192.168.52.8
nc -G 3 -vz 192.168.52.8 2049
mount -t nfs
mount -t smbfs
```

Before production work, verify normal-user create/rename/delete access in
the workspace and representative test media directories. Verify owner/group
1001:1001 and mode 0660 for completed files from the server. Do not recursively
chmod or chown the production library. Only TV_Shows is enabled for this node.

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
    {"server": "/mnt/MediaLibrary/TV_Shows", "node": "/Volumes/TdarrMedia/TV_Shows"},
    {"server": "/work", "node": "/Volumes/TdarrWork"}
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

Finish active jobs before stopping the node or unmounting
the NFS shares. Use wired Ethernet and keep the Mac awake during work.
The VM internal node remains available when the Mac is disconnected.

## Mac: version-controlled on-demand node manager

Clone once, then pull to update. The script reads the locally installed
Node config for node name and server URL, and the local Tdarr CLI config
for credentials. Keep configs, keys, logs, PID and worker-limit state under
`~/tdarr`, outside this repository.

```bash
git clone https://github.com/intellectualrockstar/homelab.git ~/homelab
# Subsequent updates:
git -C ~/homelab pull --ff-only
```

If the CLI is not yet authenticated, use the native CLI configuration
commands locally (do not paste the API key in shell history):

```bash
~/tdarr/Tdarr_Node/tools/tdarr-cli config init
~/tdarr/Tdarr_Node/tools/tdarr-cli config set server=http://192.168.51.15:8266
plutil -extract apiKey raw -o - ~/tdarr/configs/Tdarr_Node_Config.json | ~/tdarr/Tdarr_Node/tools/tdarr-cli config set api-key
chmod 600 ~/tdarr/configs/Tdarr_CLI_Config.json
```

Replace any old tdarr-start/tdarr-stop aliases in ~/.zshrc with:

```bash
alias tdarr-start='$HOME/homelab/scripts/tdarr-macos.sh start'
alias tdarr-stop='$HOME/homelab/scripts/tdarr-macos.sh stop'
alias tdarr-status='$HOME/homelab/scripts/tdarr-macos.sh status'
alias tdarr-logs='$HOME/homelab/scripts/tdarr-macos.sh logs'
```

```bash
source ~/.zshrc
tdarr-start
tdarr-status
```

Check registration and enable the desired worker limits/resume in the UI.
Startup checks the dock and NFS routes, validates path translators and mount
options, and performs a create/write/read/rename/delete probe in each share
as the normal node user. A failed check aborts startup before any node is
launched. A failed startup may leave the verified mounts in place for diagnosis;
`tdarr-stop` can release them after checking for local node processes.
The node then launches with nohup/caffeinate and an actual node PID file.
Worker activation remains manual.

Both start and stop authenticate with sudo upfront and refresh authorization
during the operation, including the graceful drain. Tdarr itself never runs
as root. If authorization expires, unmount fails without a late password
prompt; rerun stop to release the mounts. Status and logs do not need sudo.
When finished, run `tdarr-stop` from any terminal.
With the node schedule disabled, it sets all four limits to zero, waits for two consecutive idle checks,
terminates the validated local parent, waits for the parent and Rust
backend to exit, and normally unmounts the two managed NFS shares. It does
not force unmount, and never pauses other nodes. `tdarr-stop --force` is a
local-only shutdown: it makes no Tdarr CLI/API calls, works with an enabled
schedule or disconnected server, and leaves worker limits and schedule
unchanged. It sends TERM to the validated local parent and waits up to 60
seconds for the parent and Rust backend to exit before normally unmounting
both managed shares. It may interrupt active jobs; if processes remain or a
mount is busy, it refuses to force-unmount. Previous nonzero worker limits
from graceful stops are recorded for reference
in ~/tdarr/Previous-Worker-Limits.json; they are not restored automatically.

On first migration, manually drain and stop any existing unmanaged node
instances. Inspect `ps -ww -axo pid,ppid,user,command | grep '[T]darr_Node'`
and verify no active job before terminating the exact parent PIDs. Do not
kill all matching processes indiscriminately. The manager refuses to start
a second instance or kill an unmanaged process. If an earlier instance has
already exited, `tdarr-stop` can release the managed mounts. Older probe
mounts are reported but not unmounted automatically.

Optional environment overrides: TDARR_HOME, TDARR_NAS, TDARR_DOCK_INTERFACE,
TDARR_DOCK_IP. The mounted dataset paths and path translators must still
match the documented layout. No launch-at-login service is installed.
