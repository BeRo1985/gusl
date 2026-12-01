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

// Headless integration test. All three pipelines use the same TLAS and output buffer.
#include <vulkan/vulkan.h>
#include <cstdint>
#include <cstdio>
#include <cstring>
#include <fstream>
#include <functional>
#include <stdexcept>
#include <string>
#include <vector>

static void check(VkResult result, const char* operation) {
    if (result != VK_SUCCESS)
        throw std::runtime_error(std::string(operation) + " failed (" + std::to_string(result) + ")");
}
#define VK_CHECK(call) check((call), #call)

static VkDeviceSize alignUp(VkDeviceSize n, VkDeviceSize align) {
    return (n + align - 1) & ~(align - 1);
}

struct Buffer {
    VkBuffer handle{};
    VkDeviceAddress address{};
    void* mapped{};
};

struct Context {
    VkInstance instance{};
    VkPhysicalDevice physical{};
    VkDevice device{};
    VkQueue queue{};
    VkCommandPool pool{};
    uint32_t family{};
    VkPhysicalDeviceRayTracingPipelinePropertiesKHR rt{VK_STRUCTURE_TYPE_PHYSICAL_DEVICE_RAY_TRACING_PIPELINE_PROPERTIES_KHR};
    VkPhysicalDeviceAccelerationStructurePropertiesKHR as{VK_STRUCTURE_TYPE_PHYSICAL_DEVICE_ACCELERATION_STRUCTURE_PROPERTIES_KHR};
    std::vector<std::function<void()>> cleanup;
    PFN_vkCreateAccelerationStructureKHR createAS{};
    PFN_vkDestroyAccelerationStructureKHR destroyAS{};
    PFN_vkGetAccelerationStructureDeviceAddressKHR asAddress{};
    PFN_vkGetAccelerationStructureBuildSizesKHR buildSizes{};
    PFN_vkCmdBuildAccelerationStructuresKHR buildAS{};
    PFN_vkCreateRayTracingPipelinesKHR createRT{};
    PFN_vkGetRayTracingShaderGroupHandlesKHR getHandles{};
    PFN_vkCmdTraceRaysKHR trace{};

    ~Context() {
        for (auto it = cleanup.rbegin(); it != cleanup.rend(); ++it) (*it)();
        if (device) vkDestroyDevice(device, nullptr);
        if (instance) vkDestroyInstance(instance, nullptr);
    }

    void open() {
        VkApplicationInfo app{VK_STRUCTURE_TYPE_APPLICATION_INFO};
        app.apiVersion = VK_API_VERSION_1_3;
        VkInstanceCreateInfo ci{VK_STRUCTURE_TYPE_INSTANCE_CREATE_INFO};
        ci.pApplicationInfo = &app;
        VK_CHECK(vkCreateInstance(&ci, nullptr, &instance));
        uint32_t count = 0;
        VK_CHECK(vkEnumeratePhysicalDevices(instance, &count, nullptr));
        std::vector<VkPhysicalDevice> devices(count);
        VK_CHECK(vkEnumeratePhysicalDevices(instance, &count, devices.data()));
        VkPhysicalDeviceDynamicRenderingFeatures rendering{VK_STRUCTURE_TYPE_PHYSICAL_DEVICE_DYNAMIC_RENDERING_FEATURES};
        VkPhysicalDeviceRayQueryFeaturesKHR query{VK_STRUCTURE_TYPE_PHYSICAL_DEVICE_RAY_QUERY_FEATURES_KHR, &rendering};
        VkPhysicalDeviceRayTracingPipelineFeaturesKHR pipeline{VK_STRUCTURE_TYPE_PHYSICAL_DEVICE_RAY_TRACING_PIPELINE_FEATURES_KHR, &query};
        VkPhysicalDeviceAccelerationStructureFeaturesKHR accel{VK_STRUCTURE_TYPE_PHYSICAL_DEVICE_ACCELERATION_STRUCTURE_FEATURES_KHR, &pipeline};
        VkPhysicalDeviceBufferDeviceAddressFeatures address{VK_STRUCTURE_TYPE_PHYSICAL_DEVICE_BUFFER_DEVICE_ADDRESS_FEATURES, &accel};
        VkPhysicalDeviceFeatures2 features{VK_STRUCTURE_TYPE_PHYSICAL_DEVICE_FEATURES_2, &address};
        for (auto candidate : devices) {
            VkPhysicalDeviceProperties props;
            vkGetPhysicalDeviceProperties(candidate, &props);
            if (props.apiVersion < VK_API_VERSION_1_3) continue;
            vkGetPhysicalDeviceFeatures2(candidate, &features);
            if (!(address.bufferDeviceAddress && accel.accelerationStructure && pipeline.rayTracingPipeline &&
                  query.rayQuery && rendering.dynamicRendering && features.features.fragmentStoresAndAtomics)) continue;
            uint32_t n = 0;
            vkGetPhysicalDeviceQueueFamilyProperties(candidate, &n, nullptr);
            std::vector<VkQueueFamilyProperties> families(n);
            vkGetPhysicalDeviceQueueFamilyProperties(candidate, &n, families.data());
            for (family = 0; family < n; ++family) {
                const auto required = VK_QUEUE_GRAPHICS_BIT | VK_QUEUE_COMPUTE_BIT;
                if ((families[family].queueFlags & required) == required) break;
            }
            if (family == n) continue;
            physical = candidate;
            std::printf("Vulkan device: %s\n", props.deviceName);
            break;
        }
        if (!physical) throw std::runtime_error("Need Vulkan 1.3, ray tracing pipelines, ray queries and fragment stores");
        // Request only the features used by this test.
        address = {VK_STRUCTURE_TYPE_PHYSICAL_DEVICE_BUFFER_DEVICE_ADDRESS_FEATURES, &accel, VK_TRUE};
        accel = {VK_STRUCTURE_TYPE_PHYSICAL_DEVICE_ACCELERATION_STRUCTURE_FEATURES_KHR, &pipeline, VK_TRUE};
        pipeline = {VK_STRUCTURE_TYPE_PHYSICAL_DEVICE_RAY_TRACING_PIPELINE_FEATURES_KHR, &query, VK_TRUE};
        query.rayQuery = rendering.dynamicRendering = VK_TRUE;
        features.features = {};
        features.features.fragmentStoresAndAtomics = VK_TRUE;
        float priority = 1.0f;
        VkDeviceQueueCreateInfo qci{VK_STRUCTURE_TYPE_DEVICE_QUEUE_CREATE_INFO};
        qci.queueFamilyIndex = family;
        qci.queueCount = 1;
        qci.pQueuePriorities = &priority;
        const char* extensions[] = {VK_KHR_DEFERRED_HOST_OPERATIONS_EXTENSION_NAME, VK_KHR_ACCELERATION_STRUCTURE_EXTENSION_NAME,
                                    VK_KHR_RAY_TRACING_PIPELINE_EXTENSION_NAME, VK_KHR_RAY_QUERY_EXTENSION_NAME};
        VkDeviceCreateInfo dc{VK_STRUCTURE_TYPE_DEVICE_CREATE_INFO, &features};
        dc.queueCreateInfoCount = 1;
        dc.pQueueCreateInfos = &qci;
        dc.enabledExtensionCount = 4;
        dc.ppEnabledExtensionNames = extensions;
        VK_CHECK(vkCreateDevice(physical, &dc, nullptr, &device));
        vkGetDeviceQueue(device, family, 0, &queue);
#define LOAD(member, fn) member = reinterpret_cast<PFN_##fn>(vkGetDeviceProcAddr(device, #fn)); if (!member) throw std::runtime_error(#fn)
        LOAD(createAS, vkCreateAccelerationStructureKHR);
        LOAD(destroyAS, vkDestroyAccelerationStructureKHR);
        LOAD(asAddress, vkGetAccelerationStructureDeviceAddressKHR);
        LOAD(buildSizes, vkGetAccelerationStructureBuildSizesKHR);
        LOAD(buildAS, vkCmdBuildAccelerationStructuresKHR);
        LOAD(createRT, vkCreateRayTracingPipelinesKHR);
        LOAD(getHandles, vkGetRayTracingShaderGroupHandlesKHR);
        LOAD(trace, vkCmdTraceRaysKHR);
#undef LOAD
        rt.pNext = &as;
        VkPhysicalDeviceProperties2 p{VK_STRUCTURE_TYPE_PHYSICAL_DEVICE_PROPERTIES_2, &rt};
        vkGetPhysicalDeviceProperties2(physical, &p);
        VkCommandPoolCreateInfo pc{VK_STRUCTURE_TYPE_COMMAND_POOL_CREATE_INFO};
        pc.queueFamilyIndex = family;
        VK_CHECK(vkCreateCommandPool(device, &pc, nullptr, &pool));
        cleanup.emplace_back([this]{ vkDestroyCommandPool(device, pool, nullptr); });
    }

    Buffer buffer(VkDeviceSize size, VkBufferUsageFlags usage, bool host = false) {
        Buffer b;
        VkBufferCreateInfo info{VK_STRUCTURE_TYPE_BUFFER_CREATE_INFO};
        info.size = size;
        info.usage = usage;
        VK_CHECK(vkCreateBuffer(device, &info, nullptr, &b.handle));
        VkMemoryRequirements req;
        vkGetBufferMemoryRequirements(device, b.handle, &req);
        VkPhysicalDeviceMemoryProperties props;
        vkGetPhysicalDeviceMemoryProperties(physical, &props);
        VkMemoryPropertyFlags flags = host ? VK_MEMORY_PROPERTY_HOST_VISIBLE_BIT | VK_MEMORY_PROPERTY_HOST_COHERENT_BIT : VK_MEMORY_PROPERTY_DEVICE_LOCAL_BIT;
        uint32_t type = 0;
        for (; type < props.memoryTypeCount; ++type)
            if ((req.memoryTypeBits & (1u << type)) && (props.memoryTypes[type].propertyFlags & flags) == flags) break;
        if (type == props.memoryTypeCount) throw std::runtime_error("No suitable buffer memory");
        bool needsAddress = (usage & VK_BUFFER_USAGE_SHADER_DEVICE_ADDRESS_BIT) != 0;
        VkMemoryAllocateFlagsInfo addr{VK_STRUCTURE_TYPE_MEMORY_ALLOCATE_FLAGS_INFO};
        addr.flags = VK_MEMORY_ALLOCATE_DEVICE_ADDRESS_BIT;
        VkMemoryAllocateInfo alloc{VK_STRUCTURE_TYPE_MEMORY_ALLOCATE_INFO, needsAddress ? &addr : nullptr};
        alloc.allocationSize = req.size;
        alloc.memoryTypeIndex = type;
        VkDeviceMemory memory;
        VK_CHECK(vkAllocateMemory(device, &alloc, nullptr, &memory));
        VK_CHECK(vkBindBufferMemory(device, b.handle, memory, 0));
        if (host) VK_CHECK(vkMapMemory(device, memory, 0, VK_WHOLE_SIZE, 0, &b.mapped));
        if (needsAddress) {
            VkBufferDeviceAddressInfo ai{VK_STRUCTURE_TYPE_BUFFER_DEVICE_ADDRESS_INFO};
            ai.buffer = b.handle;
            b.address = vkGetBufferDeviceAddress(device, &ai);
        }
        cleanup.emplace_back([this, b, memory]{
            if (b.mapped) vkUnmapMemory(device, memory);
            vkDestroyBuffer(device, b.handle, nullptr);
            vkFreeMemory(device, memory, nullptr);
        });
        return b;
    }

    void submit(const std::function<void(VkCommandBuffer)>& record) {
        VkCommandBufferAllocateInfo alloc{VK_STRUCTURE_TYPE_COMMAND_BUFFER_ALLOCATE_INFO};
        alloc.commandPool = pool;
        alloc.commandBufferCount = 1;
        VkCommandBuffer cmd;
        VK_CHECK(vkAllocateCommandBuffers(device, &alloc, &cmd));
        VkCommandBufferBeginInfo begin{VK_STRUCTURE_TYPE_COMMAND_BUFFER_BEGIN_INFO};
        VK_CHECK(vkBeginCommandBuffer(cmd, &begin));
        record(cmd);
        VK_CHECK(vkEndCommandBuffer(cmd));
        VkSubmitInfo submit{VK_STRUCTURE_TYPE_SUBMIT_INFO};
        submit.commandBufferCount = 1;
        submit.pCommandBuffers = &cmd;
        VK_CHECK(vkQueueSubmit(queue, 1, &submit, VK_NULL_HANDLE));
        VK_CHECK(vkQueueWaitIdle(queue));
        vkFreeCommandBuffers(device, pool, 1, &cmd);
    }

    VkAccelerationStructureKHR build(VkAccelerationStructureTypeKHR type, VkAccelerationStructureGeometryKHR geometry) {
        const uint32_t count = 1;
        VkAccelerationStructureBuildGeometryInfoKHR info{VK_STRUCTURE_TYPE_ACCELERATION_STRUCTURE_BUILD_GEOMETRY_INFO_KHR};
        info.type = type;
        info.geometryCount = 1;
        info.pGeometries = &geometry;
        VkAccelerationStructureBuildSizesInfoKHR sizes{VK_STRUCTURE_TYPE_ACCELERATION_STRUCTURE_BUILD_SIZES_INFO_KHR};
        buildSizes(device, VK_ACCELERATION_STRUCTURE_BUILD_TYPE_DEVICE_KHR, &info, &count, &sizes);
        Buffer storage = buffer(sizes.accelerationStructureSize, VK_BUFFER_USAGE_ACCELERATION_STRUCTURE_STORAGE_BIT_KHR | VK_BUFFER_USAGE_SHADER_DEVICE_ADDRESS_BIT);
        VkAccelerationStructureCreateInfoKHR ci{VK_STRUCTURE_TYPE_ACCELERATION_STRUCTURE_CREATE_INFO_KHR};
        ci.type = type;
        ci.size = sizes.accelerationStructureSize;
        ci.buffer = storage.handle;
        VkAccelerationStructureKHR result;
        VK_CHECK(createAS(device, &ci, nullptr, &result));
        cleanup.emplace_back([this, result]{ destroyAS(device, result, nullptr); });
        auto alignment = as.minAccelerationStructureScratchOffsetAlignment;
        Buffer scratch = buffer(sizes.buildScratchSize + alignment, VK_BUFFER_USAGE_STORAGE_BUFFER_BIT | VK_BUFFER_USAGE_SHADER_DEVICE_ADDRESS_BIT);
        info.dstAccelerationStructure = result;
        info.scratchData.deviceAddress = alignUp(scratch.address, alignment);
        VkAccelerationStructureBuildRangeInfoKHR range{1, 0, 0, 0};
        const auto* ranges = &range;
        submit([&](VkCommandBuffer cmd){
            buildAS(cmd, 1, &info, &ranges);
            VkMemoryBarrier ready{VK_STRUCTURE_TYPE_MEMORY_BARRIER};
            ready.srcAccessMask = VK_ACCESS_ACCELERATION_STRUCTURE_WRITE_BIT_KHR;
            ready.dstAccessMask = VK_ACCESS_ACCELERATION_STRUCTURE_READ_BIT_KHR;
            vkCmdPipelineBarrier(cmd, VK_PIPELINE_STAGE_ACCELERATION_STRUCTURE_BUILD_BIT_KHR, VK_PIPELINE_STAGE_ALL_COMMANDS_BIT,
                                 0, 1, &ready, 0, nullptr, 0, nullptr);
        });
        return result;
    }

    VkAccelerationStructureKHR triangle() {
        auto input = VK_BUFFER_USAGE_ACCELERATION_STRUCTURE_BUILD_INPUT_READ_ONLY_BIT_KHR | VK_BUFFER_USAGE_SHADER_DEVICE_ADDRESS_BIT;
        const float xyz[] = {-1,-1,0, 1,-1,0, 0,1,0};
        auto vertices = buffer(sizeof(xyz), input, true);
        std::memcpy(vertices.mapped, xyz, sizeof(xyz));
        VkAccelerationStructureGeometryKHR geom{VK_STRUCTURE_TYPE_ACCELERATION_STRUCTURE_GEOMETRY_KHR};
        geom.geometryType = VK_GEOMETRY_TYPE_TRIANGLES_KHR;
        auto& tri = geom.geometry.triangles;
        tri.sType = VK_STRUCTURE_TYPE_ACCELERATION_STRUCTURE_GEOMETRY_TRIANGLES_DATA_KHR;
        tri.vertexFormat = VK_FORMAT_R32G32B32_SFLOAT;
        tri.vertexData.deviceAddress = vertices.address;
        tri.vertexStride = 3 * sizeof(float);
        tri.maxVertex = 2;
        tri.indexType = VK_INDEX_TYPE_NONE_KHR;
        auto blas = build(VK_ACCELERATION_STRUCTURE_TYPE_BOTTOM_LEVEL_KHR, geom);
        VkAccelerationStructureDeviceAddressInfoKHR addr{VK_STRUCTURE_TYPE_ACCELERATION_STRUCTURE_DEVICE_ADDRESS_INFO_KHR};
        addr.accelerationStructure = blas;
        VkAccelerationStructureInstanceKHR item{};
        item.transform.matrix[0][0] = item.transform.matrix[1][1] = item.transform.matrix[2][2] = 1.0f;
        item.transform.matrix[2][3] = 2.0f;
        item.instanceCustomIndex = 7;
        item.mask = 255;
        item.flags = VK_GEOMETRY_INSTANCE_TRIANGLE_FACING_CULL_DISABLE_BIT_KHR;
        item.accelerationStructureReference = asAddress(device, &addr);
        auto instances = buffer(sizeof(item), input, true);
        std::memcpy(instances.mapped, &item, sizeof(item));
        geom.geometryType = VK_GEOMETRY_TYPE_INSTANCES_KHR;
        geom.geometry.instances = {VK_STRUCTURE_TYPE_ACCELERATION_STRUCTURE_GEOMETRY_INSTANCES_DATA_KHR};
        geom.geometry.instances.data.deviceAddress = instances.address;
        return build(VK_ACCELERATION_STRUCTURE_TYPE_TOP_LEVEL_KHR, geom);
    }

    VkPipelineShaderStageCreateInfo shader(const std::string& path, VkShaderStageFlagBits stage) {
        std::ifstream file(path, std::ios::binary | std::ios::ate);
        auto end = file.tellg();
        if (end <= 0 || size_t(end) % 4) throw std::runtime_error("Invalid module: " + path);
        std::vector<uint32_t> words(size_t(end) / 4);
        file.seekg(0);
        if (!file.read(reinterpret_cast<char*>(words.data()), end)) throw std::runtime_error(path);
        VkShaderModuleCreateInfo ci{VK_STRUCTURE_TYPE_SHADER_MODULE_CREATE_INFO};
        ci.codeSize = size_t(end);
        ci.pCode = words.data();
        VkPipelineShaderStageCreateInfo result{VK_STRUCTURE_TYPE_PIPELINE_SHADER_STAGE_CREATE_INFO};
        result.stage = stage;
        result.pName = "main";
        VK_CHECK(vkCreateShaderModule(device, &ci, nullptr, &result.module));
        cleanup.emplace_back([this, result]{ vkDestroyShaderModule(device, result.module, nullptr); });
        return result;
    }
};

static void test(Context& ctx, const std::string& dir) {
    auto device = ctx.device;
    auto tlas = ctx.triangle();
    auto output = ctx.buffer(2 * sizeof(uint32_t), VK_BUFFER_USAGE_STORAGE_BUFFER_BIT, true);
    VkShaderStageFlags visibility = VK_SHADER_STAGE_RAYGEN_BIT_KHR | VK_SHADER_STAGE_COMPUTE_BIT | VK_SHADER_STAGE_FRAGMENT_BIT;
    VkDescriptorSetLayoutBinding bindings[] = {
        {0, VK_DESCRIPTOR_TYPE_ACCELERATION_STRUCTURE_KHR, 1, visibility, nullptr},
        {1, VK_DESCRIPTOR_TYPE_STORAGE_BUFFER, 1, visibility, nullptr}};
    VkDescriptorSetLayoutCreateInfo dl{VK_STRUCTURE_TYPE_DESCRIPTOR_SET_LAYOUT_CREATE_INFO};
    dl.bindingCount = 2;
    dl.pBindings = bindings;
    VkDescriptorSetLayout descriptorLayout;
    VK_CHECK(vkCreateDescriptorSetLayout(device, &dl, nullptr, &descriptorLayout));
    ctx.cleanup.emplace_back([=]{ vkDestroyDescriptorSetLayout(device, descriptorLayout, nullptr); });
    VkPipelineLayoutCreateInfo lc{VK_STRUCTURE_TYPE_PIPELINE_LAYOUT_CREATE_INFO};
    lc.setLayoutCount = 1;
    lc.pSetLayouts = &descriptorLayout;
    VkPipelineLayout layout;
    VK_CHECK(vkCreatePipelineLayout(device, &lc, nullptr, &layout));
    ctx.cleanup.emplace_back([=]{ vkDestroyPipelineLayout(device, layout, nullptr); });
    VkDescriptorPoolSize sizes[] = {{bindings[0].descriptorType, 1}, {bindings[1].descriptorType, 1}};
    VkDescriptorPoolCreateInfo pc{VK_STRUCTURE_TYPE_DESCRIPTOR_POOL_CREATE_INFO};
    pc.maxSets = 1;
    pc.poolSizeCount = 2;
    pc.pPoolSizes = sizes;
    VkDescriptorPool pool;
    VK_CHECK(vkCreateDescriptorPool(device, &pc, nullptr, &pool));
    ctx.cleanup.emplace_back([=]{ vkDestroyDescriptorPool(device, pool, nullptr); });
    VkDescriptorSetAllocateInfo alloc{VK_STRUCTURE_TYPE_DESCRIPTOR_SET_ALLOCATE_INFO};
    alloc.descriptorPool = pool;
    alloc.descriptorSetCount = 1;
    alloc.pSetLayouts = &descriptorLayout;
    VkDescriptorSet set;
    VK_CHECK(vkAllocateDescriptorSets(device, &alloc, &set));
    VkWriteDescriptorSetAccelerationStructureKHR acc{VK_STRUCTURE_TYPE_WRITE_DESCRIPTOR_SET_ACCELERATION_STRUCTURE_KHR};
    acc.accelerationStructureCount = 1;
    acc.pAccelerationStructures = &tlas;
    VkDescriptorBufferInfo buf{output.handle, 0, VK_WHOLE_SIZE};
    VkWriteDescriptorSet writes[2]{};
    for (unsigned i = 0; i < 2; ++i) {
        writes[i].sType = VK_STRUCTURE_TYPE_WRITE_DESCRIPTOR_SET;
        writes[i].descriptorCount = 1;
        writes[i].descriptorType = bindings[i].descriptorType;
        writes[i].dstBinding = i;
        writes[i].dstSet = set;
    }
    writes[0].pNext = &acc;
    writes[1].pBufferInfo = &buf;
    vkUpdateDescriptorSets(device, 2, writes, 0, nullptr);

    auto run = [&](const char* name, VkPipeline pipeline, VkPipelineBindPoint bindPoint,
                   const std::function<void(VkCommandBuffer)>& invoke) {
        auto* values = static_cast<uint32_t*>(output.mapped);
        values[0] = values[1] = UINT32_MAX;
        ctx.submit([&](VkCommandBuffer cmd){
            vkCmdBindPipeline(cmd, bindPoint, pipeline);
            vkCmdBindDescriptorSets(cmd, bindPoint, layout, 0, 1, &set, 0, nullptr);
            invoke(cmd);
            VkMemoryBarrier host{VK_STRUCTURE_TYPE_MEMORY_BARRIER};
            host.srcAccessMask = VK_ACCESS_SHADER_WRITE_BIT;
            host.dstAccessMask = VK_ACCESS_HOST_READ_BIT;
            vkCmdPipelineBarrier(cmd, VK_PIPELINE_STAGE_ALL_COMMANDS_BIT, VK_PIPELINE_STAGE_HOST_BIT,
                                 0, 1, &host, 0, nullptr, 0, nullptr);
        });
        std::printf("%s: hit %u, miss %u\n", name, values[0], values[1]);
        if (values[0] != 85 || values[1] != 0) throw std::runtime_error(std::string(name) + " readback mismatch");
    };

    auto stage = [&](const char* suffix, VkShaderStageFlagBits flag){
        return ctx.shader(dir + "/triangle." + suffix + ".spv", flag);
    };
    VkPipelineShaderStageCreateInfo rayStages[] = {stage("rgen", VK_SHADER_STAGE_RAYGEN_BIT_KHR),
        stage("rmiss", VK_SHADER_STAGE_MISS_BIT_KHR), stage("rchit", VK_SHADER_STAGE_CLOSEST_HIT_BIT_KHR)};
    VkRayTracingShaderGroupCreateInfoKHR groups[3]{};
    for (auto& group : groups) {
        group.sType = VK_STRUCTURE_TYPE_RAY_TRACING_SHADER_GROUP_CREATE_INFO_KHR;
        group.type = VK_RAY_TRACING_SHADER_GROUP_TYPE_GENERAL_KHR;
        group.generalShader = group.anyHitShader = group.closestHitShader = group.intersectionShader = VK_SHADER_UNUSED_KHR;
    }
    groups[0].generalShader = 0;
    groups[1].generalShader = 1;
    groups[2].type = VK_RAY_TRACING_SHADER_GROUP_TYPE_TRIANGLES_HIT_GROUP_KHR;
    groups[2].closestHitShader = 2;
    VkRayTracingPipelineCreateInfoKHR rp{VK_STRUCTURE_TYPE_RAY_TRACING_PIPELINE_CREATE_INFO_KHR};
    rp.layout = layout;
    rp.stageCount = rp.groupCount = 3;
    rp.pStages = rayStages;
    rp.pGroups = groups;
    rp.maxPipelineRayRecursionDepth = 1;
    VkPipeline rayPipeline;
    VK_CHECK(ctx.createRT(device, VK_NULL_HANDLE, VK_NULL_HANDLE, 1, &rp, nullptr, &rayPipeline));
    ctx.cleanup.emplace_back([=]{ vkDestroyPipeline(device, rayPipeline, nullptr); });
    const auto handle = ctx.rt.shaderGroupHandleSize;
    const auto stride = alignUp(handle, ctx.rt.shaderGroupHandleAlignment);
    const auto base = ctx.rt.shaderGroupBaseAlignment;
    const auto spacing = alignUp(stride, base);
    auto sbt = ctx.buffer(3 * spacing + base, VK_BUFFER_USAGE_SHADER_BINDING_TABLE_BIT_KHR | VK_BUFFER_USAGE_SHADER_DEVICE_ADDRESS_BIT, true);
    std::vector<uint8_t> handles(3 * handle);
    VK_CHECK(ctx.getHandles(device, rayPipeline, 0, 3, handles.size(), handles.data()));
    VkStridedDeviceAddressRegionKHR regions[4]{};
    for (unsigned i = 0; i < 3; ++i) {
        const auto address = alignUp(sbt.address, base) + i * spacing;
        std::memcpy(static_cast<uint8_t*>(sbt.mapped) + (address - sbt.address), handles.data() + i * handle, handle);
        regions[i] = {address, stride, stride};
    }
    run("RayGen/ClosestHit/Miss", rayPipeline, VK_PIPELINE_BIND_POINT_RAY_TRACING_KHR, [&](VkCommandBuffer cmd){
        ctx.trace(cmd, &regions[0], &regions[1], &regions[2], &regions[3], 2, 1, 1);
    });

    VkComputePipelineCreateInfo cp{VK_STRUCTURE_TYPE_COMPUTE_PIPELINE_CREATE_INFO};
    cp.layout = layout;
    cp.stage = stage("comp", VK_SHADER_STAGE_COMPUTE_BIT);
    VkPipeline compute;
    VK_CHECK(vkCreateComputePipelines(device, VK_NULL_HANDLE, 1, &cp, nullptr, &compute));
    ctx.cleanup.emplace_back([=]{ vkDestroyPipeline(device, compute, nullptr); });
    run("Compute ray query", compute, VK_PIPELINE_BIND_POINT_COMPUTE, [](VkCommandBuffer cmd){ vkCmdDispatch(cmd, 2, 1, 1); });

    VkPipelineShaderStageCreateInfo graphicsStages[] = {stage("vert", VK_SHADER_STAGE_VERTEX_BIT), stage("frag", VK_SHADER_STAGE_FRAGMENT_BIT)};
    VkPipelineVertexInputStateCreateInfo vi{VK_STRUCTURE_TYPE_PIPELINE_VERTEX_INPUT_STATE_CREATE_INFO};
    VkPipelineInputAssemblyStateCreateInfo ia{VK_STRUCTURE_TYPE_PIPELINE_INPUT_ASSEMBLY_STATE_CREATE_INFO};
    ia.topology = VK_PRIMITIVE_TOPOLOGY_TRIANGLE_LIST;
    VkRect2D rect{{0,0},{2,1}};
    VkViewport viewport{0,0,2,1,0,1};
    VkPipelineViewportStateCreateInfo vs{VK_STRUCTURE_TYPE_PIPELINE_VIEWPORT_STATE_CREATE_INFO};
    vs.viewportCount = vs.scissorCount = 1;
    vs.pViewports = &viewport;
    vs.pScissors = &rect;
    VkPipelineRasterizationStateCreateInfo rs{VK_STRUCTURE_TYPE_PIPELINE_RASTERIZATION_STATE_CREATE_INFO};
    rs.lineWidth = 1;
    VkPipelineMultisampleStateCreateInfo ms{VK_STRUCTURE_TYPE_PIPELINE_MULTISAMPLE_STATE_CREATE_INFO};
    ms.rasterizationSamples = VK_SAMPLE_COUNT_1_BIT;
    VkPipelineColorBlendStateCreateInfo blend{VK_STRUCTURE_TYPE_PIPELINE_COLOR_BLEND_STATE_CREATE_INFO};
    VkPipelineRenderingCreateInfo dynamic{VK_STRUCTURE_TYPE_PIPELINE_RENDERING_CREATE_INFO};
    VkGraphicsPipelineCreateInfo graphicsInfo{VK_STRUCTURE_TYPE_GRAPHICS_PIPELINE_CREATE_INFO, &dynamic};
    graphicsInfo.layout = layout;
    graphicsInfo.stageCount = 2;
    graphicsInfo.pStages = graphicsStages;
    graphicsInfo.pVertexInputState = &vi;
    graphicsInfo.pInputAssemblyState = &ia;
    graphicsInfo.pViewportState = &vs;
    graphicsInfo.pRasterizationState = &rs;
    graphicsInfo.pMultisampleState = &ms;
    graphicsInfo.pColorBlendState = &blend;
    VkPipeline graphics;
    VK_CHECK(vkCreateGraphicsPipelines(device, VK_NULL_HANDLE, 1, &graphicsInfo, nullptr, &graphics));
    ctx.cleanup.emplace_back([=]{ vkDestroyPipeline(device, graphics, nullptr); });
    run("Fragment ray query", graphics, VK_PIPELINE_BIND_POINT_GRAPHICS, [&](VkCommandBuffer cmd){
        VkRenderingInfo rendering{VK_STRUCTURE_TYPE_RENDERING_INFO};
        rendering.renderArea = rect;
        rendering.layerCount = 1;
        vkCmdBeginRendering(cmd, &rendering);
        vkCmdDraw(cmd, 3, 1, 0, 0);
        vkCmdEndRendering(cmd);
    });
}

int main(int argc, char** argv) {
    if (argc != 2) return 2;
    try {
        Context ctx;
        ctx.open();
        test(ctx, argv[1]);
        return 0;
    } catch (const std::exception& e) {
        std::fprintf(stderr, "%s\n", e.what());
        return 1;
    }
}
