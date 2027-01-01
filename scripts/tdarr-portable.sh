#!/bin/bash
# Package a matching native Tdarr node for temporary Macs.
set -euo pipefail
umask 077

HERE="$(cd "$(dirname "$0")" && pwd -P)"
NAS=192.168.52.8
SERVER=http://192.168.51.15:8266
BIN="$HERE/Tdarr_Node/Tdarr_Node"
CLI="$HERE/Tdarr_Node/tools/tdarr-cli"
CONF="$HERE/configs/Tdarr_Node_Config.json"
MANAGER="$HERE/manager.sh"

die() { echo "ERROR: $*" >&2; exit 1; }
[[ "$(uname -s)" == Darwin && "$(uname -m)" == arm64 && "$(id -u)" != 0 ]] ||
    die "Run on an Apple Silicon Mac as your normal user"

pack() {
    local source="$1" output="$2" shared="${3:-}" temp key
    [[ -x "$source/Tdarr_Node/Tdarr_Node" && -x "$source/Tdarr_Node/tools/tdarr-cli" ]] ||
        die "Native Tdarr installation not found in $source"
    [[ -f "$HERE/tdarr-macos.sh" ]] || die "Run pack from the Homelab scripts directory"
    [[ "$output" == /* && ! -e "$output" && ! -e "$output.zip" ]] ||
        die "Choose a new absolute output directory (and ZIP name)"
    command /usr/bin/file "$source/Tdarr_Node/Tdarr_Node" | grep -q arm64 ||
        die "Source node is not ARM64"
    temp="$(/usr/bin/mktemp -d "${output}.build.XXXXXX")"
    trap 'printf "Incomplete build, if any: %s\n" "$temp" >&2' ERR
    mkdir "$temp/Tdarr_Node"
    # Copy the application only; do not include the source node's runtime
    # configs, credentials, logs, cache, or identity.
    /usr/bin/rsync -a \
        --exclude='configs/' --exclude='logs/' --exclude='cache/' \
        --exclude='Tdarr_Node_Config.json' --exclude='Tdarr_CLI_Config.json' \
        --exclude='*.log' --exclude='*.pid' --exclude='portable-key.txt' --exclude='.DS_Store' \
        "$source/Tdarr_Node/" "$temp/Tdarr_Node/"
    cp "$HERE/tdarr-macos.sh" "$temp/manager.sh"
    cp "$HERE/tdarr-portable.sh" "$temp/tdarr"
    chmod 700 "$temp/tdarr" "$temp/manager.sh"
    [[ -x "$temp/Tdarr_Node/Tdarr_Node" && -x "$temp/Tdarr_Node/tools/tdarr-cli" ]] ||
        die "Packaged binaries are missing"
    if [[ "$shared" == --shared-key ]]; then
        printf 'Enter the shared temporary Tdarr API key: ' >&2
        IFS= read -r -s key </dev/tty
        printf '\n' >&2
        [[ -n "$key" ]] || die "API key cannot be empty"
        printf '%s\n' "$key" > "$temp/portable-key.txt"
        chmod 600 "$temp/portable-key.txt"
        unset key
    fi
    mv "$temp" "$output"
    /usr/bin/ditto -c -k --keepParent "$output" "$output.zip"
    echo "Portable archive: $output.zip"
    echo "Contains application and scripts, no source configs or logs."
    if [[ "$shared" == --shared-key ]]; then
        echo "WARNING: ZIP contains a temporary API key. Transfer privately and revoke it after use."
    fi
    echo "Keep the archive private; distribute only to authorized Macs."
}

mounts_present() {
    /sbin/mount | /usr/bin/awk '
      / on \/Volumes\/TdarrMedia \(/ || / on \/Volumes\/TdarrWork \(/ { found=1 }
      END { exit !found }'
}

node_processes_present() {
    /bin/ps -ww -axo command= | /usr/bin/awk '
      /(^|\/)Tdarr_Node\/Tdarr_Node([[:space:]]|$)/ ||
      /(^|\/)Tdarr_Node\/rust\/Tdarr_Node_Rust([[:space:]]|$)/ { found=1 }
      END { exit !found }'
}

network() {
    local port
    TDARR_DOCK_INTERFACE="$(/sbin/route -n get "$NAS" 2>/dev/null | /usr/bin/awk '/interface:/{print $2}')"
    [[ "$TDARR_DOCK_INTERFACE" =~ ^en[0-9]+$ ]] ||
        die "Cannot identify an Ethernet route to TrueNAS"
    TDARR_DOCK_IP="$(/usr/sbin/ipconfig getifaddr "$TDARR_DOCK_INTERFACE" 2>/dev/null || true)"
    [[ "$TDARR_DOCK_IP" == 192.168.52.* ]] ||
        die "Expected a DHCP address on 192.168.52.0/24, got $TDARR_DOCK_IP"
    port="$(/usr/sbin/networksetup -listallhardwareports | /usr/bin/awk -v dev="$TDARR_DOCK_INTERFACE" '
        /^Hardware Port:/ { sub(/^Hardware Port: /,""); port=$0 }
        $1=="Device:" && $2==dev { print port; exit }')"
    case "$port" in
        *Ethernet*|*ethernet*|*LAN*|*Lan*|*lan*) ;;
        *) die "Route uses '$port' ($TDARR_DOCK_INTERFACE), not a recognized wired Ethernet adapter. Disable Wi-Fi or prioritize Ethernet." ;;
    esac
    export TDARR_DOCK_INTERFACE TDARR_DOCK_IP
    echo "TrueNAS route: $port / $TDARR_DOCK_INTERFACE / $TDARR_DOCK_IP"
}

setup() {
    local name="${1:-}" key host suffix
    if [[ -z "$name" ]]; then
        host="$(/usr/sbin/scutil --get LocalHostName | /usr/bin/tr -cd 'A-Za-z0-9_-' | /usr/bin/cut -c1-40)"
        suffix="$(/usr/bin/uuidgen | /usr/bin/cut -c1-8)"
        name="portable-${host:-Mac}-$suffix"
    fi
    [[ "$name" =~ ^[A-Za-z0-9][A-Za-z0-9_-]{0,63}$ && "$name" != DBI-CJMBP ]] ||
        die "Use a unique node name, e.g. DBI-M5PRO-01"
    [[ ! -e "$HERE/configs" ]] || die "Already configured or partially configured; use cleanup before setup again"
    if mounts_present || node_processes_present; then
        die "Existing Tdarr mounts or node processes detected; stop the other node first"
    fi
    network
    if [[ -f "$HERE/portable-key.txt" && ! -L "$HERE/portable-key.txt" ]]; then
        chmod 600 "$HERE/portable-key.txt"
        key="$(cat "$HERE/portable-key.txt")"
        echo "Using the bundled temporary API key for $name."
    else
        printf 'Enter a Tdarr API key for %s: ' "$name" >&2
        IFS= read -r -s key </dev/tty
        printf '\n' >&2
    fi
    [[ -n "$key" ]] || die "API key cannot be empty"
    mkdir -m 700 "$HERE/configs"
    cat > "$CONF" <<JSON
{
  "nodeName": "$name",
  "serverURL": "$SERVER",
  "nodeType": "mapped",
  "startPaused": true,
  "pathTranslators": [
    {"server": "/mnt/MediaLibrary/TV_Shows", "node": "/Volumes/TdarrMedia/TV_Shows"},
    {"server": "/work", "node": "/Volumes/TdarrWork"}
  ]
}
JSON
    /usr/bin/plutil -insert apiKey -string "$key" "$CONF"
    chmod 600 "$CONF"
    "$CLI" config init >/dev/null
    "$CLI" config set "server=$SERVER" >/dev/null
    printf '%s\n' "$key" | "$CLI" config set api-key >/dev/null
    unset key
    [[ -f "$HERE/configs/Tdarr_CLI_Config.json" ]] ||
        die "CLI config was not created in the portable configs directory; inspect before starting"
    chmod 600 "$HERE/configs/Tdarr_CLI_Config.json"
    "$CLI" --server "$SERVER" --no-input --timeout 15 --output json node list >/dev/null ||
        die "Server authentication or network check failed"
    rm -f "$HERE/portable-key.txt"
    echo "Configured $name. Run ./tdarr start, then enable workers in the UI."
}

cleanup_local() {
    [[ ! -d "$HERE/.manager-lock" ]] || die "Manager operation active or lock present"
    if node_processes_present || mounts_present; then
        die "Stop Tdarr and release both NFS mounts before cleanup"
    fi
    # Delete ONLY the portable bundle's known private runtime files.
    rm -rf "$HERE/configs" "$HERE/logs"
    rm -f "$HERE/Tdarr_Node.log" "$HERE/Tdarr_Node.pid" \
        "$HERE/Tdarr_Node.pid.tmp" "$HERE/Previous-Worker-Limits.json" "$HERE/portable-key.txt"
    echo "Portable configs and logs removed. You may now delete the entire bundle folder."
    echo "Revoke the temporary API key after ALL Macs using it have stopped."
}

if [[ "${1:-}" == pack ]]; then
    [[ $# == 3 || ( $# == 4 && "$4" == --shared-key ) ]] || die "Usage: $0 pack SOURCE_TDARR_HOME ABSOLUTE_OUTPUT_DIR [--shared-key]"
    pack "$2" "$3" "${4:-}"
    exit
fi

[[ -x "$BIN" && -x "$CLI" && -f "$MANAGER" ]] ||
    die "Extract the complete portable ZIP before using this command"
cd "$HERE"
export TDARR_HOME="$HERE" TDARR_NAS="$NAS"
case "${1:-}" in
    setup) [[ $# -le 2 ]] || die "Usage: ./tdarr setup [UNIQUE_NODE_NAME]"; setup "${2:-}" ;;
    start) [[ $# == 1 ]] || die "Usage: ./tdarr start"; network; exec /bin/bash "$MANAGER" start ;;
    stop|status|logs) exec /bin/bash "$MANAGER" "$@" ;;
    cleanup) [[ $# == 1 ]] || die "Usage: ./tdarr cleanup"; cleanup_local ;;
    *) die "Usage: ./tdarr {setup [UNIQUE_NODE_NAME]|start|stop [--force]|status|logs|cleanup}" ;;
esac
