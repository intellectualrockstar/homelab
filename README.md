# Homelab

A Proxmox-based homelab automation and Docker platform for building repeatable VMs instead of collecting snowflake servers.

This repository turns an Ubuntu cloud-init template into a standardized host, bootstraps the roles it needs, and deploys reusable Compose stacks under `/opt/docker/<stack>/compose.yaml`. Git holds the rebuildable configuration; application state, media, backups, and secrets live elsewhere.

The hardware may be in a basement, but the deployment process has standards.

## What it does

- Creates Proxmox VMs from a cloud-init template with interactive CPU, memory, disk, network, VLAN, and role selection.
- Builds cloud-init user data, injects SSH access, and performs a Git-backed first-boot bootstrap.
- Applies a common Ubuntu baseline and installs Docker when a selected role needs it.
- Deploys repeatable Docker Compose stacks with a consistent runtime layout.
- Mounts shared storage through Docker-managed NFS volumes where practical.
- Provides one maintenance command for updating a host and its stack.

## How it fits together

```text
Proxmox template
      │
      ▼
proxmox/newvm.sh ──► cloud-init ──► bootstrap/bootstrap.sh
                                           │
                           ┌───────────────┼───────────────┐
                           ▼               ▼               ▼
                        common           docker       selected role
                                                            │
                                                            ▼
                                            /opt/docker/<stack>/compose.yaml
```

On a configured Proxmox host, launch the interactive VM builder:

```bash
sudo ./proxmox/newvm.sh
```

### UniFi OS Server VM

Select **unifi-os-server** in the bootstrap add-ons list. For the planned deployment, use VMID `113`, 4 CPU cores, 8 GB RAM, the existing disk default, the normal server network/VLAN, and DHCP so the existing MAC reservation supplies `192.168.51.13`.

The role applies the common Ubuntu baseline and installs Ubiquiti's supported Linux prerequisites (`podman` and `slirp4netns`). It intentionally does not install legacy UniFi Network Server or create a Docker/Podman Compose deployment. After first boot, copy the current Linux x64 UniFi OS Server installer link from the [official download page](https://ui.com/download/releases/unifi-os-server), then follow the command printed in `/var/log/homelab-bootstrap.log` to run Ubiquiti's host installer.

Complete the interactive setup, then restore the July 11 UniFi backup through UniFi's setup/migration UI. Keep the backup itself outside this repository.

On a deployed Docker VM, update a stack and its host:

```bash
sudo update-stack.sh plex
```

The updater validates the stack name, updates Ubuntu packages, pulls current images, recreates the Compose project, and prunes unused packages and images.

## Repository map

| Path | Purpose |
| --- | --- |
| `proxmox/` | Interactive VM creation and cloud-init generation |
| `bootstrap/` | First-boot dispatcher and role modules |
| `compose/` | Reusable application stacks |
| `scripts/` | Day-two maintenance tooling |
| `config/` | Shared homelab defaults |
| `lib/` | Shell logging and bootstrap helpers |
| `docs/` | Architecture and release-safety notes |
| [Recovery Operations](Recovery%20Operations/README.md) | Incident inventory and read-only recovery audits |

## Current stacks

- **Media automation:** Sonarr, Radarr, Bazarr, Prowlarr, SABnzbd, Seerr, and Tdarr
- **Plex:** host-networked media server with read-only NFS media
- **Nginx Proxy Manager:** reverse proxy and certificate management
- **Ladder:** [private HTTP testing proxy](compose/ladder/README.md) on the existing proxy VM
- **Technitium:** DNS and DHCP using host networking
- **Backrest + Restic REST Server:** backup administration and NFS-backed repository storage (Work in Progress)

### Tdarr audio compatibility

Tdarr runs on the media automation VM with an internal CPU node. The shared Plex
library is read-only by default; a dedicated Docker-managed TrueNAS NFS volume
provides the writable test library and remux cache for safe commissioning before production processing is enabled. The goal is
to preserve video and original lossless soundtracks while adding a compatible
surround track for the Sony OLED's native Plex app.

- [Deployment and audio-only commissioning guide](docs/tdarr.md)
- [Nginx Proxy Manager, DNS and Homarr configuration](compose/proxy/tdarr.md)

### Sonarr rolling episode retention

Tag topical series with `retention-28d` to opt in to a 28-day rolling
air-date retention policy. The maintenance script defaults to read-only
and can be scheduled after validation. See the
[Sonarr retention guide](docs/sonarr-retention.md).

### Plex NFS startup recovery

TrueNAS can answer ping before its NFS service is ready. On boot, Docker may therefore try to restore Plex too early and report `no route to host` while mounting the media volume. The Plex role installs [`plex-startup.service`](compose/plex/plex-startup.service), which waits for the actual NFS endpoint at `192.168.10.8:2049` and then retries `docker start plex`. Compose remains the primary lifecycle manager with `restart: unless-stopped`.

For an existing Plex VM, install and enable the helper manually:

```bash
sudo install -m 0644 compose/plex/plex-startup.service /etc/systemd/system/plex-startup.service
sudo systemctl daemon-reload
sudo systemctl enable plex-startup.service
```

The command is safe to repeat. New VMs provisioned with the Plex role receive the unit automatically.

## Design principles

- **Repeatable by default.** Rebuilding should be less exciting than troubleshooting.
- **Git is the source of truth.** Scripts and deployment configuration are versioned; credentials are not.
- **Disposable hosts, persistent data.** VMs and containers can be recreated without treating their local disks as sacred artifacts.
- **One runtime convention.** Docker stacks live at `/opt/docker/<stack>/compose.yaml`.
- **Storage belongs with the stack.** Docker-managed NFS volumes avoid unnecessary host-level mounts.
- **Predictable infrastructure.** Proxmox VMIDs come from the cluster, while address and VLAN choices follow a consistent interactive workflow.

## Security and public use

Secrets, deploy keys, runtime `.env` files, generated cloud-init data, and application state are intentionally excluded from Git. Before publishing a fork, review the [public-release audit](docs/public-release-audit.md) and replace environment-specific addresses, paths, usernames, and repository references.

This is built for one opinionated environment, not presented as a turnkey distribution. Borrow the patterns, adapt the assumptions, and read every script before giving it root privileges.

## Contributors

Built and operated by **Charles Johnson**, with architecture, documentation, debugging, and implementation assistance from **ChatGPT** and **Codex**. See [CONTRIBUTORS.md](CONTRIBUTORS.md) for the full credit—and proof that even a one-person infrastructure team can hold design meetings.
