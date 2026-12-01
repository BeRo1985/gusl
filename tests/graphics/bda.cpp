/******************************************************************************
 *                                    GUSL                                    *
 ******************************************************************************
 *                         Version see GUSL.Version.inc                       *
 ******************************************************************************
 *                                zlib license                                *
 *============================================================================*
 *                                                                            *
 * Copyright (C) 2026-2026, Benjamin Rosseaux (benjamin@rosseaux.de)          *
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

// Exercises physical storage reads and writes with device addresses supplied in push constants.
#include <vulkan/vulkan.hpp>
#include <array>
#include <cstdint>
#include <cstdio>
#include <cstring>
#include <fstream>
#include <stdexcept>
#include <vector>

struct Vertex {
    float x, y, z;
    uint32_t material;
};

struct Storage {
    Vertex input[4];
    Vertex output[4];
    uint32_t counters[3];
};

static_assert(sizeof(Vertex) == 16 && offsetof(Storage, output) == 64 && offsetof(Storage, counters) == 128);

static std::vector<uint32_t> readModule(const char* path) {
    std::ifstream file(path, std::ios::binary | std::ios::ate);
    const auto size = file.tellg();
    if (size <= 0 || size % 4) throw std::runtime_error(path);
    std::vector<uint32_t> words(static_cast<size_t>(size) / 4);
    file.seekg(0);
    if (!file.read(reinterpret_cast<char*>(words.data()), size)) throw std::runtime_error(path);
    return words;
}

static void test(vk::PhysicalDevice physical, uint32_t family, const char* pairs, const char* wide, bool int64) {
    const float priority = 1.0f;
    const vk::DeviceQueueCreateInfo queueInfo({}, family, 1, &priority);
    vk::PhysicalDeviceBufferDeviceAddressFeatures addresses(true);
    vk::PhysicalDeviceFeatures features;
    features.shaderInt64 = int64;
    vk::DeviceCreateInfo deviceInfo({}, queueInfo);
    deviceInfo.pNext = &addresses;
    deviceInfo.pEnabledFeatures = &features;
    auto device = physical.createDeviceUnique(deviceInfo);
    const auto queue = device->getQueue(family, 0);

    // Input, output and counters occupy disjoint, aligned ranges of one device-addressable buffer.
    vk::UniqueDeviceMemory memory;
    const auto usage = vk::BufferUsageFlagBits::eShaderDeviceAddress | vk::BufferUsageFlagBits::eStorageBuffer;
    auto buffer = device->createBufferUnique({{}, sizeof(Storage), usage});
    const auto requirements = device->getBufferMemoryRequirements(*buffer);
    const auto properties = physical.getMemoryProperties();
    const auto flags = vk::MemoryPropertyFlagBits::eHostVisible | vk::MemoryPropertyFlagBits::eHostCoherent;
    uint32_t type = 0;
    while (type < properties.memoryTypeCount &&
           (!(requirements.memoryTypeBits & (1u << type)) || (properties.memoryTypes[type].propertyFlags & flags) != flags))
        ++type;
    if (type == properties.memoryTypeCount) throw std::runtime_error("No host-visible coherent buffer memory");
    const vk::MemoryAllocateFlagsInfo allocationFlags(vk::MemoryAllocateFlagBits::eDeviceAddress);
    vk::MemoryAllocateInfo allocation(requirements.size, type);
    allocation.pNext = &allocationFlags;
    memory = device->allocateMemoryUnique(allocation);
    device->bindBufferMemory(*buffer, *memory, 0);
    const auto base = device->getBufferAddress({*buffer});
    if (!base || base % 16) throw std::runtime_error("Invalid device address alignment");
    const auto stage = vk::ShaderStageFlagBits::eCompute;
    std::array<vk::DeviceAddress, 3> pushed{base, base + offsetof(Storage, output), base + offsetof(Storage, counters)};
    const vk::PushConstantRange range(stage, 0, sizeof(pushed));
    auto layout = device->createPipelineLayoutUnique({{}, {}, range});
    auto pool = device->createCommandPoolUnique({vk::CommandPoolCreateFlagBits::eResetCommandBuffer, family});
    auto commands = device->allocateCommandBuffersUnique({*pool, vk::CommandBufferLevel::ePrimary, 1});
    auto& cmd = *commands.front();

    const auto dispatch = [&](const char* path, uint32_t count, const void* values, uint32_t bytes) {
        const auto words = readModule(path);
        auto module = device->createShaderModuleUnique({{}, words.size() * sizeof(uint32_t), words.data()});
        const vk::PipelineShaderStageCreateInfo shader({}, stage, *module, "main");
        auto pipeline = device->createComputePipelineUnique({}, {{}, shader, *layout}).value;
        cmd.reset();
        cmd.begin(vk::CommandBufferBeginInfo{});
        cmd.bindPipeline(vk::PipelineBindPoint::eCompute, *pipeline);
        cmd.pushConstants(*layout, stage, 0, bytes, values);
        cmd.dispatch(count, 1, 1);
        const vk::MemoryBarrier host(vk::AccessFlagBits::eShaderWrite, vk::AccessFlagBits::eHostRead);
        cmd.pipelineBarrier(vk::PipelineStageFlagBits::eComputeShader, vk::PipelineStageFlagBits::eHost, {}, host, {}, {});
        cmd.end();
        queue.submit(vk::SubmitInfo({}, {}, cmd));
        queue.waitIdle();
    };

    Storage data{};
    for (unsigned index = 0; index < 4; ++index)
        data.input[index] = {float(index + 1), float(index + 11), float(index + 21), 70u + index};
    auto mapped = device->mapMemory(*memory, 0, sizeof(data));
    std::memcpy(mapped, &data, sizeof(data));
    dispatch(pairs, 4, pushed.data(), sizeof(pushed));
    std::memcpy(&data, mapped, sizeof(data));

    for (unsigned index = 0; index < 4; ++index) {
        const auto& output = data.output[index];
        if (output.x != float(index + 11) || output.y != float(index + 1) ||
            output.z != float(index + 21) || output.material != 140u + index)
            throw std::runtime_error("Physical vertex readback mismatch");
    }
    if (data.counters[0] != 70 || data.counters[1] != 29 || data.counters[2] != 78)
        throw std::runtime_error("Physical scalar store, atomic or indexed assignment mismatch");
    std::printf("Vulkan BDA: vertex, counter and atomic readback passed (%s)\n", physical.getProperties().deviceName.data());
    if (int64) {
        dispatch(wide, 1, &pushed[2], sizeof(pushed[2]));
        std::memcpy(&data, mapped, sizeof(data));
        if (data.counters[0] != 140) throw std::runtime_error("uint64 address readback mismatch");
        std::puts("Vulkan BDA: uint64 address readback passed");
    } else {
        std::puts("Vulkan BDA: optional uint64 dispatch skipped (shaderInt64 unavailable)");
    }
    device->unmapMemory(*memory);
}

int main(int argc, char** argv) {
    if (argc != 3) return 2;
    try {
        const vk::ApplicationInfo app("GUSL device address test", 1, nullptr, 0, VK_API_VERSION_1_2);
        auto instance = vk::createInstanceUnique({{}, &app});
        for (auto physical : instance->enumeratePhysicalDevices()) {
            if (physical.getProperties().apiVersion < VK_API_VERSION_1_2) continue;
            const auto features = physical.getFeatures2<vk::PhysicalDeviceFeatures2, vk::PhysicalDeviceBufferDeviceAddressFeatures>();
            if (!features.get<vk::PhysicalDeviceBufferDeviceAddressFeatures>().bufferDeviceAddress) continue;
            const auto families = physical.getQueueFamilyProperties();
            for (uint32_t family = 0; family < families.size(); ++family) {
                if (families[family].queueFlags & vk::QueueFlagBits::eCompute) {
                    test(physical, family, argv[1], argv[2], features.get<vk::PhysicalDeviceFeatures2>().features.shaderInt64);
                    return 0;
                }
            }
        }
        throw std::runtime_error("A Vulkan 1.2 compute device with bufferDeviceAddress is required");
    } catch (const std::exception& error) {
        std::fprintf(stderr, "%s\n", error.what());
        return 1;
    }
}
