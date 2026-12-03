#!/usr/bin/env bash
set -euo pipefail

case "$*" in ""|--dump) ;; *) echo "Usage: $0 [--dump]" >&2; exit 2 ;; esac
testdir="$(cd "$(dirname "$0")" && pwd)"
root="$(cd "$testdir/../.." && pwd)"
work="$(mktemp -d)"
trap 'rm -rf -- "$work"' EXIT
cd "$work"
flags=(-Fu"$root/src" -Fu"$root/externals/pasdblstrutils/src" -Fi"$root/src" -FU. -FE.)
fpc "${flags[@]}" "$testdir/irtest.dpr"
./irtest "$testdir/swap.comp.gusl" "$@"
fpc "${flags[@]}" "$root/tools/guslc/guslc.dpr"

# The common IR produces phis before either SPIR-V optimization pass runs.
for path in direct ssa; do
    ./guslc --codegen "$path" --target-env vulkan1.0 "$testdir/swap.comp.gusl" -o "$path.spv"
    spirv-val --target-env vulkan1.0 "$path.spv"
    spirv-dis "$path.spv" -o "$path.spvasm"
    ./guslc --codegen "$path" -target glsl --glsl-version 430 "$testdir/swap.comp.gusl" -o "$path.comp"
    glslangValidator "$path.comp"
    ./guslc --codegen "$path" -target metal "$testdir/swap.comp.gusl" -o "$path.metal"
done
grep -q 'OpPhi ' ssa.spvasm
if grep -q 'OpVariable .* Function' ssa.spvasm; then exit 1; fi
grep -q 'OpVariable .* Function' direct.spvasm

./guslc --target-env vulkan1.0 "$testdir/swap.comp.gusl" -o default.spv
cmp direct.spv default.spv
./guslc --codegen ssa -O --ssa --target-env vulkan1.0 "$testdir/swap.comp.gusl" -o optimized.spv
spirv-val --target-env vulkan1.0 optimized.spv
./guslc --codegen ssa --target-env vulkan1.0 "$testdir/signed.comp.gusl" -o signed.spv
spirv-val --target-env vulkan1.0 signed.spv
for optimization in -Od -O; do
    ./guslc --codegen ssa "$optimization" --target-env vulkan1.0 "$testdir/module-swap.comp.gusl" -o module.spv
    spirv-val --target-env vulkan1.0 module.spv
    spirv-dis module.spv -o module.spvasm
    grep -q 'OpPhi %v2uint ' module.spvasm
    grep -q 'OpLoopMerge ' module.spvasm
    grep -q 'OpSwitch ' module.spvasm
done
echo 'ir: direct and SSA code generation passed'
