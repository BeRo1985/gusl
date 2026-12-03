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

// Driver integration test. The shell runner places the generated stage files in the working directory.
#define GL_GLEXT_PROTOTYPES
#include <GL/gl.h>
#include <GL/glext.h>
#include <EGL/egl.h>
#include "../graphics/signed-arithmetic.h"
#include "../graphics/ir-swap.h"
#include <algorithm>
#include <cstdio>
#include <cstdint>
#include <cstdlib>
#include <fstream>
#include <iterator>
#include <map>
#include <stdexcept>
#include <string>
#include <vector>

static void check(bool ok, const std::string& message) {
    if (!ok) throw std::runtime_error(message);
}

static GLuint shader(GLenum stage, const std::string& name, const std::string& defines = {}) {
    std::ifstream file(name);
    check(file.is_open(), name);
    std::string text{std::istreambuf_iterator<char>{file}, {}};
    text.insert(text.find('\n') + 1, defines);
    const char* src = text.c_str();
    GLuint object = glCreateShader(stage);
    glShaderSource(object, 1, &src, nullptr);
    glCompileShader(object);
    GLint ok;
    glGetShaderiv(object, GL_COMPILE_STATUS, &ok);
    if (!ok) {
        GLint size;
        glGetShaderiv(object, GL_INFO_LOG_LENGTH, &size);
        std::vector<char> log(size + 1);
        glGetShaderInfoLog(object, size, nullptr, log.data());
        throw std::runtime_error(name + "\n" + log.data());
    }
    return object;
}

static void link(GLuint program) {
    glLinkProgram(program);
    GLint ok;
    glGetProgramiv(program, GL_LINK_STATUS, &ok);
    if (!ok) {
        GLint size;
        glGetProgramiv(program, GL_INFO_LOG_LENGTH, &size);
        std::vector<char> log(size + 1);
        glGetProgramInfoLog(program, size, nullptr, log.data());
        throw std::runtime_error(log.data());
    }
    glUseProgram(program);
}

static void draw(int version) {
    std::string prefix = std::to_string(version) + "-triangle.";
    GLuint program = glCreateProgram();
    GLuint vert = shader(GL_VERTEX_SHADER, prefix + "vert");
    GLuint frag = shader(GL_FRAGMENT_SHADER, prefix + "frag");
    glAttachShader(program, vert);
    glAttachShader(program, frag);
    if (version < 330) {
        glBindAttribLocation(program, 0, "gusl_attr0");
        glBindAttribLocation(program, 1, "gusl_attr1");
        glBindFragDataLocation(program, 0, "gusl_color0");
    }
    link(program);
    check(glGetAttribLocation(program, "gusl_attr1") == 1, "vertex attribute location");
    check(glGetFragDataLocation(program, "gusl_color0") == 0, "fragment attachment");
    GLint offset = glGetUniformLocation(program, "gusl_vertex_push_offset");
    check(offset != -1, "push uniform");
    glUniform2f(offset, 0.125f, 0);
    for (unsigned base = 0; base < 2; ++base) {
        if (version < 460) {
            GLint binding = glGetUniformLocation(program, "gusl_baseInstance");
            check(binding != -1, "base instance uniform");
            glUniform1ui(binding, base);
            glDrawArrays(GL_TRIANGLES, 0, 3);
        } else {
            glDrawArraysInstancedBaseInstance(GL_TRIANGLES, 0, 3, 1, base);
        }
        GLubyte pixel[4];
        glReadPixels(0, 0, 1, 1, GL_RGBA, GL_UNSIGNED_BYTE, pixel);
        check(std::abs(int(pixel[0]) - 64) <= 1 && pixel[1] == 255 && pixel[2] == 0 &&
              pixel[3] == (base ? 0 : 255), prefix + "pixel mismatch");
    }
    glUseProgram(0);
    glDeleteProgram(program);
    glDeleteShader(vert);
    glDeleteShader(frag);
}

static void drawControl(int version) {
    const std::string prefix = std::to_string(version) + "-control.";
    GLuint program = glCreateProgram();
    GLuint vert = shader(GL_VERTEX_SHADER, prefix + "vert");
    GLuint frag = shader(GL_FRAGMENT_SHADER, prefix + "frag");
    glAttachShader(program, vert);
    glAttachShader(program, frag);
    glBindAttribLocation(program, 0, "gusl_attr0");
    glBindFragDataLocation(program, 0, "gusl_color0");
    link(program);
    const GLint limit = glGetUniformLocation(program, "gusl_fragment_push_limit");
    check(limit >= 0, "control push constant");
    for (int iterations : {3, 4}) {
        glClearColor(0, 1, 0, 1);
        glClear(GL_COLOR_BUFFER_BIT);
        glUniform1i(limit, iterations);
        glDrawArrays(GL_TRIANGLES, 0, 3);
        GLubyte pixel[4];
        glReadPixels(0, 0, 1, 1, GL_RGBA, GL_UNSIGNED_BYTE, pixel);
        if (iterations == 3) {
            // fwidth(uv.x) is 2 across the one-pixel viewport; the two cases add 2.
            check(std::abs(int(pixel[0]) - 128) <= 1 && pixel[0] == pixel[1], prefix + "fallthrough or derivative");
        } else {
            check(pixel[0] == 0 && pixel[1] == 255 && pixel[2] == 0, prefix + "discard changed the clear color");
        }
    }
    glUseProgram(0);
    glDeleteProgram(program);
    glDeleteShader(frag);
    glDeleteShader(vert);
}

static void drawParams(int version, bool push) {
    const std::string prefix = std::to_string(version) + "-";
    const std::string parameters = prefix + (push ? "push-params" : "params");
    GLuint program = glCreateProgram();
    GLuint vert = shader(GL_VERTEX_SHADER, prefix + "textured.vert");
    GLuint frag = shader(GL_FRAGMENT_SHADER, parameters + ".frag");
    glAttachShader(program, vert);
    glAttachShader(program, frag);
    glBindAttribLocation(program, 0, "gusl_attr0");
    glBindFragDataLocation(program, 0, "gusl_color0");
    link(program);

    std::ifstream mapping(parameters + ".txt");
    std::string name;
    int size, overlayOffset, tintOffset, enabledOffset, channelsOffset, stepsOffset;
    GLuint buffer = 0;
    std::map<std::string, GLint> locations;
    if (push) {
        std::string uniform;
        while (mapping >> name >> uniform) {
            const auto location = glGetUniformLocation(program, uniform.c_str());
            check(location >= 0, uniform);
            locations.emplace(name, location);
        }
    } else {
        check(bool(mapping >> name >> size >> overlayOffset >> tintOffset >> enabledOffset >> channelsOffset >> stepsOffset),
              "parameter reflection");
        const GLuint block = glGetUniformBlockIndex(program, name.c_str());
        check(block != GL_INVALID_INDEX, "reflected parameter block name");
        glUniformBlockBinding(program, block, 0);
        glGenBuffers(1, &buffer);
        glBindBuffer(GL_UNIFORM_BUFFER, buffer);
        std::vector<GLubyte> initial(size, 0);
        glBufferData(GL_UNIFORM_BUFFER, size, initial.data(), GL_DYNAMIC_DRAW);
        glBindBufferBase(GL_UNIFORM_BUFFER, 0, buffer);
    }

    // Both draws use the same linked program. Only the four reflected RGBA components change.
    for (float red : {0.25f, 0.75f}) {
        const GLfloat overlay[] = {red, 1, 0, 0.5f};
        if (push) glUniform4fv(locations.at("overlay"), 1, overlay);
        else glBufferSubData(GL_UNIFORM_BUFFER, overlayOffset, sizeof(overlay), overlay);
        glDrawArrays(GL_TRIANGLES, 0, 3);
        GLubyte pixel[4];
        glReadPixels(0, 0, 1, 1, GL_RGBA, GL_UNSIGNED_BYTE, pixel);
        check(std::abs(pixel[0] - red * 255) <= 1 && pixel[1] == 255 && pixel[2] == 0 &&
              std::abs(int(pixel[3]) - 128) <= 1, prefix + "edited color parameter");
    }

    // Select the separate RGB control with a scalar and a vector boolean.
    const GLfloat tint[] = {0, 0.5f, 1};
    const GLuint channels[] = {0, 1};
    const GLint one = 1;
    if (push) {
        glUniform1ui(locations.at("enabled"), one);
        glUniform2uiv(locations.at("channels"), 1, channels);
        glUniform1i(locations.at("steps"), one);
        glUniform3fv(locations.at("tint"), 1, tint);
    } else {
        glBufferSubData(GL_UNIFORM_BUFFER, enabledOffset, sizeof(one), &one);
        glBufferSubData(GL_UNIFORM_BUFFER, channelsOffset, sizeof(channels), channels);
        glBufferSubData(GL_UNIFORM_BUFFER, stepsOffset, sizeof(one), &one);
        glBufferSubData(GL_UNIFORM_BUFFER, tintOffset, sizeof(tint), tint);
    }
    glDrawArrays(GL_TRIANGLES, 0, 3);
    GLubyte pixel[4];
    glReadPixels(0, 0, 1, 1, GL_RGBA, GL_UNSIGNED_BYTE, pixel);
    check(pixel[0] == 0 && std::abs(int(pixel[1]) - 128) <= 1 && pixel[2] == 255 && pixel[3] == 255,
          prefix + "RGB parameter selected by bool and bvec2");

    glDeleteBuffers(1, &buffer);
    glUseProgram(0);
    glDeleteProgram(program);
    glDeleteShader(frag);
    glDeleteShader(vert);
}

static void drawTextured(int version) {
    std::string prefix = std::to_string(version) + "-textured.";
    GLuint program = glCreateProgram();
    GLuint vert = shader(GL_VERTEX_SHADER, prefix + "vert");
    GLuint frag = shader(GL_FRAGMENT_SHADER, prefix + "frag");
    glAttachShader(program, vert);
    glAttachShader(program, frag);
    glBindAttribLocation(program, 0, "gusl_attr0");
    glBindFragDataLocation(program, 0, "gusl_color0");
    link(program);

    GLuint textures[2], samplers[3];
    glGenTextures(2, textures);
    glGenSamplers(3, samplers);
    const GLubyte albedo[] = {51, 0, 0, 255, 51, 0, 0, 255};
    const GLubyte detail[] = {0, 0, 0, 255, 0, 204, 200, 255};
    // The checker sees the point-filter helper before the entry point, so discover the units by reflection.
    std::ifstream mapping(std::to_string(version) + "-sampling.txt");
    for (int unit = 0; unit < 3; ++unit) {
        std::string name;
        int texture, sampler;
        check(bool(mapping >> name >> texture >> sampler), "sampling pair reflection");
        glActiveTexture(GL_TEXTURE0 + unit);
        glBindTexture(GL_TEXTURE_2D, textures[texture]);
        glTexImage2D(GL_TEXTURE_2D, 0, GL_RGBA8, 2, 1, 0, GL_RGBA, GL_UNSIGNED_BYTE, texture ? detail : albedo);
        GLint filter = sampler == 2 ? GL_LINEAR : GL_NEAREST;
        glSamplerParameteri(samplers[unit], GL_TEXTURE_MIN_FILTER, filter);
        glSamplerParameteri(samplers[unit], GL_TEXTURE_MAG_FILTER, filter);
        glBindSampler(unit, samplers[unit]);
        GLint location = glGetUniformLocation(program, name.c_str());
        check(location >= 0, name);
        glUniform1i(location, unit);
    }
    glDrawArrays(GL_TRIANGLES, 0, 3);
    GLubyte pixel[4];
    glReadPixels(0, 0, 1, 1, GL_RGBA, GL_UNSIGNED_BYTE, pixel);
    check(pixel[0] == 51 && pixel[1] == 204 && std::abs(int(pixel[2]) - 100) <= 1 && pixel[3] == 255, "filtered texture pixel");
    glDeleteSamplers(3, samplers);
    glDeleteTextures(2, textures);
    glUseProgram(0);
    glDeleteProgram(program);
    glDeleteShader(frag);
    glDeleteShader(vert);
}

static void dispatchBlockLayout(int version) {
    GLuint object = shader(GL_COMPUTE_SHADER, std::to_string(version) + "-block-layout.comp");
    GLuint program = glCreateProgram();
    glAttachShader(program, object);
    link(program);
    glUseProgram(program);

    // At byte 32 each column contains three floats followed by one padding word.
    float scene[40] = {};
    for (int column = 0; column < 2; ++column) {
        for (int row = 0; row < 3; ++row) {
            scene[8 + 4 * column + row] = float(10 * column + row);
        }
    }
    scene[24] = 50;
    scene[28] = 60;
    GLuint buffers[2];
    glGenBuffers(2, buffers);
    glBindBuffer(GL_UNIFORM_BUFFER, buffers[0]);
    glBufferData(GL_UNIFORM_BUFFER, sizeof(scene), scene, GL_STATIC_DRAW);
    glBindBufferBase(GL_UNIFORM_BUFFER, 0, buffers[0]);

    GLuint storage[30] = {};
    glBindBuffer(GL_SHADER_STORAGE_BUFFER, buffers[1]);
    glBufferData(GL_SHADER_STORAGE_BUFFER, sizeof(storage), storage, GL_DYNAMIC_READ);
    glBindBufferBase(GL_SHADER_STORAGE_BUFFER, 1, buffers[1]);
    glDispatchCompute(1, 1, 1);
    glMemoryBarrier(GL_BUFFER_UPDATE_BARRIER_BIT);

    // The shader gathers a column from row-major storage and writes its first two lanes in reverse.
    float columns[8];
    GLuint count;
    glGetBufferSubData(GL_SHADER_STORAGE_BUFFER, 32, sizeof(columns), columns);
    glGetBufferSubData(GL_SHADER_STORAGE_BUFFER, 80, sizeof(count), &count);
    GLuint pairs[6];
    glGetBufferSubData(GL_SHADER_STORAGE_BUFFER, 96, sizeof(pairs), pairs);
    check(columns[0] == 60 && columns[1] == 50 && columns[2] == 2 &&
          columns[4] == 10 && columns[5] == 11 && columns[6] == 12 && count == 6,
          "mixed-order matrix block readback");
    check(pairs[1] == 6 && pairs[3] == 7 && pairs[5] == 8, "runtime array member readback");
    glDeleteBuffers(2, buffers);
    glUseProgram(0);
    glDeleteProgram(program);
    glDeleteShader(object);
}

static void dispatchNestedOrder(int version, bool arguments) {
    const std::string name = arguments ? "-nested-arguments.comp" : "-nested-order.comp";
    GLuint object = shader(GL_COMPUTE_SHADER, std::to_string(version) + name);
    GLuint program = glCreateProgram();
    glAttachShader(program, object);
    link(program);
    glUseProgram(program);

    // The second Part begins at byte 48 in columns and byte 160 in rows.
    float source[56] = {};
    source[(48 + 16 + 4) / 4] = 13;
    source[(48 + 32) / 4] = 21;
    source[(160 + 16 + 4) / 4] = 34;
    source[(160 + 48) / 4] = 55;
    GLuint buffers[2];
    glGenBuffers(2, buffers);
    glBindBuffer(GL_UNIFORM_BUFFER, buffers[0]);
    glBufferData(GL_UNIFORM_BUFFER, sizeof(source), source, GL_STATIC_DRAW);
    glBindBufferBase(GL_UNIFORM_BUFFER, 0, buffers[0]);
    glBindBuffer(GL_SHADER_STORAGE_BUFFER, buffers[1]);
    glBufferData(GL_SHADER_STORAGE_BUFFER, 176, nullptr, GL_DYNAMIC_READ);
    glBindBufferBase(GL_SHADER_STORAGE_BUFFER, 1, buffers[1]);
    glDispatchCompute(1, 1, 1);
    glMemoryBarrier(GL_BUFFER_UPDATE_BARRIER_BIT);

    GLuint count;
    float columns[12], rows[8];
    glGetBufferSubData(GL_SHADER_STORAGE_BUFFER, 0, sizeof(count), &count);
    glGetBufferSubData(GL_SHADER_STORAGE_BUFFER, 64, sizeof(columns), columns);
    glGetBufferSubData(GL_SHADER_STORAGE_BUFFER, 144, sizeof(rows), rows);
    check(count == (arguments ? 56u : 55u) && columns[2] == 21 && columns[5] == 34 &&
          columns[8] == 55 && rows[3] == 13 && rows[6] == (arguments ? 42 : 21), name);
    glDeleteBuffers(2, buffers);
    glUseProgram(0);
    glDeleteProgram(program);
    glDeleteShader(object);
}

static void dispatchStorageInstances(int version) {
    GLuint object = shader(GL_COMPUTE_SHADER, std::to_string(version) + "-storage-instances.comp");
    GLuint program = glCreateProgram();
    glAttachShader(program, object);
    link(program);
    glUseProgram(program);

    // Both instances have a header, followed by two or four words in the bound range.
    GLuint buffers[3], first[] = {11, 0, 0}, second[] = {23, 0, 0, 0, 0}, results[7] = {};
    GLuint *words[] = {first, second, results};
    const GLsizeiptr sizes[] = {sizeof(first), sizeof(second), sizeof(results)};
    glGenBuffers(3, buffers);
    for (GLuint slot = 0; slot < 3; ++slot) {
        glBindBuffer(GL_SHADER_STORAGE_BUFFER, buffers[slot]);
        glBufferData(GL_SHADER_STORAGE_BUFFER, sizes[slot], words[slot], GL_DYNAMIC_READ);
        glBindBufferBase(GL_SHADER_STORAGE_BUFFER, slot, buffers[slot]);
    }
    // banks[1][0] selects the third range in the second table.
    GLuint banks[4];
    glGenBuffers(4, banks);
    for (GLuint element = 0; element < 4; ++element) {
        GLuint tag = 41 + element;
        glBindBuffer(GL_SHADER_STORAGE_BUFFER, banks[element]);
        glBufferData(GL_SHADER_STORAGE_BUFFER, sizeof(tag), &tag, GL_STATIC_DRAW);
        glBindBufferBase(GL_SHADER_STORAGE_BUFFER, 3 + element, banks[element]);
    }

    glDispatchCompute(1, 1, 1);
    glMemoryBarrier(GL_BUFFER_UPDATE_BARRIER_BIT);
    for (GLuint slot = 0; slot < 3; ++slot) {
        glBindBuffer(GL_SHADER_STORAGE_BUFFER, buffers[slot]);
        glGetBufferSubData(GL_SHADER_STORAGE_BUFFER, 0, sizes[slot], words[slot]);
    }
    check(results[0] == 2 && results[1] == 4 && results[2] == 2, "storage block instance lengths");
    check(results[3] == 23 && results[4] == 2 && first[0] == 13 && second[0] == 31 && second[4] == 11,
          "indexed storage block writes, atomic and inout: previous=" + std::to_string(results[3]) +
          ", index=" + std::to_string(results[4]) + ", first=" + std::to_string(first[0]) +
          ", second=" + std::to_string(second[0]) + ", tail=" + std::to_string(second[4]));
    check(results[5] == 43 && results[6] == 4, "multidimensional storage block binding order");
    glDeleteBuffers(4, banks);
    glDeleteBuffers(3, buffers);
    glUseProgram(0);
    glDeleteProgram(program);
    glDeleteShader(object);
}

template<class Fixture> static void dispatchReadback(int version, const std::string& kernel) {
    const auto name = std::to_string(version) + "-" + kernel + ".comp";
    GLuint object = shader(GL_COMPUTE_SHADER, name);
    GLuint program = glCreateProgram();
    glAttachShader(program, object);
    link(program);

    Fixture data;
    GLuint buffer;
    glGenBuffers(1, &buffer);
    glBindBuffer(GL_SHADER_STORAGE_BUFFER, buffer);
    glBufferData(GL_SHADER_STORAGE_BUFFER, sizeof(data.rows), data.rows.data(), GL_DYNAMIC_READ);
    glBindBufferBase(GL_SHADER_STORAGE_BUFFER, 0, buffer);
    glDispatchCompute(data.rows.size(), 1, 1);
    glMemoryBarrier(GL_BUFFER_UPDATE_BARRIER_BIT);
    glGetBufferSubData(GL_SHADER_STORAGE_BUFFER, 0, sizeof(data.rows), data.rows.data());
    data.check(name);

    glDeleteBuffers(1, &buffer);
    glUseProgram(0);
    glDeleteProgram(program);
    glDeleteShader(object);
}

static void dispatchWide(int version) {
    GLuint object = shader(GL_COMPUTE_SHADER, std::to_string(version) + "-wide.comp");
    GLuint program = glCreateProgram();
    glAttachShader(program, object);
    link(program);

    // The second u64vec3 begins at byte 64, its y component at byte 72.
    uint64_t params[12] = {};
    params[9] = UINT64_C(1) << 40;
    GLuint buffers[3];
    glGenBuffers(3, buffers);
    glBindBuffer(GL_UNIFORM_BUFFER, buffers[0]);
    glBufferData(GL_UNIFORM_BUFFER, sizeof(params), params, GL_STATIC_DRAW);
    glBindBufferBase(GL_UNIFORM_BUFFER, 0, buffers[0]);
    for (GLuint slot = 1; slot <= 2; ++slot) {
        glBindBuffer(GL_SHADER_STORAGE_BUFFER, buffers[slot]);
        glBufferData(GL_SHADER_STORAGE_BUFFER, 2 * sizeof(uint64_t), nullptr, GL_DYNAMIC_READ);
        glBindBufferBase(GL_SHADER_STORAGE_BUFFER, slot, buffers[slot]);
    }

    glDispatchCompute(1, 1, 1);
    glMemoryBarrier(GL_BUFFER_UPDATE_BARRIER_BIT);
    uint64_t words[2];
    int64_t signedWords[2];
    glBindBuffer(GL_SHADER_STORAGE_BUFFER, buffers[1]);
    glGetBufferSubData(GL_SHADER_STORAGE_BUFFER, 0, sizeof(words), words);
    glBindBuffer(GL_SHADER_STORAGE_BUFFER, buffers[2]);
    glGetBufferSubData(GL_SHADER_STORAGE_BUFFER, 0, sizeof(signedWords), signedWords);
    check(words[0] == 261 && words[1] == 1, "64-bit unsigned values or UBO layout");
    check(signedWords[0] == INT64_C(-2147483649) && signedWords[1] == 257, "64-bit signed values and remainder");

    glDeleteBuffers(3, buffers);
    glUseProgram(0);
    glDeleteProgram(program);
    glDeleteShader(object);
}

static void dispatchRelational(int version) {
    GLuint object = shader(GL_COMPUTE_SHADER, std::to_string(version) + "-relational.comp");
    GLuint program = glCreateProgram();
    glAttachShader(program, object);
    link(program);

    uint32_t values[36] = {1, 4, 7, 10, 2, 4, 5, 6};
    GLuint buffer;
    glGenBuffers(1, &buffer);
    glBindBuffer(GL_SHADER_STORAGE_BUFFER, buffer);
    glBufferData(GL_SHADER_STORAGE_BUFFER, sizeof(values), values, GL_DYNAMIC_READ);
    // The bound range holds eight vectors. The allocation has space for nine.
    glBindBufferRange(GL_SHADER_STORAGE_BUFFER, 0, buffer, 0, 8 * 4 * sizeof(uint32_t));
    glDispatchCompute(1, 1, 1);
    glMemoryBarrier(GL_BUFFER_UPDATE_BARRIER_BIT);
    glGetBufferSubData(GL_SHADER_STORAGE_BUFFER, 0, sizeof(values), values);
    const uint32_t maximum[] = {2, 4, 7, 10};
    const uint32_t lengths[] = {8, 2, 2, 5};
    check(std::equal(std::begin(maximum), std::end(maximum), values + 8), "vector comparison and integer mix");
    check(values[12] == 0 && values[13] == 0 && values[14] == 0 && values[15] == 0, "boolean vector mix");
    check(values[20] == 0 && values[21] == 0 && values[22] == 1 && values[23] == 1, "signed greaterThan");
    check(values[24] == 1, "scalar boolean selector");
    check(values[25] == 3 && values[26] == 28 && values[27] == 23, "nested array return, inout copy and lengths");
    check(std::equal(std::begin(lengths), std::end(lengths), values + 28), "runtime, fixed, matrix and specialized lengths");
    glDeleteBuffers(1, &buffer);
    glDeleteProgram(program);
    glDeleteShader(object);
}

static void dispatchDefaultUniforms(int version) {
    GLuint object = shader(GL_COMPUTE_SHADER, std::to_string(version) + "-default-uniforms.comp");
    GLuint program = glCreateProgram();
    glAttachShader(program, object);
    link(program);
    glUseProgram(program);
    glUniform1f(5, 2.0f);
    glUniform4f(6, 5.0f, 0.0f, 0.0f, 0.0f);

    uint32_t value = 0;
    GLuint buffer;
    glGenBuffers(1, &buffer);
    glBindBuffer(GL_SHADER_STORAGE_BUFFER, buffer);
    glBufferData(GL_SHADER_STORAGE_BUFFER, sizeof(value), &value, GL_DYNAMIC_READ);
    glBindBufferBase(GL_SHADER_STORAGE_BUFFER, 0, buffer);
    glDispatchCompute(1, 1, 1);
    glMemoryBarrier(GL_BUFFER_UPDATE_BARRIER_BIT);
    glGetBufferSubData(GL_SHADER_STORAGE_BUFFER, 0, sizeof(value), &value);
    check(value == 21, "struct array uniform locations and default initializer");
    glDeleteProgram(program);
    glDeleteShader(object);

    object = shader(GL_COMPUTE_SHADER, std::to_string(version) + "-subroutines.comp");
    program = glCreateProgram();
    glAttachShader(program, object);
    link(program);
    glUseProgram(program);
    check(glGetSubroutineUniformLocation(program, GL_COMPUTE_SHADER, "gusl_sub_transform[0]") == 0, "subroutine uniform lookup");
    GLuint indices[] = {glGetSubroutineIndex(program, GL_COMPUTE_SHADER, "gusl_sub_increment"),
                        glGetSubroutineIndex(program, GL_COMPUTE_SHADER, "gusl_sub_twice")};
    check(indices[0] != GL_INVALID_INDEX && indices[1] == 2, "subroutine implementation lookup");
    glUniformSubroutinesuiv(GL_COMPUTE_SHADER, 2, indices);
    glDispatchCompute(1, 1, 1);
    glMemoryBarrier(GL_BUFFER_UPDATE_BARRIER_BIT);
    glGetBufferSubData(GL_SHADER_STORAGE_BUFFER, 0, sizeof(value), &value);
    check(value == 43, "host-selected subroutine dispatch");
    glDeleteBuffers(1, &buffer);
    glDeleteProgram(program);
    glDeleteShader(object);
}

static void dispatchCounters(int version) {
    GLuint object = shader(GL_COMPUTE_SHADER, std::to_string(version) + "-counters.comp");
    GLuint program = glCreateProgram();
    glAttachShader(program, object);
    link(program);

    uint32_t counters[] = {99, 7, 11, UINT32_MAX};
    uint32_t observed[13] = {};
    GLuint buffers[2];
    glGenBuffers(2, buffers);
    glBindBuffer(GL_ATOMIC_COUNTER_BUFFER, buffers[0]);
    glBufferData(GL_ATOMIC_COUNTER_BUFFER, sizeof(counters), counters, GL_DYNAMIC_READ);
    glBindBufferBase(GL_ATOMIC_COUNTER_BUFFER, 0, buffers[0]);
    glBindBuffer(GL_SHADER_STORAGE_BUFFER, buffers[1]);
    glBufferData(GL_SHADER_STORAGE_BUFFER, sizeof(observed), observed, GL_DYNAMIC_READ);
    glBindBufferBase(GL_SHADER_STORAGE_BUFFER, 0, buffers[1]);
    glDispatchCompute(1, 1, 1);
    glMemoryBarrier(GL_BUFFER_UPDATE_BARRIER_BIT);
    glGetBufferSubData(GL_ATOMIC_COUNTER_BUFFER, 0, sizeof(counters), counters);
    glGetBufferSubData(GL_SHADER_STORAGE_BUFFER, 0, sizeof(observed), observed);
    const uint32_t expected[] = {7, 7, 7, 11, 9, 6, 9, 1, 9, 14, 3, UINT32_MAX, 42};
    check(std::equal(std::begin(expected), std::end(expected), observed), "atomic counter return values");
    check(counters[0] == 99 && counters[1] == 42 && counters[2] == 11 && counters[3] == 0,
          "atomic counter offsets and wraparound");
    glDeleteBuffers(2, buffers);
    glDeleteProgram(program);
    glDeleteShader(object);
}

static void captureVertices(int version) {
    GLuint object = shader(GL_VERTEX_SHADER, std::to_string(version) + "-feedback.vert");
    GLuint program = glCreateProgram();
    glAttachShader(program, object);
    link(program);

    uint32_t ids[3] = {99, 99, 99};
    float records[18];
    std::fill(std::begin(records), std::end(records), -1.0f);
    GLuint buffers[2];
    glGenBuffers(2, buffers);
    glBindBuffer(GL_TRANSFORM_FEEDBACK_BUFFER, buffers[0]);
    glBufferData(GL_TRANSFORM_FEEDBACK_BUFFER, sizeof(ids), ids, GL_DYNAMIC_READ);
    glBindBufferBase(GL_TRANSFORM_FEEDBACK_BUFFER, 0, buffers[0]);
    glBindBuffer(GL_TRANSFORM_FEEDBACK_BUFFER, buffers[1]);
    glBufferData(GL_TRANSFORM_FEEDBACK_BUFFER, sizeof(records), records, GL_DYNAMIC_READ);
    glBindBufferBase(GL_TRANSFORM_FEEDBACK_BUFFER, 1, buffers[1]);
    glEnable(GL_RASTERIZER_DISCARD);
    glBeginTransformFeedback(GL_POINTS);
    glDrawArrays(GL_POINTS, 0, 3);
    glEndTransformFeedback();
    glDisable(GL_RASTERIZER_DISCARD);
    glGetBufferSubData(GL_TRANSFORM_FEEDBACK_BUFFER, 0, sizeof(records), records);
    glBindBuffer(GL_TRANSFORM_FEEDBACK_BUFFER, buffers[0]);
    glGetBufferSubData(GL_TRANSFORM_FEEDBACK_BUFFER, 0, sizeof(ids), ids);
    for (unsigned index = 0; index < 3; ++index) {
        const float* record = records + index * 6;
        check(ids[index] == index && record[1] == index && record[2] == index + 10 && record[3] == index + 20,
              "transform feedback captured fields");
        check(record[0] == -1 && record[4] == -1 && record[5] == -1, "transform feedback padding");
    }
    glDeleteBuffers(2, buffers);
    glDeleteProgram(program);
    glDeleteShader(object);
}

static void dispatchDecompose(int version) {
    GLuint object = shader(GL_COMPUTE_SHADER, std::to_string(version) + "-decompose.comp");
    GLuint program = glCreateProgram();
    glAttachShader(program, object);
    link(program);

    uint32_t words[24] = {UINT32_MAX, 5, 2, UINT32_MAX};
    int32_t exponent = 0;
    GLuint buffers[2];
    glGenBuffers(2, buffers);
    glBindBuffer(GL_SHADER_STORAGE_BUFFER, buffers[0]);
    glBufferData(GL_SHADER_STORAGE_BUFFER, sizeof(words), words, GL_DYNAMIC_READ);
    glBindBufferBase(GL_SHADER_STORAGE_BUFFER, 0, buffers[0]);
    glBindBuffer(GL_SHADER_STORAGE_BUFFER, buffers[1]);
    glBufferData(GL_SHADER_STORAGE_BUFFER, sizeof(exponent), &exponent, GL_DYNAMIC_READ);
    glBindBufferBase(GL_SHADER_STORAGE_BUFFER, 1, buffers[1]);
    glDispatchCompute(1, 1, 1);
    glMemoryBarrier(GL_BUFFER_UPDATE_BARRIER_BIT);
    glGetBufferSubData(GL_SHADER_STORAGE_BUFFER, 0, sizeof(exponent), &exponent);
    glBindBuffer(GL_SHADER_STORAGE_BUFFER, buffers[0]);
    glGetBufferSubData(GL_SHADER_STORAGE_BUFFER, 0, sizeof(words), words);
    const uint32_t expected[] = {
        1,4,0xfffffffeu,0xfffffffbu, 1,4,0xfffffffdu,6, 1,1,0,1,
        UINT32_MAX,UINT32_MAX,0xfffffffeu,0xfffffffbu, 0x3f000000u,0xbf400000u,0xbf800000u,0x3f000000u
    };
    for (unsigned index = 0; index < sizeof(expected)/sizeof(*expected); ++index) {
        check(words[index+4] == expected[index], "extended arithmetic readback at word " + std::to_string(index+4));
    }
    check(exponent == 3, "frexp exponent in writeonly storage");
    glDeleteBuffers(2, buffers);
    glUseProgram(0);
    glDeleteProgram(program);
    glDeleteShader(object);
}

static void dispatchImages(int version) {
    GLuint program = glCreateProgram();
    GLuint object = shader(GL_COMPUTE_SHADER, std::to_string(version) + "-resources.comp");
    glAttachShader(program, object);
    link(program);
    std::ifstream mapping(std::to_string(version) + "-resources.txt");
    std::string blockName, sourceName, destinationName;
    int bytes, weight, basis, bias, color;
    check(bool(mapping >> blockName >> sourceName >> destinationName >> bytes >> weight >> basis >> bias >> color), "uniform reflection");
    GLuint block = glGetUniformBlockIndex(program, blockName.c_str());
    check(block != GL_INVALID_INDEX, blockName);
    std::vector<float> words(bytes / sizeof(float));
    words.at(weight / 4) = 2;
    words.at(basis / 4) = 3;
    words.at(bias / 4) = 4;
    words.at(color / 4) = 5;
    GLuint buffer;
    glGenBuffers(1, &buffer);
    glBindBuffer(GL_UNIFORM_BUFFER, buffer);
    glBufferData(GL_UNIFORM_BUFFER, bytes, words.data(), GL_STATIC_DRAW);
    glUniformBlockBinding(program, block, 2);
    glBindBufferBase(GL_UNIFORM_BUFFER, 2, buffer);

    GLuint images[2];
    glGenTextures(2, images);
    const float input[4] = {1, 2, 3, 4};
    for (int index = 0; index < 2; ++index) {
        glBindTexture(GL_TEXTURE_2D, images[index]);
        glTexStorage2D(GL_TEXTURE_2D, 1, GL_RGBA32F, 1, 1);
        if (index == 0) glTexSubImage2D(GL_TEXTURE_2D, 0, 0, 0, 1, 1, GL_RGBA, GL_FLOAT, input);
        glBindImageTexture(index, images[index], 0, GL_FALSE, 0, index ? GL_WRITE_ONLY : GL_READ_ONLY, GL_RGBA32F);
        GLint location = glGetUniformLocation(program, (index ? destinationName : sourceName).c_str());
        check(location >= 0, "image uniform");
        glUniform1i(location, index);
    }
    glDispatchCompute(1, 1, 1);
    glMemoryBarrier(GL_TEXTURE_UPDATE_BARRIER_BIT);
    float result[4];
    glGetTexImage(GL_TEXTURE_2D, 0, GL_RGBA, GL_FLOAT, result);
    check(result[0] == 6 && result[1] == 2 && result[2] == 3 && result[3] == 13, "image and uniform block readback");
    glDeleteBuffers(1, &buffer);
    glDeleteTextures(2, images);
    glUseProgram(0);
    glDeleteProgram(program);
    glDeleteShader(object);
}

static void dispatchGroupVote() {
    GLuint object = shader(GL_COMPUTE_SHADER, "460-group-vote.comp");
    GLuint program = glCreateProgram();
    glAttachShader(program, object);
    link(program);

    // The lower row receives the exchanged value, the upper row the previous texel.
    float pixels[16] = {};
    for (int lane = 0; lane < 8; ++lane) pixels[lane] = float(lane) - 3.5f;
    GLuint image;
    glGenTextures(1, &image);
    glBindTexture(GL_TEXTURE_2D, image);
    glTexStorage2D(GL_TEXTURE_2D, 1, GL_R32F, 8, 2);
    glTexSubImage2D(GL_TEXTURE_2D, 0, 0, 0, 8, 2, GL_RED, GL_FLOAT, pixels);
    glBindImageTexture(0, image, 0, GL_FALSE, 0, GL_READ_WRITE, GL_R32F);
    glDispatchCompute(1, 1, 1);
    glMemoryBarrier(GL_TEXTURE_UPDATE_BARRIER_BIT);
    glGetTexImage(GL_TEXTURE_2D, 0, GL_RED, GL_FLOAT, pixels);
    for (int lane = 0; lane < 8; ++lane) {
        check(pixels[lane] == 2.5f, "r32f exchange");
        check(pixels[8 + lane] == float(lane) - 3.5f, "group vote and previous r32f texel");
    }

    glDeleteTextures(1, &image);
    glUseProgram(0);
    glDeleteProgram(program);
    glDeleteShader(object);
}

static void dispatch(int version, unsigned lanes) {
    std::string name = std::to_string(version) + "-workgroup.comp";
    GLuint object = shader(GL_COMPUTE_SHADER, name, lanes == 4 ? "" : "#define GUSL_SPEC_0 2u\n");
    GLuint program = glCreateProgram();
    glAttachShader(program, object);
    link(program);
    GLint group[3];
    glGetProgramiv(program, GL_COMPUTE_WORK_GROUP_SIZE, group);
    check(group[0] == int(lanes), "specialized workgroup size");
    GLuint buffer;
    glGenBuffers(1, &buffer);
    glBindBuffer(GL_SHADER_STORAGE_BUFFER, buffer);
    struct Cell { GLuint value, padding[3]; };
    Cell cells[8];
    for (unsigned i = 0; i < 8; ++i) cells[i] = {i, {111, 222, 333}};
    glBufferData(GL_SHADER_STORAGE_BUFFER, sizeof(cells), cells, GL_DYNAMIC_COPY);
    glBindBufferBase(GL_SHADER_STORAGE_BUFFER, 0, buffer);
    glUniform1ui(glGetUniformLocation(program, "gusl_kernel_push_addend"), 10);
    glDispatchCompute(8 / lanes, 1, 1);
    glMemoryBarrier(GL_BUFFER_UPDATE_BARRIER_BIT);
    glGetBufferSubData(GL_SHADER_STORAGE_BUFFER, 0, sizeof(cells), cells);
    for (unsigned i = 0; i < 8; ++i) {
        unsigned lane = i % lanes;
        unsigned source = i - lane + lanes - 1 - lane;
        check(cells[i].value == (lane ? (source + 17) / 2 : 0), name + " readback");
        check(cells[i].padding[0] == 111 && cells[i].padding[2] == 333, "std430 array stride");
    }
    glDeleteBuffers(1, &buffer);
    glUseProgram(0);
    glDeleteProgram(program);
    glDeleteShader(object);
}

static void drawCompatibility(int version) {
    std::string prefix = std::to_string(version) + "-compatibility.";
    GLuint program = glCreateProgram();
    GLuint vertex = shader(GL_VERTEX_SHADER, prefix + "vert");
    GLuint fragment = shader(GL_FRAGMENT_SHADER, prefix + "frag");
    glAttachShader(program, vertex);
    glAttachShader(program, fragment);
    link(program);

    const GLfloat material[] = {0.5f, 0.25f, 1.0f, 1.0f};
    glMaterialfv(GL_FRONT, GL_DIFFUSE, material);
    glColor4f(0.5f, 1.0f, 0.75f, 1.0f);
    glViewport(0, 0, 1, 1);
    glBegin(GL_TRIANGLES);
    glVertex2f(-1, -1);
    glVertex2f(3, -1);
    glVertex2f(-1, 3);
    glEnd();
    GLubyte pixel[4] = {};
    glReadPixels(0, 0, 1, 1, GL_RGBA, GL_UNSIGNED_BYTE, pixel);
    check(std::abs(pixel[0]-64)<=1 && std::abs(pixel[1]-64)<=1 && std::abs(pixel[2]-191)<=1,
          "fixed-function material and vertex color at GLSL " + std::to_string(version));
    check(glGetError()==GL_NO_ERROR, "compatibility draw");
    glUseProgram(0);
    glDeleteProgram(program);
    glDeleteShader(vertex);
    glDeleteShader(fragment);
}

int main() {
    try {
        EGLDisplay display = eglGetDisplay(EGL_DEFAULT_DISPLAY);
        check(eglInitialize(display, nullptr, nullptr), "eglInitialize");
        check(eglBindAPI(EGL_OPENGL_API), "eglBindAPI");
        const EGLint request[] = {EGL_SURFACE_TYPE,EGL_PBUFFER_BIT,EGL_RENDERABLE_TYPE,EGL_OPENGL_BIT,
            EGL_RED_SIZE,8,EGL_GREEN_SIZE,8,EGL_BLUE_SIZE,8,EGL_ALPHA_SIZE,8,EGL_NONE};
        EGLConfig config;
        EGLint count;
        check(eglChooseConfig(display,request,&config,1,&count) && count == 1, "eglChooseConfig");
        const EGLint size[] = {EGL_WIDTH,1,EGL_HEIGHT,1,EGL_NONE};
        EGLSurface surface = eglCreatePbufferSurface(display,config,size);
        EGLContext context = eglCreateContext(display,config,EGL_NO_CONTEXT,nullptr);
        check(eglMakeCurrent(display,surface,surface,context), "eglMakeCurrent");
        int major, minor;
        const char* language = reinterpret_cast<const char*>(glGetString(GL_SHADING_LANGUAGE_VERSION));
        check(language && std::sscanf(language,"%d.%d",&major,&minor)==2, "desktop GLSL version");
        int supported = major * 100 + minor;
        check(supported >= 140, "GLSL 1.40 required");
        std::printf("OpenGL %s, GLSL %s\n", glGetString(GL_RENDERER), language);
        GLuint vao, vertices;
        glGenVertexArrays(1,&vao);
        glBindVertexArray(vao);
        glGenBuffers(1,&vertices);
        glBindBuffer(GL_ARRAY_BUFFER,vertices);
        const GLfloat positions[] = {-1,-1, 3,-1, -1,3};
        glBufferData(GL_ARRAY_BUFFER,sizeof(positions),positions,GL_STATIC_DRAW);
        glEnableVertexAttribArray(0);
        glVertexAttribPointer(0,2,GL_FLOAT,GL_FALSE,0,nullptr);
        glVertexAttrib3f(1,0.5f,1,0);
        glViewport(0,0,1,1);
        GLint extensionCount;
        glGetIntegerv(GL_NUM_EXTENSIONS, &extensionCount);
        bool wideIntegers = false;
        bool extendedCounters = false;
        for (GLint index = 0; index < extensionCount; ++index) {
            std::string extension(reinterpret_cast<const char*>(glGetStringi(GL_EXTENSIONS, index)));
            if (extension == "GL_ARB_gpu_shader_int64") wideIntegers = true;
            if (extension == "GL_ARB_shader_atomic_counter_ops") extendedCounters = true;
        }
        for (int version : {430,440,450,460}) {
            if (version > supported) continue;
            dispatchReadback<SignedArithmetic<int32_t>>(version, "signed32");
            dispatchReadback<SignedArithmetic<int32_t>>(version, "signed32-ssa");
            if (wideIntegers) dispatchReadback<SignedArithmetic<int64_t>>(version, "signed64");
            std::printf("GLSL %d signed division and remainder passed (%s)\n", version, wideIntegers ? "32/64-bit" : "32-bit");
            dispatchReadback<IRSwap>(version, "swap-direct");
            dispatchReadback<IRSwap>(version, "swap-ssa");
            dispatchReadback<IRSwap>(version, "module-swap-direct");
            dispatchReadback<IRSwap>(version, "module-swap-ssa");
            std::printf("GLSL %d direct and SSA swap readbacks passed\n", version);
        }
        for (int version : {140,150,330,400,410,420,430,440,450,460}) {
            if (version > supported) continue;
            draw(version);
            drawControl(version);
            drawParams(version, false);
            drawParams(version, true);
            if (supported >= 330) drawTextured(version);
            if (version >= 430) {
                if (version >= 460 || extendedCounters) dispatchCounters(version);
                dispatchRelational(version);
                dispatchBlockLayout(version);
                dispatchNestedOrder(version, false);
                dispatchNestedOrder(version, true);
                dispatchStorageInstances(version);
                dispatchDefaultUniforms(version);
                if (wideIntegers) dispatchWide(version);
                dispatchImages(version);
                dispatchDecompose(version);
                dispatch(version,4);
                dispatch(version,2);
            }
            if (version >= 440) captureVertices(version);
            if (version == 460) dispatchGroupVote();
            check(glGetError()==GL_NO_ERROR, "OpenGL error");
            std::printf("GLSL %d readback passed\n",version);
        }
        glDeleteBuffers(1,&vertices);
        if (wideIntegers && supported >= 430) std::puts("64-bit integer and uniform layout readback passed");
        glDeleteVertexArrays(1,&vao);
        eglMakeCurrent(display,EGL_NO_SURFACE,EGL_NO_SURFACE,EGL_NO_CONTEXT);
        eglDestroyContext(display,context);
        const EGLint compatibility[] = {EGL_CONTEXT_MAJOR_VERSION,3,EGL_CONTEXT_MINOR_VERSION,2,
            EGL_CONTEXT_OPENGL_PROFILE_MASK,EGL_CONTEXT_OPENGL_COMPATIBILITY_PROFILE_BIT,EGL_NONE};
        context = eglCreateContext(display,config,EGL_NO_CONTEXT,compatibility);
        if (context != EGL_NO_CONTEXT) {
            check(eglMakeCurrent(display,surface,surface,context), "compatibility context");
            language = reinterpret_cast<const char*>(glGetString(GL_SHADING_LANGUAGE_VERSION));
            check(language && std::sscanf(language,"%d.%d",&major,&minor)==2, "compatibility GLSL version");
            for (int version : {140,150,330,400,410,420,430,440,450,460}) {
                if (version <= major * 100 + minor) drawCompatibility(version);
            }
            std::printf("OpenGL compatibility readback passed through GLSL %s\n",language);
            eglMakeCurrent(display,EGL_NO_SURFACE,EGL_NO_SURFACE,EGL_NO_CONTEXT);
            eglDestroyContext(display,context);
        } else {
            std::puts("OpenGL compatibility readback skipped (driver has no compatibility context)");
        }
        eglDestroySurface(display,surface);
        eglTerminate(display);
    } catch (const std::exception& e) {
        std::fprintf(stderr,"%s\n",e.what());
        return 1;
    }
}
