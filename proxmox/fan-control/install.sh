#!/usr/bin/env bash
# Deploy the reviewed SMFC profile on the existing X10DRU-i+ host.
set -euo pipefail

src="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
conf=/etc/smfc/smfc.conf
unit=/etc/systemd/system/smfc.service

if [[ "${1:-}" != "--apply" || $# -ne 1 ]]; then
    printf 'Review %s/smfc.conf and smfc.service first.\n' "$src"
    printf 'Apply on the Proxmox host with: sudo bash %s/install.sh --apply\n' "$src"
    exit 0
fi

[[ $EUID -eq 0 ]] || { echo "Run as root." >&2; exit 1; }
[[ "$(dmidecode -s baseboard-product-name)" == "X10DRU-i+" ]] || {
    echo "Wrong motherboard; refusing to apply this host-specific fan profile." >&2
    exit 1
}
[[ -x /root/.local/bin/smfc && -x /usr/bin/ipmitool ]] || {
    echo "Expected SMFC and ipmitool installation not found." >&2
    exit 1
}
[[ "$(/root/.local/bin/smfc --version)" == "smfc 6.0.0" ]] || {
    echo "This profile was prepared for SMFC 6.0.0. Review version compatibility first." >&2
    exit 1
}
[[ -f "$conf" && -f "$unit" ]] || {
    echo "Existing configuration or systemd unit missing; use the README setup notes." >&2
    exit 1
}

backup="$(mktemp -d /root/smfc-backup.XXXXXXXX)"
cp -a -- "$conf" "$unit" "$backup/"
printf 'Existing files backed up in %s\n' "$backup"

install -m 0644 "$src/smfc.conf" "$conf"
install -m 0644 "$src/smfc.service" "$unit"
systemctl daemon-reload
systemctl restart smfc
sleep 15
if ! systemctl is-active --quiet smfc; then
    echo "SMFC did not stay active. Inspect journal and fans locally immediately." >&2
    echo "Backup: $backup" >&2
    exit 1
fi
systemctl status smfc --no-pager
printf '\nMonitor IPMI temperatures and physical fan RPM immediately; service status alone does not validate cooling.\nBackup: %s\n' "$backup"
