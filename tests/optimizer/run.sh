#!/usr/bin/env bash
set -euo pipefail

case "$*" in ""|--vulkan) ;; *) echo "Usage: $0 [--vulkan]" >&2; exit 2 ;; esac
testdir="$(cd "$(dirname "$0")" && pwd)"
root="$(cd "$testdir/../.." && pwd)"
work="$(mktemp -d)"
trap 'rm -rf -- "$work"' EXIT

fpc -B -O3 -Fu"$root/src" -Fu"$root/externals/pasdblstrutils/src" -Fi"$root/src" -FU"$work" -FE"$work" "$testdir/optimizer.dpr"
spirv-as --target-env vulkan1.1 --preserve-numeric-ids "$testdir/local-storage.spvasm" -o "$work/storage.spv"
spirv-val --target-env vulkan1.1 "$work/storage.spv"
"$work/optimizer" "$work"
spirv-val --target-env vulkan1.1 "$work/storage-ssa.spv"
for mode in {0..7}; do
    spirv-val --target-env vulkan1.1 "$work/$mode.spv"
    glslangValidator -l "$work/$mode.comp"
    if [[ "$(uname -s)" == Darwin ]]; then
        xcrun -sdk macosx metal -std=metal3.1 -c "$work/$mode.metal" -o "$work/$mode.air"
    fi
done
for target in comp metal; do
    cmp "$work/0.$target" "$work/2.$target"
    cmp "$work/1.$target" "$work/3.$target"
    for mode in {0..3}; do
        cmp "$work/$mode.$target" "$work/$((mode+4)).$target"
    done
done

if [[ "${1:-}" == --vulkan ]]; then
    "${CXX:-c++}" -std=c++17 -O2 "$testdir/dispatch.cpp" -lvulkan -o "$work/dispatch"
    "$work/dispatch" "$work"
fi
