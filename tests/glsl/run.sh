#!/usr/bin/env bash
set -euo pipefail

case "$*" in ""|--opengl) ;; *) echo "Usage: $0 [--opengl]" >&2; exit 2 ;; esac
testdir="$(cd "$(dirname "$0")" && pwd)"
root="$(cd "$testdir/../.." && pwd)"
work="$(mktemp -d)"
trap 'rm -rf -- "$work"' EXIT

fpc -B -O3 -Fu"$root/src" -Fu"$root/externals/pasdblstrutils/src" -Fi"$root/src" -FU"$work" -FE"$work" "$testdir/glsl.dpr"
"$work/glsl" "$testdir" "$work"
cd "$work"
for version in 140 150 330 400 410 420 430 440 450 460; do
    for shader in triangle blocks textured control; do
        glslangValidator -l "$version-$shader.vert" "$version-$shader.frag"
    done
    # glslang reports duplicate built-in block members when linking compatibility varyings.
    # The OpenGL driver test links these stages together and reads the rendered color.
    glslangValidator "$version-compatibility.vert"
    glslangValidator "$version-compatibility.frag"
    glslangValidator "$version-legacy-sampling.frag"
    glslangValidator "$version-rectangle.frag"
    glslangValidator -l "$version-textured.vert" "$version-params.frag"
    glslangValidator -l "$version-textured.vert" "$version-push-params.frag"
    if (( version == 460 )); then
        glslangValidator "$version-group-vote.comp"
        glslangValidator "$version-group-vote.frag"
    fi
    if (( version >= 420 )); then
        glslangValidator "$version-counter.vert"
    fi
    if (( version >= 440 )); then
        glslangValidator "$version-feedback.vert"
    fi
    if (( version >= 430 )); then
        for shader in workgroup narrow subgroup ballot half-storage resources wide signed32 signed64 signed32-ssa swap-direct swap-ssa \
                      module-swap-direct module-swap-ssa decompose relational default-uniforms block-layout nested-order nested-arguments storage-instances; do
            glslangValidator -l "$version-$shader.comp"
        done
    fi
    if (( version >= 450 )); then
        # glslang exposes the ARB counter overloads from GLSL 450. The driver also tests 430 and 440.
        glslangValidator "$version-counters.comp"
        glslangValidator -l "$version-mesh.task" "$version-mesh.mesh" "$version-mesh.frag"
        glslangValidator -l "$version-primitive.mesh" "$version-primitive.frag"
        glslangValidator -l "$version-payload.task" "$version-payload.mesh"
        glslangValidator -l -DGUSL_TASK_INPUT=1 "$version-empty.task" "$version-primitive.mesh" "$version-primitive.frag"
    fi
done
if [[ "${1:-}" == --opengl ]]; then
    "${CXX:-c++}" -std=c++17 -O2 "$testdir/opengl.cpp" -lEGL -lGL -o ./opengl
    EGL_PLATFORM="${EGL_PLATFORM:-surfaceless}" ./opengl
fi
echo 'glsl: all checks passed'
