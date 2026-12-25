#!/usr/bin/env -S fish --no-config
# Prepare the CachyOS desktop ISO tree on a configured GTR9 Pro.
# v7.312.0 — 2026-12-25

umask 022
set -q CDPATH; and set -e CDPATH
set -q GREP_OPTIONS; and set -e GREP_OPTIONS

set -g VERSION "7.312.0"
set -g INSTALL_SHA d469d26f23fb3ffce50f728fc436a5e5ec4b854cb2c6f08749e33a5edc5d8e0a
set -g VERIFY_SHA 76de80414cbd40ba6506913873e31fb9b66dd21c2d153b8ac2a8201d0f9c8605
set -g STATIC_SHA b82e57294bd407cb3e7e6871449e7bb298e6b042ba07e0a1a90790ecdea812d3
set -g ISO_REPO https://github.com/CachyOS/CachyOS-Live-ISO.git
set -g ISO_COMMIT 8881bd4bea1f00efdfc27152e2ad44307de808df
set -g SCRIPT_DIR (command realpath -- (status dirname)); or exit 1
set -g BUILD_TMP ''
set -g OUTPUT "$SCRIPT_DIR/cachyos-custom-iso"
set -g STAGE_REL usr/local/share/ry-install
set -g BUNDLE_FILES ry-install-stage.sh ry-calamares-register.sh ry-install-post.sh shellprocess-ry-install.conf
set -g EXEC_PAYLOAD ry-install-stage.sh ry-calamares-register.sh ry-install-post.sh ry-install.fish ry-verify.fish

function fail
    printf '[FAIL] %s\n' "$argv" >&2
    return 1
end

function info
    printf '[INFO] %s\n' "$argv" >&2
end

for flag in _flag_help _flag_version _flag_dry_run _flag_replace _flag_force
    # Mask external defaults without writing the user's universal variables.
    set -g $flag
end
argparse 'h/help' 'v/version' 'dry-run' 'replace' 'force' -- $argv; or exit 2
if test (count $argv) -ne 0
    fail "Unexpected argument: $argv"; exit 2
end
if set -q _flag_help[1]
    printf '%s\n' "setup.fish v$VERSION — prepare a CachyOS GTR9 Pro ISO build tree" \
        'Usage: fish --no-config setup.fish [--dry-run] [--replace | --force]' \
        '  --dry-run   Inspect prerequisites and preview the build without writing or cloning.' \
        '  --replace   Prepare a fresh tree, keep the existing tree as a sibling, then publish.' \
        '  --force     Implies --replace; allow unpinned sources and skip the host verifier.' \
        '  -h, --help  Show help.  -v, --version  Print the bundle version.' \
        'RY_INSTALL_PATH and RY_VERIFY_PATH select the upstream scripts explicitly.' \
        'Without overrides, search ~/src, ~, and checkouts alongside this bundle.'; or exit 1
    exit 0
end
if set -q _flag_version[1]
    printf 'setup.fish v%s\n' "$VERSION"; or exit 1
    exit 0
end
if test (id -u) -eq 0
    fail 'Run setup as the configured desktop user. Use sudo only when requested.'; exit 1
end

# argparse sets function-local flags. Capture them for the helper functions.
set -g DRY_RUN 0
set -g ALLOW_REPLACE 0
set -g FORCE 0
set -q _flag_dry_run[1]; and set DRY_RUN 1
set -q _flag_replace[1]; and set ALLOW_REPLACE 1
set -q _flag_force[1]; and set FORCE 1; and set ALLOW_REPLACE 1

function locate_script --argument-names name override
    if test -n "$override"
        if not test -f "$override"
            fail "Explicit $name path does not exist: $override"; return 1
        end
        command realpath -- "$override"
        return $status
    end
    for path in "$HOME/src/$name/$name.fish" "$HOME/$name/$name.fish" "$SCRIPT_DIR/../$name/$name.fish" "$SCRIPT_DIR/../$name.fish"
        if test -f "$path"
            command realpath -- "$path"
            return $status
        end
    end
    fail "Cannot find $name.fish. Set its path explicitly or clone $name into ~/src/."
end

function digest --argument-names path
    set -l line (command sha256sum < "$path"); or return 1
    string split -f1 ' ' -- "$line"
end

function script_version --argument-names path
    set -l versions (command awk '
        { line = $0; sub(/#.*/, "", line) }
        match(line, /(^|[;[:space:]])set -g (--[[:space:]]+)?VERSION "[0-9]+\.[0-9]+\.[0-9]+(-[A-Za-z0-9._-]+)?"([;[:space:]]|$)/) {
            s = substr(line, RSTART, RLENGTH)
            sub(/^[^"]*"/, "", s); sub(/".*$/, "", s)
            print s; ++found
        }
        END { if (found != 1) exit 1 }
    ' "$path")
    or begin; fail "Cannot identify one upstream VERSION in $path"; return 1; end
    echo "$versions"
end

function managed_count --argument-names path
    command awk '
        { line = $0; sub(/#.*/, "", line) }
        match(line, /(^|[;[:space:]])set -g (--[[:space:]]+)?_RY_MANAGED_FILE_COUNT [0-9]+([;[:space:]]|$)/) {
            s = substr(line, RSTART, RLENGTH)
            sub(/^.*_RY_MANAGED_FILE_COUNT[[:space:]]+/, "", s)
            sub(/[^0-9].*$/, "", s)
            print s; ++found
        }
        END { if (found != 1) exit 1 }
    ' "$path"
end

# Parse only literal space-separated words, optionally double-quoted, with
# backslash continuation and trailing comments. Never source an installer.
function read_list --argument-names name file
    command awk -v name="$name" '
        BEGIN { start="^[[:space:]]*set -g (--[[:space:]]+)?" name "[[:space:]]+"; bs=sprintf("%c",92) }
        $0 ~ start { if (++declarations != 1) exit 1; active=1; sub(start,"") }
        !active { next }
        {
            sub(/[[:space:]]+#.*/, ""); sub(/[[:space:]]+$/, "")
            continuation=(substr($0,length($0),1) == bs)
            if (continuation) $0=substr($0,1,length($0)-1)
            for (i=1; i<=NF; ++i) {
                word=$i
                if (word ~ /^"[^"]+"$/) word=substr(word,2,length(word)-2)
                if (word !~ /^[A-Za-z0-9_.$\/@:=+-]+$/ || seen[word]++) exit 1
                print word; ++words
            }
            active=continuation
        }
        END { if (declarations != 1 || active || !words) exit 1 }
    ' "$file"
    or begin; fail "Unsupported, missing, or duplicate declaration: $name in $file"; return 1; end
end

function safe_path --argument-names path pattern
    string match -qr -- "$pattern" "$path"; and not string match -qr '(^|/)[.]{1,2}(/|$)|//|/$' -- "$path"
end

function load_pair
    set -g RY_INSTALL (locate_script ry-install "$RY_INSTALL_PATH"); or return 1
    set -g RY_VERIFY (locate_script ry-verify "$RY_VERIFY_PATH"); or return 1
    set -g INSTALL_VERSION (script_version "$RY_INSTALL"); or return 1
    set -g VERIFY_VERSION (script_version "$RY_VERIFY"); or return 1
    set -g INSTALL_HASH (digest "$RY_INSTALL"); or return 1
    set -g VERIFY_HASH (digest "$RY_VERIFY"); or return 1
    info "ry-install $INSTALL_VERSION  $INSTALL_HASH  $RY_INSTALL"
    info "ry-verify  $VERIFY_VERSION  $VERIFY_HASH  $RY_VERIFY"
    if test "$INSTALL_VERSION" != "$VERIFY_VERSION"
        fail 'Installer and verifier versions differ. Use a matched pair.'; return 1
    end
    if test "$INSTALL_VERSION" != "$VERSION"; or test "$INSTALL_HASH" != "$INSTALL_SHA"; or test "$VERIFY_HASH" != "$VERIFY_SHA"
        if test "$FORCE" -eq 0
            fail "The selected scripts differ from the audited $VERSION release. See README.md for exact checkouts."; return 1
        end
        info 'WARNING: --force accepted unpinned sources. Review both scripts before installing.'
    end
    for name in SYSTEM_DESTINATIONS USER_DESTINATIONS KERNEL_PARAMS MASK EXPECTED_SERVICES PKGS_ADD PKGS_DEL EXPECTED_VULKAN_PKGS COUNTRY
        set -l values (read_list "$name" "$RY_INSTALL"); or return 1
        set -l peer (read_list "$name" "$RY_VERIFY"); or return 1
        if test (string join ' ' -- $values) != (string join ' ' -- $peer)
            fail "Installer and verifier disagree about $name"; return 1
        end
        set -g $name $values
    end
    set -l total (count $SYSTEM_DESTINATIONS $USER_DESTINATIONS)
    for path in "$RY_INSTALL" "$RY_VERIFY"
        set -l declared (managed_count "$path")
        if test (count $declared) -ne 1; or test "$declared" != "$total"
            fail "$path managed count does not match the $total destinations"; return 1
        end
    end
    for required in /etc/kernel/cmdline /etc/mkinitcpio.conf /etc/sdboot-manage.conf /etc/iw-regdomain /boot/loader/loader.conf
        contains -- "$required" $SYSTEM_DESTINATIONS; or begin; fail "Target hook requires $required"; return 1; end
    end
    set -g SYSTEM_PATHS
    for path in $SYSTEM_DESTINATIONS
        if test "$path" != /boot/loader/loader.conf
            safe_path "$path" '^/etc/[A-Za-z0-9._/-]+$'; or begin; fail "Unsupported system destination $path"; return 1; end
        end
        test "$path" = /etc/kernel/cmdline; or set -a SYSTEM_PATHS "$path"
    end
    set -g USER_PATHS
    for path in $USER_DESTINATIONS
        string match -q '$HOME/.config/*' -- "$path"; or begin; fail "Invalid user destination $path"; return 1; end
        set -l rel (string sub -s 7 -- "$path")
        safe_path "$rel" '^[.]config/[A-Za-z0-9._/-]+$'; or begin; fail "Invalid user destination $path"; return 1; end
        set -a USER_PATHS "$rel"
    end
    for pkg in $PKGS_ADD $PKGS_DEL $EXPECTED_VULKAN_PKGS
        string match -qr '^[a-z0-9][a-z0-9@._+-]*$' -- "$pkg"; or begin; fail "Invalid package $pkg"; return 1; end
    end
    for pkg in $PKGS_DEL
        if contains -- "$pkg" $PKGS_ADD $EXPECTED_VULKAN_PKGS
            fail "Package listed for both installation and removal: $pkg"; return 1
        end
    end
    for unit in $MASK $EXPECTED_SERVICES
        string match -qr '^[A-Za-z0-9][A-Za-z0-9@._-]*[.](service|socket|timer|target)$' -- "$unit"; or begin; fail "Invalid unit $unit"; return 1; end
    end
    for unit in $EXPECTED_SERVICES
        if contains -- "$unit" $MASK
            fail "Unit listed for both masking and enabling: $unit"; return 1
        end
    end
    if test (count $COUNTRY) -ne 1; or not string match -qr '^[A-Z]{2}$' -- "$COUNTRY"
        fail 'Invalid COUNTRY declaration'; return 1
    end
    for param in $KERNEL_PARAMS
        string match -qr '^[A-Za-z0-9_][A-Za-z0-9_.=-]*$' -- "$param"; or begin; fail "Invalid kernel token $param"; return 1; end
    end
    info "$total managed files: "(count $SYSTEM_PATHS)" staged system files, one target cmdline, "(count $USER_PATHS)" user files"
end

function copy_into_tree --argument-names src dst
    if test -L "$src"
        fail "Managed source became a symlink: $src"; return 1
    end
    command mkdir -p -- (dirname -- "$dst"); or return 1
    # Open the destination as the invoking user even if the ESP requires sudo.
    if not command cat -- "$src" > "$dst" 2>/dev/null
        if command -q sudo; and command sudo -n test -L "$src" 2>/dev/null
            command rm -f -- "$dst"; fail "Managed source became a symlink: $src"; return 1
        end
        command sudo cat -- "$src" > "$dst"; or begin; command rm -f -- "$dst"; fail "Cannot stage $src"; return 1; end
    end
    test -s "$dst"; or begin; command rm -f -- "$dst"; fail "Empty payload file: $src"; return 1; end
end

function write_payload --argument-names payload
    for path in $SYSTEM_PATHS
        copy_into_tree "$path" "$payload/system$path"; or return 1
    end
    for path in $USER_PATHS
        copy_into_tree "$HOME/$path" "$payload/user/$path"; or return 1
    end
    for file in $BUNDLE_FILES
        copy_into_tree "$SCRIPT_DIR/$file" "$payload/$file"; or return 1
    end
    copy_into_tree "$RY_INSTALL" "$payload/ry-install.fish"; or return 1
    copy_into_tree "$RY_VERIFY" "$payload/ry-verify.fish"; or return 1
    if test (digest "$payload/ry-install.fish") != "$INSTALL_HASH"; or test (digest "$payload/ry-verify.fish") != "$VERIFY_HASH"
        fail 'An upstream script changed while staging'; return 1
    end
    printf '%s\n' $SYSTEM_PATHS > "$payload/system.paths"; or return 1
    printf '%s\n' $USER_PATHS > "$payload/user.paths"; or return 1
    printf '%s\n' "# generated by setup.fish $VERSION" \
        "RY_VERSION='$INSTALL_VERSION'" "RY_STAGED_COUNT='"(count $SYSTEM_PATHS)"'" "RY_USER_COUNT='"(count $USER_PATHS)"'" \
        "RY_COUNTRY='$COUNTRY'" "RY_KERNEL_PARAMS='$KERNEL_PARAMS'" "RY_MASK='$MASK'" "RY_ENABLE='$EXPECTED_SERVICES'" \
        "RY_PKGS_ADD='$PKGS_ADD'" "RY_PKGS_DEL='$PKGS_DEL'" "RY_VULKAN_PKGS='$EXPECTED_VULKAN_PKGS'" > "$payload/profile.env"; or return 1
    set -l configs
    for path in $SYSTEM_PATHS
        set -a configs "system$path"
    end
    for path in $USER_PATHS
        set -a configs "user/$path"
    end
    # These 17 generators are host-invariant at the audited pair. Verify the
    # copied bytes against an independent rendering, including on forced runs.
    set -lx LC_ALL C
    set configs (printf '%s\n' $configs | command sort)
    if test "$INSTALL_HASH" = "$INSTALL_SHA"; and test "$VERIFY_HASH" = "$VERIFY_SHA"
        set -l records (command env -C "$payload" sha256sum -- $configs); or return 1
        set -l aggregate (printf '%s\n' $records | command sha256sum)
        if test (string split -f1 ' ' -- "$aggregate") != "$STATIC_SHA"
            fail 'Staged profile content differs from the pinned upstream generators. Reapply ry-install and check the build host.'; return 1
        end
    end
    set -l files $BUNDLE_FILES ry-install.fish ry-verify.fish system.paths user.paths profile.env $configs
    command env -C "$payload" sha256sum -- $files > "$payload/payload.sha256"; or return 1
    command env -C "$payload" chmod 0644 -- shellprocess-ry-install.conf system.paths user.paths profile.env payload.sha256 $configs; or return 1
    command env -C "$payload" chmod 0755 -- $EXEC_PAYLOAD; or return 1
    command env -C "$payload" sha256sum --strict --check --status payload.sha256; or return 1
end

function patch_iso --argument-names base
    set -l arch "$base/archiso"
    set -l pkgfile "$arch/packages_desktop.x86_64"
    if not test -f "$pkgfile"; and test -f "$arch/packages.x86_64"
        set pkgfile "$arch/packages.x86_64"
    end
    if not test -f "$pkgfile"; or test -L "$pkgfile"
        fail "Expected desktop package list not found in $arch"; return 1
    end
    # Preserve upstream ordering, blank lines and comments. Match literal names.
    command awk -v add="$PKGS_ADD $EXPECTED_VULKAN_PKGS" -v del="$PKGS_DEL" '
        BEGIN { n=split(add,a); split(del,d); for (i in d) drop[d[i]]=1 }
        { key=$0; sub(/[[:space:]]*#.*/, "", key); gsub(/^[[:space:]]+|[[:space:]]+$/, "", key)
          if (key in drop) print "#" $0; else {print; seen[key]=1} }
        END { for (i=1;i<=n;i++) if (!seen[a[i]]++) print a[i] }
    ' "$pkgfile" > "$pkgfile.ry-tmp"; or begin; fail "Cannot patch package list in $pkgfile"; return 1; end
    command mv -T -- "$pkgfile.ry-tmp" "$pkgfile"; or return 1

    set -l profile "$arch/profiledef.sh"
    if not test -f "$profile"; or test -L "$profile"
        fail "Missing or linked $profile"; return 1
    end
    command awk -v files="$EXEC_PAYLOAD" -v stage="/$STAGE_REL" '
        /^[[:space:]]*file_permissions=\([[:space:]]*$/ { inside=1; ++arrays }
        inside && /^[[:space:]]*\)[[:space:]]*$/ {
            n=split(files,f); for (i=1;i<=n;i++) printf "  [\"%s/%s\"]=\"0:0:755\"\n", stage,f[i]
            inside=0; ++closed
        }
        {print} END { if (arrays != 1 || closed != 1) exit 1 }
    ' "$profile" > "$profile.ry-tmp"; or begin; fail "Cannot patch file_permissions in $profile"; return 1; end
    command mv -T -- "$profile.ry-tmp" "$profile"; or return 1

    set -l launcher "$arch/airootfs/usr/local/bin/calamares-online.sh"
    if not test -f "$launcher"; or test -L "$launcher"
        fail "Missing or linked $launcher"; return 1
    end
    command awk -v stage="/$STAGE_REL" '
        /^[[:space:]]*sudo cp .*settings.*[[:space:]]+\/etc\/calamares\/settings[.]conf[[:space:]]*$/ {
            print $0 " || exit 1"; ++copies; next
        }
        /^[[:space:]]*exec[[:space:]]+pkexec-wrapper[[:space:]]+calamares([[:space:]]|$)/ {
            if (copies != 1) exit 1
            print "    sudo /bin/sh " stage "/ry-calamares-register.sh || exit 1"; ++calls
        }
        {print} END { if (copies != 1 || calls != 1) exit 1 }
    ' "$launcher" > "$launcher.ry-tmp"; or begin; fail "Expected settings copy and Calamares launch not found in $launcher"; return 1; end
    command chmod --reference="$launcher" -- "$launcher.ry-tmp"; or return 1
    command mv -T -- "$launcher.ry-tmp" "$launcher"; or return 1
    command bash -n "$profile"; and command bash -n "$launcher"
end

function prepare
    for file in $BUNDLE_FILES
        test -s "$SCRIPT_DIR/$file"; or begin; fail "Bundle file missing or empty: $file"; return 1; end
    end
    load_pair; or return 1
    if test -L "$OUTPUT"; or begin; test -e "$OUTPUT"; and not test -d "$OUTPUT"; end
        fail "Build destination must be a regular directory: $OUTPUT"; return 1
    end
    if test -d "$OUTPUT"; and test "$ALLOW_REPLACE" -eq 0
        fail "Build directory exists. Use --replace to retain it and prepare a new tree."; return 1
    end
    set -l paths $SYSTEM_DESTINATIONS
    for path in $USER_PATHS
        set -a paths "$HOME/$path"
    end
    for path in $paths
        if test -L "$path"
            fail "Managed file is a symlink: $path"; return 1
        end
        if test -f "$path"
            continue
        end
        if command -q sudo; and command sudo -n test -f "$path" 2>/dev/null
            if command sudo -n test -L "$path" 2>/dev/null
                fail "Managed file is a symlink: $path"; return 1
            end
            continue
        end
        set -l parent (dirname -- "$path")
        if not test -x "$parent"; and begin; not command -q sudo; or not command sudo -n true 2>/dev/null; end
            fail "Cannot inspect $path without cached sudo credentials. Run 'sudo -v' first, or deploy ry-install if missing."; return 1
        end
        fail "Missing or inaccessible managed host file: $path. Deploy ry-install before preparing the ISO."; return 1
    end
    if test "$DRY_RUN" -eq 1
        if test "$FORCE" -eq 1
            info 'Dry run: --force would skip the host verifier.'
        else
            info "Dry run: would run fish --no-config $RY_VERIFY --verify."
        end
        info "Would clone $ISO_REPO at $ISO_COMMIT, stage the profile, and patch desktop packages, permissions and the launcher."
        info "Would publish the prepared tree at $OUTPUT."
        return 0
    end
    if test "$FORCE" -eq 1
        info 'WARNING: --force skips the build-host verifier.'
    else
        command fish --no-config "$RY_VERIFY" --verify
        set -l result $status
        if test $result -ne 0
            fail "ry-verify --verify exited $result. Resolve the reported findings before building."; return 1
        end
        info 'Verifier exited 0. Review any WARN lines above.'
    end
    set -g BUILD_TMP (command mktemp -d -- "$SCRIPT_DIR/.ry-iso-build.XXXXXXXX"); or return 1
    command git clone --no-checkout -- "$ISO_REPO" "$BUILD_TMP"; or return 1
    command git -C "$BUILD_TMP" checkout -b gtr9-pro "$ISO_COMMIT"; or return 1
    set -l payload "$BUILD_TMP/archiso/airootfs/$STAGE_REL"
    if test -e "$payload"; or test -L "$payload"
        fail "Existing upstream payload at $payload"; return 1
    end
    write_payload "$payload"; or return 1
    patch_iso "$BUILD_TMP"; or return 1

    set -l previous ''
    if test -d "$OUTPUT"
        set previous (command mktemp -d -- "$OUTPUT.previous.XXXXXXXX"); or return 1
        command mv -T -- "$OUTPUT" "$previous"; or begin; command rmdir -- "$previous"; return 1; end
        info "Previous tree retained at $previous"
    end
    if not command mv -T -- "$BUILD_TMP" "$OUTPUT"
        if test -n "$previous"
            command mv -T -- "$previous" "$OUTPUT"; or fail "Restore the previous tree from $previous"
        end
        return 1
    end
    set -g BUILD_TMP ''
    info "Prepared $OUTPUT at CachyOS-Live-ISO $ISO_COMMIT."
    info 'Review git status and the generated payload. Build instructions and post-boot checks are in README.md.'
end

# An advisory lock on the bundle directory lasts for this invocation. Dry runs
# never create a file. Signal handlers sweep BUILD_TMP because Fish skips
# fish_exit on an unhandled SIGTERM or SIGHUP (deferred until foreground child exit).
function cleanup --on-event fish_exit
    if set -q BUILD_TMP; and test -n "$BUILD_TMP"
        set -l tmp "$BUILD_TMP"
        set -g BUILD_TMP ''
        command rm -rf --one-file-system -- "$tmp"
    end
end

function handle_signal --on-signal INT --on-signal TERM --on-signal HUP
    set -l sig (string replace -r '^SIG' '' -- "$argv[1]")
    set -l code 130
    switch "$sig"
        case HUP; set code 129
        case INT; set code 130
        case TERM; set code 143
    end
    cleanup
    fail "Interrupted by SIG$sig; temporary build tree removed."
    # Fish swallows exit codes inside --on-signal handlers; re-raise 128+N via sh.
    string match -qr '^[A-Z]+$' -- "$sig"; and exec /bin/sh -c "kill -$sig \$\$ 2>/dev/null; exit $code"
    functions -e handle_signal cleanup 2>/dev/null
    exit $code
end

if test "$DRY_RUN" -eq 1
    prepare
    exit $status
end
begin
    command flock --nonblock 9; or begin; fail 'Another setup is using this bundle directory'; exit 1; end
    prepare
    exit $status
end 9<"$SCRIPT_DIR"
