# GUSL language reference

A shader consists of declarations and one stage entry point. Identifiers are case-sensitive.
Each statement ends in a semicolon or a block. Comments use `//` or `/* ... */`.

```c
sampler2D albedo;
in(0) vec2 uv;
out(0) vec4 pixel;

fragment void main() {
  vec4 color = sample(albedo, uv);
  if (color.a < 0.5) {
    discard;
  }
  pixel = color;
}
```

## Types and layout

| Family | Source spellings |
| --- | --- |
| Boolean | `bool`, `bvec2`, `bvec3`, `bvec4` |
| 32-bit integers | `int`, `uint`, `ivec2..4`, `uvec2..4` |
| 64-bit integers | `int64`, `uint64`, `i64vec2..4`, `u64vec2..4`. Enable the `Int64` capability. |
| Floating point | `half`, `float`, `double` and their vector families `hvec2..4`, `vec2..4`, `dvec2..4`. Enable `Float64` for doubles on Vulkan or desktop GLSL. |
| Matrices | `mat2..4`, `dmat2..4`, `matCxR` and `dmatCxR`, with 2 to 4 columns and rows. |
| Narrow storage | `int8`, `uint8`, `int16`, `uint16` as buffer or shared-array elements. Loads widen to `int` or `uint`. |
| Structs | `struct Vertex { vec3 position; uint material; };`. Members may include earlier structs and fixed arrays. |
| Ray tracing | `ray`, `rayQuery`, `accelerationStructure` in a ray-enabled profile |

Integer literals accept decimal, hexadecimal (`0x2a`) and octal (`052`). A leading zero
selects octal for integers. A floating-point literal such as `08.0` is decimal.
`42u` is unsigned, `42l` is signed 64-bit
and `0xfffffffffffffffful` is unsigned 64-bit. A decimal point or exponent denotes a float.
The suffix `LF` denotes a double, as in `1.0000000000000002LF`. Decimal literals use a
period in every locale. Finite double literals round-trip through GLSL at binary64 precision.
For a `spec double`, reflection exposes the eight specialization bytes through `DefaultBits64`.
Use `true` and `false` for Booleans. A constructor converts a value, combines vector components
or constructs a struct in member order. A scalar argument fills a vector and sets the diagonal of a matrix.

**Matrices use columns.** A `mat2x3` has two columns of three floats. Given
`mat2x3 m = mat2x3(1,2,3,4,5,6);`, `m[1]` is `vec3(4,5,6)`, `m.length()` is 2,
and `m * vec2(2,1)` is `vec3(6,9,12)`. Host-visible matrices use column-major
storage by default. A `row_major` qualifier stores rows contiguously in the block.
In either storage order, `m[column][row]` addresses the same logical element.
For a reflected uniform or storage-buffer member, `RowMajor`, `MatrixStride`, `ArrayStride` and `Offset`
describe the byte layout, including matrices in nested structs and arrays.

## Variables, functions and modules

`auto x = expr;` infers the type. `const` makes a declaration read-only. Parameters have
value semantics for ordinary types. Defaults follow required parameters. A call may supply
trailing arguments by name, as in `noise(p, octaves: 3)`. Functions can be overloaded.
Direct and indirect recursion are compile errors.
An optional prototype may omit parameter names, for example `float intensity(const vec3);`.
A `const` input parameter is read-only. Both `()` and `(void)` declare an empty parameter list.

When collecting diagnostics, the compiler keeps a variable's declared type in scope after
an initializer error. If an `auto` initializer fails, later uses that need its inferred
type share the original diagnostic.

`in` is the default parameter mode. An `out` parameter receives its value in the callee.
`inout` starts with a copy of the caller's value. Both copy the final value back to a
writable argument on return. An indexed destination is evaluated once. Texture and sampler
parameters can be forwarded to another function, including when the caller indexes a descriptor array.
Fixed local arrays support constructors, for example `vec2 corners[2] = vec2[2](uv, vec2(1));`.
Dimensions run from outermost to innermost. For `uint grid[2][3]`, `grid.length()` is 2 and
`grid[0].length()` is 3. Struct members, function parameters and return types can carry the
same shape. For example, `uint[3] first(uint grid[2][3]) { return grid[0]; }` returns a row.
OpenGL arrays of arrays require GLSL 4.30. Block reflection reports the count and byte stride of
each dimension in `ArrayDimensions` and `ArrayStrides`, in indexing order.
Empty brackets in a constructor infer the count from its arguments. A declaration with an
initializer can infer dimensions too, as in `uint rows[][] = uint[][](uint[](1u,2u));`.
Dimensions and layout coordinates accept integer constant expressions, including named
integer constants in scope. Workgroup sizes and shared-array lengths also accept a specialization constant.

`values.length()` returns an `int`. For a vector it counts components, for a matrix it counts
columns, and for a fixed array it counts elements. A specialization-sized shared array
uses the active specialization value. For `buffer T values[]` it counts complete elements in
the bound range. On Metal the host supplies those counts through `MSLBufferLengthsIndex`.

A shared scalar or struct, such as `shared uint count;`, has one instance per workgroup.
Compute shaders read `globalID`, `localID` and `groupID` as `uvec3`. With subgroup
support enabled, `subgroupID` is the index of the subgroup within the workgroup.
Both shared values and shared arrays can be accessed by multiple invocations. Use `barrier()`
to synchronize them and `atomicAdd(count,1u)` for an atomic increment.

Storage buffers and storage images accept `coherent`, `volatile` and `restrict` alongside
`readonly` or `writeonly`, for example `buffer coherent restrict readonly uint data[];`.
`coherent` makes synchronized writes visible across invocations. `volatile` requires each
access to take place. With `restrict`, the shader promises that accesses to the modified
storage use a single resource. On Metal device coherence requires MSL 3.2 and volatile accesses
require buffer storage.

```c
A mixBits<A,B>(A bits, B offset) {
  return bits ^ (A(offset) << 3);
}
```

Each type parameter is inferred from its arguments. Typed scalar and vector operands of
one base type can share a parameter through scalar splatting. Each distinct type tuple gets
its own checked function body. An unsuffixed integer literal follows the inferred type.
When only unsuffixed integer literals determine a parameter, it defaults to `float` for
compatibility with float templates. Use `int(1)` or `1u` to select an integer specialization.

`import noise;` asks the host for the source of the module named `noise`. A library module can
import others and contribute types, constants, functions and global declarations. For example,
`import visualizer;` can supply textures, buffers, push and specialization constants, editable
parameters and the fragment inputs and outputs used by a layer. The main source supplies the
stage entry point. Its stage and target determine which declarations are valid.

GUSL processes dependencies before their importers, following sibling imports in source order.
A module reached through several imports contributes its declarations once. Names, explicit
bindings and interface locations follow the same collision rules across the linked shader.

## Expressions and control flow

The condition of a `while` or `for` loop can declare a Boolean, as in
`while (bool ready = next())`. Its initializer runs on each test, including the
test after a `continue`. The name is in scope in the body and in the step of a `for` loop.

Precedence from highest to lowest follows this order.

1. Calls, member access, subscripts and postfix `++` or `--`.
2. Prefix `++`, `--`, `+`, `-`, `!` and `~`.
3. `* / %`, then `+ -`, then `<< >>`.
4. `< <= > >=`, then `== !=`.
5. Bitwise `&`, then `^`, then `|`.
6. Short-circuit `&&`, then Boolean exclusive-or `^^`, then short-circuit `||`.
7. Conditional `?:`, then assignment and compound assignment.
8. The comma operator evaluates the left operand, then yields the value of the right operand.

An integer literal can initialize a float, a half or a representable unsigned integer.
A scalar can fill a vector of its base type. Typed `int` and `uint` values convert implicitly to
`float`. On targets supporting `double`, all three also convert to `double`. These rules apply
to equal-width vectors, assignments, arithmetic, input parameters and return values.
An exact overload wins. Given `f(float)` and `f(double)`, an `int` or `uint` selects `f(float)`.
Widening a `float` to `double` preserves its binary32 value, including for literals.
Converting a floating-point value to an integer requires an explicit constructor. Vector `==`
tests whether all components are equal. Vector `!=` tests whether any component differs.
Use `equal` or `notEqual` for component masks. Ordered vector comparisons also return masks,
which `any` and `all` can reduce to a scalar condition. A Boolean vector condition
in `?:` selects components and requires two arms free of side effects. A scalar Boolean
evaluates exactly one arm. That arm may call a function, assign a value or perform an atomic operation.
Two fixed arrays of the same shape, two matrices of the same type or two instances
of the same struct support `==` and `!=`. Their result is a scalar Boolean.

An ordinary variable declared at module scope has one mutable copy per shader invocation.
Use `shared` for storage shared by the invocations of a workgroup.

An initializer may use nested braces. For example, `uint grid[][] = {{1u,2u},{3u,4u}};`
infers a 2-by-2 array. Each list corresponds to one complete array, struct, vector or matrix
level. Each nested list in a matrix initializer supplies one column.

The desktop GLSL backend exposes OpenGL's implementation limits under their native
`gl_Max…` and `gl_MinProgramTexelOffset` names. Fragment shaders can read
`gl_DepthRange.near`, `.far` and `.diff`. The legacy OpenGL `noise1` through `noise4`
built-ins return zero from GLSL 4.40 onward.

Integer division and remainder by zero yield zero. Signed division truncates toward zero.
Dividing the minimum signed integer by `-1` returns that minimum at the operand width.
A nonzero signed remainder has the sign of the dividend, so `-7 % 3` is `-1` and
`-8 % -3` is `-2`. These rules apply per vector component. Floating-point `%` uses
`x - y * floor(x / y)`. Vector swizzles use one of
`xyzw`, `rgba` or `stpq`. A writable swizzle must select distinct components.

`if/else`, `for`, `while` and `do { ... } while (condition);` take scalar Boolean
conditions. A `do` loop executes its body before the first test. `switch` accepts a
32-bit `int` or `uint`, integral constant expressions in `case` labels and one optional `default`.
Each arm has a local scope. Reaching the end of an arm falls through. `break` exits the
nearest switch or loop. `continue` targets the nearest loop, including inside a switch.
`return` ends a function. `discard;` terminates a fragment invocation.

## Stages and storage

### Host-editable parameters

A global `param` declares a read-only shader input that the host can edit at runtime.
Use `color` after `param` to mark a floating-point `vec3` as RGB or a `vec4` as RGBA.

```gusl
param float speed = 1 in 0..4;
param vec3 direction = vec3(0, 0, 1);
param color vec3 tint = vec3(0.25, 0.5, 1);
param color vec4 overlay = vec4(1, 1, 1, 0.5);
```

The host can offer a color picker for both `tint` and `overlay`. It chooses the color
space and UI. Ordinary vectors such as `direction` keep their numeric meaning.
Scalar and vector parameters accept 32-bit `float`, `int`, `uint` and `bool` components.
The language places no fixed count on parameters or colors. The available storage depends
on the target and the selected parameter storage mode.

The optional initializer accepts literals, signed values, constructors and named constants
formed from them. The optional `in min..max` describes a suggested range for each component.
The default range is 0 through 1. Omitting the initializer starts the first component at the
minimum and the remaining components at zero. The host can inspect `HasRange` and `HasDefault`
to distinguish explicit metadata. The range does not clamp values supplied by the host.

By default all parameters, including imported ones, share one `std140` uniform buffer.
It receives the next free binding in set zero after the shader's declared resources. After compilation,
walk `Compiler.Reflection.Params` in declaration order. `BindingIndex` selects the block in
`Reflection.Bindings`, and `Offset` locates the parameter in bytes. Initialize the buffer
from `Defaults` and upload edits using the same offsets. Boolean components occupy a
32-bit unsigned integer each, with zero for false and one for true. C hosts can retrieve
the same metadata using `gusl_param_count` and `gusl_get_param`.

Set `Compiler.ParamsAsPushConstants:=true`, pass `--params-as-push-constants` to `guslc`,
or set the C flag `GUSL_PARAMS_AS_PUSH_CONSTANTS` to append parameters after the shader's
explicit `push` fields. In this mode `BindingIndex` is −1 and `PushConstantIndex` selects
the field in `Reflection.PushConstants`. In uniform-buffer mode `PushConstantIndex` is −1.
On Vulkan, use the reflected byte offsets and check the whole `PushConstantSize` against
the device's `maxPushConstantsSize`. Metal uses `MSLPushBufferIndex`. OpenGL exposes
individual uniforms named by each push field's `GLSLName`. In the C API a `binding` of −1
identifies push storage, and `glsl_block_name` then names the individual OpenGL uniform.

For automatic selection, give the compiler a byte budget before compiling the stage.
For example, set `Compiler.AutoParamPushLimit:=128`, pass `--auto-param-push 128` to
`guslc`, or call `gusl_set_auto_param_push_limit(compiler, 128)` from C. On Vulkan the
host can supply its pipeline's available push range, up to the device limit.

GUSL measures the complete push layout, including explicit fields, imported parameters
and alignment padding. An exact fit uses push storage. If the total exceeds the budget,
all editable parameters share the usual uniform buffer. Explicit `push` fields keep their
offsets in either case. If those fields alone exceed the budget, the host still needs a
push range large enough for them. For example, with `push float time;` and `param vec4 tint;`,
`tint` starts at byte 16 in push storage. A budget of 32 bytes fits both fields, while
31 puts `tint` in the uniform buffer and leaves `time` at push offset zero.

The default budget of zero disables automatic selection. Forced push storage takes
precedence over the budget. The host can inspect `BindingIndex` or `PushConstantIndex`
after each compilation to see which storage was selected.

### Stage interfaces

| Entry | Interface |
| --- | --- |
| `kernel(x[,y,z]) void main()` | Compute workgroup. Sizes may use integer specialization constants. |
| `vertex vec4 main()` | Returns the clip-space position. Vertex inputs and varyings use locations. |
| `fragment void main()` | Reads varyings and writes color attachments. `fragCoord` and `frontFacing` are available. |
| `task(...)`, `mesh(...)` | Task payload and programmable geometry. Mesh declares topology and output limits. |
| `rayGen`, `intersection`, `anyHit`, `closestHit`, `miss`, `callable` | Vulkan ray pipeline entries with payloads, hit attributes and callable data. |

`in(0) vec2 uv;` and `out(0) vec4 pixel;` declare located interfaces. Struct interfaces
can group multiple locations. Integer varyings use `flat`. A storage buffer is declared as
`buffer(set,binding) readonly Vertex vertices[];`. A uniform buffer is declared as
`uniform(set,binding) std430 Params params;`. Uniform layouts include `std140`, `std430`
and `scalar` according to the target profile. Storage buffers default to `std430`. Write
`buffer readonly std140 Vertex vertices[];` to use the same padding as a `std140` uniform
block. For a driver-defined OpenGL layout, either buffer kind accepts `shared` or `packed`.
In those two layouts reflection reports byte sizes, member offsets and strides as `-1`.
Query active members of the linked OpenGL program for their physical layout.
Omitting the coordinates assigns a free binding
in set zero. `push`, `spec` and `shared` declare push constants, specialization constants
and workgroup-shared arrays. Host binding, stage-specific built-ins and examples are in the
[compiler and reflection guide](README.md#resources-and-host-layout).

An inline block can have a block name, an instance name, or both. Its members can
specify byte offsets, minimum alignment and matrix storage order.

| Declaration | Member access | Reflected binding name |
|---|---|---|
| `uniform std140 SceneBlock { mat3 basis; } Scene;` | `Scene.basis` | `Scene` |
| `uniform std140 { mat3 basis; } Scene;` | `Scene.basis` | `Scene` |
| `uniform std140 SceneBlock { mat3 basis; };` | `basis` | `SceneBlock` |

With the third form, member names share the global variable scope. An inner local
can shadow them. A descriptor array requires an instance name.

```gusl
uniform(0,0) std140 Scene {
  layout(offset=16,align=32,column_major) mat2x3 bases[2];
  layout(row_major) mat2x3 rows;
} scene;
```

Here `bases` starts at byte 32. Each matrix has two columns with a stride of 16 bytes.
`rows` starts at byte 96 and contains three rows with the same stride. Alignment rounds up
the start of the member and leaves the array stride unchanged. An explicit offset must
respect the base alignment. Members must occupy disjoint ranges. Desktop OpenGL also
requires increasing offsets and GLSL 4.40 or `GL_ARB_enhanced_layouts` for `offset` and
`align`. The same syntax applies to an inline `buffer` block.

On a struct or an array of structs, `row_major` and `column_major` apply to every
matrix inside the member. Two members of the same struct type may use different orders.
Assigning one to the other preserves the matrix values. Reflection gives the offsets and
strides for each use.

`layout(std140, column_major) uniform;` sets the packing and matrix order for subsequent
uniform blocks in the module. `layout(row_major) buffer;` changes the matrix order for
subsequent storage buffers and preserves their packing. Either property can be overridden on
one declaration, for example `layout(std430) buffer Data { mat3 basis; } data;`.
A member's explicit matrix order takes precedence over its block's order.

The last member of a storage block can have an unsized outer dimension, for example
`buffer std430 Data { uint count; uint pairs[][2]; } data;`. The bound byte range
determines `data.pairs.length()`. Each `data.pairs[i]` contains two unsigned integers.

With `DescriptorIndexing`, brackets after the instance name select separate buffer ranges.
For example, `buffer Item { uint tag; uint values[]; } items[2][3];` declares six buffers.
`items.length()` is 2 and `items[row].length()` is 3.
`items[row][col].values.length()` uses the size of that particular bound buffer.
Vulkan and Metal also accept an unsized outer descriptor dimension such as `items[][3]`.
Its outer count comes from the host and cannot be queried in the shader.
Desktop GLSL requires fixed descriptor dimensions and dynamically uniform descriptor indices.

Use `smooth`, `flat` or `noperspective` to select interpolation for a varying or an
interface struct member. `centroid` and `sample` select its evaluation point. A fragment
shader can evaluate a floating-point varying at a different point with
`interpolateAtCentroid(v)`, `interpolateAtSample(v,index)` or `interpolateAtOffset(v,offset)`.
The offset is relative to the pixel center.
On desktop GLSL the interpolant can also select an array element with a computed index,
including a field of an array of structs. A flat input yields its value for the primitive.

| Raster operation | GUSL |
| --- | --- |
| Depth and point size | Write `fragDepth` in a fragment shader or `pointSize` in a vertex shader. |
| Per-sample shading | Read `sampleID` or `samplePosition`. Read `sampleMaskIn[word]` and write `sampleMask[word]`. `fragment sample_mask_words(N)` sets the mask size (default one 32-bit word). |
| Clip planes | `vertex clip_distances(N)` declares `clipDistance[0..N-1]`. A matching fragment declaration permits reads on Vulkan and desktop GLSL. |
| Early depth and stencil | Place `early_fragment_tests` after `fragment` in the entry declaration. |
| Fragment coordinates | `origin_upper_left` selects a top-left origin on OpenGL. Vulkan and Metal already use that origin. `pixel_center_integer` moves the reported centers by −0.5 in both window axes. |
| Conservative depth | `depth_greater`, `depth_less` and `depth_unchanged` promise how writes to `fragDepth` compare with rasterized depth. `depth_any` permits unrestricted writes. |
| Multiview | Read `viewIndex` with the Vulkan `Multiview` capability. |
| Triangle barycentrics | `baryCoord` is perspective-correct. `baryCoordNoPersp` is linear in screen space. Enable `FragmentBarycentric`. Metal permits one of these inputs per fragment shader. |
| Helpers | `helperInvocation` identifies an initial helper. `demote;` changes the current invocation into a helper on Vulkan and desktop GLSL. Use `isHelperInvocation()` to query its current state. |
| Fragment interlock | `fragment pixel_interlock_ordered void main()` protects the entry body for overlapping invocations. Use `sample_interlock_ordered` for per-sample exclusion. Both also accept the suffix `_unordered`. The Metal backend supports the sample variants through raster order groups. |

## Buffer device addresses

`buffer_reference(align=16) readonly Vertex VertexRef;` declares a type at module scope.
The element type comes first, followed by the new type name. A reference holds one eight-byte
device address and can appear in a struct, push constant, local variable, parameter or return type.
Modules can export reference declarations. A struct may contain a reference to another instance
of itself. Each declared reference type has its own identity.

```c
struct Vertex { vec3 position; uint material; };
buffer_reference(align=16) readonly Vertex VertexRef;
buffer_reference(align=4) uint CounterRef;
push uint64 vertexAddress;
push uint64 counterAddress;

kernel(1) void main() {
  Vertex vertex = VertexRef(vertexAddress)[globalID.x];
  CounterRef counters = CounterRef(counterAddress);
  atomicAdd(counters[vertex.material], 1u);
}
```

`ref[i]` addresses element `i` using its `std430` array stride. A writable reference supports
assignment to whole elements and their fields. `readonly` applies to the elements reached through
that reference. The base address must satisfy the declared power-of-two alignment, at least the
size of the largest scalar in the element. Increasing this alignment leaves the element stride unchanged.

`load<Vertex>(address)` reads one element directly at a byte address. `store<uint>(address, value)`
writes one. The same layout rules apply, with the largest scalar size as the required address alignment.
The host supplies live buffers covering every access. GUSL emits no bounds checks for physical addresses.

The Vulkan SPIR-V backend requires `BufferDeviceAddress`. Addresses may be `uvec2(low32, high32)`,
or `uint64` with the additional `Int64` capability. Use `uvec2(ref)` or `uint64(ref)` to extract
the bits. Elements containing 8-bit or 16-bit components require `StorageBuffer8Bit` or
`StorageBuffer16Bit`, respectively. On profiles without `Int64`, dereferencing such elements
also requires the matching arithmetic capability (`Int8`, `Int16` or `Float16`) for the SPIR-V
pointer conversion. For storage setup and host reflection see the [Vulkan integration guide](README.md#vulkan-buffer-device-address).

## OpenGL uniforms and subroutines

`uniform uint scale = 3u;` declares an OpenGL default-block uniform of a built-in value type.
`uniform Params params;` with a named struct type declares a portable uniform buffer.
`uniform_value Params params;` explicitly selects an OpenGL default-block struct uniform. Use
`layout(location=4) uniform Material settings[2];` for an explicit location.
The host looks up the emitted `GLSLName` in `Reflection.UniformValues` and sets values with
`glUniform*` or `glProgramUniform*`. Each scalar, vector or matrix uses one uniform location.
Arrays and structs assign consecutive locations to their elements and members.

GLSL 4.00 and later can select a function from the host at draw or dispatch time.

```c
subroutine uint MapValue(uint);
subroutine(MapValue) uint twice(uint x) { return x * 2u; }
subroutine uniform MapValue transform;
```

Calling `transform(x)` invokes the selected implementation. Query the emitted names from
`Reflection.Subroutines` with `glGetSubroutineUniformLocation` and `glGetSubroutineIndex`,
then bind the stage's subroutine indices with `glUniformSubroutinesuiv`. A uniform may be
a fixed array, indexed with a dynamically uniform integer. GLSL 4.30 adds explicit
`layout(location=N)` on uniforms and `layout(index=N)` on implementations.

## Transform feedback and atomic counters

Vertex shaders can capture user outputs on desktop GLSL 4.40 and on Vulkan with
`VK_EXT_transform_feedback` and the GUSL `TransformFeedback` capability enabled.

```c
layout(xfb_buffer=1,xfb_stride=24) out;
layout(location=0,xfb_offset=4) out vec3 captured;
```

Offsets and strides are in bytes. Struct fields occupy consecutive components. Without an explicit
stride the last captured field determines the record size. `Reflection.FeedbackBuffers` lists the
binding points and strides, and `Reflection.Outputs` gives each captured field's byte offset.
Bind the corresponding ranges with `glBindBufferRange(GL_TRANSFORM_FEEDBACK_BUFFER,...)` or
`vkCmdBindTransformFeedbackBuffersEXT` before beginning capture.

Located interfaces may contain matrices and fixed arrays. A matrix occupies one vector location
per matrix column. A three- or four-component double vector uses two locations between stages.
OpenGL vertex attributes use one location per vector. Integer and double varyings use `flat`.
`layout(location=2,component=2) out vec2 uv;` packs a varying into the last two components
of a location. Fragment `layout(location=0,index=1) out vec4 blend;` supplies the second
source for dual-source blending. The host enables the corresponding pipeline blend state.

`lowp`, `mediump`, `highp` and `precision highp float;` accept GLSL precision annotations.
The compiler retains the full declared type. `precise` requests conservative floating-point
evaluation for the shader. `invariant gl_Position;` requests reproducible vertex position
across passes. For Metal set `MTLCompileOptions.preserveInvariance` or pass
`-fpreserve-invariance` when `Reflection.InvariantPosition` is set.

`baseVertex`, `baseInstance` and `drawID` expose shader draw parameters in the vertex stage.
Vulkan requires `DrawParameters`. Metal exposes the two base values. Vertex shaders can write
`layer` and `viewportIndex`, and fragment shaders can read them. On Vulkan enable
`ShaderOutputLayer` and `ShaderOutputViewportIndex` as applicable. Fragment `pointCoord`
contains the coordinate in a rasterized point. Fragment `primitiveID` on Vulkan uses the
`Geometry` capability. OpenGL fragment shaders can read `numSamples`. Use
`vertex cull_distances(2)` or `fragment cull_distances(2)` with `cullDistance[i]` on Vulkan
and OpenGL. The `CullDistance` capability enables access. In compute, task and mesh shaders
`workgroupSize` is a `uvec3` that incorporates the active specialization values.

On desktop GLSL 4.20 and later, `layout(binding=0,offset=4) uniform atomic_uint count, bins[2];`
places the scalar at byte 4 and the two array elements at bytes 8 and 12 of atomic counter buffer 0.
Each binding maintains its own next offset. Bind the buffer at `GL_ATOMIC_COUNTER_BUFFER`.
`Reflection.AtomicCounters` lists the binding, first byte and element count of each declaration.
`atomicCounter` reads a counter. Increment returns the old value and decrement returns the new
value. The Add, Subtract, Min, Max, And, Or, Xor, Exchange and CompSwap operations return the old
value and use `GL_ARB_shader_atomic_counter_ops` before GLSL 4.60. `memoryBarrierAtomicCounter()`
orders counter accesses.

## Textures and images

| View | Sample coordinates | Gradient | Size result |
| --- | --- | --- | --- |
| `1D`, `1DArray` | `float`, `vec2(u,layer)` | `float` | `int`, `ivec2(width,layers)` |
| `2D` | `vec2` | `vec2` | `ivec2` |
| `3D` | `vec3` | `vec3` | `ivec3` |
| `Cube` | direction as `vec3` | `vec3` | `ivec2` |
| `2DArray` | `vec3(uv,layer)` | `vec2` | `ivec3(width,height,layers)` |
| `CubeArray` | `vec4(direction,layer)` | `vec3` | `ivec3(width,height,cubes)` |
| `2DMS`, `2DMSArray` | integer texel coordinates and a separate sample index | — | `ivec2`, `ivec3` |
| `Buffer` | integer texel index | — | `int` |
| `2DRect` (desktop GLSL) | unnormalized `vec2` in texels | `vec2` | `ivec2` |

Prefix the view with `sampler` for a combined resource or `texture` for a separate texture.
The prefixes `i` and `u` select signed and unsigned texels, as in `isampler3D` and
`utexture2DArray`. Append `Shadow` to a float 2D, cube or array view for a depth comparison.
Color sampling yields a four-component vector. Depth sampling yields one float and takes an
extra reference value immediately after the coordinates.

| Operation with a combined resource | Meaning |
| --- | --- |
| `sample(tex,p)` | Implicit LOD in a fragment shader |
| `sampleBias(tex,p,bias)` | Implicit LOD with a relative bias in a fragment shader |
| `sampleLod(tex,p,lod)` | Explicit floating-point mip level |
| `sampleGrad(tex,p,dx,dy)` | Explicit coordinate gradients, excluding the array layer |
| `sample(shadow,p,reference)` | Depth comparison. Level, bias or gradients follow the reference when used. |
| `texelFetch(tex,ip,lod)` | Unfiltered integer coordinates and integer mip level for 2D, 2D-array and 3D color views |
| `textureSize(tex,lod)` | Dimensions at the specified integer mip level |
| `texelFetch(ms,ip,sampleID)`, `texelFetch(buf,i)` | Fetch one sample or buffer texel. Use `textureSize(tex)` for these views. |
| `textureSamples(ms)`, `textureQueryLevels(tex)`, `textureQueryLod(tex,p)` | Sample count, mip count or fragment LOD query |
| `textureGather`, `textureGatherOffset`, `textureGatherOffsets` | Gather one component from four neighbors. An offset or a fixed array of four offsets selects the texels. |
| `textureOffset`, `textureLodOffset`, `textureGradOffset`, `texelFetchOffset` | Sampling or fetching with a constant integer texel offset |
| `textureProj`, `textureProjOffset`, `textureProjLod`, `textureProjLodOffset`, `textureProjGrad`, `textureProjGradOffset` | Divide the coordinates by their last component before sampling. Available for 1D, 2D and 3D views, and for desktop rectangle textures where the operation is defined. |

For a separate texture, insert the sampler after the texture, for example
`textureProj(color,filter,vec3(u,v,q))` or `sampleGrad(detail,linearFilter,uv,dx,dy)`.
With a depth sampler, `textureProj(depth,vec4(u,v,reference,q))` compares against
`reference / q`. The two gradient arguments to `textureProjGrad` are in projected
coordinate space. A fragment bias follows the offset in `textureProjOffset`.
Both `texelFetch` and `textureSize`
take the texture alone. GLSL requires version 4.00 for cube arrays. The desktop backend
diagnoses comparison operations for which GLSL has no corresponding overload.

Storage image declarations include 1D, 2D and 3D images, 1D and 2D arrays, cubes, cube arrays,
rectangle and buffer views, and multisampled 2D images and arrays. `imageSize(img)` returns
dimensions, `imageLoad(img,ip)` reads a texel and `imageStore(img,ip,value)` writes one.
The declaration supplies the access qualifier and format, for example
`image3D readonly r32i voxels;`. A descriptor array such as `sampler2D tiles[];` selects a
resource by index. A view such as `sampler2DArray tiles;` selects a layer of one texture.

Native Metal 1D textures have one mip level. On Vulkan and desktop GLSL they may
have a mip chain. Metal supports 1D color textures and 1D storage images.
Rectangle samplers use `textureSize(tex)` and `texelFetch(tex,ip)`.

`imageCube` and `imageCubeArray` take `ivec3(x,y,faceLayer)` for loads, stores and atomics.
For cube arrays, `faceLayer = 6 * cube + face`. The third component of `imageSize` counts cubes.
Atomic operations on Metal cube storage textures require MSL 4.0. All GLSL 4.60 image layout
formats are accepted, including normalized, signed, unsigned, floating-point and packed formats.
The host must bind a view compatible with the specified format. Prefixing an image type with
`i` or `u` explicitly selects signed or unsigned integer texels.

`imageBuffer` takes a scalar texel index. Read-write `r32i` and `r32ui` images support
`imageAtomicAdd`, `imageAtomicMin`, `imageAtomicMax`, `imageAtomicAnd`, `imageAtomicOr`,
`imageAtomicXor`, `imageAtomicExchange` and `imageAtomicCompSwap`. Each returns the old texel.
On OpenGL, `imageAtomicExchange` also accepts a read-write `r32f` image and returns the previous float.

For `image2DMS` and `image2DMSArray`, insert the sample index after the texel coordinates
for loads, stores and atomics. `imageSamples(img)` returns the number of samples. Vulkan
requires `StorageImageMultisample` (`shaderStorageImageMultisample`). Metal supports
read-only multisample textures.

Vulkan fragment shaders can declare an input attachment. For example,
`subpassInputMS(1,2,3) color;` selects descriptor set 1, binding 2 and input attachment
index 3. Read it with `subpassLoad(color,sampleID)`. A single-sample `subpassInput` takes
only the resource. Prefix the type with `i` or `u` for integer attachments.

## Built-in functions

### Vulkan SPIR-V declarations

A function declaration can give a SPIR-V instruction a local name and a concrete
signature. The declaration can appear on one line or in an imported module.

```glsl
spirv_instruction(OpGroupNonUniformPartitionEXT) uvec4 partition(uint key);
spirv_instruction(opcode=5296, capability=5297, extension="SPV_NV_shader_subgroup_partitioned")
uvec4 partition(vec2 key);
spirv_instruction(OpReadClockKHR) uvec2 ticks(uint scope);
```

An invocation of `partition(key)` emits the instruction directly. Both spellings use the
same signature checker and participate in ordinary function overload resolution. The numeric
form accepts registered opcodes and checks explicit capability and extension attributes.
The compiler emits the required SPIR-V declarations when it writes a call. Enable
`SubgroupPartitioned` for partitioning. The ballot contains the active subgroup lanes whose
keys match the calling lane's key. GUSL also exposes this operation as `subgroupPartition(key)`.
[SPIR-V subgroup partitioning](https://github.khronos.org/SPIRV-Registry/extensions/EXT/SPV_EXT_shader_subgroup_partitioned.html)

`subgroupClock()` and `deviceClock()` return a `uvec2` with the low word first.
`subgroupClock64()` and `deviceClock64()` return a `uint64` and also require `Int64`.
Enable `ShaderSubgroupClock` or `ShaderDeviceClock` for the scope used. With `OpReadClockKHR`
the scope is a constant unsigned integer, 3 for Subgroup or 1 for Device.
[SPIR-V shader clock](https://github.khronos.org/SPIRV-Registry/extensions/KHR/SPV_KHR_shader_clock.html)

The compiler also reads instruction signatures from its built-in Vulkan SPIR-V registry.
For these declarations the author supplies the GUSL parameter and result types required
by the instruction. A value parameter supplies a result ID. Use `spirv_by_reference` to
pass the address of the original object and `spirv_literal` for a constant operand
encoded directly in the instruction. For example, the index in `OpCompositeExtract`
is a literal word. Instructions without a result have a `void` return type.

```glsl
spirv_instruction(OpCompositeExtract) uint lane(uvec4 v, spirv_literal uint index);

spirv_type(OpTypeRayQueryKHR) Query;
spirv_instruction(OpRayQueryProceedKHR) bool proceed(spirv_by_reference Query query);

spirv_type(OpTypeCooperativeMatrixKHR, float, Subgroup, 16u, 16u, MatrixAKHR) MatrixA;
spirv_instruction(OpCooperativeMatrixLengthKHR) uint componentCount(MatrixA matrix);
```

`MatrixA` names a subgroup-scoped 16 × 16 cooperative matrix with float components and
the A operand role. The registry determines which operands are type IDs, constant IDs
or literal words. `spirv_id(16u)` explicitly supplies a constant ID. The host can query
the device's supported matrix shapes before selecting a shader variant.
Quote an enumerant when its registry spelling starts with a digit, as in the
image dimension `"2D"`. Boolean constant IDs can be written as `true` or `false`.

Use `spirv_execution_mode` at module scope. A `spirv_decorate` annotation applies to
the following global. A fragment shader that exports a stencil reference can write it
through an ordinary GUSL assignment.

```glsl
spirv_execution_mode(StencilRefReplacingEXT);
spirv_decorate(BuiltIn, FragStencilRefEXT) out int stencilRef;

fragment void main() {
  stencilRef = 7;
}
```

A hit shader can declare its hit attribute with
`spirv_storage_class(HitAttributeKHR) vec2 barycentrics;`. These forms accept either
the registered SPIR-V name or its numeric value. Built-in language features and
intrinsic declarations may be used in the same shader. For instance, a query initialized
with `rayQueryInit` can be advanced with the `proceed` declaration above.

On a descriptor variable, give both `spirv_decorate(DescriptorSet, set)` and
`spirv_decorate(Binding, binding)`. These numbers also reserve the slot for automatic
binding allocation. Pascal reflection reports the declaration as `SPIRVResource` with
its source type name, descriptor set, binding and array dimensions. An example binds
a two-dimensional ARM tensor and queries its size. [Tensor shader](tests/graphics/spirv-tensor.comp.gusl)

Enable the required capabilities with `guslc -capability <name>`,
`TGUSLCompiler.EnableSPIRVCapability` or `gusl_enable_capability`. The host must also
enable the corresponding Vulkan device features and extensions. The registry supplies
operand layouts and module requirements. Instruction-specific type rules and device
limits still apply when writing a custom signature. Validate the resulting module
against the intended Vulkan environment when adding a new intrinsic.
[Vulkan SPIR-V environment](https://docs.vulkan.org/spec/latest/appendices/spirvenv.html)
and [tested declarations](tests/graphics).

### Function families

Desktop GLSL 4.60 provides `anyInvocation(bool)`, `allInvocations(bool)` and
`allInvocationsEqual(bool)`. They vote among the active invocations in the implementation's
group and return a scalar Boolean. On the same backend `textureGatherOffset` can take a
computed offset. The four offsets of `textureGatherOffsets` must be constant.

The optional OpenGL compatibility profile includes the legacy `texture1D`, `texture2D`,
`texture3D`, `textureCube`, `shadow1D` and `shadow2D` lookup families with their
GLSL-defined projection, LOD and fragment bias overloads. They take combined samplers.
For compiler settings and the fixed-function stage inputs, see the [OpenGL guide](README.md#opengl-glsl).

| Family | Functions |
| --- | --- |
| Numeric | `abs`, `sign`, `floor`, `ceil`, `fract`, `round`, `roundEven`, `trunc`, `mod`, `min`, `max`, `clamp`, `mix`, `step`, `smoothstep`, `fma`, `isnan`, `isinf` |
| Trigonometry and powers | `sin`, `cos`, `tan`, `sinh`, `cosh`, `tanh`, `asin`, `acos`, one- and two-argument `atan`, `asinh`, `acosh`, `atanh`, `radians`, `degrees`, `pow`, `exp`, `exp2`, `ldexp`, `log`, `log2`, `sqrt`, `inversesqrt` |
| Vector and matrix | `length`, `distance`, `dot`, `cross`, `normalize`, `faceforward`, `reflect`, `refract`, `transpose`, `determinant`, `inverse`, `matrixCompMult`, `outerProduct`, `any`, `all`, `not` |
| Component-wise comparisons | `equal`, `notEqual`, `lessThan`, `lessThanEqual`, `greaterThan`, `greaterThanEqual` return Boolean vectors. A Boolean selector in `mix(a,b,mask)` chooses components from `b` where true and from `a` where false. |
| Fragment derivatives | `dFdx`, `dFdy`, `fwidth` and their `Fine` and `Coarse` variants on floats and float vectors |
| Bit representation | `floatBitsToInt`, `floatBitsToUint`, `intBitsToFloat`, `uintBitsToFloat`, `packHalf2x16`, `unpackHalf2x16`, `packDouble2x32`, `unpackDouble2x32` |
| Decomposition | `modf(x,whole)` returns the signed fractional part. `frexp(x,exponent)` returns the significand. Both write their second argument. |
| Extended integer arithmetic | `uaddCarry(x,y,carry)` and `usubBorrow(x,y,borrow)` return the low 32 bits. `umulExtended(x,y,high,low)` and `imulExtended(x,y,high,low)` write both halves of each product. |
| Integer bits and normalized packing | `bitCount`, `bitfieldExtract`, `bitfieldInsert`, `bitfieldReverse`, `findLSB`, `findMSB`, and the `pack` / `unpack` functions for `Snorm4x8`, `Unorm4x8`, `Snorm2x16`, `Unorm2x16` |
| Synchronization and atomics | `barrier`, `memoryBarrier`, `memoryBarrierBuffer`, `memoryBarrierShared`, `memoryBarrierImage`, `groupMemoryBarrier`, `atomicAdd`, `atomicMin`, `atomicMax`, `atomicAnd`, `atomicOr`, `atomicXor`, `atomicExchange`, `atomicCompareExchange` |
| Subgroups | `subgroupElect`, `subgroupBallot`, `subgroupShuffle`, `subgroupShuffleXor`, `subgroupBroadcast`, `subgroupBroadcastFirst`. The reductions `subgroupAdd`, `subgroupMul`, `subgroupMin`, `subgroupMax`, `subgroupAnd`, `subgroupOr` and `subgroupXor` also have inclusive and exclusive scans, for example `subgroupExclusiveMin(x)`. |
| Specialized compute | `dot4I8Packed`, `dot4U8Packed`, `coopMatMulI8`, `simdMatMulHalf8x8` |
| Task and mesh | `emitMeshTasks`, `setMeshOutputs` |
| Ray tracing | `traceRay`, `reportIntersection`, `executeCallable`, `ignoreIntersection`, `terminateRay` and the `rayQuery*` functions. See the [ray tracing API and stage tables](README.md#ray-tracing). |

Atomics operate on writable buffer or shared-array elements. On Vulkan, enable `shaderInt64`
for wide integers and the corresponding `shaderBufferInt64Atomics` or `shaderSharedInt64Atomics`
feature for wide atomics. The GUSL capabilities are `Int64`, `StorageBufferInt64Atomics` and
`SharedInt64Atomics`. [Vulkan atomic features](https://docs.vulkan.org/refpages/latest/refpages/source/VkPhysicalDeviceShaderAtomicInt64Features.html)

Desktop GLSL uses `GL_ARB_gpu_shader_int64` for wide integers and `GL_NV_shader_atomic_int64`
for wide atomics. [Integer types](https://registry.khronos.org/OpenGL/extensions/ARB/ARB_gpu_shader_int64.txt) · [Atomic operations](https://registry.khronos.org/OpenGL/extensions/NV/NV_shader_atomic_int64.txt)

Vulkan permits multiple image views of one descriptor binding. For example, `sampler2D(0,0) planes[];`
and `samplerCube(0,0) cubes[];` share a runtime descriptor array. Index each declaration with a slot
containing the corresponding view type. Reflection keeps a record for each name at the same set and
binding. Storage images may omit the format. `imageLoad` and `imageStore` then require
`StorageImageReadWithoutFormat` and `StorageImageWriteWithoutFormat` respectively.

Vulkan supports floating-point `atomicAdd`, `atomicMin`, `atomicMax`, `atomicExchange`, `atomicLoad`
and `atomicStore` in buffers and shared memory. Select the capability for the storage class, scalar
width and operation, for example `ShaderBufferFloat32AtomicAdd` or `ShaderSharedFloat16AtomicMinMax`.
The image forms take `r32f`. Integer image atomics also take `r64i` and `r64ui` with `Int64` and
`ShaderImageInt64Atomics`. Task payload atomics use workgroup scope.

Vulkan subgroups provide votes (`subgroupAny`, `subgroupAll`, `subgroupAllEqual`), inverse ballots,
ballot extraction, counts and bit searches, relative shuffles, quad broadcasts and swaps, clustered
reductions, rotations and subgroup barriers. A cluster width is a constant positive power of two.
Check the device's subgroup operations, subgroup size and supported stages before selecting a shader.

Vulkan task and mesh shaders can read `drawID`. Mesh shaders write `meshPointSize[vertex]` and
per-primitive `primitiveID`, `primitiveLayer`, `primitiveViewportIndex` and `primitiveCull`. Place
`clip_distances(n)` or `cull_distances(n)` after the mesh topology limits to declare
`meshClipDistance[vertex][plane]` or `meshCullDistance[vertex][plane]`. In a fragment declaration,
`post_depth_coverage` makes `sampleMaskIn` reflect early depth and stencil tests.

On Apple silicon, the Metal output for `memoryBarrier`, `memoryBarrierBuffer`,
`memoryBarrierShared`, `memoryBarrierImage` and `groupMemoryBarrier` uses
`atomic_thread_fence` and requires Metal Shading Language 3.2 or later.
[Metal Shading Language specification, §6.16.3](https://developer.apple.com/metal/Metal-Shading-Language-Specification.pdf)

On Metal, the 64-bit atomic operations supported by this backend are standalone `atomicMin` and
`atomicMax` on `uint64` device-buffer data. They require a GPU supporting 64-bit atomic min/max.
The underlying Metal operations return void. [Metal Shading Language specification](https://developer.apple.com/metal/Metal-Shading-Language-Specification.pdf)
