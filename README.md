# Sift CyberStation

A portable, USB-bootable security auditing platform: a minimal Debian live
image with LUKS-encrypted persistence, an overlay root, and a scope-gated
systemd pipeline that orchestrates discovery, [Sift](https://github.com/asadbekabdulboqiyev/sift)
execution, and report generation.

Use it only on networks and machines you own or are explicitly authorized to test.

## Features

- **Boots almost anywhere** - GRUB for UEFI (including Apple/Mac EFI fallback
  path), legacy BIOS, from a single USB stick.
- **Encrypted persistence** - LUKS2 partition unlocked by the initramfs before
  the main system starts; app data, scan results and reports survive reboots.
- **RAM-first operation** - read-only squashfs lower layer with either an
  encrypted persistence upper layer or a tmpfs upper layer. Nothing is written
  to the host machine's internal disk (`noresume`, swap masked, `/tmp` and
  `/var/tmp` on tmpfs).
- **Scope-gated pipeline** - `network-online.target` -> nmap discovery ->
  Sift -> report. Every stage refuses to run unless `scope.conf` declares an
  unexpired authorization with concrete targets.
- **Integrity logging** - boot-time SHA-256 manifests of key files on the
  encrypted partition, verified against a reviewed baseline.
- **Operator TUI** - auto-login on the console starts a menu: pipeline status,
  scope editing, persistence creation, baseline creation, logs, reports.

## Capabilities

### Installed toolset (Debian bookworm, amd64)

| Category | Tools |
|----------|-------|
| Recon / network | `nmap`, `masscan`, `netdiscover`, `arp-scan`, `hping3`, `dig`/`nslookup`, `whois`, `smbclient`, `ldap-utils`, `snmp` |
| Web / service testing | `whatweb`, `gobuster`, `ffuf`, `sqlmap`, `dirb` (wordlists) |
| Traffic capture / analysis | `tcpdump`, Scapy (`python3-scapy`), `nc`, `socat` |
| Password auditing | `hashcat` (CPU OpenCL via pocl), `john`, wordlists from `dirb`/`john-data` |
| Wireless | `aircrack-ng`, `iw`, `wireless-tools`, `macchanger`, `rfkill` (needs a compatible adapter) |
| Forensics / IR | `yara`, `binwalk`, `sleuthkit`, `testdisk`, `foremost`, `chkrootkit`, `rkhunter`, `aide` |
| System hardening | `lynis`, `usbguard` (installed, enabled on demand), `nftables` |
| Persistence / crypto | `cryptsetup`, `e2fsprogs`, `dosfstools` |
| Developer utilities | `python3`, `git`, `curl`, `jq`, `tree`, `tmux`, `htop`, `nano`, `less`, `rsync`, `openssh-client` |

### Sift binaries (`/opt/sift`)

`Sift` (main CLI, `sift help` / `sift run ...`), `Sift-scan`, `Sift-master`,
`Sift-worker` (distributed load testing), `Sift-replay`, `Sift-dashboard`,
plus lowercase symlinks. Scenario format: `/etc/sift/scenario.example.yaml`.

### Operator TUI (`audit-tui`)

1. Pipeline status (all units)
2. Edit authorized scope
3. Start the pipeline
4. View stage logs
5. Last report
6. Integrity verify
7. Wipe the RAM session (reboot)
8. Create encrypted persistence (reboot after)
9. Create the integrity baseline

### Data locations (on encrypted persistence)

| Path | Contents |
|------|----------|
| `/var/log/audit` | stage logs, `pipeline.status`, nmap output |
| `/srv/audit-reports` | timestamped reports with SHA-256 manifests, integrity logs |
| `/opt/sift` | Sift binaries and configuration |
| `/root` | operator home |

## Hardware

- x86_64 machine (Apple Silicon Macs cannot boot this image).
- USB flash drive, 8 GB or larger (erased during setup).
- Wired network is configured automatically via DHCP (`systemd-networkd`).

## Repository layout

| Path | Contents |
|------|----------|
| `01-image/` | live image build (`build-artifacts.sh` for the Docker path, `build-live.sh` for native Linux), package set, GRUB installer |
| `02-persistence/` | LUKS setup, initramfs unlock script and hook |
| `03-systemd/` | pipeline units, stage scripts, scope gate, operator TUI |
| `04-ram/` | initramfs overlay root, kernel parameters, tmpfiles |
| `05-integrity/` | boot hashing, baseline verification, security review |
| `sift/` | Sift binaries (not committed - see `sift/bin/.gitkeep`) |

## Build

### macOS host (Docker required)

The Linux build steps cannot run natively on macOS. The artifacts are built in
an amd64 Debian container and written to the USB from macOS:

```sh
bash 01-image/build-usb-macos.sh ~/usb-build
sudo bash 01-image/write-usb-macos.sh /dev/diskX ~/usb-build/out
```

### Linux host

```sh
sudo bash 01-image/build-live.sh /dev/sdX ~/usb-build
sudo bash 02-persistence/setup-luks.sh /dev/sdX3
sudo bash 01-image/install-grub.sh /dev/sdX ~/usb-build
```

### Sift binaries

`/opt/sift` expects prebuilt binaries. Build them from the Sift repository and
place them in `sift/bin/` before building the image:

```sh
git clone https://github.com/asadbekabdulboqiyev/sift
cd sift && ./scripts/build-all.sh
cp bin/Sift* <this-repo>/sift/bin/
```

## First boot

The operator TUI starts automatically on tty1 after auto-login:

1. Menu **8** - create the encrypted persistence (the USB is detected
   automatically; enter the LUKS passphrase). Reboot.
2. Boot the **persistent (LUKS)** entry and enter the passphrase.
3. Menu **9** - create the integrity baseline.
4. Menu **2** - fill `/etc/audit/scope.conf`:
   `AUTHORIZED=yes`, `AUTHORIZED_BY`, `EXPIRES` (YYYY-MM-DD), `TARGETS`.
5. Set `/etc/sift/scenario.yaml` from `/etc/sift/scenario.example.yaml`.
6. Menu **3** - start the pipeline.

## Verification

- Boot tests: QEMU BIOS and UEFI firmware, reaching a login prompt with no
  failed units.
- `verify-integrity` - compares key files with the last known-good baseline
  (exit bitmask: 1 changed, 2 missing, 4 new, 8 no baseline).
- `cat /var/log/audit/pipeline.status` - per-stage exit codes.

## Security model

- The scope gate protects against mistakes, not a hostile local root: anyone
  with physical access boots as root (auto-login). Audit data stays behind LUKS.
- GRUB is unauthenticated; the kernel command line is editable. The encrypted
  data is not readable without the passphrase.
- See `05-integrity/SECURITY-REVIEW.md` for the full list of fixes and
  residual risks.

## Updating

- **Sift only:** copy the new binaries to `/opt/sift/` on the running system
  (persisted) or refresh `sift/bin/` and rebuild.
- **Full image:** rebuild and rewrite partitions 1-2; the encrypted partition 3
  is preserved as long as the partition layout is unchanged.
- Planned: signed update bundles (`ROADMAP.md`).

## License

Apache-2.0. Bundled Debian packages and Sift retain their own licenses
(see `NOTICE`).
