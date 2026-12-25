# cachyos-gtr9-iso

**Version 7.312.0** · [Changelog](CHANGELOG.md) · [License](LICENSE)

`cachyos-gtr9-iso` prepares a custom CachyOS desktop ISO build tree from an already-configured Beelink GTR9 Pro (AMD Ryzen AI Max+ 395, Radeon 8060S `gfx1151`, Strix Halo). The resulting live image registers a Calamares `shellprocess` stage that deploys the full [ry-install](https://github.com/ryanmusante/ry-install) system and user profile onto the target during installation and installs `ry-install.fish` and [ry-verify.fish](https://github.com/ryanmusante/ry-verify) into `/usr/local/bin` for post-boot verification and maintenance.

[Source Revisions](#source-revisions) · [Requirements](#requirements) · [Prepare the Tree](#prepare-the-tree) · [Build the ISO](#build-the-iso) · [Test in a VM](#test-in-a-vm) · [Install](#install) · [Profile Contents](#profile-contents) · [Verification](#verification) · [Troubleshooting](#troubleshooting)

## Source Revisions

`ry-install` and `ry-verify` share a lockstep profile version while maintaining independent Git histories. `setup.fish` verifies both raw script SHA-256 digests, checks declaration parity across all nine profile lists (`SYSTEM_DESTINATIONS`, `USER_DESTINATIONS`, `KERNEL_PARAMS`, `COUNTRY`, `PKGS_ADD`, `EXPECTED_VULKAN_PKGS`, `PKGS_DEL`, `MASK` and `EXPECTED_SERVICES`), and compares the 17 staged static files against an independent generator digest (`STATIC_SHA`) before publishing the ISO build tree.

| Upstream Repository | Pinned Git Commit | Raw Script / Reference SHA-256 |
|---|---|---|
| [ry-install 7.312.0](https://github.com/ryanmusante/ry-install/tree/82d7513c05cd9b9bd527f99461a3b078e2c1503b) | `82d7513c05cd9b9bd527f99461a3b078e2c1503b` | `d469d26f23fb3ffce50f728fc436a5e5ec4b854cb2c6f08749e33a5edc5d8e0a` |
| [ry-verify 7.312.0](https://github.com/ryanmusante/ry-verify/tree/b179ac7684b4d2e9bcb17cbf57a0a9ba9d2a9359) | `b179ac7684b4d2e9bcb17cbf57a0a9ba9d2a9359` | `76de80414cbd40ba6506913873e31fb9b66dd21c2d153b8ac2a8201d0f9c8605` |
| [CachyOS-Live-ISO](https://github.com/CachyOS/CachyOS-Live-ISO/tree/8881bd4bea1f00efdfc27152e2ad44307de808df) | `8881bd4bea1f00efdfc27152e2ad44307de808df` | 17-file `STATIC_SHA`: `b82e57294bd407cb3e7e6871449e7bb298e6b042ba07e0a1a90790ecdea812d3` |

Online installations pull live packages and `cachyos-calamares-next` settings from CachyOS mirrors at install time, then apply the pinned GTR9 Pro profile inside the target before unmounting.

## Requirements

| Scope | Requirement |
|---|---|
| Build host | Configured, rebooted GTR9 Pro running fully updated CachyOS, logged in as the regular desktop user whose three `~/.config` profile files are deployed. If a host update changed the kernel or profile, reboot and run `ry-verify.fish --verify` first. |
| Build environment | `fish` 3.6 or newer (default `regex-easyesc`), GNU coreutils (`env -C`, `realpath`, `sha256sum`), `awk`, `sed`, `grep`, `find`, `flock`, `git`, `pacman`, `systemd` and `sudo`. Keep the bundle in a directory path containing **no spaces** (required by `buildiso.sh` / `mkarchiso`). |
| ISO builder packages | `archiso`, `mkinitcpio-archiso`, `git`, `squashfs-tools` and `grub` (prefer an isolated build host or VM because upstream `util-iso.sh` can patch `/usr/bin/mkarchiso`). |
| Target boot & ESP | UEFI boot mode, **systemd-boot**, and a dedicated FAT32 EFI System Partition (`PARTTYPE` `c12a7328-f81f-11d2-ba4b-00a0c93ec93b` or `0xef`) mounted directly at **`/boot`** (no `XBOOTLDR`). |
| Target root storage | Plain **`ext4`** root filesystem on a local partition (recommended; receives `noatime,lazytime,commit=10` `fstab` tuning). A top-level Btrfs root (`FSROOT = /` set as the default subvolume) is also permitted without `ext4` `fstab` tuning, whereas Btrfs subvolume roots (`FSROOT != /`, including Calamares' default `@` Btrfs layout), ZFS and encrypted/mapped (`dm-crypt`, LVM, `md` RAID) roots are refused by both `ry-install-stage.sh` and `ry-install` 7.310.0+. |

## Prepare the Tree

> [!IMPORTANT]
> Run `setup.fish` **as your normal desktop user**, never as `root`. Pre-cache credentials with `sudo -v` so `setup.fish` can inspect `/boot/loader/loader.conf` on a `0700` ESP via `sudo -n` and run `ry-verify.fish --verify`.

Clone the pinned upstream repositories into `~/src` (or point `RY_INSTALL_PATH` and `RY_VERIFY_PATH` at existing checkouts; archive copies without `.git` directories also pass version and SHA-256 verification):

```fish
mkdir -p ~/src
git clone https://github.com/ryanmusante/ry-install.git ~/src/ry-install
git clone https://github.com/ryanmusante/ry-verify.git ~/src/ry-verify
git -C ~/src/ry-install switch --detach 82d7513c05cd9b9bd527f99461a3b078e2c1503b
git -C ~/src/ry-verify switch --detach b179ac7684b4d2e9bcb17cbf57a0a9ba9d2a9359
sha256sum ~/src/ry-install/ry-install.fish ~/src/ry-verify/ry-verify.fish
```

Preview the source checks without modifying disk state (`./setup.fish` uses `#!/usr/bin/env -S fish --no-config` to isolate user shell configuration):

```fish
set -gx RY_INSTALL_PATH ~/src/ry-install/ry-install.fish
set -gx RY_VERIFY_PATH ~/src/ry-verify/ry-verify.fish
fish --no-config setup.fish --version
sudo -v
fish --no-config setup.fish --dry-run
```

Prepare the build tree in `./cachyos-custom-iso` (checked out on local branch `gtr9-pro`):

```fish
fish --no-config setup.fish
```

Rebuild cleanly when `./cachyos-custom-iso` already exists:

```fish
fish --no-config setup.fish --replace
```

### Setup Options and Exit Codes

| Option / Exit Code | Behavior |
|---|---|
| *(no flags)* | Requires an unused `./cachyos-custom-iso` destination, exact `7.312.0` script and static payload hashes, and `ry-verify.fish --verify` exiting `0` (review any printed `WARN` lines). |
| `--dry-run` | Validates declarations, hashes and host file presence (via non-interactive `sudo -n` on `0700` `/boot`) without running the full verifier, acquiring the directory lock or cloning `CachyOS-Live-ISO`. |
| `--replace` | Builds and verifies a fresh staging tree first, retains the previous tree at `cachyos-custom-iso.previous.XXXXXXXX`, and atomically publishes the replacement. |
| `--force` | Permits unpinned upstream script versions or digests, skips the host verifier and implies `--replace`. Installer/verifier declaration parity, path safety and per-file checksums remain enforced (`STATIC_SHA` still applies whenever the pinned scripts are selected). |
| `-h`, `--help` / `-v`, `--version` | Prints usage or version to `stdout` and exits `0` (or `1` on a broken output stream). |
| Exit `0` / `1` / `2` / `128+N` | `0`: completed · `1`: validation, verifier, staging, lock or output failure · `2`: invalid CLI arguments or root invocation of verifier · `129`/`130`/`143`: cleaned up temporary staging tree after `SIGHUP`/`SIGINT`/`SIGTERM`. |

## Build the ISO

> [!WARNING]
> Upstream [`util-iso.sh`](https://github.com/CachyOS/CachyOS-Live-ISO/blob/8881bd4bea1f00efdfc27152e2ad44307de808df/util-iso.sh) resets its `build/` work directory and can modify `/usr/bin/mkarchiso` on the host. Use a dedicated build machine or VM if you want host `archiso` files untouched.

Install builder dependencies and inspect the patched checkout:

```fish
sudo pacman -S --needed archiso mkinitcpio-archiso git squashfs-tools grub
cd cachyos-custom-iso
git rev-parse HEAD
git status --short
git diff -- archiso
grep -nF ry-calamares-register archiso/airootfs/usr/local/bin/calamares-online.sh
```

Verify the staged payload inventory (`14` rows in `system.paths`, `3` in `user.paths`, `26` total entries in `payload.sha256`) and confirm the independent 17-file static reference digest (`b82e57294bd407cb3e7e6871449e7bb298e6b042ba07e0a1a90790ecdea812d3`):

```fish
pushd archiso/airootfs/usr/local/share/ry-install
wc -l system.paths user.paths
sha256sum --check --strict --quiet payload.sha256
set payload_status $status
set static_files (find system user -type f | env LC_ALL=C sort)
sha256sum -- $static_files | sha256sum
popd
printf 'payload=%s\n' $payload_status
```

Run the ISO build and capture both pipeline exit statuses (`tee` alone exits `0` even when `buildiso.sh` fails):

```fish
./buildiso.sh -p desktop -v 2>&1 | tee build.log
set build_status $pipestatus
printf 'builder=%s log=%s\n' $build_status
```

Expect `builder=0 log=0`. Verify that `mkarchiso` logged no permission errors and check the generated `.iso.sha256` digest inside `out/desktop/`:

```fish
grep -nF 'Cannot change permissions' build.log
pushd out/desktop
sha256sum -c -- *.iso.sha256
popd
```

Expect zero `grep` matches and `OK` from `sha256sum`. Always boot-test the built ISO image itself, as inspecting the git tree does not validate the packed SquashFS image.

## Test in a VM

Release `7.312.0` was validated across a multi-pass audit inside an isolated CachyOS/Arch Linux container (`systemd 262.2-1-arch`, `systemd-boot-manager 26-1`) across Fish `3.6.0` and CachyOS Fish `4.10.0`, GNU Bash `5.2.15` and `5.3.20`, Dash `0.5.13.5`, ShellCheck `0.12.0` (`-S style`), `shfmt` `3.14.1`, `yamllint` `1.38.0`, and `squashfs-tools` `4.7.5`. Validation covered hostile caller `umask 077`, concurrent `flock` contention, `SIGTERM` temporary-tree cleanup without `$PWD` drift, non-interactive `sudo -n` ESP checks, an XZ SquashFS round trip preserving all 26 payload digests and five `0755` executables, idempotent Calamares `settings_online.conf` YAML registration, 300 synchronous `tee` log-drain stress runs, CRLF/quoted/FAT32-uppercase/foreign-arch BLS parsing, UKI/removed-kernel module filtering, and positive/negative multi-kernel chroot installations. A full live ISO image build, UEFI VM boot and physical GTR9 Pro installation remain operator-verified steps.

Boot the generated ISO in a network-connected UEFI KVM guest using [Arch `edk2-ovmf` 4 MiB firmware images](https://archlinux.org/packages/extra/any/edk2-ovmf/files/):

```fish
set iso (realpath out/desktop/*.iso)
set vm_dir (mktemp -d --tmpdir="$PWD" gtr9-vm.XXXXXXXX)
qemu-img create -f qcow2 "$vm_dir/target.qcow2" 64G
cp /usr/share/edk2/x64/OVMF_VARS.4m.fd "$vm_dir/vars.fd"
qemu-system-x86_64 -enable-kvm -machine q35 -cpu host -smp 4 -m 8G \
    -drive if=pflash,format=raw,readonly=on,file=/usr/share/edk2/x64/OVMF_CODE.4m.fd \
    -drive if=pflash,format=raw,file="$vm_dir/vars.fd" \
    -drive if=virtio,format=qcow2,file="$vm_dir/target.qcow2" \
    -nic user,model=virtio-net-pci -cdrom "$iso" -boot once=d
```

A VM exercises partitioning, Calamares hook registration, chroot package transactions, BLS boot-entry generation and `0600` account file ownership. Hardware-specific checks (Strix Halo CPPC/`amd_pstate`, `gfx1151` DPM, MT7925 Wi-Fi 7 and Bluetooth) require the physical GTR9 Pro; on non-matching CPUs, `ry-verify.fish --verify` warns and continues while `--check` requires `RY_INSTALL_SKIP_HARDWARE_CHECK=1`.

## Install

> [!IMPORTANT]
> Boot in UEFI mode with network connectivity. In Calamares, select **systemd-boot**, mount a separate FAT32 EFI System Partition directly at **`/boot`**, and format `/` as plain **`ext4`** (avoid Calamares' default `@` Btrfs subvolume layout, which `ry-install` 7.310.0+ refuses). Review the partition summary carefully before confirming.

| Installation Phase | Execution Details |
|---|---|
| 1. Live launcher | `calamares-online.sh` refreshes Calamares packages, copies `settings_online.conf` to `/etc/calamares/settings.conf`, and runs `ry-calamares-register.sh` before starting Calamares. |
| 2. Module registration | `ry-calamares-register.sh` installs `shellprocess-ry-install.conf` (`dontChroot: true`, `timeout: 0`) and inserts `shellprocess@ry-install` immediately before `umount` (**Applying the GTR9 Pro profile...**). |
| 3. Live stage (`ry-install-stage.sh`) | Validates target `/` and `/boot` mounts, storage topology, target username and all 26 payload SHA-256 digests; copies `/usr/local/share/ry-install` to the target; installs binaries in `/usr/local/bin`; and enters `chroot`. |
| 4. Target chroot (`ry-install-post.sh`) | Scrubs `SYSTEMD_ESP_PATH` overrides, snapshots pre-upgrade initramfs files, runs `pacman -Syu` with missing profile/RADV targets, deploys 15 system files, rewrites `ext4` `fstab` options, removes conflicting packages, configures units, rebuilds initramfs and `systemd-boot`-parsed BLS entries, and drains `tee` logs synchronously before exit. |
| 5. Account & recovery files | `ry-install-stage.sh` writes the three `~/.config` files at `0600` under the target user's UID/GID (verifying non-writable parent directories) and publishes boot/`fstab` baseline backups into `~/ry-install/backups/` (`0700`). |
| 6. First boot | Kernel command line, systemd units and user-session drop-ins take effect on reboot. Log in as the desktop user and run `/usr/local/bin/ry-verify.fish --verify`. |

### Transaction Safety and Recovery Records

- **Package & Initramfs Checkpointing:** Each `pacman` call runs under a two-hour `SIGINT` timeout (+10-minute kill grace) and scans output for hook or scriptlet errors, while `mkinitcpio`, `sdboot-manage` and `bootctl` run under explicit `SIGINT` ceilings. Pre-transaction `/etc/mkinitcpio.conf` and `/etc/mkinitcpio.conf.d/archiso.conf` bytes live in `/var/lib/ry-install-iso/package-recovery/`: if an interrupted run leaves `/var/lib/pacman/db.lck` held, the snapshot remains on disk until the next unlocked run restores it.
- **Conflict Isolation:** `pacman -Syu` names only missing `PKGS_ADD` and `EXPECTED_VULKAN_PKGS` packages so `IgnorePkg` and newer local builds hold. If a package conflict blocks the combined transaction, the hook upgrades the base system first and applies `--ask=4` (`ALPM_QUESTION_CONFLICT_PKG`) strictly to the missing profile targets before marking all 18 `PKGS_ADD` explicit and removing `PKGS_DEL` via `pacman -Rns`.
- **Write-Once Baselines:** Slash-encoded backups cover `/boot/loader/loader.conf`, `/etc/kernel/cmdline`, `/etc/sdboot-manage.conf`, `/etc/mkinitcpio.conf` and `/etc/fstab` under `/var/lib/ry-install-iso/backups/` and `~/ry-install/backups/` (`.ry.orig` first pre-profile contents, `.ry.absent` marker for newly created files, `.ry.bak` prior revision). Combined logs reside at `/var/log/ry-install-post.log`.

### Repository Files

| File | Role |
|---|---|
| `setup.fish` | Verifies upstream `7.312.0` scripts and host state, stages the 26-file payload via `env -C`, patches live packages/permissions/launcher and publishes `cachyos-custom-iso`. |
| `ry-calamares-register.sh` | Idempotently registers `shellprocess@ry-install` immediately ahead of `umount` in `/etc/calamares/settings.conf`. |
| `shellprocess-ry-install.conf` | Calamares `shellprocess` descriptor passing `"${ROOT}"` and `"${USER}"` with `dontChroot: true` and `timeout: 0`. |
| `ry-install-stage.sh` | Live-environment stage validating mounts and digests, invoking the chroot hook and writing `0600` user configs and backups. |
| `ry-install-post.sh` | Target chroot hook applying packages, system configs, `fstab` tuning, unit states, `mkinitcpio` and `sdboot-manage` BLS verification. |
| `README.md`, `CHANGELOG.md`, `LICENSE` | Operator guide, [Keep a Changelog](https://keepachangelog.com/en/1.1.0/) release history and MIT license. |

## Profile Contents

**18 managed destinations** (`15` system files at `0644` where Unix modes apply + `3` user files at `0600`). `setup.fish` stages 17 static files; `ry-install-post.sh` generates `/etc/kernel/cmdline` for the canonical lowercase target root UUID.

| Category | Managed Destinations |
|---|---|
| Boot & initramfs | `/boot/loader/loader.conf`, `/etc/kernel/cmdline`, `/etc/sdboot-manage.conf`, `/etc/mkinitcpio.conf` |
| systemd drop-ins | `/etc/systemd/resolved.conf.d/99-cachyos-resolved.conf`, `/etc/systemd/logind.conf.d/99-cachyos-logind.conf`, `/etc/systemd/system/NetworkManager-dispatcher.service.d/logging.conf` |
| Network & Bluetooth | `/etc/NetworkManager/conf.d/99-cachyos-nm.conf`, `/etc/iw-regdomain`, `/etc/bluetooth/main.conf`, `/etc/nftables.conf` |
| Hardware & kernel | `/etc/default/cpupower-service.conf`, `/etc/sysctl.d/95-ry-overrides.conf`, `/etc/udev/rules.d/99-ry-perf.rules`, `/etc/modprobe.d/60-ry-modules.conf` |
| User session (`0600`) | `~/.config/environment.d/10-environment.conf`, `~/.config/MangoHud/MangoHud.conf`, `~/.config/wireplumber/wireplumber.conf.d/51-ry-bluez-roles.conf` |

Generated `/etc/kernel/cmdline` begins with `rw root=UUID=<target-root-uuid>` followed by the 15 profile parameters below on one line (duplicated in `LINUX_OPTIONS` inside `/etc/sdboot-manage.conf` so `systemd-boot-manager` v21 and v22–26+ both emit identical effective options without trailing overrides; wireless regulatory domain is `US`). See [upstream tuning notes](https://github.com/ryanmusante/ry-install/blob/82d7513c05cd9b9bd527f99461a3b078e2c1503b/README.md#tuning-notes).

```text
amd_pstate=active btusb.enable_autosuspend=n fsck.mode=force fsck.repair=yes iommu=pt ipv6.disable=1 mt7925e.disable_aspm=1 nowatchdog nvme_core.default_ps_max_latency_us=0 pcie_aspm.policy=performance processor.max_cstate=1 quiet split_lock_detect=off usbcore.autosuspend=-1 zswap.enabled=0
```

| Upstream Declaration | Selection in `7.312.0` |
|---|---|
| `PKGS_ADD` (18) | `nvme-cli`, `cachyos-gaming-meta`, `cachyos-gaming-applications`, `cachyos-benchmarker`, `lib32-mesa`, `mkinitcpio-firmware`, `fd`, `sd`, `dust`, `procs`, `bottom`, `htop`, `lm_sensors`, `rtkit`, `realtime-privileges`, `pipewire-jack`, `nftables`, `pacman-contrib` |
| `EXPECTED_VULKAN_PKGS` (2) | `vulkan-radeon`, `lib32-vulkan-radeon` |
| `PKGS_DEL` (9) | `plymouth`, `cachyos-plymouth-bootanimation`, `cachyos-plymouth-theme`, `breeze-plymouth`, `plymouth-kcm`, `micro`, `cachyos-micro-settings`, `cachy-update`, `kdeconnect` |
| `MASK` (11) | `ananicy-cpp.service`, `power-profiles-daemon.service`, `NetworkManager-wait-online.service`, `avahi-daemon.service`, `avahi-daemon.socket`, `ufw.service`, `sleep.target`, `suspend.target`, `hibernate.target`, `hybrid-sleep.target`, `suspend-then-hibernate.target` |
| `EXPECTED_SERVICES` (5) | `fstrim.timer`, `NetworkManager.service`, `cpupower.service`, `nftables.service`, `bluetooth.service` |

`ext4` rows in `/etc/fstab` receive `noatime,lazytime,commit=10` while preserving unrelated mount flags. `cpupower` and `bluez` come from the base CachyOS selection; `iw` is optional for wireless runtime checks. See [upstream profile requirements](https://github.com/ryanmusante/ry-install/blob/82d7513c05cd9b9bd527f99461a3b078e2c1503b/README.md#requirements).

## Verification

After booting into the installed GTR9 Pro system, log in to the desktop as the installed user, cache `sudo`, and run the full verifier:

```fish
/usr/local/bin/ry-install.fish --version
/usr/local/bin/ry-verify.fish --version
sudo -v
/usr/local/bin/ry-verify.fish --verify
set verify_status $status
printf 'verify=%s\n' $verify_status
```

Both binaries report `v7.312.0`. `ry-verify.fish --verify` regenerates all 18 managed files in memory and audits static byte parity, per-kernel BLS entries, live `/proc/cmdline`, swap, `nftables` ruleset validity, PCIe/NVMe/CPU/GPU device state, `logind`, `systemd-resolved`, Wi-Fi power-save and self-managed regulatory domain, and user-session environment. See upstream [verifier checks](https://github.com/ryanmusante/ry-verify/blob/b179ac7684b4d2e9bcb17cbf57a0a9ba9d2a9359/README.md#checks) and [exit codes](https://github.com/ryanmusante/ry-verify/blob/b179ac7684b4d2e9bcb17cbf57a0a9ba9d2a9359/README.md#exit-codes).

| Verifier Exit Code | Meaning |
|---|---|
| `0` | Clean full verification (`PASS` or `PASS` with warnings) or clean silent `--check` probe. |
| `1` | Full verification recorded one or more `FAIL` / `GEN_FAIL` items (or `-h`/`-v` hit a broken output stream). |
| `2` | Invalid CLI usage or `--verify` invoked as `root`. |
| `3` | Preflight failure or unresolved probe (such as uncached `sudo` in non-interactive mode, missing dependency, disabled `regex-easyesc`, failed preflight gate, unsupported CPU in `--check`, or `--check` invoked as `root`). |
| `10` | Silent `--check` detected confirmed drift (including inactive `systemd-resolved.service`, stale/overridden kernel parameters before reboot, or modified managed files). |

For silent drift probes on subsequent boots:

```fish
sudo -v
/usr/local/bin/ry-verify.fish --check
set check_status $status
printf 'check=%s\n' $check_status
```

## Troubleshooting

| Symptom | Resolution |
|---|---|
| `setup.fish` reports version or SHA-256 mismatch | Compare `sha256sum` output against the [Source Revisions](#source-revisions) table and verify `RY_INSTALL_PATH` / `RY_VERIFY_PATH` do not point at an older checkout. |
| `setup.fish` cannot inspect `/boot/loader/loader.conf` | Run `sudo -v` in the same terminal first so `setup.fish` can read the `0700` FAT ESP, and confirm `/boot` is mounted. |
| Host `ry-verify.fish --verify` exits non-zero | Inspect the first `FAIL` section printed to `stderr`; confirm the profile was deployed with `ry-install.fish` and the host rebooted into the updated kernel command line. |
| Calamares omits the GTR9 Pro profile step | In the live session, inspect `/usr/local/bin/calamares-online.sh`, `/etc/calamares/modules/shellprocess-ry-install.conf` and `shellprocess@ry-install` in `/etc/calamares/settings.conf`. |
| Target stage, package upgrade or boot generation fails | Before rebooting the live ISO, inspect `<target-root>/var/log/ry-install-post.log` alongside `/home/liveuser/cachy-install.log` to locate the first failing command. |
| User configuration fails permission check | Confirm all three `~/.config` files belong to the desktop user with mode `0600` and non-group/world-writable parent directories. |
| Silent `--check` exits `3` or `10` | Run `sudo -v` followed by `/usr/local/bin/ry-verify.fish --verify` to view full per-check diagnostics (`10` indicates drift; kernel parameter changes require a reboot). |
| Single managed file requires repair | Run `/usr/local/bin/ry-install.fish --install-file <absolute-path>` (for example `/etc/nftables.conf`); boot-critical targets automatically trigger initramfs and BLS regeneration. |

Quick post-boot inspection commands:

```fish
findmnt -n -o TARGET,SOURCE,FSTYPE,UUID,OPTIONS --mountpoint /
sudo findmnt -n -o TARGET,SOURCE,FSTYPE,OPTIONS --mountpoint /boot
sudo bootctl status
cat /proc/cmdline
sudo journalctl -b -u nftables.service
```
