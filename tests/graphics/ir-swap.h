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
#include <stdexcept>
#include <string>

struct IRSwap {
    using Row = std::array<uint32_t, 4>;
    std::array<Row, 8> rows{};

    IRSwap() {
        for (size_t lane = 0; lane < rows.size(); ++lane)
            for (size_t word = 0; word < rows[lane].size(); ++word)
                rows[lane][word] = 100 * lane + 10 * word + 1;
    }

    void check(const std::string& shader) const {
        const IRSwap input;
        for (size_t lane = 0; lane < rows.size(); ++lane) {
            for (size_t word = 0; word < rows[lane].size(); ++word) {
                const auto source = (lane % 2) ? word ^ 2u : word;
                const auto add = lane < 2 ? (word < 2 ? 1u : 0u) : (word < 2 ? 0u : 3u);
                const auto expected = input.rows[lane][source] + add;
                if (rows[lane][word] != expected)
                    throw std::runtime_error(shader + " lane " + std::to_string(lane) + " word " +
                        std::to_string(word) + ": got " + std::to_string(rows[lane][word]) +
                        ", expected " + std::to_string(expected));
            }
        }
    }
};
