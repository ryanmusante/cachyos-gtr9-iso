# Changelog

All notable changes to this project will be documented in this file.

The format is based on [Keep a Changelog](https://keepachangelog.com/en/1.1.0/).
Versions are `MAJOR.MINOR.PATCH` (with one historical `-r1` content revision at `7.195.0-r1`) and mirror the paired [ry-install](https://github.com/ryanmusante/ry-install) and [ry-verify](https://github.com/ryanmusante/ry-verify) profile releases. Releases `7.195.0` and earlier predate the public GitHub repository history.

## [Unreleased]

## [7.312.0] - 2026-12-25

### Added

- Handle `SIGINT`, `SIGTERM` and `SIGHUP` explicitly in `setup.fish` (removing `.ry-iso-build.XXXXXXXX` because Fish skips `fish_exit` on unhandled `SIGTERM` and `SIGHUP`) and standardize `129`, `130` and `143` signal exit codes across all four scripts.
- Pre-create `/boot/loader/entries` (with a symlink guard on `/boot/loader` and `/boot/loader/entries`) before `pacman` transactions and `sdboot-manage gen` in `ry-install-post.sh`, satisfying `systemd-boot-manager` 26 (`sdboot-manage:390`).
- Parse Boot Loader Specification `.conf` files identically to `systemd-boot` 262 and `ry-verify` 7.312.0 (`_vsb_entry_read`): stop at NUL bytes, split on CR or LF, strip outer double quotes (and single quotes on `systemd` 260+), skip foreign `architecture` entries, fold FAT32 uppercase entry filenames, reject empty or mixed-target entries, and fail if any trailing kernel command-line token overrides a profile parameter (`_kp_last`) or effective `root=` target.
- Require every installed native kernel package in `/usr/lib/modules/*/pkgbase` (filtering out unreferenced `kernel-modules-hook` leftovers and exempting `linux-cachyos-eac` plus UKI-preset kernels) to produce a verified non-fallback BLS entry on `/boot`.
- Distinguish missing cached `sudo` credentials on unreadable root-owned directories (such as `0700` `/boot`) from missing host files in `setup.fish` using non-interactive `sudo -n` probes that never stall or mutate sudo tickets during `--dry-run`.

### Changed

- Pin [ry-install 7.312.0](https://github.com/ryanmusante/ry-install/tree/82d7513c05cd9b9bd527f99461a3b078e2c1503b) (`82d7513c05cd9b9bd527f99461a3b078e2c1503b`, SHA-256 `d469d26f23fb3ffce50f728fc436a5e5ec4b854cb2c6f08749e33a5edc5d8e0a`) and [ry-verify 7.312.0](https://github.com/ryanmusante/ry-verify/tree/b179ac7684b4d2e9bcb17cbf57a0a9ba9d2a9359) (`b179ac7684b4d2e9bcb17cbf57a0a9ba9d2a9359`, SHA-256 `76de80414cbd40ba6506913873e31fb9b66dd21c2d153b8ac2a8201d0f9c8605`).
- Pin [CachyOS-Live-ISO](https://github.com/CachyOS/CachyOS-Live-ISO/tree/8881bd4bea1f00efdfc27152e2ad44307de808df) to `8881bd4bea1f00efdfc27152e2ad44307de808df` (`pacman.conf` sync for Pacman 7.1, non-graphical GRUB boot entry and removal of unused live helper scripts).
- Update the 17-file static generator reference digest (`STATIC_SHA`) to `b82e57294bd407cb3e7e6871449e7bb298e6b042ba07e0a1a90790ecdea812d3` for the `7.310.0`–`7.312.0` `99-ry-perf.rules` and `nftables.conf` comment updates.
- Pass only missing `PKGS_ADD` and `EXPECTED_VULKAN_PKGS` targets to `pacman -Syu` and `pacman -Syyu` in `ry-install-post.sh` so `IgnorePkg` entries and newer local builds stay undisturbed (matching `ry-install` 7.310.0+).
- Stage payload manifests and relative `sha256sum` checks via `env -C` in `setup.fish` without mutating the shell's working directory, bound `mkinitcpio`, `sdboot-manage` and `bootctl` under explicit `SIGINT` timeouts, preserve `instances:` list indentation in `ry-calamares-register.sh`, and invoke `sdboot-manage --esp-path=/boot gen` under `LC_ALL=C.UTF-8`.
- Migrate `CHANGELOG.txt` to `CHANGELOG.md` in [Keep a Changelog 1.1.0](https://keepachangelog.com/en/1.1.0/) format and align `README.md` structure, requirements, exit-code tables and alerts with `ry-install` and `ry-verify`.

### Fixed

- Restore synchronous `tee` stdout/stderr draining on exit in `ry-install-post.sh`: save descriptors `3` and `4`, track both `tee` child PIDs, close pipe writers and `wait` inside `cleanup()` so final diagnostic lines never drop and open descriptors cannot hold `$root` busy during Calamares `umount`.
- Refuse Btrfs subvolume roots (`FSROOT != /`) in `ry-install-stage.sh` in addition to checking the default subvolume ID, matching `ry-install` 7.310.0+ (`_ir_check_root_layout`), use raw `lsblk -dnro PARTTYPE` output, and emit explicit logged errors when `/boot` is not a block device or `btrfs` queries fail.
- Normalize outer single or double quotes on `UUID=`, `PARTUUID=` and `LABEL=` selectors and lowercase target root UUIDs before writing `/etc/kernel/cmdline` in `ry-install-post.sh` (preventing case-sensitive `sdboot-manage` duplicate `root=` emission), strip `.conf` and `-fallback` suffixes case-insensitively on FAT32 ESPs, and restore `nullglob` and `nocaseglob` after entry inspection.
- Strip `#` comments before extracting `VERSION` (including inline or pre-release declarations under `--force`) and `_RY_MANAGED_FILE_COUNT` in `setup.fish`, exit `1` if `--help` or `--version` fails writing to a broken output stream, and remove 0-byte destination stubs immediately if `sudo cat` fails in `copy_into_tree`.
- Preserve the original non-zero exit status across `cleanup()` in `ry-install-stage.sh` and `ry-calamares-register.sh` even when a rollback `mv` fails under `set -e`.

### Security

- Switch `setup.fish` shebang to `#!/usr/bin/env -S fish --no-config`, invoke `ry-verify.fish` with `--no-config`, clear `CDPATH` and `GREP_OPTIONS`, enforce `umask 022` at startup, recheck symlink status immediately before staging in `copy_into_tree`, reject symlinked `archiso` patch targets and set explicit `0644`/`0755` modes on staged payload files.
- Lock `PATH=/usr/local/sbin:/usr/local/bin:/usr/bin` and `LC_ALL=C` across `ry-calamares-register.sh`, `ry-install-stage.sh` and `ry-install-post.sh`, validate `/var/log/ry-install-post.log` (`0:0`, `nlink == 1`, non-symlink, no group/world write bits) before opening `tee` pipes, verify ancestor directory ownership and non-writability inside `user_write`, reject symlinks on Calamares module paths, and unset inherited `SYSTEMD_ESP_PATH`, `SYSTEMD_XBOOTLDR_PATH`, `SYSTEMD_RELAX_ESP_CHECKS` and `SYSTEMD_RELAX_XBOOTLDR_CHECKS` overrides.
- Validate the Calamares target desktop username with a whole-string POSIX `case` guard (rejecting `root`, embedded newlines, backslashes and metacharacters) before passing `-v u="$target_user"` to `awk` in `ry-install-stage.sh`.

## [7.309.0] - 2026-12-07

### Added

- Stage all three user configurations (adding `~/.config/wireplumber/wireplumber.conf.d/51-ry-bluez-roles.conf` alongside `10-environment.conf` and `MangoHud.conf`) and 14 static system files, generating `/etc/kernel/cmdline` from the target root UUID.
- Verify all 17 staged static files against an independent `STATIC_SHA` (`db252eef9e0f22fb9a34e8ab7b185e3acea286f136a6e66c3d41f6e5499294c0`) rendered from the upstream generators, including on `--force` runs when script hashes match.
- Generate `system.paths`, `user.paths`, `profile.env` and a complete 26-file `payload.sha256` manifest verified both on the live ISO and after copying to the target root.
- Add `--dry-run` and `--replace` (retaining `cachyos-custom-iso.previous.XXXXXXXX` before publishing) under an advisory directory `flock`, plus `~/src` checkout discovery.
- Add pre-transaction initramfs recovery snapshots under `/var/lib/ry-install-iso/package-recovery/` and publish write-once `.ry.orig`, `.ry.absent` and rolling `.ry.bak` boot and `fstab` backups to both `/var/lib/ry-install-iso/backups/` and `~/ry-install/backups/`.

### Changed

- Pin `ry-install` `7.309.0` (`72389257f3cfd604e6fa9fac1d21f36bb1002561`), `ry-verify` `7.309.0` (`39caf4042bb16fd809f4f6ac4b010eb63b87f3b4`) and `CachyOS-Live-ISO` (`6366e766ee7e4db6b537d4d20e2ae42d3caff747`), superseding the November `7.302.0` / `7.195.0-r1` snapshot.
- Parse literal upstream declarations independently from both `ry-install.fish` and `ry-verify.fish` and require exact agreement before staging.
- Include `vulkan-radeon` and `lib32-vulkan-radeon` (`EXPECTED_VULKAN_PKGS`) alongside the 18 `PKGS_ADD` packages in the live ISO package list and comment out active `PKGS_DEL` entries.
- Set per-command `timeout: 0` in `shellprocess-ry-install.conf` with a two-hour `SIGINT` (+10-minute kill) ceiling per `pacman` transaction inside `ry-install-post.sh`.

### Fixed

- Inspect `pacman` transaction logs for post-transaction hook and scriptlet errors (`error:` / `==> ERROR:`), retain recovery snapshots when `db.lck` remains held, and scope `--ask=4` conflict replacements strictly to missing profile targets after an independent `-Syu`.
- Validate target root storage topology (rejecting LUKS/LVM/dm/mdraid and ZFS), verify EFI System Partition type GUID/ID and `vfat`/`msdos` mount at `/boot`, and cross-check live observed root UUID against target `/etc/fstab`.
- Validate generated systemd-boot BLS entries, kernel and initramfs image paths on `/boot`, `rw` access, target root UUID selection and all 15 profile kernel parameters before reporting completion.
- Write user files inside an unprivileged `chroot --userspec="$uid:$gid"` subshell with `umask 077` and sibling temporary files so root never follows symlinks inside a reused home directory.

## [7.195.0-r1] - 2026-08-30

### Added

- Add `ry-install-stage.sh` (`dontChroot: true`) to bridge online `pacstrap` installations—where the live `airootfs` squashfs is never unpacked onto the target—by copying `/usr/local/share/ry-install` to the target, installing target binaries into `/usr/local/bin`, running `ry-install-post.sh` in `chroot` and writing user configs at `0600`.
- Add `LICENSE` (MIT), matching both upstream repositories.
- Record `RY_STAGED_COUNT` and `RY_USER_COUNT` in `profile.env` and verify `COUNTRY` in staged `/etc/iw-regdomain`.

### Changed

- Content revision at the `7.195.0` upstream pin verified against `CachyOS-Live-ISO` `master`, `mkarchiso` and `cachyos-calamares-next` `3.4.2-13`.
- Anchor Calamares module placement on `- umount` rather than `- bootloader` so `shellprocess@ry-install` runs as the final `exec` step after `bootloader`, `services-systemd`, `/etc/skel` copy and `shellprocess@enable_ufw`.
- Derive `profiledef.sh` `file_permissions` entries (`0:0:755`) and user overlay paths dynamically from the payload script list and `USER_DESTINATIONS`.
- Increase `shellprocess-ry-install.conf` timeout from `900` to `1800` seconds to cover chroot package installation, and tee `buildiso.sh` output to `build.log` in operator instructions.

### Removed

- Remove stale `ry-install-firstboot.sh` and `ry-install-firstboot.service` files that were still shipping from `v3.8.2` with nonexistent `--verify-static` flags.
- Remove `95-ry-install-calamares.hook` (build-time pacman hooks cannot survive `calamares-online.sh` reinstalling `cachyos-calamares-next` and overwriting package-owned files before launching Calamares).
- Remove the `etc/skel` overlay (`mkarchiso` copies `airootfs` with `cp -af --no-preserve=ownership,mode`, causing user files to land at `0644` and fail `ry-verify`).

### Fixed

- Patch `calamares-online.sh` directly in the ISO tree to invoke `ry-calamares-register.sh` after copying `/etc/calamares/settings.conf` and immediately before `exec pkexec-wrapper calamares`, failing closed if the launcher structure changes.
- Write both `instances:` and `sequence:` entries into `/etc/calamares/settings.conf` in `ry-calamares-register.sh` (custom `shellprocess` instances require both).
- Install `PKGS_ADD` inside the target chroot before enabling systemd units or running `mkinitcpio -P` so `nftables.service` and `mkinitcpio-firmware` exist on online netinstall targets.
- Resolve target root UUID outside the chroot via `RY_ROOT_UUID` (`findmnt -no UUID /` inside a chroot reads the live ISO's mount table).
- Make incomplete staging a hard error in `setup.fish`, strip inline comments per continuation line before joining arrays, and replace `%self` with `$fish_pid` for Fish 3.6–4.0 compatibility.

## 7.195.0 - 2026-08-30

### Added

- Bundle `ry-verify.fish` alongside `ry-install.fish` and enforce lockstep version verification across both repositories (`RY_INSTALL_PATH` and `RY_VERIFY_PATH` overrides added).
- Add a pre-staging `ry-verify.fish --verify` host integrity gate (bypassable only with `--force`).
- Generate `profile.env` as a standalone sourced manifest so `ry-install-post.sh` remains byte-identical between the repository and the built ISO.
- Rewrite `ext4` rows in `/etc/fstab` to `noatime,lazytime,commit=10` with `/etc/fstab.ry.bak` backup, remove `/etc/mkinitcpio.conf.d/archiso.conf`, and mark `PKGS_ADD` packages `--asexplicit` before removing `PKGS_DEL`.
- Add `ry-calamares-register.sh` and initial Calamares hook scaffolding.

### Changed

- Re-version the bundle from `3.8.2` to `7.195.0` to mirror the split `ry-install` and `ry-verify` repositories.
- Stage system files under `usr/local/share/ry-install/system` instead of overlaying `airootfs/etc` and `airootfs/boot` directly onto the live environment.
- Derive all managed destinations, `EXPECTED_SERVICES` (5), `MASK` (11), `PKGS_ADD` (17), `PKGS_DEL` (9) and kernel parameters (14) dynamically from `ry-install.fish`.
- Pass `--preserve-root --` to `rm -rf` and increase `shellprocess-ry-install.conf` timeout from `600` to `900` seconds.

### Removed

- Remove `ry-install-firstboot.sh` and `ry-install-firstboot.service` from the workflow (both upstream Fish scripts refuse root execution with exit `2` and non-TTY `sudo -v` prompts with exit `3`).
- Remove `ssh-agent.service` and `10-ssh-auth-sock.fish` user preset/skel files and the `@@KERNEL_PARAMS@@` / `@@MASK@@` / `@@PKGS_DEL@@` `sed` placeholder injection mechanism.

### Fixed

- Remove nonexistent `--verify-static`, `--verify-runtime`, `--diff` and `--all` CLI flags and stale 16-file hardcoded path lists.
- Strip trailing `#` comments in multi-line Fish array extraction, avoid `'\'` collapse in single-quoted Fish strings, return `0` explicitly from non-TTY message helpers, and resolve `SCRIPT_DIR` to an absolute path via `realpath`.

## 3.8.2 - 2026-03-19

### Changed

- Document `--sudo` directory creation semantics in `setup.fish`, dual-`tee` log interleaving and service-list coupling in `ry-install-post.sh`, `command -v` checks in `ry-install-firstboot.sh`, and approximate upstream line counts in `README.md`.

### Fixed

- Guard extracted Fish variable values against `|` before `sed` placeholder substitution in `setup.fish`.
- Surface `git checkout` stderr diagnostics on fallback branch switches and make zero-match `grep` pipeline intent explicit with `; or true`.

## 3.8.1 - 2026-03-19

### Changed

- Restructure `sdboot-manage` update handling in `ry-install-post.sh` and stop suppressing `systemctl disable` stderr in `ry-install-firstboot.sh`.

### Fixed

- Close stdout/stderr descriptors and wait for `tee` process-substitution children before exiting `ry-install-post.sh` and `ry-install-firstboot.sh` so final log lines are not lost.
- Match commented `#LINUX_OPTIONS=` lines when checking `/etc/sdboot-manage.conf`, comply with [no-color.org](https://no-color.org/) via `set -q NO_COLOR` in `setup.fish`, and cap `_extract_fish_var` to the first declaration with `head -1`.

## 3.8.0 - 2026-03-19

### Added

- Verify and inject `LINUX_OPTIONS` in `/etc/sdboot-manage.conf` alongside `/etc/kernel/cmdline` generation (`sdboot-manage` v21 read `LINUX_OPTIONS` rather than `/etc/kernel/cmdline`), and document timeout budgets in `shellprocess-ry-install.conf` and `README.md`.

### Fixed

- Detect CachyOS's `archiso/packages_desktop.x86_64` rename with automatic fallback to `archiso/packages.x86_64` in `setup.fish`.

## 3.7.14 - 2026-03-19

### Fixed

- Add idempotency guard to `profiledef.sh` `file_permissions` insertion in `setup.fish` so repeated `--force` runs do not duplicate entries, and remove duplicate `mkdir` instructions in `README.md`.

## 3.7.13 - 2026-03-16

### Added

- Add persistent `/var/log/ry-install-firstboot.log` logging and `warn()` stderr helper to `ry-install-firstboot.sh`, `/etc/kernel/cmdline` post-write UUID read-back assertions and enabled/masked unit counters to `ry-install-post.sh`, argument validation in `_extract_fish_var`, and version/license badges in `README.md`.

### Changed

- Batch sequential `mkdir -p`, `sed -i`, package-append and `chmod` invocations in `setup.fish` to reduce process forks.

### Fixed

- Replace Bash-only `${indent}` and `\$` syntax inside `setup.fish` `sed` expressions with a portable `sed` script.
- Route all progress, `argparse` diagnostic and `set_color` escape output to `stderr` (`isatty stderr`) so `stdout` pipes stay uncorrupted, stop suppressing `systemctl mask` and `pacman -Rns` stderr in `ry-install-post.sh`, and preserve stdout/stderr stream separation in `ry-install-firstboot.sh`.

## 3.7.0 - 2026-03-09

### Added

- Initial release of `setup.fish`, `ry-install-post.sh`, `ry-install-firstboot.sh`, `ry-install-firstboot.service`, `shellprocess-ry-install.conf` and `README.md` for building a custom Beelink GTR9 Pro CachyOS ISO.

[Unreleased]: https://github.com/ryanmusante/cachyos-gtr9-iso/compare/eccccd3431fbf21c6215a27e6871047388908af8...HEAD
[7.312.0]: https://github.com/ryanmusante/cachyos-gtr9-iso/compare/eccccd3431fbf21c6215a27e6871047388908af8...HEAD
[7.309.0]: https://github.com/ryanmusante/cachyos-gtr9-iso/compare/d969c92ef26207e95721ce72c03443e73ecaca8f...eccccd3431fbf21c6215a27e6871047388908af8
[7.195.0-r1]: https://github.com/ryanmusante/cachyos-gtr9-iso/tree/d969c92ef26207e95721ce72c03443e73ecaca8f
