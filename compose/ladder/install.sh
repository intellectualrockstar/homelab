#!/usr/bin/env bash
# Fresh Ladder installation on the existing NPM host.
set -euo pipefail
umask 077

if (( EUID != 0 )); then
  echo "Run with sudo." >&2
  exit 1
fi
for cmd in docker openssl python3; do
  command -v "$cmd" >/dev/null || { echo "Missing: $cmd" >&2; exit 1; }
done
docker compose version

source_dir="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
target=/opt/docker/ladder
if [[ -e "$target" ]] || [[ -n "$(docker ps -aq --filter label=com.docker.compose.project=ladder)" ]] || docker container inspect ladder >/dev/null 2>&1; then
  echo "Existing Ladder installation found; see README.md." >&2
  exit 1
fi

proxy_network="$(docker inspect nginx-proxy-manager | python3 -c '
import json, sys
networks = json.load(sys.stdin)[0]["NetworkSettings"]["Networks"]
if len(networks) != 1:
    sys.exit("Expected exactly one NPM network; inspect manually.")
name = next(iter(networks))
if name in ("bridge", "host", "none"):
    sys.exit("Expected a named Docker network.")
print(name)
')"
docker network inspect "$proxy_network" >/dev/null

install -d -m 0700 "$target"
install -m 0640 "$source_dir/compose.yaml" "$target/compose.yaml"
{
  printf 'PROXY_NETWORK=%s\n' "$proxy_network"
  printf 'LADDER_USERPASS=ladder:%s\n' "$(openssl rand -hex 24)"
  printf 'LADDER_ALLOWED_DOMAINS=example.com\n'
} > "$target/.env"

cd "$target"
docker compose config --quiet
docker compose pull
docker compose up -d
docker compose ps
printf '\nNext: configure private NPM HTTPS -> http://ladder:8080.\n'
printf 'Credentials are in %s/.env; do not share the file.\n' "$target"
