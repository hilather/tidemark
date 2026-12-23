#!/bin/sh
# Owned by: CI-rpm. Discover, rename, and checksum GitHub Release RPM assets.
set -eu
export LC_ALL=C

usage() {
    echo 'Usage: release-assets.sh find [dir] | stage <el> <tag> <srcdir> <outdir> | sums <dir> | selftest' >&2
    exit 1
}

one_rpm() {
    dir=$1
    if [ ! -d "$dir" ]; then
        echo "find: not a directory: $dir" >&2
        return 1
    fi
    # Unmatched globs stay literal; a missing file is zero matches, not one.
    set -- "$dir"/*.rpm
    count=0
    if [ -e "$1" ]; then
        count=$#
    fi
    if [ "$count" -ne 1 ] || [ ! -f "$1" ]; then
        echo "find: expected exactly one rpm in $dir" >&2
        return 1
    fi
    printf '%s\n' "$1"
}

cmd_find() {
    if [ "$#" -gt 1 ]; then
        usage
    fi
    dir=${1:-target/generate-rpm}
    one_rpm "$dir"
}

valid_tag() {
    # v<digit>..., and every character is in [A-Za-z0-9._+-]. Slash is excluded.
    case "$1" in
        v[0-9]*) ;;
        *) return 1 ;;
    esac
    case "$1" in
        *[!A-Za-z0-9._+-]*) return 1 ;;
    esac
}

cmd_stage() {
    if [ "$#" -ne 4 ]; then
        usage
    fi
    el=$1
    tag=$2
    srcdir=$3
    outdir=$4
    case "$el" in
        8.8|8.10) ;;
        *) echo 'stage: el must be 8.8 or 8.10' >&2; return 1 ;;
    esac
    if ! valid_tag "$tag"; then
        echo 'stage: invalid tag' >&2
        return 1
    fi
    rpm=$(one_rpm "$srcdir") || exit 1
    ver=${tag#v}
    name="tidemark-${ver}-rocky${el}.x86_64.rpm"
    case "$name" in
        */*) echo 'stage: refusing slash in asset name' >&2; return 1 ;;
    esac
    mkdir -p "$outdir"
    cp "$rpm" "$outdir/$name"
}

cmd_sums() {
    if [ "$#" -ne 1 ]; then
        usage
    fi
    dir=$1
    if [ ! -d "$dir" ]; then
        echo "sums: not a directory: $dir" >&2
        return 1
    fi
    set -- "$dir"/tidemark-*-rocky*.x86_64.rpm
    count=0
    if [ -e "$1" ]; then
        count=$#
    fi
    if [ "$count" -ne 2 ] || [ ! -f "$1" ] || [ ! -f "$2" ]; then
        echo "sums: expected exactly two release rpms in $dir" >&2
        return 1
    fi
    b1=$(basename "$1")
    b2=$(basename "$2")
    first=$(printf '%s\n%s\n' "$b1" "$b2" | sort | sed -n '1p')
    second=$(printf '%s\n%s\n' "$b1" "$b2" | sort | sed -n '2p')
    (
        cd "$dir" || exit 1
        # Text mode: "<64 hex><two spaces><bare name>". Do not pass -b.
        sha256sum "$first" "$second" > SHA256SUMS
    )
}

self_fail() {
    echo "selftest: $*" >&2
    exit 1
}

expect_fail() {
    if "$@" >/dev/null 2>&1; then
        echo "selftest: expected failure: $*" >&2
        exit 1
    fi
}

cmd_selftest() {
    if [ "$#" -ne 0 ]; then
        usage
    fi
    case "$0" in
        /*) script=$0 ;;
        *) script=$(pwd)/$0 ;;
    esac
    tmp=$(mktemp -d)
    trap 'rm -rf "$tmp"' EXIT HUP INT TERM

    mkdir -p "$tmp/empty" "$tmp/one" "$tmp/two" "$tmp/src"
    printf 'only\n' > "$tmp/one/only.rpm"
    printf 'a\n' > "$tmp/two/a.rpm"
    printf 'b\n' > "$tmp/two/b.rpm"
    printf 'payload\n' > "$tmp/src/built.rpm"
    printf 'side\n' > "$tmp/one/only.rpm.sha256"

    expect_fail "$script" find "$tmp/empty"
    expect_fail "$script" find "$tmp/missing"
    expect_fail "$script" find "$tmp/two"
    expect_fail "$script" find "$tmp/one" extra
    got=$("$script" find "$tmp/one") || self_fail 'find one rpm'
    [ "$got" = "$tmp/one/only.rpm" ] || self_fail "find printed: $got"

    def=$tmp/default
    mkdir -p "$def/target/generate-rpm"
    printf 'z\n' > "$def/target/generate-rpm/tidemark-0.1.0-1.el8.x86_64.rpm"
    printf 'h\n' > "$def/target/generate-rpm/tidemark-0.1.0-1.el8.x86_64.rpm.sha256"
    got=$(cd "$def" && "$script" find) || self_fail 'find default dir'
    [ "$got" = 'target/generate-rpm/tidemark-0.1.0-1.el8.x86_64.rpm' ] || self_fail "default find printed: $got"

    check_stage() {
        el=$1
        tag=$2
        expect=$3
        out=$tmp/stage-$el-$tag
        "$script" stage "$el" "$tag" "$tmp/src" "$out" || self_fail "stage $el $tag"
        [ -f "$out/$expect" ] || self_fail "missing $expect"
        cmp -s "$tmp/src/built.rpm" "$out/$expect" || self_fail "bytes $expect"
        [ -f "$tmp/src/built.rpm" ] || self_fail 'stage removed the source'
        set -- "$out"/*
        [ "$#" -eq 1 ] || self_fail "stage wrote extra files for $expect"
    }
    check_stage 8.8 v0.1.0-rc12 tidemark-0.1.0-rc12-rocky8.8.x86_64.rpm
    check_stage 8.10 v0.1.0-rc12 tidemark-0.1.0-rc12-rocky8.10.x86_64.rpm
    check_stage 8.8 v0.1.0 tidemark-0.1.0-rocky8.8.x86_64.rpm
    check_stage 8.10 v0.1.0 tidemark-0.1.0-rocky8.10.x86_64.rpm
    check_stage 8.8 v0.2.0 tidemark-0.2.0-rocky8.8.x86_64.rpm
    check_stage 8.10 v0.2.0 tidemark-0.2.0-rocky8.10.x86_64.rpm
    check_stage 8.8 v1.0.0 tidemark-1.0.0-rocky8.8.x86_64.rpm
    check_stage 8.10 v1.0.0 tidemark-1.0.0-rocky8.10.x86_64.rpm
    check_stage 8.8 v1.0.0+exp tidemark-1.0.0+exp-rocky8.8.x86_64.rpm

    mkdir -p "$tmp/src-two"
    printf 'a\n' > "$tmp/src-two/a.rpm"
    printf 'b\n' > "$tmp/src-two/b.rpm"
    expect_fail "$script" stage 8.8 v0.1.0 "$tmp/empty" "$tmp/rejected"
    expect_fail "$script" stage 8.8 v0.1.0 "$tmp/src-two" "$tmp/rejected"
    expect_fail "$script" stage 8.9 v0.1.0 "$tmp/src" "$tmp/rejected"
    expect_fail "$script" stage 8 v1.0.0 "$tmp/src" "$tmp/rejected"
    expect_fail "$script" stage '' v0.1.0 "$tmp/src" "$tmp/rejected"
    expect_fail "$script" stage 8.8 '' "$tmp/src" "$tmp/rejected"
    expect_fail "$script" stage 8.8 v "$tmp/src" "$tmp/rejected"
    expect_fail "$script" stage 8.8 vanilla "$tmp/src" "$tmp/rejected"
    expect_fail "$script" stage 8.8 version1 "$tmp/src" "$tmp/rejected"
    expect_fail "$script" stage 8.8 V1.0.0 "$tmp/src" "$tmp/rejected"
    expect_fail "$script" stage 8.8 'v0.1.0/evil' "$tmp/src" "$tmp/rejected"
    expect_fail "$script" stage 8.8 'v0.1.0;rm' "$tmp/src" "$tmp/rejected"
    expect_fail "$script" stage 8.8 'v1.0.0 foo' "$tmp/src" "$tmp/rejected"
    expect_fail "$script" stage 8.8 v0.1.0 "$tmp/src"
    expect_fail "$script"

    sumdir=$tmp/sums
    mkdir -p "$sumdir"
    n10=tidemark-0.1.0-rc12-rocky8.10.x86_64.rpm
    n88=tidemark-0.1.0-rc12-rocky8.8.x86_64.rpm
    # Write 8.8 first so a non-sorting implementation fails the order check.
    printf 'eight\n' > "$sumdir/$n88"
    printf 'ten\n' > "$sumdir/$n10"
    printf 'decoy\n' > "$sumdir/tidemark-0.1.0-1.el8.x86_64.rpm"
    printf 'note\n' > "$sumdir/$n88.sha256"
    "$script" sums "$sumdir" || self_fail 'sums'
    h10=$(sha256sum "$sumdir/$n10" | sed -n '1s/ .*//p')
    h88=$(sha256sum "$sumdir/$n88" | sed -n '1s/ .*//p')
    # '1' < '8', so rocky8.10 sorts before rocky8.8.
    printf '%s  %s\n' "$h10" "$n10" > "$tmp/expect-sums"
    printf '%s  %s\n' "$h88" "$n88" >> "$tmp/expect-sums"
    cmp -s "$tmp/expect-sums" "$sumdir/SHA256SUMS" || self_fail 'sums format'

    expect_fail "$script" sums "$tmp/empty"
    mkdir -p "$tmp/sums1"
    printf 'x\n' > "$tmp/sums1/$n88"
    expect_fail "$script" sums "$tmp/sums1"
    mkdir -p "$tmp/sums3"
    printf 'x\n' > "$tmp/sums3/$n88"
    printf 'y\n' > "$tmp/sums3/$n10"
    printf 'z\n' > "$tmp/sums3/tidemark-1.0.0-rocky8.9.x86_64.rpm"
    expect_fail "$script" sums "$tmp/sums3"
    expect_fail "$script" sums "$sumdir" extra

    echo 'selftest: ok'
}

[ "$#" -ge 1 ] || usage
cmd=$1
shift
case "$cmd" in
    find) cmd_find "$@" ;;
    stage) cmd_stage "$@" ;;
    sums) cmd_sums "$@" ;;
    selftest) cmd_selftest "$@" ;;
    *) usage ;;
esac
