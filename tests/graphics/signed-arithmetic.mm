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

#import <Foundation/Foundation.h>
#import <Metal/Metal.h>
#include "signed-arithmetic.h"
#include "ir-swap.h"
#include <cstdio>
#include <cstring>

template<class Fixture> static void dispatch(id<MTLDevice> device, id<MTLCommandQueue> queue, NSString* name) {
    NSError* error = nil;
    NSURL* url = [NSURL fileURLWithPath:[name stringByAppendingString:@".metal.metallib"]];
    id<MTLLibrary> library = [device newLibraryWithURL:url error:&error];
    if (!library) throw std::runtime_error(error.localizedDescription.UTF8String);
    id<MTLFunction> entry = [library newFunctionWithName:@"main"];
    if (!entry) throw std::runtime_error("Missing Metal kernel entry point");
    id<MTLComputePipelineState> pipeline = [device newComputePipelineStateWithFunction:entry error:&error];
    if (!pipeline) throw std::runtime_error(error.localizedDescription.UTF8String);

    Fixture data;
    const size_t bytes = sizeof(data.rows);
    id<MTLBuffer> buffer = [device newBufferWithBytes:data.rows.data() length:bytes options:MTLResourceStorageModeShared];
    if (!buffer) throw std::runtime_error("Could not allocate shared readback buffer");
    id<MTLCommandBuffer> commands = [queue commandBuffer];
    id<MTLComputeCommandEncoder> encoder = [commands computeCommandEncoder];
    [encoder setComputePipelineState:pipeline];
    [encoder setBuffer:buffer offset:0 atIndex:0];
    [encoder dispatchThreadgroups:MTLSizeMake(data.rows.size(), 1, 1) threadsPerThreadgroup:MTLSizeMake(1, 1, 1)];
    [encoder endEncoding];
    [commands commit];
    [commands waitUntilCompleted];
    if (commands.status != MTLCommandBufferStatusCompleted)
        throw std::runtime_error(commands.error.localizedDescription.UTF8String);
    std::memcpy(data.rows.data(), buffer.contents, bytes);
    data.check(name.UTF8String);
    std::printf("%s: readback passed (%s)\n", name.UTF8String, device.name.UTF8String);
}

int main() {
    @autoreleasepool {
        try {
            id<MTLDevice> device = MTLCreateSystemDefaultDevice();
            if (!device) throw std::runtime_error("No Metal device");
            id<MTLCommandQueue> queue = [device newCommandQueue];
            if (!queue) throw std::runtime_error("Could not create Metal command queue");
            dispatch<SignedArithmetic<int32_t>>(device, queue, @"signed32");
            dispatch<SignedArithmetic<int64_t>>(device, queue, @"signed64");
            dispatch<SignedArithmetic<int32_t>>(device, queue, @"signed32-ssa");
            dispatch<IRSwap>(device, queue, @"swap-direct");
            dispatch<IRSwap>(device, queue, @"swap-ssa");
            dispatch<IRSwap>(device, queue, @"module-swap-direct");
            dispatch<IRSwap>(device, queue, @"module-swap-ssa");
            return 0;
        } catch (const std::exception& error) {
            std::fprintf(stderr, "%s\n", error.what());
            return 1;
        }
    }
}
