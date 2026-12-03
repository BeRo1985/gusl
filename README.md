# gusl

GUSL stands for **Generic Unified Shading Language**. It is a portable shading language for graphics, compute and ray tracing, with an embeddable compiler targeting SPIR-V, Metal Shading Language and desktop OpenGL GLSL.

GUSL grew out of two practical needs. I wanted to compile Vulkan shaders independently of the Vulkan SDK and external compilers such as glslang or Slang, and to share shader source across Vulkan, Metal and OpenGL. Compiler independence was the main motivation for PasVulkan. In klangknecht and BeRoTracker, I needed a common shader base for all three APIs, and in PasLLM I needed one for Vulkan and Metal. The GUSL compiler is written in Pascal and can be built and debugged alongside the host application. Applications can precompile shaders or ship source and compile the variants they actually use, avoiding large bundles of precompiled SPIR-V because GUSL can generate it directly without relying on the shader compilers supplied with the Vulkan SDK. During development, an embedded compiler lets you edit a single shader and try it directly in the renderer without rebuilding and repackaging the entire shader library.

I deliberately left geometry and tessellation shaders out of GUSL. Both stages had performance pitfalls from their earliest desktop implementations. Geometry shaders had to buffer their output to preserve primitive order, which could limit how many primitives the GPU processed in parallel. With hardware tessellation, high subdivision factors could flood the rasterizer with triangles covering only a few pixels each. For new renderers, GUSL supports generating geometry in a compute pass or emitting it directly from mesh shaders where available.

I also chose to leave out a text preprocessor. I use imports and typed functions to share shader code, and specialization constants to select variants. That keeps dependencies explicit and lets the compiler and editor work with the same source I read.

The [language reference](LANGUAGE.md) covers declarations, expressions, control flow, built-ins and texture operations.

GUSL uses [PasDblStrUtils](https://github.com/BeRo1985/pasdblstrutils) to read and write decimal shader literals consistently across Pascal compilers. The zlib-licensed unit comes from the Git submodule in `externals/pasdblstrutils`. Clone with `git clone --recursive`, or run `git submodule update --init` in an existing checkout. Builds need `externals/pasdblstrutils/src` in the unit search path after `src`.

## Building guslc and libgusl

The command-line compiler and the shared library use the same Pascal compiler units.
The library produces `libgusl.so` on Linux and `libgusl.dll` on Windows.

**Lazarus.** Open `tools/guslc/guslc.lpi` or `libgusl/libgusl.lpi` and choose **Run → Build**.
From the repository root, `lazbuild tools/guslc/guslc.lpi libgusl/libgusl.lpi` builds both
projects into `build/<cpu>-<os>/`.

**Free Pascal.** To build directly with `fpc` on Linux, run these commands from the repository
root. The separate unit directories let the library use position-independent code.

```sh
mkdir -p build/native/units/guslc build/native/units/libgusl
fpc -O2 -Fusrc -Fuexternals/pasdblstrutils/src -Fisrc -FUbuild/native/units/guslc -FEbuild/native tools/guslc/guslc.dpr
fpc -O2 -Cg -k-T -klibgusl/libgusl-linux.ld -Fusrc -Fuexternals/pasdblstrutils/src -Fisrc -FUbuild/native/units/libgusl -FEbuild/native libgusl/libgusl.dpr
```

For a native Windows Free Pascal build, create the same directories and omit the Linux
linker options `-k-T -klibgusl/libgusl-linux.ld` and `-Cg`.

**Delphi.** Open `tools/guslc/guslc.dpr` or `libgusl/libgusl.dpr` in RAD Studio. Add the
repository's `src` directory to the unit and include search paths for the Windows target,
and `externals\pasdblstrutils\src` to the unit search path.
From the repository root in a Win64 RAD Studio command prompt, run the following commands.

```bat
dcc64 -B -NSSystem -Usrc;externals\pasdblstrutils\src -Isrc tools\guslc\guslc.dpr
dcc64 -B -NSSystem -Usrc;externals\pasdblstrutils\src -Isrc libgusl\libgusl.dpr
```

For Win32, use `dcc32` in both commands. The CLI and the C client for the DLL have been
tested on Windows with both Delphi 12 targets.

## Command-line compiler

These examples assume `guslc` is on your path.

```sh
guslc -V --target-env vulkan1.2 -O --ssa -I shaders/lib -o scene.spv scene.frag.gusl
guslc -target glsl --glsl-version 460 -S frag -o scene.glsl scene.frag.gusl
guslc -target metal -o scene.metal scene.frag.gusl
```

Each invocation compiles one source file. The source declares its shader stage. The optional
`-S` or `-stage` checks that declaration. Imports are resolved beside the main source and
then in the `-I` directories, in command-line order. `-capability <name>` enables one device
capability and can be repeated. Vulkan shaders can declare additional instructions, types,
storage classes, decorations and execution modes by their SPIR-V names or numbers.
See the [Vulkan SPIR-V declarations](LANGUAGE.md#vulkan-spir-v-declarations) for examples.

The default output is SPIR-V 1.3. For Vulkan 1.0 use `--target-env vulkan1.0` or
`--target-env spirv1.0`. Pascal hosts select `Compiler.Version:=TGUSLSPIRVVersion.SPIRV10`
and C hosts call `gusl_set_target_version(compiler, GUSL_SPIRV, 10)`. The 1.0 writer uses
`Uniform` storage with `BufferBlock` for storage buffers, so ordinary vertex, fragment
and compute shaders can use them on a core Vulkan 1.0 device.

Signed integer remainder uses truncating division on Vulkan. A host that enables
`VkPhysicalDeviceMaintenance8FeaturesKHR.maintenance8` on its logical device can add
`TGUSLCapability.Maintenance8` to `Compiler.Capabilities` to emit native `OpSRem`.
The equivalent build options are `-capability Maintenance8` in guslc and
`gusl_enable_capability(compiler, "Maintenance8")` in C. The default works on devices
with the feature disabled. [Vulkan SPIR-V environment](https://docs.vulkan.org/spec/latest/appendices/spirvenv.html)

An explicit `-target` selects the backend. The suffixes
`.metal` and `.glsl` on `-o` also select those backends when the target is implicit.
With file input, omitting `-o` replaces its last extension with the target suffix. Use `-`
for stdin or stdout. Diagnostics go to stderr. Exit status is 0 for success, 1 for a shader
or stage error, and 2 for a command-line or I/O error. `guslc --help` lists the switches.

## C and C++ library

The public [C header](libgusl/libgusl.h) declares the calling convention, targets, flags, status
codes and pointer lifetimes. One compiler handle can be reused across stages and targets.

```c
#include "libgusl.h"
#include <stdio.h>

int main(void) {
    const char shader[] = "buffer uint data[]; kernel(1) void main(){data[globalID.x]=42u;}";
    gusl_compiler *compiler = gusl_compiler_create();
    if (!compiler) return 1;
    int32_t status = gusl_compile(compiler, GUSL_SPIRV, shader, sizeof(shader) - 1);
    if (status == GUSL_OK) {
        size_t size;
        const void *spirv = gusl_output(compiler, &size);
        /* Pass spirv and its byte size to the host, or copy it before the next compile. */
        printf("Compiled %zu bytes\n", size);
        (void)spirv;
    } else {
        int32_t line, column;
        const char *message = gusl_error(compiler, NULL, &line, &column);
        fprintf(stderr, "%d:%d: %s\n", (int)line, (int)column, message ? message : "Compilation failed");
    }
    gusl_compiler_destroy(compiler);
    return status == GUSL_OK ? 0 : 1;
}
```

For example, with the x86-64 Linux Lazarus build, compile this client with
`cc client.c -Ilibgusl -Lbuild/x86_64-linux -lgusl -o client` and run it with
`LD_LIBRARY_PATH=build/x86_64-linux ./client`. On Windows, MinGW can link directly against
`libgusl.dll`. Place the DLL beside the client executable. Use `gusl_add_module` to supply
an imported module by name and UTF-8 source. Run `bash tests/compiler/run.sh` on Linux to
build both frontends and compare their output for all three targets.

## Editor support

`gusllsp` is the native language server for VS Code, Zed and other LSP clients. It provides
completion, hover, go-to-definition, document symbols and compiler diagnostics for `.gusl`
files. Both editor extensions also provide syntax highlighting and bracket matching.

Build the server from the repository root with Free Pascal and FCL. Run the protocol tests
with Node.js.

```sh
mkdir -p build/units
fpc -Fusrc -Fuexternals/pasdblstrutils/src -Fisrc -FUbuild/units -FEbuild tools/gusllsp.dpr
node tests/lsp/protocol.mjs build/gusllsp
```

Put `gusllsp` on PATH or configure the executable in your editor.

- **VS Code** — In `editors/vscode`, run `npm install` and `vsce package`, then use
  **Extensions: Install from VSIX**. Set `gusl.serverPath` to an absolute path for a local build.
- **Zed** — With Node.js, Git, the Tree-sitter CLI (0.25 or newer) and a Rust toolchain for
  Zed extensions installed, run `node editors/zed/prepare.mjs` from the repository root.
  The script generates the parser, checks it against the shader fixtures and prepares
  `build/zed`. Select that directory with **Install Dev Extension**. An executable outside
  PATH can be selected with `lsp.gusllsp.binary.path`.

The server reads unsaved editor buffers when resolving imports. For `import surface;` it
looks for `surface.gusl` beside the importing file, then in `modulePaths`, then at the workspace
root. Opening a library checks its syntax. Each open shader also checks the library in the context
of its stage and target. The server reports independent statement errors together and associates
import diagnostics with the module that contains them. Lexical and structural errors can end a check early.
The compilation API stops at the first error by default. Set `Compiler.CollectDiagnostics:=true` to
collect statement errors in `Compiler.Diagnostics[0..Count-1]`. `ErrorMessage`, `ErrorModule`,
`ErrorLine` and `ErrorColumn` identify the first diagnostic in either mode. While editing incomplete
expressions the server can use declarations from the last successful parse.

The default editor profile checks SPIR-V semantics at version 1.6 with all GUSL capabilities
enabled. An explicit `target` of `spirv`, `metal` or `glsl` also runs that backend. To check a
specific device, set `capabilities` to a list of GUSL capability names. An empty list selects the
core feature set. Profiles apply in order to matching filenames or workspace-relative paths.
Patterns support `*` (including directory separators) and `?`. Set `paramsAsPushConstants`
to check a shader with its editable parameters in push storage, or supply `autoParamPushLimit`
in bytes to use automatic selection.

For example, the following VS Code workspace settings restrict desktop fragment shaders to
GLSL 3.30. Zed accepts the same options without the `gusl.` prefix under
`lsp.gusllsp.initialization_options`.

```json
{
  "gusl.modulePaths": ["shaders/modules"],
  "gusl.profiles": [
    { "pattern": "*.frag.gusl", "target": "glsl", "glslVersion": 330, "capabilities": [] }
  ]
}
```

## Design

GUSL supports vertex, fragment, compute, task and mesh shaders, plus the six Vulkan ray tracing stages.
A graphics pipeline can pair a vertex shader with a fragment shader, or feed that same fragment
shader from a mesh shader, optionally preceded by a task shader. Compute kernels run independently.

One parser and type checker serve all stages. Each entry point declares its stage, which
determines its built-ins and permitted operations.

The compiler exposes resource bindings, buffer layouts, specialization constants and stage
interfaces through reflection. The host chooses the output target and available device features.
Feature support is specific to each target.

## Optimization

By default the SPIR-V, MSL and GLSL writers work directly from the checked syntax tree.
SPIR-V is itself an SSA form, so the SPIR-V path can optimize the writer's output directly.
An SSA pass (`OptimizeSPIRVSSA`) replaces
loads of locals with the stored values and phi nodes, and a dead code pass (`OptimizeSPIRV`)
removes unused calculations. The OpenGL driver or the Metal compiler compiles and optimizes
the emitted GLSL or MSL source again, and Vulkan drivers optimize SPIR-V as well.
`OptimizeAST` applies to every target.

`TGUSLCompiler` has three independent optimization switches. Each defaults to `false`.
Set them before `Compile`, or set the corresponding fields in `TGUSLOptions`.

`OptimizeAST` runs after type checking for every target. It folds scalar integer and Boolean
expressions, simplifies short-circuit expressions with a known left operand and selects constant
`if` branches. Specialization constants retain their pipeline-time values.

The direct SPIR-V writer represents mutable locals as function variables with explicit loads and stores.
Set `OptimizeSPIRVSSA := true` to run the experimental SSA pass on that output. It replaces
direct loads of local Booleans, 32- and 64-bit numbers and their vectors with the values stored
on each path. At a live join, an `OpPhi` selects the value from the predecessor that ran,
including on loop backedges. Locals with an address used by a call or an access chain, explicit
memory operands, or a read without a known reaching store keep their storage.

`OptimizeSPIRV` removes dead calculations, including unused phi nodes, before validation.
It can run on the original writer output or after SSA. Both SPIR-V passes preserve resource
bindings, stage interfaces and reflection.

Run `bash tests/optimizer/run.sh` to validate all eight configurations. Add `--vulkan` to
compare compute results against a host reference with default and overridden specialization
values. Set `GUSL_TEST_OPTIMIZE_SPIRV_SSA=1` to exercise the pass in the graphics and ray
tracing test suites.

### Experimental shared SSA IR

`guslc --codegen ssa` selects the shared IR for compute, vertex, fragment, task, mesh
and ray tracing shaders. Each backend supports the stages and device features described
above. Pascal hosts select `Compiler.CodegenPath := TGUSLCodegenPath.SSA`, and C hosts
set `GUSL_CODEGEN_SSA`. The default is `--codegen direct`.

The compiler lowers module initializers and each checked function, including imported
helpers and generic specializations. The IR records typed operands, resource operations,
and the control flow through branches, loops, switch fall-through and early exits.
Phi nodes identify the incoming definitions of a local at a join. Short-circuit operators
and scalar conditionals evaluate only the selected operand. Locals passed by reference
retain addressable storage. Both paths use the same binding layouts and reflection.

All three writers select instructions directly from typed IR operands. The SPIR-V writer
emits `OpPhi` for local values at control-flow joins and for scalar conditional expressions.
GLSL and Metal keep structured control flow and copy the incoming values on each edge.
All sources of a parallel copy are read before any destination changes, including on loop
backedges and switch fall-through. A compact IR specializes numeric compute kernels.
The independent `--ssa` option enables an additional SPIR-V local-promotion pass on either path.

Run `bash tests/ir/run.sh --dump` to inspect and interpret the compact IR of a swap kernel.
The suite also compiles a multi-function shader through all three writers after detaching
its source function bodies and initializers. Set `GUSL_TEST_CODEGEN=ssa` when running the graphics, GLSL
or ray tracing suites to exercise the shared path. The GPU readback tests compare both
swap kernels against values calculated on the host.

## Compiling a shader

This Free Pascal program compiles a compute shader and writes its SPIR-V module. Build it
with `fpc -Fusrc -Fuexternals/pasdblstrutils/src -Fisrc example.pas` from the repository root.

```pascal
program example;
{$mode objfpc}{$H+}
uses Classes,SysUtils,GUSL.ShaderLanguage,GUSL.ShaderLanguage.Types;
const Source='buffer uint values[]; kernel(1) void main(){values[globalID.x]=42u;}';
var Compiler:TGUSLCompiler;
    OutputFile:TFileStream;
begin
 Compiler:=TGUSLCompiler.Create;
 try
  if not Compiler.Compile(Source,TGUSLTarget.SPIRV) then begin
   raise Exception.CreateFmt('%d:%d %s',[Compiler.ErrorLine,Compiler.ErrorColumn,Compiler.ErrorMessage]);
  end;
  OutputFile:=TFileStream.Create('example.spv',fmCreate);
  try
   OutputFile.WriteBuffer(Compiler.Words[0],length(Compiler.Words)*SizeOf(Compiler.Words[0]));
  finally
   OutputFile.Free;
  end;
 finally
  Compiler.Free;
 end;
end.
```

GUSL constructs and indexes matrices by **column**. For example, `mat2x3(1,2,3,4,5,6)[1]`
is `vec3(4,5,6)`. Matrix products use the operand order written in the shader. For a matrix
member, including an array of matrices, reflection reports the storage
order in `RowMajor`. `MatrixStride` gives the byte distance between successive rows or columns in
that order. `ArrayStride` gives the distance between adjacent array elements.
For an array storage buffer, `Binding.Block` describes one element and `ElementStride` gives the
distance to the next. For an inline storage block, `Binding.Block` describes the block itself.

## Resources and host layout

```c
struct Material { vec4 tint; float gain; };
uniform(1,0) std140 Material material;
texture2D(1,1) albedo;
sampler(1,2) linearFilter;
in(0) vec2 uv;
out(0) vec4 pixel;

fragment void main() {
  pixel = sample(albedo, linearFilter, uv) * material.tint * material.gain;
}
```

The optional pair after a resource keyword is its `(set,binding)`. Declarations without a pair
use the first free bindings in set zero, in source order. Explicit bindings are reserved first.
`Reflection.Bindings` lists the logical coordinates, kind and access of each descriptor.

`param float speed = 1 in 0..4;` exposes an editable control. Mark RGB and RGBA controls
explicitly with `param color vec3 tint;` or `param color vec4 overlay;`. Hosts can discover
each control's type, default, range, color flag and buffer offset through
`Reflection.Params` or the C API. A shader can import these controls along with its
textures, buffers and stage interfaces. Controls share a uniform buffer by default.
Set `Compiler.ParamsAsPushConstants:=true`, use `guslc --params-as-push-constants`,
or pass `GUSL_PARAMS_AS_PUSH_CONSTANTS` to `gusl_set_flags` to include them in the
shader's push data. For automatic selection, set `Compiler.AutoParamPushLimit` to the
available bytes or pass, for example, `--auto-param-push 128`. If explicit push fields and
all editable parameters fit together, GUSL uses push storage. Otherwise it puts the
parameters in the uniform buffer. [Host-editable parameters](LANGUAGE.md#host-editable-parameters)

| Declaration | Use |
| --- | --- |
| `sampler2D surface;` | Combined float 2D texture and sampler. Use `sample(surface,uv)` in a fragment shader or `sampleLod(surface,uv,lod)` for explicit LOD. |
| `texture2D surface; sampler filterMode;` | Separate descriptors. Pass the texture and sampler as the first two arguments to either sampling function. |
| `image2D writeonly rgba32f destination;` | Storage image with integer pixel coordinates. `imageLoad` reads a texel and `imageStore` writes one. The access qualifier may be `readonly`, `writeonly` or omitted for read/write. |
| `uniform Material material;` | Read-only block of numeric data, including 64-bit integers with the Int64 capability. Structs may contain nested structs, fixed arrays and matrices. |
| `uniform(0,0) std140 Params { float gain; } params;` | Portable uniform block at set 0, binding 0. Read its member as `params.gain`. |
| `uniform float exposure;` or `uniform_value float exposure;` | OpenGL default-block uniform. `Reflection.UniformValues` gives the emitted name for `glGetUniformLocation`. |
| `subroutine uniform Lighting shade;` | OpenGL host-selected function. `Reflection.Subroutines` exposes type, uniform and implementation names. |
| `buffer readonly Material materials[];` | Storage buffer holding a runtime array of elements in `std430` layout. |

Uniform and storage blocks can also declare members inline, for example
`buffer std430 Data { layout(offset=32) uint count; } data;`. Read or write
`data.count` in the shader. With `uniform std140 { mat3 basis; } Scene;`, use
`Scene.basis`. With `uniform std140 Scene { mat3 basis; };`, use `basis` directly.
For host uploads, use each reflected member's `Offset`,
`MatrixStride` and `RowMajor` and the per-dimension `ArrayStrides`. The
[language reference](LANGUAGE.md#stages-and-storage) gives a mixed-order matrix example.

Storage image formats include floating-point, normalized and integer formats. The
[texture reference](LANGUAGE.md#textures-and-images) lists the available formats.
A texel is a four-component float, signed integer or unsigned integer vector according
to the format. The host must provide a matching image view with the required usage and access.

Sampled textures include 1D, 2D, 3D, cube, array, rectangle, buffer and multisampled views.
Reflection exposes the shape, scalar type and depth-comparison flag in `Binding.TextureType`.
Storage images also include cube and cube-array views. Sampling, image coordinates and size queries are described
in the [texture reference](LANGUAGE.md#textures-and-images).

Uniform declarations accept `std140`, `std430` and `scalar`. An unqualified block uses
`std430` when the selected profile enables `UniformBufferStandardLayout`, otherwise `std140`.
On Vulkan enable the corresponding device feature for `std430` UBOs. Explicit `scalar` requires
`ScalarBlockLayout`. For example, a uniform array of floats has a 16-byte stride in `std140`
and a 4-byte stride in `std430` and `scalar`. Each uniform binding reports its actual
`BlockLayout`, byte size and nested members with byte offsets, array strides and matrix strides.
Member offsets are relative to the containing struct. See the [Vulkan memory layout guide](https://docs.vulkan.org/guide/latest/shader_memory_layout.html).

Storage buffers default to `std430` and accept an explicit layout after the access qualifiers.
For example, `buffer readonly std140 float weights[];` reports a 16-byte `ElementStride`.
Desktop OpenGL also accepts `shared` and `packed` on uniform and storage buffers. For these
layouts, query the linked program for offsets and strides. Reflection reports `-1` for
driver-defined byte sizes, offsets and strides.

Enable `DescriptorIndexing` for descriptor arrays. For example, `sampler2D(2,5) textures[];`
can be sampled with `sampleLod(textures[index],uv,lod)`. A fixed count uses `[N]`. The same
syntax applies to separate textures, samplers, storage images, uniform blocks and inline storage blocks. Reflection
reports `DescriptorLength` as zero for a single descriptor, a positive count for a fixed array
and -1 for a runtime array. On Vulkan, enable the indexing features required by the descriptor
kinds and size the descriptor set accordingly. The host and shader must agree on valid indices.
For `buffer Item { uint head; uint tail[]; } items[2][3];`, `DescriptorDimensions` gives
`[2,3]` and `DescriptorLength` gives 6. Write six storage buffer descriptors to the same Vulkan
binding. Element `items[row][column]` takes descriptor number `row * 3 + column`.

Metal normally exposes separate buffer, texture and sampler slots. With
`Compiler.MSLArgumentBuffers:=true`, each logical set becomes an argument buffer at the
reflected `ArgumentBufferIndex`. Encode each resource at its `ArgumentID`. A combined resource
uses the next ID for its sampler. Descriptor arrays select argument buffers automatically and
use Tier 2 indirect resource tables. Each table slot is a pointer to an array of argument-buffer
elements. Encode the resource at ID 0 in each element and the sampler of a combined image at ID 1.
Use the encoder's element stride and declare residency of indirect resources on the Metal encoder.
Push data uses the reflected `MSLPushBufferIndex`.

If `MSLBufferLengthsIndex` is nonnegative, bind a constant array of 32-bit unsigned
element counts at that Metal buffer index. The entries correspond to `Reflection.Bindings`
in declaration order. For a buffer declared as an array, divide the bound byte range by
`ElementStride`. For an inline block with an unsized last member, subtract that member's
`Offset` from the byte range and divide the remaining bytes by its `ArrayStride`. Supply zero
when the range ends at or before the member. This applies to both direct and argument-buffer bindings.
For a storage block **array**, each element whose tail length is queried carries its own count.
Write that same 32-bit count at the reflected `MSLElementLengthID` in the element's argument
buffer alongside its buffer pointer at ID 0. A value of -1 means the element needs only its pointer.

OpenGL exposes each scalar texture/sampler combination through `Reflection.SamplingPairs`.
Assign the named uniform to a texture unit and bind the corresponding texture and sampler there.
A pair with `Sampler = -1` uses a separate texture for a samplerless size query or texel fetch.
For a UBO use `GLSLBlockName` with `glGetUniformBlockIndex` and `glUniformBlockBinding`.
For a storage image use its `GLSLName` with `glGetUniformLocation`,
`glUniform1i` and `glBindImageTexture`. Images require GLSL 4.20 and `imageSize` requires 4.30. Indexed image uniforms and
UBO and SSBO instance arrays require a fixed count. Bind each SSBO range at
`BufferIndex + element` and use dynamically uniform indices in the shader. Texture tables use GLSL 4.30 with `GL_ARB_bindless_texture`
and `GL_NV_gpu_shader5` for nonuniform indexing. Bind an SSBO of resident combined handles at
the reflected `GLSLTableBlock`. For two independently indexed tables set the uniform named by `GLSLTableStrideName` to
the sampler count and store each handle at `textureIndex * samplerCount + samplerIndex`.
`GLSLTableStride` remains available as an alias for `GLSLTableStrideName`.
Desktop `std430` UBOs require `GL_NV_uniform_buffer_std430_layout`. Scalar UBO layout is
available on the SPIR-V and Metal targets.

## Vulkan buffer device address

Enable `TGUSLCapability.BufferDeviceAddress` for the SPIR-V target and the Vulkan
`bufferDeviceAddress` device feature. Vulkan 1.1 uses `VK_KHR_buffer_device_address`. Vulkan 1.2
includes the feature in core. Create the buffer with `VK_BUFFER_USAGE_SHADER_DEVICE_ADDRESS_BIT`,
allocate memory with `VK_MEMORY_ALLOCATE_DEVICE_ADDRESS_BIT`, bind it and obtain the address
with `vkGetBufferDeviceAddress` (the `KHR` entry point on Vulkan 1.1). Keep that buffer and
allocation alive until the commands using the address have completed. [Khronos Vulkan Guide](https://docs.vulkan.org/guide/latest/buffer_device_address.html)

Pass the eight address bytes through a push constant or a buffer. `Reflection.BufferReferences`
lists the declared types, their base alignment, element stride, read-only qualifier and member
layout. Reference declarations consume no descriptor bindings. The language supports both native
`uint64` addresses and two 32-bit words. Metal and desktop GLSL currently diagnose use of this Vulkan
feature. [GUSL syntax and examples](LANGUAGE.md#buffer-device-addresses)

`tests/graphics/run.sh --vulkan` dispatches a descriptor-free compute shader and checks the
copied vertices, physical stores and atomic counter on the host. It also exercises the native
`uint64` address path on devices that expose `shaderInt64`.

## OpenGL GLSL

Set the desktop shading language version before compiling. The default is GLSL 1.40.
The Pascal API is in `GUSL.ShaderLanguage`, with version and capability types in
`GUSL.ShaderLanguage.Types`.

```pascal
Compiler.GLSLVersion:=TGUSLGLSLVersion.GLSL430;
if Compiler.Compile(Source,TGUSLTarget.GLSL) then begin
 ShaderText:=Compiler.GLSL;
 SourcePointer:=PAnsiChar(ShaderText);
 glShaderSource(ShaderHandle,1,@SourcePointer,nil);
end;
```

Here `ShaderHandle` is a shader object for the reflected stage, `ShaderText` is a UTF-8 string,
and `SourcePointer` is a `PAnsiChar`. The generated entry point is `main`.

To access fixed-function state in an OpenGL compatibility context, set
`Compiler.GLSLCompatibility:=true;` before compiling for `TGUSLTarget.GLSL`.
The default is `false`. GLSL 1.50 and later emit the `compatibility` profile in
the version directive. GLSL 1.40 uses its original version syntax. In the language
server, set `gusl.glslCompatibility` for the GLSL target or the applicable file profile.

A compatibility vertex shader can read `gl_Vertex`, `gl_Color`, `gl_Normal`,
the texture coordinates and the fixed-function matrices. For example,
`return gl_ModelViewProjectionMatrix * gl_Vertex;` uses GUSL's matrix convention.
`ftransform()` requests OpenGL's fixed-function vertex transformation. Materials,
light sources, texture planes, fog state and the conventional color outputs retain
their OpenGL names. OpenGL supplies this state directly. [GLSL 4.60, chapters 7 and 8](https://registry.khronos.org/OpenGL/specs/gl/GLSLangSpec.4.60.pdf)

| GLSL target | Available stages and interfaces |
| --- | --- |
| 1.40, 1.50 | Vertex and fragment shaders. Before linking, bind each reflected vertex input with `glBindAttribLocation` and each fragment output with `glBindFragDataLocation`, using its `Location` and `GLSLName`. |
| 3.30, 4.00 | Vertex attributes and fragment outputs have explicit locations. Varyings link by generated names derived from their GUSL locations. |
| 4.10, 4.20 | Varyings also have explicit locations. |
| 4.30, 4.40 | Adds compute shaders, workgroup memory and `std430` shader storage buffers. Bind each buffer at its reflected `BufferIndex` or remap its `GLSLBlockName` after linking. |
| 4.50, 4.60 | Also supports task and mesh shaders on drivers with `GL_NV_mesh_shader`. |

Push constants become ordinary, stage-specific uniforms. Use each push constant's reflected
`GLSLName` with `glGetUniformLocation` after linking. Specialization constants become macros
with reflected names such as `GUSL_SPEC_0`. To override one, insert a `#define` immediately
after the generated `#version` line and before compiling the shader.

Vertex positions and fragment coordinates follow the OpenGL context's clip and viewport
conventions. For instanced draws with a nonzero base instance before GLSL 4.60, set the
`uint` uniform `gusl_baseInstance` if the shader reads `instanceIndex`.
GLSL 4.60 reads the base instance directly.

For NV mesh draws, set the `uvec3` uniform `gusl_drawGroupCount` to `(drawCount, 1, 1)`
when a task stage or directly drawn mesh stage reads `groupCount`. A task stage passes the
three dimensions from `emitMeshTasks` to its mesh stage. If the two stages use no explicit
payload, insert `#define GUSL_TASK_INPUT 1` after the mesh shader's `#version` line when
linking it with a task stage.

Optional operations request their GLSL extensions in the generated source and in
`Reflection.Extensions`. For example, narrow buffer elements use `GL_NV_gpu_shader5`
and subgroup operations use the corresponding `GL_KHR_shader_subgroup_*` extension.
The compiler reports an error for ray tracing stages, inline ray queries and the cooperative
matrix built-ins on this target.

Run `bash tests/glsl/run.sh` to compile and link the version matrix with FPC and
`glslangValidator`. On Linux, `bash tests/glsl/run.sh --opengl` additionally renders a
triangle and checks pixel and compute-buffer readback through EGL and desktop OpenGL.
The runtime test exercises the versions supported by the active driver.

## Vertex and fragment shaders

Compile each stage from its own source. A vertex entry returns its clip-space position as a `vec4`.
A fragment entry returns `void` and writes color attachments through `out(location)` declarations.

```c
in(0) vec3 point;
in(1) vec3 color;
out(0) vec3 tint;

vertex vec4 vertexMain() {
  tint = color;
  return vec4(point, 1);
}
```

```c
in(0) vec3 interpolated;
out(0) vec4 pixel;

fragment void fragmentMain() {
  pixel = vec4(interpolated, 1);
}
```

Use one `TGUSLCompiler` instance per stage to retain both results. After compiling, call
`GUSLCheckGraphicsInterface(Vertex.Reflection, Fragment.Reflection, Message)`. It checks each
fragment input against the vertex output at the same location. Types and interpolation must
match. Extra vertex outputs are allowed. A failed check returns `false` and a diagnostic.

Stage variables can be 32-bit float, int or uint scalars and vectors. Floating-point varyings
use perspective interpolation by default. Write `out(1) flat uint id;` and `in(1) flat uint id;`
to pass an integer varying. Vertex shaders can read `vertexIndex` and `instanceIndex` as `uint`.
Fragment shaders can read `fragCoord` as `vec4` and `frontFacing` as `bool`.

### Interface structs

An importable struct can group vertex attributes, varyings, or fragment outputs. Each scalar
or vector field occupies one location in declaration order. Nested structs follow the same
rule. A block starts at location zero by default. Write `in(4) Surface value;` to start at
location four. Single declarations and struct fields can share an interface when their locations
are unique. The reflection lists individual locations with names such as `surface.objectID`.

```c
struct Surface {
  vec3 color;
  flat uint objectID;
};
```

A vertex shader can declare `out Surface surface;` and assign `surface.color`. A fragment
shader can import the same type and declare `in Surface shading;`, or declare its inputs
individually as `in(0) vec3 tint;` and `in(1) flat uint id;`. Interpolation qualifiers on
struct members apply when the fields are used as varyings. Vertex buffer strides and byte
offsets are supplied by the host.

## Task and mesh shaders

A mesh stage can feed a fragment shader directly. A preceding task stage can select work
and pass a payload to the mesh workgroups it launches. Workgroup sizes use the `kernel(x,y,z)`
syntax, including unsigned specialization constants and default dimensions of one.

```c
out(0) vec3 tint[];

mesh(3) triangles(maxVertices = 3, maxPrimitives = 1) void meshMain() {
  setMeshOutputs(3u, 1u);
  uint i = localIndex;
  vec2 p = i == 0u ? vec2(-1, -1) : i == 1u ? vec2(1, -1) : vec2(0, 1);
  meshPosition[i] = vec4(p, 0, 1);
  tint[i] = vec3(1, 0, 0);
  if (i == 0u) {
    primitiveIndices[0] = uvec3(0, 1, 2);
  }
}
```

The two limits are positive integer literals. All invocations reach `setMeshOutputs` together,
before the first output write. Its arguments give the actual vertex and primitive counts for
this workgroup and must fit the declared limits. Mesh outputs are write-only. `meshPosition[i]`
holds a clip-space position. Each `primitiveIndices[p]` holds a `uint` for `points`, a `uvec2`
for `lines`, or a `uvec3` for `triangles`. Struct outputs use the same indexing.
`out Surface vertices[];` gives `vertices[i].color`. Use `out(2) perPrimitive flat uint material[];`
with `in(2) perPrimitive flat uint material;` in the fragment stage for a value per primitive.

```c
struct DrawPayload { uint ids[32]; };
payload DrawPayload draw;

task(32) void taskMain() {
  draw.ids[localIndex] = groupID.x * 32u + localIndex;
  emitMeshTasks(32u, 1u, 1u);
}
```

Declare the same payload layout in the mesh shader. Each launched workgroup can read its
own ID in this example with `draw.ids[groupID.x]`. `emitMeshTasks(x,y,z)` is a terminating
statement in the task entry. The workgroup must reach it uniformly. A zero dimension or a
uniform return without a dispatch launches zero mesh workgroups. Fixed-size struct arrays
support element access such as `draw.ids[i]`.

Set `Compiler.Capabilities` to include `TGUSLCapability.MeshShader` for mesh and per-primitive
interfaces and `TGUSLCapability.TaskShader` for task compilation. Select SPIR-V 1.4 or newer
for these stages. The Metal backend emits Metal 3 `[[object]]` and `[[mesh]]` functions.
The host supplies the reflected workgroup dimensions at dispatch and checks the device's
mesh output and payload limits.

`GUSLCheckTaskMeshInterface(Task.Reflection, Mesh.Reflection, Message)` checks the payload
layout, including field types, declaration order and array lengths. Use
`GUSLCheckGraphicsInterface(Mesh.Reflection, Fragment.Reflection, Message)` for mesh varyings.
Reflection exposes `Topology`, `MaxVertices`, `MaxPrimitives`, `PayloadType` and `PayloadSize`.

Run `bash tests/graphics/run.sh` with FPC and SPIRV-Tools to compile the shader examples,
check their reflection, and validate the generated modules. On macOS the script also compiles
the generated Metal shaders with Apple's compiler. From another host, run
`bash tests/graphics/run.sh --metal-ssh user@mac-host` to compile and link the generated
Metal stages on a Mac with the Metal toolchain. The Metal run also dispatches the 32-bit
and 64-bit signed arithmetic kernels and checks their results. The Vulkan and OpenGL
runtime suites exercise the same input vectors.

## Ray tracing

Use `TGUSLCapability.RayQuery` for inline traversal in compute and fragment shaders. Declare
the top-level acceleration structure as `accelerationStructure scene;` or give it an explicit
set and binding, for example `accelerationStructure(2,0) scene;`. It shares the descriptor
namespace with storage buffers, uniform blocks, images and samplers.

```c
accelerationStructure scene;
buffer writeonly uint visible[];

kernel(1) void main() {
  ray r = ray(vec3(0, 0, -1), 0.001, vec3(0, 0, 1), 100.0);
  rayQuery q;
  rayQueryInit(q, scene, r, flags: rayFlagsNone, mask: 255u);
  while (rayQueryProceed(q)) {
    if (rayQueryCandidateType(q) == hitTriangle) {
      rayQueryConfirmTriangle(q);
    }
  }
  visible[globalID.x] = rayQueryCommittedType(q) == hitNone ? 1u : 0u;
}
```

A `ray` contains `origin`, `tMin`, `direction` and `tMax` in that order. A `rayQuery` lives
in a local variable. Passing it to a shader function lets the function advance the same traversal.
Inspect candidates inside the loop and the committed intersection after traversal. For procedural
geometry, a `hitAABB` candidate can produce a hit through `rayQueryGenerateIntersection(q, t)`.
`rayQueryTerminate(q)` ends traversal early. Candidate and committed accessors expose distance,
instance and primitive IDs, instance custom index, geometry index, triangle barycentrics, face
orientation and transforms. Transforms are homogeneous GUSL `mat4` values. For example,
`rayQueryCommittedObjectToWorld(q) * vec4(point, 1)` transforms an object-space point.
`rayQueryFlags(q)` returns the flags supplied to initialization.

### Ray tracing pipelines

Set `TGUSLCapability.RayTracingPipeline` and select SPIR-V 1.4 or newer. Compile each entry
separately. The host assembles the shader groups and shader binding table (SBT).

| Entry | Shader API |
| --- | --- |
| `rayGen` | Read `launchID` and `launchSize`. Call `traceRay` with an outgoing payload. |
| `intersection` | Set `hitAttribute` and call `reportIntersection(t, hitKind)`. |
| `anyHit` | Inspect hit attributes and payload. Use `ignoreIntersection()` or `terminateRay()` to end the invocation. |
| `closestHit` | Read attributes, distance (`rayTMax`), IDs and instance transforms. Update the incoming payload. |
| `miss` | Read the ray and update the incoming payload. |
| `callable` | Receive `callableData in`. Use `executeCallable(index, data)` to invoke another callable. |

```c
struct Visibility { uint value; };
accelerationStructure scene;
rayPayload out Visibility result;
buffer writeonly uint pixels[];

rayGen void main() {
  ray r = ray(vec3(0, 0, -1), 0.001, vec3(0, 0, 1), 100.0);
  traceRay(scene, r, result, flags: rayFlagsOpaque, mask: 255u,
           hitOffset: 0u, hitStride: 0u, missIndex: 0u);
  pixels[launchID.x] = result.value;
}
```

A matching closest-hit or miss shader declares `rayPayload in Visibility result;` and writes
`result.value`. For a triangle hit, `hitAttribute vec2 bary;` exposes two barycentric weights.
A shader can declare `shaderRecord MyRecord recordData;` for read-only access to the application
data following its SBT handle. `Reflection.RayInterfaces` reports each payload, hit attribute,
callable-data declaration and shader record, including its type, GUSL layout size and structural
signature. Hosts can compare signatures across the stages selected by their SBT.

The Metal backend emits inline queries for compute and fragment shaders. Dedicated pipeline
stages currently target SPIR-V. Run `bash tests/raytracing/run.sh` to compile the shader suite
and validate its SPIR-V. On macOS this also compiles the generated query shaders with Apple's
Metal compiler. Add `--vulkan` to build and run the headless triangle test with a C++17 compiler,
Vulkan headers and a Vulkan 1.3 driver supporting ray pipelines, queries and fragment stores.
The three paths trace against one TLAS and check the same two readback values.
