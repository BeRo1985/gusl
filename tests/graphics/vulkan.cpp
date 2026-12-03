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

// Read back compute writes made through physical addresses and indexed storage descriptors.
#include <vulkan/vulkan.hpp>
#include "signed-arithmetic.h"
#include "ir-swap.h"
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
    std::array<uint32_t, 128> instructions;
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

static uint32_t coherentMemoryType(vk::PhysicalDevice physical, uint32_t bits) {
    const auto properties = physical.getMemoryProperties();
    const auto flags = vk::MemoryPropertyFlagBits::eHostVisible | vk::MemoryPropertyFlagBits::eHostCoherent;
    for (uint32_t type = 0; type < properties.memoryTypeCount; ++type) {
        if ((bits & (1u << type)) && (properties.memoryTypes[type].propertyFlags & flags) == flags) return type;
    }
    throw std::runtime_error("No host-visible coherent buffer memory");
}

template<class Fixture> static void dispatchReadback(vk::PhysicalDevice physical, vk::Device device, uint32_t family,
                                                    const std::string& path) {
    constexpr auto storage = vk::DescriptorType::eStorageBuffer;
    constexpr auto stage = vk::ShaderStageFlagBits::eCompute;
    Fixture data;
    const size_t bytes = sizeof(data.rows);
    vk::UniqueDeviceMemory memory;
    auto buffer = device.createBufferUnique({{}, bytes, vk::BufferUsageFlagBits::eStorageBuffer});
    const auto requirements = device.getBufferMemoryRequirements(*buffer);
    memory = device.allocateMemoryUnique({requirements.size, coherentMemoryType(physical, requirements.memoryTypeBits)});
    device.bindBufferMemory(*buffer, *memory, 0);
    auto* mapped = device.mapMemory(*memory, 0, bytes);
    std::memcpy(mapped, data.rows.data(), bytes);

    const vk::DescriptorSetLayoutBinding binding(0, storage, 1, stage);
    auto descriptors = device.createDescriptorSetLayoutUnique({{}, binding});
    auto layout = device.createPipelineLayoutUnique({{}, *descriptors});
    const vk::DescriptorPoolSize poolSize(storage, 1);
    auto pool = device.createDescriptorPoolUnique({{}, 1, poolSize});
    const auto set = device.allocateDescriptorSets({*pool, *descriptors}).front();
    const vk::DescriptorBufferInfo range(*buffer, 0, bytes);
    device.updateDescriptorSets(vk::WriteDescriptorSet(set, 0, 0, 1, storage, nullptr, &range), {});

    const auto words = readModule(path.c_str());
    auto module = device.createShaderModuleUnique({{}, words.size() * sizeof(uint32_t), words.data()});
    auto pipeline = device.createComputePipelineUnique({}, {{}, {{}, stage, *module, "main"}, *layout}).value;
    auto commands = device.createCommandPoolUnique({{}, family});
    const auto cmd = device.allocateCommandBuffers({*commands, vk::CommandBufferLevel::ePrimary, 1}).front();
    cmd.begin(vk::CommandBufferBeginInfo{});
    cmd.bindPipeline(vk::PipelineBindPoint::eCompute, *pipeline);
    cmd.bindDescriptorSets(vk::PipelineBindPoint::eCompute, *layout, 0, set, {});
    cmd.dispatch(data.rows.size(), 1, 1);
    const vk::MemoryBarrier host(vk::AccessFlagBits::eShaderWrite, vk::AccessFlagBits::eHostRead);
    cmd.pipelineBarrier(vk::PipelineStageFlagBits::eComputeShader, vk::PipelineStageFlagBits::eHost, {}, host, {}, {});
    cmd.end();
    auto queue = device.getQueue(family, 0);
    queue.submit(vk::SubmitInfo({}, {}, cmd));
    queue.waitIdle();
    std::memcpy(data.rows.data(), mapped, bytes);
    device.unmapMemory(*memory);
    data.check(path);
    std::printf("%s: readback passed (%s)\n", path.c_str(), physical.getProperties().deviceName.data());
}

static void testSignedArithmetic(const std::string& directory, bool native) {
    const vk::ApplicationInfo app("GUSL signed arithmetic", 1, nullptr, 0, native ? VK_API_VERSION_1_1 : VK_API_VERSION_1_0);
    auto instance = vk::createInstanceUnique({{}, &app});
    for (auto physical : instance->enumeratePhysicalDevices()) {
        const auto features = physical.getFeatures();
        vk::PhysicalDeviceFeatures enabled;
        enabled.shaderInt64 = features.shaderInt64;
        vk::DeviceCreateInfo info;
        info.pEnabledFeatures = &enabled;

        const char* extension = "VK_KHR_maintenance8";
#ifdef VK_KHR_maintenance8
        vk::PhysicalDeviceMaintenance8FeaturesKHR maintenance;
#endif
        if (native) {
#ifdef VK_KHR_maintenance8
            if (physical.getProperties().apiVersion < VK_API_VERSION_1_1) continue;
            bool advertised = false;
            for (const auto& entry : physical.enumerateDeviceExtensionProperties())
                if (std::strcmp(entry.extensionName, extension) == 0) advertised = true;
            if (!advertised) continue;
            const auto supported = physical.getFeatures2<vk::PhysicalDeviceFeatures2, vk::PhysicalDeviceMaintenance8FeaturesKHR>();
            if (!supported.get<vk::PhysicalDeviceMaintenance8FeaturesKHR>().maintenance8) continue;
            maintenance.maintenance8 = true;
            info.pNext = &maintenance;
            info.setPEnabledExtensionNames(extension);
#else
            continue;
#endif
        }

        const auto families = physical.getQueueFamilyProperties();
        for (uint32_t family = 0; family < families.size(); ++family) {
            if (!(families[family].queueFlags & vk::QueueFlagBits::eCompute)) continue;
            const float priority = 1.0f;
            const vk::DeviceQueueCreateInfo queueInfo({}, family, 1, &priority);
            info.setQueueCreateInfos(queueInfo);
            auto device = physical.createDeviceUnique(info);
            const std::string suffix = native ? "-maintenance8.spv" : ".spv";
            dispatchReadback<SignedArithmetic<int32_t>>(physical, *device, family, directory + "/signed32" + suffix);
            if (enabled.shaderInt64)
                dispatchReadback<SignedArithmetic<int64_t>>(physical, *device, family, directory + "/signed64" + suffix);
            if (!native) {
                dispatchReadback<SignedArithmetic<int32_t>>(physical, *device, family, directory + "/signed32-ssa.spv");
                dispatchReadback<IRSwap>(physical, *device, family, directory + "/swap-direct.spv");
                dispatchReadback<IRSwap>(physical, *device, family, directory + "/swap-ssa.spv");
                dispatchReadback<IRSwap>(physical, *device, family, directory + "/module-swap-direct.spv");
                dispatchReadback<IRSwap>(physical, *device, family, directory + "/module-swap-ssa.spv");
            }
            return;
        }
    }
    if (!native) throw std::runtime_error("No Vulkan compute queue for signed arithmetic");
    std::puts("Vulkan signed arithmetic: native remainder skipped (maintenance8 unavailable)");
}

static void storageInstances(vk::PhysicalDevice physical, vk::Device device, uint32_t family,
                             const char* fixed, const char* runtime, const char* lanes) {
    constexpr auto storage = vk::DescriptorType::eStorageBuffer;
    constexpr auto stage = vk::ShaderStageFlagBits::eCompute;
    const auto alignment = physical.getProperties().limits.minStorageBufferOffsetAlignment;
    const vk::DeviceSize stride = (7 * sizeof(uint32_t) + alignment - 1) & ~(alignment - 1);
    const vk::DeviceSize bytes = 7 * stride;
    vk::UniqueDeviceMemory memory;
    auto buffer = device.createBufferUnique({{}, bytes, vk::BufferUsageFlagBits::eStorageBuffer});
    const auto requirements = device.getBufferMemoryRequirements(*buffer);
    memory = device.allocateMemoryUnique({requirements.size, coherentMemoryType(physical, requirements.memoryTypeBits)});
    device.bindBufferMemory(*buffer, *memory, 0);

    // Set 0 holds the results. Set 2 holds two independently sized items and four read-only tags.
    const vk::DescriptorSetLayoutBinding outputBinding(0, storage, 1, stage);
    const std::array<vk::DescriptorSetLayoutBinding, 2> tables{{{7, storage, 2, stage}, {8, storage, 4, stage}}};
    auto output = device.createDescriptorSetLayoutUnique({{}, outputBinding});
    auto empty = device.createDescriptorSetLayoutUnique({});
    auto inputs = device.createDescriptorSetLayoutUnique({{}, tables});
    const std::array<vk::DescriptorSetLayout, 3> layouts{*output, *empty, *inputs};
    auto layout = device.createPipelineLayoutUnique({{}, layouts});
    const vk::DescriptorPoolSize poolSize(storage, 7);
    auto pool = device.createDescriptorPoolUnique({{}, 3, poolSize});
    const auto sets = device.allocateDescriptorSets({*pool, layouts});
    const std::array<unsigned, 7> counts{7, 3, 5, 1, 1, 1, 1};
    std::array<vk::DescriptorBufferInfo, 7> ranges;
    for (unsigned index = 0; index < ranges.size(); ++index)
        ranges[index] = vk::DescriptorBufferInfo(*buffer, index * stride, counts[index] * sizeof(uint32_t));
    const std::array<vk::WriteDescriptorSet, 3> writes{{
        {sets[0], 0, 0, 1, storage, nullptr, &ranges[0]},
        {sets[2], 7, 0, 2, storage, nullptr, &ranges[1]},
        {sets[2], 8, 0, 4, storage, nullptr, &ranges[3]}
    }};
    device.updateDescriptorSets(writes, {});
    auto commands = device.createCommandPoolUnique({vk::CommandPoolCreateFlagBits::eResetCommandBuffer, family});
    auto cmd = device.allocateCommandBuffers({*commands, vk::CommandBufferLevel::ePrimary, 1}).front();
    auto* mapped = static_cast<uint32_t*>(device.mapMemory(*memory, 0, bytes));
    const auto range = [&](unsigned slot) { return mapped + slot * stride / sizeof(uint32_t); };
    for (const char* path : {fixed, runtime, lanes}) {
        if (!path) continue;
        const auto words = readModule(path);
        auto module = device.createShaderModuleUnique({{}, words.size() * sizeof(uint32_t), words.data()});
        const vk::PipelineShaderStageCreateInfo shader({}, stage, *module, "main");
        auto pipeline = device.createComputePipelineUnique({}, {{}, shader, *layout}).value;
        std::memset(mapped, 0, bytes);
        range(1)[0] = 11;
        range(2)[0] = 23;
        for (unsigned element = 0; element < 4; ++element) range(3 + element)[0] = 41 + element;
        cmd.reset();
        cmd.begin(vk::CommandBufferBeginInfo{});
        cmd.bindPipeline(vk::PipelineBindPoint::eCompute, *pipeline);
        cmd.bindDescriptorSets(vk::PipelineBindPoint::eCompute, *layout, 0, sets, {});
        cmd.dispatch(1, 1, 1);
        const vk::MemoryBarrier host(vk::AccessFlagBits::eShaderWrite, vk::AccessFlagBits::eHostRead);
        cmd.pipelineBarrier(vk::PipelineStageFlagBits::eComputeShader, vk::PipelineStageFlagBits::eHost, {}, host, {}, {});
        cmd.end();
        auto queue = device.getQueue(family, 0);
        queue.submit(vk::SubmitInfo({}, {}, cmd));
        queue.waitIdle();
        if (path == lanes) {
            if (mapped[0] != 11 || mapped[1] != 23) throw std::runtime_error("Nonuniform SSBO index readback mismatch");
            std::puts("Vulkan SSBO arrays: per-invocation descriptor selection passed");
            continue;
        }
        const uint32_t expected[] = {2, 4, 2, 23, 2, 43, 4};
        if (std::memcmp(mapped, expected, sizeof(expected)) ||
            range(1)[0] != 13 || range(2)[0] != 31 || range(2)[4] != 11)
            throw std::runtime_error(std::string("Indexed storage block readback mismatch for ") + path);
    }
    device.unmapMemory(*memory);
    std::puts("Vulkan SSBO arrays: fixed and runtime descriptor readback passed");
}

static void test(vk::PhysicalDevice physical, uint32_t family, const char* pairs, const char* wide,
                 const char* fixed, const char* runtime, const char* lanes, const char* subgroupAtomic,
                 const char* instructions, const char* controls, bool int64) {
    const float priority = 1.0f;
    const vk::DeviceQueueCreateInfo queueInfo({}, family, 1, &priority);
    vk::PhysicalDeviceBufferDeviceAddressFeatures addresses(true);
    auto supported = physical.getFeatures2<vk::PhysicalDeviceFeatures2, vk::PhysicalDeviceDescriptorIndexingFeatures>();
    const auto& indexing = supported.get<vk::PhysicalDeviceDescriptorIndexingFeatures>();
    vk::PhysicalDeviceDescriptorIndexingFeatures enabled;
    if (indexing.runtimeDescriptorArray && supported.get<vk::PhysicalDeviceFeatures2>().features.shaderStorageBufferArrayDynamicIndexing &&
        physical.getProperties().limits.maxPerStageDescriptorStorageBuffers >= 7) {
        enabled.runtimeDescriptorArray = true;
        enabled.shaderStorageBufferArrayNonUniformIndexing = indexing.shaderStorageBufferArrayNonUniformIndexing;
        addresses.pNext = &enabled;
    }
    vk::PhysicalDeviceFeatures features;
    features.shaderInt64 = int64;
    features.shaderStorageBufferArrayDynamicIndexing = enabled.runtimeDescriptorArray;
    vk::DeviceCreateInfo deviceInfo({}, queueInfo);
    const auto properties = physical.getProperties2<vk::PhysicalDeviceProperties2, vk::PhysicalDeviceSubgroupProperties>();
    const auto& subgroup = properties.get<vk::PhysicalDeviceSubgroupProperties>();
    const auto operations = vk::SubgroupFeatureFlagBits::eVote | vk::SubgroupFeatureFlagBits::eQuad;
    std::vector<const char*> extensions;
    vk::PhysicalDeviceShaderAtomicFloatFeaturesEXT floating;
    vk::PhysicalDeviceShaderClockFeaturesKHR clocks;
    bool partition = false;
    for (const auto& available : physical.enumerateDeviceExtensionProperties()) {
        if (std::strcmp(available.extensionName, VK_NV_SHADER_SUBGROUP_PARTITIONED_EXTENSION_NAME) == 0) {
            partition = !!(subgroup.supportedOperations & vk::SubgroupFeatureFlagBits::ePartitionedNV);
            if (partition) extensions.push_back(VK_NV_SHADER_SUBGROUP_PARTITIONED_EXTENSION_NAME);
        }
        if (std::strcmp(available.extensionName, VK_KHR_SHADER_CLOCK_EXTENSION_NAME) == 0) {
            const auto clockFeatures = physical.getFeatures2<vk::PhysicalDeviceFeatures2, vk::PhysicalDeviceShaderClockFeaturesKHR>();
            clocks = clockFeatures.get<vk::PhysicalDeviceShaderClockFeaturesKHR>();
            clocks.pNext = addresses.pNext;
            addresses.pNext = &clocks;
            extensions.push_back(VK_KHR_SHADER_CLOCK_EXTENSION_NAME);
        }
        if (std::strcmp(available.extensionName, VK_EXT_SHADER_ATOMIC_FLOAT_EXTENSION_NAME) != 0) continue;
        const auto atomics = physical.getFeatures2<vk::PhysicalDeviceFeatures2, vk::PhysicalDeviceShaderAtomicFloatFeaturesEXT>();
        if (atomics.get<vk::PhysicalDeviceShaderAtomicFloatFeaturesEXT>().shaderBufferFloat32AtomicAdd &&
            (subgroup.supportedStages & vk::ShaderStageFlagBits::eCompute) && (subgroup.supportedOperations & operations) == operations &&
            subgroup.subgroupSize >= 4) {
            floating.shaderBufferFloat32AtomicAdd = true;
            floating.pNext = addresses.pNext;
            addresses.pNext = &floating;
            extensions.push_back(VK_EXT_SHADER_ATOMIC_FLOAT_EXTENSION_NAME);
        }
    }
    deviceInfo.setPEnabledExtensionNames(extensions);
    deviceInfo.pNext = &addresses;
    deviceInfo.pEnabledFeatures = &features;
    auto device = physical.createDeviceUnique(deviceInfo);
    const auto queue = device->getQueue(family, 0);

    // Input, output and counters occupy disjoint, aligned ranges of one device-addressable buffer.
    vk::UniqueDeviceMemory memory;
    const auto usage = vk::BufferUsageFlagBits::eShaderDeviceAddress | vk::BufferUsageFlagBits::eStorageBuffer;
    auto buffer = device->createBufferUnique({{}, sizeof(Storage), usage});
    const auto requirements = device->getBufferMemoryRequirements(*buffer);
    const vk::MemoryAllocateFlagsInfo allocationFlags(vk::MemoryAllocateFlagBits::eDeviceAddress);
    vk::MemoryAllocateInfo allocation(requirements.size, coherentMemoryType(physical, requirements.memoryTypeBits));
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
    if (floating.shaderBufferFloat32AtomicAdd) {
        data.input[0].x = 0.0f;
        std::memcpy(mapped, &data.input[0].x, sizeof(float));
        dispatch(subgroupAtomic, 1, &base, sizeof(base));
        std::memcpy(&data.input[0].x, mapped, sizeof(float));
        if (data.input[0].x != 32.0f) throw std::runtime_error("Subgroup/float atomic readback mismatch");
        std::puts("Vulkan subgroup vote, quad swap and FP32 atomic add: read back 32");
    } else {
        std::puts("Vulkan subgroup/float atomic readback skipped (device features)");
    }
    if (partition && int64 && clocks.shaderDeviceClock && clocks.shaderSubgroupClock &&
        (subgroup.supportedStages & vk::ShaderStageFlagBits::eCompute) && subgroup.subgroupSize == 32) {
        const auto address = base + offsetof(Storage, instructions);
        dispatch(instructions, 1, &address, sizeof(address));
        std::memcpy(&data, mapped, sizeof(data));
        for (uint32_t lane = 0; lane < 32; ++lane) {
            const auto expected = (lane & 1u) ? 0xaaaaaaaau : 0x55555555u;
            if (data.instructions[lane] != expected || data.instructions[32 + lane] != 17u)
                throw std::runtime_error("SPIR-V instruction partition or arithmetic readback mismatch");
        }
        std::printf("Vulkan instructions: 32 partition masks matched, subgroup/device clock sample bits %08x/%08x\n",
                    data.instructions[64], data.instructions[96]);
    } else {
        std::puts("Vulkan partition and shader clock readback skipped (device features or subgroup width)");
    }
    struct PushControls {
        vk::DeviceAddress results;
        float gain;
        uint32_t padding;
        std::array<uint32_t, 2> channels;
    };
    static_assert(offsetof(PushControls, gain) == 8 && offsetof(PushControls, channels) == 16 && sizeof(PushControls) == 24);
    PushControls edit{base, 1.25f, 0, {0, 0}};
    for (uint32_t enabled : {0u, 1u}) {
        edit.channels[1] = enabled;
        dispatch(controls, 1, &edit, sizeof(edit));
        float result;
        std::memcpy(&result, mapped, sizeof(result));
        if (result != (enabled ? edit.gain : -edit.gain)) throw std::runtime_error("Imported push parameter readback mismatch");
    }
    std::puts("Vulkan imported push parameters: float and boolean vector readback passed");
    device->unmapMemory(*memory);
    if (enabled.runtimeDescriptorArray) {
        storageInstances(physical, *device, family, fixed, runtime, enabled.shaderStorageBufferArrayNonUniformIndexing ? lanes : nullptr);
    } else {
        std::puts("Vulkan SSBO arrays: runtime readback skipped (descriptor indexing or SSBO limit)");
    }
}

int main(int argc, char** argv) {
    if (argc != 10) return 2;
    try {
        testSignedArithmetic(argv[9], false);
        testSignedArithmetic(argv[9], true);
        const vk::ApplicationInfo app("GUSL device address test", 1, nullptr, 0, VK_API_VERSION_1_2);
        auto instance = vk::createInstanceUnique({{}, &app});
        for (auto physical : instance->enumeratePhysicalDevices()) {
            if (physical.getProperties().apiVersion < VK_API_VERSION_1_2) continue;
            const auto features = physical.getFeatures2<vk::PhysicalDeviceFeatures2, vk::PhysicalDeviceBufferDeviceAddressFeatures>();
            if (!features.get<vk::PhysicalDeviceBufferDeviceAddressFeatures>().bufferDeviceAddress) continue;
            const auto families = physical.getQueueFamilyProperties();
            for (uint32_t family = 0; family < families.size(); ++family) {
                if (families[family].queueFlags & vk::QueueFlagBits::eCompute) {
                    test(physical, family, argv[1], argv[2], argv[3], argv[4], argv[5], argv[6], argv[7], argv[8],
                         features.get<vk::PhysicalDeviceFeatures2>().features.shaderInt64);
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
