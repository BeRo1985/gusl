#!/usr/bin/env bash
set -euo pipefail

testdir="$(cd "$(dirname "$0")" && pwd)"
root="$(cd "$testdir/../.." && pwd)"
work="$(mktemp -d)"
trap 'rm -rf -- "$work"' EXIT
cd "$work"
mkdir cli-units lib-units
fpc -Fu"$root/src" -Fu"$root/externals/pasdblstrutils/src" -Fi"$root/src" -FUcli-units -FE. "$root/tools/guslc/guslc.dpr"
fpc -Cg -k-T "-k$root/libgusl/libgusl-linux.ld" -Fu"$root/src" -Fu"$root/externals/pasdblstrutils/src" -Fi"$root/src" -FUlib-units -FE. "$root/libgusl/libgusl.dpr"
"${CC:-cc}" -std=c99 -Wall -Wextra -Werror -I"$root/libgusl" "$testdir/client.c" -L. -lgusl -o client
LD_LIBRARY_PATH="$work${LD_LIBRARY_PATH:+:$LD_LIBRARY_PATH}" ./client "$testdir/color.frag.gusl" "$testdir/imports/palette.gusl"

./guslc -V --target-env spirv1.4 -S frag --ssa -I"$testdir/imports" "$testdir/color.frag.gusl" -o cli.spv
./guslc -target metal -stage fragment -I "$testdir/imports" --stdin -o - < "$testdir/color.frag.gusl" > cli.metal
./guslc -I"$testdir/imports" --glsl-version 460 "$testdir/color.frag.gusl" -o cli.glsl
for target in spv metal glsl; do
    cmp "api.$target" "cli.$target"
done
spirv-val --target-env vulkan1.1spv1.4 cli.spv
spirv-dis cli.spv -o cli.spvasm
grep -q 'OpPhi' cli.spvasm
glslangValidator -S frag cli.glsl

./guslc -V --params-as-push-constants -I"$testdir/imports" "$testdir/color.frag.gusl" -o push.spv
spirv-val --target-env vulkan1.1 push.spv
spirv-dis push.spv -o push.spvasm
grep -q 'OpVariable .* PushConstant' push.spvasm
if grep -q 'DescriptorSet' push.spvasm; then exit 1; fi

# A stage mismatch or a source error must preserve an existing artifact.
if ./guslc -I"$testdir/imports" -S vert "$testdir/color.frag.gusl" -o cli.spv; then exit 1; fi
if ./guslc -V "$testdir/color.frag.gusl" -o cli.spv 2>diagnostics; then exit 1; fi
grep -q 'color.frag.gusl:' diagnostics
cmp api.spv cli.spv
echo 'guslc: CLI and C API outputs match'
