# ROADMAP - Sift CyberStation USB Audit Platform

Prioritized plan for the next strong upgrades. P0 = worth having for the
olympiad demo, P1 = hardening, P2 = nice to have. Each item lists concrete
files so it can be executed as-is.

## P0 - demo-critical

### 1. dm-verity for the squashfs root
Read-only root is currently trusted implicitly. Add a verity hash tree so any
modification of `filesystem.squashfs` is detected at boot.
- Files: `01-image/verity-setup.sh` (build the hash tree + root hash),
  `02-persistence/initramfs/scripts/local-top/verity` (verify before use),
  boot param `tc_verity=1 tc_verity_root=<hash>` in `grub.cfg`.
- Effort: M. Risk: kernel cmdline is editable; pair with a signed grub.cfg
  later (P1).

### 2. Scope-enforced network namespace
Even with `scope-check`, a misconfigured tool could scan outside TARGETS.
Run the pipeline in a netns whose only allowed destination is the scope CIDR.
- Files: `03-systemd/scope-netns.service` (ip netns + veth),
  `03-systemd/bin/scope-firewall` (nftables rules generated from scope.conf:
  default drop, accept TARGETS/PORTS, accept DNS to the configured resolver),
  `sift-exec.service` / `nmap-discovery.service` get `NetworkNamespacePath=`.
- Effort: M. Risk: breaks DNS; test with a local lab network.

### 3. Operator TUI
`whiptail` menu on the console: pick scope profile, show pipeline status,
tail logs, open the last report, wipe the RAM session (reboot).
- Files: `03-systemd/bin/audit-tui`, unit `audit-tui.service` (getty override
  or manual start).
- Effort: S.

### 4. Plugin stage architecture
Stages become drop-in scripts instead of hardcoded units:
`/etc/audit/stages.d/<stage>/<NN>-*.sh`, executed in order by one runner.
Sift becomes one plugin, so new tools (nuclei, ffuf, nikto) are added by
dropping a file.
- Files: `03-systemd/bin/stage-runner`, `03-systemd/stages.d/` examples,
  unit template `audit-stage@.service`.
- Effort: M.

## P1 - hardening

5. **Signed integrity baseline** - sign `baseline.sha256` with the operator's
   GPG key; `verify-integrity` refuses unsigned baselines. Files:
   `05-integrity/boot-hash.sh`, `05-integrity/verify.sh`.
6. **Signed update bundles** - `update.sh` accepts only minisign/GPG-signed
   tarballs for `/opt/sift` and `/etc/audit`. Files: `03-systemd/bin/update.sh`.
7. **Findings pipeline** - parse nmap XML to `findings.jsonl`, add severity,
   produce Markdown/HTML report with a MITRE-style technique column.
   Files: `03-systemd/bin/findings-parse`, `03-systemd/bin/report-gen`.
8. **systemd credentials** - move any future secrets from
   `EnvironmentFile=` to `LoadCredential=`. Files: units + `audit-env.conf`.
9. **QEMU boot test in CI** - build artifacts, boot the image with TCG,
   assert `multi-user.target` and that the pipeline is scope-gated.
   Files: `ci/boot-test.sh`, `.github/workflows/build.yml`.
10. **Hardware watch** - udev rule logs USB/PCI changes during an audit into
    `pipeline.status`. Files: `03-systemd/99-audit-hotplug.rules`.

## P2 - nice to have

11. Persistence health: fsck at boot, hardlink snapshots of reports,
    encrypted backup to a second LUKS USB (`02-persistence/backup.sh`).
12. Multiple scope profiles: `/etc/audit/scopes/<name>.conf`, each with
    authorization metadata and expiry.
13. Time integrity: chrony with offline fallback, record clock source in
    each report.
14. Air-gap mode: `rfkill` all radios from the TUI.
15. Uzbek UI/report templates (`LANG=uz_UZ.UTF-8`).

## Order of execution

1. Finish the current USB build and boot it.
2. P0.4 (plugin runner) first: the other items slot into it.
3. P0.2 (scope netns) with a local lab network.
4. P0.1 (dm-verity) + P1.5 (signed baseline).
5. P0.3 (TUI) and P1.9 (CI boot test) for the demo.

## Needs from the operator

- An x86_64 Linux host/VM for the final USB write (or this Docker path).
- A lab network you own for testing the scanner pipeline.
- A GPG key for signing the baseline and update bundles (P1).
