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

#ifndef LIBGUSL_H
#define LIBGUSL_H

#include <stddef.h>
#include <stdint.h>

#if defined(_WIN32)
# define GUSL_API __declspec(dllimport)
# define GUSL_CALL __cdecl
#else
# define GUSL_API
# define GUSL_CALL
#endif

#ifdef __cplusplus
extern "C" {
#endif

typedef struct gusl_compiler gusl_compiler;

enum gusl_target {
    GUSL_SPIRV = 0,
    GUSL_METAL = 1,
    GUSL_GLSL = 2
};

enum gusl_status {
    GUSL_OK = 0,
    GUSL_COMPILE_ERROR = 1,
    GUSL_INVALID_ARGUMENT = 2,
    GUSL_INTERNAL_ERROR = 3
};

enum gusl_flags {
    GUSL_OPTIMIZE_AST = 0x01,
    GUSL_OPTIMIZE_SPIRV = 0x02,
    GUSL_OPTIMIZE_SSA = 0x04,
    GUSL_GLSL_COMPATIBILITY = 0x08,
    GUSL_MSL_ARGUMENT_BUFFERS = 0x10,
    GUSL_STRIP_DEBUG_NAMES = 0x20,
    GUSL_PARAMS_AS_PUSH_CONSTANTS = 0x40,
    GUSL_CODEGEN_SSA = 0x80
};

/* Static UTF-8 version string. Create returns NULL on allocation failure.
   Each handle owns its options, import sources, output and diagnostics.
   Serialize calls on the same handle. Destroy accepts NULL. */
GUSL_API const char *GUSL_CALL gusl_version(void);
GUSL_API gusl_compiler *GUSL_CALL gusl_compiler_create(void);
GUSL_API void GUSL_CALL gusl_compiler_destroy(gusl_compiler *compiler);

/* Setters return a gusl_status. Flags replace the entire mask (initially zero).
   For SPIR-V, version is 10, 13, 14, 15 or 16. For GLSL use 140, 150, 330, 400,
   410, 420, 430, 440, 450 or 460. Defaults are SPIR-V 1.3 and GLSL 1.40. */
GUSL_API int32_t GUSL_CALL gusl_set_flags(gusl_compiler *compiler, uint32_t flags);
/* A positive byte budget enables automatic parameter storage. An exact fit uses push
   storage. Otherwise all parameters use one uniform buffer. Zero disables automatic
   selection (the default). GUSL_PARAMS_AS_PUSH_CONSTANTS always forces push storage. */
GUSL_API int32_t GUSL_CALL gusl_set_auto_param_push_limit(gusl_compiler *compiler, uint32_t bytes);
GUSL_API int32_t GUSL_CALL gusl_set_target_version(gusl_compiler *compiler, uint32_t target, uint32_t version);
GUSL_API int32_t GUSL_CALL gusl_enable_capability(gusl_compiler *compiler, const char *name);

/* Modules are copied and may be replaced by name. Names are NUL-terminated.
   Shader source is UTF-8, excluding a terminator. NULL is valid for an empty span. */
GUSL_API int32_t GUSL_CALL gusl_add_module(gusl_compiler *compiler, const char *name, const char *source, size_t length);
GUSL_API int32_t GUSL_CALL gusl_compile(gusl_compiler *compiler, uint32_t target, const char *source, size_t length);

/* Pointers below are borrowed until the next compile or destroy. All out parameters
   are optional. Output is little-endian SPIR-V or UTF-8 text of exactly *length bytes.
   Use the byte count for text as well. A failed compile clears the previous output. */
GUSL_API const void *GUSL_CALL gusl_output(const gusl_compiler *compiler, size_t *length);

/* Runtime controls in declaration order. The first components entries of defaults
   are the initial values. By default offset and block_size count bytes in a std140 block.
   When parameters use push storage, descriptor_set and binding are -1. offset and
   block_size refer to the full push data, including explicit push declarations.
   On Metal buffer_index selects the push buffer. On OpenGL glsl_block_name holds
   the individual uniform name accepted by glGetUniformLocation.
   The shader reads boolean components as 32-bit unsigned integers (0 or 1).
   color is one for an explicitly marked RGB or RGBA parameter. */
typedef struct gusl_param_info {
    double defaults[4], minimum, maximum;
    const char *name, *type_name, *glsl_block_name;
    int32_t components, has_default, has_range, color;
    int32_t descriptor_set, binding, buffer_index, argument_buffer_index, argument_id;
    int32_t offset, block_size;
} gusl_param_info;

/* A failed compile clears the count. get_param returns GUSL_INVALID_ARGUMENT
   for an invalid index or NULL info. Strings are borrowed until compile or destroy. */
GUSL_API size_t GUSL_CALL gusl_param_count(const gusl_compiler *compiler);
GUSL_API int32_t GUSL_CALL gusl_get_param(const gusl_compiler *compiler, size_t index, gusl_param_info *info);

/* The first diagnostic as a NUL-terminated UTF-8 string, or NULL if unavailable.
   A NULL module denotes the main source. Locations are one-based, or zero if unknown. */
GUSL_API const char *GUSL_CALL gusl_error(const gusl_compiler *compiler, const char **module,
                                          int32_t *line, int32_t *column);

#ifdef __cplusplus
}
#endif

#endif
