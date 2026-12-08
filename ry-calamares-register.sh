#!/bin/sh
# Register the GTR9 Pro module after the CachyOS launcher writes its settings.
# v7.309.0
set -eu

stage=/usr/local/share/ry-install
settings=/etc/calamares/settings.conf
modules=/etc/calamares/modules
name=shellprocess-ry-install.conf
fail() { printf 'ry-install: %s\n' "$*" >&2; exit 1; }

[ -r "$stage/$name" ] || fail "missing module configuration $stage/$name"
[ -f "$settings" ] && [ ! -L "$settings" ] || fail "missing or linked $settings"
install -d -m 0755 -- "$modules"
tmp=$(mktemp -- "${settings}.ry.XXXXXXXX")
trap 'rm -f -- "$tmp"' EXIT
trap 'exit 1' HUP INT TERM

# Keep unrelated settings, comments and existing instances byte-for-byte. Only
# accept the block-style CachyOS layout and a single umount in the exec phase.
awk '
{
    original[NR] = $0
    line = $0; sub(/[[:space:]]*#.*/, "", line); sub(/[[:space:]]+$/, "", line)
    if (line ~ /^[[:alnum:]_-]+:/) group = ""
    if (line == "instances:") { group = "instances"; ins = NR; ins_count++ }
    if (line == "sequence:") { group = "sequence"; seq_count++ }
    if (group == "sequence" && line ~ /^-[[:space:]]+[[:alnum:]_-]+:$/)
        exec_phase = (line ~ /^-[[:space:]]+exec:$/)
    if (line ~ /^[[:space:]]*-[[:space:]]+id:[[:space:]]+ry-install$/) {
        if (group != "instances") invalid = 1
        id = NR; id_count++
    }
    if (line ~ /^[[:space:]]*-[[:space:]]+shellprocess@ry-install$/) {
        if (group != "sequence" || !exec_phase) invalid = 1
        step = NR; step_count++
    }
    if (group == "sequence" && exec_phase && line ~ /^[[:space:]]+-[[:space:]]+umount$/) {
        unmount = NR; unmount_count++
        indent = line; sub(/-.*/, "", indent)
        if (step && previous != step) invalid = 1
    }
    clean[NR] = line
    if (line != "") previous = NR
}
END {
    if (ins_count != 1 || seq_count != 1 || unmount_count != 1 || id_count > 1 || step_count > 1 || invalid) exit 1
    if (id && (clean[id+1] !~ /^[[:space:]]+module:[[:space:]]+shellprocess$/ ||
               clean[id+2] !~ /^[[:space:]]+config:[[:space:]]+shellprocess-ry-install\.conf$/)) exit 1
    if (step && step >= unmount) exit 1
    for (i=1; i<=NR; i++) {
        if (i == unmount && !step) print indent "- shellprocess@ry-install"
        print original[i]
        if (i == ins && !id) {
            print "- id:       ry-install"
            print "  module:   shellprocess"
            print "  config:   shellprocess-ry-install.conf"
        }
    }
}' "$settings" > "$tmp" || fail "ambiguous or incompatible Calamares settings in $settings"
install -m 0644 -- "$stage/$name" "$modules/$name"
if ! cmp -s -- "$tmp" "$settings"; then
    chmod --reference="$settings" -- "$tmp"
    chown --reference="$settings" -- "$tmp"
    mv -fT -- "$tmp" "$settings"
fi
printf 'ry-install: registered shellprocess@ry-install immediately before umount\n'
