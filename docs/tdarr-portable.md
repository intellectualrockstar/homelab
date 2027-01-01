# Temporary Apple Silicon Tdarr workers

Use spare, authorized Apple Silicon Macs as mapped nodes without installing
Homebrew, Docker, or launch agents. This package reuses the matching native
node binaries installed on DeskDoc and the existing Homelab macOS manager.
It does not alter server configuration, library profiles, or other nodes.

## Build on DeskDoc

Create a fresh temporary API key in Tdarr > Tools > API Keys, e.g.
`Portable-M5-Weekend`. Both temporary nodes may share that key; each must
have a unique node name. Do not reuse the permanent DeskDoc key.

```bash
git -C ~/homelab pull --ff-only
bash ~/homelab/scripts/tdarr-portable.sh pack ~/tdarr ~/Desktop/Tdarr-Portable --shared-key
```

Paste the temporary key at the hidden prompt. The result is
`~/Desktop/Tdarr-Portable.zip`. Send a copy privately to each Mac using
AirDrop or a trusted removable drive. **The archive and unpacked build contain
the temporary API key.** Never commit, email, or upload them to public/shared
storage. Omit `--shared-key` to make a credential-free archive; setup will
prompt for a key on each Mac. Source node configs/logs are not intentionally
copied. The source application version must match MediaManager.

## Deploy on each Mac

Extract the ZIP using Finder, move the resulting folder to your home
directory, connect AC power and the USB Ethernet adapter, and turn off Wi-Fi
if its route takes priority. Use DHCP on the authorized 192.168.52.0/24
network. The two TrueNAS exports must permit each client's actual address
and map to the existing media user/group. If access is denied, verify the
exports on TrueNAS rather than weakening permissions broadly.

```bash
cd ~/Tdarr-Portable
./tdarr setup DBI-M5PRO-01
./tdarr start
./tdarr status
```

On the second Mac use `DBI-M5PRO-02` instead. Alternatively
`./tdarr setup` derives a name from the Mac's local hostname plus a
random suffix, avoiding duplicate names. Setup creates independent local
node and CLI configs, authenticates to MediaManager, and deletes the
bundle's key text file after successful setup. The key remains in the
private runtime configs. Source and cache paths are mapped to the same
NFS shares as DeskDoc. Start checks the Ethernet route, mount identity,
negotiated options and read/write operations. The node starts paused.

In the Tdarr UI verify both nodes show up separately. Start with one
GPU transcode worker per new node and verify the existing TV flow,
hardware encoding, successful replacement and absence of errors.
Then try four GPU workers each (CPU and health workers zero) and
measure aggregate throughput before increasing further.
Only enable the intended TV library for these nodes.

## Stop and clean up

Keep the schedule disabled on the temporary nodes to allow graceful drain.
From each portable folder:

```bash
./tdarr stop
./tdarr cleanup
```

The graceful stop zeros worker limits and waits for current jobs to finish.
For a disconnected server or already idle scheduled node,
`./tdarr stop --force` bypasses worker and schedule APIs and terminates the
local node. Force can interrupt active jobs; use it only when necessary.
Both modes retain the manager's process checks and normal NFS unmount
behavior. Cleanup refuses to proceed if Tdarr processes or its mounts
remain, then removes the known local runtime configs and logs.

After both nodes are stopped, revoke the shared weekend API key in the
Tdarr UI. Delete the portable folder and transferred ZIP on each Mac, and
the original ZIP and build folder on DeskDoc. An empty mountpoint directory
may remain under /Volumes; no persistent service or login item is installed.

The package has the same safeguards and limitations as the existing
[macOS manager](tdarr-macos-node.md). Keep the Macs powered, connected and
awake (the manager uses caffeinate). Avoid router maintenance or unplugging
Ethernet while jobs are active.
