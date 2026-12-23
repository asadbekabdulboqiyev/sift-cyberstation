# Security review - portable audit USB

Concrete findings and fixes. Design: squashfs lower, encrypted persistence
upper, systemd pipeline gated by scope.conf.

## Fixed in this build

1. **Passphrase handling** - entered only at the initramfs console
   (`local-top/luks-persist`), echo disabled, piped to `cryptsetup --key-file=-`
   via printf (no temp file, no argv, never in grub.cfg).
2. **Hibernation resume from host disk** - `noresume` boot param +
   `RESUME=none` (`01-image/build-live.sh`). Swap masked:
   `03-systemd/install.sh` links `swap.target -> /dev/null`.
3. **Unattended scanning** - every stage has
   `ConditionPathExists=/etc/audit/scope.conf` and
   `ExecStartPre=scope-check`. `scope-check` refuses unless `AUTHORIZED=yes`,
   `AUTHORIZED_BY` set, `EXPIRES` unexpired, `TARGETS` non-empty and not
   `0.0.0.0/0`/`::/0`/`*`.
4. **Sensitive output** - nmap/Sift output only under `/var/log/audit` and
   `/srv/audit-reports` (bind-mounted from encrypted persistence, 0700/0750).
   Journal is volatile (`Storage=volatile`), so no audit data lands on an
   unencrypted filesystem.
5. **Services logging before persistence is mounted** - units have
   `ExecStartPre=/bin/mountpoint -q /var/log/audit` (report-gen checks
   `/srv/audit-reports`), so they fail fast instead of logging to the overlay.
6. **Baseline trust** - `boot-hash` never creates the baseline silently; it
   exits 8 with a warning (`integrity.service` has `SuccessExitStatus=0 8`).
   Operator creates it once with `boot-hash --create-baseline` after review;
   `verify-integrity --update-baseline` only after a reviewed diff.
7. **Hash log permissions** - `integrity` dir 0700, baseline and manifests
   0400, single-writer via `flock` on `$BASE/.lock`.
8. **Log growth** - manifests pruned to the last 50; journal capped 256M.
9. **usbguard** - installed but not enabled at boot: an empty policy would
   block USB keyboards and the boot stick. Enable on the target after
   `usbguard generate-policy > /etc/usbguard/rules.conf`.
10. **Background apt timers** masked (`apt-daily*`) and unneeded setuid bits
    removed (`fusermount3`, `ntfs-3g`, `mount`, `umount`, `ssh-keysign`);
    root keeps working without them.

## Residual risks (operator must accept)

1. **Scope gate is advisory against accidents, not a hostile local root.**
   Anyone with root on the live system can edit scope.conf or start stages
   manually. Fix if needed: run stages as a dedicated `audit` user and make
   scope.conf root-owned 0600 (nmap uses `-sT`, so no root is required).
2. **GRUB is unauthenticated.** Someone with USB access can edit the kernel
   cmdline (e.g. `tc_luks=0`). They cannot read persistence without the LUKS
   passphrase, but they can run the live system. Fix if needed: GRUB password
   (`grub-mkpasswd-pbkdf2` + `set superusers`) or UEFI secure boot.
3. **No image signature.** Verify the squashfs hash out-of-band before boot
   (`sha256sum live/filesystem.squashfs` against a value you recorded at build).
4. **LUKS passphrase strength is the only barrier** to persistence data.
   Use a long passphrase; the header is LUKS2/argon2id by default.
5. **USB controller/DMA** - evil-maid style attacks on the USB are out of
   scope; do not leave the drive unattended.
6. **Persistence overlay means root-level compromise persists across boots.**
   After any suspicious session: boot the RAM-only entry and re-verify
   (`verify-integrity`) before trusting the persistent environment.

## Authorization

Use only on networks/machines owned by the operator or covered by written
authorization. scope.conf records who authorized and until when.
