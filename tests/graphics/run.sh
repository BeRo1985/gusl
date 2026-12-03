#!/usr/bin/env bash
set -euo pipefail

if (( $# != 0 )) && [[ $# != 1 || $1 != --vulkan ]] && [[ $# != 2 || $1 != --metal-ssh || -z ${2:-} || ${2:-} == -* ]]; then
  echo "Usage: $0 [--vulkan | --metal-ssh [user@]mac-host]" >&2
  exit 2
fi

graphics_dir="$(cd "$(dirname "$0")" && pwd)"
root="$(cd "$graphics_dir/../.." && pwd)"
work="$(mktemp -d)"
trap 'rm -rf -- "$work"' EXIT

fpc -B -O3 -Fu"$root/src" -Fu"$root/externals/pasdblstrutils/src" -Fi"$root/src" -FU"$work" -FE"$work" "$graphics_dir/graphics.dpr"
"$work/graphics" "$graphics_dir" "$work"

environments=(vulkan1.0 vulkan1.1 vulkan1.1spv1.4 vulkan1.2 vulkan1.3)
for path in direct ssa; do
  spirv-val --target-env vulkan1.0 "$work/module-swap-$path.spv"
done
for index in "${!environments[@]}"; do
  stages=(vertex fragment samplefrag samplecomp control textures wide atomics64 tables storage-instances storage-runtime storage-lanes)
  if (( index >= 1 )); then
    stages+=(bda bdawide bdanodes bdamatrix bdanarrow bdanarrowwide bdashort bdashortwide bdaatomic64 bdavertex)
  fi
  if (( index >= 2 )); then
    stages+=(task mesh direct blockvert blockfrag lines points primitivefrag bdamesh bdahit)
  fi
  for stage in "${stages[@]}"; do
    spirv-val --target-env "${environments[$index]}" "$work/$stage$index.spv"
  done
done
spirv-dis "$work/wide0.spv" -o "$work/wide0.spvasm"
grep -q 'OpDecorate .* BufferBlock$' "$work/wide0.spvasm"
grep -q 'OpDecorate .* Block$' "$work/wide0.spvasm"
if grep -q 'SPV_KHR_storage_buffer_storage_class' "$work/wide0.spvasm"; then exit 1; fi
for width in 32 64; do
  for suffix in '' -maintenance8; do
    module="$work/signed$width$suffix"
    spirv-val --target-env vulkan1.0 "$module.spv"
    spirv-dis "$module.spv" -o "$module.spvasm"
    if [[ -n $suffix ]]; then
      grep -q 'OpSRem ' "$module.spvasm"
    elif grep -Eq 'OpS(Rem|Mod) ' "$module.spvasm"; then
      echo "Unexpected native signed remainder in $module.spv" >&2
      exit 1
    fi
  done
done
spirv-val --target-env vulkan1.1 "$work/std140.spv"
spirv-val --target-env vulkan1.1 "$work/params.frag.spv"
glslangValidator "$work/params.frag"
for shader in import-push.frag import-uniform.frag auto-fit.frag auto-fallback.frag; do
  spirv-val --target-env vulkan1.1 "$work/$shader.spv"
  glslangValidator "$work/$shader"
done
spirv-val --target-env vulkan1.1 "$work/import-work.comp.spv"
spirv-val --target-env vulkan1.1 "$work/import-mode.comp.spv"
spirv-val --target-env vulkan1.2 "$work/import-edit.comp.spv"
for shader in functions.frag dimensions.frag projected.frag multisample.frag ms-storage.comp image-atomics.comp gather.frag raster.frag bary-both.frag clip.vert interlock.frag scans.comp fp64.comp demote.frag decompose.comp cube-images.comp relational.comp stage-arrays.vert stage-arrays.frag stage-double.vert; do
  spirv-val --target-env vulkan1.2 "$work/$shader.spv"
  glslangValidator "$work/$shader"
done
glslangValidator -l "$work/stage-arrays.vert" "$work/stage-arrays.frag"
for shader in vulkan-outputs.mesh vulkan-payload.task vulkan-subgroups.comp vulkan-views.frag vulkan-atomics.comp vulkan-readback.comp vulkan-instructions.comp \
              spirv-stencil.frag spirv-matrix.comp spirv-query.comp spirv-attribute.rchit spirv-memory.comp; do
  spirv-val --target-env vulkan1.2 "$work/$shader.spv"
done
spirv-val --target-env vulkan1.3 "$work/spirv-modes.comp.spv"
spirv-val --target-env vulkan1.3 "$work/spirv-tensor.comp.spv"
spirv-val --target-env vulkan1.3 "$work/spirv-tile.frag.spv"
spirv-val --target-env vulkan1.2 "$work/memory.comp.spv"
glslangValidator "$work/memory.comp"
spirv-val --target-env vulkan1.2 "$work/dual-source.frag.spv"
glslangValidator "$work/dual-source.frag"
for shader in draw.vert draw.frag cull.vert coordinates.frag; do
  spirv-val --target-env vulkan1.2 "$work/$shader.spv"
  glslangValidator "$work/$shader"
done
glslangValidator "$work/sample-count.frag"
spirv-val --target-env vulkan1.2 "$work/subpass.frag.spv"
spirv-val --target-env vulkan1.2 "$work/view.vert.spv"
spirv-val --target-env vulkan1.2 "$work/feedback.vert.spv"
spirv-val --target-env vulkan1.1 "$work/nested.spv"
spirv-val --target-env vulkan1.1 "$work/block-layout.comp.spv"
glslangValidator "$work/block-layout.comp"
spirv-val --target-env vulkan1.1 "$work/nested-order.comp.spv"
glslangValidator "$work/nested-order.comp"
spirv-val --target-env vulkan1.1 "$work/layout-defaults.comp.spv"
glslangValidator "$work/layout-defaults.comp"
spirv-val --target-env vulkan1.1 "$work/coherent-matrix.spv"
spirv-val --target-env vulkan1.1 "$work/grid-std140.spv"
spirv-val --target-env vulkan1.1 "$work/storage-std140.spv"
spirv-val --target-env vulkan1.1 "$work/storage-std430.spv"
spirv-val --target-env vulkan1.1 --scalar-block-layout "$work/storage-scalar.spv"
for shader in "$work"/storage-*.comp; do
  glslangValidator "$shader"
done
spirv-val --target-env vulkan1.1 --uniform-buffer-standard-layout "$work/grid-std430.spv"
glslangValidator "$work/grid-std140.comp"
# glslang does not implement GL_NV_uniform_buffer_std430_layout. The desktop
# runtime suite exercises std430 uniform blocks when the driver exposes it.
for shader in "$work"/formats-*.comp; do
  spirv-val --target-env vulkan1.2 "$shader.spv"
  glslangValidator "$shader"
done
spirv-val --target-env vulkan1.1 --uniform-buffer-standard-layout "$work/std430.spv"
spirv-val --target-env vulkan1.1 --scalar-block-layout "$work/scalar.spv"
spirv-val --target-env vulkan1.3 --scalar-block-layout "$work/wide-scalar.spv"
glslangValidator "$work/std140.comp"
glslangValidator "$work/control.frag"
glslangValidator "$work/textures.frag"
glslangValidator "$work/wide.comp"
glslangValidator "$work/atomics64.comp"
glslangValidator "$work/tables.comp"
if [[ ${1:-} == --vulkan ]]; then
  "${CXX:-c++}" -std=c++17 -O2 "$graphics_dir/vulkan.cpp" -lvulkan -o "$work/vulkan"
  "$work/vulkan" "$work/bda3.spv" "$work/bdawide3.spv" "$work/storage-instances3.spv" "$work/storage-runtime3.spv" "$work/storage-lanes3.spv" "$work/vulkan-readback.comp.spv" "$work/vulkan-instructions.comp.spv" "$work/import-edit.comp.spv" "$work"
fi
metal_check='
  failed=0
  for shader in ./*.metal; do
    echo "Compiling $shader on $(hostname)"
    IFS= read -r first_line < "$shader"
    case "$first_line" in
      "#if __METAL_VERSION__ < 320") standard=metal3.2 ;;
      "#if __METAL_VERSION__ < 400") standard=metal4.0 ;;
      *) standard=metal3.1 ;;
    esac
    if ! xcrun -sdk macosx metal -std="$standard" -fpreserve-invariance -c "$shader" -o "$shader.air" ||
       ! xcrun -sdk macosx metallib "$shader.air" -o "$shader.metallib"; then
      failed=$((failed+1))
    fi
  done
  if [ "$failed" -ne 0 ]; then
    echo "Metal compilation or linking failed for $failed shader(s)" >&2
    exit 1
  fi
  xcrun -sdk macosx clang++ -std=c++17 -fobjc-arc -framework Metal -framework Foundation signed-arithmetic.mm -o signed-arithmetic &&
    ./signed-arithmetic'
if [[ "$(uname -s)" == Darwin ]]; then
  cp "$graphics_dir"/signed-arithmetic.{h,mm} "$graphics_dir/ir-swap.h" "$work/"
  (cd "$work" && sh -c "$metal_check")
fi
if [[ ${1:-} == --metal-ssh ]]; then
  (
    cd "$work"
    tar -cf - ./*.metal -C "$graphics_dir" signed-arithmetic.h signed-arithmetic.mm ir-swap.h
  ) | ssh -T -- "$2" 'set -eu
    work=$(mktemp -d)
    trap '\''rm -rf -- "$work"'\'' EXIT
    cd "$work"
    tar -xf -
  '"$metal_check"
fi
echo 'graphics: all checks passed'
