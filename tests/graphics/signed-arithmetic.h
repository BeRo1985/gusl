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

#pragma once

#include <array>
#include <cstdint>
#include <limits>
#include <stdexcept>
#include <string>

// Each invocation reads two input vectors and writes five result vectors to its own buffer range.
template<class T> struct SignedArithmetic {
    static constexpr T minimum = std::numeric_limits<T>::min();
    static constexpr T maximum = std::numeric_limits<T>::max();
    using Row = std::array<T, 14>;
    std::array<Row, 5> rows{{
        {{-7, minimum, 3, -1}},
        {{minimum, -8, -1, -3}},
        {{13, 7, 0, 0}},
        {{maximum, minimum + 1, -3, 5}},
        {{minimum, 0, 1, -1}}
    }};

    SignedArithmetic() {
        for (auto& row : rows)
            for (size_t element = 4; element < row.size(); ++element) row[element] = 123;
    }

    static T quotient(T a, T b) {
        if (b == 0) return 0;
        if (a == minimum && b == -1) return minimum;
        return a / b;
    }

    static T remainder(T a, T b) {
        return b == 0 || b == -1 ? 0 : a % b;
    }

    void check(const std::string& shader) const {
        const SignedArithmetic inputs;
        for (size_t index = 0; index < rows.size(); ++index) {
            const auto& input = inputs.rows[index];
            T ax = input[0], ay = input[1], bx = input[2], by = input[3];
            const Row expected{{ax, ay, bx, by, remainder(ax, bx), remainder(ay, by),
                                quotient(ax, bx), quotient(ay, by), remainder(ax, bx), quotient(ay, by),
                                remainder(ax, 3), quotient(ay, -1), remainder(ay, by), quotient(ax, bx)}};
            for (size_t element = 0; element < expected.size(); ++element) {
                if (rows[index][element] != expected[element])
                    throw std::runtime_error(shader + " row " + std::to_string(index) + " element " +
                                             std::to_string(element) + ": got " + std::to_string(rows[index][element]) +
                                             ", expected " + std::to_string(expected[element]));
            }
        }
    }
};
