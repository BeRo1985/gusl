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
    assert(gusl_enable_capability(compiler, "no-such-capability") == GUSL_INVALID_ARGUMENT);
    assert(gusl_set_flags(compiler, UINT32_MAX) == GUSL_INVALID_ARGUMENT);
    assert(gusl_set_flags(compiler, GUSL_OPTIMIZE_SSA) == GUSL_OK);
    assert(gusl_set_target_version(compiler, GUSL_SPIRV, 14) == GUSL_OK);
    assert(gusl_set_target_version(compiler, GUSL_GLSL, 460) == GUSL_OK);
    assert(gusl_set_target_version(compiler, GUSL_GLSL, 310) == GUSL_INVALID_ARGUMENT);

    /* A failed import identifies the module and can be corrected on the same handle. */
    const char broken[] = "vec4 tint(float x) { return missing; }";
    assert(gusl_add_module(compiler, "palette", broken, sizeof(broken) - 1) == GUSL_OK);
    assert(gusl_compile(compiler, GUSL_SPIRV, source, source_size) == GUSL_COMPILE_ERROR);
    assert(gusl_error(compiler, &module, &line, &column));
    assert(module && strcmp(module, "palette") == 0 && line == 1 && column > 0);
    assert(gusl_add_module(compiler, "palette", palette, module_size) == GUSL_OK);
    free(palette);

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

    assert(gusl_compile(compiler, UINT32_MAX, source, source_size) == GUSL_INVALID_ARGUMENT);
    assert(!gusl_output(compiler, &size) && size == 0);
    assert(gusl_error(compiler, NULL, NULL, NULL));
    assert(gusl_compile(compiler, GUSL_GLSL, NULL, 42) == GUSL_INVALID_ARGUMENT);
    assert(gusl_compile(compiler, GUSL_GLSL, source, source_size + 1) == GUSL_INVALID_ARGUMENT);
    assert(gusl_compile(compiler, GUSL_GLSL, NULL, 0) == GUSL_COMPILE_ERROR);
    assert(gusl_compile(compiler, GUSL_SPIRV, source, source_size) == GUSL_OK);
    gusl_compiler_destroy(compiler);
    gusl_compiler_destroy(NULL);
    free(source);
    puts("libgusl: C API passed");
    return 0;
}
