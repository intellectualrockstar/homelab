# Authentik on Proxy

Standalone Compose project on the existing proxy VM. The upstream 2026.11 release-line Compose is downloaded on first install; the exact installed Compose file is retained on the host. No NPM or Homarr containers are restarted or reconfigured by installation.

## Install

Download and inspect `install.sh` from this repository, then execute it with sudo on Proxy. It refuses to overwrite an existing installation. The installer requires Docker Compose with support for the `!reset` merge tag.

Runtime files are root-owned in `/opt/docker/authentik`. The database password and signing secret are generated locally. Do not commit or disclose `.env` or rendered Compose output. Back up the database, secret, and other persistent storage before making production applications depend on SSO.

## Network and initial setup

- DNS: `auth.intellectualrockstar.com` -> the NPM VM LAN address.
- NPM Proxy Host: `auth.intellectualrockstar.com`, scheme HTTP, forward hostname `authentik`, port `9000`, WebSockets enabled.
- Configure a trusted certificate, force HTTPS, and restrict access to authorized networks. Do not expose this service publicly merely to obtain a certificate; DNS-01 can work with internal DNS.
- Visit `https://auth.intellectualrockstar.com/if/flow/initial-setup/` (trailing slash required), set the initial administrator password and store it securely. Do not enter credentials over plain HTTP.
- Only Authentik's server joins the existing NPM network. No Authentik ports are published on the host and the Docker socket is not mounted. Use native OIDC, then the embedded outpost or manually managed outposts if needed.
- Authentik trusts only the NPM container IPv4 address at installation time. Docker can change this on NPM recreation. If forwarded headers stop working, refresh that address as below. Keep that Docker network restricted to trusted services. The existing network must stay in place; if removing the NPM stack network, disconnect/stop Authentik first.

```bash
sudo docker compose --project-directory /opt/docker/authentik -p authentik ps
sudo docker compose --project-directory /opt/docker/authentik -p authentik logs --tail 80 server worker
```

To refresh NPM's trusted address after its recreation:

```bash
sudo bash -euo pipefail <<'BASH'
cd /opt/docker/authentik
network=$(sed -n 's/^PROXY_NETWORK=//p' .env)
ip=$(docker inspect nginx-proxy-manager | python3 -c 'import json,sys; print(json.load(sys.stdin)[0]["NetworkSettings"]["Networks"][sys.argv[1]]["IPAddress"])' "$network")
test -n "$ip"
sed -i "s|^PROXY_TRUSTED_CIDR=.*|PROXY_TRUSTED_CIDR=$ip/32|" .env
docker compose -p authentik up -d --no-deps server
BASH
```

After any NPM recreation, check the address and HTTPS login. If an existing install failed during startup, inspect logs and use the existing files with `sudo docker compose --project-directory /opt/docker/authentik -p authentik up -d` rather than regenerating the credentials.

## Upgrades

Follow Authentik's release notes. Back up the database and runtime configuration, inspect the new upstream Compose, retain local settings and validate the socket/port/network restrictions before recreating containers. Do not blindly replace the installed Compose or rotate the generated secrets as part of routine maintenance.

- [Docker installation](https://docs.goauthentik.io/install-config/install/docker-compose/)
- [Reverse proxy](https://docs.goauthentik.io/install-config/reverse-proxy/)
- [Security hardening](https://docs.goauthentik.io/security/security-hardening/)
