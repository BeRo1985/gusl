#!/usr/bin/env bash
set -euo pipefail

if [[ $# != 1 || -z $1 || $1 == -* ]]; then
    echo "Usage: $0 [user@]mac-host" >&2
    exit 2
fi

testdir="$(cd "$(dirname "$0")" && pwd)"
root="$(cd "$testdir/../.." && pwd)"
work="$(mktemp -d)"
trap 'rm -rf -- "$work"' EXIT

fpc -B -O3 -Fu"$root/src" -Fu"$root/externals/pasdblstrutils/src" -Fi"$root/src" -FU"$work" -FE"$work" "$testdir/raytracing.dpr"
"$work/raytracing" "$testdir" "$work"

remote_check="$(cat <<'EOF'
set -eu
work="$(mktemp -d)"
trap 'rm -rf -- "$work"' EXIT
cd "$work"
tar -xf -
for shader in triangle.comp.metal triangle.frag.metal; do
    echo "Compiling $shader on $(hostname)"
    xcrun -sdk macosx metal -std=metal3.1 -c "$shader" -o "$shader.air"
    xcrun -sdk macosx metallib "$shader.air" -o "$shader.metallib"
done
echo 'Metal ray queries: compute and fragment compiled and linked'
EOF
)"
tar -C "$work" -cf - triangle.comp.metal triangle.frag.metal | ssh -T -- "$1" "$remote_check"
