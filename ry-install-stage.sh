#!/bin/sh
# Calamares live-side stage for the GTR9 Pro profile, v7.312.0.
set -eu
export LC_ALL=C
export PATH=/usr/local/sbin:/usr/local/bin:/usr/bin

stage=/usr/local/share/ry-install
target_user=${2:-}
logfile=
log() {
    printf '[ry-install-stage] %s\n' "$*"
    if [ -n "$logfile" ]; then printf '[ry-install-stage] %s\n' "$*" >> "$logfile"; fi
}
die() { log "ERROR: $*" >&2; exit 1; }
[ "$(id -u)" = 0 ] || die "the stage requires the live installer root account"
[ "$#" = 2 ] && [ -n "$target_user" ] || die "Calamares must provide the mounted target root and username"
case "$target_user" in
    root|''|[!a-z_]*|*[!a-z0-9_$-]*) die "invalid target desktop username" ;;
    *'$'*)
        case "${target_user%'$'}" in *'$'*) die "invalid target desktop username" ;; esac ;;
esac
case "$1" in /*) ;; *) die "target root must be absolute";; esac
root=$(realpath -e -- "$1") || die "cannot resolve the target root"
[ ! "$root" -ef / ] || die "refusing to use the live root as the target"
mountpoint -q -- "$root" || die "the target must be a mounted filesystem"

# Compare against a normalized, symlink-resolved spelling even when the last
# component has not been created. Reject aliases before writing outside chroot.
plain_path() { [ "$(realpath -m -- "$1")" = "$1" ] || die "linked or noncanonical target path: $1"; }
plain_path "$root/boot"
[ "$(findmnt -no FSTYPE --mountpoint "$root/boot")" = vfat ] || die "mount the target EFI system partition directly at /boot"
esp=$(findmnt -no SOURCE --mountpoint "$root/boot")
[ -b "$esp" ] || die "the EFI system partition at /boot must resolve to a local block device: $esp"
esp_type=$(lsblk -dnro PARTTYPE -- "$esp" | tr '[:upper:]' '[:lower:]')
case "$esp_type" in c12a7328-f81f-11d2-ba4b-00a0c93ec93b|0xef|ef) ;; *) die "$esp at /boot is not an EFI system partition";; esac

root_fs=$(findmnt -no FSTYPE --mountpoint "$root")
root_src=$(findmnt -no SOURCE --mountpoint "$root")
root_dev=${root_src%%\[*}
[ -b "$root_dev" ] || die "the target root must resolve to a local block device"
root_types=$(lsblk -snro TYPE -- "$root_dev") || die "cannot identify root storage: $root_dev"
if printf '%s\n' "$root_types" | grep -Eq '^(crypt|dm|lvm|md|raid.*|mpath)$'; then
    die "the pinned initramfs profile cannot unlock or assemble this root storage: $root_types"
fi
[ "$root_fs" != zfs ] || die "the pinned initramfs profile lacks a ZFS root hook"
if [ "$root_fs" = btrfs ]; then
    # ry-install 7.310.0+ refuses any Btrfs subvolume root (FSROOT != /), and
    # the pinned command line carries no rootflags=subvol=. Require top-level.
    root_fsroot=$(findmnt -no FSROOT --mountpoint "$root" 2>/dev/null || true)
    [ "$root_fsroot" = / ] || die "ry-install refuses Btrfs subvolume root ($root_fsroot); use plain ext4 or top-level Btrfs"
    default_id=$(btrfs subvolume get-default "$root" | awk '$1=="ID" {print $2}') || die "cannot query Btrfs default subvolume on $root"
    mounted_id=$(btrfs inspect-internal rootid "$root") || die "cannot query Btrfs mounted root ID on $root"
    [ -n "$default_id" ] && [ "$default_id" = "$mounted_id" ] || die "the installed Btrfs root must be its default top-level subvolume"
fi
root_uuid=$(findmnt -no UUID --mountpoint "$root") || root_uuid=
if [ -z "$root_uuid" ]; then
    root_uuid=$(blkid -s UUID -o value -- "$root_dev") || root_uuid=
fi
# The chroot separately compares this observed UUID against its fstab.
case "$root_uuid" in *[!0-9a-fA-F-]*|'') die "missing or invalid filesystem UUID on $root_dev";; esac
printf '%s\n' "$root_uuid" | grep -Eq '^[[:xdigit:]]{8}(-[[:xdigit:]]{4}){3}-[[:xdigit:]]{12}$' \
    || die "malformed filesystem UUID on $root_dev"

[ -d "$stage/system" ] && [ -d "$stage/user" ] || die "the live ISO lacks a complete GTR9 Pro payload"
tmp=$(mktemp -d)
incoming=
old=
cleanup() {
    rc=$?
    set +e
    rm -rf -- "$tmp"
    [ -z "$incoming" ] || rm -rf -- "$incoming"
    if [ -n "$old" ] && [ -d "$old/previous" ] && [ ! -e "$root$stage" ]; then
        mv -T -- "$old/previous" "$root$stage" || log "WARN: could not restore $root$stage from $old/previous" >&2
    fi
    [ -z "$old" ] || rm -rf -- "$old"
    exit "$rc"
}
trap cleanup EXIT
trap 'exit 129' HUP
trap 'exit 130' INT
trap 'exit 143' TERM

verify_payload() (
    cd -- "$1" || exit 1
    [ -f payload.sha256 ] || exit 1
    # Reject omitted files and links in addition to incorrect checksums.
    find . ! -type d ! -type f -print > "$tmp/special" || exit 1
    [ ! -s "$tmp/special" ] || exit 1
    find . -type f ! -path ./payload.sha256 -printf '%P\n' > "$tmp/files" || exit 1
    sort -o "$tmp/files" "$tmp/files" || exit 1
    awk '{
        digest=substr($0,1,64); name=substr($0,67); sub(/^\.\//,"",name)
        if(length(digest)!=64 || digest !~ /^[a-f0-9]+$/ || substr($0,65,2) !~ /^ [ *]$/ ||
           name !~ /^[[:alnum:]_.+\/-]+$/ || name ~ /(^|\/)(\.|\.\.)(\/|$)|^\/|\/\//) exit 1
        print name
    }' payload.sha256 > "$tmp/declared" || exit 1
    sort -o "$tmp/declared" "$tmp/declared" || exit 1
    cmp -s "$tmp/files" "$tmp/declared" && sha256sum --strict --check --status -- payload.sha256
)
verify_payload "$stage" || die "live payload checksum or inventory mismatch"
for name in profile.env system.paths user.paths ry-install-post.sh ry-install.fish ry-verify.fish; do
    [ -s "$stage/$name" ] || die "missing payload file $name"
done
count=$(sed -n "s/^RY_USER_COUNT='\([0-9][0-9]*\)'$/\1/p" "$stage/profile.env")
awk -v n="$count" '
    $0 !~ /^\.config\/[[:alnum:]_.+\/-]+$/ || $0 ~ /(^|\/)(\.|\.\.)(\/|$)|\/\/|\/$/ || seen[$0]++ {exit 1}
    END {if (n !~ /^[1-9][0-9]*$/ || NR != n) exit 1}
' "$stage/user.paths" || die "invalid user.paths or RY_USER_COUNT"
(cd "$stage/user" && find . -type f -printf '%P\n') > "$tmp/users"
sort -o "$tmp/users" "$tmp/users"
sort "$stage/user.paths" > "$tmp/expected-users"
cmp -s "$tmp/users" "$tmp/expected-users" || die "user payload differs from user.paths"

plain_path "$root/etc/passwd"
identity=$(awk -F: -v u="$target_user" '$1==u {n++; if ($3 !~ /^[0-9]+$/ || $3+0==0 || $4 !~ /^[0-9]+$/ || $6 !~ /^\//) bad=1; print $3 ":" $4 ":" $6} END{if(n!=1||bad) exit 1}' "$root/etc/passwd") || die "invalid target account: $target_user"
uid=${identity%%:*}; rest=${identity#*:}; gid=${rest%%:*}; home=${rest#*:}
plain_path "$root$home"
[ "$home" != / ] && [ -d "$root$home" ] && [ "$(stat -c %u -- "$root$home")" = "$uid" ] || die "unsafe or missing target home for $target_user"
while IFS= read -r rel || [ -n "$rel" ]; do
    plain_path "$root$home/$rel"
done < "$stage/user.paths"
for path in "$root/var/log" "$root/var/log/ry-install-post.log" "$root$stage" "$root/usr/local/bin"; do plain_path "$path"; done
install -d -m 0755 -- "$root/var/log"
logfile=$root/var/log/ry-install-post.log
if [ -e "$logfile" ] || [ -L "$logfile" ]; then
    [ -f "$logfile" ] && [ ! -L "$logfile" ] && [ "$(stat -c '%u:%g:%h' -- "$logfile")" = 0:0:1 ] \
        && [ -z "$(find "$logfile" -maxdepth 0 -perm /022 -print)" ] || { logfile=; die "unsafe existing stage log"; }
fi
log "Target $root; user $target_user; root device $root_dev; EFI system partition $esp"

# Verify the replacement before moving an existing payload out of the way.
parent=$(dirname -- "$root$stage")
install -d -m 0755 -- "$parent" "$root/usr/local/bin"
incoming=$(mktemp -d -- "$parent/.ry-install.stage.XXXXXXXX")
cp -a -- "$stage/." "$incoming/"
verify_payload "$incoming" || die "copied payload checksum or inventory mismatch"
if [ -e "$root$stage" ]; then
    [ -d "$root$stage" ] || die "$root$stage is not a directory"
    old=$(mktemp -d -- "$parent/.ry-install.previous.XXXXXXXX")
    mv -T -- "$root$stage" "$old/previous"
fi
mv -T -- "$incoming" "$root$stage"
incoming=
for name in ry-install-post.sh ry-install.fish ry-verify.fish; do
    plain_path "$root/usr/local/bin/$name"
    install -m 0755 -- "$root$stage/$name" "$root/usr/local/bin/$name"
done

# Create account files with the target user's privileges. Use sibling temporary
# files so writes never truncate a linked inode or leave a partial config.
user_write() {
    # Expand the snippet only inside the target under the account UID.
    # shellcheck disable=SC2016
    chroot --userspec="$uid:$gid" --groups="$gid" "$root" /bin/sh -eu -c '
        umask 077
        home=$1; rel=$2; policy=$3
        dst="$home/$rel"; dir=${dst%/*}
        [ "$(realpath -m -- "$dst")" = "$dst" ] || { echo "Linked or invalid target: $dst" >&2; exit 1; }
        mkdir -p -- "$dir"
        [ "$(stat -c %u -- "$dir")" = "$(id -u)" ] || exit 1
        if [ "$policy" = config ]; then
            cur=$dir
            while [ "$cur" != "$home" ] && [ "$cur" != / ] && [ -n "$cur" ]; do
                [ "$(stat -c %u -- "$cur")" = "$(id -u)" ] || exit 1
                [ -z "$(find "$cur" -maxdepth 0 -perm /022 -print)" ] || { echo "Writable managed parent: $cur" >&2; exit 1; }
                cur=${cur%/*}
            done
        else
            # ry-install requires its own private working directories.
            chmod 0700 -- "$home/ry-install" "$dir"
        fi
        [ ! -e "$dst" ] || [ -f "$dst" ] || exit 1
        if [ "$policy" = first ]; then
            case "$dst" in *.ry.absent) peer=${dst%absent}orig ;; *.ry.orig) peer=${dst%orig}absent ;; *) exit 1 ;; esac
            [ ! -L "$peer" ] && { [ ! -e "$peer" ] || [ -f "$peer" ]; } || exit 1
            # A reinstall using an existing home keeps the first baseline,
            # including its absence marker. Do not publish conflicting markers.
            if [ -f "$dst" ] || [ -f "$peer" ]; then exit 0; fi
        fi
        t=$(mktemp -- "$dir/.ry-install.XXXXXXXX")
        trap '\''rm -f -- "$t"'\'' EXIT
        cat > "$t"
        chmod 0600 -- "$t"
        mv -fT -- "$t" "$dst"
    ' sh "$home" "$1" "$2"
}

post_rc=0
RY_ROOT_UUID="$root_uuid" chroot "$root" /usr/local/bin/ry-install-post.sh || post_rc=$?
# The private root-side recovery copies survive failed transactions and retries.
# Publish only the known filenames. The account never receives a root write
# through its home, even if the home was reused during a reinstall.
backup_dir="$root/var/lib/ry-install-iso/backups"
plain_path "$backup_dir"
if [ -d "$backup_dir" ]; then
    for dir in "${backup_dir%/*}" "$backup_dir"; do
        [ "$(stat -c '%u:%g:%a' -- "$dir")" = 0:0:700 ] || die "unsafe private recovery directory: $dir"
    done
    for base in _boot_loader_loader.conf _etc_kernel_cmdline _etc_sdboot-manage.conf _etc_mkinitcpio.conf _etc_fstab; do
        for suffix in orig absent bak; do
            name="$base.ry.$suffix"; src="$backup_dir/$name"
            [ ! -L "$src" ] || die "linked private recovery file: $name"
            [ -f "$src" ] || continue
            [ "$(stat -c '%u:%g:%h:%a' -- "$src")" = 0:0:1:600 ] || die "unsafe private recovery file: $name"
            policy=first; [ "$suffix" != bak ] || policy=latest
            user_write "ry-install/backups/$name" "$policy" < "$src" || die "could not publish recovery file $name (post hook status $post_rc)"
        done
    done
fi
[ "$post_rc" -eq 0 ] || die "target post-install hook failed (status $post_rc); see $logfile"

while IFS= read -r rel || [ -n "$rel" ]; do
    user_write "$rel" config < "$stage/user/$rel" || die "could not install $home/$rel"
done < "$stage/user.paths"
log "Installed $count user configs at 0600; after reboot run ry-verify.fish --verify as $target_user"
