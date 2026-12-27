#!/usr/bin/env bash
# Fresh Authentik deployment on the existing NPM host.
set -euo pipefail
umask 077

if (( EUID != 0 )); then
  echo "Run with sudo." >&2
  exit 1
fi
for cmd in docker curl openssl python3; do
  command -v "$cmd" >/dev/null || { echo "Missing: $cmd" >&2; exit 1; }
done
docker compose version
target=/opt/docker/authentik
upstream=https://goauthentik.io/version/2026.11/lifecycle/container/compose.yml
if [[ -e "$target" ]]; then
  echo "Refusing to overwrite $target. For an existing install, see README.md." >&2
  exit 1
fi
if [[ -n "$(docker ps -aq --filter label=com.docker.compose.project=authentik)" ]]; then
  echo "Existing Authentik containers found; refusing fresh install." >&2
  exit 1
fi

# Reuse NPM's existing network rather than publishing Authentik on the LAN.
read -r proxy_network proxy_ip < <(
  docker inspect nginx-proxy-manager | python3 -c '
import json, sys
networks = json.load(sys.stdin)[0]["NetworkSettings"]["Networks"]
if len(networks) != 1:
    sys.exit("Expected exactly one NPM network; inspect manually.")
name, network = next(iter(networks.items()))
ip = network.get("IPAddress")
if not ip or name in ("bridge", "host", "none"):
    sys.exit("Expected NPM on a named Docker network with an IPv4 address.")
print(name, ip)
'
)
echo "NPM network: $proxy_network; trusted proxy: $proxy_ip/32"

stage=$(mktemp -d)
trap 'rm -rf -- "$stage"' EXIT
curl --fail --location --silent --show-error --retry 3 "$upstream" -o "$stage/compose.yaml"

# Remove the optional privileged Docker-socket mount, preserving other volumes.
python3 - "$stage/compose.yaml" <<'PY'
import pathlib, re, sys
p = pathlib.Path(sys.argv[1])
s = p.read_text()
s = re.sub(r'(?m)^\s*-\s*["\x27]?/var/run/docker\.sock:/var/run/docker\.sock(?::[^\s"\x27#]+)?["\x27]?\s*(?:#.*)?$', '', s)
p.write_text(s)
PY

{
  printf 'PG_PASS=%s\n' "$(openssl rand -hex 36)"
  printf 'AUTHENTIK_SECRET_KEY=%s\n' "$(openssl rand -hex 48)"
  printf 'PROXY_NETWORK=%s\n' "$proxy_network"
  printf 'PROXY_TRUSTED_CIDR=%s/32\n' "$proxy_ip"
} > "$stage/.env"

cat > "$stage/compose.override.yaml" <<'YAML'
services:
  server:
    ports: !reset []
    environment:
      AUTHENTIK_LISTEN__TRUSTED_PROXY_CIDRS: ${PROXY_TRUSTED_CIDR:?Missing trusted proxy}
    networks:
      default: {}
      existing_proxy:
        aliases:
          - authentik
networks:
  existing_proxy:
    external: true
    name: ${PROXY_NETWORK:?Missing proxy network}
YAML

# Fail closed if the upstream layout changes or this Compose version cannot
# apply the override. Rendered config contains secrets; never print it.
(
  cd "$stage"
  docker compose -p authentik config --format json | python3 -c '
import json, sys
c = json.load(sys.stdin)
services = c["services"]
for name, svc in services.items():
    if svc.get("ports"):
        sys.exit("Unexpected published ports: " + name)
    if svc.get("privileged"):
        sys.exit("Unexpected privileged container: " + name)
    for mount in svc.get("volumes", []):
        if "docker.sock" in str(mount):
            sys.exit("Docker socket mount still present: " + name)
    if name != "server" and "existing_proxy" in svc.get("networks", {}):
        sys.exit("Unexpected service on NPM network: " + name)
if "existing_proxy" not in services["server"]["networks"]:
    sys.exit("Server is not attached to NPM network")
print("Compose security checks passed.")
'
)

install -d -m 0700 "$target"
install -m 0600 "$stage/.env" "$target/.env"
install -m 0640 "$stage/compose.yaml" "$stage/compose.override.yaml" "$target/"
cd "$target"
docker compose -p authentik pull
docker compose -p authentik up -d
docker compose -p authentik ps
printf '\nNext: configure NPM HTTPS for auth.intellectualrockstar.com -> http://authentik:9000.\n'
