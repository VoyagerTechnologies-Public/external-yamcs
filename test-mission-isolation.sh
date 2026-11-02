#!/bin/sh
# Building one mission must not leave its ground files in the next mission's image.
# copy-gsw-files stages mission level files (mdb/*.xtce, displays/*, procedures/*) from cfg/<mission>/gsw,
# and has to clear what the previous mission staged. This runs the real Makefile against two fake missions.
set -eu
here=$(cd "$(dirname "$0")" && pwd)
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT

mkdir -p "$work/yamcs/src/main/yamcs/mdb/cfs" "$work/cfg/a/gsw/displays" "$work/cfg/a/gsw/procedures" \
    "$work/cfg/b/gsw/procedures"
cp "$here/Makefile" "$work/yamcs/Makefile"
touch "$work/yamcs/src/main/yamcs/mdb/cfs/tracked.xtce"
touch "$work/cfg/a/gsw/ccsds.xtce" "$work/cfg/a/gsw/only_a.xtce" "$work/cfg/a/gsw/displays/a.par" \
    "$work/cfg/a/gsw/procedures/ProcA.ycs"
touch "$work/cfg/b/gsw/ccsds.xtce" "$work/cfg/b/gsw/procedures/ProcB.ycs"

stage() {
    make -s -C "$work/yamcs" copy-gsw-files MISSION="$1" SPACECRAFT=sc >/dev/null
}
files() {
    # Loose files directly in a staging directory, sorted on one line.
    (cd "$work/yamcs/src/main/yamcs/$1" && find . -maxdepth 1 -type f | sed 's|^\./||' | sort | tr '\n' ' ')
}
expect() {
    if [ "$2" != "$3" ]; then
        echo "FAIL: $1" >&2
        echo "  expected: [$3]" >&2
        echo "  actual:   [$2]" >&2
        exit 1
    fi
}

stage a
expect "mission a stages its own mdb files" "$(files mdb)" "ccsds.xtce only_a.xtce "
expect "mission a stages its display" "$(files displays)" "a.par "
expect "mission a stages its procedure" "$(files procedures)" "ProcA.ycs "

# A stale file from some earlier build, which no mission owns any more.
touch "$work/yamcs/src/main/yamcs/procedures/Stale.ycs"

stage b
expect "mission b does not inherit a's mdb files" "$(files mdb)" "ccsds.xtce "
expect "mission b does not inherit a's displays" "$(files displays)" ""
expect "mission b does not inherit a's or stale procedures" "$(files procedures)" "ProcB.ycs "
[ -f "$work/yamcs/src/main/yamcs/mdb/cfs/tracked.xtce" ] || { echo "FAIL: tracked mdb/cfs file was removed" >&2; exit 1; }

# A mission with no gsw directory at all still gets a clean slate.
stage nogsw
expect "a mission without gsw/ stages no mdb files" "$(files mdb)" ""
expect "a mission without gsw/ stages no procedures" "$(files procedures)" ""
[ -f "$work/yamcs/src/main/yamcs/mdb/cfs/tracked.xtce" ] || { echo "FAIL: tracked mdb/cfs file was removed" >&2; exit 1; }

echo "mission isolation OK"
