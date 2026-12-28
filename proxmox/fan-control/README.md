# Proxmox host fan control

Host-specific SMFC configuration for the Supermicro X10DRU-i+ dual-socket board in the 6028U-era Ultra chassis. The original profile was migrated from ESXi's tempcheck.sh. This folder tracks host cooling, not VM provisioning.

## Hardware and software

- SMFC 6.0.0, installed in root's pipx environment at `/root/.local/bin/smfc`.
- Local IPMI via `/usr/bin/ipmitool`; no remote credentials in this repository.
- `[CPU:0]` controls zone 0 (CPU heatsink fans); `[CPU:1]` controls zone 1 (chassis fans). Verify physical fan-to-zone mapping when changing hardware.
- Both use the hottest CPU package, with 2-second polling and a three-sample smoothing window.
- The two X540-AT2 controllers support four 10GbE copper ports; a separate X710 SFP+ adapter is assigned to pfSense using PCI passthrough.
- IPMI reports X540 temperatures via `MB_NIC_Temp1` and `MB_NIC_Temp2`. The host did not expose these NIC temperatures via Linux hwmon at baseline, so no native SMFC PCI temperature controller is enabled.

## Baseline (2026-12-27, existing Xeon E5-2620 v3 pair)

| Reading | Value |
| --- | --- |
| CPU 1 / CPU 2 | 54 / 57 °C |
| NIC 1 / NIC 2 | 91 / 85 °C |
| PCH / system | 62 / 39 °C |
| CPU VRMs | 44 / 40 °C |
| DIMMs | 38–41 °C |
| Fan 3 / Fan 4 | 1700 RPM |
| Fans 5–8 | 2800–2900 RPM |
| System power | 253 W instantaneous; 251 W historical average |

NIC IPMI thresholds: upper non-critical 95 °C, upper critical 100 °C, upper non-recoverable 105 °C. The 91 °C reading was only 4 °C below the first upper threshold. Do not treat an IPMI OK state or a running service as proof that cooling is adequate.

## Review and deploy

The proposed Xeon E5-2697A v4 pair raises nominal CPU TDP from 85 W to 145 W per socket. Verify the actual heatsinks, fan headers, airflow shroud and physical fan operation before installing the CPUs. The factory SNK-P0058PSU heatsinks are rated for 160 W each, but the installed hardware and thermal performance still need verification.

This is a controlled airflow experiment, not a validated final fan tune. The first change raises chassis fan duty while retaining the CPU fan curve; it does **not** implement direct NIC-temperature feedback.

On the existing Proxmox host, from an up-to-date checkout:

```bash
cd proxmox/fan-control
diff -u /etc/smfc/smfc.conf smfc.conf || true
diff -u /etc/systemd/system/smfc.service smfc.service || true
sudo bash install.sh --apply
```

The helper requires the correct board, SMFC 6.0.0, installed IPMI tooling and existing config/unit. It saves both existing files under a unique `/root/smfc-backup.*` directory, copies the tracked files and restarts SMFC. It does not change IPMI sensor thresholds, install software, reboot the host, or restart VMs. For rebuilding a fresh host, first install ipmitool and SMFC 6.0.0 in root's pipx environment, then review and install the config and systemd unit manually; validate fan mapping before enabling the service.

Monitor immediately after applying:

```bash
journalctl -u smfc -n 50 --no-pager
watch -n 10 'date; ipmitool sdr type Temperature | grep -E "CPU[12] Temp|MB_NIC|PCH Temp|System Temp|Peripheral Temp"; echo; ipmitool sdr type Fan'
```

Record temperatures and fan RPMs for at least 10 minutes at normal load. Verify both CPU and chassis fan groups respond as intended. A provisional NIC target is below 80 °C, not a vendor specification. If temperatures keep increasing, approach the IPMI thresholds, or a fan stops responding, stop the test, restore adequate cooling immediately, and investigate physical airflow. Do not stress-test or perform the CPU swap until cooling has been verified.

## Rollback

Use the actual backup path printed by the installer:

```bash
BACKUP=/root/smfc-backup.REPLACE_ME
sudo cp -a "$BACKUP/smfc.conf" /etc/smfc/smfc.conf
sudo cp -a "$BACKUP/smfc.service" /etc/systemd/system/smfc.service
sudo systemctl daemon-reload
sudo systemctl restart smfc
sudo systemctl status smfc --no-pager
```

The original profile is also available in Git history. Its lower chassis fan duty was associated with high NIC temperatures; do not blindly revert to it if temperatures are elevated. Verify actual cooling following any restart or rollback.

## Follow-up

- Validate thermal response at the higher chassis duty.
- Investigate direct IPMI-sensor-aware control without competing fan writers; preserve fail-safe behavior and CPU temperature override.
- Record the post-upgrade CPU, memory, fan, temperature and power baseline after installing and testing the new processors.

Reference: [SMFC documentation](https://github.com/petersulyok/smfc).
