(******************************************************************************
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
 *****************************************************************************)

unit GUSL.ShaderLanguage.Words;
{$i GUSL.inc}

// Source spellings of contextual syntax, stage variables and operations with special argument rules.

interface

uses GUSL.Types,
     GUSL.ShaderLanguage.Types;

const WordBufferReference='buffer_reference';
      WordCallableData='callableData';
      WordCentroid='centroid';
      WordClipDistances='clip_distances';
      WordColor='color';
      WordColumnMajor='column_major';
      WordCullDistances='cull_distances';
      WordDemote='demote';
      WordEarlyFragmentTests='early_fragment_tests';
      WordFlat='flat';
      WordHighp='highp';
      WordHitAttribute='hitAttribute';
      WordIn='in';
      WordInOut='inout';
      WordInvariant='invariant';
      WordLayout='layout';
      WordLowp='lowp';
      WordMaxPrimitives='maxPrimitives';
      WordMaxVertices='maxVertices';
      WordMediump='mediump';
      WordNoPerspective='noperspective';
      WordOriginUpperLeft='origin_upper_left';
      WordOut='out';
      WordParam='param';
      WordPayload='payload';
      WordPerPrimitive='perPrimitive';
      WordPixelCenterInteger='pixel_center_integer';
      WordPostDepthCoverage='post_depth_coverage';
      WordPrecise='precise';
      WordPrecision='precision';
      WordRayPayload='rayPayload';
      WordRowMajor='row_major';
      WordSampleMaskWords='sample_mask_words';
      WordShaderRecord='shaderRecord';
      WordSmooth='smooth';
      WordSPIRVByReference='spirv_by_reference';
      WordSPIRVDecorate='spirv_decorate';
      WordSPIRVExecutionMode='spirv_execution_mode';
      WordSPIRVID='spirv_id';
      WordSPIRVInstruction='spirv_instruction';
      WordSPIRVLiteral='spirv_literal';
      WordSPIRVStorageClass='spirv_storage_class';
      WordSPIRVType='spirv_type';
      WordSubroutine='subroutine';
      WordUniform='uniform';
      WordUniformValue='uniform_value';
      WordLaunchID='launchID';
      WordLaunchSize='launchSize';
      WordWorldRayOrigin='worldRayOrigin';
      WordWorldRayDirection='worldRayDirection';
      WordRayTMin='rayTMin';
      WordRayTMax='rayTMax';
      WordIncomingRayFlags='incomingRayFlags';
      WordInstanceID='instanceID';
      WordPrimitiveID='primitiveID';
      WordInstanceCustomIndex='instanceCustomIndex';
      WordGeometryIndex='geometryIndex';
      WordObjectToWorld='objectToWorld';
      WordWorldToObject='worldToObject';
      WordObjectRayOrigin='objectRayOrigin';
      WordObjectRayDirection='objectRayDirection';
      WordHitKind='hitKind';
      WordMeshPosition='meshPosition';
      WordPrimitiveIndices='primitiveIndices';
      WordMeshPointSize='meshPointSize';
      WordPrimitiveLayer='primitiveLayer';
      WordPrimitiveViewportIndex='primitiveViewportIndex';
      WordPrimitiveCull='primitiveCull';
      WordMeshClipDistance='meshClipDistance';
      WordMeshCullDistance='meshCullDistance';
      WordGLPosition='gl_Position';
      WordSampler='sampler';
      WordSample='sample';
      WordRay='ray';
      WordAtomicUInt='atomic_uint';
      WordFTransform='ftransform';
      WordAtomicCompSwap='atomicCompSwap';

      // A context-free editor omits keys used only by layout assignments and ordinary topology names.
      GUSLContextKeywordsCount=46;
      GUSLContextKeywords:array[0..GUSLContextKeywordsCount-1] of shortstring=
       (
        WordBufferReference,WordCallableData,WordCentroid,WordClipDistances,WordColor,WordColumnMajor,
        WordCullDistances,WordDemote,WordEarlyFragmentTests,WordFlat,WordHighp,WordHitAttribute,WordIn,WordInOut,
        WordInvariant,WordLayout,WordLowp,WordMaxPrimitives,WordMaxVertices,WordMediump,WordNoPerspective,
        WordOriginUpperLeft,WordOut,WordParam,WordPayload,WordPerPrimitive,WordPixelCenterInteger,
        WordPostDepthCoverage,WordPrecise,WordPrecision,WordRayPayload,WordRowMajor,WordSampleMaskWords,
        WordShaderRecord,WordSmooth,WordSPIRVByReference,WordSPIRVDecorate,WordSPIRVExecutionMode,WordSPIRVID,
        WordSPIRVInstruction,WordSPIRVLiteral,WordSPIRVStorageClass,WordSPIRVType,WordSubroutine,WordUniform,
        WordUniformValue
       );

      GUSLResourceTypeWordsCount=2;
      GUSLResourceTypeWords:array[0..GUSLResourceTypeWordsCount-1] of shortstring=
       (
        WordSampler,WordAtomicUInt
       );

      GUSLStageVariableNamesCount=24;
      GUSLStageVariableNames:array[0..GUSLStageVariableNamesCount-1] of shortstring=
       (
        WordLaunchID,WordLaunchSize,WordWorldRayOrigin,WordWorldRayDirection,WordRayTMin,WordRayTMax,
        WordIncomingRayFlags,WordInstanceID,WordPrimitiveID,WordInstanceCustomIndex,WordGeometryIndex,
        WordObjectToWorld,WordWorldToObject,WordObjectRayOrigin,WordObjectRayDirection,WordHitKind,WordMeshPosition,
        WordPrimitiveIndices,WordMeshPointSize,WordPrimitiveLayer,WordPrimitiveViewportIndex,WordPrimitiveCull,
        WordMeshClipDistance,WordMeshCullDistance
       );

      GUSLSamplingNamesCount=26;
      GUSLSamplingNames:array[0..GUSLSamplingNamesCount-1] of shortstring=
       (
        WordSample,'sampleLod','sampleGrad','sampleBias','texture','textureLod','textureGrad','textureProj',
        'textureProjOffset','textureProjLod','textureProjLodOffset','textureProjGrad','textureProjGradOffset',
        'texelFetch','textureSize','textureSamples','textureQueryLevels','textureQueryLod','subpassLoad',
        'textureGather','textureGatherOffset','textureGatherOffsets','textureOffset','textureLodOffset',
        'textureGradOffset','texelFetchOffset'
       );

      GUSLImageNamesCount=4;
      GUSLImageNames:array[0..GUSLImageNamesCount-1] of shortstring=
       (
        'imageLoad','imageStore','imageSize','imageSamples'
       );

      GUSLGroupVoteNamesCount=3;
      GUSLGroupVoteNames:array[0..GUSLGroupVoteNamesCount-1] of shortstring=
       (
        'anyInvocation','allInvocations','allInvocationsEqual'
       );

      GUSLNoiseNamesCount=4;
      GUSLNoiseNames:array[0..GUSLNoiseNamesCount-1] of shortstring=
       (
        'noise1','noise2','noise3','noise4'
       );

      GUSLInterpolationFunctionsCount=3;
      GUSLInterpolationFunctions:array[0..GUSLInterpolationFunctionsCount-1] of shortstring=
       (
        'interpolateAtCentroid','interpolateAtSample','interpolateAtOffset'
       );

type // Number of arguments for a desktop GLSL atomic counter operation.
     TGUSLCounterOperation=record
      Name:shortstring;
      ArgumentCount:TGUSLInt32;
     end;

const GUSLCounterOperationCount=13;
      GUSLCounterOperations:array[0..GUSLCounterOperationCount-1] of TGUSLCounterOperation=
       (
        (Name:'memoryBarrierAtomicCounter';ArgumentCount:0),
        (Name:'atomicCounter';ArgumentCount:1),
        (Name:'atomicCounterIncrement';ArgumentCount:1),
        (Name:'atomicCounterDecrement';ArgumentCount:1),
        (Name:'atomicCounterAdd';ArgumentCount:2),
        (Name:'atomicCounterSubtract';ArgumentCount:2),
        (Name:'atomicCounterMin';ArgumentCount:2),
        (Name:'atomicCounterMax';ArgumentCount:2),
        (Name:'atomicCounterAnd';ArgumentCount:2),
        (Name:'atomicCounterOr';ArgumentCount:2),
        (Name:'atomicCounterXor';ArgumentCount:2),
        (Name:'atomicCounterExchange';ArgumentCount:2),
        (Name:'atomicCounterCompSwap';ArgumentCount:3)
       );

type // Base name and view shape of a GLSL compatibility sampling function.
     TGUSLCompatibilitySampler=record
      Name:shortstring;
      Shape:TGUSLTextureShape;
      Shadow:boolean;
     end;

     TGUSLSamplingSuffix=(Implicit,Projected,Lod,ProjectedLod);

const GUSLCompatibilitySamplerCount=6;
      GUSLCompatibilitySamplers:array[0..GUSLCompatibilitySamplerCount-1] of TGUSLCompatibilitySampler=
       (
        (Name:'texture1D';Shape:TGUSLTextureShape.Texture1D;Shadow:false),
        (Name:'texture2D';Shape:TGUSLTextureShape.Texture2D;Shadow:false),
        (Name:'texture3D';Shape:TGUSLTextureShape.Texture3D;Shadow:false),
        (Name:'textureCube';Shape:TGUSLTextureShape.TextureCube;Shadow:false),
        (Name:'shadow1D';Shape:TGUSLTextureShape.Texture1D;Shadow:true),
        (Name:'shadow2D';Shape:TGUSLTextureShape.Texture2D;Shadow:true)
       );

// The source spelling of a sampling operation, or an empty string for a projected cube lookup.
function GUSLCompatibilityTextureName(const aSampler:TGUSLCompatibilitySampler;const aSuffix:TGUSLSamplingSuffix):TGUSLUTF8String;

// Whether a case-sensitive source name belongs to one family.
function GUSLWordIn(const aName:TGUSLUTF8String;const aWords:array of shortstring):boolean;

implementation

function GUSLCompatibilityTextureName(const aSampler:TGUSLCompatibilitySampler;const aSuffix:TGUSLSamplingSuffix):TGUSLUTF8String;
const Suffixes:array[TGUSLSamplingSuffix] of shortstring=('','Proj','Lod','ProjLod');
begin
 if (aSampler.Shape=TGUSLTextureShape.TextureCube) and
    (aSuffix in [TGUSLSamplingSuffix.Projected,TGUSLSamplingSuffix.ProjectedLod]) then begin
  result:='';
 end else begin
  result:=TGUSLUTF8String(aSampler.Name)+Suffixes[aSuffix];
 end;
end;

function GUSLWordIn(const aName:TGUSLUTF8String;const aWords:array of shortstring):boolean;
var WordIndex:TGUSLInt32;
begin
 for WordIndex:=0 to length(aWords)-1 do begin
  if aName=aWords[WordIndex] then begin
   result:=true;
   exit;
  end;
 end;
 result:=false;
end;

end.
