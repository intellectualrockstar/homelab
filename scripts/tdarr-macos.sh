#!/bin/bash
# On-demand native macOS Tdarr node. Runtime state stays outside Git.
set -euo pipefail
umask 077

ROOT="${TDARR_HOME:-$HOME/tdarr}"
CONF="$ROOT/configs/Tdarr_Node_Config.json"
BIN="$ROOT/Tdarr_Node/Tdarr_Node"
CLI="$ROOT/Tdarr_Node/tools/tdarr-cli"
PIDFILE="$ROOT/Tdarr_Node.pid"
LOG="$ROOT/Tdarr_Node.log"
LOCK="$ROOT/.manager-lock"
NAS="${TDARR_NAS:-192.168.52.8}"
DOCK="${TDARR_DOCK_INTERFACE:-en13}"
DOCK_IP="${TDARR_DOCK_IP:-192.168.52.62}"
MEDIA=/Volumes/TdarrMedia
WORK=/Volumes/TdarrWork
MEDIA_SOURCE="$NAS:/mnt/MediaStorage/PlexLibrary"
WORK_SOURCE="$NAS:/mnt/MediaStorage/Tdarr"
TYPES=(healthcheckcpu healthcheckgpu transcodecpu transcodegpu)

die() { echo "ERROR: $*" >&2; exit 1; }
field() { /usr/bin/plutil -extract "$1" raw -o - "$2"; }
cli() { "$CLI" --server "$SERVER" --no-input --timeout 15 "$@"; }

# Compare the actual executable command, not the substring Tdarr_Node:
# the Rust backend and caffeinate must not be mistaken for parent nodes.
processes() {
    /bin/ps -ww -axo pid=,uid=,command= | /usr/bin/awk \
        -v uid="$(id -u)" -v bin="$1" -v relative="$2" '
        $2 == uid {
            pid=$1
            sub(/^[[:space:]]*[0-9]+[[:space:]]+[0-9]+[[:space:]]+/, "")
            if ($0 == bin || $0 == relative ||
                index($0,bin " ") == 1 || index($0,relative " ") == 1)
                print pid
        }'
}
parents() { processes "$BIN" "./Tdarr_Node/Tdarr_Node"; }
backends() { processes "$ROOT/Tdarr_Node/rust/Tdarr_Node_Rust" "./Tdarr_Node/rust/Tdarr_Node_Rust"; }

mount_state() {
    # Print the current mount line for an exact target, regardless of type.
    /sbin/mount | /usr/bin/awk -v dest="$1" 'index($0," on " dest " (") {print}'
}
is_expected_mount() {
    local line
    line="$(mount_state "$2")"
    [[ "$line" == "$1 on $2 (nfs"* ]]
}
ensure_mount() {
    local source="$1" target="$2" line
    line="$(mount_state "$target")"
    if [[ -n "$line" ]]; then
        is_expected_mount "$source" "$target" || die "Unexpected filesystem at $target: $line"
    else
        sudo /bin/mkdir -p "$target"
        # Never hide local data under a mount.
        [[ -z "$(/bin/ls -A "$target")" ]] || die "Unmounted directory is not empty: $target"
        sudo /sbin/mount -t nfs -o resvport "$source" "$target"
        is_expected_mount "$source" "$target" || die "NFS mount verification failed: $target"
    fi
}
unmount_expected() {
    local source="$1" target="$2"
    [[ -n "$(mount_state "$target")" ]] || return 0
    is_expected_mount "$source" "$target" || die "Unexpected filesystem at $target; not unmounting"
    sudo /sbin/umount "$target" || die "Mount is busy: $target (left intact)"
}

status() { STATE="$(cli --output json node status "$NODE")" || die "Cannot get node status"; }
state_field() { printf '%s\n' "$STATE" | field "$1" -; }
require_connected() {
    [[ "$(state_field connected)" == true ]] || die "Node is disconnected; leaving mounts in place"
}
verify_mapping() {
    local server="$1" node="$2" i=0 path
    while path="$(field "pathTranslators.$i.server" "$CONF" 2>/dev/null)"; do
        if [[ "$path" == "$server" && "$(field "pathTranslators.$i.node" "$CONF")" == "$node" ]]; then
            return 0
        fi
        i=$((i+1))
    done
    die "Missing path translator: $server -> $node"
}

start() {
    [[ -z "$(parents)" && -z "$(backends)" ]] || die "Tdarr already running (or an old backend remains). Inspect ps before starting."
    rm -f "$PIDFILE"
    [[ "$(/usr/sbin/ipconfig getifaddr "$DOCK" 2>/dev/null || true)" == "$DOCK_IP" ]] ||
        die "Home dock $DOCK is not on $DOCK_IP"
    [[ "$(/sbin/route -n get "$NAS" 2>/dev/null | awk '/interface:/{print $2}')" == "$DOCK" ]] ||
        die "Traffic to TrueNAS is not routed through $DOCK"
    verify_mapping "/work" "$WORK"
    verify_mapping "/mnt/MediaLibrary/TV_Shows" "$MEDIA/TV_Shows"
    [[ "$(field startPaused "$CONF")" == true ]] || die "Set startPaused=true in node config before starting"
    cli --output json node list >/dev/null || die "Server/CLI authentication failed"
    ensure_mount "$MEDIA_SOURCE" "$MEDIA"
    ensure_mount "$WORK_SOURCE" "$WORK"
    [[ -r "$MEDIA/TV_Shows" && -w "$WORK/cache" && -d "$WORK/test" ]] ||
        die "Mounted source/workspace access check failed"

    touch "$LOG"
    chmod 600 "$LOG"
    cd "$ROOT"
    # Record the PID in the command caffeinate invokes, then exec the node.
    # This works whether caffeinate itself forks or execs its command.
    nohup /usr/bin/caffeinate -is /bin/bash -c '
        printf "%s\n" "$$" > "$1.tmp" || exit 1
        mv -f "$1.tmp" "$1" || exit 1
        umask 007
        exec "$2"
    ' tdarr "$PIDFILE" "$BIN" >>"$LOG" 2>&1 </dev/null &
    local i pid
    for ((i=0; i<30; i++)); do
        if [[ -r "$PIDFILE" ]]; then
            pid="$(cat "$PIDFILE")"
            if [[ "$pid" =~ ^[0-9]+$ && "$(parents)" == "$pid" ]]; then
                echo "Tdarr launched in background (PID $pid). Check registration with tdarr-status."
                echo "Log: $LOG"
                return
            fi
        fi
        sleep 1
    done
    die "Cannot verify launched process. Inspect $LOG and local processes; mounts left intact."
}

stop() {
    local mode="$1" pid current type count zeros=0 i total=0
    current="$(parents)"
    if [[ -n "$current" ]]; then
        [[ -r "$PIDFILE" ]] || die "No managed PID file. Stop the old node manually first."
        pid="$(cat "$PIDFILE")"
        [[ "$pid" =~ ^[0-9]+$ && "$current" == "$pid" ]] ||
            die "Managed PID does not match exactly one local parent. No processes killed."
        status
        require_connected
        [[ "$(state_field scheduleEnabled)" == false ]] ||
            die "Disable the node schedule before changing worker limits"
        for type in "${TYPES[@]}"; do
            count="$(state_field "limitsNow.$type")"
            [[ "$count" =~ ^[0-9]+$ ]] || die "Unexpected worker limit"
            total=$((total+count))
        done
        if (( total > 0 )); then
            printf '%s\n' "$STATE" | /usr/bin/plutil -extract limitsNow json -o - - > "$ROOT/Previous-Worker-Limits.json"
        fi
        echo "Setting worker limits to zero..."
        for type in "${TYPES[@]}"; do cli worker limit "$NODE" "$type" 0; done
        if [[ "$mode" == graceful ]]; then
            echo "Waiting for active jobs to finish..."
            while (( zeros < 2 )); do
                status
                require_connected
                for type in "${TYPES[@]}"; do
                    [[ "$(state_field "limitsNow.$type")" == 0 ]] || die "Worker limits changed during shutdown"
                done
                count="$(state_field workers)"
                [[ "$count" =~ ^[0-9]+$ ]] || die "Unexpected worker count"
                echo "Active workers: $count"
                if [[ "$count" == 0 ]]; then zeros=$((zeros+1)); else zeros=0; fi
                if (( zeros < 2 )); then sleep 5; fi
            done
        else
            echo "WARNING: --force may interrupt active transcodes."
        fi

        [[ "$(parents)" == "$pid" ]] || die "Local process changed during shutdown"
        kill -TERM "$pid"
        for ((i=0; i<60; i++)); do
            if [[ -z "$(parents)" && -z "$(backends)" ]]; then break; fi
            sleep 1
        done
    fi
    [[ -z "$(parents)" && -z "$(backends)" ]] || die "Tdarr processes still running; leaving NFS mounted"
    rm -f "$PIDFILE"
    unmount_expected "$WORK_SOURCE" "$WORK"
    unmount_expected "$MEDIA_SOURCE" "$MEDIA"
    echo "Tdarr stopped; managed NFS mounts released."
    /sbin/mount -t nfs | awk -v nas="$NAS:" 'index($0,nas)==1{print "Other TrueNAS mount still present: " $0}'
}

[[ "$(uname -s)" == Darwin && "$(id -u)" != 0 ]] || die "Run as your normal macOS user"
[[ -x "$BIN" && -x "$CLI" && -r "$CONF" ]] || die "Missing native Tdarr installation under $ROOT"
NODE="$(field nodeName "$CONF")"
SERVER="$(field serverURL "$CONF")"
[[ -n "$NODE" && -n "$SERVER" ]] || die "Missing nodeName or serverURL"
case "${1:-}" in
    status) cli --output json node status "$NODE"; exit ;;
    logs) exec tail -f "$LOG" ;;
    start) [[ $# == 1 ]] || die "Usage: $0 start" ;;
    stop) [[ $# == 1 || ( $# == 2 && "$2" == --force ) ]] || die "Usage: $0 stop [--force]" ;;
    *) die "Usage: $0 {start|stop [--force]|status|logs}" ;;
esac
mkdir "$LOCK" 2>/dev/null || die "Another manager operation is running (or stale lock: $LOCK)"
trap 'rmdir "$LOCK"' EXIT
trap 'exit 130' INT
trap 'exit 143' TERM
case "$1" in
    start) start ;;
    stop) if [[ "${2:-}" == --force ]]; then stop force; else stop graceful; fi ;;
esac
