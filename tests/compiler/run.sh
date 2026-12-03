#!/usr/bin/env bash
set -euo pipefail

testdir="$(cd "$(dirname "$0")" && pwd)"
root="$(cd "$testdir/../.." && pwd)"
work="$(mktemp -d)"
trap 'rm -rf -- "$work"' EXIT
cd "$work"
mkdir cli-units lib-units
fpc -Fu"$root/src" -Fu"$root/externals/pasdblstrutils/src" -Fi"$root/src" -FUcli-units -FE. "$root/tools/guslc/guslc.dpr"
# The editor fixture has only the generated unit and the Pascal runtime on its search path.
mkdir editor
./guslc --dump-words=pascal > editor/GUSL.SyntaxHighlighting.pas
cmp "$root/src/GUSL.SyntaxHighlighting.pas" editor/GUSL.SyntaxHighlighting.pas
cp "$testdir/highlighting.dpr" editor/
(cd editor && fpc -FU. -FE. highlighting.dpr && ./highlighting)

bash "$testdir/diagnostics.sh"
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

./guslc --target-env vulkan1.0 -S vert "$root/tests/graphics/triangle.vert.gusl" -o vertex10.spv
./guslc --target-env spirv1.0 -S frag --ssa -I"$testdir/imports" "$testdir/color.frag.gusl" -o fragment10.spv
for module in vertex10 fragment10; do
    spirv-val --target-env vulkan1.0 "$module.spv"
    spirv-dis "$module.spv" -o "$module.spvasm"
    grep -Fxq '; Version: 1.0' "$module.spvasm"
done
grep -q 'OpPhi' fragment10.spvasm

# Optimized modules retain the signed-remainder path selected for the logical device.
./guslc --target-env vulkan1.0 -O --ssa "$root/tests/graphics/signed-arithmetic.comp.gusl" -o portable.spv
./guslc --target-env vulkan1.0 -O --ssa -capability Maintenance8 "$root/tests/graphics/signed-arithmetic.comp.gusl" -o native.spv
for module in portable native; do
    spirv-val --target-env vulkan1.0 "$module.spv"
    spirv-dis "$module.spv" -o "$module.spvasm"
done
if grep -q 'OpSRem ' portable.spvasm; then exit 1; fi
grep -q 'OpSRem ' native.spvasm

./guslc -V --params-as-push-constants -I"$testdir/imports" "$testdir/color.frag.gusl" -o push.spv
spirv-val --target-env vulkan1.1 push.spv
spirv-dis push.spv -o push.spvasm
grep -q 'OpVariable .* PushConstant' push.spvasm
if grep -q 'DescriptorSet' push.spvasm; then exit 1; fi

# The imported float occupies four bytes. Compare the selected modules byte for byte.
./guslc -V --auto-param-push 4 -I"$testdir/imports" "$testdir/color.frag.gusl" -o auto.spv
cmp push.spv auto.spv
./guslc -V -I"$testdir/imports" "$testdir/color.frag.gusl" -o uniform.spv
for budget in 3 0; do
    ./guslc -V --auto-param-push "$budget" -I"$testdir/imports" "$testdir/color.frag.gusl" -o auto.spv
    cmp uniform.spv auto.spv
done
for budget in -1 4294967296 invalid; do
    if ./guslc --auto-param-push "$budget" -I"$testdir/imports" "$testdir/color.frag.gusl" -o auto.spv; then exit 1; fi
done

# A stage mismatch or a source error must preserve an existing artifact.
if ./guslc -I"$testdir/imports" -S vert "$testdir/color.frag.gusl" -o cli.spv; then exit 1; fi
if ./guslc -V "$testdir/color.frag.gusl" -o cli.spv 2>diagnostics; then exit 1; fi
grep -q 'color.frag.gusl:' diagnostics
cmp api.spv cli.spv
echo 'guslc: CLI and C API outputs match'
