/******************************************************************************
 *                                    GUSL                                    *
 ******************************************************************************
 *                         Version see GUSL.Version.inc                       *
 ******************************************************************************
 *                                zlib license                                *
 *============================================================================*
 *                                                                            *
 * Copyright (C) 2026-2026, Benjamin Rosseaux (benjamin@rosseaux.com)         *
 *                                                                            *
 * This software is provided 'as-is', without any express or implied          *
 * warranty. In no event will the authors be held liable for any damages      *
 * arising from the use of this software.                                     *
 *                                                                            *
 * Permission is granted to anyone to use this software for any purpose,      *
 * including commercial applications, and to alter it and redistribute it     *
 * freely, subject to the following restrictions:                             *
 *                                                                            *
 * 1. The origin of this software must not be misrepresented; you must not    *
 *    claim that you wrote the original software. If you use this software    *
 *    in a product, an acknowledgement in the product documentation would be  *
 *    appreciated but is not required.                                        *
 * 2. Altered source versions must be plainly marked as such, and must not be *
 *    misrepresented as being the original software.                          *
 * 3. This notice may not be removed or altered from any source distribution. *
 *                                                                            *
 *****************************************************************************/

/* Exercises the public ABI from C, including the lifetime of consecutive results. */
#include "libgusl.h"
#include <assert.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

static char *read_text(const char *path, size_t *length) {
    FILE *file = fopen(path, "rb");
    assert(file && fseek(file, 0, SEEK_END) == 0);
    long size = ftell(file);
    assert(size >= 0);
    rewind(file);
    *length = (size_t)size;
    char *text = (char *)malloc(*length + 1);
    assert(text && fread(text, 1, *length, file) == *length);
    text[*length] = 0;
    assert(fclose(file) == 0);
    return text;
}

int main(int argc, char **argv) {
    assert(argc == 3 && gusl_version() && *gusl_version());
    size_t module_size, source_size, size;
    const char *module;
    int32_t line, column;
    char *source = read_text(argv[1], &source_size);
    char *palette = read_text(argv[2], &module_size);
    gusl_compiler *compiler = gusl_compiler_create();
    assert(compiler);
    assert(gusl_enable_capability(compiler, "Float64") == GUSL_OK);
    assert(gusl_enable_capability(compiler, "Maintenance8") == GUSL_OK);
    assert(gusl_enable_capability(compiler, "no-such-capability") == GUSL_INVALID_ARGUMENT);
    assert(gusl_set_flags(compiler, UINT32_MAX) == GUSL_INVALID_ARGUMENT);
    const char kernel[] = "buffer uint data[]; kernel(1) void main(){data[globalID.x]=7u;}";
    assert(gusl_set_flags(compiler, GUSL_CODEGEN_SSA) == GUSL_OK);
    assert(gusl_compile(compiler, GUSL_SPIRV, kernel, sizeof(kernel) - 1) == GUSL_OK);
    const char fragment[] = "fragment void main(){}";
    assert(gusl_compile(compiler, GUSL_SPIRV, fragment, sizeof(fragment) - 1) == GUSL_COMPILE_ERROR);
    assert(strstr(gusl_error(compiler, &module, &line, &column), "Experimental SSA"));
    assert(gusl_set_flags(compiler, GUSL_OPTIMIZE_SSA) == GUSL_OK);
    assert(gusl_compile(compiler, GUSL_SPIRV, fragment, sizeof(fragment) - 1) == GUSL_OK);
    assert(gusl_set_target_version(compiler, GUSL_SPIRV, 14) == GUSL_OK);
    assert(gusl_set_target_version(compiler, GUSL_GLSL, 460) == GUSL_OK);
    assert(gusl_set_target_version(compiler, GUSL_GLSL, 310) == GUSL_INVALID_ARGUMENT);

    /* A failed initializer reports its original token through the first-error API. */
    const char initializer[] = "fragment void main() {\n  float ring = missing;\n  float copy = ring;\n}";
    assert(gusl_compile(compiler, GUSL_SPIRV, initializer, sizeof(initializer) - 1) == GUSL_COMPILE_ERROR);
    const char *error = gusl_error(compiler, &module, &line, &column);
    assert(error && strcmp(error, "unknown name \"missing\"") == 0 && line == 2 && column == 16);

    /* A failed import identifies the module and can be corrected on the same handle. */
    const char broken[] = "in(0) vec2 uv; out(0) vec4 color; vec4 tint(float x) { return missing; }";
    assert(gusl_add_module(compiler, "palette", broken, sizeof(broken) - 1) == GUSL_OK);
    assert(gusl_compile(compiler, GUSL_SPIRV, source, source_size) == GUSL_COMPILE_ERROR);
    assert(gusl_error(compiler, &module, &line, &column));
    assert(module && strcmp(module, "palette") == 0 && line == 1 && column > 0);
    assert(gusl_add_module(compiler, "palette", palette, module_size) == GUSL_OK);
    free(palette);

    assert(gusl_set_target_version(compiler, GUSL_SPIRV, 10) == GUSL_OK);
    assert(gusl_set_target_version(compiler, GUSL_SPIRV, 11) == GUSL_INVALID_ARGUMENT);
    assert(gusl_compile(compiler, GUSL_SPIRV, source, source_size) == GUSL_OK);
    const uint32_t *words = gusl_output(compiler, &size);
    assert(words && size >= 20 && words[1] == 0x00010000);
    assert(gusl_set_target_version(compiler, GUSL_SPIRV, 14) == GUSL_OK);

    const uint32_t targets[] = {GUSL_SPIRV, GUSL_METAL, GUSL_GLSL};
    const char *outputs[] = {"api.spv", "api.metal", "api.glsl"};
    for (size_t index = 0; index < sizeof(targets) / sizeof(targets[0]); ++index) {
        assert(gusl_compile(compiler, targets[index], source, source_size) == GUSL_OK);
        assert(!gusl_error(compiler, &module, &line, &column) && !module && !line && !column);
        const void *bytes = gusl_output(compiler, &size);
        assert(bytes && size);
        FILE *file = fopen(outputs[index], "wb");
        assert(file && fwrite(bytes, 1, size, file) == size && fclose(file) == 0);
    }

    const char controls[] = "param vec3 axis; param color vec4 tint=vec4(0.5) in 0..2; "
                            "out(0) vec4 pixel; fragment void main(){pixel=tint+vec4(axis,0);}";
    gusl_param_info param;
    assert(gusl_set_auto_param_push_limit(NULL, 32) == GUSL_INVALID_ARGUMENT);
    for (size_t index = 0; index < sizeof(targets) / sizeof(targets[0]); ++index) {
        assert(gusl_set_flags(compiler, 0) == GUSL_OK);
        assert(gusl_compile(compiler, targets[index], controls, sizeof(controls) - 1) == GUSL_OK);
        assert(gusl_param_count(compiler) == 2);
        assert(gusl_get_param(compiler, 0, &param) == GUSL_OK && !param.color && !param.has_default);
        assert(gusl_get_param(compiler, 1, &param) == GUSL_OK && param.color && param.has_range);
        assert(strcmp(param.name, "tint") == 0 && strcmp(param.type_name, "vec4") == 0);
        assert(param.components == 4 && param.has_default && param.defaults[3] == 0.5);
        assert(param.minimum == 0 && param.maximum == 2 && param.offset == 16 && param.block_size == 32);
        assert(param.descriptor_set == 0 && param.binding == 0 && param.glsl_block_name[0]);
        assert(gusl_get_param(compiler, 2, &param) == GUSL_INVALID_ARGUMENT && !param.name);

        assert(gusl_set_auto_param_push_limit(compiler, 32) == GUSL_OK);
        assert(gusl_compile(compiler, targets[index], controls, sizeof(controls) - 1) == GUSL_OK);
        assert(gusl_get_param(compiler, 1, &param) == GUSL_OK && param.binding == -1 && param.block_size == 32);
        assert(gusl_set_auto_param_push_limit(compiler, 31) == GUSL_OK);
        assert(gusl_compile(compiler, targets[index], controls, sizeof(controls) - 1) == GUSL_OK);
        assert(gusl_get_param(compiler, 1, &param) == GUSL_OK && param.binding == 0 && param.color);

        assert(gusl_set_flags(compiler, GUSL_PARAMS_AS_PUSH_CONSTANTS) == GUSL_OK);
        assert(gusl_compile(compiler, targets[index], controls, sizeof(controls) - 1) == GUSL_OK);
        assert(gusl_get_param(compiler, 1, &param) == GUSL_OK && param.color && param.defaults[3] == 0.5);
        assert(param.binding == -1 && param.descriptor_set == -1 && param.offset == 16 && param.block_size == 32);
        assert(param.argument_buffer_index == -1 && param.argument_id == -1);
        if (targets[index] == GUSL_METAL) assert(param.buffer_index == 0);
        if (targets[index] == GUSL_GLSL) assert(strcmp(param.glsl_block_name, "gusl_fragment_push_tint") == 0);
        assert(gusl_set_auto_param_push_limit(compiler, 0) == GUSL_OK);
    }

    assert(gusl_compile(compiler, UINT32_MAX, source, source_size) == GUSL_INVALID_ARGUMENT);
    assert(!gusl_param_count(compiler) && !gusl_param_count(NULL));
    assert(gusl_get_param(compiler, 0, &param) == GUSL_INVALID_ARGUMENT);
    assert(!gusl_output(compiler, &size) && size == 0);
    assert(gusl_error(compiler, NULL, NULL, NULL));
    assert(gusl_compile(compiler, GUSL_GLSL, NULL, 42) == GUSL_INVALID_ARGUMENT);
    assert(gusl_compile(compiler, GUSL_GLSL, source, source_size + 1) == GUSL_INVALID_ARGUMENT);
    assert(gusl_compile(compiler, GUSL_GLSL, NULL, 0) == GUSL_COMPILE_ERROR);
    assert(gusl_compile(compiler, GUSL_SPIRV, source, source_size) == GUSL_OK);
    assert(gusl_get_param(compiler, 0, &param) == GUSL_OK && param.binding == -1);
    assert(strcmp(param.name, "intensity") == 0 && param.defaults[0] == 1.0);
    gusl_compiler_destroy(compiler);
    gusl_compiler_destroy(NULL);
    free(source);
    puts("libgusl: C API passed");
    return 0;
}
