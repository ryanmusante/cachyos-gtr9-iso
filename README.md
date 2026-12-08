# Custom CachyOS ISO for the Beelink GTR9 Pro

**Profile version 7.309.0.** This bundle prepares a CachyOS desktop ISO build tree from an already-configured GTR9 Pro. The resulting ISO uses Calamares to install the profile on the target. It includes the installer and verifier in `/usr/local/bin` for use after the first boot. The eight project files are the build instructions, hooks and documentation. Setup reads the two upstream Fish scripts from local checkouts.

[Source revisions](#source-revisions) · [Prepare the tree](#prepare-the-tree) · [Build the iso](#build-the-iso) · [Test in a vm](#test-in-a-vm) · [Install](#install) · [Profile contents](#profile-contents) · [Verification](#verification) · [Troubleshooting](#troubleshooting) · [Change history](CHANGELOG.txt)

## Source revisions

The two scripts declare the same version but have independent Git histories. The SHA-256 values below cover the raw bytes of each named script. The default setup checks both scripts before it stages host files.

| Upstream | Git commit | Script SHA-256 |
|---|---|---|
| [ry-install 7.309.0](https://github.com/ryanmusante/ry-install/tree/72389257f3cfd604e6fa9fac1d21f36bb1002561) | `72389257f3cfd604e6fa9fac1d21f36bb1002561` | `ca1bdb01cb95cdc6e3a73a4685d654ebc59bafeccc8f911b802eda0603469e35` |
| [ry-verify 7.309.0](https://github.com/ryanmusante/ry-verify/tree/39caf4042bb16fd809f4f6ac4b010eb63b87f3b4) | `39caf4042bb16fd809f4f6ac4b010eb63b87f3b4` | `4c43caad0b008f7c55da5280e69199f766b00adecb3cf8963fb34091d1fbcef0` |

Setup also pins the CachyOS desktop ISO source to commit `6366e766ee7e4db6b537d4d20e2ae42d3caff747`. The installation also uses the packages and Calamares configuration served by CachyOS at install time. [CachyOS ISO source](https://github.com/CachyOS/CachyOS-Live-ISO/tree/6366e766ee7e4db6b537d4d20e2ae42d3caff747)

## Prepare the tree

Use a configured, rebooted GTR9 Pro running CachyOS. Log in to the desktop as the user whose three profile files will be staged. The upstream pair requires Fish 3.6 or later with its default regular-expression feature, GNU tools, systemd, pacman and sudo. Use a bundle directory whose path contains no spaces for the upstream ISO builder. Install build dependencies on a fully updated host. If a system update changed the kernel or the profile, reboot and verify the host first.

For fresh, separate source checkouts, run the following from Fish. If these repositories already exist, use the matching checkouts directly or choose fresh directories. The version and hash checks also work for copies downloaded without Git history.

```fish
mkdir -p ~/src
git clone https://github.com/ryanmusante/ry-install.git ~/src/ry-install
git clone https://github.com/ryanmusante/ry-verify.git ~/src/ry-verify
git -C ~/src/ry-install switch --detach 72389257f3cfd604e6fa9fac1d21f36bb1002561
git -C ~/src/ry-verify switch --detach 39caf4042bb16fd809f4f6ac4b010eb63b87f3b4
sha256sum ~/src/ry-install/ry-install.fish ~/src/ry-verify/ry-verify.fish
```

Run setup **as your normal user** from the extracted bundle. The explicit paths below also work when the source trees and bundle are in different directories. Setup can discover standard `~/src` checkouts, older `~/ry-install` and `~/ry-verify` layouts, and copies adjacent to the bundle.

```fish
set -gx RY_INSTALL_PATH ~/src/ry-install/ry-install.fish
set -gx RY_VERIFY_PATH ~/src/ry-verify/ry-verify.fish
fish setup.fish --version
sudo -v
fish setup.fish --dry-run
```

The preview reads the upstream declarations and probes source files. It can need sudo to inspect the mounted ESP. It skips the full verifier and leaves the build tree untouched. To prepare the tree, run the following from the same directory.

```fish
fish setup.fish
```

A normal run invokes the upstream verifier on the build host. It must return zero. Review the warnings it prints because upstream returns zero for warning-only runs. Setup stages 14 system files and three home-relative files and generates `profile.env` from the declared profile. It creates `cachyos-custom-iso` next to `setup.fish`, with a local `gtr9-pro` branch. Use the normal rebuild option when `cachyos-custom-iso` already exists.

```fish
fish setup.fish --replace
```

| Setup option | Behavior |
|---|---|
| No option | Requires a free output path, the audited pair and a successful host verification |
| `--dry-run` | Previews preparation and source checks, with no generated build tree |
| `--replace` | Prepares a new tree with the normal release checks and retains the previous output as `cachyos-custom-iso.previous.XXXXXXXX` with a generated suffix |
| `--force` | Opts in to unpinned script bytes or versions and skips the host verifier. Installer and verifier versions and extracted declarations must still agree. Source-format and required-file checks also apply. An existing output is retained when replaced. |

Setup prepares the replacement before publishing it. Keep the retained directory if it contains a previous ISO, build log or local edits. A new upstream profile version requires a review of its code and the target hooks before updating the release pins.

## Build the ISO

Install the CachyOS builder dependencies on the build host. A dedicated build installation or VM keeps changes to the host's ISO tooling isolated. The upstream builder regenerates its work directory and can edit the package-owned `/usr/bin/mkarchiso`. Its source also builds the local date into the ISO name. [Upstream build implementation](https://github.com/CachyOS/CachyOS-Live-ISO/blob/6366e766ee7e4db6b537d4d20e2ae42d3caff747/util-iso.sh)

```fish
sudo pacman -S --needed archiso mkinitcpio-archiso git squashfs-tools grub
cd cachyos-custom-iso
git rev-parse HEAD
git status --short
git diff -- archiso
grep -nF ry-calamares-register archiso/airootfs/usr/local/bin/calamares-online.sh
```

The staged files are new files in the checkout. Check their expected paths and digests before building.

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

Expect 14 entries in `system.paths`, three in `user.paths`, and `payload=0`. For the exact pinned pair, setup also compares the 17 static files with an independent reference generated from the upstream installer and verifier. The SHA-256 of the checksum records in C-locale filename order is `db252eef9e0f22fb9a34e8ab7b185e3acea286f136a6e66c3d41f6e5499294c0`. This catches a source file that changed after host verification. It applies even with `--force` when the selected scripts have the pinned hashes. An explicitly accepted, unpinned pair still undergoes declaration, path, inventory and per-file checksum checks. Its generated content has no pinned reference digest. The target-specific `/etc/kernel/cmdline` is generated after partitioning and is outside the static reference. The target stage verifies the full payload inventory and its per-file checksums again, both on the live medium and after copying to the target. From the build tree, capture the build log and both pipeline statuses. A zero from `tee` alone says only that the log was written.

```fish
# DANGER: The upstream builder resets its build/ directory and can patch the host's mkarchiso.
./buildiso.sh -p desktop -v 2>&1 | tee build.log
set build_status $pipestatus
printf 'builder=%s log=%s\n' $build_status
```

**Expected output for a successful pipeline**

```text
builder=0 log=0
```

The image and its SHA-256 file are in `out/desktop/`. The checksum contains a relative filename. Run the check from that directory.

```fish
grep -nF 'Cannot change permissions' build.log
pushd out/desktop
sha256sum -c -- *.iso.sha256
popd
```

The first command should produce no matches. The second should report `OK` for each ISO checked. Boot the artifact itself for the next test. Inspecting the source tree cannot verify the contents of its squashfs.

## Test in a VM

Release 7.309.0 was tested with an isolated build tree under Fish 3.6.0 and 4.0.2. The prepared overlay survived an XZ-compressed SquashFS round trip with all 26 payload checksums and five executable modes intact. A target fixture installed all 15 system files with a different root UUID from the builder, generated boot entries with the CachyOS boot manager, and verified persistent unit states with systemd. Separate tests exercised the three account files and their permissions. Package transactions, firmware access, FAT mount reporting, and creation of kernel/initramfs images were simulated. A complete ISO build, UEFI guest boot and physical GTR9 Pro install remain untested for this release.

Use a network-connected UEFI VM with a new virtual disk. The following example assumes KVM, a QEMU installation with a graphical display, Arch's `edk2-ovmf` package and **one** freshly built ISO in `out/desktop/`. It creates a dedicated directory for the test disk and writable firmware variables. Both survive guest reboots. [Arch firmware filenames](https://archlinux.org/packages/extra/any/edk2-ovmf/files/)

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

Confirm that Calamares runs the profile step, completes, and the VM boots from its installed disk. A VM can exercise partitioning, package transactions, boot entries, hook registration and account ownership. GPU clocks, CPU power management, Wi-Fi and Bluetooth need the actual hardware. On an unmatched CPU, `ry-verify.fish --verify` warns and continues. Only the silent `--check` CPU gate needs `RY_INSTALL_SKIP_HARDWARE_CHECK=1` if you choose to exercise it there.

## Install

Boot the desktop ISO in UEFI mode and connect the live environment to the network. Choose **systemd-boot**, a separate FAT EFI System Partition with the EFI System partition type mounted at **`/boot`**, and a plain ext4 root for the GTR9 Pro profile. The verifier expects the ESP itself at `/boot` and discovers Boot Loader Specification entries there. The supplied initramfs hook list and kernel command line target this layout. Encrypted, stacked-volume and explicit root-subvolume layouts can require additional hooks or kernel parameters. Use the plain ext4 layout shown here. Review the selected device and partition changes in the Calamares confirmation screen before applying them.

| Phase | What happens |
|---|---|
| Live launcher | Installs the current Calamares packages and copies the online settings to `/etc/calamares/settings.conf`. The custom registration runs before Calamares starts. |
| Installer registration | Adds the `ry-install` shellprocess instance and places `shellprocess@ry-install` before `umount`. The UI displays **Applying the GTR9 Pro profile...** |
| Target mount | Calamares supplies the mounted target and the new account. The live stage checks the mount layout and payload integrity. It copies the payload from `/usr/local/share/ry-install`, resolves the target root UUID and invokes the post-install hook in the chroot. |
| Target system | The hook applies the staged system files, target-specific kernel command line, package selections, unit configuration and ext4 mount options. It rebuilds the initramfs and systemd-boot entries. |
| Target account | The three home-relative files belong to the selected account and use mode `0600`. The installer and verifier are available in `/usr/local/bin`. |
| First boot | The new kernel, system services and desktop session load their configuration. Run the verifier after logging in as the installed account. |

The online target is assembled from packages. Setup adds the 18 profile packages and two Vulkan drivers to the live ISO package list and excludes the nine conflicting packages. The Calamares hook has its own target-side package transaction. The upstream Fish scripts use the logged-in user's home, sudo and runtime state. The ISO hooks therefore perform the offline work and leave live-session verification for the first boot. The combined stage and chroot log is at `/var/log/ry-install-post.log` on the installed root.

### Target transaction and recovery copies

1. The live stage checks the mounted target, its ESP and the staged files before handing control to the chroot. The target UUID must agree with the installed root configuration.
2. The chroot hook saves the pre-upgrade initramfs configuration, seeds `mkinitcpio.conf`, and requests a full package upgrade with the profile packages and missing RADV drivers. When a conflict requires a separate swap, the hook upgrades first and requests conflict replacement only for missing profile targets. It verifies the requested packages and marks the 18 additions explicit before removing installed conflicts.
3. The hook installs the exact staged system files and generates the root-specific command line. It applies the ext4 options and configures persistent unit enablement and masks. The running live ISO has its own service manager. Kernel, user-session and service runtime effects become observable on the next target boot.
4. Boot generation runs `mkinitcpio -P`, `sdboot-manage --esp-path=/boot gen`, and `bootctl --esp-path=/boot --no-variables --graceful update`. Calamares owns the firmware boot selection. The post-install check verifies that Linux entries reference nonempty kernel and initramfs files within the ESP. For entries generated for a target kernel, it checks the root selector and read-write mode. At least one normal target entry must exist, and each normal target entry must contain all 15 profile parameters. Other installed systems can keep their own root and options.
5. The stage places the exact user configuration files under the selected home. It publishes boot and fstab recovery records into `~/ry-install/backups/`. The root-side records live under `/var/lib/ry-install-iso/backups/`.

The Calamares stage has no overall deadline. Each package transaction has a two-hour timeout. At that point it receives SIGINT and has ten minutes to exit before a forced stop. If a transaction fails while the database is locked, the hook leaves the lock in place and retains the pre-upgrade files under `/var/lib/ry-install-iso/package-recovery/`. An unlocked retry can restore them.

Recovery files use upstream's slash-encoded names. For example, `_etc_fstab.ry.orig` holds the first saved pre-profile contents and `_etc_fstab.ry.bak` the version preceding the latest change. An empty `.ry.absent` marker records a boot file that the hook created. An unchanged file needs no new backup. These records cover the four boot files and changes to fstab. They cannot undo partitioning or package transactions.

### Bundle files

| File | Purpose |
|---|---|
| `setup.fish` | Checks sources and host, stages the payload, prepares live packages and executable permissions, and patches the launcher |
| `ry-calamares-register.sh` | Registers the module in the live Calamares configuration |
| `shellprocess-ry-install.conf` | Passes Calamares' target root and account to the stage script |
| `ry-install-stage.sh` | Copies to the mounted target, runs the chroot hook and installs user files |
| `ry-install-post.sh` | Applies system files and packages and generates boot artifacts inside the target |
| `README.md`, `CHANGELOG.txt`, `LICENSE` | Operator instructions, change history and MIT license |

## Profile contents

**18 managed destinations** comprise 15 system files and three user files. Setup stages 17 files. The hook generates `/etc/kernel/cmdline` for the target root filesystem. System files use `0644` where the filesystem records Unix permissions. On the FAT ESP, the mount options determine visible ownership and modes.

| Group | Paths |
|---|---|
| Boot | `/boot/loader/loader.conf`, `/etc/kernel/cmdline`, `/etc/sdboot-manage.conf`, `/etc/mkinitcpio.conf` |
| systemd | `/etc/systemd/resolved.conf.d/99-cachyos-resolved.conf`, `/etc/systemd/logind.conf.d/99-cachyos-logind.conf`, `/etc/systemd/system/NetworkManager-dispatcher.service.d/logging.conf` |
| Network and Bluetooth | `/etc/NetworkManager/conf.d/99-cachyos-nm.conf`, `/etc/iw-regdomain`, `/etc/bluetooth/main.conf`, `/etc/nftables.conf` |
| Hardware and kernel | `/etc/default/cpupower-service.conf`, `/etc/sysctl.d/95-ry-overrides.conf`, `/etc/udev/rules.d/99-ry-perf.rules`, `/etc/modprobe.d/60-ry-modules.conf` |
| User | `~/.config/environment.d/10-environment.conf`, `~/.config/MangoHud/MangoHud.conf`, `~/.config/wireplumber/wireplumber.conf.d/51-ry-bluez-roles.conf` |

The target command line starts with `rw root=UUID=<target-root-uuid>` followed by the 15 tokens below, in this order and on one line. The staged `LINUX_OPTIONS` carries the same list of profile tokens. Version 21 of systemd-boot-manager reads the options from `sdboot-manage.conf`. Versions 22 and later read `/etc/kernel/cmdline`. The profile sets the wireless regulatory domain to `US`. [Upstream tuning notes](https://github.com/ryanmusante/ry-install/blob/72389257f3cfd604e6fa9fac1d21f36bb1002561/README.md#tuning-notes)

```text
amd_pstate=active btusb.enable_autosuspend=n fsck.mode=force fsck.repair=yes iommu=pt ipv6.disable=1 mt7925e.disable_aspm=1 nowatchdog nvme_core.default_ps_max_latency_us=0 pcie_aspm.policy=performance processor.max_cstate=1 quiet split_lock_detect=off usbcore.autosuspend=-1 zswap.enabled=0
```

| Upstream declaration | Selection in 7.309.0 |
|---|---|
| `PKGS_ADD` (18) | `nvme-cli`, `cachyos-gaming-meta`, `cachyos-gaming-applications`, `cachyos-benchmarker`, `lib32-mesa`, `mkinitcpio-firmware`, `fd`, `sd`, `dust`, `procs`, `bottom`, `htop`, `lm_sensors`, `rtkit`, `realtime-privileges`, `pipewire-jack`, `nftables`, `pacman-contrib` |
| `EXPECTED_VULKAN_PKGS` (2) | `vulkan-radeon`, `lib32-vulkan-radeon` |
| `PKGS_DEL` (9) | `plymouth`, `cachyos-plymouth-bootanimation`, `cachyos-plymouth-theme`, `breeze-plymouth`, `plymouth-kcm`, `micro`, `cachyos-micro-settings`, `cachy-update`, `kdeconnect` |
| `MASK` (11) | `ananicy-cpp.service`, `power-profiles-daemon.service`, `NetworkManager-wait-online.service`, `avahi-daemon.service`, `avahi-daemon.socket`, `ufw.service`, `sleep.target`, `suspend.target`, `hibernate.target`, `hybrid-sleep.target`, `suspend-then-hibernate.target` |
| `EXPECTED_SERVICES` (5) | `fstrim.timer`, `NetworkManager.service`, `cpupower.service`, `nftables.service`, `bluetooth.service` |

The ext4 policy sets `noatime,lazytime,commit=10` while preserving unrelated mount options. The profile expects `cpupower` and `bluez` for their respective services. A missing `iw` limits wireless runtime verification. Check actual package and unit state on the installed system. [Upstream profile requirements](https://github.com/ryanmusante/ry-install/blob/72389257f3cfd604e6fa9fac1d21f36bb1002561/README.md#requirements)

## Verification

After rebooting into the installed system, log in to the desktop and run the following as your normal user. A cached sudo credential is required for privileged reads. `--verify` can prompt when stdin and stderr are terminals. `--check` always uses the existing credential and stays silent.

```fish
/usr/local/bin/ry-install.fish --version
/usr/local/bin/ry-verify.fish --version
sudo -v
/usr/local/bin/ry-verify.fish --verify
set verify_status $status
printf 'verify=%s\n' $verify_status
```

Both scripts should print `v7.309.0`. The full verifier compares all 18 managed files with its own generated bytes and reports static and runtime results. It checks the running kernel command line, boot entries, swap, nftables, device state, logind, resolved, connected Wi-Fi power saving where observable, and user-session settings. Under 7.309.0, enabled Bluetooth on a controller-less system can warn, and a wired-only connection can produce informational Wi-Fi rows. Review the final combined counts along with the exit code. [Verifier checks and exit codes](https://github.com/ryanmusante/ry-verify/blob/39caf4042bb16fd809f4f6ac4b010eb63b87f3b4/README.md#checks)

| Verifier exit | Meaning |
|---|---|
| `0` | Successful full verification, including runs with warnings, or a clean silent check |
| `1` | Full verification found a failure. Help or version output can also fail on a broken output stream. |
| `2` | Invalid usage or a full verification invoked as root |
| `3` | Preflight or an unresolved probe, including unavailable credentials. A valid `--check` invoked as root exits silently with this code. |
| `10` | Silent check found drift. It compares the running kernel, so old boot parameters can produce drift before a reboot. |

For a quick check on subsequent boots, capture the status before running another command.

```fish
sudo -v
/usr/local/bin/ry-verify.fish --check
set check_status $status
printf 'check=%s\n' $check_status
```

## Troubleshooting

| Symptom | Check |
|---|---|
| Setup reports a version or checksum mismatch | Compare the two hashes against the release table. Check `RY_INSTALL_PATH` and `RY_VERIFY_PATH` for a different checkout or local edits. |
| A host source is missing or the full verifier fails | Read the first failed section. Confirm the host's ESP is mounted at `/boot`, the logged-in account owns the user files, and the profile has been deployed and rebooted. |
| Calamares does not show the profile step | In the live session, inspect `/usr/local/bin/calamares-online.sh`, the `shellprocess-ry-install.conf` module under `/etc/calamares/modules/`, and the instance and sequence entries in `/etc/calamares/settings.conf`. |
| Target stage, packages or boot generation fail | Keep the live installer running. Read `var/log/ry-install-post.log` under the mounted **target root**, plus the live installer's `/home/liveuser/cachy-install.log`. Checks that run before the target log opens are visible in the Calamares output. Locate the first failing operation before rebooting. |
| A user configuration has the wrong owner or mode | Check each of the three files in the target account. Each must be owned by that account with permissions `0600`. Verify after the account's desktop session has started. |
| Silent check returns `3` | Cache sudo and run the verbose `--verify` from the same terminal. Its diagnostics distinguish privileges, unsupported CPUs, unavailable tools and other startup problems. |
| Silent check returns `10` | Run the full verifier and compare the actual and expected values it reports. The live kernel options can change only after a reboot. |
| A particular managed file needs repair | Use the upstream installer's `--install-file` with its absolute path. For example, `ry-install.fish --install-file /etc/nftables.conf` reapplies that file. Boot-critical files have additional checks and trigger the boot regeneration specified upstream. |

To check the boot layout and the running profile on the installed system:

```fish
findmnt -n -o TARGET,SOURCE,FSTYPE,UUID,OPTIONS --mountpoint /
sudo findmnt -n -o TARGET,SOURCE,FSTYPE,OPTIONS --mountpoint /boot
sudo bootctl status
cat /proc/cmdline
sudo journalctl -b -u nftables.service
```
