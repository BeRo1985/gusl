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

// Executes every optimized module with the same host layout and two workgroup specializations.
#include <vulkan/vulkan.hpp>
#include <cstdio>
#include <fstream>
#include <stdexcept>
#include <string>
#include <vector>

static std::vector<uint32_t> readModule(const std::string& path) {
    std::ifstream file(path, std::ios::binary | std::ios::ate);
    const auto size = file.tellg();
    if (size <= 0 || size % 4) throw std::runtime_error(path);
    std::vector<uint32_t> words(static_cast<size_t>(size) / 4);
    file.seekg(0);
    if (!file.read(reinterpret_cast<char*>(words.data()), size)) throw std::runtime_error(path);
    return words;
}

static void test(vk::PhysicalDevice physical, uint32_t family, const std::string& dir) {
    constexpr uint32_t count = 8, bias = 13;
    constexpr auto bytes = count * sizeof(uint32_t);
    const auto stage = vk::ShaderStageFlagBits::eCompute;
    const auto storage = vk::DescriptorType::eStorageBuffer;
    const float priority = 1.0f;
    const vk::DeviceQueueCreateInfo queueInfo({}, family, 1, &priority);
    auto device = physical.createDeviceUnique(vk::DeviceCreateInfo({}, queueInfo));
    auto queue = device->getQueue(family, 0);

    // All configurations use the same buffer, binding, push range and specialization ID.
    vk::UniqueDeviceMemory memory;
    auto buffer = device->createBufferUnique({{}, bytes, vk::BufferUsageFlagBits::eStorageBuffer});
    const auto requirements = device->getBufferMemoryRequirements(*buffer);
    const auto properties = physical.getMemoryProperties();
    const auto flags = vk::MemoryPropertyFlagBits::eHostVisible | vk::MemoryPropertyFlagBits::eHostCoherent;
    uint32_t type = 0;
    while (type < properties.memoryTypeCount &&
           (!(requirements.memoryTypeBits & (1u << type)) || (properties.memoryTypes[type].propertyFlags & flags) != flags))
        ++type;
    if (type == properties.memoryTypeCount) throw std::runtime_error("No host-coherent storage buffer memory");
    memory = device->allocateMemoryUnique({requirements.size, type});
    device->bindBufferMemory(*buffer, *memory, 0);
    auto* data = static_cast<uint32_t*>(device->mapMemory(*memory, 0, bytes));
    const vk::DescriptorSetLayoutBinding binding(0, storage, 1, stage);
    auto descriptors = device->createDescriptorSetLayoutUnique({{}, binding});
    const vk::PushConstantRange range(stage, 0, sizeof(bias));
    auto layout = device->createPipelineLayoutUnique({{}, *descriptors, range});
    const vk::DescriptorPoolSize poolSize(storage, 1);
    auto pool = device->createDescriptorPoolUnique({{}, 1, poolSize});
    const auto set = device->allocateDescriptorSets({*pool, *descriptors}).front();
    const vk::DescriptorBufferInfo bufferInfo(*buffer, 0, bytes);
    device->updateDescriptorSets(vk::WriteDescriptorSet(set, 0, 0, 1, storage, nullptr, &bufferInfo), {});
    auto commands = device->createCommandPoolUnique({vk::CommandPoolCreateFlagBits::eResetCommandBuffer, family});
    auto cmd = device->allocateCommandBuffers({*commands, vk::CommandBufferLevel::ePrimary, 1}).front();

    for (unsigned mode = 0; mode < 8; ++mode) {
        const auto words = readModule(dir + "/" + std::to_string(mode) + ".spv");
        auto module = device->createShaderModuleUnique({{}, words.size() * sizeof(uint32_t), words.data()});
        for (const uint32_t lanes : {2u, 4u}) {
            const vk::SpecializationMapEntry entry(0, 0, sizeof(lanes));
            const vk::SpecializationInfo spec(1, &entry, sizeof(lanes), &lanes);
            const vk::PipelineShaderStageCreateInfo shader({}, stage, *module, "main", lanes == 2 ? nullptr : &spec);
            auto pipeline = device->createComputePipelineUnique({}, {{}, shader, *layout}).value;
            for (unsigned i = 0; i < count; ++i) data[i] = 100 + i;
            cmd.reset();
            cmd.begin(vk::CommandBufferBeginInfo{});
            cmd.bindPipeline(vk::PipelineBindPoint::eCompute, *pipeline);
            cmd.bindDescriptorSets(vk::PipelineBindPoint::eCompute, *layout, 0, set, {});
            cmd.pushConstants(*layout, stage, 0, sizeof(bias), &bias);
            cmd.dispatch(count / lanes, 1, 1);
            const vk::MemoryBarrier host(vk::AccessFlagBits::eShaderWrite, vk::AccessFlagBits::eHostRead);
            cmd.pipelineBarrier(vk::PipelineStageFlagBits::eComputeShader, vk::PipelineStageFlagBits::eHost, {}, host, {}, {});
            cmd.end();
            queue.submit(vk::SubmitInfo({}, {}, cmd));
            queue.waitIdle();
            for (unsigned i = 0; i < count; ++i) {
                uint32_t left = 1, right = 3;
                for (uint32_t turn = 0; turn < i; ++turn) {
                    const auto previous = left;
                    left = right;
                    right = previous + turn;
                    if (turn == 2) continue;
                    if (turn == 5) break;
                    if ((turn & 3) < 2) ++left;
                    else right += 2;
                }
                const auto branchValue = (i % 2 ? bias : i) + 1;
                const auto expected = 2 * (100 + i) + i + 22 + (lanes == 2 ? bias : 0) + (i % 2 ? 2 : 6)
                                    + branchValue + left + right;
                if (data[i] != expected) throw std::runtime_error("Readback mismatch for mode " + std::to_string(mode) +
                    ", lanes " + std::to_string(lanes) + ", index " + std::to_string(i) + ": got " + std::to_string(data[i]));
            }
        }
        std::printf("Vulkan mode %u: default and specialized dispatch passed\n", mode);
    }
    device->unmapMemory(*memory);
}

int main(int argc, char** argv) {
    if (argc != 2) return 2;
    try {
        const vk::ApplicationInfo app("GUSL optimizer test", 1, nullptr, 0, VK_API_VERSION_1_1);
        auto instance = vk::createInstanceUnique({{}, &app});
        for (auto physical : instance->enumeratePhysicalDevices()) {
            if (physical.getProperties().apiVersion < VK_API_VERSION_1_1) continue;
            const auto families = physical.getQueueFamilyProperties();
            for (uint32_t family = 0; family < families.size(); ++family) {
                if (families[family].queueFlags & vk::QueueFlagBits::eCompute) {
                    test(physical, family, argv[1]);
                    return 0;
                }
            }
        }
        throw std::runtime_error("A Vulkan 1.1 compute queue is required");
    } catch (const std::exception& error) {
        std::fprintf(stderr, "%s\n", error.what());
        return 1;
    }
}
