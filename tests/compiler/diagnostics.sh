#!/usr/bin/env bash
set -euo pipefail

# run.sh invokes this in its temporary build directory with a freshly built guslc.
target=(-target glsl --glsl-version 140)

fragment() {
    printf '%s\n' 'in(0) vec2 uv;' 'out(0) vec4 pixel;' 'fragment void main() {' "$@" '}' > cascade.gusl
}

expect_errors() {
    local status=0
    ./guslc "${target[@]}" cascade.gusl -o cascade.out 2>actual || status=$?
    if [[ $status != 1 || -e cascade.out ]]; then
        cat actual >&2
        echo "Expected a compile error without output, got exit status $status" >&2
        return 1
    fi
    printf '%s\n' "$@" | diff -u - actual
}

fragment '  float ring = abs(rign - 0.3);' '  pixel = vec4(ring);'
expect_errors 'cascade.gusl:4:20: unknown name "rign"'

fragment '  float ring = vec3(1.0);' '  pixel = vec4(ring);'
expect_errors 'cascade.gusl:4:16: The value of "ring": vec3 where float is wanted'

fragment '  float ring = nofunc(uv.x);' '  pixel = vec4(ring);'
expect_errors 'cascade.gusl:4:16: unknown function "nofunc"'

fragment '  pixel = vec4(rign);'
expect_errors 'cascade.gusl:4:16: unknown name "rign"'

# A name becomes visible after its initializer. The inner initializer can read the outer ring.
fragment '  float ring = ring;' '  { vec2 ring = vec2(ring); pixel = vec4(ring, ring); }' '  pixel = vec4(ring);'
expect_errors 'cascade.gusl:4:16: unknown name "ring"'

# Later declarators use the declared type and constness. An inner name expires with its block.
fragment '  const float ring = missing, next = ring;' '  float wrong = next.xy;' \
         '  { float inner = ring; }' '  pixel = vec4(inner);' '  ring = 1.0;'
expect_errors 'cascade.gusl:4:22: unknown name "missing"' \
              'cascade.gusl:5:21: A float has no component "y"' \
              'cascade.gusl:7:16: unknown name "inner"' \
              'cascade.gusl:8:3: "ring" is a constant, which is not written'

# No type can be inferred for either name. Its uses must not hide an independent declaration error.
fragment '  auto ring = missing, next = ring.xy;' '  pixel = vec4(next[0]);' \
         '  float ring = 0.0;' '  pixel = vec4(typo);'
expect_errors 'cascade.gusl:4:15: unknown name "missing"' \
              'cascade.gusl:6:9: "ring" is there already' \
              'cascade.gusl:7:16: unknown name "typo"'

# The array length is unknown, but its element is still a float.
fragment '  float data[] = missing;' '  int count = data.length();' '  auto copy = data;' \
         '  pixel = vec4(copy[0]);' '  pixel = vec4(data[0].y);'
expect_errors 'cascade.gusl:4:18: unknown name "missing"' \
              'cascade.gusl:8:23: A float has no component "y"'

cat > cascade.gusl <<'GUSL'
const float base = missing;
float gain = badGlobal;
uniform_value float exposure = base;
param float intensity = base;
param float speed = badDefault;
out(0) vec4 pixel;
fragment void main() {
  pixel = vec4(base, gain, intensity, speed) * exposure;
  pixel = vec4(badPixel);
}
GUSL
expect_errors 'cascade.gusl:1:20: unknown name "missing"' \
              'cascade.gusl:2:14: unknown name "badGlobal"' \
              'cascade.gusl:5:21: unknown name "badDefault"' \
              'cascade.gusl:9:16: unknown name "badPixel"'

cat > controls.gusl <<'GUSL'
float strength = missing;
const float scale = badScale;
param float speed = scale;
GUSL
cat > cascade.gusl <<'GUSL'
import controls;
out(0) vec4 pixel;
fragment void main() {
  pixel = vec4(strength, scale, speed, typo);
}
GUSL
module_path="$(pwd -P)/controls.gusl"
expect_errors "$module_path:1:18: unknown name \"missing\"" \
              "$module_path:2:21: unknown name \"badScale\"" \
              'cascade.gusl:4:40: unknown name "typo"'

target=(-V)
cat > cascade.gusl <<'GUSL'
spec uint count = badCount;
shared uint slots[count];
uint fetch(uint index = badIndex) {
  return slots[index] + badSlot;
}
kernel(count,1,1) void main() {
  slots[0] = fetch() + count;
  slots[1] = missing;
}
GUSL
expect_errors 'cascade.gusl:1:19: unknown name "badCount"' \
              'cascade.gusl:3:25: unknown name "badIndex"' \
              'cascade.gusl:4:25: unknown name "badSlot"' \
              'cascade.gusl:8:14: unknown name "missing"'

echo 'guslc: declaration diagnostics passed'
