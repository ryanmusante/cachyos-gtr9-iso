#!/bin/bash
# Apply the 7.309.0 profile inside the mounted Calamares target.
set -Eeuo pipefail
export LC_ALL=C
umask 022

LOG=/var/log/ry-install-post.log
exec > >(tee -a "$LOG") 2> >(tee -a "$LOG" >&2)
log()  { printf '[ry-install-post] %s\n' "$*"; }
warn() { printf '[ry-install-post] WARN: %s\n' "$*" >&2; }
die()  { printf '[ry-install-post] FAIL: %s\n' "$*" >&2; exit 1; }

STAGE=/usr/local/share/ry-install
SYSDIR=$STAGE/system
BACKUPS=/var/lib/ry-install-iso/backups
[[ -r $STAGE/profile.env && -r $STAGE/system.paths ]] || die "staged manifest missing"
# The live stage verified these files before invoking this hook.
# shellcheck source=/dev/null
. "$STAGE/profile.env"
for key in RY_VERSION RY_STAGED_COUNT RY_KERNEL_PARAMS RY_COUNTRY RY_PKGS_ADD RY_PKGS_DEL RY_VULKAN_PKGS RY_MASK RY_ENABLE; do
    [[ -n ${!key:-} ]] || die "$key missing in the profile manifest"
done
[[ $RY_STAGED_COUNT =~ ^[1-9][0-9]*$ ]] || die "invalid staged count"
mapfile -t destinations < "$STAGE/system.paths"
[[ ${#destinations[@]} == "$RY_STAGED_COUNT" ]] || die "system.paths count differs from the manifest"
declare -A seen=()
for dst in "${destinations[@]}"; do
    [[ $dst == /etc/* || $dst == /boot/loader/loader.conf ]] || die "unexpected system destination: $dst"
    [[ $dst != /etc/kernel/cmdline && $(realpath -ms -- "$dst") == "$dst" ]] || die "invalid staged destination: $dst"
    [[ -z ${seen[$dst]+x} ]] || die "duplicate destination: $dst"
    seen[$dst]=1
    [[ -f $SYSDIR$dst && ! -L $SYSDIR$dst && -s $SYSDIR$dst ]] || die "missing or invalid payload: $dst"
done
for dst in /boot/loader/loader.conf /etc/mkinitcpio.conf /etc/sdboot-manage.conf /etc/iw-regdomain; do
    [[ -n ${seen[$dst]+x} ]] || die "missing required staged file: $dst"
done
read -ra add <<< "$RY_PKGS_ADD"
read -ra del <<< "$RY_PKGS_DEL"
read -ra vulkan <<< "$RY_VULKAN_PKGS"
read -ra mask <<< "$RY_MASK"
read -ra enable <<< "$RY_ENABLE"
log "Applying profile $RY_VERSION"

[[ -s /etc/fstab && ! -L /etc/fstab ]] || die "target fstab missing, empty or a symlink"
root_spec=$(awk '$1 !~ /^#/ && $2 == "/" { n++; dev=$1 } END { if (n != 1) exit 1; print dev }' /etc/fstab) || die "expected one root row in target fstab"
# The embedded initramfs has no crypt, LVM or RAID assembly hooks, and the
# generator writes no rootflags. Refuse known dependencies before replacing
# the working Calamares configuration. The live stage also probes the devices.
case "$root_spec" in
    /dev/mapper/*|/dev/md*|/dev/dm-*) die "the target root needs a mapped/assembled device: $root_spec" ;;
esac
if [[ -f /etc/kernel/cmdline ]] && grep -Eq '(^|[[:space:]])(rd\.(luks|lvm|md|dm)\.(uuid|name|lv)=|crypt(device|key)=)' /etc/kernel/cmdline; then
    die "target cmdline needs storage options omitted by the profile"
fi
selector_uuid() {
    local selector=$1 device
    case "$selector" in
        UUID=*) printf '%s\n' "${selector#UUID=}"; return ;;
        PARTUUID=*|LABEL=*|PARTLABEL=*) device=$(findfs "$selector") || return 1 ;;
        /dev/*) device=$selector ;;
        *) return 1 ;;
    esac
    blkid -s UUID -o value -- "$device"
}
fstab_uuid=$(selector_uuid "$root_spec") || die "cannot resolve target fstab root $root_spec"
uuid=${RY_ROOT_UUID:-$fstab_uuid}
[[ $uuid =~ ^[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}$ ]] || die "cannot resolve a valid target filesystem UUID"
[[ ${fstab_uuid,,} == "${uuid,,}" ]] || die "target mount UUID and fstab disagree"
# The caller checked the target mountpoints outside the chroot. Recheck the
# actual filesystem here; writes into an unmounted /boot would disappear.
[[ $(stat -f -c %T /boot) == msdos ]] || die "/boot is not the mounted FAT ESP"
bootctl --esp-path=/boot is-installed >/dev/null || die "systemd-boot is not installed on the target ESP"
[[ $(sed -n '/^[[:space:]]*LINUX_OPTIONS=/p' "$SYSDIR/etc/sdboot-manage.conf") == "LINUX_OPTIONS=\"$RY_KERNEL_PARAMS\"" ]] || die "staged LINUX_OPTIONS differs from the profile"
grep -Fxq -- "COUNTRY=$RY_COUNTRY" "$SYSDIR/etc/iw-regdomain" || die "staged regulatory domain differs from profile"
[[ ! -e /var/lib/pacman/db.lck ]] || die "target pacman database is locked"

work=$(mktemp -d)
pending=""
snapshot=""
rollback_armed=false
recovery=${BACKUPS%/*}/package-recovery
cleanup() {
    local status=$?
    trap - EXIT ERR
    [[ -z $pending ]] || rm -f -- "$pending"
    pending=""
    if [[ $rollback_armed == true ]]; then
        if [[ -e /var/lib/pacman/db.lck ]]; then warn "package database locked: recovery snapshot retained at $recovery"
        else restore_seed; fi
    fi
    [[ -z $snapshot ]] || rm -rf -- "$snapshot"
    rm -rf -- "$work"
    return "$status"
}
trap cleanup EXIT
trap 'exit 129' HUP
trap 'exit 130' INT
trap 'exit 143' TERM
trap 'warn "line $LINENO failed (status $?). Inspect $LOG before rebooting."' ERR
[[ $(realpath -m -- "$BACKUPS") == "$BACKUPS" ]] || die "private backup path contains a symlink"
for dir in "${BACKUPS%/*}" "$BACKUPS"; do
    if [[ -e $dir ]]; then
        [[ -d $dir && $(stat -c '%u:%g:%a' -- "$dir") == 0:0:700 ]] || die "unsafe backup directory: $dir"
    fi
done
install -d -m 0700 -- "${BACKUPS%/*}" "$BACKUPS"

# Flush each completed temporary file before replacing the destination. Source
# and destination may be on different filesystems, including the FAT ESP.
atomic_copy() {
    local src=$1 dst=$2 mode=$3 dir
    dir=$(dirname -- "$dst")
    [[ $(realpath -m -- "$dir") == "$dir" ]] || die "symlink in destination directory: $dir"
    mkdir -p -- "$dir"
    pending=$(mktemp -- "$dir/.ry-iso.XXXXXXXX")
    cat -- "$src" > "$pending"
    if [[ $mode == from-source ]]; then
        chown --reference="$src" -- "$pending"
        chmod --reference="$src" -- "$pending"
    elif [[ $mode == preserve ]]; then
        chown --reference="$dst" -- "$pending"
        chmod --reference="$dst" -- "$pending"
    elif [[ $dst != /boot/* ]]; then
        chmod "$mode" -- "$pending"
    fi
    sync -- "$pending"
    mv -fT -- "$pending" "$dst"
    pending=""
    sync -- "$dir" || warn "could not flush directory $dir"
    cmp -s -- "$src" "$dst" || die "read-back mismatch for $dst"
}

save_backup() {
    local dst=$1 base candidate original
    base="$BACKUPS/${dst//\//_}"
    for candidate in "$base.ry.bak" "$base.ry.orig" "$base.ry.absent"; do
        [[ ! -e $candidate && ! -L $candidate ]] && continue
        [[ -f $candidate && ! -L $candidate && $(stat -c '%u:%g:%a:%h' -- "$candidate") == 0:0:600:1 ]] || die "unsafe backup: $candidate"
    done
    if [[ ! -f $dst ]]; then
        [[ -e $base.ry.orig || -e $base.ry.absent || -e $base.ry.bak ]] || atomic_copy /dev/null "$base.ry.absent" 0600
        return 0
    fi
    if [[ ! -e $base.ry.orig && ! -e $base.ry.absent ]]; then
        original=$dst
        for candidate in "$base.ry.bak" "$dst.ry.bak" "$dst.ry.orig"; do
            if [[ -f $candidate && -s $candidate && ! -L $candidate ]]; then original=$candidate; fi
        done
        atomic_copy "$original" "$base.ry.orig" 0600
    fi
    atomic_copy "$dst" "$base.ry.bak" 0600
}

deploy() {
    local src=$1 dst=$2 mode=${3:-0644} dir
    dir=$(dirname -- "$dst")
    [[ $(realpath -m -- "$dir") == "$dir" ]] || die "symlink in destination directory: $dir"
    [[ ! -L $dst && ( ! -e $dst || -f $dst ) ]] || die "unexpected file type at $dst"
    if [[ -f $dst ]] && cmp -s -- "$src" "$dst"; then
        if [[ $mode != preserve && $dst != /boot/* ]]; then
            if [[ $(stat -c %h -- "$dst") == 1 ]]; then
                chown 0:0 -- "$dst"
                chmod "$mode" -- "$dst"
            else
                atomic_copy "$src" "$dst" "$mode"
            fi
        fi
        return 0
    fi
    case "$dst" in
        /boot/loader/loader.conf|/etc/kernel/cmdline|/etc/sdboot-manage.conf|/etc/mkinitcpio.conf|/etc/fstab)
            save_backup "$dst" ;;
    esac
    atomic_copy "$src" "$dst" "$mode"
    log "Installed $dst"
}

mki=/etc/mkinitcpio.conf
archiso=/etc/mkinitcpio.conf.d/archiso.conf
[[ ! -L $mki && ( ! -e $mki || -f $mki ) ]] || die "invalid $mki"
restore_seed() {
    [[ -d $recovery && ! -L $recovery && $(stat -c '%u:%g:%a' "$recovery") == 0:0:700 ]] || die "invalid package recovery directory: $recovery"
    if [[ -f $recovery/mki.before ]]; then atomic_copy "$recovery/mki.before" "$mki" from-source
    elif [[ -f $recovery/mki.absent ]]; then rm -f -- "$mki"; fi
    if [[ -f $recovery/archiso.before ]]; then atomic_copy "$recovery/archiso.before" "$archiso" from-source; fi
    rm -rf -- "$recovery"
    log "Restored the pre-transaction initramfs configuration"
}
if [[ -e $recovery || -L $recovery ]]; then restore_seed; fi
# Keep the pre-seed bytes on the installed filesystem so a timeout, signal or
# power interruption does not discard them. The next unlocked run restores
# a pending snapshot before making its own.
snapshot=$(mktemp -d -- "${BACKUPS%/*}/.package-XXXXXXXX")
if ! cmp -s -- "$SYSDIR$mki" "$mki"; then
    if [[ -f $mki ]]; then cp -p -- "$mki" "$snapshot/mki.before"; sync -- "$snapshot/mki.before"
    else touch "$snapshot/mki.absent"; fi
fi
if [[ -e $archiso || -L $archiso ]]; then
    [[ -f $archiso && ! -L $archiso ]] || die "invalid $archiso"
    cp -p -- "$archiso" "$snapshot/archiso.before"
    sync -- "$snapshot/archiso.before"
fi
sync -- "$snapshot"
mv -T -- "$snapshot" "$recovery"
snapshot=""
sync -- "${BACKUPS%/*}"
rollback_armed=true
deploy "$SYSDIR$mki" "$mki"
if [[ -f $recovery/archiso.before ]]; then rm -- "$archiso"; fi

# pacman can return zero after a post-transaction hook fails. A mirror error
# alone is recoverable when pacman successfully retrieved the file elsewhere.
pacman_tx() {
    local -a result=(0 0)
    timeout --signal=INT --kill-after=600 7200 pacman "$@" 2>&1 | tee "$work/pacman.log" || result=("${PIPESTATUS[@]}")
    (( result[1] == 0 )) || die "could not record pacman transaction"
    (( result[0] == 0 )) || return "${result[0]}"
    if awk '/^(error: |==> ERROR: )/ && !/^error: failed retrieving file / {found=1} END {exit !found}' "$work/pacman.log"; then
        die "pacman reported hook or scriptlet errors; inspect $LOG"
    fi
}
log "Updating the target's packages"
pacman -Qq > "$work/packages"
targets=("${add[@]}")
for pkg in "${vulkan[@]}"; do
    if ! grep -Fxq -- "$pkg" "$work/packages"; then targets+=("$pkg"); fi
done
upgraded=false
for action in -Syu -Syyu; do
    if pacman_tx "$action" --needed --noconfirm -- "${targets[@]}"; then upgraded=true; break; fi
    [[ ! -e /var/lib/pacman/db.lck ]] || die "database locked after the system upgrade failed"
    if grep -Eq '^:: .* and .* are in conflict|^error: unresolvable package conflicts detected' "$work/pacman.log"; then
        # Upgrade independently before a targeted swap. The conflict-removal
        # answer is never applied to the unrestricted full-system upgrade.
        if pacman_tx "$action" --needed --noconfirm; then upgraded=true; break; fi
        [[ ! -e /var/lib/pacman/db.lck ]] || die "database locked after the system upgrade failed"
    fi
    if [[ $action == -Syu ]]; then warn "retrying the full upgrade with a fresh sync database"; fi
done
[[ $upgraded == true ]] || die "system upgrade failed"
pacman -Qq > "$work/packages"
missing=()
for pkg in "${targets[@]}"; do
    if ! grep -Fxq -- "$pkg" "$work/packages"; then missing+=("$pkg"); fi
done
if (( ${#missing[@]} )); then
    pacman_tx -S --needed --noconfirm --ask=4 -- "${missing[@]}" || die "profile package transaction failed"
fi
pacman -Qq > "$work/packages"
for pkg in "${add[@]}" "${vulkan[@]}"; do grep -Fxq -- "$pkg" "$work/packages" || die "profile package missing: $pkg"; done
pacman_tx -D --asexplicit -- "${add[@]}" || die "marking profile packages explicit failed"
rollback_armed=false
rm -rf -- "$recovery"
sync -- "${BACKUPS%/*}" || warn "could not flush completed package checkpoint"

for dst in "${destinations[@]}"; do deploy "$SYSDIR$dst" "$dst"; done
printf 'rw root=UUID=%s %s\n' "$uuid" "$RY_KERNEL_PARAMS" > "$work/cmdline"
deploy "$work/cmdline" /etc/kernel/cmdline

# Rewrite only ext4 option fields. Preserve other rows, spacing, and comments.
awk '
/^[ \t]*#/ || NF < 4 { print; next }
$3 != "ext4" { print; next }
$4 ~ /^[0-9]+$/ { print; next }
$4 ~ /(^|,)noatime(,|$)/ && $4 ~ /(^|,)lazytime(,|$)/ && $4 ~ /(^|,)commit=10(,|$)/ && $4 !~ /(^|,)(defaults|relatime|atime|strictatime|nolazytime)(,|$)/ && (t = $4) != "" && gsub(/(^|,)commit=/, "", t) == 1 { print; next }
{
    n = split($4, opts, ",")
    has_noat = 0; has_lazy = 0; out = ""
    for (i = 1; i <= n; i++) {
        o = opts[i]
        if (o == "") continue
        if (o == "relatime" || o == "atime" || o == "strictatime" || o == "nolazytime") continue
        if (o == "defaults") continue
        if (o ~ /^commit=/) continue
        if (o == "noatime") has_noat = 1
        if (o == "lazytime") has_lazy = 1
        out = (out == "" ? o : out "," o)
    }
    if (!has_noat)  out = (out == "" ? "noatime"  : out ",noatime")
    if (!has_lazy)  out = (out == "" ? "lazytime" : out ",lazytime")
    out = (out == "" ? "commit=10" : out ",commit=10")
    pos = 1
    for (f = 1; f <= 3; f++) {
        match(substr($0, pos), /[^ \t]+/); pos += RSTART + RLENGTH - 1
        match(substr($0, pos), /[ \t]+/);  pos += RSTART + RLENGTH - 1
    }
    match(substr($0, pos), /[^ \t]+/)
    print substr($0, 1, pos + RSTART - 2) out substr($0, pos + RSTART + RLENGTH - 1)
}' /etc/fstab > "$work/fstab"
[[ -s $work/fstab ]] || die "empty fstab rewrite"
# awk emits a newline after every record. Match an originally unterminated
# last line so an otherwise unchanged fstab stays byte-identical.
if [[ $(tail -c 1 /etc/fstab | wc -l) == 0 ]]; then truncate -s -1 -- "$work/fstab"; fi
if ! cmp -s -- /etc/fstab "$work/fstab"; then
    findmnt --verify --tab-file "$work/fstab" || die "rewritten fstab failed validation"
    deploy "$work/fstab" /etc/fstab preserve
fi

pacman -Qq > "$work/packages"
remove=()
for pkg in "${del[@]}"; do
    if grep -Fxq -- "$pkg" "$work/packages"; then remove+=("$pkg"); fi
done
if (( ${#remove[@]} )); then
    pacman_tx -Rns --noconfirm -- "${remove[@]}" || die "conflicting package removal failed"
fi
pacman -Qq > "$work/packages"
for pkg in "${add[@]}" "${vulkan[@]}"; do grep -Fxq -- "$pkg" "$work/packages" || die "required package missing after removals: $pkg"; done
for pkg in "${del[@]}"; do
    if grep -Fxq -- "$pkg" "$work/packages"; then die "conflicting package still installed: $pkg"; fi
done

# Query unit-file state only. There is no target service manager in a chroot.
for op in mask enable; do
    if [[ $op == mask ]]; then units=("${mask[@]}"); wanted=masked
    else units=("${enable[@]}"); wanted=enabled; fi
    for unit in "${units[@]}"; do
        rc=0
        state=$(systemctl --root=/ is-enabled -- "$unit" 2>/dev/null) || rc=$?
        if [[ $state == not-found || ( -z $state && $rc == 4 ) ]]; then
            if [[ $op == enable ]]; then warn "expected unit not installed: $unit"
            else log "Skipping absent unit $unit"; fi
            continue
        fi
        [[ $state == "$wanted" ]] && continue
        systemctl --root=/ "$op" -- "$unit" || die "could not $op $unit"
        state=$(systemctl --root=/ is-enabled -- "$unit" 2>/dev/null) || true
        [[ $state == "$wanted" ]] || die "$unit state is '$state', expected '$wanted'"
    done
done

log "Rebuilding the verified target boot configuration"
mkinitcpio -P || die "mkinitcpio failed"
sdboot-manage --esp-path=/boot gen || die "boot entry generation failed"
# Calamares manages the firmware boot order. Update only this target ESP.
bootctl --esp-path=/boot --no-variables --graceful update || die "systemd-boot binary refresh failed"
shopt -s nullglob
kernels=(/boot/vmlinuz-*)
initramfs=(/boot/initramfs-*.img)
(( ${#kernels[@]} && ${#initramfs[@]} )) || die "missing kernel or initramfs image on the ESP"
for file in "${kernels[@]}" "${initramfs[@]}"; do
    [[ -f $file && -s $file ]] || die "invalid boot image: $file"
done
check_entry_image() {
    local entry=$1 image=$2 canonical
    [[ /${image#/}/ != */../* ]] || die "parent traversal in $entry: $image"
    canonical=$(realpath -e -- "/boot/${image#/}") || die "missing image in $entry: $image"
    [[ $canonical == /boot/* && -f $canonical && -s $canonical ]] || die "invalid image in $entry: $image"
}
linux_entries=0
read -ra profile_options <<< "$RY_KERNEL_PARAMS"
declare -A native=()
for pkgfile in /usr/lib/modules/*/pkgbase; do
    [[ -s $pkgfile ]] || continue
    pkgbase=$(cat -- "$pkgfile")
    [[ $pkgbase =~ ^[a-zA-Z0-9@._+-]+$ ]] || die "invalid kernel package name in $pkgfile"
    native[$pkgbase]=1
done
shopt -s nocaseglob
for entry in /boot/loader/entries/*.conf; do
    [[ ${entry##*/} != [aA][uU][tT][oO]-* && -f $entry ]] || continue
    kernel=$(awk '$1=="linux" { sub(/^[[:space:]]*linux[[:space:]]+/,""); sub(/[[:space:]]+$/,""); value=$0 } END { print value }' "$entry")
    [[ -n $kernel ]] || continue
    check_entry_image "$entry" "$kernel"
    awk '$1=="initrd" { sub(/^[[:space:]]*initrd[[:space:]]+/,""); sub(/[[:space:]]+$/,""); print }' "$entry" > "$work/initrds"
    [[ -s $work/initrds ]] || die "no initrd listed in $entry"
    while IFS= read -r image; do check_entry_image "$entry" "$image"; done < "$work/initrds"
    base=${entry##*/}
    base=${base%.conf}
    base=${base%-fallback}
    # A manager-generated native entry is named for the installed pkgbase.
    # Foreign Linux entries may use an independent root and kernel options.
    [[ -n ${native[$base]+x} ]] || continue
    [[ ${kernel#/} == "vmlinuz-$base" ]] || die "incorrect native kernel for $entry: $kernel"
    # BLS combines repeated options lines. systemd-boot-manager 23 also
    # appends LINUX_OPTIONS, so duplicate complete tokens are valid.
    options=$(awk '$1=="options" { for(i=2; i<=NF; i++) printf "%s ", $i }' "$entry")
    read -ra words <<< "$options"
    root_seen=false
    access=""
    for word in "${words[@]}"; do
        case "$word" in
            root=*) selected=$(selector_uuid "${word#root=}") || die "unresolved root in $entry: $word"
                    [[ ${selected,,} == "${uuid,,}" ]] || die "wrong root in $entry: $word"
                    root_seen=true ;;
            ro|rw) access=$word ;;
        esac
    done
    [[ $root_seen == true && $access == rw ]] || die "$entry must select the target root and mount it rw"
    [[ $entry == *-fallback.conf ]] && continue
    for token in "${profile_options[@]}"; do
        [[ " $options" == *" $token "* ]] || die "$entry lacks kernel option $token"
    done
    linux_entries=$((linux_entries + 1))
done
(( linux_entries )) || die "no valid native non-fallback Linux boot entry was generated"
log "Verified $linux_entries non-fallback Linux boot entry/entries. After reboot run ry-verify.fish --verify as the installed user."

