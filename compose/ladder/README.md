# Ladder on Proxy

Standalone Compose project on the existing Nginx Proxy Manager VM, using the same external Docker network as Authentik. Ladder runs on port 8080 internally, with no host port, persistent application state, or Docker socket mount. Installation does not recreate NPM, Homarr, or Authentik.

## Install

From the homelab checkout on the proxy VM:

```bash
sudo git pull --ff-only
sudo bash compose/ladder/install.sh
```

The installer detects the NPM network, copies the versioned Compose file into `/opt/docker/ladder`, and generates a unique Basic Auth password in a root-only runtime `.env`. It refuses to overwrite an existing installation. If an image pull or startup fails after the files are installed, troubleshoot the existing runtime rather than rerunning the fresh installer.

## Private HTTPS

- Internal DNS: `ladder.intellectualrockstar.com` -> the existing NPM VM LAN address.
- NPM Proxy Host: `ladder.intellectualrockstar.com`, scheme HTTP, forward hostname `ladder`, forward port `8080`.
- Use your existing trusted certificate, force HTTPS, and restrict access to trusted LAN/VPN clients using an IP-only NPM access list. Do not enable NPM's own Basic Auth for this host; Ladder provides optional Basic Auth.
- Do not create public DNS or Internet port-forwarding for this proxy. Retrieve the generated credentials privately with `sudo cat /opt/docker/ladder/.env`; the username is `ladder`. Never commit or share the file.
- Visit `https://ladder.intellectualrockstar.com/` and test with `https://example.com`. A login prompt should precede access unless Ladder authentication has been explicitly disabled.

### Optional password-free internal access

For trusted LAN/VPN-only access, explicitly set `LADDER_USERPASS=` in the runtime `.env`. Keep the NPM IP-only access list or equivalent network restrictions, no public exposure, and no published Docker port. Any client with network access to Ladder can use the proxy when authentication is disabled. A missing variable still causes Compose to fail, and fresh installations still generate credentials.

```bash
sudo git pull --ff-only
sudo install -m 0640 compose/ladder/compose.yaml /opt/docker/ladder/compose.yaml
sudoedit /opt/docker/ladder/.env
sudo docker compose --project-directory /opt/docker/ladder up -d
```

Ladder is an HTTP proxy for authorized website testing and content delivery analysis. It initially permits only example.com; edit `LADDER_ALLOWED_DOMAINS` in the runtime `.env` to list the authorized domains (comma-separated, no spaces), then recreate Ladder. For unrestricted destinations, explicitly set `LADDER_ALLOWED_DOMAINS=` in the runtime `.env`; this permits requests to any destination including addresses reachable on the private network. Use this only on a trusted LAN/VPN, and enforce any required destination restrictions with network-level egress controls. The application allowlist is not a comprehensive egress firewall: upstream redirects can still be followed. Do not grant untrusted users access. Do not submit credentials or private URLs through the proxy. No remote ruleset or FlareSolverr is loaded by default.

```bash
sudoedit /opt/docker/ladder/.env
sudo docker compose --project-directory /opt/docker/ladder up -d
sudo docker compose --project-directory /opt/docker/ladder ps
sudo docker compose --project-directory /opt/docker/ladder logs --tail 60 ladder
```

For upgrades, review upstream releases and change the pinned image tag in Git, then copy the updated Compose file to the runtime directory and run the existing maintenance helper:

```bash
sudo install -m 0640 compose/ladder/compose.yaml /opt/docker/ladder/compose.yaml
sudo update-stack.sh ladder
```

The initial release pin is v0.0.23. The updater will pull that tag, not automatically jump to a newer release. Keep NPM's existing Docker network in place.

[Upstream Ladder](https://github.com/everywall/ladder)
