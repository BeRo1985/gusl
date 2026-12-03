#!/usr/bin/env bash
set -euo pipefail

case "$*" in ""|--vulkan) ;; *) echo "Usage: $0 [--vulkan]" >&2; exit 2 ;; esac
testdir="$(cd "$(dirname "$0")" && pwd)"
root="$(cd "$testdir/../.." && pwd)"
work="$(mktemp -d)"
trap 'rm -rf -- "$work"' EXIT

fpc -B -O3 -Fu"$root/src" -Fu"$root/externals/pasdblstrutils/src" -Fi"$root/src" -FU"$work" -FE"$work" "$testdir/raytracing.dpr"
"$work/raytracing" "$testdir" "$work"

for module in "$work"/*.spv; do
    case "$module" in
        *.0.spv) env=vulkan1.0 ;;
        *.1.spv) env=vulkan1.1 ;;
        *.2.spv) env=vulkan1.1spv1.4 ;;
        *.3.spv) env=vulkan1.2 ;;
        *) env=vulkan1.3 ;;
    esac
    spirv-val --target-env "$env" "$module"
done

if [[ "$(uname -s)" == Darwin ]]; then
    for shader in "$work"/*.metal; do
        xcrun -sdk macosx metal -std=metal3.1 -c "$shader" -o "$shader.air"
    done
fi

if [[ "${1:-}" == --vulkan ]]; then
    "${CXX:-c++}" -std=c++17 -O2 "$testdir/triangle.cpp" -lvulkan -o "$work/triangle"
    "$work/triangle" "$work"
fi
echo 'raytracing: all checks passed'
