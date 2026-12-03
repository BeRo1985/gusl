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

unit GUSL.ShaderLanguage.SPIRV;
{$i GUSL.inc}

// Writes a checked graphics, compute or ray tracing stage as SPIR-V 1.0 or 1.3 through 1.6 for Vulkan.
// Each module has one entry point with its stage's execution model, modes and interfaces.
// A compute workgroup with a specialized size uses WorkgroupSize for compatibility with Vulkan 1.1.
// Descriptors retain their checked set and binding. Buffer and push layouts come from GUSL.ShaderLanguage.Layout.
// Functions use plain composite values, converting at the boundary to host-visible blocks.
//
// How it is written: every variable and every parameter of a function is a variable of the function, loaded and
// stored, so that no phi is needed; if, while and for are structured with their merge and continue blocks, && and ||
// go through a variable of their own so that the right side is only worked out where it counts, and ?: is a select of
// both sides; what follows a return, a break or a continue in its block is left out, as nothing reaches it. The
// built-in functions are those of GLSL.std.450 and core instructions. Matrix columns map directly to SPIR-V columns.
// Integer division and modulo by nought give nought. An element of 8 or 16 bits is widened to
// 32 bits when it is read and narrowed when it is written; a half is computed with only where the capability Float16
// is there, else it is only read, written and converted. The capabilities and extensions written are exactly those
// the program uses; the packed dot products of bytes are written as integer code where the device has no integer
// dot product.

interface

uses SysUtils,
     Classes,
     Math,
     GUSL.Types,
     GUSL.SPIRV.Registry,
     GUSL.ShaderLanguage.Lexer,
     GUSL.ShaderLanguage.Types,
     GUSL.ShaderLanguage.Syntax,
     GUSL.ShaderLanguage.RayTracing,
     GUSL.ShaderLanguage.Checker,
     GUSL.ShaderLanguage.Layout,
     GUSL.ShaderLanguage.IR,
     GUSL.ShaderLanguage.IR.Module;

type TGUSLWords=TGUSLUInt32DynamicArray;

// aProgram as SPIR-V of the version its options name, with the capabilities and the extensions it declares; raises
// EGUSLError where the program needs a capability its options do not have
function GUSLWriteSPIRV(const aProgram:TGUSLProgram;out aCapabilities:TGUSLUInt32DynamicArray;
                        out aExtensions:TGUSLUTF8StringDynamicArray):TGUSLWords; overload;

// A verified SSA body of the same program can supply the entry function.
function GUSLWriteSPIRV(const aProgram:TGUSLProgram;out aCapabilities:TGUSLUInt32DynamicArray;
                        out aExtensions:TGUSLUTF8StringDynamicArray;const aIR:TGUSLIRFunction;
                        const aModule:TGUSLIRModule=nil):TGUSLWords; overload;

// How SPIR-V calls a capability, by its number
function GUSLSPIRVCapabilityName(const aCapability:TGUSLUInt32):TGUSLUTF8String;

// The word of a version of SPIR-V
function GUSLSPIRVVersionWord(const aVersion:TGUSLSPIRVVersion):TGUSLUInt32;

const // The numbers of the instructions written
      SpvOpUndef=1;
      SpvOpName=5;
      SpvOpMemberName=6;
      SpvOpExtension=10;
      SpvOpExtInstImport=11;
      SpvOpExtInst=12;
      SpvOpMemoryModel=14;
      SpvOpEntryPoint=15;
      SpvOpExecutionMode=16;
      SpvOpCapability=17;
      SpvOpTypeVoid=19;
      SpvOpTypeBool=20;
      SpvOpTypeInt=21;
      SpvOpTypeFloat=22;
      SpvOpTypeVector=23;
      SpvOpTypeMatrix=24;
      SpvOpTypeImage=25;
      SpvOpTypeSampler=26;
      SpvOpTypeSampledImage=27;
      SpvOpSampledImage=86;
      SpvOpImageSampleImplicitLod=87;
      SpvOpImageSampleExplicitLod=88;
      SpvOpImageSampleDrefImplicitLod=89;
      SpvOpImageSampleDrefExplicitLod=90;
      SpvOpImageFetch=95;
      SpvOpImage=100;
      SpvOpImageQuerySizeLod=103;
      SpvOpImageQuerySize=104;
      SpvOpImageQueryLod=105;
      SpvOpImageQueryLevels=106;
      SpvOpImageQuerySamples=107;
      SpvOpImageSampleProjImplicitLod=91;
      SpvOpImageSampleProjExplicitLod=92;
      SpvOpImageSampleProjDrefImplicitLod=93;
      SpvOpImageSampleProjDrefExplicitLod=94;
      SpvOpTypeArray=28;
      SpvOpTypeRuntimeArray=29;
      SpvOpTypeStruct=30;
      SpvOpTypePointer=32;
      SpvOpTypeFunction=33;
      SpvOpConstantTrue=41;
      SpvOpConstantFalse=42;
      SpvOpConstant=43;
      SpvOpConstantComposite=44;
      SpvOpSpecConstantTrue=48;
      SpvOpSpecConstantFalse=49;
      SpvOpSpecConstant=50;
      SpvOpSpecConstantComposite=51;
      SpvOpFunction=54;
      SpvOpFunctionParameter=55;
      SpvOpFunctionEnd=56;
      SpvOpFunctionCall=57;
      SpvOpVariable=59;
      SpvOpLoad=61;
      SpvOpStore=62;
      SpvOpAccessChain=65;
      SpvOpArrayLength=68;
      SpvOpDecorate=71;
      SpvOpMemberDecorate=72;
      SpvOpVectorExtractDynamic=77;
      SpvOpVectorShuffle=79;
      SpvOpCompositeConstruct=80;
      SpvOpCompositeExtract=81;
      SpvOpTranspose=84;
      SpvOpConvertFToU=109;
      SpvOpConvertFToS=110;
      SpvOpConvertSToF=111;
      SpvOpConvertUToF=112;
      SpvOpUConvert=113;
      SpvOpSConvert=114;
      SpvOpFConvert=115;
      SpvOpConvertUToPtr=120;
      SpvOpBitcast=124;
      SpvOpSNegate=126;
      SpvOpFNegate=127;
      SpvOpIAdd=128;
      SpvOpFAdd=129;
      SpvOpISub=130;
      SpvOpFSub=131;
      SpvOpIMul=132;
      SpvOpFMul=133;
      SpvOpUDiv=134;
      SpvOpSDiv=135;
      SpvOpFDiv=136;
      SpvOpUMod=137;
      SpvOpSRem=138;
      SpvOpFMod=141;
      SpvOpVectorTimesScalar=142;
      SpvOpMatrixTimesScalar=143;
      SpvOpVectorTimesMatrix=144;
      SpvOpMatrixTimesVector=145;
      SpvOpMatrixTimesMatrix=146;
      SpvOpOuterProduct=147;
      SpvOpIAddCarry=149;
      SpvOpISubBorrow=150;
      SpvOpUMulExtended=151;
      SpvOpSMulExtended=152;
      SpvOpDot=148;
      SpvOpAny=154;
      SpvOpAll=155;
      SpvOpLogicalEqual=164;
      SpvOpLogicalNotEqual=165;
      SpvOpLogicalOr=166;
      SpvOpLogicalAnd=167;
      SpvOpLogicalNot=168;
      SpvOpSelect=169;
      SpvOpIEqual=170;
      SpvOpINotEqual=171;
      SpvOpUGreaterThan=172;
      SpvOpSGreaterThan=173;
      SpvOpUGreaterThanEqual=174;
      SpvOpSGreaterThanEqual=175;
      SpvOpULessThan=176;
      SpvOpSLessThan=177;
      SpvOpULessThanEqual=178;
      SpvOpSLessThanEqual=179;
      SpvOpFOrdEqual=180;
      SpvOpFUnordNotEqual=183;
      SpvOpFOrdLessThan=184;
      SpvOpFOrdGreaterThan=186;
      SpvOpFOrdLessThanEqual=188;
      SpvOpFOrdGreaterThanEqual=190;
      SpvOpShiftRightLogical=194;
      SpvOpShiftRightArithmetic=195;
      SpvOpShiftLeftLogical=196;
      SpvOpBitwiseOr=197;
      SpvOpBitwiseXor=198;
      SpvOpBitwiseAnd=199;
      SpvOpNot=200;
      SpvOpIsNan=156;
      SpvOpIsInf=157;
      SpvOpBitFieldInsert=201;
      SpvOpBitFieldSExtract=202;
      SpvOpBitFieldUExtract=203;
      SpvOpBitReverse=204;
      SpvOpBitCount=205;
      SpvOpControlBarrier=224;
      SpvOpMemoryBarrier=225;
      SpvOpAtomicExchange=229;
      SpvOpAtomicCompareExchange=230;
      SpvOpAtomicLoad=227;
      SpvOpAtomicStore=228;
      SpvOpAtomicFMinEXT=5614;
      SpvOpAtomicFMaxEXT=5615;
      SpvOpAtomicFAddEXT=6035;
      SpvOpAtomicIAdd=234;
      SpvOpAtomicSMin=236;
      SpvOpAtomicUMin=237;
      SpvOpAtomicSMax=238;
      SpvOpAtomicUMax=239;
      SpvOpAtomicAnd=240;
      SpvOpAtomicOr=241;
      SpvOpAtomicXor=242;
      SpvOpLoopMerge=246;
      SpvOpSelectionMerge=247;
      SpvOpPhi=245;
      SpvOpLabel=248;
      SpvOpBranch=249;
      SpvOpBranchConditional=250;
      SpvOpReturn=253;
      SpvOpKill=252;
      SpvOpSwitch=251;
      SpvOpDPdx=207;
      SpvOpDPdy=208;
      SpvOpFwidth=209;
      SpvOpDPdxFine=210;
      SpvOpFwidthCoarse=215;
      SpvOpReturnValue=254;
      SpvOpUnreachable=255;
      SpvOpGroupNonUniformBroadcast=337;
      SpvOpGroupNonUniformBroadcastFirst=338;
      SpvOpGroupNonUniformElect=333;
      SpvOpGroupNonUniformBallot=339;
      SpvOpGroupNonUniformIMul=351;
      SpvOpGroupNonUniformFMul=352;
      SpvOpGroupNonUniformShuffle=345;
      SpvOpGroupNonUniformShuffleXor=346;
      SpvOpGroupNonUniformIAdd=349;
      SpvOpGroupNonUniformFAdd=350;
      SpvOpGroupNonUniformSMin=353;
      SpvOpGroupNonUniformUMin=354;
      SpvOpGroupNonUniformFMin=355;
      SpvOpGroupNonUniformSMax=356;
      SpvOpGroupNonUniformUMax=357;
      SpvOpGroupNonUniformFMax=358;
      SpvOpGroupNonUniformBitwiseAnd=359;
      SpvOpGroupNonUniformBitwiseOr=360;
      SpvOpGroupNonUniformBitwiseXor=361;
      SpvOpSDot=4450;
      SpvOpTypeCooperativeMatrixKHR=4456;
      SpvOpCooperativeMatrixLoadKHR=4457;
      SpvOpCooperativeMatrixStoreKHR=4458;
      SpvOpCooperativeMatrixMulAddKHR=4459;
      SpvOpUDot=4451;

      // Storage classes, decorations, the rest
      SpvStorageUniformConstant=0;
      SpvStorageUniform=2;
      SpvOpImageRead=98;
      SpvOpImageGather=96;
      SpvOpImageDrefGather=97;
      SpvOpImageTexelPointer=60;
      SpvStorageImage=11;
      SpvOpImageWrite=99;
      SpvDecorationNonUniform=5300;
      SpvCapabilityStorageBufferArrayDynamicIndexing=30;
      SpvCapabilityShaderNonUniform=5301;
      SpvCapabilityRuntimeDescriptorArray=5302;
      SpvCapabilityUniformBufferArrayNonUniformIndexing=5306;
      SpvCapabilitySampledImageArrayNonUniformIndexing=5307;
      SpvCapabilityStorageBufferArrayNonUniformIndexing=5308;
      SpvCapabilityStorageImageArrayNonUniformIndexing=5309;
      SpvStorageInput=1;
      SpvStorageOutput=3;
      SpvStorageWorkgroup=4;
      SpvStoragePrivate=6;
      SpvStorageFunction=7;
      SpvStoragePushConstant=9;
      SpvStorageStorageBuffer=12;
      SpvStoragePhysicalStorageBuffer=5349;
      SpvAddressingModelPhysicalStorageBuffer64=5348;
      SpvMemoryAccessAligned=2;
      SpvMemoryAccessVolatile=1;
      SpvMemoryAccessMakePointerAvailable=8;
      SpvMemoryAccessMakePointerVisible=16;
      SpvMemoryAccessNonPrivatePointer=32;
      SpvImageOperandsMakeTexelAvailable=$100;
      SpvImageOperandsMakeTexelVisible=$200;
      SpvImageOperandsNonPrivateTexel=$400;
      SpvImageOperandsVolatileTexel=$800;
      SpvDecorationSpecID=1;
      SpvDecorationBlock=2;
      SpvDecorationBufferBlock=3;
      SpvDecorationRowMajor=4;
      SpvDecorationColMajor=5;
      SpvDecorationArrayStride=6;
      SpvDecorationMatrixStride=7;
      SpvDecorationBuiltIn=11;
      SpvDecorationFlat=14;
      SpvDecorationInvariant=18;
      SpvDecorationNoContraction=42;
      SpvDecorationLocation=30;
      SpvBuiltInPosition=0;
      SpvBuiltInFragCoord=15;
      SpvBuiltInFrontFacing=17;
      SpvBuiltInVertexIndex=42;
      SpvBuiltInInstanceIndex=43;
      SpvDecorationNonWritable=24;
      SpvMemoryDecorations:array[TGUSLMemoryQualifier] of TGUSLUInt32=(23,21,19);
      SpvDecorationNonReadable=25;
      SpvDecorationBinding=33;
      SpvDecorationDescriptorSet=34;
      SpvDecorationOffset=35;
      SpvDecorationXfbBuffer=36;
      SpvDecorationXfbStride=37;
      SpvBuiltInNumWorkgroups=24;
      SpvBuiltInWorkgroupSize=25;
      SpvBuiltInWorkgroupID=26;
      SpvBuiltInLocalInvocationID=27;
      SpvBuiltInGlobalInvocationID=28;
      SpvBuiltInLocalInvocationIndex=29;
      SpvBuiltInSubgroupSize=36;
      SpvBuiltInNumSubgroups=38;
      SpvBuiltInSubgroupID=40;
      SpvBuiltInSubgroupLocalInvocationID=41;
      SpvRayGenKHR=5313;
      SpvCallableKHR=5318;
      SpvCapabilityRayTraversalPrimitiveCullingKHR=4478;
      SpvCapabilityRayTracingKHR=4479;
      SpvCapabilityRayQueryKHR=4472;
      SpvOpTypeAccelerationStructureKHR=5341;
      SpvOpTypeRayQueryKHR=4472;
      SpvStorageCallableDataKHR=5328;
      SpvStorageIncomingCallableDataKHR=5329;
      SpvStorageRayPayloadKHR=5338;
      SpvStorageHitAttributeKHR=5339;
      SpvStorageIncomingRayPayloadKHR=5342;
      SpvStorageShaderRecordBufferKHR=5343;
      SpvExecutionModelTaskEXT=5364;
      SpvExecutionModelMeshEXT=5365;
      SpvCapabilityMeshShadingEXT=5283;
      SpvStorageTaskPayloadWorkgroupEXT=5402;
      SpvOpEmitMeshTasksEXT=5294;
      SpvOpSetMeshOutputsEXT=5295;
      SpvDecorationPerPrimitiveEXT=5271;
      SpvBuiltInPrimitivePointIndicesEXT=5294;
      SpvBuiltInPrimitiveTriangleIndicesEXT=5296;
      SpvExecutionModeOutputVertices=26;
      SpvExecutionModeOutputPrimitivesEXT=5270;
      SpvMeshTopologyModes:array[TGUSLTopology] of TGUSLUInt32=(27,5269,5298);
      SpvExecutionModelVertex=0;
      SpvExecutionModelFragment=4;
      SpvExecutionModelGLCompute=5;
      SpvExecutionModeOriginUpperLeft=7;
      SpvExecutionModeXfb=11;
      SpvExecutionModeLocalSize=17;
      SpvExecutionModeLocalSizeID=38;
      SpvScopeDevice=1;
      SpvScopeWorkgroup=2;
      SpvScopeQueueFamily=5;
      SpvScopeSubgroup=3;

      // AcquireRelease, UniformMemory and WorkgroupMemory
      SpvMemorySemanticsBarrier=$148;
      SpvGroupOperationReduce=0;
      SpvPackedVectorFormat4x8Bit=0;
      SpvCapabilityShader=1;
      SpvCapabilityTransformFeedback=53;
      SpvCapabilityFloat16=9;
      SpvCapabilityFloat64=10;
      SpvCapabilityInt64=11;
      SpvCapabilityInt64Atomics=12;
      SpvCapabilityPhysicalStorageBufferAddresses=5347;
      SpvCapabilityInt16=22;
      SpvCapabilityInt8=39;
      SpvCapabilityGroupNonUniform=61;
      SpvCapabilityGroupNonUniformArithmetic=63;
      SpvCapabilityGroupNonUniformBallot=64;
      SpvCapabilityGroupNonUniformShuffle=65;
      SpvCapabilityStorageBuffer16BitAccess=4433;
      SpvCapabilityStorageBuffer8BitAccess=4448;
      SpvCapabilityDotProductInput4x8BitPacked=6018;
      SpvCapabilityDotProduct=6019;
      SpvCapabilityCooperativeMatrixKHR=6022;
      SpvCapabilityVulkanMemoryModel=5345;
      SpvCapabilityVulkanMemoryModelDeviceScope=5346;
      SpvMagic=$07230203;

implementation

const // GLSL.std.450
      GLSLRound=1;
      GLSLRoundEven=2;
      GLSLTrunc=3;
      GLSLFAbs=4;
      GLSLSAbs=5;
      GLSLFSign=6;
      GLSLSSign=7;
      GLSLFloor=8;
      GLSLCeil=9;
      GLSLFract=10;
      GLSLRadians=11;
      GLSLDegrees=12;
      GLSLSin=13;
      GLSLCos=14;
      GLSLTan=15;
      GLSLAsin=16;
      GLSLAcos=17;
      GLSLAtan=18;
      GLSLSinh=19;
      GLSLCosh=20;
      GLSLTanh=21;
      GLSLAsinh=22;
      GLSLAcosh=23;
      GLSLAtanh=24;
      GLSLAtan2=25;
      GLSLPow=26;
      GLSLExp=27;
      GLSLLog=28;
      GLSLExp2=29;
      GLSLLog2=30;
      GLSLSqrt=31;
      GLSLInverseSqrt=32;
      GLSLFMin=37;
      GLSLUMin=38;
      GLSLSMin=39;
      GLSLFMax=40;
      GLSLUMax=41;
      GLSLSMax=42;
      GLSLFClamp=43;
      GLSLUClamp=44;
      GLSLSClamp=45;
      GLSLFMix=46;
      GLSLStep=48;
      GLSLSmoothStep=49;
      GLSLPackHalf2x16=58;
      GLSLUnpackHalf2x16=62;
      GLSLLength=66;
      GLSLDistance=67;
      GLSLCross=68;
      GLSLNormalize=69;
      GLSLReflect=71;
      GLSLRefract=72;

type TGUSLSPIRVIDs=TGUSLUInt32DynamicArray;

     // Component IDs for a vector or column IDs for a matrix
     TGUSLSPIRVFourIDs=array[0..3] of TGUSLUInt32;

     { TGUSLSPIRVSection }

     // The words of a section of a module and how many of them there are
     TGUSLSPIRVSection=record
      public
       Words:TGUSLUInt32DynamicArray;
       Count:TGUSLInt32;
       procedure Clear;
       procedure Add(const aWord:TGUSLUInt32);
       procedure AddSection(const aSection:TGUSLSPIRVSection);
     end;

     { TGUSLSPIRVModule }

     // The words of a module in its sections, the types and constants made once each, the capabilities and the
     // extensions declared once each
     TGUSLSPIRVModule=class
      private
       fVersion:TGUSLSPIRVVersion;
       fVulkanMemoryModel:boolean;
       fDeviceScope:boolean;
       fDebugNames:boolean;
       fBound:TGUSLUInt32;
       fCapabilities:TGUSLSPIRVSection;
       fCapabilityList:TGUSLUInt32DynamicArray;
       fCountCapabilities:TGUSLInt32;
       fExtensions:TGUSLSPIRVSection;
       fExtensionList:TGUSLUTF8StringDynamicArray;
       fCountExtensions:TGUSLInt32;
       fImports:TGUSLSPIRVSection;
       fEntries:TGUSLSPIRVSection;
       fModes:TGUSLSPIRVSection;
       fNames:TGUSLSPIRVSection;
       fDecorations:TGUSLSPIRVSection;
       fGlobals:TGUSLSPIRVSection;
       fFunctions:TGUSLSPIRVSection;
       fKnown:TStringList;
       fGLSL:TGUSLUInt32;
       procedure AppendString(var aSection:TGUSLSPIRVSection;const aOpcode:TGUSLUInt32;const aBefore:array of TGUSLUInt32;const aText:TGUSLUTF8String;const aAfter:array of TGUSLUInt32);
       function Known(const aKey:TGUSLUTF8String;out aID:TGUSLUInt32):boolean;
       procedure Remember(const aKey:TGUSLUTF8String;const aID:TGUSLUInt32);
       function InternSPIRVType(const aOpcode:TGUSLUInt32;const aOperands:array of TGUSLUInt32):TGUSLUInt32;
      public
       constructor Create(const aVersion:TGUSLSPIRVVersion;const aDebugNames:boolean); reintroduce;
       destructor Destroy; override;
       procedure Append(var aSection:TGUSLSPIRVSection;const aOpcode:TGUSLUInt32;const aOperands:array of TGUSLUInt32);
       function NewID:TGUSLUInt32;
       function TypeVoid:TGUSLUInt32;
       function TypeBool:TGUSLUInt32;
       function TypeInt:TGUSLUInt32;
       function TypeUInt:TGUSLUInt32;
       function TypeFloat:TGUSLUInt32;
       function TypeIntegerPair(const aElement:TGUSLUInt32):TGUSLUInt32;
       function TextureType(const aKind:TGUSLVariableKind;const aTexture:TGUSLTextureType;const aFormat:TGUSLImageFormat):TGUSLUInt32;
       function DescriptorType(const aElement:TGUSLUInt32;const aCount:TGUSLInt32):TGUSLUInt32;
       // The scalar of a base: a bool, an integer of 8, 16 or 32 bits with or without a sign, a float of 16 or 32 bits
       function TypeScalar(const aBase:TGUSLBase):TGUSLUInt32;
       // A type, a struct laid out by std430 for buffers and push constants or plain for anything else
       function TypeOf(const aType:TGUSLType;const aLaidOut:boolean=false;const aLayout:TGUSLBlockLayout=TGUSLBlockLayout.STD430):TGUSLUInt32;
       function TypePointer(const aStorage:TGUSLUInt32;const aType:TGUSLUInt32):TGUSLUInt32;
       function TypeFunction(const aResult:TGUSLUInt32;const aParameters:TGUSLSPIRVIDs):TGUSLUInt32;
       // A runtime array of elements laid out with their stride, and an array of a length without one
       function TypeRuntimeArray(const aElement:TGUSLType;const aLayout:TGUSLBlockLayout=TGUSLBlockLayout.STD430):TGUSLUInt32;
       function TypeArray(const aElement:TGUSLUInt32;const aLength:TGUSLUInt32):TGUSLUInt32;
       function TypeCooperativeMatrix(const aComponent,aRows,aColumns,aUse:TGUSLUInt32):TGUSLUInt32;
       function SpecifierWords(const aSpec:TGUSLSPIRVSpecifier;const aPrefix:TGUSLInt32=0):TGUSLWords;
       // Whether a type is a half or a vector of halves, whether a value is an integer constant other than nought, and
       // whether it is the signed integer constant minus one
       function IsHalfType(const aID:TGUSLUInt32):boolean;
       function IsNonZeroConstant(const aID:TGUSLUInt32):boolean;
       function IsMinusOneConstant(const aID:TGUSLUInt32):boolean;
       function ConstantInt(const aValue:TGUSLInt32):TGUSLUInt32;
       function ConstantWide(const aBase:TGUSLBase;const aBits:TGUSLInt64):TGUSLUInt32;
       function ConstantUInt(const aValue:TGUSLUInt32):TGUSLUInt32;
       function ConstantFloat(const aValue:TGUSLFloat):TGUSLUInt32;
       function ConstantHalf(const aValue:TGUSLFloat):TGUSLUInt32;
       function ConstantBool(const aValue:boolean):TGUSLUInt32;
       function ConstantComposite(const aType:TGUSLUInt32;const aParts:TGUSLSPIRVIDs):TGUSLUInt32;
       // A spec constant of a scalar type with its value by default as a word, a composite of constants and spec
       // constants
       function SpecConstant(const aType:TGUSLType;const aValue:TGUSLUInt64):TGUSLUInt32;
       function SpecConstantComposite(const aType:TGUSLUInt32;const aParts:TGUSLSPIRVIDs):TGUSLUInt32;
       function GlobalVariable(const aType:TGUSLUInt32;const aStorage:TGUSLUInt32):TGUSLUInt32;
       procedure Name(const aID:TGUSLUInt32;const aText:TGUSLUTF8String);
       procedure MemberName(const aID,aMember:TGUSLUInt32;const aText:TGUSLUTF8String);
       procedure Decorate(const aID:TGUSLUInt32;const aDecoration:TGUSLUInt32;const aValues:array of TGUSLUInt32);
       procedure MemberDecorate(const aID,aMember:TGUSLUInt32;const aDecoration:TGUSLUInt32;const aValues:array of TGUSLUInt32);
       procedure Capability(const aCapability:TGUSLUInt32);
       procedure Extension(const aName:TGUSLUTF8String);
       procedure EntryPoint(const aModel:TGUSLUInt32;const aFunction:TGUSLUInt32;const aName:TGUSLUTF8String;const aInterface:TGUSLSPIRVIDs);
       procedure AppendExecutionMode(const aOpcode:TGUSLUInt32;const aOperands:TGUSLWords);
       procedure ExecutionMode(const aFunction,aMode:TGUSLUInt32;const aOperands:array of TGUSLUInt32);
       // A function into the functions: its head, the variables at the start of its first block, its body, its end
       procedure AddFunction(const aHead,aVariables,aBody:TGUSLSPIRVSection);
       function Words:TGUSLWords;
       property GLSL:TGUSLUInt32 read fGLSL write fGLSL;
       property Version:TGUSLSPIRVVersion read fVersion;
       property CapabilityList:TGUSLUInt32DynamicArray read fCapabilityList;
       property CountCapabilities:TGUSLInt32 read fCountCapabilities;
       property ExtensionList:TGUSLUTF8StringDynamicArray read fExtensionList;
       property CountExtensions:TGUSLInt32 read fCountExtensions;
     end;

// The 16 bits of a half nearest to a float, ties to even
function FloatToHalfBits(const aValue:TGUSLFloat):TGUSLUInt32;
var Bits,Sign,Mantissa:TGUSLUInt32;
    Exponent:TGUSLInt32;
begin

 Move(aValue,Bits,SizeOf(TGUSLUInt32));
 Sign:=(Bits shr 16) and $8000;
 Exponent:=TGUSLInt32((Bits shr 23) and $ff);
 Mantissa:=Bits and $7fffff;

 if Exponent=255 then begin

  // Infinity, and a quiet nan for any nan
  if Mantissa<>0 then begin
   result:=Sign or $7e00;
  end else begin
   result:=Sign or $7c00;
  end;
 end else begin

  Exponent:=Exponent-112;

  if Exponent>=31 then begin
   result:=Sign or $7c00;
  end else if Exponent<=0 then begin
   if Exponent<(-10) then begin
    result:=Sign;
   end else begin

    // A subnormal half: the hidden bit back, shifted down, rounded
    Mantissa:=Mantissa or $800000;
    result:=Mantissa shr TGUSLUInt32(14-Exponent);

    if ((Mantissa shr TGUSLUInt32(13-Exponent)) and 1)<>0 then begin
     if ((Mantissa and ((TGUSLUInt32(1) shl TGUSLUInt32(13-Exponent))-1))<>0) or ((result and 1)<>0) then begin
      inc(result);
     end;
    end;

    result:=Sign or result;

   end;
  end else begin

   result:=(TGUSLUInt32(Exponent) shl 10) or (Mantissa shr 13);

   if (Mantissa and $1000)<>0 then begin
    if ((Mantissa and $fff)<>0) or ((result and 1)<>0) then begin
     inc(result);
    end;
   end;

   result:=Sign or result;

  end;

 end;

end;

{ TGUSLSPIRVSection }

procedure TGUSLSPIRVSection.Clear;
begin
 Words:=nil;
 Count:=0;
end;

procedure TGUSLSPIRVSection.Add(const aWord:TGUSLUInt32);
begin
 if length(Words)<=Count then begin
  SetLength(Words,(Count*2)+256);
 end;
 Words[Count]:=aWord;
 inc(Count);
end;

procedure TGUSLSPIRVSection.AddSection(const aSection:TGUSLSPIRVSection);
begin
 if aSection.Count>0 then begin
  if length(Words)<(Count+aSection.Count) then begin
   SetLength(Words,((Count+aSection.Count)*2)+256);
  end;
  Move(aSection.Words[0],Words[Count],aSection.Count*SizeOf(TGUSLUInt32));
  inc(Count,aSection.Count);
 end;
end;

{ TGUSLSPIRVModule }

constructor TGUSLSPIRVModule.Create(const aVersion:TGUSLSPIRVVersion;const aDebugNames:boolean);
begin
 inherited Create;
 fVersion:=aVersion;
 fDebugNames:=aDebugNames;
 fBound:=1;
 fCapabilities.Clear;
 fCapabilityList:=nil;
 fCountCapabilities:=0;
 fExtensions.Clear;
 fExtensionList:=nil;
 fCountExtensions:=0;
 fImports.Clear;
 fEntries.Clear;
 fModes.Clear;
 fNames.Clear;
 fDecorations.Clear;
 fGlobals.Clear;
 fFunctions.Clear;
 fKnown:=TStringList.Create;
 fKnown.Sorted:=true;
 fKnown.CaseSensitive:=true;
 fGLSL:=NewID;
 AppendString(fImports,SpvOpExtInstImport,[fGLSL],'GLSL.std.450',[]);
end;

destructor TGUSLSPIRVModule.Destroy;
begin
 FreeAndNil(fKnown);
 inherited Destroy;
end;

function TGUSLSPIRVModule.NewID:TGUSLUInt32;
begin
 result:=fBound;
 inc(fBound);
end;

procedure TGUSLSPIRVModule.Append(var aSection:TGUSLSPIRVSection;const aOpcode:TGUSLUInt32;const aOperands:array of TGUSLUInt32);
var Index:TGUSLInt32;
begin
 aSection.Add((TGUSLUInt32(length(aOperands)+1) shl 16) or aOpcode);
 for Index:=0 to length(aOperands)-1 do begin
  aSection.Add(aOperands[Index]);
 end;
end;

// A string in its words, nought ended and filled up to a whole word
procedure TGUSLSPIRVModule.AppendString(var aSection:TGUSLSPIRVSection;const aOpcode:TGUSLUInt32;const aBefore:array of TGUSLUInt32;const aText:TGUSLUTF8String;const aAfter:array of TGUSLUInt32);
var Operands:TGUSLWords;
    Index,Count,TextWords:TGUSLInt32;
    Bytes:TBytes;
begin

 TextWords:=(length(aText) div 4)+1;
 Bytes:=nil;
 SetLength(Bytes,TextWords*4);
 FillChar(Bytes[0],length(Bytes),#0);

 if length(aText)>0 then begin
  Move(aText[1],Bytes[0],length(aText));
 end;

 // The operands before it, its bytes four to a word with the first in the lowest, the operands after it
 Operands:=nil;
 SetLength(Operands,(length(aBefore)+TextWords)+length(aAfter));
 Count:=0;

 for Index:=0 to length(aBefore)-1 do begin
  Operands[Count]:=aBefore[Index];
  inc(Count);
 end;

 // Pack the string bytes into little-endian operand words.
 for Index:=0 to TextWords-1 do begin
  Operands[Count]:=((TGUSLUInt32(Bytes[Index*4]) or (TGUSLUInt32(Bytes[(Index*4)+1]) shl 8)) or (TGUSLUInt32(Bytes[(Index*4)+2]) shl 16)) or (TGUSLUInt32(Bytes[(Index*4)+3]) shl 24);
  inc(Count);
 end;

 // Append the operands that follow the literal string.
 for Index:=0 to length(aAfter)-1 do begin
  Operands[Count]:=aAfter[Index];
  inc(Count);
 end;

 Append(aSection,aOpcode,Operands);

end;

function TGUSLSPIRVModule.Known(const aKey:TGUSLUTF8String;out aID:TGUSLUInt32):boolean;
var Index:TGUSLInt32;
begin
 result:=fKnown.Find(String(aKey),Index);
 if result then begin
  aID:=TGUSLUInt32(TGUSLPtrUInt(fKnown.Objects[Index]));
 end else begin
  aID:=0;
 end;
end;

procedure TGUSLSPIRVModule.Remember(const aKey:TGUSLUTF8String;const aID:TGUSLUInt32);
begin
 fKnown.AddObject(String(aKey),TObject(TGUSLPtrUInt(aID)));
end;

function TGUSLSPIRVModule.TypeVoid:TGUSLUInt32;
begin
 if not Known('void',result) then begin
  result:=NewID;
  Append(fGlobals,SpvOpTypeVoid,[result]);
  Remember('void',result);
 end;
end;

function TGUSLSPIRVModule.TypeBool:TGUSLUInt32;
begin
 if not Known('bool',result) then begin
  result:=NewID;
  Append(fGlobals,SpvOpTypeBool,[result]);
  Remember('bool',result);
 end;
end;

function TGUSLSPIRVModule.TypeInt:TGUSLUInt32;
begin
 result:=TypeScalar(TGUSLBase.Int);
end;

function TGUSLSPIRVModule.TypeUInt:TGUSLUInt32;
begin
 result:=TypeScalar(TGUSLBase.UInt);
end;

// Native resources and spirv_type declarations can refer to an identical opaque type.
function TGUSLSPIRVModule.InternSPIRVType(const aOpcode:TGUSLUInt32;const aOperands:array of TGUSLUInt32):TGUSLUInt32;
var Key:TGUSLUTF8String;
    Operand:TGUSLUInt32;
    Words:TGUSLWords;
begin
 Key:='spirv type '+TGUSLUTF8String(IntToStr(aOpcode));
 for Operand in aOperands do begin
  Key:=Key+' '+TGUSLUTF8String(IntToStr(Operand));
 end;
 if not Known(Key,result) then begin
  result:=NewID;
  SetLength(Words,1+length(aOperands));
  Words[0]:=result;
  if length(aOperands)>0 then begin
   Move(aOperands[0],Words[1],length(aOperands)*SizeOf(Operand));
  end;
  Append(fGlobals,aOpcode,Words);
  Remember(Key,result);
 end;
end;

// Interns the sampled or storage image type with its scalar, dimension, array and depth operands.
function TGUSLSPIRVModule.TextureType(const aKind:TGUSLVariableKind;const aTexture:TGUSLTextureType;const aFormat:TGUSLImageFormat):TGUSLUInt32;
const Dimensions:array[TGUSLTextureShape] of TGUSLUInt32=(1,2,3,1,3,1,1,5,6,6,0,0,4);
var Key:TGUSLUTF8String;
    Scalar:TGUSLUInt32;
begin
 Key:='texture kind '+IntToStr(ord(aKind));
 if aKind<>TGUSLVariableKind.Sampler then begin
  Key:=Key+' '+aTexture.TypeName('image');
 end;
 if aTexture.Shape=TGUSLTextureShape.TextureCubeArray then begin
  if aKind=TGUSLVariableKind.StorageImage then begin
   Capability(34); // ImageCubeArray
  end else begin
   Capability(45); // SampledCubeArray
  end;
 end else if aTexture.Shape=TGUSLTextureShape.Texture2DMSArray then begin
  Capability(48); // ImageMSArray
 end else if aTexture.IsAttachment then begin
  Capability(40); // InputAttachment
 end else if aTexture.Shape=TGUSLTextureShape.TextureBuffer then begin
  Capability(46+ord(aKind=TGUSLVariableKind.StorageImage)); // SampledBuffer or ImageBuffer
 end else if aTexture.Shape in [TGUSLTextureShape.Texture1D,TGUSLTextureShape.Texture1DArray] then begin
  Capability(43+ord(aKind=TGUSLVariableKind.StorageImage)); // Sampled1D or Image1D
 end;
 if aKind=TGUSLVariableKind.StorageImage then begin
  Key:=Key+' '+IntToStr(ord(aFormat));
  if aFormat in [TGUSLImageFormat.R64UI,TGUSLImageFormat.R64I] then begin
   Extension('SPV_EXT_shader_image_int64');
   Capability(5016); // Int64ImageEXT
  end;
  if GUSLImageFormatSPIRV[aFormat] in [6..20,25..29,34..39] then begin
   Capability(49); // StorageImageExtendedFormats
  end;
  if aTexture.Multisampled then begin
   Capability(27); // StorageImageMultisample
  end;
 end;
 if not Known(Key,result) then begin
  case aKind of
   TGUSLVariableKind.StorageImage:begin
    if aFormat=TGUSLImageFormat.Unknown then begin
     Scalar:=TypeScalar(aTexture.Base);
    end else begin
     Scalar:=TypeScalar(GUSLImageFormatBase(aFormat));
    end;
    result:=InternSPIRVType(SpvOpTypeImage,[Scalar,Dimensions[aTexture.Shape],0,ord(aTexture.Arrayed),ord(aTexture.Multisampled),2,GUSLImageFormatSPIRV[aFormat]]);
   end;
   TGUSLVariableKind.Texture:begin
    result:=InternSPIRVType(SpvOpTypeImage,[TypeScalar(aTexture.Base),Dimensions[aTexture.Shape],ord(aTexture.Shadow),
                                           ord(aTexture.Arrayed),ord(aTexture.Multisampled),1+ord(aTexture.IsAttachment),0]);
   end;
   TGUSLVariableKind.Sampler:begin
    result:=InternSPIRVType(SpvOpTypeSampler,[]);
   end;
   else begin
    result:=InternSPIRVType(SpvOpTypeSampledImage,[TextureType(TGUSLVariableKind.Texture,aTexture,aFormat)]);
   end;
  end;
  Remember(Key,result);
 end;
end;

function TGUSLSPIRVModule.TypeFloat:TGUSLUInt32;
begin
 result:=TypeScalar(TGUSLBase.Float);
end;

// Find or emit the SPIR-V type for the requested scalar base.
function TGUSLSPIRVModule.TypeScalar(const aBase:TGUSLBase):TGUSLUInt32;
var Key:TGUSLUTF8String;
begin

 if aBase=TGUSLBase.Bool then begin
  result:=TypeBool;
  exit;
 end;

 // Reuse one SPIR-V type ID for each scalar base.
 Key:='scalar '+TGUSLUTF8String(IntToStr(Ord(aBase)));

 if not Known(Key,result) then begin

  result:=NewID;

  case aBase of
   TGUSLBase.Int:begin
    Append(fGlobals,SpvOpTypeInt,[result,32,1]);
   end;
   TGUSLBase.Int64_,TGUSLBase.UInt64_:begin
    Capability(SpvCapabilityInt64);
    Append(fGlobals,SpvOpTypeInt,[result,64,ord(aBase=TGUSLBase.Int64_)]);
   end;
   TGUSLBase.UInt:begin
    Append(fGlobals,SpvOpTypeInt,[result,32,0]);
   end;
   TGUSLBase.Int8:begin
    Append(fGlobals,SpvOpTypeInt,[result,8,1]);
   end;
   TGUSLBase.UInt8:begin
    Append(fGlobals,SpvOpTypeInt,[result,8,0]);
   end;
   TGUSLBase.Int16:begin
    Append(fGlobals,SpvOpTypeInt,[result,16,1]);
   end;
   TGUSLBase.UInt16:begin
    Append(fGlobals,SpvOpTypeInt,[result,16,0]);
   end;
   TGUSLBase.Half:begin
    Append(fGlobals,SpvOpTypeFloat,[result,16]);
    Remember('half '+TGUSLUTF8String(IntToStr(result)),result);
   end;
   TGUSLBase.Double_:begin
    Capability(SpvCapabilityFloat64);
    Append(fGlobals,SpvOpTypeFloat,[result,64]);
   end;
   else begin
    Append(fGlobals,SpvOpTypeFloat,[result,32]);
   end;
  end;

  Remember(Key,result);

 end;

end;

// Find or emit the SPIR-V type corresponding to a checked shader type.
function TGUSLSPIRVModule.DescriptorType(const aElement:TGUSLUInt32;const aCount:TGUSLInt32):TGUSLUInt32;
var Key:TGUSLUTF8String;
begin
 if aCount=0 then begin
  result:=aElement;
 end else if aCount>0 then begin
  result:=TypeArray(aElement,ConstantUInt(aCount));
 end else begin
  Key:='descriptor table '+IntToStr(aElement);
  if not Known(Key,result) then begin
   Capability(SpvCapabilityRuntimeDescriptorArray);
   result:=NewID;
   Append(fGlobals,SpvOpTypeRuntimeArray,[result,aElement]);
   Remember(Key,result);
  end;
 end;
end;

function TGUSLSPIRVModule.SpecifierWords(const aSpec:TGUSLSPIRVSpecifier;const aPrefix:TGUSLInt32):TGUSLWords;
var Index:TGUSLInt32;
    Argument:TGUSLSPIRVArgument;
begin
 result:=nil;
 SetLength(result,aPrefix+length(aSpec.Arguments));
 for Index:=0 to high(aSpec.Arguments) do begin
  Argument:=aSpec.Arguments[Index];
  case Argument.Kind of
   TGUSLSPIRVArgumentKind.Literal:begin
    result[aPrefix+Index]:=Argument.WordValue;
   end;
   TGUSLSPIRVArgumentKind.ConstantID:begin
    if Argument.ValueType.Base=TGUSLBase.Bool then begin
     result[aPrefix+Index]:=ConstantBool(Argument.WordValue<>0);
    end else begin
     result[aPrefix+Index]:=ConstantUInt(Argument.WordValue);
    end;
   end;
   TGUSLSPIRVArgumentKind.TypeID:begin
    result[aPrefix+Index]:=TypeOf(Argument.ValueType);
   end;
   TGUSLSPIRVArgumentKind.StringLiteral:begin
    // The decoration writer packs the string as a sequence of words.
   end;
  end;
 end;
end;

function TGUSLSPIRVModule.TypeOf(const aType:TGUSLType;const aLaidOut:boolean;const aLayout:TGUSLBlockLayout):TGUSLUInt32;
var Scalar,Column:TGUSLUInt32;
    Key:TGUSLUTF8String;
    Members:TGUSLSPIRVIDs;
    Index:TGUSLInt32;
    Member:PGUSLStructMember;
    MemberType:TGUSLType;
begin

 if aType.ArrayLength<0 then begin
  result:=TypeRuntimeArray(aType.ElementType,aLayout);
  exit;
 end else if aType.ArrayLength>0 then begin
  Scalar:=TypeOf(aType.ElementType,aLaidOut,aLayout);
  if not aLaidOut then begin
   result:=TypeArray(Scalar,ConstantUInt(aType.ArrayLength));
  end else begin
   Key:='layout array '+GUSLBlockLayoutNames[aLayout]+' '+aType.Name;
   if aType.RowMajorStorage then begin
    Key:=Key+' row_major';
   end;
   if not Known(Key,result) then begin
    result:=NewID;
    Append(fGlobals,SpvOpTypeArray,[result,Scalar,ConstantUInt(aType.ArrayLength)]);
    Decorate(result,SpvDecorationArrayStride,[TGUSLUInt32(GUSLBlockStride(aType.ElementType,aLayout))]);
    Remember(Key,result);
   end;
  end;
  exit;
 end;

 // References in locals, parameters and host-visible blocks retain their raw address bits.
 if aType.Base=TGUSLBase.BufferReference then begin
  result:=TypeOf(TGUSLType.Make(TGUSLBase.UInt,2));
  exit;
 end;

 if aType.IsStruct then begin
  if aLaidOut then begin
   Key:='struct laid '+GUSLBlockLayoutNames[aLayout]+' '+aType.Name;
   if aType.RowMajorStorage then begin
    Key:=Key+' row_major';
   end;
  end else begin
   Key:='struct plain '+aType.Name;
  end;
 end else begin
  Key:='type '+aType.Name;
 end;

 if Known(Key,result) then begin
  exit;
 end;

 if aType.IsStruct and (aType.Struct.SPIRVType.Name<>'') then begin
  Members:=SpecifierWords(aType.Struct.SPIRVType,1);
  Scalar:=GUSLRegistryOps[aType.Struct.SPIRVType.RegistryIndex].Code;
  if Scalar=SpvOpTypePointer then begin
   result:=TypePointer(Members[1],Members[2]);
  end else if Scalar=SpvOpTypeArray then begin
   result:=TypeArray(Members[1],Members[2]);
  end else if (Scalar=SpvOpTypeCooperativeMatrixKHR) and (aType.Struct.SPIRVType.Arguments[1].WordValue=SpvScopeSubgroup) then begin
   result:=TypeCooperativeMatrix(Members[1],Members[3],Members[4],aType.Struct.SPIRVType.Arguments[4].WordValue);
  end else begin
   result:=InternSPIRVType(Scalar,copy(Members,1,length(Members)-1));
  end;
  exit;
 end;

 if aType.Base in [TGUSLBase.AccelerationStructure,TGUSLBase.RayQuery] then begin
  result:=NewID;
  if aType.Base=TGUSLBase.RayQuery then begin
   Append(fGlobals,SpvOpTypeRayQueryKHR,[result]);
  end else begin
   Append(fGlobals,SpvOpTypeAccelerationStructureKHR,[result]);
  end;
  Remember(Key,result);
  exit;
 end;

 if aType.IsStruct then begin

  // The members first, then the struct; laid out with the offsets and the strides of std430
  Members:=nil;
  SetLength(Members,aType.Struct.Count+1);

  for Index:=0 to aType.Struct.Count-1 do begin
   Members[Index+1]:=TypeOf(aType.StorageMemberType(Index),aLaidOut,aLayout);
  end;

  result:=NewID;
  Members[0]:=result;
  Append(fGlobals,SpvOpTypeStruct,Members);
  Name(result,aType.Name);

  for Index:=0 to aType.Struct.Count-1 do begin

   Member:=aType.Struct[Index];
   MemberName(result,TGUSLUInt32(Index),Member^.Name);

   if aLaidOut then begin

    MemberType:=aType.StorageMemberType(Index);
    MemberDecorate(result,TGUSLUInt32(Index),SpvDecorationOffset,[TGUSLUInt32(GUSLBlockOffset(aType,Index,aLayout))]);

    if MemberType.Matrix then begin
     // Storage order changes the memory layout of the matrix.
     if MemberType.RowMajorStorage then begin
      MemberDecorate(result,TGUSLUInt32(Index),SpvDecorationRowMajor,[]);
     end else begin
      MemberDecorate(result,TGUSLUInt32(Index),SpvDecorationColMajor,[]);
     end;
     MemberDecorate(result,TGUSLUInt32(Index),SpvDecorationMatrixStride,[TGUSLUInt32(GUSLBlockStride(MemberType.StorageVector,aLayout))]);
    end;

   end;

  end;

 end else if aType.Matrix then begin
  Column:=TypeOf(aType.ColumnType);
  result:=NewID;
  Append(fGlobals,SpvOpTypeMatrix,[result,Column,TGUSLUInt32(aType.Size)]);
 end else begin

  if aType.Base=TGUSLBase.Void then begin
   result:=TypeVoid;
   exit;
  end;

  Scalar:=TypeScalar(aType.Base);

  if aType.Size=1 then begin
   result:=Scalar;
   exit;
  end;

  result:=NewID;
  Append(fGlobals,SpvOpTypeVector,[result,Scalar,TGUSLUInt32(aType.Size)]);

  if aType.Base=TGUSLBase.Half then begin
   Remember('half '+TGUSLUTF8String(IntToStr(result)),result);
  end;

 end;

 Remember(Key,result);

end;

// Extended integer instructions return a pair of operands of the same type.
function TGUSLSPIRVModule.TypeIntegerPair(const aElement:TGUSLUInt32):TGUSLUInt32;
var Key:TGUSLUTF8String;
begin
 Key:='integer pair '+IntToStr(aElement);
 if not Known(Key,result) then begin
  result:=NewID;
  Append(fGlobals,SpvOpTypeStruct,[result,aElement,aElement]);
  Remember(Key,result);
 end;
end;

// The layout is part of the type because ArrayStride decorates the array itself.
function TGUSLSPIRVModule.TypeRuntimeArray(const aElement:TGUSLType;const aLayout:TGUSLBlockLayout):TGUSLUInt32;
var Element:TGUSLUInt32;
    Key:TGUSLUTF8String;
begin
 Element:=TypeOf(aElement,true,aLayout);
 Key:='runtimearray '+GUSLBlockLayoutNames[aLayout]+' '+TGUSLUTF8String(IntToStr(Element));
 Key:=Key+' stride '+IntToStr(GUSLBlockStride(aElement,aLayout));
 if not Known(Key,result) then begin
  result:=NewID;
  Append(fGlobals,SpvOpTypeRuntimeArray,[result,Element]);
  Decorate(result,SpvDecorationArrayStride,[TGUSLUInt32(GUSLBlockStride(aElement,aLayout))]);
  Remember(Key,result);
 end;
end;

// Intern a SPIR-V array type with the requested element type and length.
function TGUSLSPIRVModule.TypeArray(const aElement:TGUSLUInt32;const aLength:TGUSLUInt32):TGUSLUInt32;
var Key:TGUSLUTF8String;
begin
 Key:='array '+TGUSLUTF8String(IntToStr(aElement))+' '+TGUSLUTF8String(IntToStr(aLength));
 if not Known(Key,result) then begin
  result:=NewID;
  Append(fGlobals,SpvOpTypeArray,[result,aElement,aLength]);
  Remember(Key,result);
 end;
end;

// A subgroup matrix type, including its operand role in the product
function TGUSLSPIRVModule.TypeCooperativeMatrix(const aComponent,aRows,aColumns,aUse:TGUSLUInt32):TGUSLUInt32;
var Key:TGUSLUTF8String;
begin
 Key:='coop '+TGUSLUTF8String(IntToStr(aComponent))+' '+TGUSLUTF8String(IntToStr(aRows))+' '+TGUSLUTF8String(IntToStr(aColumns))+' '+TGUSLUTF8String(IntToStr(aUse));
 if not Known(Key,result) then begin
  result:=NewID;
  Append(fGlobals,SpvOpTypeCooperativeMatrixKHR,[result,aComponent,ConstantUInt(SpvScopeSubgroup),aRows,aColumns,ConstantUInt(aUse)]);
  Remember(Key,result);
 end;
end;

function TGUSLSPIRVModule.IsHalfType(const aID:TGUSLUInt32):boolean;
var ID:TGUSLUInt32;
begin
 result:=Known('half '+TGUSLUTF8String(IntToStr(aID)),ID);
end;

function TGUSLSPIRVModule.IsNonZeroConstant(const aID:TGUSLUInt32):boolean;
var ID:TGUSLUInt32;
begin
 result:=Known('nonzero '+TGUSLUTF8String(IntToStr(aID)),ID);
end;

function TGUSLSPIRVModule.IsMinusOneConstant(const aID:TGUSLUInt32):boolean;
var ID:TGUSLUInt32;
begin
 result:=Known('minusone '+TGUSLUTF8String(IntToStr(aID)),ID);
end;

// Intern a SPIR-V pointer type for the specified storage class.
function TGUSLSPIRVModule.TypePointer(const aStorage:TGUSLUInt32;const aType:TGUSLUInt32):TGUSLUInt32;
var Key:TGUSLUTF8String;
begin
 Key:='pointer '+TGUSLUTF8String(IntToStr(aStorage))+' '+TGUSLUTF8String(IntToStr(aType));
 if not Known(Key,result) then begin
  result:=NewID;
  Append(fGlobals,SpvOpTypePointer,[result,aStorage,aType]);
  Remember(Key,result);
 end;
end;

// Find or emit the SPIR-V function type for the given signature.
function TGUSLSPIRVModule.TypeFunction(const aResult:TGUSLUInt32;const aParameters:TGUSLSPIRVIDs):TGUSLUInt32;
var Key:TGUSLUTF8String;
    Operands:TGUSLWords;
    Index:TGUSLInt32;
begin

 Key:='function '+TGUSLUTF8String(IntToStr(aResult));

 for Index:=0 to length(aParameters)-1 do begin
  Key:=Key+' '+TGUSLUTF8String(IntToStr(aParameters[Index]));
 end;

 if not Known(Key,result) then begin

  result:=NewID;
  Operands:=nil;
  SetLength(Operands,2+length(aParameters));
  Operands[0]:=result;
  Operands[1]:=aResult;

  for Index:=0 to length(aParameters)-1 do begin
   Operands[2+Index]:=aParameters[Index];
  end;

  Append(fGlobals,SpvOpTypeFunction,Operands);
  Remember(Key,result);

 end;

end;

// Return the SPIR-V ID of the signed integer constant.
function TGUSLSPIRVModule.ConstantInt(const aValue:TGUSLInt32):TGUSLUInt32;
var Key:TGUSLUTF8String;
begin

 Key:='int '+TGUSLUTF8String(IntToStr(aValue));

 if not Known(Key,result) then begin

  result:=NewID;
  Append(fGlobals,SpvOpConstant,[TypeInt,result,TGUSLUInt32(aValue)]);
  Remember(Key,result);

  if aValue<>0 then begin
   Remember('nonzero '+TGUSLUTF8String(IntToStr(result)),result);
  end;

  if aValue=-1 then begin
   Remember('minusone '+TGUSLUTF8String(IntToStr(result)),result);
  end;

 end;

end;

// The low word of a 64-bit literal comes first in the instruction stream.
function TGUSLSPIRVModule.ConstantWide(const aBase:TGUSLBase;const aBits:TGUSLInt64):TGUSLUInt32;
var Key:TGUSLUTF8String;
begin
 Key:=TGUSLType.Make(aBase).Name+' '+IntToStr(aBits);
 if not Known(Key,result) then begin
  result:=NewID;
  Append(fGlobals,SpvOpConstant,[TypeScalar(aBase),result,TGUSLUInt32(aBits),TGUSLUInt32(TGUSLUInt64(aBits) shr 32)]);
  Remember(Key,result);
  if aBits<>0 then begin
   Remember('nonzero '+IntToStr(result),result);
  end;
  if (aBase=TGUSLBase.Int64_) and (aBits=-1) then begin
   Remember('minusone '+IntToStr(result),result);
  end;
 end;
end;

// Return the SPIR-V ID of the unsigned integer constant.
function TGUSLSPIRVModule.ConstantUInt(const aValue:TGUSLUInt32):TGUSLUInt32;
var Key:TGUSLUTF8String;
begin

 Key:='uint '+TGUSLUTF8String(IntToStr(aValue));

 if not Known(Key,result) then begin

  result:=NewID;
  Append(fGlobals,SpvOpConstant,[TypeUInt,result,aValue]);
  Remember(Key,result);

  if aValue<>0 then begin
   Remember('nonzero '+TGUSLUTF8String(IntToStr(result)),result);
  end;

 end;

end;

function TGUSLSPIRVModule.ConstantHalf(const aValue:TGUSLFloat):TGUSLUInt32;
var Key:TGUSLUTF8String;
    Bits:TGUSLUInt32;
begin
 Bits:=FloatToHalfBits(aValue);
 Key:='half '+TGUSLUTF8String(IntToHex(Bits,4));
 if not Known(Key,result) then begin
  result:=NewID;
  Append(fGlobals,SpvOpConstant,[TypeScalar(TGUSLBase.Half),result,Bits]);
  Remember(Key,result);
 end;
end;

// Emit the specialization constant with its default value and ID.
function TGUSLSPIRVModule.SpecConstant(const aType:TGUSLType;const aValue:TGUSLUInt64):TGUSLUInt32;
begin

 result:=NewID;

 if aType.Base=TGUSLBase.Bool then begin
  if aValue<>0 then begin
   Append(fGlobals,SpvOpSpecConstantTrue,[TypeBool,result]);
  end else begin
   Append(fGlobals,SpvOpSpecConstantFalse,[TypeBool,result]);
  end;
 end else begin
  if aType.ScalarBytes=8 then begin
   Append(fGlobals,SpvOpSpecConstant,[TypeOf(aType),result,TGUSLUInt32(aValue),TGUSLUInt32(aValue shr 32)]);
  end else begin
   Append(fGlobals,SpvOpSpecConstant,[TypeOf(aType),result,TGUSLUInt32(aValue)]);
  end;
 end;

end;

// Emit a specialization constant assembled from its component IDs.
function TGUSLSPIRVModule.SpecConstantComposite(const aType:TGUSLUInt32;const aParts:TGUSLSPIRVIDs):TGUSLUInt32;
var Operands:TGUSLWords;
    Index:TGUSLInt32;
begin

 result:=NewID;
 Operands:=nil;
 SetLength(Operands,2+length(aParts));
 Operands[0]:=aType;
 Operands[1]:=result;

 for Index:=0 to length(aParts)-1 do begin
  Operands[2+Index]:=aParts[Index];
 end;

 Append(fGlobals,SpvOpSpecConstantComposite,Operands);

end;

function TGUSLSPIRVModule.ConstantFloat(const aValue:TGUSLFloat):TGUSLUInt32;
var Key:TGUSLUTF8String;
    Bits:TGUSLUInt32;
begin
 Move(aValue,Bits,SizeOf(TGUSLUInt32));
 Key:='float '+TGUSLUTF8String(IntToHex(Bits,8));
 if not Known(Key,result) then begin
  result:=NewID;
  Append(fGlobals,SpvOpConstant,[TypeFloat,result,Bits]);
  Remember(Key,result);
 end;
end;

function TGUSLSPIRVModule.ConstantBool(const aValue:boolean):TGUSLUInt32;
begin
 if aValue then begin
  if not Known('true',result) then begin
   result:=NewID;
   Append(fGlobals,SpvOpConstantTrue,[TypeBool,result]);
   Remember('true',result);
  end;
 end else begin
  if not Known('false',result) then begin
   result:=NewID;
   Append(fGlobals,SpvOpConstantFalse,[TypeBool,result]);
   Remember('false',result);
  end;
 end;
end;

// Intern a composite SPIR-V constant and return its result ID.
function TGUSLSPIRVModule.ConstantComposite(const aType:TGUSLUInt32;const aParts:TGUSLSPIRVIDs):TGUSLUInt32;
var Key:TGUSLUTF8String;
    Operands:TGUSLWords;
    Index:TGUSLInt32;
begin

 Key:='composite '+TGUSLUTF8String(IntToStr(aType));

 for Index:=0 to length(aParts)-1 do begin
  Key:=Key+' '+TGUSLUTF8String(IntToStr(aParts[Index]));
 end;

 if not Known(Key,result) then begin

  result:=NewID;
  Operands:=nil;
  SetLength(Operands,2+length(aParts));
  Operands[0]:=aType;
  Operands[1]:=result;

  for Index:=0 to length(aParts)-1 do begin
   Operands[2+Index]:=aParts[Index];
  end;

  Append(fGlobals,SpvOpConstantComposite,Operands);
  Remember(Key,result);

 end;

end;

function TGUSLSPIRVModule.GlobalVariable(const aType:TGUSLUInt32;const aStorage:TGUSLUInt32):TGUSLUInt32;
begin
 result:=NewID;
 Append(fGlobals,SpvOpVariable,[TypePointer(aStorage,aType),result,aStorage]);
end;

procedure TGUSLSPIRVModule.Name(const aID:TGUSLUInt32;const aText:TGUSLUTF8String);
begin
 if fDebugNames then begin
  AppendString(fNames,SpvOpName,[aID],aText,[]);
 end;
end;

procedure TGUSLSPIRVModule.MemberName(const aID,aMember:TGUSLUInt32;const aText:TGUSLUTF8String);
begin
 if fDebugNames then begin
  AppendString(fNames,SpvOpMemberName,[aID,aMember],aText,[]);
 end;
end;

procedure TGUSLSPIRVModule.Decorate(const aID:TGUSLUInt32;const aDecoration:TGUSLUInt32;const aValues:array of TGUSLUInt32);
var Operands:TGUSLWords;
    Index:TGUSLInt32;
begin
 Operands:=nil;
 SetLength(Operands,2+length(aValues));
 Operands[0]:=aID;
 Operands[1]:=aDecoration;
 for Index:=0 to length(aValues)-1 do begin
  Operands[2+Index]:=aValues[Index];
 end;
 Append(fDecorations,SpvOpDecorate,Operands);
end;

// Emit a decoration for one member of a SPIR-V structure.
procedure TGUSLSPIRVModule.MemberDecorate(const aID,aMember:TGUSLUInt32;const aDecoration:TGUSLUInt32;const aValues:array of TGUSLUInt32);
var Operands:TGUSLWords;
    Index:TGUSLInt32;
begin

 Operands:=nil;
 SetLength(Operands,3+length(aValues));
 Operands[0]:=aID;
 Operands[1]:=aMember;
 Operands[2]:=aDecoration;

 for Index:=0 to length(aValues)-1 do begin
  Operands[3+Index]:=aValues[Index];
 end;

 Append(fDecorations,SpvOpMemberDecorate,Operands);

end;

// Declare the capability once in the SPIR-V module.
procedure TGUSLSPIRVModule.Capability(const aCapability:TGUSLUInt32);
var ID:TGUSLUInt32;
    Index,MinimumVersion:TGUSLInt32;
    Extensions:TGUSLUTF8String;
begin

 if not Known('capability '+TGUSLUTF8String(IntToStr(aCapability)),ID) then begin

  // Some capabilities entered core in 1.3. On 1.0 select their extension when one exists.
  if fVersion=TGUSLSPIRVVersion.SPIRV10 then begin
   Index:=GUSLRegistryOperand('Capability','',aCapability);
   if Index>=0 then begin
    Extensions:=GUSLRegistryEnums[Index].Extensions;
    MinimumVersion:=GUSLRegistryEnums[Index].Version;
    case aCapability of
     SpvCapabilityPhysicalStorageBufferAddresses,SpvCapabilityVulkanMemoryModel,SpvCapabilityVulkanMemoryModelDeviceScope,
     SpvCapabilityCooperativeMatrixKHR,5297,6026:begin
      // The physical storage, memory model, cooperative matrix, subgroup partition and rotate extensions require 1.3.
      MinimumVersion:=13;
      Extensions:='';
     end;
     else begin
     end;
    end;
    if (MinimumVersion>10) and (Extensions='') then begin
     raise EGUSLError.Create(string(GUSLRegistryEnums[Index].Name)+' requires SPIR-V 1.'+IntToStr(MinimumVersion mod 10)+' or newer');
    end;
    if MinimumVersion=13 then begin
     Extension(GUSLRegistryNext(Extensions));
    end;
   end;
  end;

  Remember('capability '+TGUSLUTF8String(IntToStr(aCapability)),aCapability);
  Append(fCapabilities,SpvOpCapability,[aCapability]);

  if length(fCapabilityList)<=fCountCapabilities then begin
   SetLength(fCapabilityList,(fCountCapabilities*2)+8);
  end;

  fCapabilityList[fCountCapabilities]:=aCapability;
  inc(fCountCapabilities);

 end;

end;

// Declare the extension once in the SPIR-V module.
procedure TGUSLSPIRVModule.Extension(const aName:TGUSLUTF8String);
var ID:TGUSLUInt32;
begin

 if not Known('extension '+aName,ID) then begin

  Remember('extension '+aName,0);
  AppendString(fExtensions,SpvOpExtension,[],aName,[]);

  if length(fExtensionList)<=fCountExtensions then begin
   SetLength(fExtensionList,(fCountExtensions*2)+4);
  end;

  fExtensionList[fCountExtensions]:=aName;
  inc(fCountExtensions);

 end;

end;

procedure TGUSLSPIRVModule.EntryPoint(const aModel:TGUSLUInt32;const aFunction:TGUSLUInt32;const aName:TGUSLUTF8String;const aInterface:TGUSLSPIRVIDs);
begin
 AppendString(fEntries,SpvOpEntryPoint,[aModel,aFunction],aName,aInterface);
end;

// A mode such as OriginUpperLeft can be requested by both the entry point and the shader.
procedure TGUSLSPIRVModule.AppendExecutionMode(const aOpcode:TGUSLUInt32;const aOperands:TGUSLWords);
var Offset,Count:TGUSLInt32;
begin
 Offset:=0;
 while Offset<fModes.Count do begin
  Count:=fModes.Words[Offset] shr 16;
  if (((fModes.Words[Offset] and $ffff)=aOpcode) and (Count=length(aOperands)+1)) and
     CompareMem(@fModes.Words[Offset+1],@aOperands[0],length(aOperands)*SizeOf(TGUSLUInt32)) then begin
   exit;
  end;
  inc(Offset,Count);
 end;
 Append(fModes,aOpcode,aOperands);
end;

procedure TGUSLSPIRVModule.ExecutionMode(const aFunction,aMode:TGUSLUInt32;const aOperands:array of TGUSLUInt32);
var Operands:TGUSLWords;
    Index:TGUSLInt32;
begin
 Operands:=nil;
 SetLength(Operands,2+length(aOperands));
 Operands[0]:=aFunction;
 Operands[1]:=aMode;
 for Index:=0 to length(aOperands)-1 do begin
  Operands[2+Index]:=aOperands[Index];
 end;
 AppendExecutionMode(SpvOpExecutionMode,Operands);
end;

procedure TGUSLSPIRVModule.AddFunction(const aHead,aVariables,aBody:TGUSLSPIRVSection);
begin
 fFunctions.AddSection(aHead);
 fFunctions.AddSection(aVariables);
 fFunctions.AddSection(aBody);
 Append(fFunctions,SpvOpFunctionEnd,[]);
end;

// The header, then the sections in the order SPIR-V wants them: capabilities, extensions, imports, the memory model,
// entries, their modes, names, decorations, types, constants and globals, functions
function TGUSLSPIRVModule.Words:TGUSLWords;
var All,MemoryModel:TGUSLSPIRVSection;
    AddressingModel,CapabilityID:TGUSLUInt32;
begin

 MemoryModel.Clear;

 if Known('capability '+IntToStr(SpvCapabilityPhysicalStorageBufferAddresses),CapabilityID) then begin
  AddressingModel:=SpvAddressingModelPhysicalStorageBuffer64;
 end else begin
  AddressingModel:=0;
 end;
 if fVulkanMemoryModel then begin
  Append(MemoryModel,SpvOpMemoryModel,[AddressingModel,3]);
 end else begin
  Append(MemoryModel,SpvOpMemoryModel,[AddressingModel,1]);
 end;

 All.Clear;
 All.Add(SpvMagic);
 All.Add(GUSLSPIRVVersionWord(fVersion));
 All.Add(0);
 All.Add(fBound);
 All.Add(0);
 All.AddSection(fCapabilities);
 All.AddSection(fExtensions);
 All.AddSection(fImports);
 All.AddSection(MemoryModel);
 All.AddSection(fEntries);
 All.AddSection(fModes);
 All.AddSection(fNames);
 All.AddSection(fDecorations);
 All.AddSection(fGlobals);
 All.AddSection(fFunctions);
 result:=Copy(All.Words,0,All.Count);

end;

type { TGUSLSPIRVPointer }

     // Where a value can be stored: a pointer, the type of what it points to (perhaps of 8 or 16 bits), its storage
     // class, and whether a struct there is laid out for the host
     TGUSLSPIRVPointer=record
      ID:TGUSLUInt32;
      PointerType:TGUSLType;
      // A stage struct has a separate SPIR-V variable for each location.
      FirstSlot:TGUSLInt32;
      ElementIndex:TGUSLUInt32;
      Storage:TGUSLUInt32;
      LaidOut:boolean;
      Layout:TGUSLBlockLayout;
      Alignment:TGUSLUInt32;
      NonUniform:boolean;
      MemoryQualifiers:TGUSLMemoryQualifiers;
     end;

     // Destination pointers retained until output parameters are copied back.
     TGUSLSPIRVPointers=array of TGUSLSPIRVPointer;

     // Branch targets for break and continue in an active loop.
     TGUSLSPIRVLoop=record
      Merge:TGUSLUInt32;
      Continue_:TGUSLUInt32;
     end;

     PGUSLSPIRVLoop=^TGUSLSPIRVLoop;

     TGUSLSPIRVLoops=array of TGUSLSPIRVLoop;

     TGUSLSPIRVBuiltinIDs=array[TGUSLBuiltinVariable] of TGUSLUInt32;

     // Lowers a checked shader program into SPIR-V declarations and instructions.
     { TGUSLSPIRVWriter }

     TGUSLSPIRVWriter=class
      private
       fProgram:TGUSLProgram;
       fIR:TGUSLIRFunction;
       fIRModule:TGUSLIRModule;
       fIRVersions:TGUSLIRLocalVersions;
       fIRValues:TGUSLSPIRVIDs;
       fOptions:TGUSLOptions;
       fSingleInvocationWorkgroup:boolean;
       fModule:TGUSLSPIRVModule;
       // The variables of the function written now, which stand at the start of its first block, and its body
       fVariables:TGUSLSPIRVSection;
       fBody:TGUSLSPIRVSection;
       // Whether the block written now is ended
       fEnded:boolean;
       fCurrentLabel:TGUSLUInt32;
       fLoops:TGUSLSPIRVLoops;
       fLoopCount:TGUSLInt32;
       fFunctionIDs:TGUSLSPIRVIDs;
       fVariableIDs:TGUSLSPIRVIDs;
       fCountVariableIDs:TGUSLInt32;
       // The global variables of the buffers, of the push constants, of the shared arrays, the spec constants, the
       // built-ins read, and the global variables the entry point lists
       fBufferIDs:TGUSLSPIRVIDs;
       fBufferStorage:TGUSLUInt32;
       fDescriptorIDs:TGUSLSPIRVIDs;
       fPushID:TGUSLUInt32;
       fSharedIDs:TGUSLSPIRVIDs;
       fStageIDs,fRayIDs,fParameterIDs:TGUSLSPIRVIDs;
       fSPIRVGlobalIDs:TGUSLSPIRVIDs;
       fPositionID,fPayloadID:TGUSLUInt32;
       fSpecIDs:TGUSLSPIRVIDs;
       fBuiltinIDs:TGUSLSPIRVBuiltinIDs;
       fInterface:TGUSLSPIRVIDs;
       fCountInterface:TGUSLInt32;
       // What is written now, for where a fault stands
       fNode:TGUSLIRSource;
       fUpdateTarget:TGUSLOperand;
       fUpdatePointer:TGUSLSPIRVPointer;
       procedure Fail(const aMessage:string);
       procedure RequireFloat16;
       procedure AddInterface(const aID:TGUSLUInt32);
       procedure Code(const aOpcode:TGUSLUInt32;const aOperands:array of TGUSLUInt32);
       function Result_(const aOpcode:TGUSLUInt32;const aType:TGUSLUInt32;const aOperands:array of TGUSLUInt32):TGUSLUInt32;
       function ExtInst(const aType:TGUSLUInt32;const aInstruction:TGUSLUInt32;const aOperands:array of TGUSLUInt32):TGUSLUInt32;
       procedure Label_(const aID:TGUSLUInt32);
       procedure Branch(const aTarget:TGUSLUInt32);
       function LocalVariable(const aType:TGUSLType):TGUSLUInt32;
       function VariableOf(const aVariable:TGUSLVariable):TGUSLSPIRVPointer;
       function BuiltinOf(const aBuiltin:TGUSLBuiltinVariable):TGUSLUInt32;
       function Splat(const aValue:TGUSLUInt32;const aType:TGUSLType):TGUSLUInt32;
       function Convert(const aValue:TGUSLUInt32;const aFrom,aTo:TGUSLType):TGUSLUInt32;
       function ConvertStruct(const aValue:TGUSLUInt32;const aType:TGUSLType;const aFromLaidOut:boolean;const aLayout:TGUSLBlockLayout=TGUSLBlockLayout.STD430):TGUSLUInt32;
       function HalfConstant(const aValue:TGUSLFloat):TGUSLUInt32;
       function Select(const aCondition:TGUSLUInt32;const aConditionType:TGUSLType;const aIfTrue,aIfFalse:TGUSLUInt32;const aType:TGUSLType):TGUSLUInt32;
       function HasPointer(const aExpression:TGUSLOperand):boolean;
       function StagePointer(const aType:TGUSLType;const aSlot:TGUSLInt32;const aIndex:TGUSLUInt32):TGUSLSPIRVPointer;
       function StageMember(const aPointer:TGUSLSPIRVPointer;const aMember:TGUSLInt32):TGUSLSPIRVPointer;
       function PointerOf(const aExpression:TGUSLOperand):TGUSLSPIRVPointer;
       procedure PrepareUpdate(const aTarget:TGUSLOperand);
       function PreviousValue(const aTarget:TGUSLOperand):TGUSLUInt32;
       function PhysicalPointer(const aAddress,aIndex:TGUSLUInt32;const aElement:TGUSLType;
                                const aAlignment:TGUSLUInt32;const aWordPair:boolean):TGUSLSPIRVPointer;
       function Load(const aPointer:TGUSLSPIRVPointer):TGUSLUInt32;
       procedure StoreTo(const aPointer:TGUSLSPIRVPointer;const aValue:TGUSLUInt32);
       procedure Store(const aTarget:TGUSLOperand;const aValue:TGUSLUInt32);
       function Arithmetic(const aOperator:TGUSLBinaryOperator;const aType:TGUSLType;const aLeft,aRight:TGUSLUInt32):TGUSLUInt32;
       function Shift(const aOperator:TGUSLBinaryOperator;const aType,aShiftType:TGUSLType;const aLeft,aRight:TGUSLUInt32):TGUSLUInt32;
       function Compare(const aOperator:TGUSLBinaryOperator;const aOperandType:TGUSLType;const aResultType:TGUSLType;const aLeft,aRight:TGUSLUInt32):TGUSLUInt32;
       function Expression(const aExpression:TGUSLOperand):TGUSLUInt32;
       function Binary(const aBinary:TGUSLOperand):TGUSLUInt32;
       function Logical(const aBinary:TGUSLOperand):TGUSLUInt32;
       function ConditionalValue(const aConditional:TGUSLOperand):TGUSLUInt32;
       function Call(const aCall:TGUSLOperand):TGUSLUInt32;
       function Sample(const aCall:TGUSLOperand):TGUSLUInt32;
       function ResourceValue(const aOperand:TGUSLOperand;const aAddressOnly:boolean=false):TGUSLUInt32;
       function UniformPointer(const aVariable:TGUSLVariable;const aIndex:TGUSLUInt32):TGUSLSPIRVPointer;
       function Atomic(const aCall:TGUSLOperand):TGUSLUInt32;
       procedure CooperativeMatrix(const aCall:TGUSLOperand);
       function Builtin(const aCall:TGUSLOperand;const aArguments:TGUSLSPIRVIDs):TGUSLUInt32;
       function DotPacked(const aSigned:boolean;const aLeft,aRight:TGUSLUInt32):TGUSLUInt32;
       function Construct(const aCall:TGUSLOperand;const aArguments:TGUSLSPIRVIDs):TGUSLUInt32;
       procedure Statement(const aStatement:TGUSLStatement);
       procedure WriteFunction(const aFunction:TGUSLFunction);
       procedure WriteIRBody(const aFirst:TGUSLUInt32);
       procedure WriteIRGraph(const aFunction:TGUSLFunction;const aFirst:TGUSLUInt32);
       procedure WriteResources;
       procedure WriteRayResources;
       function RayTransformType:TGUSLUInt32;
       function ExpandRayTransform(const aMatrix:TGUSLUInt32):TGUSLUInt32;
       function RayCall(const aCall:TGUSLOperand):TGUSLUInt32;
       procedure WriteStageInterface;
       procedure WriteEntry;
      public
       constructor Create(const aProgram:TGUSLProgram); reintroduce;
       destructor Destroy; override;
       function Write:TGUSLWords;
       property Module:TGUSLSPIRVModule read fModule;
     end;

{ TGUSLSPIRVWriter }

// Create the target SPIR-V module and prepare its emission sections.
constructor TGUSLSPIRVWriter.Create(const aProgram:TGUSLProgram);
var Builtin:TGUSLBuiltinVariable;
    Extent:TGUSLKernelSize;
begin

 inherited Create;
 fProgram:=aProgram;
 fOptions:=aProgram.Options;
 if fOptions.Version=TGUSLSPIRVVersion.SPIRV10 then begin
  fBufferStorage:=SpvStorageUniform;
 end else begin
  fBufferStorage:=SpvStorageStorageBuffer;
 end;
 fSingleInvocationWorkgroup:=aProgram.EntryPoint.Stage=TGUSLStage.Compute;
 for Extent in aProgram.EntryPoint.KernelSizes do begin
  if assigned(Extent.Spec) or (Extent.Value<>1) then begin
   fSingleInvocationWorkgroup:=false;
  end;
 end;
 fModule:=TGUSLSPIRVModule.Create(fOptions.Version,fOptions.DebugNames);
 fVariables.Clear;
 fBody.Clear;
 fEnded:=false;
 fLoops:=nil;
 fLoopCount:=0;
 fFunctionIDs:=nil;
 fVariableIDs:=nil;
 fCountVariableIDs:=0;
 fBufferIDs:=nil;
 fPushID:=0;
 fSharedIDs:=nil;
 fSpecIDs:=nil;

 for Builtin:=Low(TGUSLBuiltinVariable) to High(TGUSLBuiltinVariable) do begin
  fBuiltinIDs[Builtin]:=0;
 end;

 fInterface:=nil;
 fCountInterface:=0;
 fNode:=Default(TGUSLIRSource);

end;

destructor TGUSLSPIRVWriter.Destroy;
begin
 FreeAndNil(fModule);
 inherited Destroy;
end;

procedure TGUSLSPIRVWriter.Fail(const aMessage:string);
begin
 if fNode.Position.Line>0 then begin
  raise EGUSLError.CreateAt(fNode.Position,aMessage,fNode.Module);
 end else begin
  raise EGUSLError.CreateAt(TGUSLPosition.Create(1,1),aMessage,'');
 end;
end;

// Halves computed with, not only read, written and converted
procedure TGUSLSPIRVWriter.RequireFloat16;
begin
 if not (TGUSLCapability.Float16 in fOptions.Capabilities) then begin
  Fail('Computing with halves needs the capability Float16, which the device has not; float(...) makes a half a float');
 end;
 fModule.Capability(SpvCapabilityFloat16);
end;

procedure TGUSLSPIRVWriter.AddInterface(const aID:TGUSLUInt32);
begin
 if length(fInterface)<=fCountInterface then begin
  SetLength(fInterface,(fCountInterface*2)+16);
 end;
 fInterface[fCountInterface]:=aID;
 inc(fCountInterface);
end;

procedure TGUSLSPIRVWriter.Code(const aOpcode:TGUSLUInt32;const aOperands:array of TGUSLUInt32);
begin
 if not fEnded then begin
  fModule.Append(fBody,aOpcode,aOperands);
 end;
end;

// Emit a typed instruction and return its newly allocated result ID.
function TGUSLSPIRVWriter.Result_(const aOpcode:TGUSLUInt32;const aType:TGUSLUInt32;const aOperands:array of TGUSLUInt32):TGUSLUInt32;
var Operands:TGUSLWords;
    Index:TGUSLInt32;
begin

 if ((aOpcode<>SpvOpLoad) and (aOpcode<>SpvOpFConvert)) and fModule.IsHalfType(aType) then begin
  RequireFloat16;
 end;

 result:=fModule.NewID;
 Operands:=nil;
 SetLength(Operands,2+length(aOperands));
 Operands[0]:=aType;
 Operands[1]:=result;

 for Index:=0 to length(aOperands)-1 do begin
  Operands[2+Index]:=aOperands[Index];
 end;

 Code(aOpcode,Operands);
 if fProgram.Precise and (aOpcode in [SpvOpFNegate,SpvOpFAdd,SpvOpFSub,SpvOpFMul,SpvOpFDiv,SpvOpFMod,
                                     SpvOpVectorTimesScalar..SpvOpDot]) then begin
  fModule.Decorate(result,SpvDecorationNoContraction,[]);
 end;

end;

function TGUSLSPIRVWriter.ExtInst(const aType:TGUSLUInt32;const aInstruction:TGUSLUInt32;const aOperands:array of TGUSLUInt32):TGUSLUInt32;
var Operands:TGUSLWords;
    Index:TGUSLInt32;
begin
 Operands:=nil;
 SetLength(Operands,2+length(aOperands));
 Operands[0]:=fModule.fGLSL;
 Operands[1]:=aInstruction;
 for Index:=0 to length(aOperands)-1 do begin
  Operands[2+Index]:=aOperands[Index];
 end;
 result:=Result_(SpvOpExtInst,aType,Operands);
end;

procedure TGUSLSPIRVWriter.Label_(const aID:TGUSLUInt32);
begin
 fCurrentLabel:=aID;
 fEnded:=false;
 Code(SpvOpLabel,[aID]);
end;

procedure TGUSLSPIRVWriter.Branch(const aTarget:TGUSLUInt32);
begin
 Code(SpvOpBranch,[aTarget]);
 fEnded:=true;
end;

// A variable of the function, at the start of its first block
function TGUSLSPIRVWriter.LocalVariable(const aType:TGUSLType):TGUSLUInt32;
begin
 if aType.ContainsHalf then begin
  RequireFloat16;
 end;
 result:=fModule.NewID;
 fModule.Append(fVariables,SpvOpVariable,[fModule.TypePointer(SpvStorageFunction,fModule.TypeOf(aType)),result,SpvStorageFunction]);
end;

// Resolve a shader variable to its SPIR-V storage ID.
function TGUSLSPIRVWriter.VariableOf(const aVariable:TGUSLVariable):TGUSLSPIRVPointer;
begin

 if aVariable.Number<0 then begin

  aVariable.Number:=fCountVariableIDs;

  if length(fVariableIDs)<=fCountVariableIDs then begin
   SetLength(fVariableIDs,(fCountVariableIDs*2)+64);
  end;

  inc(fCountVariableIDs);

  if aVariable.ModuleVariable then begin

   if aVariable.VariableType.ContainsHalf then begin
    RequireFloat16;
   end;

   fVariableIDs[aVariable.Number]:=fModule.GlobalVariable(fModule.TypeOf(aVariable.VariableType),SpvStoragePrivate);
   fModule.Name(fVariableIDs[aVariable.Number],aVariable.Name);
   AddInterface(fVariableIDs[aVariable.Number]);

  end else begin
   fVariableIDs[aVariable.Number]:=LocalVariable(aVariable.VariableType);
  end;

 end;

 result.ID:=fVariableIDs[aVariable.Number];
 result.PointerType:=aVariable.VariableType;
 result.LaidOut:=false;
 result.Layout:=TGUSLBlockLayout.STD430;
 result.NonUniform:=false;

 if aVariable.ModuleVariable then begin
  result.Storage:=SpvStoragePrivate;
 end else begin
  result.Storage:=SpvStorageFunction;
 end;

end;

// The input variable of a value of the device, made where it is first read
function TGUSLSPIRVWriter.BuiltinOf(const aBuiltin:TGUSLBuiltinVariable):TGUSLUInt32;
var Decoration:TGUSLUInt32;
    Variable:TGUSLVariable;
begin

 result:=fBuiltinIDs[aBuiltin];

 if result<>0 then begin
  exit;
 end;

 // Choose the SPIR-V builtin decoration and its input type.
 case aBuiltin of
  TGUSLBuiltinVariable.VertexIndex:begin
   Decoration:=SpvBuiltInVertexIndex;
  end;
  TGUSLBuiltinVariable.InstanceIndex:begin
   Decoration:=SpvBuiltInInstanceIndex;
  end;
  TGUSLBuiltinVariable.FragCoord:begin
   Decoration:=SpvBuiltInFragCoord;
  end;
  TGUSLBuiltinVariable.FrontFacing:begin
   Decoration:=SpvBuiltInFrontFacing;
  end;
  TGUSLBuiltinVariable.SampleID,TGUSLBuiltinVariable.SamplePosition:begin
   fModule.Capability(35); // SampleRateShading
   Decoration:=18+ord(aBuiltin=TGUSLBuiltinVariable.SamplePosition);
  end;
  TGUSLBuiltinVariable.ViewIndex:begin
   fModule.Capability(4439); // MultiView
   Decoration:=4440;
  end;
  TGUSLBuiltinVariable.HelperInvocation:begin
   Decoration:=23;
  end;
  TGUSLBuiltinVariable.FragDepth:begin
   Decoration:=22;
  end;
  TGUSLBuiltinVariable.PointSize:begin
   Decoration:=1;
  end;
  TGUSLBuiltinVariable.ClipDistance:begin
   fModule.Capability(32);
   Decoration:=3;
  end;
  TGUSLBuiltinVariable.CullDistance:begin
   fModule.Capability(33);
   Decoration:=4;
  end;
  TGUSLBuiltinVariable.BaseVertex..TGUSLBuiltinVariable.DrawID:begin
   fModule.Capability(4427); // DrawParameters
   if fOptions.Version<TGUSLSPIRVVersion.SPIRV13 then begin
    fModule.Extension('SPV_KHR_shader_draw_parameters');
   end;
   Decoration:=(4424+ord(aBuiltin))-ord(TGUSLBuiltinVariable.BaseVertex);
  end;
  TGUSLBuiltinVariable.PointCoord:begin
   Decoration:=16;
  end;
  TGUSLBuiltinVariable.PrimitiveID:begin
   fModule.Capability(2); // Geometry permits PrimitiveId in fragment shaders.
   Decoration:=7;
  end;
  TGUSLBuiltinVariable.Layer,TGUSLBuiltinVariable.ViewportIndex:begin
   Decoration:=9+ord(aBuiltin=TGUSLBuiltinVariable.ViewportIndex);
   if fOptions.Version<TGUSLSPIRVVersion.SPIRV15 then begin
    fModule.Extension('SPV_EXT_shader_viewport_index_layer');
    fModule.Capability(5254);
   end else begin
    fModule.Capability(69+ord(aBuiltin=TGUSLBuiltinVariable.ViewportIndex));
   end;
  end;
  TGUSLBuiltinVariable.SampleMaskIn,TGUSLBuiltinVariable.SampleMask:begin
   Decoration:=20;
  end;
  TGUSLBuiltinVariable.BaryCoord,TGUSLBuiltinVariable.BaryCoordNoPersp:begin
   fModule.Extension('SPV_KHR_fragment_shader_barycentric');
   fModule.Capability(5284);
   Decoration:=5286+ord(aBuiltin=TGUSLBuiltinVariable.BaryCoordNoPersp);
  end;
  TGUSLBuiltinVariable.GlobalID:begin
   Decoration:=SpvBuiltInGlobalInvocationID;
  end;
  TGUSLBuiltinVariable.LocalID:begin
   Decoration:=SpvBuiltInLocalInvocationID;
  end;
  TGUSLBuiltinVariable.GroupID:begin
   Decoration:=SpvBuiltInWorkgroupID;
  end;
  TGUSLBuiltinVariable.GroupCount:begin
   Decoration:=SpvBuiltInNumWorkgroups;
  end;
  TGUSLBuiltinVariable.LocalIndex:begin
   Decoration:=SpvBuiltInLocalInvocationIndex;
  end;
  TGUSLBuiltinVariable.SubgroupSize:begin
   Decoration:=SpvBuiltInSubgroupSize;
  end;
  TGUSLBuiltinVariable.SubgroupInvocation:begin
   Decoration:=SpvBuiltInSubgroupLocalInvocationID;
  end;
  TGUSLBuiltinVariable.SubgroupID:begin
   Decoration:=SpvBuiltInSubgroupID;
  end;
  else begin
   Decoration:=SpvBuiltInNumSubgroups;
  end;
 end;

 // Declare any subgroup capabilities required by this builtin.
 if aBuiltin in [TGUSLBuiltinVariable.SubgroupSize,TGUSLBuiltinVariable.SubgroupInvocation,TGUSLBuiltinVariable.SubgroupID,
                 TGUSLBuiltinVariable.SubgroupCount] then begin
  fModule.Capability(SpvCapabilityGroupNonUniform);
 end;

 Variable:=fProgram.Builtins[aBuiltin];
 if Variable.ReadOnly then begin
  result:=fModule.GlobalVariable(fModule.TypeOf(Variable.VariableType),SpvStorageInput);
 end else begin
  result:=fModule.GlobalVariable(fModule.TypeOf(Variable.VariableType),SpvStorageOutput);
 end;
 if (fProgram.EntryPoint.Stage=TGUSLStage.Fragment) and
    (aBuiltin in [TGUSLBuiltinVariable.SampleID,TGUSLBuiltinVariable.ViewIndex,TGUSLBuiltinVariable.SampleMaskIn,
                  TGUSLBuiltinVariable.PrimitiveID,TGUSLBuiltinVariable.Layer,TGUSLBuiltinVariable.ViewportIndex]) then begin
  fModule.Decorate(result,SpvDecorationFlat,[]);
 end;
 fModule.Decorate(result,SpvDecorationBuiltIn,[Decoration]);
 fModule.Name(result,Variable.Name);
 fBuiltinIDs[aBuiltin]:=result;
 AddInterface(result);

end;

function TGUSLSPIRVWriter.Splat(const aValue:TGUSLUInt32;const aType:TGUSLType):TGUSLUInt32;
var Parts:TGUSLWords;
    Index:TGUSLInt32;
begin
 Parts:=nil;
 SetLength(Parts,aType.Size);
 for Index:=0 to aType.Size-1 do begin
  Parts[Index]:=aValue;
 end;
 result:=Result_(SpvOpCompositeConstruct,fModule.TypeOf(aType),Parts);
end;

// An int to a float and back, a bool to a number and a number to a bool, a scalar to a vector of it
function TGUSLSPIRVWriter.Convert(const aValue:TGUSLUInt32;const aFrom,aTo:TGUSLType):TGUSLUInt32;
var Scalar:TGUSLType;
    Value:TGUSLUInt32;
begin

 if aFrom.Equals(aTo) then begin
  result:=aValue;
  exit;
 end;

 Value:=aValue;

 if (aFrom.IsScalar and (aTo.Size>1)) and not aTo.Matrix then begin
  Value:=Convert(aValue,aFrom,aTo.ScalarType);
  result:=Splat(Value,aTo);
  exit;
 end;

 Scalar:=aTo;

 // A half to anything else through a float, anything else to a half through a float, so that a half is only converted
 if (aFrom.Base=TGUSLBase.Half) and (aTo.Base<>TGUSLBase.Half) then begin
  Value:=Result_(SpvOpFConvert,fModule.TypeOf(aFrom.WithBase(TGUSLBase.Float)),[Value]);
  result:=Convert(Value,aFrom.WithBase(TGUSLBase.Float),aTo);
  exit;
 end;

 if (aTo.Base=TGUSLBase.Half) and (aFrom.Base<>TGUSLBase.Half) then begin
  Value:=Convert(Value,aFrom,aTo.WithBase(TGUSLBase.Float));
  result:=Result_(SpvOpFConvert,fModule.TypeOf(aTo),[Value]);
  exit;
 end;

 // Select the conversion instruction for the destination scalar type.
 if aFrom.IsInteger and aTo.IsInteger then begin
  if aFrom.ScalarBytes=aTo.ScalarBytes then begin
   result:=Result_(SpvOpBitcast,fModule.TypeOf(aTo),[Value]);
  end else if aFrom.Base in [TGUSLBase.Int,TGUSLBase.Int64_] then begin
   result:=Result_(SpvOpSConvert,fModule.TypeOf(aTo),[Value]);
  end else begin
   // OpUConvert requires an unsigned result; the destination may reinterpret those bits as signed.
   Scalar:=aTo;
   if aTo.Base=TGUSLBase.Int then begin
    Scalar:=aTo.WithBase(TGUSLBase.UInt);
   end else if aTo.Base=TGUSLBase.Int64_ then begin
    Scalar:=aTo.WithBase(TGUSLBase.UInt64_);
   end;
   result:=Result_(SpvOpUConvert,fModule.TypeOf(Scalar),[Value]);
   if Scalar.Base<>aTo.Base then begin
    result:=Result_(SpvOpBitcast,fModule.TypeOf(aTo),[result]);
   end;
  end;
  exit;
 end;
 case aTo.Base of
  TGUSLBase.Float,TGUSLBase.Double_:begin
   if aFrom.Base in [TGUSLBase.Int,TGUSLBase.Int64_] then begin
    result:=Result_(SpvOpConvertSToF,fModule.TypeOf(Scalar),[Value]);
   end else if aFrom.Base in [TGUSLBase.UInt,TGUSLBase.UInt64_] then begin
    result:=Result_(SpvOpConvertUToF,fModule.TypeOf(Scalar),[Value]);
   end else if aFrom.Base in [TGUSLBase.Float,TGUSLBase.Double_] then begin
    result:=Result_(SpvOpFConvert,fModule.TypeOf(Scalar),[Value]);
   end else if aFrom.Base=TGUSLBase.Bool then begin
    result:=Result_(SpvOpSelect,fModule.TypeOf(Scalar),[Value,Convert(fModule.ConstantFloat(1.0),TGUSLType.FloatType,Scalar),
                                                        Convert(fModule.ConstantFloat(0.0),TGUSLType.FloatType,Scalar)]);
   end else begin
    result:=Value;
   end;
  end;
  TGUSLBase.Int,TGUSLBase.Int64_:begin
   if aFrom.Base in [TGUSLBase.Float,TGUSLBase.Double_] then begin
    result:=Result_(SpvOpConvertFToS,fModule.TypeOf(Scalar),[Value]);
   end else if aFrom.Base=TGUSLBase.UInt then begin
    result:=Result_(SpvOpBitcast,fModule.TypeOf(Scalar),[Value]);
   end else if aFrom.Base=TGUSLBase.Bool then begin
    result:=Result_(SpvOpSelect,fModule.TypeOf(Scalar),[Value,Convert(fModule.ConstantInt(1),TGUSLType.IntType,Scalar),
                                                        Convert(fModule.ConstantInt(0),TGUSLType.IntType,Scalar)]);
   end else begin
    result:=Value;
   end;
  end;
  TGUSLBase.UInt,TGUSLBase.UInt64_:begin
   if aFrom.Base in [TGUSLBase.Float,TGUSLBase.Double_] then begin
    result:=Result_(SpvOpConvertFToU,fModule.TypeOf(Scalar),[Value]);
   end else if aFrom.Base=TGUSLBase.Int then begin
    result:=Result_(SpvOpBitcast,fModule.TypeOf(Scalar),[Value]);
   end else if aFrom.Base=TGUSLBase.Bool then begin
    result:=Result_(SpvOpSelect,fModule.TypeOf(Scalar),[Value,Convert(fModule.ConstantUInt(1),TGUSLType.UIntType,Scalar),
                                                        Convert(fModule.ConstantUInt(0),TGUSLType.UIntType,Scalar)]);
   end else begin
    result:=Value;
   end;
  end;
  TGUSLBase.Bool:begin
   if aFrom.Base in [TGUSLBase.Float,TGUSLBase.Double_] then begin
    result:=Result_(SpvOpFUnordNotEqual,fModule.TypeOf(Scalar),[Value,Convert(fModule.ConstantFloat(0.0),TGUSLType.FloatType,aFrom)]);
   end else if aFrom.Base=TGUSLBase.UInt then begin
    result:=Result_(SpvOpINotEqual,fModule.TypeOf(Scalar),[Value,Convert(fModule.ConstantUInt(0),TGUSLType.UIntType,aFrom)]);
   end else begin
    result:=Result_(SpvOpINotEqual,fModule.TypeOf(Scalar),[Value,Convert(fModule.ConstantInt(0),TGUSLType.IntType,aFrom)]);
   end;
  end;
  else begin
   result:=Value;
  end;
 end;

end;

// A struct laid out for the host as a plain one, or the other way, member by member
function TGUSLSPIRVWriter.ConvertStruct(const aValue:TGUSLUInt32;const aType:TGUSLType;const aFromLaidOut:boolean;const aLayout:TGUSLBlockLayout):TGUSLUInt32;
var Parts:TGUSLSPIRVIDs;
    Index:TGUSLInt32;
    MemberType:TGUSLType;
begin

 Parts:=nil;
 if aType.ArrayLength>0 then begin
  SetLength(Parts,aType.ArrayLength);
 end else begin
  SetLength(Parts,aType.Struct.Count);
 end;
 for Index:=0 to length(Parts)-1 do begin
  if aType.ArrayLength>0 then begin
   MemberType:=aType.ElementType;
  end else begin
   MemberType:=aType.StorageMemberType(Index);
  end;
  Parts[Index]:=Result_(SpvOpCompositeExtract,fModule.TypeOf(MemberType,aFromLaidOut,aLayout),[aValue,TGUSLUInt32(Index)]);

  if MemberType.IsStruct or (MemberType.ArrayLength>0) then begin
   Parts[Index]:=ConvertStruct(Parts[Index],MemberType,aFromLaidOut,aLayout);
  end;

 end;

 result:=Result_(SpvOpCompositeConstruct,fModule.TypeOf(aType,not aFromLaidOut,aLayout),Parts);

end;

// A half number: a constant of a half where halves are computed with, else a float converted
function TGUSLSPIRVWriter.HalfConstant(const aValue:TGUSLFloat):TGUSLUInt32;
begin
 if TGUSLCapability.Float16 in fOptions.Capabilities then begin
  fModule.Capability(SpvCapabilityFloat16);
  result:=fModule.ConstantHalf(aValue);
 end else begin
  result:=Result_(SpvOpFConvert,fModule.TypeScalar(TGUSLBase.Half),[fModule.ConstantFloat(aValue)]);
 end;
end;

// ?: as a select. SPIR-V 1.0 selects between vectors only by a condition of as many components and never between
// matrices: a bool is made a vector of itself, and a matrix is chosen column by column
function TGUSLSPIRVWriter.Select(const aCondition:TGUSLUInt32;const aConditionType:TGUSLType;const aIfTrue,aIfFalse:TGUSLUInt32;const aType:TGUSLType):TGUSLUInt32;
var Columns:TGUSLSPIRVIDs;
    Index:TGUSLInt32;
    Condition,ColumnType:TGUSLUInt32;
    Splat:TGUSLSPIRVIDs;
begin

 Condition:=aCondition;

 if aType.Base=TGUSLBase.BufferReference then begin
  result:=Select(aCondition,aConditionType,aIfTrue,aIfFalse,TGUSLType.Make(TGUSLBase.UInt,2));
  exit;
 end;

 if (aConditionType.Size=1) and (aType.Size>1) then begin

  Splat:=nil;
  SetLength(Splat,aType.ColumnType.Size);
  if not aType.Matrix then begin
   SetLength(Splat,aType.Size);
  end;

  for Index:=0 to length(Splat)-1 do begin
   Splat[Index]:=aCondition;
  end;

  Condition:=Result_(SpvOpCompositeConstruct,fModule.TypeOf(TGUSLType.Make(TGUSLBase.Bool,length(Splat))),Splat);

 end;

 if aType.Matrix then begin

  ColumnType:=fModule.TypeOf(aType.ColumnType);
  Columns:=nil;
  SetLength(Columns,aType.Size);

  for Index:=0 to aType.Size-1 do begin
   Columns[Index]:=Result_(SpvOpSelect,ColumnType,[Condition,Result_(SpvOpCompositeExtract,ColumnType,[aIfTrue,TGUSLUInt32(Index)]),
                                                     Result_(SpvOpCompositeExtract,ColumnType,[aIfFalse,TGUSLUInt32(Index)])]);
  end;

  result:=Result_(SpvOpCompositeConstruct,fModule.TypeOf(aType),Columns);

 end else begin
  result:=Result_(SpvOpSelect,fModule.TypeOf(aType),[Condition,aIfTrue,aIfFalse]);
 end;

end;

// Whether an expression stands somewhere a pointer reaches: a variable, an element of a buffer or a shared array, a
// push constant, a value of the device, a member, a component or a column of one of them
function TGUSLSPIRVWriter.HasPointer(const aExpression:TGUSLOperand):boolean;
var Member:TGUSLOperand;
    Index:TGUSLOperand;
begin
 if aExpression.Op=TGUSLIRValueOp.Symbol then begin
  if aExpression.LocalVersion>0 then begin
   result:=false;
   exit;
  end;
  if fProgram.EntryPoint.PixelCenterInteger and (aExpression.Variable=fProgram.Builtins[TGUSLBuiltinVariable.FragCoord]) then begin
   result:=false;
   exit;
  end;
  if (aExpression.Variable.Kind=TGUSLVariableKind.RayBuiltin) and aExpression.ExpressionType.Matrix then begin
   result:=false;
   exit;
  end;
  result:=aExpression.Variable.Kind in [TGUSLVariableKind.Buffer,TGUSLVariableKind.Shared,TGUSLVariableKind.UniformBuffer,TGUSLVariableKind.Local,TGUSLVariableKind.Parameter,
                                                                      TGUSLVariableKind.Constant,TGUSLVariableKind.Push,TGUSLVariableKind.SPIRVGlobal,
                                                                      TGUSLVariableKind.Builtin,TGUSLVariableKind.Input,TGUSLVariableKind.Output,TGUSLVariableKind.Payload,TGUSLVariableKind.AccelerationStructure..TGUSLVariableKind.RayBuiltin];
 end else if aExpression.Op=TGUSLIRValueOp.Index then begin
  Index:=aExpression;
  result:=assigned(Index.Data.AddressReference) or
          (((Index.Input(0).Op=TGUSLIRValueOp.Symbol) and Index.Input(0).Variable.IsArray) or HasPointer(Index.Input(0)));
 end else if aExpression.Op=TGUSLIRValueOp.Member then begin
  Member:=aExpression;
  result:=((Member.Data.MemberIndex>=0) or ((Member.Data.ComponentCount=1) and not Member.Input(0).ExpressionType.IsScalar)) and HasPointer(Member.Input(0));
 end else begin
  result:=false;
 end;
end;

// Capture an indexed address once for both halves of a read-modify-write.
procedure TGUSLSPIRVWriter.PrepareUpdate(const aTarget:TGUSLOperand);
var Target:TGUSLOperand;
begin
 Target:=aTarget;
 while (Target.Op=TGUSLIRValueOp.Member) or (Target.Op=TGUSLIRValueOp.Index) do begin
  if Target.Op=TGUSLIRValueOp.Member then begin
   Target:=Target.Input(0);
  end else if Target.Data.StorageBlockElement then begin
   break;
  end else begin
   Target:=Target.Input(0);
  end;
 end;
 if (Target.Op=TGUSLIRValueOp.Index) or aTarget.PhysicalElement.Valid then begin
  Target:=aTarget;
  if (Target.Op=TGUSLIRValueOp.Member) and not HasPointer(Target) then begin
   Target:=Target.Input(0);
  end;
  fUpdatePointer:=PointerOf(Target);
  fUpdateTarget:=Target;
 end;
end;

// Read-modify-write instructions refer to the definition preceding their result.
function TGUSLSPIRVWriter.PreviousValue(const aTarget:TGUSLOperand):TGUSLUInt32;
begin
 if aTarget.LocalVersion>0 then begin
  result:=fIRValues[fIRVersions[fIRVersions[aTarget.LocalVersion].Previous].Representative];
 end else begin
  result:=Expression(aTarget);
 end;
end;

// The pointer of where an expression stands, which HasPointer says it has
function TGUSLSPIRVWriter.StagePointer(const aType:TGUSLType;const aSlot:TGUSLInt32;const aIndex:TGUSLUInt32):TGUSLSPIRVPointer;
begin
 result.PointerType:=aType;
 result.FirstSlot:=aSlot;
 result.ElementIndex:=aIndex;
 result.LaidOut:=false;
 result.Layout:=TGUSLBlockLayout.STD430;
 result.NonUniform:=false;
 if fProgram.StageVariables[aSlot].Kind=TGUSLVariableKind.Input then begin
  result.Storage:=SpvStorageInput;
 end else begin
  result.Storage:=SpvStorageOutput;
 end;
 if aType.IsStruct and (aType.ArrayLength=0) then begin
  result.ID:=0;
 end else if aIndex=0 then begin
  result.ID:=fStageIDs[aSlot];
 end else begin
  result.ID:=Result_(SpvOpAccessChain,fModule.TypePointer(result.Storage,fModule.TypeOf(aType)),[fStageIDs[aSlot],aIndex]);
 end;
end;

function TGUSLSPIRVWriter.StageMember(const aPointer:TGUSLSPIRVPointer;const aMember:TGUSLInt32):TGUSLSPIRVPointer;
var Index,Slot:TGUSLInt32;
    Struct:TGUSLStructType;
begin
 Struct:=aPointer.PointerType.Struct;
 Slot:=aPointer.FirstSlot;
 for Index:=0 to aMember-1 do begin
  inc(Slot,Struct[Index]^.MemberType.InterfaceSlots);
 end;
 result:=StagePointer(Struct[aMember]^.MemberType,Slot,aPointer.ElementIndex);
end;

function RayStorage(const aKind:TGUSLVariableKind):TGUSLUInt32;
begin
 case aKind of
  TGUSLVariableKind.RayPayloadOut:begin
   result:=SpvStorageRayPayloadKHR;
  end;
  TGUSLVariableKind.RayPayloadIn:begin
   result:=SpvStorageIncomingRayPayloadKHR;
  end;
  TGUSLVariableKind.HitAttribute:begin
   result:=SpvStorageHitAttributeKHR;
  end;
  TGUSLVariableKind.CallableIn:begin
   result:=SpvStorageIncomingCallableDataKHR;
  end;
  TGUSLVariableKind.CallableOut:begin
   result:=SpvStorageCallableDataKHR;
  end;
  TGUSLVariableKind.ShaderRecord:begin
   result:=SpvStorageShaderRecordBufferKHR;
  end;
  TGUSLVariableKind.RayBuiltin:begin
   result:=SpvStorageInput;
  end;
  else begin
   result:=SpvStorageUniformConstant;
  end;
 end;
end;

// The runtime array supplies std430 stride and matrix layout for both typed and direct address accesses.
function TGUSLSPIRVWriter.PhysicalPointer(const aAddress,aIndex:TGUSLUInt32;const aElement:TGUSLType;
                                           const aAlignment:TGUSLUInt32;const aWordPair:boolean):TGUSLSPIRVPointer;
var Block,Base,PointerType,ArrayType,Address:TGUSLUInt32;
    Key:TGUSLUTF8String;
begin

 fModule.Capability(SpvCapabilityPhysicalStorageBufferAddresses);
 if fOptions.Version<TGUSLSPIRVVersion.SPIRV15 then begin
  fModule.Extension('SPV_KHR_physical_storage_buffer');
 end;
 if aElement.ContainsInt8 then begin
  fModule.Capability(SpvCapabilityStorageBuffer8BitAccess);
  if fOptions.Version<TGUSLSPIRVVersion.SPIRV15 then begin
   fModule.Extension('SPV_KHR_8bit_storage');
  end;
 end;
 if aElement.ContainsHalf or aElement.ContainsInt16 then begin
  fModule.Capability(SpvCapabilityStorageBuffer16BitAccess);
 end;

 ArrayType:=fModule.TypeRuntimeArray(aElement);
 Key:='physical block '+IntToStr(ArrayType);
 if not fModule.Known(Key,Block) then begin
  Block:=fModule.NewID;
  fModule.Append(fModule.fGlobals,SpvOpTypeStruct,[Block,ArrayType]);
  fModule.Decorate(Block,SpvDecorationBlock,[]);
  fModule.MemberDecorate(Block,0,SpvDecorationOffset,[0]);
  if aElement.Matrix then begin
   fModule.MemberDecorate(Block,0,SpvDecorationColMajor,[]);
   fModule.MemberDecorate(Block,0,SpvDecorationMatrixStride,[TGUSLUInt32(GUSLMatrixStride(aElement))]);
  end;
  fModule.Remember(Key,Block);
 end;

 result.Storage:=SpvStoragePhysicalStorageBuffer;
 result.PointerType:=aElement;
 result.Layout:=TGUSLBlockLayout.STD430;
 result.LaidOut:=true;
 result.NonUniform:=false;
 result.Alignment:=aAlignment;
 PointerType:=fModule.TypePointer(result.Storage,Block);
 Address:=aAddress;
 if not aWordPair then begin
  Base:=Result_(SpvOpConvertUToPtr,PointerType,[Address]);
 end else if (TGUSLCapability.Int64 in fOptions.Capabilities) and
             (aElement.ContainsInt8 or aElement.ContainsInt16 or aElement.ContainsHalf) then begin
  // The integer conversion accepts a storage-only pointee without enabling narrow arithmetic.
  Address:=Result_(SpvOpBitcast,fModule.TypeOf(TGUSLType.Make(TGUSLBase.UInt64_)),[Address]);
  Base:=Result_(SpvOpConvertUToPtr,PointerType,[Address]);
 end else begin
  if aElement.ContainsInt8 then begin
   fModule.Capability(SpvCapabilityInt8);
  end;
  if aElement.ContainsInt16 then begin
   fModule.Capability(SpvCapabilityInt16);
  end;
  if aElement.ContainsHalf then begin
   fModule.Capability(SpvCapabilityFloat16);
  end;
  Base:=Result_(SpvOpBitcast,PointerType,[Address]);
 end;
 PointerType:=fModule.TypePointer(result.Storage,fModule.TypeOf(aElement,true));
 result.ID:=Result_(SpvOpAccessChain,PointerType,[Base,fModule.ConstantUInt(0),aIndex]);

end;

// Keep uniform member accesses as pointers so a field read never copies an entire block.
function TGUSLSPIRVWriter.UniformPointer(const aVariable:TGUSLVariable;const aIndex:TGUSLUInt32):TGUSLSPIRVPointer;
var PointerType,Descriptor:TGUSLUInt32;
begin
 result.Layout:=aVariable.BlockLayout;
 result.LaidOut:=true;
 result.PointerType:=aVariable.VariableType;
 result.Storage:=SpvStorageUniform;
 result.NonUniform:=aIndex<>0;
 Descriptor:=fDescriptorIDs[aVariable.Binding];
 PointerType:=fModule.TypePointer(result.Storage,fModule.TypeOf(result.PointerType,true,result.Layout));
 if result.NonUniform then begin
  fModule.Capability(SpvCapabilityShaderNonUniform);
  fModule.Capability(SpvCapabilityUniformBufferArrayNonUniformIndexing);
  result.ID:=Result_(SpvOpAccessChain,PointerType,[Descriptor,aIndex,fModule.ConstantUInt(0)]);
 end else begin
  result.ID:=Result_(SpvOpAccessChain,PointerType,[Descriptor,fModule.ConstantUInt(0)]);
 end;
end;

function TGUSLSPIRVWriter.PointerOf(const aExpression:TGUSLOperand):TGUSLSPIRVPointer;
var Target:TGUSLSPIRVPointer;
    Index,Address,Alignment,Stride:TGUSLUInt32;
    Reference:PGUSLBufferReferenceType;
    Variable:TGUSLVariable;
    Member:TGUSLOperand;
begin

 if aExpression=fUpdateTarget then begin
  result:=fUpdatePointer;
  exit;
 end;
 result.Layout:=TGUSLBlockLayout.STD430;
 result.NonUniform:=false;
 if aExpression.Op=TGUSLIRValueOp.Symbol then begin

  Variable:=aExpression.Variable;

  case Variable.Kind of
   TGUSLVariableKind.SPIRVGlobal:begin
    result.PointerType:=Variable.VariableType;
    result.Storage:=GUSLRegistryEnums[Variable.SPIRVStorage.RegistryIndex].Code;
    result.ID:=fSPIRVGlobalIDs[Variable.Slot];
    result.LaidOut:=false;
   end;
   TGUSLVariableKind.Shared:begin
    result.PointerType:=Variable.VariableType;
    result.Storage:=SpvStorageWorkgroup;
    result.ID:=fSharedIDs[Variable.Slot];
    result.LaidOut:=false;
   end;
   TGUSLVariableKind.UniformBuffer:begin
    result:=UniformPointer(Variable,0);
   end;
   TGUSLVariableKind.Buffer:begin
    result.Layout:=Variable.BlockLayout;
    result.LaidOut:=true;
    result.Storage:=fBufferStorage;
    result.PointerType:=Variable.VariableType;
    result.MemoryQualifiers:=Variable.MemoryQualifiers;
    result.ID:=fBufferIDs[Variable.Slot];
   end;
   TGUSLVariableKind.Input,TGUSLVariableKind.Output:begin
    result:=StagePointer(Variable.VariableType,Variable.Slot,0);
   end;
   TGUSLVariableKind.AccelerationStructure..TGUSLVariableKind.RayBuiltin:begin
    result.PointerType:=Variable.VariableType;
    result.Storage:=RayStorage(Variable.Kind);
    result.ID:=fRayIDs[Variable.Slot];
    result.LaidOut:=Variable.Kind=TGUSLVariableKind.ShaderRecord;
    if result.LaidOut then begin
     result.ID:=Result_(SpvOpAccessChain,fModule.TypePointer(result.Storage,fModule.TypeOf(Variable.VariableType,true)),
                        [result.ID,fModule.ConstantInt(0)]);
    end;
   end;
   TGUSLVariableKind.Parameter:begin
    if Variable.Slot>=0 then begin
     result.ID:=fParameterIDs[Variable.Slot];
     result.Storage:=SpvStorageFunction;
     result.PointerType:=Variable.VariableType;
     result.LaidOut:=false;
    end else begin
     result:=VariableOf(Variable);
    end;
   end;
   TGUSLVariableKind.Payload:begin
    result.PointerType:=Variable.VariableType;
    result.Storage:=SpvStorageTaskPayloadWorkgroupEXT;
    result.LaidOut:=false;
    result.ID:=fPayloadID;
   end;
   TGUSLVariableKind.Push:begin
    result.PointerType:=Variable.VariableType;
    result.Storage:=SpvStoragePushConstant;
    result.LaidOut:=true;
    result.ID:=Result_(SpvOpAccessChain,fModule.TypePointer(SpvStoragePushConstant,fModule.TypeOf(Variable.VariableType,true)),
                       [fPushID,fModule.ConstantInt(Variable.Slot)]);
   end;
   TGUSLVariableKind.Builtin:begin
    result.PointerType:=Variable.VariableType;
    if Variable.ReadOnly then begin
     result.Storage:=SpvStorageInput;
    end else begin
     result.Storage:=SpvStorageOutput;
    end;
    result.LaidOut:=false;
    result.ID:=BuiltinOf(TGUSLBuiltinVariable(Variable.Slot));
   end;
   else begin
    result:=VariableOf(Variable);
   end;
  end;

 end else if aExpression.Op=TGUSLIRValueOp.Index then begin

  Reference:=aExpression.Data.AddressReference;
  if assigned(Reference) then begin
   Address:=Expression(aExpression.Input(0));
   Index:=Expression(aExpression.Input(1));
   Alignment:=Reference^.Alignment;
   if (not (aExpression.Input(1).Op=TGUSLIRValueOp.Literal)) or (aExpression.Input(1).Data.IntegerValue<>0) then begin
    Stride:=GUSLArrayStride(Reference^.ElementType);
    Alignment:=Min(Alignment,Stride and (0-Stride));
   end;
   result:=PhysicalPointer(Address,Index,Reference^.ElementType,Alignment,true);
   exit;
  end;
  Index:=Expression(aExpression.Input(1));

  Variable:=aExpression.ResourceVariable;
  if (assigned(Variable) and (Variable.Kind=TGUSLVariableKind.Buffer)) and (Variable.DescriptorLength<>0) then begin
   result.Layout:=Variable.BlockLayout;
   result.LaidOut:=true;
   result.Storage:=fBufferStorage;
   result.PointerType:=Variable.VariableType;
   result.MemoryQualifiers:=Variable.MemoryQualifiers;
   if not (aExpression.Input(1).Op=TGUSLIRValueOp.Literal) then begin
    // A workgroup with one invocation always agrees on the descriptor, even for a computed index.
    result.NonUniform:=not fSingleInvocationWorkgroup;
    if result.NonUniform then begin
     if fOptions.Version<TGUSLSPIRVVersion.SPIRV15 then begin
      fModule.Extension('SPV_EXT_descriptor_indexing');
     end;
     fModule.Capability(SpvCapabilityShaderNonUniform);
     fModule.Capability(SpvCapabilityStorageBufferArrayNonUniformIndexing);
    end else begin
     fModule.Capability(SpvCapabilityStorageBufferArrayDynamicIndexing);
    end;
   end;
   result.ID:=Result_(SpvOpAccessChain,fModule.TypePointer(result.Storage,fModule.TypeOf(result.PointerType,true,result.Layout)),
                      [fBufferIDs[Variable.Slot],Index]);
  end else if (assigned(Variable) and (Variable.Kind=TGUSLVariableKind.UniformBuffer)) and (Variable.DescriptorLength<>0) then begin
   result:=UniformPointer(Variable,Index);
  end else if (aExpression.Input(0).Op=TGUSLIRValueOp.Symbol) and
     aExpression.Input(0).Variable.IsArray then begin

   // An element of a buffer, the array the first member of its block, or of a shared array
   Variable:=aExpression.Input(0).Variable;
   result.PointerType:=Variable.VariableType;

   if Variable.Kind=TGUSLVariableKind.Output then begin
    result:=StagePointer(Variable.VariableType,Variable.Slot,Index);
   end else if Variable.Kind=TGUSLVariableKind.Buffer then begin
    result.Storage:=fBufferStorage;
    result.MemoryQualifiers:=Variable.MemoryQualifiers;
    result.LaidOut:=true;
    result.Layout:=Variable.BlockLayout;
    result.ID:=Result_(SpvOpAccessChain,fModule.TypePointer(result.Storage,fModule.TypeOf(Variable.VariableType,true,result.Layout)),
                       [fBufferIDs[Variable.Slot],fModule.ConstantInt(0),Index]);
   end else begin
    result.Storage:=SpvStorageWorkgroup;
    result.LaidOut:=false;
    result.ID:=Result_(SpvOpAccessChain,fModule.TypePointer(SpvStorageWorkgroup,fModule.TypeOf(Variable.VariableType)),[fSharedIDs[Variable.Slot],Index]);
   end;
  end else begin
   Target:=PointerOf(aExpression.Input(0));
   result.PointerType:=aExpression.ExpressionType;
   result.Storage:=Target.Storage;
   result.LaidOut:=Target.LaidOut;
   result.Layout:=Target.Layout;
   result.NonUniform:=Target.NonUniform;
   result.MemoryQualifiers:=Target.MemoryQualifiers;
   if Target.Storage=SpvStoragePhysicalStorageBuffer then begin
    result.Alignment:=Min(Target.Alignment,TGUSLUInt32(GUSLAlignment(result.PointerType)));
   end;
   result.ID:=Result_(SpvOpAccessChain,fModule.TypePointer(Target.Storage,fModule.TypeOf(result.PointerType,Target.LaidOut,Target.Layout)),[Target.ID,Index]);
  end;

 end else if aExpression.Op=TGUSLIRValueOp.Member then begin

  Member:=aExpression;
  Target:=PointerOf(Member.Input(0));
  if Target.ID=0 then begin
   result:=StageMember(Target,Member.Data.MemberIndex);
   exit;
  end;
  result.PointerType:=aExpression.ExpressionType;
  result.Storage:=Target.Storage;
  result.LaidOut:=Target.LaidOut;
  result.Layout:=Target.Layout;
  result.NonUniform:=Target.NonUniform;
  result.MemoryQualifiers:=Target.MemoryQualifiers;
  if Target.Storage=SpvStoragePhysicalStorageBuffer then begin
   result.Alignment:=Min(Target.Alignment,TGUSLUInt32(GUSLAlignment(result.PointerType)));
  end;

  if Member.Data.MemberIndex>=0 then begin
   result.ID:=Result_(SpvOpAccessChain,fModule.TypePointer(Target.Storage,fModule.TypeOf(result.PointerType,Target.LaidOut,Target.Layout)),
                      [Target.ID,fModule.ConstantInt(Member.Data.MemberIndex)]);
  end else begin
   result.ID:=Result_(SpvOpAccessChain,fModule.TypePointer(Target.Storage,fModule.TypeOf(result.PointerType,Target.LaidOut,Target.Layout)),
                      [Target.ID,fModule.ConstantInt(Member.Data.Swizzle[0])]);
  end;

 end else begin
  result.ID:=0;
  result.PointerType:=TGUSLType.VoidType;
  result.Storage:=SpvStorageFunction;
  result.LaidOut:=false;
 end;

 // Loads, stores, length queries and atomics all consume the selected descriptor pointer.
 if result.NonUniform then begin
  fModule.Decorate(result.ID,SpvDecorationNonUniform,[]);
 end;

end;

// The value a pointer points to: 8- and 16-bit integers widened, a struct laid out for the host made plain
// In the Vulkan memory model availability and visibility are properties of the individual access.
function VulkanAccessMask(const aQualifiers:TGUSLMemoryQualifiers;const aImage,aWrite:boolean):TGUSLUInt32;
begin
 result:=0;
 if (aQualifiers*[TGUSLMemoryQualifier.Coherent,TGUSLMemoryQualifier.Volatile_])=[] then begin
  exit;
 end;
 if aImage then begin
  result:=SpvImageOperandsNonPrivateTexel;
  if aWrite then begin
   result:=result or SpvImageOperandsMakeTexelAvailable;
  end else begin
   result:=result or SpvImageOperandsMakeTexelVisible;
  end;
  if TGUSLMemoryQualifier.Volatile_ in aQualifiers then begin
   result:=result or SpvImageOperandsVolatileTexel;
  end;
 end else begin
  result:=SpvMemoryAccessNonPrivatePointer;
  if aWrite then begin
   result:=result or SpvMemoryAccessMakePointerAvailable;
  end else begin
   result:=result or SpvMemoryAccessMakePointerVisible;
  end;
  if TGUSLMemoryQualifier.Volatile_ in aQualifiers then begin
   result:=result or SpvMemoryAccessVolatile;
  end;
 end;
end;

function TGUSLSPIRVWriter.Load(const aPointer:TGUSLSPIRVPointer):TGUSLUInt32;
var Loaded:TGUSLType;
    Parts:TGUSLSPIRVIDs;
    Index:TGUSLInt32;
    Mask:TGUSLUInt32;
begin
 if aPointer.ID=0 then begin
  SetLength(Parts,aPointer.PointerType.Struct.Count);
  for Index:=0 to length(Parts)-1 do begin
   Parts[Index]:=Load(StageMember(aPointer,Index));
  end;
  result:=Result_(SpvOpCompositeConstruct,fModule.TypeOf(aPointer.PointerType),Parts);
  exit;
 end;

 Mask:=0;
 if fModule.fVulkanMemoryModel and (aPointer.Storage=SpvStorageStorageBuffer) then begin
  Mask:=VulkanAccessMask(aPointer.MemoryQualifiers,false,false);
 end;
 if Mask<>0 then begin
  result:=Result_(SpvOpLoad,fModule.TypeOf(aPointer.PointerType,aPointer.LaidOut,aPointer.Layout),
                  [aPointer.ID,Mask,fModule.ConstantUInt(SpvScopeQueueFamily)]);
 end else if aPointer.Storage=SpvStoragePhysicalStorageBuffer then begin
  result:=Result_(SpvOpLoad,fModule.TypeOf(aPointer.PointerType,true),[aPointer.ID,SpvMemoryAccessAligned,aPointer.Alignment]);
 end else begin
  result:=Result_(SpvOpLoad,fModule.TypeOf(aPointer.PointerType,aPointer.LaidOut,aPointer.Layout),[aPointer.ID]);
 end;

 if aPointer.PointerType.IsStorageOnly then begin

  Loaded:=aPointer.PointerType.LoadedType;

  if Loaded.Base=TGUSLBase.Int then begin
   result:=Result_(SpvOpSConvert,fModule.TypeOf(Loaded),[result]);
  end else begin
   result:=Result_(SpvOpUConvert,fModule.TypeOf(Loaded),[result]);
  end;

 end else if aPointer.LaidOut and (aPointer.PointerType.IsStruct or (aPointer.PointerType.ArrayLength>0)) then begin
  result:=ConvertStruct(result,aPointer.PointerType,true,aPointer.Layout);
 end;

end;

// A value stored where a pointer points: 8- and 16-bit integers narrowed, a struct laid out for the host
procedure TGUSLSPIRVWriter.StoreTo(const aPointer:TGUSLSPIRVPointer;const aValue:TGUSLUInt32);
var Value,Mask:TGUSLUInt32;
    Index:TGUSLInt32;
    Member:TGUSLSPIRVPointer;
begin
 if aPointer.ID=0 then begin
  for Index:=0 to aPointer.PointerType.Struct.Count-1 do begin
   Member:=StageMember(aPointer,Index);
   Value:=Result_(SpvOpCompositeExtract,fModule.TypeOf(Member.PointerType),[aValue,TGUSLUInt32(Index)]);
   StoreTo(Member,Value);
  end;
  exit;
 end;
 Value:=aValue;

 if aPointer.PointerType.IsStorageOnly then begin
  if aPointer.PointerType.LoadedType.Base=TGUSLBase.Int then begin
   Value:=Result_(SpvOpSConvert,fModule.TypeOf(aPointer.PointerType),[Value]);
  end else begin
   Value:=Result_(SpvOpUConvert,fModule.TypeOf(aPointer.PointerType),[Value]);
  end;
 end else if (aPointer.PointerType.IsStruct or (aPointer.PointerType.ArrayLength>0)) and aPointer.LaidOut then begin
  Value:=ConvertStruct(Value,aPointer.PointerType,false,aPointer.Layout);
 end;

 Mask:=0;
 if fModule.fVulkanMemoryModel and (aPointer.Storage=SpvStorageStorageBuffer) then begin
  Mask:=VulkanAccessMask(aPointer.MemoryQualifiers,false,true);
 end;
 if Mask<>0 then begin
  Code(SpvOpStore,[aPointer.ID,Value,Mask,fModule.ConstantUInt(SpvScopeQueueFamily)]);
 end else if aPointer.Storage=SpvStoragePhysicalStorageBuffer then begin
  Code(SpvOpStore,[aPointer.ID,Value,SpvMemoryAccessAligned,aPointer.Alignment]);
 end else begin
  Code(SpvOpStore,[aPointer.ID,Value]);
 end;

end;

// A value stored where it goes: straight, or into the components a swizzle names one by one, the others untouched
// and not read
procedure TGUSLSPIRVWriter.Store(const aTarget:TGUSLOperand;const aValue:TGUSLUInt32);
var Target,Component:TGUSLSPIRVPointer;
    Member:TGUSLOperand;
    Index:TGUSLInt32;
    ScalarType:TGUSLType;
begin

 if aTarget.LocalVersion>0 then begin
  fIRValues[aTarget.LocalVersion]:=aValue;
 end else if ((aTarget.Op=TGUSLIRValueOp.Member) and (aTarget.Data.MemberIndex<0)) and (aTarget.Data.ComponentCount>1) then begin

  Member:=aTarget;
  Target:=PointerOf(Member.Input(0));
  ScalarType:=Member.Input(0).ExpressionType.ScalarType;

  for Index:=0 to Member.Data.ComponentCount-1 do begin
   Component:=Target;
   Component.PointerType:=ScalarType;
   if Target.Storage=SpvStoragePhysicalStorageBuffer then begin
    Component.Alignment:=Min(Target.Alignment,TGUSLUInt32(ScalarType.ScalarBytes));
   end;
   Component.ID:=Result_(SpvOpAccessChain,fModule.TypePointer(Target.Storage,fModule.TypeOf(ScalarType)),[Target.ID,fModule.ConstantInt(Member.Data.Swizzle[Index])]);
   StoreTo(Component,Result_(SpvOpCompositeExtract,fModule.TypeOf(ScalarType),[aValue,TGUSLUInt32(Index)]));
  end;

 end else begin
  StoreTo(PointerOf(aTarget),aValue);
 end;

end;

// Select the arithmetic instruction for the operand types.
function TGUSLSPIRVWriter.Arithmetic(const aOperator:TGUSLBinaryOperator;const aType:TGUSLType;const aLeft,aRight:TGUSLUInt32):TGUSLUInt32;
var TypeID,BoolID,Zero,One,MinusOne,IsZero,IsMinusOne,Guard,Divisor,Opcode:TGUSLUInt32;
    Columns:TGUSLSPIRVIDs;
    Index:TGUSLInt32;
    IsFloat,SignedInteger,SignedRemainder:boolean;
begin

 TypeID:=fModule.TypeOf(aType);
 if aType.Matrix then begin
  SetLength(Columns,aType.Columns);
  for Index:=0 to High(Columns) do begin
   Columns[Index]:=Arithmetic(aOperator,aType.ColumnType,
                              Result_(SpvOpCompositeExtract,fModule.TypeOf(aType.ColumnType),[aLeft,TGUSLUInt32(Index)]),
                              Result_(SpvOpCompositeExtract,fModule.TypeOf(aType.ColumnType),[aRight,TGUSLUInt32(Index)]));
  end;
  result:=Result_(SpvOpCompositeConstruct,TypeID,Columns);
  exit;
 end;
 IsFloat:=aType.Base in [TGUSLBase.Float,TGUSLBase.Half,TGUSLBase.Double_];

 case aOperator of
  TGUSLBinaryOperator.Add:begin
   if IsFloat then begin
    result:=Result_(SpvOpFAdd,TypeID,[aLeft,aRight]);
   end else begin
    result:=Result_(SpvOpIAdd,TypeID,[aLeft,aRight]);
   end;
  end;
  TGUSLBinaryOperator.Subtract:begin
   if IsFloat then begin
    result:=Result_(SpvOpFSub,TypeID,[aLeft,aRight]);
   end else begin
    result:=Result_(SpvOpISub,TypeID,[aLeft,aRight]);
   end;
  end;
  TGUSLBinaryOperator.Multiply:begin
   if IsFloat then begin
    result:=Result_(SpvOpFMul,TypeID,[aLeft,aRight]);
   end else begin
    result:=Result_(SpvOpIMul,TypeID,[aLeft,aRight]);
   end;
  end;
  TGUSLBinaryOperator.Divide,TGUSLBinaryOperator.Modulo:begin
   if IsFloat then begin
    if aOperator=TGUSLBinaryOperator.Divide then begin
     result:=Result_(SpvOpFDiv,TypeID,[aLeft,aRight]);
    end else begin
     result:=Result_(SpvOpFMod,TypeID,[aLeft,aRight]);
    end;
   end else begin

    // Both operands have already been evaluated. The guards work independently in each vector lane.
    SignedInteger:=aType.Base in [TGUSLBase.Int,TGUSLBase.Int64_];
    SignedRemainder:=SignedInteger and (aOperator=TGUSLBinaryOperator.Modulo);
    if not SignedInteger then begin

     if aOperator=TGUSLBinaryOperator.Divide then begin
      Opcode:=SpvOpUDiv;
     end else begin
      Opcode:=SpvOpUMod;
     end;

     Zero:=Convert(fModule.ConstantUInt(0),TGUSLType.UIntType,aType);
     One:=Convert(fModule.ConstantUInt(1),TGUSLType.UIntType,aType);

    end else begin

     if SignedRemainder and (TGUSLCapability.Maintenance8 in fOptions.Capabilities) then begin
      Opcode:=SpvOpSRem;
     end else begin
      Opcode:=SpvOpSDiv;
     end;

     Zero:=Convert(fModule.ConstantInt(0),TGUSLType.IntType,aType);
     One:=Convert(fModule.ConstantInt(1),TGUSLType.IntType,aType);

    end;

    if SignedInteger and fModule.IsMinusOneConstant(aRight) then begin
     if SignedRemainder then begin
      result:=Zero;
     end else begin
      result:=Result_(SpvOpISub,TypeID,[Zero,aLeft]);
     end;
     exit;
    end;

    Divisor:=aRight;
    IsZero:=0;
    IsMinusOne:=0;
    if not fModule.IsNonZeroConstant(aRight) then begin
     BoolID:=fModule.TypeOf(TGUSLType.Make(TGUSLBase.Bool,aType.Size));
     IsZero:=Result_(SpvOpIEqual,BoolID,[aRight,Zero]);
     Guard:=IsZero;
     if SignedInteger then begin
      MinusOne:=Convert(fModule.ConstantInt(-1),TGUSLType.IntType,aType);
      IsMinusOne:=Result_(SpvOpIEqual,BoolID,[aRight,MinusOne]);
      Guard:=Result_(SpvOpLogicalOr,BoolID,[IsZero,IsMinusOne]);
     end;
     Divisor:=Result_(SpvOpSelect,TypeID,[Guard,One,aRight]);
    end;

    // Without maintenance8 Vulkan only defines OpSRem for non-negative operands.
    result:=Result_(Opcode,TypeID,[aLeft,Divisor]);
    if SignedRemainder then begin
     if Opcode=SpvOpSDiv then begin
      result:=Result_(SpvOpIMul,TypeID,[result,Divisor]);
      result:=Result_(SpvOpISub,TypeID,[aLeft,result]);
     end;
    end else if IsZero<>0 then begin
     if IsMinusOne<>0 then begin
      // Subtraction wraps at the operand width, including negation of the minimum signed integer.
      result:=Result_(SpvOpSelect,TypeID,[IsMinusOne,Result_(SpvOpISub,TypeID,[Zero,aLeft]),result]);
     end;
     result:=Result_(SpvOpSelect,TypeID,[IsZero,Zero,result]);
    end;

   end;
  end;
  TGUSLBinaryOperator.BitAnd:begin
   result:=Result_(SpvOpBitwiseAnd,TypeID,[aLeft,aRight]);
  end;
  TGUSLBinaryOperator.BitOr:begin
   result:=Result_(SpvOpBitwiseOr,TypeID,[aLeft,aRight]);
  end;
  TGUSLBinaryOperator.BitXor:begin
   result:=Result_(SpvOpBitwiseXor,TypeID,[aLeft,aRight]);
  end;
  else begin
   result:=0;
  end;
 end;

end;

// An integer shifted by a scalar or by as many as it has; a scalar shift of a vector spread over it, a uint shifted
// right logically, an int arithmetically
function TGUSLSPIRVWriter.Shift(const aOperator:TGUSLBinaryOperator;const aType,aShiftType:TGUSLType;const aLeft,aRight:TGUSLUInt32):TGUSLUInt32;
var Right:TGUSLUInt32;
begin

 Right:=aRight;

 if (aType.Size>1) and (aShiftType.Size=1) then begin
  Right:=Splat(aRight,aShiftType.WithSize(aType.Size));
 end;

 if aOperator=TGUSLBinaryOperator.ShiftLeft then begin
  result:=Result_(SpvOpShiftLeftLogical,fModule.TypeOf(aType),[aLeft,Right]);
 end else if aType.Base in [TGUSLBase.UInt,TGUSLBase.UInt64_] then begin
  result:=Result_(SpvOpShiftRightLogical,fModule.TypeOf(aType),[aLeft,Right]);
 end else begin
  result:=Result_(SpvOpShiftRightArithmetic,fModule.TypeOf(aType),[aLeft,Right]);
 end;

end;

// Emit the comparison instruction for the operand types.
function TGUSLSPIRVWriter.Compare(const aOperator:TGUSLBinaryOperator;const aOperandType:TGUSLType;const aResultType:TGUSLType;const aLeft,aRight:TGUSLUInt32):TGUSLUInt32;
var TypeID,Opcode:TGUSLUInt32;
begin

 TypeID:=fModule.TypeOf(aResultType);
 Opcode:=0;

 if aOperandType.Base=TGUSLBase.Half then begin
  RequireFloat16;
 end;

 // Choose signed, unsigned or floating-point comparison instructions.
 case aOperandType.Base of
  TGUSLBase.UInt,TGUSLBase.UInt64_:begin
   case aOperator of
    TGUSLBinaryOperator.Equal:begin
     Opcode:=SpvOpIEqual;
    end;
    TGUSLBinaryOperator.NotEqual:begin
     Opcode:=SpvOpINotEqual;
    end;
    TGUSLBinaryOperator.Less:begin
     Opcode:=SpvOpULessThan;
    end;
    TGUSLBinaryOperator.LessEqual:begin
     Opcode:=SpvOpULessThanEqual;
    end;
    TGUSLBinaryOperator.Greater:begin
     Opcode:=SpvOpUGreaterThan;
    end;
    else begin
     Opcode:=SpvOpUGreaterThanEqual;
    end;
   end;
  end;
  TGUSLBase.Float,TGUSLBase.Half,TGUSLBase.Double_:begin
   case aOperator of
    TGUSLBinaryOperator.Equal:begin
     Opcode:=SpvOpFOrdEqual;
    end;
    TGUSLBinaryOperator.NotEqual:begin
     Opcode:=SpvOpFUnordNotEqual;
    end;
    TGUSLBinaryOperator.Less:begin
     Opcode:=SpvOpFOrdLessThan;
    end;
    TGUSLBinaryOperator.LessEqual:begin
     Opcode:=SpvOpFOrdLessThanEqual;
    end;
    TGUSLBinaryOperator.Greater:begin
     Opcode:=SpvOpFOrdGreaterThan;
    end;
    else begin
     Opcode:=SpvOpFOrdGreaterThanEqual;
    end;
   end;
  end;
  TGUSLBase.Int,TGUSLBase.Int64_:begin
   case aOperator of
    TGUSLBinaryOperator.Equal:begin
     Opcode:=SpvOpIEqual;
    end;
    TGUSLBinaryOperator.NotEqual:begin
     Opcode:=SpvOpINotEqual;
    end;
    TGUSLBinaryOperator.Less:begin
     Opcode:=SpvOpSLessThan;
    end;
    TGUSLBinaryOperator.LessEqual:begin
     Opcode:=SpvOpSLessThanEqual;
    end;
    TGUSLBinaryOperator.Greater:begin
     Opcode:=SpvOpSGreaterThan;
    end;
    else begin
     Opcode:=SpvOpSGreaterThanEqual;
    end;
   end;
  end;
  else begin
   if aOperator=TGUSLBinaryOperator.Equal then begin
    Opcode:=SpvOpLogicalEqual;
   end else begin
    Opcode:=SpvOpLogicalNotEqual;
   end;
  end;
 end;

 result:=Result_(Opcode,TypeID,[aLeft,aRight]);

end;

// && and ||: the left side into a variable, the right one only worked out where it decides
function TGUSLSPIRVWriter.Logical(const aBinary:TGUSLOperand):TGUSLUInt32;
var Temporary,Left,Right,Merge,RightBlock:TGUSLUInt32;
begin

 Temporary:=LocalVariable(TGUSLType.BoolType);
 Left:=Expression(aBinary.Input(0));
 Code(SpvOpStore,[Temporary,Left]);

 // Where the left side decides, straight to the merge, else into the block of the right side
 RightBlock:=fModule.NewID;
 Merge:=fModule.NewID;
 Code(SpvOpSelectionMerge,[Merge,0]);

 if aBinary.Data.BinaryOperator=TGUSLBinaryOperator.LogicalAnd then begin
  Code(SpvOpBranchConditional,[Left,RightBlock,Merge]);
 end else begin
  Code(SpvOpBranchConditional,[Left,Merge,RightBlock]);
 end;

 fEnded:=true;

 // The right side decides where the left one does not; the result in the variable after both ways
 Label_(RightBlock);
 Right:=Expression(aBinary.Input(1));
 Code(SpvOpStore,[Temporary,Right]);
 Branch(Merge);
 Label_(Merge);
 result:=Result_(SpvOpLoad,fModule.TypeBool,[Temporary]);

end;

// Scalar conditionals evaluate one arm. A vector mask selects individual components of both values.
function TGUSLSPIRVWriter.ConditionalValue(const aConditional:TGUSLOperand):TGUSLUInt32;
var Condition,Temporary,TrueBlock,FalseBlock,Merge:TGUSLUInt32;
    TrueValue,FalseValue,TrueParent,FalseParent:TGUSLUInt32;
    Phi:boolean;

 procedure WriteArm(const aLabel:TGUSLUInt32;const aExpression:TGUSLOperand;out aValue,aParent:TGUSLUInt32);
 begin
  Label_(aLabel);
  aValue:=Expression(aExpression);
  aParent:=fCurrentLabel;
  if Temporary<>0 then begin
   Code(SpvOpStore,[Temporary,aValue]);
  end;
  Branch(Merge);
 end;

begin

 Condition:=Expression(aConditional.Input(0));
 if aConditional.Input(0).ExpressionType.Size>1 then begin
  result:=Select(Condition,aConditional.Input(0).ExpressionType,Expression(aConditional.Input(1)),
                 Expression(aConditional.Input(2)),aConditional.ExpressionType);
  exit;
 end;

 Phi:=assigned(fIRModule) and not aConditional.ExpressionType.IsVoid;
 if Phi or aConditional.ExpressionType.IsVoid then begin
  Temporary:=0;
 end else begin
  Temporary:=LocalVariable(aConditional.ExpressionType);
 end;
 TrueBlock:=fModule.NewID;
 FalseBlock:=fModule.NewID;
 Merge:=fModule.NewID;
 Code(SpvOpSelectionMerge,[Merge,0]);
 Code(SpvOpBranchConditional,[Condition,TrueBlock,FalseBlock]);
 fEnded:=true;

 WriteArm(TrueBlock,aConditional.Input(1),TrueValue,TrueParent);
 WriteArm(FalseBlock,aConditional.Input(2),FalseValue,FalseParent);
 Label_(Merge);
 if Phi then begin
  // An incoming expression can itself branch. Its final label owns the edge.
  result:=Result_(SpvOpPhi,fModule.TypeOf(aConditional.ExpressionType),[TrueValue,TrueParent,FalseValue,FalseParent]);
 end else if Temporary<>0 then begin
  result:=Result_(SpvOpLoad,fModule.TypeOf(aConditional.ExpressionType),[Temporary]);
 end else begin
  result:=0;
 end;

end;

// Emit the binary operation with the target language's arithmetic semantics.
function TGUSLSPIRVWriter.Binary(const aBinary:TGUSLOperand):TGUSLUInt32;
var Left,Right:TGUSLUInt32;
    LeftType,RightType:TGUSLType;

 function EqualValues(const aType:TGUSLType;const aLeft,aRight:TGUSLUInt32):TGUSLUInt32;
 var Member,Count:TGUSLInt32;
     Element:TGUSLType;
     ElementID,LeftElement,RightElement,Equal_,LeftArray,RightArray,IndexPointer,EqualPointer,
     Header,Body,Continue_,Merge,Index,InBounds,TypeBool,PointerType:TGUSLUInt32;
 begin
  TypeBool:=fModule.TypeOf(TGUSLType.BoolType);
  if aType.ArrayLength>0 then begin
   // Dynamic indexing keeps module size independent of the array bound.
   Element:=aType.ElementType;
   ElementID:=fModule.TypeOf(Element);
   PointerType:=fModule.TypePointer(SpvStorageFunction,ElementID);
   LeftArray:=LocalVariable(aType);
   RightArray:=LocalVariable(aType);
   IndexPointer:=LocalVariable(TGUSLType.UIntType);
   EqualPointer:=LocalVariable(TGUSLType.BoolType);
   Code(SpvOpStore,[LeftArray,aLeft]);
   Code(SpvOpStore,[RightArray,aRight]);
   Code(SpvOpStore,[IndexPointer,fModule.ConstantUInt(0)]);
   Code(SpvOpStore,[EqualPointer,fModule.ConstantBool(true)]);
   Header:=fModule.NewID;
   Body:=fModule.NewID;
   Continue_:=fModule.NewID;
   Merge:=fModule.NewID;
   Branch(Header);
   Label_(Header);
   Index:=Result_(SpvOpLoad,fModule.TypeUInt,[IndexPointer]);
   InBounds:=Result_(SpvOpULessThan,TypeBool,[Index,fModule.ConstantUInt(aType.ArrayLength)]);
   Equal_:=Result_(SpvOpLogicalAnd,TypeBool,[InBounds,Result_(SpvOpLoad,TypeBool,[EqualPointer])]);
   Code(SpvOpLoopMerge,[Merge,Continue_,0]);
   Code(SpvOpBranchConditional,[Equal_,Body,Merge]);
   Label_(Body);
   LeftElement:=Result_(SpvOpLoad,ElementID,[Result_(SpvOpAccessChain,PointerType,[LeftArray,Index])]);
   RightElement:=Result_(SpvOpLoad,ElementID,[Result_(SpvOpAccessChain,PointerType,[RightArray,Index])]);
   Code(SpvOpStore,[EqualPointer,EqualValues(Element,LeftElement,RightElement)]);
   Branch(Continue_);
   Label_(Continue_);
   Code(SpvOpStore,[IndexPointer,Result_(SpvOpIAdd,fModule.TypeUInt,[Index,fModule.ConstantUInt(1)])]);
   Branch(Header);
   Label_(Merge);
   result:=Result_(SpvOpLoad,TypeBool,[EqualPointer]);
  end else if aType.IsStruct or aType.Matrix then begin
   if aType.IsStruct then begin
    Count:=aType.Struct.Count;
   end else begin
    Count:=aType.Size;
   end;
   result:=fModule.ConstantBool(true);
   for Member:=0 to Count-1 do begin
    if aType.IsStruct then begin
     Element:=aType.Struct[Member]^.MemberType;
    end else begin
     Element:=aType.ColumnType;
    end;
    ElementID:=fModule.TypeOf(Element);
    LeftElement:=Result_(SpvOpCompositeExtract,ElementID,[aLeft,TGUSLUInt32(Member)]);
    RightElement:=Result_(SpvOpCompositeExtract,ElementID,[aRight,TGUSLUInt32(Member)]);
    Equal_:=EqualValues(Element,LeftElement,RightElement);
    result:=Result_(SpvOpLogicalAnd,TypeBool,[result,Equal_]);
   end;
  end else begin
   result:=Compare(TGUSLBinaryOperator.Equal,aType,TGUSLType.Make(TGUSLBase.Bool,aType.Size),aLeft,aRight);
   if aType.IsVector then begin
    result:=Result_(SpvOpAll,TypeBool,[result]);
   end;
  end;
 end;

begin

 if aBinary.Data.BinaryOperator in [TGUSLBinaryOperator.LogicalAnd,TGUSLBinaryOperator.LogicalOr] then begin
  result:=Logical(aBinary);
  exit;
 end;

 // Evaluate both operands before selecting their binary instruction.
 Left:=Expression(aBinary.Input(0));
 Right:=Expression(aBinary.Input(1));
 if aBinary.Data.BinaryOperator=TGUSLBinaryOperator.Sequence then begin
  result:=Right;
  exit;
 end else if aBinary.Data.BinaryOperator=TGUSLBinaryOperator.LogicalXor then begin
  result:=Result_(SpvOpLogicalNotEqual,fModule.TypeOf(TGUSLType.BoolType),[Left,Right]);
  exit;
 end;
 LeftType:=aBinary.Input(0).ExpressionType;
 RightType:=aBinary.Input(1).ExpressionType;
 if (aBinary.Data.BinaryOperator in [TGUSLBinaryOperator.Equal,TGUSLBinaryOperator.NotEqual]) and
    (aBinary.ExpressionType.IsScalar and not LeftType.IsScalar) then begin
  result:=EqualValues(LeftType,Left,Right);
  if aBinary.Data.BinaryOperator=TGUSLBinaryOperator.NotEqual then begin
   result:=Result_(SpvOpLogicalNot,fModule.TypeOf(TGUSLType.BoolType),[result]);
  end;
  exit;
 end;

 if aBinary.Data.BinaryOperator in [TGUSLBinaryOperator.ShiftLeft,TGUSLBinaryOperator.ShiftRight] then begin
  result:=Shift(aBinary.Data.BinaryOperator,aBinary.ExpressionType,RightType,Left,Right);
  exit;
 end;

 // Matrix products preserve their source operand order.
 if aBinary.Data.MatrixProduct then begin
  if LeftType.Matrix and RightType.Matrix then begin
   result:=Result_(SpvOpMatrixTimesMatrix,fModule.TypeOf(aBinary.ExpressionType),[Left,Right]);
  end else if LeftType.Matrix then begin
   result:=Result_(SpvOpMatrixTimesVector,fModule.TypeOf(aBinary.ExpressionType),[Left,Right]);
  end else begin
   result:=Result_(SpvOpVectorTimesMatrix,fModule.TypeOf(aBinary.ExpressionType),[Left,Right]);
  end;

  exit;
 end;

 // The other operations of matrices: a sum and a difference of two, a product with a scalar
 if LeftType.Matrix or RightType.Matrix then begin
  if LeftType.Matrix and RightType.Matrix then begin
   result:=Arithmetic(aBinary.Data.BinaryOperator,aBinary.ExpressionType,Left,Right);
  end else if LeftType.Matrix then begin
   result:=Result_(SpvOpMatrixTimesScalar,fModule.TypeOf(aBinary.ExpressionType),[Left,Right]);
  end else begin
   result:=Result_(SpvOpMatrixTimesScalar,fModule.TypeOf(aBinary.ExpressionType),[Right,Left]);
  end;

  exit;
 end;

 if aBinary.Data.BinaryOperator in [TGUSLBinaryOperator.Equal,TGUSLBinaryOperator.NotEqual,TGUSLBinaryOperator.Less,TGUSLBinaryOperator.LessEqual,
                          TGUSLBinaryOperator.Greater,TGUSLBinaryOperator.GreaterEqual] then begin
  result:=Compare(aBinary.Data.BinaryOperator,LeftType,aBinary.ExpressionType,Left,Right);
 end else begin
  result:=Arithmetic(aBinary.Data.BinaryOperator,aBinary.ExpressionType,Left,Right);
 end;

end;

// Build the scalar, vector, matrix or struct value from its arguments.
function TGUSLSPIRVWriter.Construct(const aCall:TGUSLOperand;const aArguments:TGUSLSPIRVIDs):TGUSLUInt32;
var Target,Argument:TGUSLType;
    Parts:TGUSLWords;
    Index,Component,Column,Count:TGUSLInt32;
    Value:TGUSLUInt32;
    Columns:TGUSLWords;
begin

 Target:=aCall.ExpressionType;

 // A struct of its members, each of its type already
 if Target.IsStruct or (Target.ArrayLength>0) then begin
  result:=Result_(SpvOpCompositeConstruct,fModule.TypeOf(Target),aArguments);
  exit;
 end;

 // Matrix conversion copies the overlap and uses the identity outside it.
 if (Target.Matrix and (length(aArguments)=1)) and aCall.Arguments[0].ExpressionType.Matrix then begin
  Argument:=aCall.Arguments[0].ExpressionType;
  if Argument.Equals(Target) then begin
   result:=aArguments[0];
   exit;
  end;
  SetLength(Columns,Target.Size);
  SetLength(Parts,Target.Rows);
  for Column:=0 to Target.Size-1 do begin
   for Component:=0 to Target.Rows-1 do begin
    if (Column<Argument.Size) and (Component<Argument.Rows) then begin
     Value:=Result_(SpvOpCompositeExtract,fModule.TypeOf(Argument.ScalarType),[aArguments[0],TGUSLUInt32(Column),TGUSLUInt32(Component)]);
     Parts[Component]:=Convert(Value,Argument.ScalarType,Target.ScalarType);
    end else begin
     Parts[Component]:=Convert(fModule.ConstantFloat(ord(Column=Component)),TGUSLType.FloatType,Target.ScalarType);
    end;
   end;
   Columns[Column]:=Result_(SpvOpCompositeConstruct,fModule.TypeOf(Target.ColumnType),Parts);
  end;
  result:=Result_(SpvOpCompositeConstruct,fModule.TypeOf(Target),Columns);
  exit;
 end;

 // A vector of a vector of as many components, converted as a whole
 if ((Target.IsVector and (length(aArguments)=1)) and aCall.Arguments[0].ExpressionType.IsVector) and (aCall.Arguments[0].ExpressionType.Size=Target.Size) then begin
  result:=Convert(aArguments[0],aCall.Arguments[0].ExpressionType,Target);
  exit;
 end;

 // A scalar of a scalar
 if Target.IsScalar then begin
  result:=Convert(aArguments[0],aCall.Arguments[0].ExpressionType,Target);
  exit;
 end;

 // One scalar over all components, a matrix of one on its diagonal
 if (length(aArguments)=1) and aCall.Arguments[0].ExpressionType.IsScalar then begin

  Value:=Convert(aArguments[0],aCall.Arguments[0].ExpressionType,Target.ScalarType);

  if Target.Matrix then begin

   Columns:=nil;
   SetLength(Columns,Target.Size);

   for Column:=0 to Target.Size-1 do begin

    Parts:=nil;
    SetLength(Parts,Target.Rows);

    for Index:=0 to Target.Rows-1 do begin
     if Index=Column then begin
      Parts[Index]:=Value;
     end else begin
      Parts[Index]:=Convert(fModule.ConstantFloat(0.0),TGUSLType.FloatType,Target.ScalarType);
     end;
    end;

    Columns[Column]:=Result_(SpvOpCompositeConstruct,fModule.TypeOf(Target.ColumnType),Parts);

   end;

   result:=Result_(SpvOpCompositeConstruct,fModule.TypeOf(Target),Columns);

  end else begin
   result:=Splat(Value,Target);
  end;

  exit;

 end;

 // The scalars of all arguments in their order, each converted to the kind of the target
 Parts:=nil;
 SetLength(Parts,Target.Components);
 Count:=0;

 for Index:=0 to length(aArguments)-1 do begin

  Argument:=aCall.Arguments[Index].ExpressionType;

  if Argument.IsScalar then begin
   Parts[Count]:=Convert(aArguments[Index],Argument,Target.ScalarType);
   inc(Count);
  end else begin
   for Component:=0 to Argument.Size-1 do begin
    Parts[Count]:=Convert(Result_(SpvOpCompositeExtract,fModule.TypeOf(Argument.ScalarType),[aArguments[Index],TGUSLUInt32(Component)]),
                          Argument.ScalarType,Target.ScalarType);
    inc(Count);
   end;
  end;

 end;

 if Target.Matrix then begin

  // Each consecutive group of components forms one column.
  Columns:=nil;
  SetLength(Columns,Target.Size);

  for Column:=0 to Target.Size-1 do begin
   Columns[Column]:=Result_(SpvOpCompositeConstruct,fModule.TypeOf(Target.ColumnType),Copy(Parts,Column*Target.Rows,Target.Rows));
  end;

  result:=Result_(SpvOpCompositeConstruct,fModule.TypeOf(Target),Columns);

 end else begin
  result:=Result_(SpvOpCompositeConstruct,fModule.TypeOf(Target),Parts);
 end;

end;

// Lower the checked built-in call to SPIR-V instructions.
function TGUSLSPIRVWriter.Builtin(const aCall:TGUSLOperand;const aArguments:TGUSLSPIRVIDs):TGUSLUInt32;
var Info:TGUSLBuiltin;
    TypeID,Opcode,GroupOperation,PairID,WordID,SubgroupScope:TGUSLUInt32;
    ResultType:TGUSLType;
 function GLSL(const aInstruction:TGUSLUInt32):TGUSLUInt32;
 begin
  result:=ExtInst(TypeID,aInstruction,aArguments);
 end;
begin

 Info:=GUSLBuiltinAt(aCall.Info.Builtin);
 ResultType:=aCall.ExpressionType;
 TypeID:=fModule.TypeOf(ResultType);

 case Info.Code of
  TGUSLBuiltinCode.BooleanMix:begin
   result:=Result_(SpvOpSelect,TypeID,[aArguments[2],aArguments[1],aArguments[0]]);
  end;
  TGUSLBuiltinCode.Modf:begin
   result:=GLSL(35);
  end;
  TGUSLBuiltinCode.Frexp:begin
   result:=GLSL(51);
  end;
  TGUSLBuiltinCode.UAddCarry..TGUSLBuiltinCode.IMulExtended:begin
   WordID:=fModule.TypeOf(aCall.Arguments[0].ExpressionType);
   Opcode:=SpvOpIAddCarry+TGUSLUInt32(ord(Info.Code)-ord(TGUSLBuiltinCode.UAddCarry));
   PairID:=Result_(Opcode,fModule.TypeIntegerPair(WordID),[aArguments[0],aArguments[1]]);
   result:=Result_(SpvOpCompositeExtract,WordID,[PairID,0]);
   Code(SpvOpStore,[aArguments[2],Result_(SpvOpCompositeExtract,WordID,[PairID,1])]);
   if Info.Code in [TGUSLBuiltinCode.UMulExtended,TGUSLBuiltinCode.IMulExtended] then begin
    Code(SpvOpStore,[aArguments[3],result]);
    result:=0;
   end;
  end;
  TGUSLBuiltinCode.Sinh:begin
   result:=GLSL(GLSLSinh);
  end;
  TGUSLBuiltinCode.Cosh:begin
   result:=GLSL(GLSLCosh);
  end;
  TGUSLBuiltinCode.Asinh:begin
   result:=GLSL(GLSLAsinh);
  end;
  TGUSLBuiltinCode.Acosh:begin
   result:=GLSL(GLSLAcosh);
  end;
  TGUSLBuiltinCode.Atanh:begin
   result:=GLSL(GLSLAtanh);
  end;
  TGUSLBuiltinCode.FaceForward:begin
   result:=GLSL(70);
  end;
  TGUSLBuiltinCode.IntSign:begin
   result:=GLSL(GLSLSSign);
  end;
  TGUSLBuiltinCode.MatrixCompMult:begin
   result:=Arithmetic(TGUSLBinaryOperator.Multiply,ResultType,aArguments[0],aArguments[1]);
  end;
  TGUSLBuiltinCode.OuterProduct:begin
   result:=Result_(SpvOpOuterProduct,TypeID,[aArguments[0],aArguments[1]]);
  end;
  TGUSLBuiltinCode.PackDouble2x32:begin
   result:=GLSL(59);
  end;
  TGUSLBuiltinCode.UnpackDouble2x32:begin
   result:=GLSL(65);
  end;
  TGUSLBuiltinCode.Ldexp:begin
   result:=GLSL(53);
  end;
  TGUSLBuiltinCode.Demote,TGUSLBuiltinCode.IsHelperInvocation:begin
   fModule.Capability(5379);
   fModule.Extension('SPV_EXT_demote_to_helper_invocation');
   if Info.Code=TGUSLBuiltinCode.Demote then begin
    Code(5380,[]);
    result:=0;
   end else begin
    result:=Result_(5381,TypeID,[]);
   end;
  end;
  TGUSLBuiltinCode.Sin:begin
   result:=GLSL(GLSLSin);
  end;
  TGUSLBuiltinCode.DFDXFine..TGUSLBuiltinCode.FWidthCoarse:begin
   fModule.Capability(51); // DerivativeControl
   result:=Result_(SpvOpDPdxFine+(ord(Info.Code)-ord(TGUSLBuiltinCode.DFDXFine)),TypeID,aArguments);
  end;
  TGUSLBuiltinCode.FMA:begin
   result:=GLSL(50);
  end;
  TGUSLBuiltinCode.IsNaN:begin
   result:=Result_(SpvOpIsNan,TypeID,aArguments);
  end;
  TGUSLBuiltinCode.IsInf:begin
   result:=Result_(SpvOpIsInf,TypeID,aArguments);
  end;
  TGUSLBuiltinCode.Inverse:begin
   result:=GLSL(34);
  end;
  TGUSLBuiltinCode.Determinant:begin
   result:=GLSL(33);
  end;
  TGUSLBuiltinCode.BitCount:begin
   result:=Result_(SpvOpBitCount,TypeID,aArguments);
  end;
  TGUSLBuiltinCode.FindLSB:begin
   result:=GLSL(73);
  end;
  TGUSLBuiltinCode.FindMSB:begin
   result:=GLSL(74+ord(aCall.Arguments[0].ExpressionType.Base=TGUSLBase.UInt));
  end;
  TGUSLBuiltinCode.BitReverse:begin
   result:=Result_(SpvOpBitReverse,TypeID,aArguments);
  end;
  TGUSLBuiltinCode.BitExtract:begin
   result:=Result_(SpvOpBitFieldSExtract+ord(ResultType.Base=TGUSLBase.UInt),TypeID,aArguments);
  end;
  TGUSLBuiltinCode.BitInsert:begin
   result:=Result_(SpvOpBitFieldInsert,TypeID,aArguments);
  end;
  TGUSLBuiltinCode.PackSnorm4x8..TGUSLBuiltinCode.PackUnorm2x16:begin
   result:=GLSL(54+(ord(Info.Code)-ord(TGUSLBuiltinCode.PackSnorm4x8)));
  end;
  TGUSLBuiltinCode.UnpackSnorm4x8,TGUSLBuiltinCode.UnpackUnorm4x8:begin
   result:=GLSL(63+ord(Info.Code=TGUSLBuiltinCode.UnpackUnorm4x8));
  end;
  TGUSLBuiltinCode.UnpackSnorm2x16,TGUSLBuiltinCode.UnpackUnorm2x16:begin
   result:=GLSL(60+ord(Info.Code=TGUSLBuiltinCode.UnpackUnorm2x16));
  end;
  TGUSLBuiltinCode.Cos:begin
   result:=GLSL(GLSLCos);
  end;
  TGUSLBuiltinCode.Tan:begin
   result:=GLSL(GLSLTan);
  end;
  TGUSLBuiltinCode.Tanh:begin
   result:=GLSL(GLSLTanh);
  end;
  TGUSLBuiltinCode.Asin:begin
   result:=GLSL(GLSLAsin);
  end;
  TGUSLBuiltinCode.Acos:begin
   result:=GLSL(GLSLAcos);
  end;
  TGUSLBuiltinCode.Atan:begin
   result:=GLSL(GLSLAtan);
  end;
  TGUSLBuiltinCode.Atan2:begin
   result:=GLSL(GLSLAtan2);
  end;
  TGUSLBuiltinCode.Pow:begin
   result:=GLSL(GLSLPow);
  end;
  TGUSLBuiltinCode.Exp:begin
   result:=GLSL(GLSLExp);
  end;
  TGUSLBuiltinCode.Log:begin
   result:=GLSL(GLSLLog);
  end;
  TGUSLBuiltinCode.Exp2:begin
   result:=GLSL(GLSLExp2);
  end;
  TGUSLBuiltinCode.Log2:begin
   result:=GLSL(GLSLLog2);
  end;
  TGUSLBuiltinCode.Sqrt:begin
   result:=GLSL(GLSLSqrt);
  end;
  TGUSLBuiltinCode.InverseSqrt:begin
   result:=GLSL(GLSLInverseSqrt);
  end;
  TGUSLBuiltinCode.Abs:begin
   result:=GLSL(GLSLFAbs);
  end;
  TGUSLBuiltinCode.Sign:begin
   result:=GLSL(GLSLFSign);
  end;
  TGUSLBuiltinCode.Floor:begin
   result:=GLSL(GLSLFloor);
  end;
  TGUSLBuiltinCode.Ceil:begin
   result:=GLSL(GLSLCeil);
  end;
  TGUSLBuiltinCode.Fract:begin
   result:=GLSL(GLSLFract);
  end;
  TGUSLBuiltinCode.Trunc:begin
   result:=GLSL(GLSLTrunc);
  end;
  TGUSLBuiltinCode.Round:begin
   result:=ExtInst(TypeID,GLSLFloor,[Result_(SpvOpFAdd,TypeID,[aArguments[0],Convert(fModule.ConstantFloat(0.5),TGUSLType.FloatType,ResultType)])]);
  end;
  TGUSLBuiltinCode.RoundEven:begin
   result:=GLSL(GLSLRoundEven);
  end;
  TGUSLBuiltinCode.Mod_:begin
   result:=Result_(SpvOpFMod,TypeID,[aArguments[0],aArguments[1]]);
  end;
  TGUSLBuiltinCode.Min_:begin
   result:=GLSL(GLSLFMin);
  end;
  TGUSLBuiltinCode.Max_:begin
   result:=GLSL(GLSLFMax);
  end;
  TGUSLBuiltinCode.Clamp:begin
   result:=GLSL(GLSLFClamp);
  end;
  TGUSLBuiltinCode.Mix:begin
   result:=GLSL(GLSLFMix);
  end;
  TGUSLBuiltinCode.Step:begin
   result:=GLSL(GLSLStep);
  end;
  TGUSLBuiltinCode.SmoothStep:begin
   result:=GLSL(GLSLSmoothStep);
  end;
  TGUSLBuiltinCode.Length_:begin
   if aCall.Arguments[0].ExpressionType.Size=1 then begin
    result:=ExtInst(TypeID,GLSLFAbs,aArguments);
   end else begin
    result:=GLSL(GLSLLength);
   end;
  end;
  TGUSLBuiltinCode.Distance:begin
   if aCall.Arguments[0].ExpressionType.Size=1 then begin
    result:=ExtInst(TypeID,GLSLFAbs,[Result_(SpvOpFSub,TypeID,[aArguments[0],aArguments[1]])]);
   end else begin
    result:=GLSL(GLSLDistance);
   end;
  end;
  TGUSLBuiltinCode.Dot:begin
   if aCall.Arguments[0].ExpressionType.Size=1 then begin
    result:=Result_(SpvOpFMul,TypeID,[aArguments[0],aArguments[1]]);
   end else begin
    result:=Result_(SpvOpDot,TypeID,[aArguments[0],aArguments[1]]);
   end;
  end;
  TGUSLBuiltinCode.Cross:begin
   result:=GLSL(GLSLCross);
  end;
  TGUSLBuiltinCode.Normalize:begin
   if ResultType.Size=1 then begin
    result:=GLSL(GLSLFSign);
   end else begin
    result:=GLSL(GLSLNormalize);
   end;
  end;
  TGUSLBuiltinCode.Reflect:begin
   result:=GLSL(GLSLReflect);
  end;
  TGUSLBuiltinCode.Refract:begin
   result:=GLSL(GLSLRefract);
  end;
  TGUSLBuiltinCode.Radians:begin
   result:=GLSL(GLSLRadians);
  end;
  TGUSLBuiltinCode.Degrees:begin
   result:=GLSL(GLSLDegrees);
  end;
  TGUSLBuiltinCode.IntAbs:begin
   result:=GLSL(GLSLSAbs);
  end;
  TGUSLBuiltinCode.IntMin:begin
   result:=GLSL(GLSLSMin);
  end;
  TGUSLBuiltinCode.IntMax:begin
   result:=GLSL(GLSLSMax);
  end;
  TGUSLBuiltinCode.IntClamp:begin
   result:=GLSL(GLSLSClamp);
  end;
  TGUSLBuiltinCode.Any:begin
   result:=Result_(SpvOpAny,TypeID,[aArguments[0]]);
  end;
  TGUSLBuiltinCode.All:begin
   result:=Result_(SpvOpAll,TypeID,[aArguments[0]]);
  end;
  TGUSLBuiltinCode.Not_:begin
   result:=Result_(SpvOpLogicalNot,TypeID,[aArguments[0]]);
  end;
  TGUSLBuiltinCode.Transpose:begin
   result:=Result_(SpvOpTranspose,TypeID,[aArguments[0]]);
  end;
  TGUSLBuiltinCode.UIntMin:begin
   result:=GLSL(GLSLUMin);
  end;
  TGUSLBuiltinCode.UIntMax:begin
   result:=GLSL(GLSLUMax);
  end;
  TGUSLBuiltinCode.UIntClamp:begin
   result:=GLSL(GLSLUClamp);
  end;
  TGUSLBuiltinCode.SetMeshOutputs:begin
   Code(SpvOpSetMeshOutputsEXT,aArguments);
   result:=0;
  end;
  TGUSLBuiltinCode.DFDX:begin
   result:=Result_(SpvOpDPdx,TypeID,aArguments);
  end;
  TGUSLBuiltinCode.DFDY:begin
   result:=Result_(SpvOpDPdy,TypeID,aArguments);
  end;
  TGUSLBuiltinCode.FWidth:begin
   result:=Result_(SpvOpFwidth,TypeID,aArguments);
  end;
  TGUSLBuiltinCode.EmitMeshTasks:begin
   if fPayloadID<>0 then begin
    Code(SpvOpEmitMeshTasksEXT,[aArguments[0],aArguments[1],aArguments[2],fPayloadID]);
   end else begin
    Code(SpvOpEmitMeshTasksEXT,aArguments);
   end;
   fEnded:=true;
   result:=0;
  end;
  TGUSLBuiltinCode.Barrier:begin

   // All invocations of the workgroup meet, what they wrote to shared arrays and buffers seen by each other
   Code(SpvOpControlBarrier,[fModule.ConstantUInt(SpvScopeWorkgroup),fModule.ConstantUInt(SpvScopeWorkgroup),fModule.ConstantUInt(SpvMemorySemanticsBarrier)]);
   result:=0;
  end;
  TGUSLBuiltinCode.MemoryBarrier,TGUSLBuiltinCode.MemoryBarrierBuffer..TGUSLBuiltinCode.GroupMemoryBarrier:begin
   case Info.Code of
    TGUSLBuiltinCode.MemoryBarrierBuffer:begin
     Opcode:=$48;
    end;
    TGUSLBuiltinCode.MemoryBarrierShared:begin
     Opcode:=$108;
    end;
    TGUSLBuiltinCode.MemoryBarrierImage:begin
     Opcode:=$808;
    end;
    else begin
     Opcode:=SpvMemorySemanticsBarrier or $800;
    end;
   end;
   if Info.Code in [TGUSLBuiltinCode.MemoryBarrierShared,TGUSLBuiltinCode.GroupMemoryBarrier] then begin
    Code(SpvOpMemoryBarrier,[fModule.ConstantUInt(SpvScopeWorkgroup),fModule.ConstantUInt(Opcode)]);
   end else begin
    fModule.fDeviceScope:=true;
    Code(SpvOpMemoryBarrier,[fModule.ConstantUInt(SpvScopeDevice),fModule.ConstantUInt(Opcode)]);
   end;
   result:=0;
  end;
  TGUSLBuiltinCode.SubgroupElect:begin
   fModule.Capability(SpvCapabilityGroupNonUniform);
   result:=Result_(SpvOpGroupNonUniformElect,TypeID,[fModule.ConstantUInt(SpvScopeSubgroup)]);
  end;
  TGUSLBuiltinCode.SubgroupAll..TGUSLBuiltinCode.SubgroupAllEqual:begin
   fModule.Capability(62); // GroupNonUniformVote
   Opcode:=334+(ord(Info.Code)-ord(TGUSLBuiltinCode.SubgroupAll));
   result:=Result_(Opcode,TypeID,[fModule.ConstantUInt(SpvScopeSubgroup),aArguments[0]]);
  end;
  TGUSLBuiltinCode.SubgroupInverseBallot..TGUSLBuiltinCode.SubgroupBallotFindMSB:begin
   fModule.Capability(SpvCapabilityGroupNonUniformBallot);
   SubgroupScope:=fModule.ConstantUInt(SpvScopeSubgroup);
   case Info.Code of
    TGUSLBuiltinCode.SubgroupInverseBallot:begin
     result:=Result_(340,TypeID,[SubgroupScope,aArguments[0]]);
    end;
    TGUSLBuiltinCode.SubgroupBallotBitExtract:begin
     result:=Result_(341,TypeID,[SubgroupScope,aArguments[0],aArguments[1]]);
    end;
    TGUSLBuiltinCode.SubgroupBallotBitCount..TGUSLBuiltinCode.SubgroupBallotExclusiveBitCount:begin
     GroupOperation:=ord(Info.Code)-ord(TGUSLBuiltinCode.SubgroupBallotBitCount);
     result:=Result_(342,TypeID,[SubgroupScope,GroupOperation,aArguments[0]]);
    end;
    else begin
     Opcode:=343+ord(Info.Code=TGUSLBuiltinCode.SubgroupBallotFindMSB);
     result:=Result_(Opcode,TypeID,[SubgroupScope,aArguments[0]]);
    end;
   end;
  end;
  TGUSLBuiltinCode.SubgroupShuffleUp,TGUSLBuiltinCode.SubgroupShuffleDown:begin
   fModule.Capability(66); // GroupNonUniformShuffleRelative
   Opcode:=347+ord(Info.Code=TGUSLBuiltinCode.SubgroupShuffleDown);
   result:=Result_(Opcode,TypeID,[fModule.ConstantUInt(SpvScopeSubgroup),aArguments[0],aArguments[1]]);
  end;
  TGUSLBuiltinCode.SubgroupQuadBroadcast..TGUSLBuiltinCode.SubgroupQuadSwapDiagonal:begin
   fModule.Capability(68); // GroupNonUniformQuad
   SubgroupScope:=fModule.ConstantUInt(SpvScopeSubgroup);
   if Info.Code=TGUSLBuiltinCode.SubgroupQuadBroadcast then begin
    result:=Result_(365,TypeID,[SubgroupScope,aArguments[0],aArguments[1]]);
   end else begin
    WordID:=fModule.ConstantUInt(ord(Info.Code)-ord(TGUSLBuiltinCode.SubgroupQuadSwapHorizontal));
    result:=Result_(366,TypeID,[SubgroupScope,aArguments[0],WordID]);
   end;
  end;
  TGUSLBuiltinCode.SubgroupClusteredAdd..TGUSLBuiltinCode.SubgroupClusteredXor:begin
   fModule.Capability(67); // GroupNonUniformClustered
   case Info.Code of
    TGUSLBuiltinCode.SubgroupClusteredAdd,TGUSLBuiltinCode.SubgroupClusteredMul:begin
     Opcode:=SpvOpGroupNonUniformIAdd+(2*ord(Info.Code=TGUSLBuiltinCode.SubgroupClusteredMul));
     if not ResultType.IsInteger then begin
      inc(Opcode);
     end;
    end;
    TGUSLBuiltinCode.SubgroupClusteredMin,TGUSLBuiltinCode.SubgroupClusteredMax:begin
     Opcode:=SpvOpGroupNonUniformSMin+(3*ord(Info.Code=TGUSLBuiltinCode.SubgroupClusteredMax));
     if not ResultType.IsInteger then begin
      inc(Opcode,2);
     end else if ResultType.Base in [TGUSLBase.UInt,TGUSLBase.UInt64_] then begin
      inc(Opcode);
     end;
    end;
    else begin
     Opcode:=SpvOpGroupNonUniformBitwiseAnd+(ord(Info.Code)-ord(TGUSLBuiltinCode.SubgroupClusteredAnd));
     if ResultType.Base=TGUSLBase.Bool then begin
      inc(Opcode,3);
     end;
    end;
   end;
   result:=Result_(Opcode,TypeID,[fModule.ConstantUInt(SpvScopeSubgroup),3,aArguments[0],aArguments[1]]);
  end;
  TGUSLBuiltinCode.SubgroupRotate,TGUSLBuiltinCode.SubgroupClusteredRotate:begin
   fModule.Extension('SPV_KHR_subgroup_rotate');
   fModule.Capability(6026); // GroupNonUniformRotateKHR
   SubgroupScope:=fModule.ConstantUInt(SpvScopeSubgroup);
   if Info.Code=TGUSLBuiltinCode.SubgroupRotate then begin
    result:=Result_(4431,TypeID,[SubgroupScope,aArguments[0],aArguments[1]]);
   end else begin
    result:=Result_(4431,TypeID,[SubgroupScope,aArguments[0],aArguments[1],aArguments[2]]);
   end;
  end;
  TGUSLBuiltinCode.SubgroupBarrier..TGUSLBuiltinCode.SubgroupMemoryBarrierImage:begin
   SubgroupScope:=fModule.ConstantUInt(SpvScopeSubgroup);
   case Info.Code of
    TGUSLBuiltinCode.SubgroupMemoryBarrierBuffer:begin
     WordID:=fModule.ConstantUInt($48);
    end;
    TGUSLBuiltinCode.SubgroupMemoryBarrierShared:begin
     WordID:=fModule.ConstantUInt($108);
    end;
    TGUSLBuiltinCode.SubgroupMemoryBarrierImage:begin
     WordID:=fModule.ConstantUInt($808);
    end;
    else begin
     WordID:=fModule.ConstantUInt($948);
    end;
   end;
   if Info.Code=TGUSLBuiltinCode.SubgroupBarrier then begin
    Code(SpvOpControlBarrier,[SubgroupScope,SubgroupScope,WordID]);
   end else begin
    Code(SpvOpMemoryBarrier,[SubgroupScope,WordID]);
   end;
   result:=0;
  end;
  TGUSLBuiltinCode.SubgroupBallot:begin
   fModule.Capability(SpvCapabilityGroupNonUniform);
   fModule.Capability(SpvCapabilityGroupNonUniformBallot);
   result:=Result_(SpvOpGroupNonUniformBallot,TypeID,[fModule.ConstantUInt(SpvScopeSubgroup),aArguments[0]]);
  end;
  TGUSLBuiltinCode.SubgroupInclusiveMin..TGUSLBuiltinCode.SubgroupExclusiveXor:begin
   fModule.Capability(SpvCapabilityGroupNonUniformArithmetic);
   case Info.Code of
    TGUSLBuiltinCode.SubgroupInclusiveMin..TGUSLBuiltinCode.SubgroupExclusiveMax:begin
     if Info.Code<=TGUSLBuiltinCode.SubgroupExclusiveMin then begin
      Opcode:=SpvOpGroupNonUniformSMin;
     end else begin
      Opcode:=SpvOpGroupNonUniformSMax;
     end;
     if ResultType.Base in [TGUSLBase.UInt,TGUSLBase.UInt64_] then begin
      inc(Opcode);
     end else if not ResultType.IsInteger then begin
      inc(Opcode,2);
     end;
    end;
    TGUSLBuiltinCode.SubgroupAnd..TGUSLBuiltinCode.SubgroupExclusiveAnd:begin
     Opcode:=SpvOpGroupNonUniformBitwiseAnd;
    end;
    TGUSLBuiltinCode.SubgroupOr..TGUSLBuiltinCode.SubgroupExclusiveOr:begin
     Opcode:=SpvOpGroupNonUniformBitwiseOr;
    end;
    else begin
     Opcode:=SpvOpGroupNonUniformBitwiseXor;
    end;
   end;
   case Info.Code of
    TGUSLBuiltinCode.SubgroupAnd,TGUSLBuiltinCode.SubgroupOr,TGUSLBuiltinCode.SubgroupXor:begin
     GroupOperation:=0;
    end;
    TGUSLBuiltinCode.SubgroupInclusiveMin,TGUSLBuiltinCode.SubgroupInclusiveMax,TGUSLBuiltinCode.SubgroupInclusiveAnd,
    TGUSLBuiltinCode.SubgroupInclusiveOr,TGUSLBuiltinCode.SubgroupInclusiveXor:begin
     GroupOperation:=1;
    end;
    else begin
     GroupOperation:=2;
    end;
   end;
   result:=Result_(Opcode,TypeID,[fModule.ConstantUInt(SpvScopeSubgroup),GroupOperation,aArguments[0]]);
  end;
  TGUSLBuiltinCode.SubgroupInclusiveAdd..TGUSLBuiltinCode.SubgroupExclusiveMul:begin
   fModule.Capability(SpvCapabilityGroupNonUniform);
   fModule.Capability(SpvCapabilityGroupNonUniformArithmetic);
   if Info.Code>=TGUSLBuiltinCode.SubgroupMul then begin
    Opcode:=SpvOpGroupNonUniformIMul;
   end else begin
    Opcode:=SpvOpGroupNonUniformIAdd;
   end;
   if not ResultType.IsInteger then begin
    inc(Opcode);
   end;
   result:=Result_(Opcode,TypeID,[fModule.ConstantUInt(SpvScopeSubgroup),
                                  ord(Info.Code in [TGUSLBuiltinCode.SubgroupInclusiveAdd,TGUSLBuiltinCode.SubgroupInclusiveMul])+
                                  (2*ord(Info.Code in [TGUSLBuiltinCode.SubgroupExclusiveAdd,TGUSLBuiltinCode.SubgroupExclusiveMul])),aArguments[0]]);
  end;
  TGUSLBuiltinCode.SubgroupAdd,TGUSLBuiltinCode.SubgroupMax,TGUSLBuiltinCode.SubgroupMin:begin
   fModule.Capability(SpvCapabilityGroupNonUniform);
   fModule.Capability(SpvCapabilityGroupNonUniformArithmetic);

   case ResultType.Base of
    TGUSLBase.Float,TGUSLBase.Half,TGUSLBase.Double_:begin
     case Info.Code of
      TGUSLBuiltinCode.SubgroupAdd:begin
       Opcode:=SpvOpGroupNonUniformFAdd;
      end;
      TGUSLBuiltinCode.SubgroupMax:begin
       Opcode:=SpvOpGroupNonUniformFMax;
      end;
      else begin
       Opcode:=SpvOpGroupNonUniformFMin;
      end;
     end;
    end;
    TGUSLBase.UInt,TGUSLBase.UInt64_:begin
     case Info.Code of
      TGUSLBuiltinCode.SubgroupAdd:begin
       Opcode:=SpvOpGroupNonUniformIAdd;
      end;
      TGUSLBuiltinCode.SubgroupMax:begin
       Opcode:=SpvOpGroupNonUniformUMax;
      end;
      else begin
       Opcode:=SpvOpGroupNonUniformUMin;
      end;
     end;
    end;
    else begin
     case Info.Code of
      TGUSLBuiltinCode.SubgroupAdd:begin
       Opcode:=SpvOpGroupNonUniformIAdd;
      end;
      TGUSLBuiltinCode.SubgroupMax:begin
       Opcode:=SpvOpGroupNonUniformSMax;
      end;
      else begin
       Opcode:=SpvOpGroupNonUniformSMin;
      end;
     end;
    end;
   end;

   result:=Result_(Opcode,TypeID,[fModule.ConstantUInt(SpvScopeSubgroup),SpvGroupOperationReduce,aArguments[0]]);
  end;
  TGUSLBuiltinCode.SubgroupShuffle,TGUSLBuiltinCode.SubgroupShuffleXor:begin
   fModule.Capability(SpvCapabilityGroupNonUniform);
   fModule.Capability(SpvCapabilityGroupNonUniformShuffle);

   if Info.Code=TGUSLBuiltinCode.SubgroupShuffle then begin
    result:=Result_(SpvOpGroupNonUniformShuffle,TypeID,[fModule.ConstantUInt(SpvScopeSubgroup),aArguments[0],aArguments[1]]);
   end else begin
    result:=Result_(SpvOpGroupNonUniformShuffleXor,TypeID,[fModule.ConstantUInt(SpvScopeSubgroup),aArguments[0],aArguments[1]]);
   end;
  end;
  TGUSLBuiltinCode.SubgroupBroadcast:begin
   fModule.Capability(SpvCapabilityGroupNonUniform);
   fModule.Capability(SpvCapabilityGroupNonUniformBallot);
   result:=Result_(SpvOpGroupNonUniformBroadcast,TypeID,[fModule.ConstantUInt(SpvScopeSubgroup),aArguments[0],aArguments[1]]);
  end;
  TGUSLBuiltinCode.SubgroupBroadcastFirst:begin
   fModule.Capability(SpvCapabilityGroupNonUniform);
   fModule.Capability(SpvCapabilityGroupNonUniformBallot);
   result:=Result_(SpvOpGroupNonUniformBroadcastFirst,TypeID,[fModule.ConstantUInt(SpvScopeSubgroup),aArguments[0]]);
  end;

  TGUSLBuiltinCode.FloatBitsToUInt,TGUSLBuiltinCode.UIntBitsToFloat,TGUSLBuiltinCode.FloatBitsToInt,
  TGUSLBuiltinCode.IntBitsToFloat:begin
   result:=Result_(SpvOpBitcast,TypeID,[aArguments[0]]);
  end;
  TGUSLBuiltinCode.PackHalf2x16:begin
   result:=GLSL(GLSLPackHalf2x16);
  end;
  TGUSLBuiltinCode.UnpackHalf2x16:begin
   result:=GLSL(GLSLUnpackHalf2x16);
  end;
  TGUSLBuiltinCode.Dot4I8Packed:begin
   result:=DotPacked(true,aArguments[0],aArguments[1]);
  end;
  TGUSLBuiltinCode.Dot4U8Packed:begin
   result:=DotPacked(false,aArguments[0],aArguments[1]);
  end;
  else begin
   result:=0;
  end;
 end;

end;

// The dot product of the four bytes packed in each of two uints, signed or unsigned: one instruction where the device
// has the integer dot product, else the bytes taken apart, multiplied and added
function TGUSLSPIRVWriter.DotPacked(const aSigned:boolean;const aLeft,aRight:TGUSLUInt32):TGUSLUInt32;
var Index:TGUSLInt32;
    Left,Right,ResultType,Offset,Eight,Product:TGUSLUInt32;
begin

 if TGUSLCapability.IntegerDotProduct in fOptions.Capabilities then begin

  fModule.Capability(SpvCapabilityDotProductInput4x8BitPacked);
  fModule.Capability(SpvCapabilityDotProduct);

  if fOptions.Version<TGUSLSPIRVVersion.SPIRV16 then begin
   fModule.Extension('SPV_KHR_integer_dot_product');
  end;

  if aSigned then begin
   result:=Result_(SpvOpSDot,fModule.TypeInt,[aLeft,aRight,SpvPackedVectorFormat4x8Bit]);
  end else begin
   result:=Result_(SpvOpUDot,fModule.TypeUInt,[aLeft,aRight,SpvPackedVectorFormat4x8Bit]);
  end;

  exit;

 end;

 // Each byte of both sides, extended by its sign or by noughts, their products summed
 if aSigned then begin
  ResultType:=fModule.TypeInt;
  Left:=Result_(SpvOpBitcast,ResultType,[aLeft]);
  Right:=Result_(SpvOpBitcast,ResultType,[aRight]);
 end else begin
  ResultType:=fModule.TypeUInt;
  Left:=aLeft;
  Right:=aRight;
 end;

 Eight:=fModule.ConstantUInt(8);
 result:=0;

 for Index:=0 to 3 do begin

  Offset:=fModule.ConstantUInt(TGUSLUInt32(Index*8));

  if aSigned then begin
   Product:=Result_(SpvOpIMul,ResultType,[Result_(SpvOpBitFieldSExtract,ResultType,[Left,Offset,Eight]),
                                          Result_(SpvOpBitFieldSExtract,ResultType,[Right,Offset,Eight])]);
  end else begin
   Product:=Result_(SpvOpIMul,ResultType,[Result_(SpvOpBitFieldUExtract,ResultType,[Left,Offset,Eight]),
                                          Result_(SpvOpBitFieldUExtract,ResultType,[Right,Offset,Eight])]);
  end;

  if Index=0 then begin
   result:=Product;
  end else begin
   result:=Result_(SpvOpIAdd,ResultType,[result,Product]);
  end;

 end;

end;

// An atomic operation on the element its first argument names, of a buffer at the scope of the device, of a shared
// array at that of the workgroup, without ordering; the value before it
function TGUSLSPIRVWriter.Atomic(const aCall:TGUSLOperand):TGUSLUInt32;
var Target:TGUSLSPIRVPointer;
    Info:TGUSLBuiltin;
    Scope,Semantics,TypeID,Value,Comparator,SampleIndex,Capability,Opcode:TGUSLUInt32;
    Element:TGUSLType;
    ValueIndex:TGUSLInt32;
    Signed:boolean;
begin

 Info:=GUSLBuiltinAt(aCall.Info.Builtin);
 if aCall.Info.Kind=TGUSLCallKind.ImageAtomic then begin
  Element:=aCall.Arguments[0].ResourceVariable.VariableType.ScalarType;
  Target.Storage:=SpvStorageImage;
  Target.MemoryQualifiers:=aCall.Arguments[0].ResourceVariable.MemoryQualifiers;
  ValueIndex:=2;
  if aCall.Arguments[0].ResourceVariable.TextureType.Multisampled then begin
   SampleIndex:=Expression(aCall.Arguments[2]);
   inc(ValueIndex);
  end else begin
   SampleIndex:=fModule.ConstantInt(0);
  end;
  Target.ID:=Result_(SpvOpImageTexelPointer,fModule.TypePointer(SpvStorageImage,fModule.TypeOf(Element)),
                     [ResourceValue(aCall.Arguments[0],true),Expression(aCall.Arguments[1]),SampleIndex]);
  if aCall.Arguments[0].Op=TGUSLIRValueOp.Index then begin
   fModule.Decorate(Target.ID,SpvDecorationNonUniform,[]);
  end;
 end else begin
  Element:=aCall.Arguments[0].ExpressionType;
  Target:=PointerOf(aCall.Arguments[0]);
  ValueIndex:=1;
 end;
 if Info.Code<>TGUSLBuiltinCode.AtomicLoad then begin
  Value:=Expression(aCall.Arguments[ValueIndex]);
 end else begin
  Value:=0;
 end;

 if (Target.Storage=SpvStorageWorkgroup) or (Target.Storage=SpvStorageTaskPayloadWorkgroupEXT) then begin
  Scope:=fModule.ConstantUInt(SpvScopeWorkgroup);
 end else begin
  fModule.fDeviceScope:=true;
  Scope:=fModule.ConstantUInt(SpvScopeDevice);
 end;

 if (fModule.fVulkanMemoryModel and (Target.Storage in [SpvStorageStorageBuffer,SpvStorageImage])) and
    (TGUSLMemoryQualifier.Volatile_ in Target.MemoryQualifiers) then begin
  Semantics:=fModule.ConstantUInt($8000); // Volatile
 end else begin
  Semantics:=fModule.ConstantUInt(0);
 end;
 TypeID:=fModule.TypeOf(Element);
 Signed:=Element.Base in [TGUSLBase.Int,TGUSLBase.Int64_];
 if Element.IsInteger and (Element.ScalarBytes=8) then begin
  fModule.Capability(SpvCapabilityInt64Atomics);
 end;

 // Floating-point arithmetic has width-specific SPIR-V capabilities.
 if (not Element.IsInteger) and (Info.Code in [TGUSLBuiltinCode.AtomicAdd,TGUSLBuiltinCode.AtomicMin,TGUSLBuiltinCode.AtomicMax]) then begin
  if Info.Code=TGUSLBuiltinCode.AtomicAdd then begin
   Opcode:=SpvOpAtomicFAddEXT;
   if Element.Base=TGUSLBase.Half then begin
    fModule.Extension('SPV_EXT_shader_atomic_float16_add');
    Capability:=6095;
   end else begin
    fModule.Extension('SPV_EXT_shader_atomic_float_add');
    Capability:=6033+ord(Element.Base=TGUSLBase.Double_);
   end;
  end else begin
   fModule.Extension('SPV_EXT_shader_atomic_float_min_max');
   Opcode:=SpvOpAtomicFMinEXT+ord(Info.Code=TGUSLBuiltinCode.AtomicMax);
   if Element.Base=TGUSLBase.Half then begin
    Capability:=5616;
   end else begin
    Capability:=5612+ord(Element.Base=TGUSLBase.Double_);
   end;
  end;
  fModule.Capability(Capability);
  result:=Result_(Opcode,TypeID,[Target.ID,Scope,Semantics,Value]);
  exit;
 end;

 case Info.Code of
  TGUSLBuiltinCode.AtomicLoad:begin
   result:=Result_(SpvOpAtomicLoad,TypeID,[Target.ID,Scope,Semantics]);
  end;
  TGUSLBuiltinCode.AtomicStore:begin
   Code(SpvOpAtomicStore,[Target.ID,Scope,Semantics,Value]);
   result:=0;
  end;
  TGUSLBuiltinCode.AtomicAdd:begin
   result:=Result_(SpvOpAtomicIAdd,TypeID,[Target.ID,Scope,Semantics,Value]);
  end;
  TGUSLBuiltinCode.AtomicAnd..TGUSLBuiltinCode.AtomicXor:begin
   result:=Result_(SpvOpAtomicAnd+(ord(Info.Code)-ord(TGUSLBuiltinCode.AtomicAnd)),TypeID,[Target.ID,Scope,Semantics,Value]);
  end;
  TGUSLBuiltinCode.AtomicMax:begin
   if Signed then begin
    result:=Result_(SpvOpAtomicSMax,TypeID,[Target.ID,Scope,Semantics,Value]);
   end else begin
    result:=Result_(SpvOpAtomicUMax,TypeID,[Target.ID,Scope,Semantics,Value]);
   end;
  end;
  TGUSLBuiltinCode.AtomicMin:begin
   if Signed then begin
    result:=Result_(SpvOpAtomicSMin,TypeID,[Target.ID,Scope,Semantics,Value]);
   end else begin
    result:=Result_(SpvOpAtomicUMin,TypeID,[Target.ID,Scope,Semantics,Value]);
   end;
  end;
  TGUSLBuiltinCode.AtomicExchange:begin
   result:=Result_(SpvOpAtomicExchange,TypeID,[Target.ID,Scope,Semantics,Value]);
  end;
  else begin

   // atomicCompareExchange(element, compare, value): the value written where the element equals compare
   Comparator:=Value;
   Value:=Expression(aCall.Arguments[ValueIndex+1]);
   result:=Result_(SpvOpAtomicCompareExchange,TypeID,[Target.ID,Scope,Semantics,Semantics,Value,Comparator]);
  end;
 end;

end;

// Multiply a row-major signed byte tile by a column-major signed byte tile, storing the row-major product
procedure TGUSLSPIRVWriter.CooperativeMatrix(const aCall:TGUSLOperand);
var Rows,Columns,Depth,Stride,ByteType,LeftType,RightType,ProductType,RowMajor,ColumnMajor:TGUSLUInt32;
    Left,Right,Product:TGUSLUInt32;
    Destination:TGUSLSPIRVPointer;
begin

 fModule.Capability(SpvCapabilityInt8);
 fModule.Capability(SpvCapabilityCooperativeMatrixKHR);
 fModule.Extension('SPV_KHR_cooperative_matrix');

 // The dimensions are constant IDs shared by the types and the packed strides
 Rows:=Expression(aCall.Arguments[3]);
 Columns:=Expression(aCall.Arguments[4]);
 Depth:=Expression(aCall.Arguments[5]);

 if aCall.Arguments[0].ExpressionType.Base=TGUSLBase.UInt then begin
  Stride:=fModule.ConstantUInt(TGUSLUInt32(aCall.Arguments[5].Data.IntegerValue) div 4);
 end else begin
  Stride:=Depth;
 end;

 ByteType:=fModule.TypeScalar(TGUSLBase.Int8);
 LeftType:=fModule.TypeCooperativeMatrix(ByteType,Rows,Depth,0);
 RightType:=fModule.TypeCooperativeMatrix(ByteType,Depth,Columns,1);
 ProductType:=fModule.TypeCooperativeMatrix(fModule.TypeInt,Rows,Columns,2);

 // All four integer matrix operands are signed; accumulation starts at zero
 RowMajor:=fModule.ConstantUInt(0);
 ColumnMajor:=fModule.ConstantUInt(1);
 Left:=Result_(SpvOpCooperativeMatrixLoadKHR,LeftType,[PointerOf(aCall.Arguments[0]).ID,RowMajor,Stride]);
 Right:=Result_(SpvOpCooperativeMatrixLoadKHR,RightType,[PointerOf(aCall.Arguments[1]).ID,ColumnMajor,Stride]);
 Product:=fModule.ConstantComposite(ProductType,[fModule.ConstantInt(0)]);
 Product:=Result_(SpvOpCooperativeMatrixMulAddKHR,ProductType,[Left,Right,Product,$f]);
 Destination:=PointerOf(aCall.Arguments[2]);
 Code(SpvOpCooperativeMatrixStoreKHR,[Destination.ID,Product,RowMajor,Columns]);

end;

// Vulkan supplies affine transforms as four float3 columns.
function TGUSLSPIRVWriter.RayTransformType:TGUSLUInt32;
begin
 result:=fModule.TypeOf(TGUSLType.MakeMatrix(TGUSLBase.Float,3,4));
end;

function TGUSLSPIRVWriter.ExpandRayTransform(const aMatrix:TGUSLUInt32):TGUSLUInt32;
var Column:TGUSLInt32;
    SourceType,VectorType,Vector,Weight:TGUSLUInt32;
    Columns:TGUSLSPIRVFourIDs;
begin
 SourceType:=fModule.TypeOf(TGUSLType.Vec(3));
 VectorType:=fModule.TypeOf(TGUSLType.Vec(4));
 for Column:=0 to length(Columns)-1 do begin
  Vector:=Result_(SpvOpCompositeExtract,SourceType,[aMatrix,TGUSLUInt32(Column)]);
  if Column=3 then begin
   Weight:=fModule.ConstantFloat(1.0);
  end else begin
   Weight:=fModule.ConstantFloat(0.0);
  end;
  Columns[Column]:=Result_(SpvOpCompositeConstruct,VectorType,[Vector,Weight]);
 end;
 result:=Result_(SpvOpCompositeConstruct,fModule.TypeOf(TGUSLType.MakeMatrix(TGUSLBase.Float,4,4)),Columns);
end;

function TGUSLSPIRVWriter.RayCall(const aCall:TGUSLOperand):TGUSLUInt32;
var Operation:TGUSLRayOperation;
    Info:TGUSLRayOperationInfo;
    Arguments:TGUSLSPIRVIDs;
    Index:TGUSLInt32;
    Ray:TGUSLSPIRVFourIDs;
    TypeID,RayIndex,Selector:TGUSLUInt32;
begin

 Operation:=TGUSLRayOperation(aCall.Info.Builtin);
 Info:=GUSLRayOperations[Operation];
 TypeID:=fModule.TypeOf(aCall.ExpressionType);

 // A query object, ray payload or callable data operand is passed by pointer.
 SetLength(Arguments,aCall.ArgumentCount);
 for Index:=0 to length(Arguments)-1 do begin
  if (((Operation>=TGUSLRayOperation.Init) and (Index=0)) or ((Operation=TGUSLRayOperation.Trace) and (Index=2))) or
     ((Operation=TGUSLRayOperation.Execute) and (Index=1)) then begin
   Arguments[Index]:=PointerOf(aCall.Arguments[Index]).ID;
  end else begin
   Arguments[Index]:=Expression(aCall.Arguments[Index]);
  end;
 end;

 result:=0;
 if Operation in [TGUSLRayOperation.Trace,TGUSLRayOperation.Init] then begin
  if Operation=TGUSLRayOperation.Trace then begin
   RayIndex:=1;
  end else begin
   RayIndex:=2;
  end;
  for Index:=0 to 3 do begin
   Ray[Index]:=Result_(SpvOpCompositeExtract,fModule.TypeOf(fProgram.RayType.Struct[Index]^.MemberType),
                       [Arguments[RayIndex],TGUSLUInt32(Index)]);
  end;
  if Operation=TGUSLRayOperation.Trace then begin
   Code(Info.Opcode,[Arguments[0],Arguments[3],Arguments[4],Arguments[5],Arguments[6],Arguments[7],
                     Ray[0],Ray[1],Ray[2],Ray[3],Arguments[2]]);
  end else begin
   Code(Info.Opcode,[Arguments[0],Arguments[1],Arguments[3],Arguments[4],Ray[0],Ray[1],Ray[2],Ray[3]]);
  end;
 end else if Info.Selector<>TGUSLIntersectionSelector.None then begin
  Selector:=fModule.ConstantUInt(ord(Info.Selector=TGUSLIntersectionSelector.Committed));
  if aCall.ExpressionType.Matrix then begin
   result:=ExpandRayTransform(Result_(Info.Opcode,RayTransformType,[Arguments[0],Selector]));
  end else begin
   result:=Result_(Info.Opcode,TypeID,[Arguments[0],Selector]);
  end;
  // Candidate kind is triangle=0 or AABB=1 in SPIR-V. GUSL reserves zero for a miss.
  if Operation=TGUSLRayOperation.CandidateType then begin
   result:=Result_(SpvOpIAdd,TypeID,[result,fModule.ConstantUInt(1)]);
  end;
 end else if not aCall.ExpressionType.IsVoid then begin
  result:=Result_(Info.Opcode,TypeID,Arguments);
 end else begin
  Code(Info.Opcode,Arguments);
  if Operation in [TGUSLRayOperation.Ignore,TGUSLRayOperation.TerminateRay] then begin
   fEnded:=true;
  end;
 end;

end;

// Load the image or sampler descriptor selected by the invocation.
function TGUSLSPIRVWriter.ResourceValue(const aOperand:TGUSLOperand;const aAddressOnly:boolean):TGUSLUInt32;
var Variable:TGUSLVariable;
    Address,Element,Index:TGUSLUInt32;
    Indexed:boolean;
begin

 Variable:=aOperand.ResourceVariable;
 Address:=fDescriptorIDs[Variable.Binding];
 Indexed:=aOperand.Op=TGUSLIRValueOp.Index;
 Index:=0;
 if Indexed then begin
  Index:=Expression(aOperand.Input(1));
  fModule.Capability(SpvCapabilityShaderNonUniform);
 end;

 Element:=fModule.TextureType(Variable.Kind,Variable.TextureType,Variable.ImageFormat);
 if Indexed then begin
  if Variable.TextureType.IsAttachment then begin
   fModule.Capability(5310); // InputAttachmentArrayNonUniformIndexing
  end else if Variable.TextureType.Shape=TGUSLTextureShape.TextureBuffer then begin
   fModule.Capability(5311+ord(Variable.Kind=TGUSLVariableKind.StorageImage));
  end else if Variable.Kind=TGUSLVariableKind.StorageImage then begin
   fModule.Capability(SpvCapabilityStorageImageArrayNonUniformIndexing);
  end else begin
   fModule.Capability(SpvCapabilitySampledImageArrayNonUniformIndexing);
  end;
  Address:=Result_(SpvOpAccessChain,fModule.TypePointer(SpvStorageUniformConstant,Element),[Address,Index]);
  fModule.Decorate(Address,SpvDecorationNonUniform,[]);
 end;
 if aAddressOnly then begin
  result:=Address;
  exit;
 end;
 result:=Result_(SpvOpLoad,Element,[Address]);
 if Indexed then begin
  fModule.Decorate(result,SpvDecorationNonUniform,[]);
 end;

end;

// The sampled-image instruction and its consumer must belong to the same basic block.
function TGUSLSPIRVWriter.Sample(const aCall:TGUSLOperand):TGUSLUInt32;
var Pair:TGUSLSamplingPair;
    CoordinateIndex:TGUSLInt32;
    Coordinates,Image,Sampler,CombinedType,ResultType,Opcode:TGUSLUInt32;
    Operands:TGUSLWords;
    ArgumentIndex,Count:TGUSLInt32;
    MaskIndex,Width,Component:TGUSLInt32;
    OriginalCoordinates:TGUSLUInt32;
    Shuffle:TGUSLWords;
 function OffsetID:TGUSLUInt32;
 var Components,Vectors:TGUSLSPIRVIDs;
     Index,VectorIndex:TGUSLInt32;
     OffsetType:TGUSLType;
 begin
  OffsetType:=aCall.Arguments[aCall.Info.OffsetArgument].ExpressionType;
  if OffsetType.Size=1 then begin
   result:=fModule.ConstantInt(aCall.Info.OffsetValues[0]);
   exit;
  end;
  SetLength(Components,OffsetType.Size);
  SetLength(Vectors,length(aCall.Info.OffsetValues) div OffsetType.Size);
  for VectorIndex:=0 to length(Vectors)-1 do begin
   for Index:=0 to length(Components)-1 do begin
    Components[Index]:=fModule.ConstantInt(aCall.Info.OffsetValues[(VectorIndex*OffsetType.Size)+Index]);
   end;
   Vectors[VectorIndex]:=fModule.ConstantComposite(fModule.TypeOf(OffsetType.ElementType),Components);
  end;
  if length(Vectors)=1 then begin
   result:=Vectors[0];
  end else begin
   result:=fModule.ConstantComposite(fModule.TypeOf(OffsetType),Vectors);
  end;
 end;
begin
 Pair:=fProgram.SamplingPairs[aCall.Info.SamplingPair];
 CoordinateIndex:=1+ord(Pair.Texture<>Pair.Sampler);
 Coordinates:=0;
 if CoordinateIndex<aCall.ArgumentCount then begin
  Coordinates:=Expression(aCall.Arguments[CoordinateIndex]);
 end;
 ResultType:=fModule.TypeOf(aCall.ExpressionType);
 if aCall.Info.Kind in [TGUSLCallKind.TextureSize,TGUSLCallKind.TexelFetch,TGUSLCallKind.TextureSamples,TGUSLCallKind.TextureQueryLevels] then begin
  Image:=ResourceValue(aCall.Arguments[0]);
  if Pair.Texture.Kind=TGUSLVariableKind.SampledImage then begin
   Image:=Result_(SpvOpImage,fModule.TextureType(TGUSLVariableKind.Texture,Pair.Texture.TextureType,Pair.Texture.ImageFormat),[Image]);
   if Pair.Texture.DescriptorLength<>0 then begin
    fModule.Decorate(Image,SpvDecorationNonUniform,[]);
   end;
  end;
  if aCall.Info.Kind=TGUSLCallKind.TextureSize then begin
   fModule.Capability(50); // ImageQuery
   if Coordinates=0 then begin
    result:=Result_(SpvOpImageQuerySize,ResultType,[Image]);
   end else begin
    result:=Result_(SpvOpImageQuerySizeLod,ResultType,[Image,Coordinates]);
   end;
  end else if aCall.Info.Kind in [TGUSLCallKind.TextureSamples,TGUSLCallKind.TextureQueryLevels] then begin
   fModule.Capability(50);
   result:=Result_(SpvOpImageQueryLevels+ord(aCall.Info.Kind=TGUSLCallKind.TextureSamples),ResultType,[Image]);
  end else if Pair.Texture.TextureType.Shape=TGUSLTextureShape.TextureBuffer then begin
   result:=Result_(SpvOpImageFetch,ResultType,[Image,Coordinates]);
  end else if Pair.Texture.TextureType.Multisampled then begin
   result:=Result_(SpvOpImageFetch,ResultType,[Image,Coordinates,64,Expression(aCall.Arguments[CoordinateIndex+1])]);
  end else if aCall.Info.OffsetArgument>=0 then begin
   result:=Result_(SpvOpImageFetch,ResultType,[Image,Coordinates,2 or 8,Expression(aCall.Arguments[CoordinateIndex+1]),OffsetID]);
  end else begin
   result:=Result_(SpvOpImageFetch,ResultType,[Image,Coordinates,2,Expression(aCall.Arguments[CoordinateIndex+1])]);
  end;
  exit;
 end;

 SetLength(Operands,8);
 OriginalCoordinates:=Coordinates;
 if aCall.Info.Projected then begin
  // SPIR-V expects q immediately after the texture dimensions. GLSL accepts q in w as well.
  Width:=Pair.Texture.TextureType.CoordinateSize;
    if aCall.Arguments[CoordinateIndex].ExpressionType.Size<>(Width+1) then begin
   SetLength(Shuffle,Width+3);
   Shuffle[0]:=Coordinates;
   Shuffle[1]:=Coordinates;
   for Component:=0 to Width-1 do begin
    Shuffle[Component+2]:=Component;
   end;
   Shuffle[Width+2]:=aCall.Arguments[CoordinateIndex].ExpressionType.Size-1;
   Coordinates:=Result_(SpvOpVectorShuffle,fModule.TypeOf(TGUSLType.Vec(Width+1)),Shuffle);
  end;
 end;
 Operands[1]:=Coordinates;
 ArgumentIndex:=CoordinateIndex+1;
 Count:=2;
 if aCall.Info.Kind=TGUSLCallKind.TextureQueryLod then begin
  fModule.Capability(50);
  Opcode:=SpvOpImageQueryLod;
 end else if Pair.Texture.TextureType.Shadow then begin
  if aCall.Info.Projected then begin
   Operands[Count]:=Result_(SpvOpCompositeExtract,fModule.TypeFloat,[OriginalCoordinates,2]);
  end else begin
   Operands[Count]:=Expression(aCall.Arguments[ArgumentIndex]);
   inc(ArgumentIndex);
  end;
  inc(Count);
  Opcode:=SpvOpImageSampleDrefImplicitLod;
 end else begin
  Opcode:=SpvOpImageSampleImplicitLod;
 end;
 if aCall.Info.Kind=TGUSLCallKind.Gather then begin
  if Pair.Texture.TextureType.Shadow then begin
   Opcode:=SpvOpImageDrefGather;
  end else begin
   Opcode:=SpvOpImageGather;
   Operands[Count]:=fModule.ConstantInt(aCall.Info.GatherComponent);
   inc(Count);
  end;
 end;
 MaskIndex:=Count;
 if aCall.Info.Projected then begin
  if Pair.Texture.TextureType.Shadow then begin
   Opcode:=SpvOpImageSampleProjDrefImplicitLod;
  end else begin
   Opcode:=SpvOpImageSampleProjImplicitLod;
  end;
 end;
 if aCall.Info.ZeroLod then begin
  Operands[Count]:=2;
  Operands[Count+1]:=fModule.ConstantFloat(0.0);
  inc(Count,2);
  inc(Opcode);
 end else if aCall.Info.BiasArgument>=0 then begin
  Operands[Count]:=1;
  Operands[Count+1]:=Expression(aCall.Arguments[aCall.Info.BiasArgument]);
  inc(Count,2);
 end else if not (aCall.Info.Kind in [TGUSLCallKind.Sample,TGUSLCallKind.TextureQueryLod,TGUSLCallKind.Gather]) then begin
  case aCall.Info.Kind of
   TGUSLCallKind.SampleBias:begin
    Operands[Count]:=1;
   end;
   TGUSLCallKind.SampleLod:begin
    Operands[Count]:=2;
    inc(Opcode);
   end;
   else begin
    Operands[Count]:=4;
    inc(Opcode);
   end;
  end;
  inc(Count);
  while (ArgumentIndex<aCall.ArgumentCount) and (ArgumentIndex<>aCall.Info.OffsetArgument) do begin
   Operands[Count]:=Expression(aCall.Arguments[ArgumentIndex]);
   inc(Count);
   inc(ArgumentIndex);
  end;
 end;
 if aCall.Info.OffsetArgument>=0 then begin
  if Count=MaskIndex then begin
   Operands[MaskIndex]:=0;
   inc(Count);
  end;
  if aCall.Info.Name='textureGatherOffsets' then begin
   fModule.Capability(25); // ImageGatherExtended
   Operands[MaskIndex]:=Operands[MaskIndex] or 32;
  end else begin
   Operands[MaskIndex]:=Operands[MaskIndex] or 8;
  end;
  Operands[Count]:=OffsetID;
  inc(Count);
 end;
 SetLength(Operands,Count);
 CombinedType:=fModule.TextureType(TGUSLVariableKind.SampledImage,Pair.Texture.TextureType,Pair.Texture.ImageFormat);
 Image:=ResourceValue(aCall.Arguments[0]);
 if Pair.Texture<>Pair.Sampler then begin
  Sampler:=ResourceValue(aCall.Arguments[1]);
  Image:=Result_(SpvOpSampledImage,CombinedType,[Image,Sampler]);
  if (Pair.Texture.DescriptorLength<>0) or (Pair.Sampler.DescriptorLength<>0) then begin
   fModule.Decorate(Image,SpvDecorationNonUniform,[]);
  end;
 end;
 Operands[0]:=Image;
 result:=Result_(Opcode,ResultType,Operands);
end;

function TGUSLSPIRVWriter.Call(const aCall:TGUSLOperand):TGUSLUInt32;
var Arguments:TGUSLSPIRVIDs;
    Instruction:TGUSLInstructionInfo;
    Extension:TGUSLUTF8String;
    Destinations:TGUSLSPIRVPointers;
    Bases:TGUSLOperands;
    SavedTarget:TGUSLOperand;
    SavedPointer:TGUSLSPIRVPointer;
    Pointer_:TGUSLSPIRVPointer;
    Index:TGUSLInt32;
    Mask,BufferPointer:TGUSLUInt32;
    Operands:TGUSLWords;
begin

 if aCall.Info.Kind=TGUSLCallKind.SPIRVInstruction then begin
  Instruction:=GUSLInstruction(aCall.Info.Builtin);
  if Instruction.Capability<>0 then begin
   fModule.Capability(Instruction.Capability);
  end;
  Extension:=Instruction.Extension;
  if assigned(aCall.Info.Callee) and (aCall.Info.Callee.InstructionExtension<>'') then begin
   Extension:=aCall.Info.Callee.InstructionExtension;
  end;
  if Extension<>'' then begin
   fModule.Extension(Extension);
  end;

  SetLength(Operands,aCall.ArgumentCount);
  for Index:=0 to length(Operands)-1 do begin
   if assigned(aCall.Info.Callee) and aCall.Info.Callee.Parameters[Index].SPIRVByReference then begin
    Operands[Index]:=PointerOf(aCall.Arguments[Index]).ID;
   end else if assigned(aCall.Info.Callee) and aCall.Info.Callee.Parameters[Index].SPIRVLiteral then begin
    Operands[Index]:=aCall.Arguments[Index].Data.IntegerValue;
   end else if (Index<length(aCall.Info.SPIRVOperandKinds)) and (aCall.Info.SPIRVOperandKinds[Index+1]='T') then begin
    Operands[Index]:=fModule.TypeOf(aCall.Arguments[Index].ExpressionType);
   end else begin
    Operands[Index]:=Expression(aCall.Arguments[Index]);
   end;
  end;
  if aCall.ExpressionType.IsVoid then begin
   Code(Instruction.Opcode,Operands);
   result:=0;
  end else begin
   result:=Result_(Instruction.Opcode,fModule.TypeOf(aCall.ExpressionType),Operands);
  end;
  exit;
 end else if aCall.Info.Kind=TGUSLCallKind.ArrayLength then begin
  BufferPointer:=fBufferIDs[aCall.Info.LengthBuffer.Slot];
  Index:=0;
  if aCall.Arguments[0].Op=TGUSLIRValueOp.Member then begin
   Index:=aCall.Arguments[0].Data.MemberIndex;
   if aCall.Info.LengthBuffer.DescriptorLength<>0 then begin
    Pointer_:=PointerOf(aCall.Arguments[0].Input(0));
    BufferPointer:=Pointer_.ID;
   end;
  end;
  result:=Result_(SpvOpArrayLength,fModule.TypeUInt,[BufferPointer,TGUSLUInt32(Index)]);
  result:=Result_(SpvOpBitcast,fModule.TypeInt,[result]);
  exit;
 end else if aCall.Info.Kind=TGUSLCallKind.AddressCast then begin
  result:=Expression(aCall.Arguments[0]);
  if fModule.TypeOf(aCall.ExpressionType)<>fModule.TypeOf(aCall.Arguments[0].ExpressionType) then begin
   result:=Result_(SpvOpBitcast,fModule.TypeOf(aCall.ExpressionType),[result]);
  end;
  exit;
 end else if aCall.Info.Kind in [TGUSLCallKind.AddressLoad,TGUSLCallKind.AddressStore] then begin
  Pointer_:=PhysicalPointer(Expression(aCall.Arguments[0]),fModule.ConstantUInt(0),aCall.Info.AddressElement,
                            aCall.Info.AddressElement.ScalarAlignment,aCall.Arguments[0].ExpressionType.IsVector);
  if aCall.Info.Kind=TGUSLCallKind.AddressLoad then begin
   result:=Load(Pointer_);
  end else begin
   StoreTo(Pointer_,Expression(aCall.Arguments[1]));
   result:=0;
  end;
  exit;
 end else if aCall.Info.Kind in [TGUSLCallKind.Sample..TGUSLCallKind.TextureSize] then begin
  result:=Sample(aCall);
  exit;
 end else if aCall.Info.Kind=TGUSLCallKind.Interpolate then begin
  fModule.Capability(52); // InterpolationFunction
  SetLength(Operands,aCall.ArgumentCount);
  Operands[0]:=fStageIDs[aCall.Info.Interpolant.Slot];
  if length(Operands)>1 then begin
   Operands[1]:=Expression(aCall.Arguments[1]);
  end;
  result:=ExtInst(fModule.TypeOf(aCall.ExpressionType),76+ord(aCall.Info.Name='interpolateAtSample')+(2*ord(aCall.Info.Name='interpolateAtOffset')),Operands);
  exit;
 end else if aCall.Info.Kind=TGUSLCallKind.SubpassLoad then begin
  SetLength(Operands,2);
  Operands[0]:=ResourceValue(aCall.Arguments[0]);
  Operands[1]:=fModule.ConstantComposite(fModule.TypeOf(TGUSLType.Make(TGUSLBase.Int,2)),
                                         [fModule.ConstantInt(0),fModule.ConstantInt(0)]);
  if aCall.ArgumentCount=2 then begin
   SetLength(Operands,4);
   Operands[2]:=64; // Sample
   Operands[3]:=Expression(aCall.Arguments[1]);
  end;
  result:=Result_(SpvOpImageRead,fModule.TypeOf(aCall.ExpressionType),Operands);
  exit;
 end else if aCall.Info.Kind=TGUSLCallKind.ImageSamples then begin
  fModule.Capability(50);
  result:=Result_(SpvOpImageQuerySamples,fModule.TypeOf(aCall.ExpressionType),[ResourceValue(aCall.Arguments[0])]);
  exit;
 end else if aCall.Info.Kind=TGUSLCallKind.ImageSize then begin
  fModule.Capability(50);
  result:=Result_(SpvOpImageQuerySize,fModule.TypeOf(aCall.ExpressionType),[ResourceValue(aCall.Arguments[0])]);
  exit;
 end else if aCall.Info.Kind=TGUSLCallKind.ImageAtomic then begin
  result:=Atomic(aCall);
  exit;
 end else if aCall.Info.Kind in [TGUSLCallKind.ImageLoad,TGUSLCallKind.ImageStore] then begin
  if aCall.Arguments[0].ResourceVariable.ImageFormat=TGUSLImageFormat.Unknown then begin
   if aCall.Info.Kind=TGUSLCallKind.ImageStore then begin
    fModule.Capability(56); // StorageImageWriteWithoutFormat
   end else begin
    fModule.Capability(55); // StorageImageReadWithoutFormat
   end;
  end;
  SetLength(Operands,aCall.ArgumentCount);
  Operands[0]:=ResourceValue(aCall.Arguments[0]);
  for Index:=1 to length(Operands)-1 do begin
   Operands[Index]:=Expression(aCall.Arguments[Index]);
  end;
  if aCall.Arguments[0].ResourceVariable.TextureType.Multisampled then begin
   SetLength(Operands,length(Operands)+1);
   Operands[high(Operands)]:=Operands[2];
   if aCall.Info.Kind=TGUSLCallKind.ImageStore then begin
    Operands[2]:=Operands[3];
   end;
   Operands[high(Operands)-1]:=64; // Sample
  end;
  if fModule.fVulkanMemoryModel then begin
   Mask:=VulkanAccessMask(aCall.Arguments[0].ResourceVariable.MemoryQualifiers,true,aCall.Info.Kind=TGUSLCallKind.ImageStore);
   if Mask<>0 then begin
    Index:=2+ord(aCall.Info.Kind=TGUSLCallKind.ImageStore);
    if Index=length(Operands) then begin
     SetLength(Operands,Index+1);
    end;
    Operands[Index]:=Operands[Index] or Mask;
    SetLength(Operands,length(Operands)+1);
    Operands[high(Operands)]:=fModule.ConstantUInt(SpvScopeQueueFamily);
   end;
  end;
  if aCall.Info.Kind=TGUSLCallKind.ImageStore then begin
   Code(SpvOpImageWrite,Operands);
   result:=0;
  end else begin
   result:=Result_(SpvOpImageRead,fModule.TypeOf(aCall.ExpressionType),Operands);
  end;
  exit;
 end else if aCall.Info.Kind=TGUSLCallKind.RayOperation then begin
  result:=RayCall(aCall);
  exit;
 end;

 if (aCall.Info.Kind=TGUSLCallKind.Builtin) and (GUSLBuiltinAt(aCall.Info.Builtin).Code=TGUSLBuiltinCode.CoopMatMulI8) then begin
  CooperativeMatrix(aCall);
  result:=0;
  exit;
 end;

 if (aCall.Info.Kind=TGUSLCallKind.Builtin) and (GUSLBuiltinAt(aCall.Info.Builtin).Code=TGUSLBuiltinCode.SIMDMatMulHalf8x8) then begin
  raise EGUSLError.CreateAt(TGUSLIRSource(aCall).Position,'The half SIMD-group matrix requires Metal',TGUSLIRSource(aCall).Module);
 end;

 if (aCall.Info.Kind=TGUSLCallKind.Builtin) and
    (GUSLBuiltinAt(aCall.Info.Builtin).Code in [TGUSLBuiltinCode.AtomicAdd..TGUSLBuiltinCode.AtomicCompareExchange,
                                           TGUSLBuiltinCode.AtomicLoad,TGUSLBuiltinCode.AtomicStore]) then begin
  result:=Atomic(aCall);
  exit;
 end;

 // Evaluate the call arguments in their declared order.
 Arguments:=nil;
 Bases:=nil;
 Destinations:=nil;
 SetLength(Arguments,aCall.ArgumentCount);
 if (aCall.Info.Kind=TGUSLCallKind.Function_) or ((aCall.Info.Kind=TGUSLCallKind.Builtin) and (GUSLBuiltinAt(aCall.Info.Builtin).FirstOutput>=0)) then begin
  SetLength(Destinations,length(Arguments));
  SetLength(Bases,length(Arguments));
 end;
 SavedTarget:=fUpdateTarget;
 SavedPointer:=fUpdatePointer;

 for Index:=0 to aCall.ArgumentCount-1 do begin
  if aCall.Arguments[Index].ExpressionType.Base=TGUSLBase.RayQuery then begin
   Arguments[Index]:=PointerOf(aCall.Arguments[Index]).ID;
  end else if aCall.ArgumentMode(Index)<>TGUSLParameterMode.Input then begin
   // Capture each address before the call. A swizzle is copied back into its original vector.
   Bases[Index]:=aCall.Arguments[Index];
    if (Bases[Index].Op=TGUSLIRValueOp.Member) and not HasPointer(Bases[Index]) then begin
    Bases[Index]:=Bases[Index].Input(0);
   end;
   Destinations[Index]:=PointerOf(Bases[Index]);
   Arguments[Index]:=LocalVariable(aCall.Arguments[Index].ExpressionType);
   if aCall.ArgumentMode(Index)=TGUSLParameterMode.InputOutput then begin
    fUpdateTarget:=Bases[Index];
    fUpdatePointer:=Destinations[Index];
    Code(SpvOpStore,[Arguments[Index],Expression(aCall.Arguments[Index])]);
    fUpdateTarget:=SavedTarget;
    fUpdatePointer:=SavedPointer;
   end;
  end else begin
   Arguments[Index]:=Expression(aCall.Arguments[Index]);
  end;
 end;

 // Emit the call according to its resolved kind.
 case aCall.Info.Kind of
  TGUSLCallKind.Function_:begin
   Operands:=nil;
   SetLength(Operands,1+length(Arguments));
   Operands[0]:=fFunctionIDs[aCall.Info.Callee.Number];

   for Index:=0 to length(Arguments)-1 do begin
    Operands[1+Index]:=Arguments[Index];
   end;

   result:=Result_(SpvOpFunctionCall,fModule.TypeOf(aCall.ExpressionType),Operands);
  end;
  TGUSLCallKind.Builtin:begin
   result:=Builtin(aCall,Arguments);
  end;
  else begin
   result:=Construct(aCall,Arguments);
  end;
 end;

 for Index:=0 to length(Bases)-1 do begin
  if Bases[Index].Valid then begin
   fUpdateTarget:=Bases[Index];
   fUpdatePointer:=Destinations[Index];
   Store(aCall.Arguments[Index],Result_(SpvOpLoad,fModule.TypeOf(aCall.Arguments[Index].ExpressionType),[Arguments[Index]]));
   fUpdateTarget:=SavedTarget;
   fUpdatePointer:=SavedPointer;
  end;
 end;

end;

// Translate a typed shader expression into the target representation.
function TGUSLSPIRVWriter.Expression(const aExpression:TGUSLOperand):TGUSLUInt32;
var Literal:TGUSLIRValue;
    Variable:TGUSLVariable;
    Member:TGUSLOperand;
    Unary:TGUSLOperand;
    Assignment:TGUSLOperand;
    Old,New,One,Value:TGUSLUInt32;
    DoubleBits:TGUSLInt64;
    Operands:TGUSLWords;
    Index:TGUSLInt32;
    TypeID:TGUSLUInt32;
    Binary_:TGUSLBinaryOperator;
    SavedNode:TGUSLIRSource;
begin

 result:=0;
 SavedNode:=fNode;
 fNode:=aExpression;
 TypeID:=fModule.TypeOf(aExpression.ExpressionType);

 if aExpression.Op=TGUSLIRValueOp.Literal then begin

  Literal:=aExpression.Data;

  case Literal.LiteralKind of
   TGUSLLiteralKind.Int64_,TGUSLLiteralKind.UInt64_:begin
    result:=fModule.ConstantWide(Literal.ValueType.Base,Literal.IntegerValue);
   end;
   TGUSLLiteralKind.Int:begin
    result:=fModule.ConstantInt(Literal.IntegerValue);
   end;
   TGUSLLiteralKind.UInt:begin
    result:=fModule.ConstantUInt(TGUSLUInt32(Literal.IntegerValue));
   end;
   TGUSLLiteralKind.Float:begin
    if Literal.ValueType.Base=TGUSLBase.Half then begin
     result:=HalfConstant(Literal.FloatValue);
    end else begin
     result:=fModule.ConstantFloat(Literal.FloatValue);
    end;
   end;
   TGUSLLiteralKind.Double_:begin
    Move(Literal.FloatValue,DoubleBits,SizeOf(DoubleBits));
    result:=fModule.ConstantWide(TGUSLBase.Double_,DoubleBits);
   end;
   else begin
    result:=fModule.ConstantBool(Literal.BoolValue);
   end;
  end;

 end else if aExpression.Op=TGUSLIRValueOp.Symbol then begin

  Variable:=aExpression.Variable;

  if aExpression.LocalVersion>0 then begin
   result:=fIRValues[fIRVersions[aExpression.LocalVersion].Representative];
  end else if Variable.Kind=TGUSLVariableKind.Spec then begin
   result:=fSpecIDs[Variable.Slot];
  end else if (Variable.Kind=TGUSLVariableKind.RayBuiltin) and Variable.VariableType.Matrix then begin
   result:=ExpandRayTransform(Result_(SpvOpLoad,RayTransformType,[fRayIDs[Variable.Slot]]));
  end else begin
   result:=Load(PointerOf(aExpression));
   if fProgram.EntryPoint.PixelCenterInteger and (Variable=fProgram.Builtins[TGUSLBuiltinVariable.FragCoord]) then begin
    Value:=fModule.ConstantComposite(TypeID,[fModule.ConstantFloat(0.5),fModule.ConstantFloat(0.5),fModule.ConstantFloat(0.0),fModule.ConstantFloat(0.0)]);
    result:=Result_(SpvOpFSub,TypeID,[result,Value]);
   end;
  end;

 end else if aExpression.Op=TGUSLIRValueOp.Unary then begin

  Unary:=aExpression;

  case Unary.Data.UnaryOperator of
   TGUSLUnaryOperator.Negate:begin
    Value:=Expression(Unary.Input(0));

    if aExpression.ExpressionType.Matrix then begin
     result:=Result_(SpvOpMatrixTimesScalar,TypeID,[Value,Convert(fModule.ConstantFloat(-1.0),TGUSLType.FloatType,aExpression.ExpressionType.ScalarType)]);
    end else if aExpression.ExpressionType.Base in [TGUSLBase.Float,TGUSLBase.Half,TGUSLBase.Double_] then begin
     result:=Result_(SpvOpFNegate,TypeID,[Value]);
    end else begin
     result:=Result_(SpvOpSNegate,TypeID,[Value]);
    end;
   end;
   TGUSLUnaryOperator.Plus:begin
    result:=Expression(Unary.Input(0));
   end;
   TGUSLUnaryOperator.Invert:begin
    result:=Result_(SpvOpLogicalNot,TypeID,[Expression(Unary.Input(0))]);
   end;
   TGUSLUnaryOperator.BitNot:begin
    result:=Result_(SpvOpNot,TypeID,[Expression(Unary.Input(0))]);
   end;
   else begin
    PrepareUpdate(Unary.Input(0));
    Old:=PreviousValue(Unary.Input(0));

    case aExpression.ExpressionType.Base of
     TGUSLBase.Float,TGUSLBase.Double_:begin
      One:=Convert(fModule.ConstantFloat(1.0),TGUSLType.FloatType,aExpression.ExpressionType);
     end;
     TGUSLBase.Half:begin
      One:=Convert(HalfConstant(1.0),TGUSLType.HalfType,aExpression.ExpressionType);
     end;
     TGUSLBase.UInt:begin
      One:=Convert(fModule.ConstantUInt(1),TGUSLType.UIntType,aExpression.ExpressionType);
     end;
     else begin
      One:=Convert(fModule.ConstantInt(1),TGUSLType.IntType,aExpression.ExpressionType);
     end;
    end;

    if Unary.Data.UnaryOperator in [TGUSLUnaryOperator.PreIncrement,TGUSLUnaryOperator.PostIncrement] then begin
     New:=Arithmetic(TGUSLBinaryOperator.Add,aExpression.ExpressionType,Old,One);
    end else begin
     New:=Arithmetic(TGUSLBinaryOperator.Subtract,aExpression.ExpressionType,Old,One);
    end;

    Store(Unary.Input(0),New);
    fUpdateTarget:=Default(TGUSLOperand);

    if Unary.Data.UnaryOperator in [TGUSLUnaryOperator.PreIncrement,TGUSLUnaryOperator.PreDecrement] then begin
     result:=New;
    end else begin
     result:=Old;
    end;
   end;
  end;

 end else if aExpression.Op=TGUSLIRValueOp.Binary then begin
  result:=Binary(aExpression);
 end else if aExpression.Op in [TGUSLIRValueOp.Select,TGUSLIRValueOp.Phi] then begin
  result:=ConditionalValue(aExpression);
 end else if aExpression.Op=TGUSLIRValueOp.Store then begin

  Assignment:=aExpression;
  Value:=Expression(Assignment.Input(1));

  if Assignment.Data.StoreOperator<>TGUSLAssignmentOperator.Assign then begin

   PrepareUpdate(Assignment.Input(0));
   Old:=PreviousValue(Assignment.Input(0));

   if (aExpression.ExpressionType.Matrix and (Assignment.Data.StoreOperator=TGUSLAssignmentOperator.Multiply)) and Assignment.Input(1).ExpressionType.Matrix then begin
    Value:=Result_(SpvOpMatrixTimesMatrix,TypeID,[Old,Value]);
   end else if aExpression.ExpressionType.Matrix and (Assignment.Data.StoreOperator=TGUSLAssignmentOperator.Multiply) then begin
    Value:=Result_(SpvOpMatrixTimesScalar,TypeID,[Old,Value]);
   end else if aExpression.ExpressionType.Matrix then begin
    if Assignment.Data.StoreOperator=TGUSLAssignmentOperator.Add then begin
     Value:=Arithmetic(TGUSLBinaryOperator.Add,aExpression.ExpressionType,Old,Value);
    end else begin
     Value:=Arithmetic(TGUSLBinaryOperator.Subtract,aExpression.ExpressionType,Old,Value);
    end;
   end else begin

    case Assignment.Data.StoreOperator of
     TGUSLAssignmentOperator.Add:begin
      Binary_:=TGUSLBinaryOperator.Add;
     end;
     TGUSLAssignmentOperator.Subtract:begin
      Binary_:=TGUSLBinaryOperator.Subtract;
     end;
     TGUSLAssignmentOperator.Multiply:begin
      Binary_:=TGUSLBinaryOperator.Multiply;
     end;
     TGUSLAssignmentOperator.Divide:begin
      Binary_:=TGUSLBinaryOperator.Divide;
     end;
     TGUSLAssignmentOperator.BitAnd:begin
      Binary_:=TGUSLBinaryOperator.BitAnd;
     end;
     TGUSLAssignmentOperator.BitOr:begin
      Binary_:=TGUSLBinaryOperator.BitOr;
     end;
     TGUSLAssignmentOperator.BitXor:begin
      Binary_:=TGUSLBinaryOperator.BitXor;
     end;
     TGUSLAssignmentOperator.ShiftLeft:begin
      Binary_:=TGUSLBinaryOperator.ShiftLeft;
     end;
     TGUSLAssignmentOperator.ShiftRight:begin
      Binary_:=TGUSLBinaryOperator.ShiftRight;
     end;
     else begin
      Binary_:=TGUSLBinaryOperator.Modulo;
     end;
    end;

    if Binary_ in [TGUSLBinaryOperator.ShiftLeft,TGUSLBinaryOperator.ShiftRight] then begin
     Value:=Shift(Binary_,aExpression.ExpressionType,Assignment.Input(1).ExpressionType,Old,Value);
    end else begin
     Value:=Arithmetic(Binary_,aExpression.ExpressionType,Old,Value);
    end;

   end;

  end;

  Store(Assignment.Input(0),Value);
  fUpdateTarget:=Default(TGUSLOperand);
  result:=Value;

 end else if (aExpression.Op=TGUSLIRValueOp.Member) and HasPointer(aExpression) then begin

  // A member or a component where a pointer reaches it: only it is read
  result:=Load(PointerOf(aExpression));
 end else if aExpression.Op=TGUSLIRValueOp.Member then begin

  Member:=aExpression;
  Value:=Expression(Member.Input(0));

  if Member.Data.MemberIndex>=0 then begin
   result:=Result_(SpvOpCompositeExtract,fModule.TypeOf(aExpression.ExpressionType),[Value,TGUSLUInt32(Member.Data.MemberIndex)]);
  end else if Member.Input(0).ExpressionType.IsScalar then begin
   result:=Splat(Value,aExpression.ExpressionType);
  end else if Member.Data.ComponentCount=1 then begin
   result:=Result_(SpvOpCompositeExtract,TypeID,[Value,TGUSLUInt32(Member.Data.Swizzle[0])]);
  end else begin

   Operands:=nil;
   SetLength(Operands,2+Member.Data.ComponentCount);
   Operands[0]:=Value;
   Operands[1]:=Value;

   for Index:=0 to Member.Data.ComponentCount-1 do begin
    Operands[2+Index]:=TGUSLUInt32(Member.Data.Swizzle[Index]);
   end;

   result:=Result_(SpvOpVectorShuffle,TypeID,Operands);

  end;

 end else if aExpression.Op=TGUSLIRValueOp.Index then begin
  if HasPointer(aExpression) then begin
   result:=Load(PointerOf(aExpression));
  end else if aExpression.Input(0).ExpressionType.Matrix or (aExpression.Input(0).ExpressionType.ArrayLength>0) then begin

   // A column of a matrix that is no variable: through a variable of its own
   Old:=LocalVariable(aExpression.Input(0).ExpressionType);
   Code(SpvOpStore,[Old,Expression(aExpression.Input(0))]);
   Value:=Result_(SpvOpAccessChain,fModule.TypePointer(SpvStorageFunction,TypeID),[Old,Expression(aExpression.Input(1))]);
   result:=Result_(SpvOpLoad,TypeID,[Value]);
  end else begin
   result:=Result_(SpvOpVectorExtractDynamic,TypeID,[Expression(aExpression.Input(0)),Expression(aExpression.Input(1))]);
  end;
 end else if aExpression.Op=TGUSLIRValueOp.Call then begin
  result:=Call(aExpression);
 end else if aExpression.Op=TGUSLIRValueOp.Convert then begin
  result:=Convert(Expression(aExpression.Input(0)),aExpression.Input(0).ExpressionType,aExpression.ExpressionType);
 end;

 fNode:=SavedNode;

end;

// Emit the shader statement and its control flow.
procedure TGUSLSPIRVWriter.Statement(const aStatement:TGUSLStatement);
var Index:TGUSLInt32;
    OperandCount:TGUSLInt32;
    Selection:TGUSLSwitch;
    Labels,Operands:TGUSLSPIRVIDs;
    Declaration:TGUSLDeclaration;
    If_:TGUSLIf;
    For_:TGUSLFor;
    While_:TGUSLWhile;
    Pointer_:TGUSLSPIRVPointer;
    Loop:PGUSLSPIRVLoop;
    Condition,ThenBlock,ElseBlock,Merge,Header,ConditionBlock,Body,Continue_:TGUSLUInt32;
begin

 if (not assigned(aStatement)) or fEnded then begin
  exit;
 end;

 fNode:=aStatement;

 if aStatement is TGUSLBlock then begin
  for Index:=0 to length(TGUSLBlock(aStatement).Statements)-1 do begin
   Statement(TGUSLBlock(aStatement).Statements[Index]);
  end;
 end else if aStatement is TGUSLDeclaration then begin

  Declaration:=TGUSLDeclaration(aStatement);

  for Index:=0 to length(Declaration.Variables)-1 do begin
   Pointer_:=VariableOf(Declaration.Variables[Index]);

   if assigned(Declaration.Initializers[Index]) then begin
    Code(SpvOpStore,[Pointer_.ID,Expression(Declaration.Initializers[Index])]);
   end;
  end;

 end else if aStatement is TGUSLIf then begin

  If_:=TGUSLIf(aStatement);
  Condition:=Expression(If_.Condition);

  // A selection with its merge; without an else the condition branches to the merge itself
  ThenBlock:=fModule.NewID;
  Merge:=fModule.NewID;

  if assigned(If_.ElsePart) then begin
   ElseBlock:=fModule.NewID;
  end else begin
   ElseBlock:=Merge;
  end;

  Code(SpvOpSelectionMerge,[Merge,0]);
  Code(SpvOpBranchConditional,[Condition,ThenBlock,ElseBlock]);
  fEnded:=true;
  Label_(ThenBlock);
  Statement(If_.ThenPart);
  Branch(Merge);

  if assigned(If_.ElsePart) then begin
   Label_(ElseBlock);
   Statement(If_.ElsePart);
   Branch(Merge);
  end;

  Label_(Merge);

 end else if (aStatement is TGUSLFor) or (aStatement is TGUSLWhile) then begin

  For_:=nil;
  While_:=nil;

  if aStatement is TGUSLFor then begin
   For_:=TGUSLFor(aStatement);
   Statement(For_.Init);
  end else begin
   While_:=TGUSLWhile(aStatement);
  end;

  // The header with the merge, the condition, the body, the step in the continue block, back to the header
  Header:=fModule.NewID;
  ConditionBlock:=fModule.NewID;
  Body:=fModule.NewID;
  Continue_:=fModule.NewID;
  Merge:=fModule.NewID;
  Branch(Header);
  Label_(Header);
  Code(SpvOpLoopMerge,[Merge,Continue_,0]);
  Branch(ConditionBlock);
  Label_(ConditionBlock);

  if (assigned(While_) and While_.TestAfterBody) or (assigned(For_) and not assigned(For_.Condition)) then begin
   Branch(Body);
  end else begin

   if assigned(For_) then begin
    Statement(For_.ConditionDeclaration);
    Condition:=Expression(For_.Condition);
   end else begin
    Condition:=Expression(While_.Condition);
   end;

   Code(SpvOpBranchConditional,[Condition,Body,Merge]);
   fEnded:=true;

  end;

  Label_(Body);

  if length(fLoops)<=fLoopCount then begin
   SetLength(fLoops,(fLoopCount*2)+16);
  end;

  Loop:=@fLoops[fLoopCount];
  Loop^.Merge:=Merge;
  Loop^.Continue_:=Continue_;
  inc(fLoopCount);

  try
   if assigned(For_) then begin
    Statement(For_.Body);
   end else begin
    Statement(While_.Body);
   end;
  finally
   dec(fLoopCount);
  end;

  Branch(Continue_);
  Label_(Continue_);

  if assigned(For_) and assigned(For_.Step) then begin
   Expression(For_.Step);
  end;

  if assigned(While_) and While_.TestAfterBody then begin
   Condition:=Expression(While_.Condition);
   Code(SpvOpBranchConditional,[Condition,Header,Merge]);
   fEnded:=true;
  end else begin
   Branch(Header);
  end;
  Label_(Merge);

 end else if aStatement is TGUSLSwitch then begin

  Selection:=TGUSLSwitch(aStatement);
  Merge:=fModule.NewID;
  SetLength(Labels,length(Selection.Arms));
  SetLength(Operands,2+(length(Labels)*2));
  Operands[0]:=Expression(Selection.Selector);
  Operands[1]:=Merge;
  OperandCount:=2;
  for Index:=0 to length(Labels)-1 do begin
   Labels[Index]:=fModule.NewID;
   if Selection.Arms[Index].IsDefault then begin
    Operands[1]:=Labels[Index];
   end else begin
    Operands[OperandCount]:=TGUSLUInt32(Selection.Arms[Index].Value);
    Operands[OperandCount+1]:=Labels[Index];
    inc(OperandCount,2);
   end;
  end;
  SetLength(Operands,OperandCount);
  Code(SpvOpSelectionMerge,[Merge,0]);
  Code(SpvOpSwitch,Operands);
  fEnded:=true;

  // A break exits this selection. A continue still targets the enclosing loop.
  if length(fLoops)<=fLoopCount then begin
   SetLength(fLoops,(fLoopCount*2)+16);
  end;
  fLoops[fLoopCount].Merge:=Merge;
  if fLoopCount>0 then begin
   fLoops[fLoopCount].Continue_:=fLoops[fLoopCount-1].Continue_;
  end else begin
   fLoops[fLoopCount].Continue_:=0;
  end;
  inc(fLoopCount);
  for Index:=0 to length(Labels)-1 do begin
   Label_(Labels[Index]);
   Statement(Selection.Arms[Index].Body);
   if Index+1<length(Labels) then begin
    Branch(Labels[Index+1]);
   end else begin
    Branch(Merge);
   end;
  end;
  dec(fLoopCount);
  Label_(Merge);

 end else if aStatement is TGUSLDiscard then begin
  Code(SpvOpKill,[]);
  fEnded:=true;
 end else if aStatement is TGUSLReturn then begin
  if assigned(TGUSLReturn(aStatement).Value) then begin
   Code(SpvOpReturnValue,[Expression(TGUSLReturn(aStatement).Value)]);
  end else begin
   Code(SpvOpReturn,[]);
  end;

  fEnded:=true;
 end else if aStatement is TGUSLBreak then begin
  Branch(fLoops[fLoopCount-1].Merge);
 end else if aStatement is TGUSLContinue then begin
  Branch(fLoops[fLoopCount-1].Continue_);
 end else if aStatement is TGUSLExpressionStatement then begin
  Expression(TGUSLExpressionStatement(aStatement).Expression);
 end;

end;

// Each SSA definition maps to a SPIR-V result ID; only resource operations access storage.
procedure TGUSLSPIRVWriter.WriteIRBody(const aFirst:TGUSLUInt32);
var Labels,Values,Operands:TGUSLWords;
    PhiPositions:TGUSLInt32DynamicArray;
    BlockID,Index,Position,ID,Parent:TGUSLInt32;
    Block:PGUSLIRBlock;
    Instruction:PGUSLIRInstruction;

 function ValueID(const aID:TGUSLInt32):TGUSLUInt32;
 begin
  result:=Values[fIR.Resolve(aID)];
 end;

 procedure Emit(const aID:TGUSLInt32);
 var Item:PGUSLIRInstruction;
     Left,Right,TypeID:TGUSLUInt32;
     Variable:TGUSLVariable;
     Pointer_:TGUSLSPIRVPointer;
     FloatValue:TGUSLFloat;
 begin
  Item:=fIR.Value(aID);
  TypeID:=fModule.TypeOf(Item^.ValueType);
  case Item^.Opcode of
   TGUSLIROp.Literal:begin
    case Item^.ValueType.Base of
     TGUSLBase.Float:begin
      Move(Item^.Immediate,FloatValue,SizeOf(FloatValue));
      Values[aID]:=fModule.ConstantFloat(FloatValue);
     end;
     TGUSLBase.Bool:begin
      Values[aID]:=fModule.ConstantBool(Item^.Immediate<>0);
     end;
     TGUSLBase.Int:begin
      Values[aID]:=fModule.ConstantInt(TGUSLInt32(Item^.Immediate));
     end;
     else begin
      Values[aID]:=fModule.ConstantUInt(Item^.Immediate);
     end;
    end;
   end;
   TGUSLIROp.Binary:begin
    Left:=ValueID(Item^.Arguments[0]);
    Right:=ValueID(Item^.Arguments[1]);
    if Item^.Operator_ in [TGUSLBinaryOperator.Equal..TGUSLBinaryOperator.GreaterEqual] then begin
     Values[aID]:=Compare(Item^.Operator_,fIR.Value(Item^.Arguments[0])^.ValueType,Item^.ValueType,Left,Right);
    end else begin
     Values[aID]:=Arithmetic(Item^.Operator_,Item^.ValueType,Left,Right);
    end;
   end;
   TGUSLIROp.BufferLoad,TGUSLIROp.BufferStore:begin
    Variable:=fProgram.Buffers[Item^.Slot];
    Pointer_:=Default(TGUSLSPIRVPointer);
    Pointer_.PointerType:=Variable.VariableType;
    Pointer_.Storage:=fBufferStorage;
    Pointer_.Layout:=Variable.BlockLayout;
    Pointer_.LaidOut:=true;
    Pointer_.MemoryQualifiers:=Variable.MemoryQualifiers;
    TypeID:=fModule.TypePointer(Pointer_.Storage,fModule.TypeOf(Pointer_.PointerType,true,Pointer_.Layout));
    Pointer_.ID:=Result_(SpvOpAccessChain,TypeID,[fBufferIDs[Variable.Slot],fModule.ConstantInt(0),ValueID(Item^.Arguments[0])]);
    if Item^.Opcode=TGUSLIROp.BufferLoad then begin
     Values[aID]:=Load(Pointer_);
    end else begin
     StoreTo(Pointer_,ValueID(Item^.Arguments[1]));
    end;
   end;
   TGUSLIROp.GlobalID:begin
    Values[aID]:=Result_(SpvOpLoad,TypeID,[BuiltinOf(TGUSLBuiltinVariable.GlobalID)]);
   end;
   TGUSLIROp.DispatchInput:begin
    Values[aID]:=Result_(SpvOpLoad,TypeID,[BuiltinOf(TGUSLBuiltinVariable(Item^.Slot))]);
   end;
   TGUSLIROp.PushLoad:begin
    Pointer_:=Default(TGUSLSPIRVPointer);
    Pointer_.PointerType:=Item^.ValueType;
    Pointer_.LaidOut:=true;
    Pointer_.Storage:=SpvStoragePushConstant;
    Pointer_.ID:=Result_(SpvOpAccessChain,fModule.TypePointer(Pointer_.Storage,fModule.TypeOf(Item^.ValueType,true)),
                         [fPushID,fModule.ConstantInt(Item^.Slot)]);
    Values[aID]:=Load(Pointer_);
   end;
   TGUSLIROp.Extract:begin
    Values[aID]:=Result_(SpvOpCompositeExtract,TypeID,[ValueID(Item^.Arguments[0]),Item^.Immediate]);
   end;
   TGUSLIROp.Splat:begin
    Values[aID]:=Splat(ValueID(Item^.Arguments[0]),Item^.ValueType);
   end;
   TGUSLIROp.Negate:begin
    if Item^.ValueType.Base=TGUSLBase.Float then begin
     Values[aID]:=Result_(SpvOpFNegate,TypeID,[ValueID(Item^.Arguments[0])]);
    end else begin
     Values[aID]:=Result_(SpvOpSNegate,TypeID,[ValueID(Item^.Arguments[0])]);
    end;
   end;
   else begin
    raise EGUSLError.Create('Invalid SSA instruction in SPIR-V function body');
   end;
  end;
 end;

begin

 SetLength(Values,fIR.ValueCount);
 SetLength(PhiPositions,fIR.ValueCount);
 SetLength(Labels,fIR.BlockCount);
 Labels[0]:=aFirst;
 for Index:=1 to fIR.BlockCount-1 do begin
  Labels[Index]:=fModule.NewID;
 end;

 for Index:=0 to fIR.Order.Count-1 do begin
  BlockID:=fIR.Order.Items[Index];
  Block:=fIR.Block(BlockID);
  if BlockID<>0 then begin
   Label_(Labels[BlockID]);
  end;

  // Backedge definitions can appear later in the binary. Record the operand locations.
  for Position:=0 to Block^.Phis.Count-1 do begin
   ID:=Block^.Phis.Items[Position];
   Instruction:=fIR.Value(ID);
   if Instruction^.Alias<0 then begin
    Values[ID]:=fModule.NewID;
    SetLength(Operands,2+(2*Block^.Parents.Count));
    Operands[0]:=fModule.TypeOf(Instruction^.ValueType);
    Operands[1]:=Values[ID];
    for Parent:=0 to Block^.Parents.Count-1 do begin
     Operands[3+(2*Parent)]:=Labels[Block^.Parents.Items[Parent]];
    end;
    PhiPositions[ID]:=fBody.Count+3;
    Code(SpvOpPhi,Operands);
   end;
  end;
  for Position:=0 to Block^.Instructions.Count-1 do begin
   Emit(Block^.Instructions.Items[Position]);
  end;

  case Block^.Terminator of
   TGUSLIRTerminator.Jump:begin
    Branch(Labels[Block^.Target]);
   end;
   TGUSLIRTerminator.Branch:begin
    if Block^.ContinueTarget>=0 then begin
     Code(SpvOpLoopMerge,[Labels[Block^.Merge],Labels[Block^.ContinueTarget],0]);
    end else begin
     Code(SpvOpSelectionMerge,[Labels[Block^.Merge],0]);
    end;
    Code(SpvOpBranchConditional,[ValueID(Block^.Condition),Labels[Block^.Target],Labels[Block^.ElseTarget]]);
    fEnded:=true;
   end;
   else begin
    Code(SpvOpReturn,[]);
    fEnded:=true;
   end;
  end;
 end;

 for ID:=0 to fIR.ValueCount-1 do begin
  Instruction:=fIR.Value(ID);
  if (Instruction^.Opcode=TGUSLIROp.Phi) and (Instruction^.Alias<0) then begin
   for Parent:=0 to length(Instruction^.Arguments)-1 do begin
    fBody.Words[PhiPositions[ID]+(2*Parent)]:=ValueID(Instruction^.Arguments[Parent]);
   end;
  end;
 end;

end;

// Structured branches and loop backedges come from the same graph as local SSA.
procedure TGUSLSPIRVWriter.WriteIRGraph(const aFunction:TGUSLFunction;const aFirst:TGUSLUInt32);
var Graph:TGUSLIRFlowGraph;
    Block:TGUSLIRFlowBlock;
    Selection:TGUSLIRRegion;
    Labels,ExitLabels,Operands:TGUSLSPIRVIDs;
    PhiPositions:TGUSLInt32DynamicArray;
    Position,BlockID,Index,Count,Version,Edge:TGUSLInt32;
    Condition:TGUSLUInt32;

 function Undefined(const aType:TGUSLType):TGUSLUInt32;
 var TypeID:TGUSLUInt32;
     Key:TGUSLUTF8String;
 begin
  TypeID:=fModule.TypeOf(aType);
  Key:='undef '+UIntToStr(TypeID);
  if not fModule.Known(Key,result) then begin
   result:=fModule.NewID;
   fModule.Append(fModule.fGlobals,SpvOpUndef,[TypeID,result]);
   fModule.Remember(Key,result);
  end;
 end;

 procedure WriteLeaf(const aRegion:TGUSLIRRegion);
 var Slot,Definition:TGUSLInt32;
     Value:TGUSLOperand;
     Pointer_:TGUSLSPIRVPointer;
 begin
  case aRegion.Op of
   TGUSLIRRegionOp.Declare:begin
    for Slot:=0 to length(aRegion.Definitions)-1 do begin
     Value:=fIRModule.ValueRef(aRegion.Inputs[Slot]);
     Definition:=aRegion.Definitions[Slot];
     if Definition>0 then begin
      if Value.Valid then begin
       fIRValues[Definition]:=Expression(Value);
      end else begin
       fIRValues[Definition]:=Undefined(aRegion.Variables[Slot].VariableType);
      end;
     end else begin
      Pointer_:=VariableOf(aRegion.Variables[Slot]);
      if Value.Valid then begin
       Code(SpvOpStore,[Pointer_.ID,Expression(Value)]);
      end;
     end;
    end;
   end;
   TGUSLIRRegionOp.Evaluate:begin
    Value:=fIRModule.ValueRef(aRegion.Inputs[0]);
    if Value.Valid then begin
     Expression(Value);
    end;
   end;
   TGUSLIRRegionOp.Return_:begin
    Value:=fIRModule.ValueRef(aRegion.Inputs[0]);
    if Value.Valid then begin
     Code(SpvOpReturnValue,[Expression(Value)]);
    end else begin
     Code(SpvOpReturn,[]);
    end;
    fEnded:=true;
   end;
   TGUSLIRRegionOp.Discard:begin
    Code(SpvOpKill,[]);
    fEnded:=true;
   end;
   else begin
   end;
  end;
 end;

begin

 Graph:=fIRModule.Graph(aFunction.Number);
 fIRVersions:=Graph.Versions;
 fIRValues:=nil;
 SetLength(fIRValues,length(Graph.Versions));
 SetLength(PhiPositions,length(Graph.Versions));
 SetLength(ExitLabels,length(Graph.Blocks));
 SetLength(Labels,length(Graph.Blocks));
 Labels[0]:=aFirst;
 for Index:=1 to length(Labels)-1 do begin
  Labels[Index]:=fModule.NewID;
 end;

 for Position:=0 to Graph.Order.Count-1 do begin
  BlockID:=Graph.Order.Items[Position];
  Block:=Graph.Blocks[BlockID];
  if BlockID<>0 then begin
   Label_(Labels[BlockID]);
  end;
  // The actual predecessor label can follow a lazy expression inside the source block.
  for Index:=0 to Block.Phis.Count-1 do begin
   Version:=Block.Phis.Items[Index];
   if Graph.Versions[Version].Representative<>Version then begin
    continue;
   end;
   if Block.Parents.Count=0 then begin
    fIRValues[Version]:=Undefined(Graph.Versions[Version].Variable.VariableType);
   end else begin
    SetLength(Operands,2+(2*Block.Parents.Count));
    Operands[0]:=fModule.TypeOf(Graph.Versions[Version].Variable.VariableType);
    fIRValues[Version]:=fModule.NewID;
    Operands[1]:=fIRValues[Version];
    PhiPositions[Version]:=fBody.Count+3;
    Code(SpvOpPhi,Operands);
   end;
  end;
  for Index:=0 to Block.Statements.Count-1 do begin
   WriteLeaf(fIRModule.RegionAt(Block.Statements.Items[Index]));
  end;
  if fEnded then begin
   ExitLabels[BlockID]:=fCurrentLabel;
   continue;
  end;
  if Block.Step>=0 then begin
   Expression(fIRModule.ValueRef(Block.Step));
  end;

  if Block.SwitchRegion>=0 then begin
   Selection:=fIRModule.RegionAt(Block.SwitchRegion);
   SetLength(Operands,2+(2*length(Selection.Cases)));
   Operands[0]:=Expression(fIRModule.ValueRef(Selection.Inputs[0]));
   Operands[1]:=Labels[Block.Target];
   Count:=2;
   for Index:=0 to length(Selection.Cases)-1 do begin
    if not Selection.Cases[Index].IsDefault then begin
     Operands[Count]:=TGUSLUInt32(Selection.Cases[Index].Value);
     Operands[Count+1]:=Labels[Block.Cases.Items[Index]];
     inc(Count,2);
    end;
   end;
   SetLength(Operands,Count);
   Code(SpvOpSelectionMerge,[Labels[Block.Merge],0]);
   Code(SpvOpSwitch,Operands);
   fEnded:=true;
  end else if Block.Condition>=0 then begin
   Condition:=Expression(fIRModule.ValueRef(Block.Condition));
   if Block.Merge>=0 then begin
    Code(SpvOpSelectionMerge,[Labels[Block.Merge],0]);
   end;
   Code(SpvOpBranchConditional,[Condition,Labels[Block.Target],Labels[Block.FalseTarget]]);
   fEnded:=true;
  end else if Block.Target>=0 then begin
   if Block.ContinueTarget>=0 then begin
    Code(SpvOpLoopMerge,[Labels[Block.Merge],Labels[Block.ContinueTarget],0]);
   end;
   Branch(Labels[Block.Target]);
  end else begin
   if aFunction.ReturnType.IsVoid then begin
    Code(SpvOpReturn,[]);
   end else begin
    Code(SpvOpUnreachable,[]);
   end;
   fEnded:=true;
  end;
  ExitLabels[BlockID]:=fCurrentLabel;
 end;

 // Resolve forward definitions and loop backedges after all instructions have IDs.
 for Version:=1 to length(Graph.Versions)-1 do begin
  if PhiPositions[Version]>0 then begin
   Block:=Graph.Blocks[Graph.Versions[Version].Block];
   for Edge:=0 to Block.Parents.Count-1 do begin
    Index:=PhiPositions[Version]+(2*Edge);
    fBody.Words[Index]:=fIRValues[Graph.Versions[Graph.Versions[Version].Incoming[Edge]].Representative];
    fBody.Words[Index+1]:=ExitLabels[Block.Parents.Items[Edge]];
   end;
  end;
 end;

end;

// The function header, parameters, entry label and body in module order.
procedure TGUSLSPIRVWriter.WriteFunction(const aFunction:TGUSLFunction);
var Index:TGUSLInt32;
    Parameters:TGUSLSPIRVIDs;
    ParameterValues:TGUSLSPIRVIDs;
    Head:TGUSLSPIRVSection;
    First:TGUSLUInt32;
    Pointer_:TGUSLSPIRVPointer;
begin

 fNode:=aFunction;
 Parameters:=nil;
 SetLength(Parameters,length(aFunction.Parameters));

 for Index:=0 to length(aFunction.Parameters)-1 do begin
  if aFunction.Parameters[Index].ParameterType.ContainsHalf then begin
   RequireFloat16;
  end;

  Parameters[Index]:=fModule.TypeOf(aFunction.Parameters[Index].ParameterType);
  if (aFunction.Parameters[Index].ParameterType.Base=TGUSLBase.RayQuery) or (aFunction.Parameters[Index].Mode<>TGUSLParameterMode.Input) then begin
   Parameters[Index]:=fModule.TypePointer(SpvStorageFunction,Parameters[Index]);
  end;
 end;

 if aFunction.ReturnType.ContainsHalf then begin
  RequireFloat16;
 end;

 Head.Clear;
 fModule.Append(Head,SpvOpFunction,[fModule.TypeOf(aFunction.ReturnType),fFunctionIDs[aFunction.Number],0,
                                    fModule.TypeFunction(fModule.TypeOf(aFunction.ReturnType),Parameters)]);
 ParameterValues:=nil;
 SetLength(ParameterValues,length(aFunction.Parameters));

 for Index:=0 to length(aFunction.Parameters)-1 do begin
  ParameterValues[Index]:=fModule.NewID;
  fModule.Append(Head,SpvOpFunctionParameter,[Parameters[Index],ParameterValues[Index]]);
 end;

 // Allocate the entry label for this function.
 First:=fModule.NewID;
 fModule.Append(Head,SpvOpLabel,[First]);
 fCurrentLabel:=First;
 fModule.Name(fFunctionIDs[aFunction.Number],aFunction.EmitName);

 // The body, the variables gathered meanwhile
 fVariables.Clear;
 fBody.Clear;
 fEnded:=false;

 for Index:=0 to length(aFunction.Parameters)-1 do begin
  if (aFunction.Parameters[Index].ParameterType.Base=TGUSLBase.RayQuery) or (aFunction.Parameters[Index].Mode<>TGUSLParameterMode.Input) then begin
   aFunction.Parameters[Index].Variable.Slot:=Index;
   continue;
  end;
  Pointer_:=VariableOf(aFunction.Parameters[Index].Variable);
  Code(SpvOpStore,[Pointer_.ID,ParameterValues[Index]]);
 end;

 fParameterIDs:=ParameterValues;
 if assigned(fIR) then begin
  WriteIRBody(First);
 end else if assigned(fIRModule) then begin
  WriteIRGraph(aFunction,First);
 end else begin
  Statement(aFunction.Body);
 end;

 // A block left open ends: a void function returns, any other cannot get there
 if not fEnded then begin
  if aFunction.ReturnType.IsVoid then begin
   Code(SpvOpReturn,[]);
  end else begin
   Code(SpvOpUnreachable,[]);
  end;

  fEnded:=true;
 end;

 // Into the functions: the head, the variables at the start of the first block, the body, the end
 fModule.AddFunction(Head,fVariables,fBody);

end;

// The global variables of the buffers, each a block of a runtime array at its descriptor binding, readonly or
// writeonly as declared; the block of the push constants; the spec constants with their IDs; the shared arrays
procedure TGUSLSPIRVWriter.WriteResources;
var Index,MemberIndex,MemberCount:TGUSLInt32;
    Qualifier:TGUSLMemoryQualifier;
    Variable:TGUSLVariable;
    Block,Length_,Value:TGUSLUInt32;
    Members:TGUSLSPIRVIDs;

 // A shorthand buffer declaration puts its matrix data in the first block member.
 procedure DecorateMatrix(const aBlock:TGUSLUInt32;const aVariable:TGUSLVariable);
 var MatrixType:TGUSLType;
 begin
  MatrixType:=aVariable.VariableType;
  if MatrixType.Matrix then begin
   if MatrixType.RowMajorStorage then begin
    fModule.MemberDecorate(aBlock,0,SpvDecorationRowMajor,[]);
   end else begin
    fModule.MemberDecorate(aBlock,0,SpvDecorationColMajor,[]);
   end;
   fModule.MemberDecorate(aBlock,0,SpvDecorationMatrixStride,[TGUSLUInt32(GUSLBlockStride(MatrixType.StorageVector,aVariable.BlockLayout))]);
  end;
 end;

begin

 // The buffers, and the storage of 8- and 16-bit types they need
 fBufferIDs:=nil;
 SetLength(fBufferIDs,length(fProgram.Buffers));

 for Index:=0 to length(fProgram.Buffers)-1 do begin

  Variable:=fProgram.Buffers[Index];
  fNode:=Variable;

  if Variable.VariableType.ContainsInt8 then begin
   fModule.Capability(SpvCapabilityStorageBuffer8BitAccess);

   if fOptions.Version<TGUSLSPIRVVersion.SPIRV15 then begin
    fModule.Extension('SPV_KHR_8bit_storage');
   end;
  end;

  if Variable.VariableType.ContainsInt16 or Variable.VariableType.ContainsHalf then begin
   fModule.Capability(SpvCapabilityStorageBuffer16BitAccess);
  end;

  if Variable.DirectBlock then begin
   Block:=fModule.TypeOf(Variable.VariableType,true,Variable.BlockLayout);
   MemberCount:=Variable.VariableType.Struct.Count;
  end else begin
   Block:=fModule.NewID;
   fModule.Append(fModule.fGlobals,SpvOpTypeStruct,[Block,fModule.TypeRuntimeArray(Variable.VariableType,Variable.BlockLayout)]);
   fModule.MemberDecorate(Block,0,SpvDecorationOffset,[0]);
   MemberCount:=1;
  end;
  if fBufferStorage=SpvStorageUniform then begin
   fModule.Decorate(Block,SpvDecorationBufferBlock,[]);
  end else begin
   fModule.Decorate(Block,SpvDecorationBlock,[]);
  end;
  DecorateMatrix(Block,Variable);

  // Access and memory qualifiers cover every field in a directly declared storage block.
  for MemberIndex:=0 to MemberCount-1 do begin
   for Qualifier:=low(Qualifier) to high(Qualifier) do begin
    if (Qualifier in Variable.MemoryQualifiers) and ((not fModule.fVulkanMemoryModel) or (Qualifier=TGUSLMemoryQualifier.Restrict_)) then begin
     fModule.MemberDecorate(Block,MemberIndex,SpvMemoryDecorations[Qualifier],[]);
    end;
   end;
   if Variable.ReadOnly then begin
    fModule.MemberDecorate(Block,MemberIndex,SpvDecorationNonWritable,[]);
   end;
   if Variable.WriteOnly then begin
    fModule.MemberDecorate(Block,MemberIndex,SpvDecorationNonReadable,[]);
   end;
  end;

  fModule.Name(Block,'Buffer_'+Variable.Name);
  if (Variable.DescriptorLength<0) and (fOptions.Version<TGUSLSPIRVVersion.SPIRV15) then begin
   fModule.Extension('SPV_EXT_descriptor_indexing');
  end;
  fBufferIDs[Index]:=fModule.GlobalVariable(fModule.DescriptorType(Block,Variable.DescriptorLength),fBufferStorage);
  fModule.Decorate(fBufferIDs[Index],SpvDecorationDescriptorSet,[TGUSLUInt32(Variable.DescriptorSet)]);
  fModule.Decorate(fBufferIDs[Index],SpvDecorationBinding,[TGUSLUInt32(Variable.DescriptorBinding)]);
  fModule.Name(fBufferIDs[Index],Variable.Name);
  AddInterface(fBufferIDs[Index]);

 end;

 // Sampled resources use UniformConstant storage and the source descriptor coordinates.
 SetLength(fDescriptorIDs,fProgram.BindingCount);
 for Variable in fProgram.Descriptors do begin
  if Variable.Kind=TGUSLVariableKind.SPIRVGlobal then begin
   continue;
  end;
  if Variable.Kind in [TGUSLVariableKind.Texture,TGUSLVariableKind.Sampler,TGUSLVariableKind.SampledImage,
                       TGUSLVariableKind.UniformBuffer,TGUSLVariableKind.StorageImage] then begin
   if (Variable.DescriptorLength<>0) and (fOptions.Version<TGUSLSPIRVVersion.SPIRV15) then begin
    fModule.Extension('SPV_EXT_descriptor_indexing');
   end;
   if Variable.Kind=TGUSLVariableKind.UniformBuffer then begin
    Block:=fModule.NewID;
    fModule.Append(fModule.fGlobals,SpvOpTypeStruct,[Block,fModule.TypeOf(Variable.VariableType,true,Variable.BlockLayout)]);
    fModule.Decorate(Block,SpvDecorationBlock,[]);
    fModule.MemberDecorate(Block,0,SpvDecorationOffset,[0]);
    DecorateMatrix(Block,Variable);
    Value:=fModule.GlobalVariable(fModule.DescriptorType(Block,Variable.DescriptorLength),SpvStorageUniform);
   end else begin
    Block:=fModule.TextureType(Variable.Kind,Variable.TextureType,Variable.ImageFormat);
    Value:=fModule.GlobalVariable(fModule.DescriptorType(Block,Variable.DescriptorLength),SpvStorageUniformConstant);
    if Variable.Kind=TGUSLVariableKind.StorageImage then begin
     for Qualifier:=low(Qualifier) to high(Qualifier) do begin
      if (Qualifier in Variable.MemoryQualifiers) and ((not fModule.fVulkanMemoryModel) or (Qualifier=TGUSLMemoryQualifier.Restrict_)) then begin
       fModule.Decorate(Value,SpvMemoryDecorations[Qualifier],[]);
      end;
     end;
     if Variable.ReadOnly then begin
      fModule.Decorate(Value,SpvDecorationNonWritable,[]);
     end else if Variable.WriteOnly then begin
      fModule.Decorate(Value,SpvDecorationNonReadable,[]);
     end;
    end;
   end;
   fDescriptorIDs[Variable.Binding]:=Value;
   fModule.Name(Value,Variable.Name);
   fModule.Decorate(Value,SpvDecorationDescriptorSet,[TGUSLUInt32(Variable.DescriptorSet)]);
   if Variable.TextureType.IsAttachment then begin
    fModule.Decorate(Value,43,[TGUSLUInt32(Variable.InputAttachmentIndex)]); // InputAttachmentIndex
   end;
   fModule.Decorate(Value,SpvDecorationBinding,[TGUSLUInt32(Variable.DescriptorBinding)]);
   AddInterface(Value);
  end;
 end;

 // The push constants, the members of one block at their offsets
 fPushID:=0;

 if length(fProgram.PushConstants)>0 then begin

  Members:=nil;
  SetLength(Members,length(fProgram.PushConstants)+1);

  for Index:=0 to length(fProgram.PushConstants)-1 do begin
   Members[Index+1]:=fModule.TypeOf(fProgram.PushConstants[Index].VariableType,true);
  end;

  Block:=fModule.NewID;
  Members[0]:=Block;
  fModule.Append(fModule.fGlobals,SpvOpTypeStruct,Members);
  fModule.Decorate(Block,SpvDecorationBlock,[]);
  fModule.Name(Block,'PushConstants');

  for Index:=0 to length(fProgram.PushConstants)-1 do begin

   Variable:=fProgram.PushConstants[Index];
   fModule.MemberName(Block,TGUSLUInt32(Index),Variable.Name);
   fModule.MemberDecorate(Block,TGUSLUInt32(Index),SpvDecorationOffset,[TGUSLUInt32(fProgram.PushOffsets[Index])]);

   if Variable.VariableType.Matrix then begin
    fModule.MemberDecorate(Block,TGUSLUInt32(Index),SpvDecorationColMajor,[]);
    fModule.MemberDecorate(Block,TGUSLUInt32(Index),SpvDecorationMatrixStride,[TGUSLUInt32(GUSLMatrixStride(Variable.VariableType))]);
   end;

  end;

  fPushID:=fModule.GlobalVariable(Block,SpvStoragePushConstant);
  fModule.Name(fPushID,'pushConstants');
  AddInterface(fPushID);

 end;

 // The spec constants, each its value by default as a word
 fSpecIDs:=nil;
 SetLength(fSpecIDs,length(fProgram.Specs));

 for Index:=0 to length(fProgram.Specs)-1 do begin

  Variable:=fProgram.Specs[Index];

  fSpecIDs[Index]:=fModule.SpecConstant(Variable.VariableType,Variable.SpecializationBits);
  fModule.Decorate(fSpecIDs[Index],SpvDecorationSpecID,[TGUSLUInt32(Variable.Slot)]);
  fModule.Name(fSpecIDs[Index],Variable.Name);

 end;

 // The shared arrays, plain, their lengths numbers or spec constants; 8- and 16-bit types and halves need their
 // arithmetic there
 fSharedIDs:=nil;
 SetLength(fSharedIDs,length(fProgram.Shareds));

 for Index:=0 to length(fProgram.Shareds)-1 do begin

  Variable:=fProgram.Shareds[Index];

  if Variable.VariableType.ContainsInt8 then begin
   fModule.Capability(SpvCapabilityInt8);
  end;

  if Variable.VariableType.ContainsInt16 then begin
   fModule.Capability(SpvCapabilityInt16);
  end;

  if Variable.VariableType.ContainsHalf then begin
   fModule.Capability(SpvCapabilityFloat16);
  end;

  if assigned(Variable.ArraySpec) then begin
   Length_:=fSpecIDs[Variable.ArraySpec.Slot];
  end else begin
   Length_:=fModule.ConstantUInt(TGUSLUInt32(Variable.ArrayLength));
  end;

  Value:=fModule.TypeOf(Variable.VariableType);
  if Variable.IsArray then begin
   Value:=fModule.TypeArray(Value,Length_);
  end;
  fSharedIDs[Index]:=fModule.GlobalVariable(Value,SpvStorageWorkgroup);
  fModule.Name(fSharedIDs[Index],Variable.Name);
  AddInterface(fSharedIDs[Index]);

 end;

end;

// Shader records have a block wrapper and ray built-ins carry a BuiltIn decoration.
procedure TGUSLSPIRVWriter.WriteRayResources;
var Variable:TGUSLVariable;
    Storage,TypeID,Block,ID:TGUSLUInt32;
begin
 SetLength(fRayIDs,length(fProgram.RayGlobals));
 for Variable in fProgram.RayGlobals do begin
  Storage:=RayStorage(Variable.Kind);
  TypeID:=fModule.TypeOf(Variable.VariableType,Variable.Kind=TGUSLVariableKind.ShaderRecord);
  if Variable.Kind=TGUSLVariableKind.ShaderRecord then begin
   Block:=fModule.NewID;
   fModule.Append(fModule.fGlobals,SpvOpTypeStruct,[Block,TypeID]);
   fModule.Decorate(Block,SpvDecorationBlock,[]);
   fModule.MemberDecorate(Block,0,SpvDecorationOffset,[0]);
   TypeID:=Block;
  end;
  if (Variable.Kind=TGUSLVariableKind.RayBuiltin) and Variable.VariableType.Matrix then begin
   TypeID:=RayTransformType;
  end;
  ID:=fModule.GlobalVariable(TypeID,Storage);
  fModule.Name(ID,Variable.Name);
  fRayIDs[Variable.Slot]:=ID;
  if Variable.Kind=TGUSLVariableKind.AccelerationStructure then begin
   fModule.Decorate(ID,SpvDecorationDescriptorSet,[TGUSLUInt32(Variable.DescriptorSet)]);
   fModule.Decorate(ID,SpvDecorationBinding,[TGUSLUInt32(Variable.DescriptorBinding)]);
  end else if Variable.Kind=TGUSLVariableKind.RayBuiltin then begin
   fModule.Decorate(ID,SpvDecorationBuiltIn,[TGUSLUInt32(Variable.Location)]);
  end;
  AddInterface(ID);
 end;
end;

procedure TGUSLSPIRVWriter.WriteStageInterface;
var Index:TGUSLInt32;
    Variable:TGUSLVariable;
    Storage,ID,TypeID,Count:TGUSLUInt32;
begin
 if assigned(fProgram.Payload) then begin
  if fProgram.Payload.VariableType.ContainsHalf then begin
   fModule.Capability(SpvCapabilityFloat16);
  end;
  fPayloadID:=fModule.GlobalVariable(fModule.TypeOf(fProgram.Payload.VariableType),SpvStorageTaskPayloadWorkgroupEXT);
  fModule.Name(fPayloadID,fProgram.Payload.Name);
  AddInterface(fPayloadID);
 end;
 SetLength(fStageIDs,length(fProgram.StageVariables));
 for Index:=0 to length(fStageIDs)-1 do begin
  Variable:=fProgram.StageVariables[Index];
  if (Variable.MeshBuiltin and not Variable.Referenced) and
     ((Variable.MeshBuiltinID<>0) and not ((Variable.MeshBuiltinID>=5294) and (Variable.MeshBuiltinID<=5296))) then begin
   continue;
  end;
  if Variable.Kind=TGUSLVariableKind.Input then begin
   Storage:=SpvStorageInput;
  end else begin
   Storage:=SpvStorageOutput;
  end;
  TypeID:=fModule.TypeOf(Variable.VariableType);
  if Variable.IsArray then begin
   if Variable.PerPrimitive then begin
    Count:=fProgram.EntryPoint.MaxPrimitives;
   end else begin
    Count:=fProgram.EntryPoint.MaxVertices;
   end;
   TypeID:=fModule.TypeArray(TypeID,fModule.ConstantUInt(Count));
  end;
  ID:=fModule.GlobalVariable(TypeID,Storage);
  if Variable.MeshBuiltin then begin
   if Variable.MeshBuiltinID=3 then begin
    fModule.Capability(32); // ClipDistance
   end else if Variable.MeshBuiltinID=4 then begin
    fModule.Capability(33); // CullDistance
   end;
   fModule.Decorate(ID,SpvDecorationBuiltIn,[Variable.MeshBuiltinID]);
  end else begin
   fModule.Decorate(ID,SpvDecorationLocation,[TGUSLUInt32(Variable.Location)]);
   if Variable.LocationComponent>=0 then begin
    fModule.Decorate(ID,31,[TGUSLUInt32(Variable.LocationComponent)]); // Component
   end;
   if Variable.ColorIndex>=0 then begin
    fModule.Decorate(ID,32,[TGUSLUInt32(Variable.ColorIndex)]); // Index
   end;
   if Variable.InvariantOutput then begin
    fModule.Decorate(ID,SpvDecorationInvariant,[]);
   end;
   if Variable.FeedbackOffset>=0 then begin
    fModule.Decorate(ID,SpvDecorationXfbBuffer,[TGUSLUInt32(Variable.FeedbackBuffer)]);
    fModule.Decorate(ID,SpvDecorationXfbStride,[TGUSLUInt32(Variable.FeedbackStride)]);
    fModule.Decorate(ID,SpvDecorationOffset,[TGUSLUInt32(Variable.FeedbackOffset)]);
   end;
  end;
  if Variable.PerPrimitive then begin
   if fOptions.Version<TGUSLSPIRVVersion.SPIRV14 then begin
    Fail('Per-primitive interfaces require SPIR-V 1.4 or newer');
   end;
   fModule.Capability(SpvCapabilityMeshShadingEXT);
   fModule.Extension('SPV_EXT_mesh_shader');
   fModule.Decorate(ID,SpvDecorationPerPrimitiveEXT,[]);
  end;
  if Variable.Flat then begin
   fModule.Decorate(ID,SpvDecorationFlat,[]);
  end;
  if TGUSLInterpolation.NoPerspective in Variable.Interpolation then begin
   fModule.Decorate(ID,13,[]); // NoPerspective
  end;
  if TGUSLInterpolation.Centroid in Variable.Interpolation then begin
   fModule.Decorate(ID,16,[]); // Centroid
  end else if TGUSLInterpolation.Sample in Variable.Interpolation then begin
   fModule.Capability(35); // SampleRateShading
   fModule.Decorate(ID,17,[]); // Sample
  end;
  fModule.Name(ID,Variable.Name);
  fStageIDs[Index]:=ID;
  AddInterface(ID);
 end;

 if fProgram.EntryPoint.Stage=TGUSLStage.Vertex then begin
  fPositionID:=fModule.GlobalVariable(fModule.TypeOf(TGUSLType.Vec(4)),SpvStorageOutput);
  fModule.Decorate(fPositionID,SpvDecorationBuiltIn,[SpvBuiltInPosition]);
  if fProgram.InvariantPosition then begin
   fModule.Decorate(fPositionID,SpvDecorationInvariant,[]);
  end;
  AddInterface(fPositionID);
 end;
end;

// The SPIR-V entry initializes module constants, calls the user entry and declares its execution model and interface.
procedure TGUSLSPIRVWriter.WriteEntry;
var Entry,First,PositionValue,Model:TGUSLUInt32;
    Initializer:TGUSLOperand;
    Head:TGUSLSPIRVSection;
    Index,VariableIndex,Count:TGUSLInt32;
    Declaration:TGUSLDeclaration;
    Pointer_:TGUSLSPIRVPointer;
    Interface_,Sizes:TGUSLSPIRVIDs;
    Kernel:TGUSLFunction;
    HasSpec,ExplicitSize:boolean;
    WorkgroupSize,Zero:TGUSLUInt32;
    Mode:TGUSLSPIRVSpecifier;
    ModeWords:TGUSLWords;
 function IsStageInterface(const aID:TGUSLUInt32):boolean;
 var Builtin:TGUSLBuiltinVariable;
     Slot:TGUSLInt32;
 begin
  result:=true;
  if aID=fPositionID then begin
   exit;
  end;
  for Slot:=0 to high(fSPIRVGlobalIDs) do begin
   if (fSPIRVGlobalIDs[Slot]=aID) and
      (GUSLRegistryEnums[fProgram.SPIRVGlobals[Slot].SPIRVStorage.RegistryIndex].Code in [1,3]) then begin
    exit;
   end;
  end;
  for Slot:=0 to length(fStageIDs)-1 do begin
   if fStageIDs[Slot]=aID then begin
    exit;
   end;
  end;
  result:=false;
  for Builtin:=Low(TGUSLBuiltinVariable) to High(TGUSLBuiltinVariable) do begin
   if fBuiltinIDs[Builtin]=aID then begin
    result:=true;
    exit;
   end;
  end;
 end;
begin

 Kernel:=fProgram.EntryPoint;
 Entry:=fModule.NewID;
 Head.Clear;
 fModule.Append(Head,SpvOpFunction,[fModule.TypeVoid,Entry,0,fModule.TypeFunction(fModule.TypeVoid,nil)]);
 First:=fModule.NewID;
 fModule.Append(Head,SpvOpLabel,[First]);

 // The body, its variables gathered apart
 fCurrentLabel:=First;
 fVariables.Clear;
 fBody.Clear;
 fEnded:=false;

 for Index:=0 to length(fProgram.Constants)-1 do begin

  Declaration:=fProgram.Constants[Index];

  for VariableIndex:=0 to length(Declaration.Variables)-1 do begin
   Pointer_:=VariableOf(Declaration.Variables[VariableIndex]);
   Initializer:=GUSLInitializer(fProgram,fIRModule,Index,VariableIndex);
   if Initializer.Valid then begin
    Code(SpvOpStore,[Pointer_.ID,Expression(Initializer)]);
   end;
  end;

 end;

 if Kernel.Stage=TGUSLStage.Vertex then begin
  PositionValue:=Result_(SpvOpFunctionCall,fModule.TypeOf(Kernel.ReturnType),[fFunctionIDs[Kernel.Number]]);
  Code(SpvOpStore,[fPositionID,PositionValue]);
 end else begin
  if Kernel.Interlock<>TGUSLInterlock.None then begin
   Code(5364,[]); // BeginInvocationInterlockEXT
  end;
  Result_(SpvOpFunctionCall,fModule.TypeVoid,[fFunctionIDs[Kernel.Number]]);
  if Kernel.Interlock<>TGUSLInterlock.None then begin
   Code(5365,[]); // EndInvocationInterlockEXT
  end;
 end;
 if Kernel.Stage=TGUSLStage.Task then begin
  // Returning without an explicit dispatch culls this workgroup on both targets.
  Zero:=fModule.ConstantUInt(0);
  Code(SpvOpEmitMeshTasksEXT,[Zero,Zero,Zero]);
 end else begin
  Code(SpvOpReturn,[]);
 end;
 fModule.AddFunction(Head,fVariables,fBody);

 // Compute specialization constants also define the WorkgroupSize built-in.
 if Kernel.Stage in [TGUSLStage.Compute,TGUSLStage.Task,TGUSLStage.Mesh] then begin
  HasSpec:=false;
  Sizes:=nil;
  SetLength(Sizes,3);
  for Index:=0 to 2 do begin
   if assigned(Kernel.KernelSizes[Index].Spec) then begin
    HasSpec:=true;
    Sizes[Index]:=fSpecIDs[Kernel.KernelSizes[Index].Spec.Slot];
   end else begin
    Sizes[Index]:=fModule.ConstantUInt(TGUSLUInt32(Kernel.KernelSizes[Index].Value));
   end;
  end;
  if HasSpec then begin
   WorkgroupSize:=fModule.SpecConstantComposite(fModule.TypeOf(TGUSLType.Make(TGUSLBase.UInt,3)),Sizes);
   fModule.Decorate(WorkgroupSize,SpvDecorationBuiltIn,[SpvBuiltInWorkgroupSize]);
   fModule.Name(WorkgroupSize,'workgroupSize');
  end;
 end;

 // The interface: the inputs before SPIR-V 1.4, all global variables from then on
 Interface_:=nil;
 SetLength(Interface_,fCountInterface);
 Count:=0;

 for Index:=0 to fCountInterface-1 do begin
  if (fOptions.Version>=TGUSLSPIRVVersion.SPIRV14) or IsStageInterface(fInterface[Index]) then begin
   Interface_[Count]:=fInterface[Index];
   inc(Count);
  end;
 end;

 SetLength(Interface_,Count);
 case Kernel.Stage of
  TGUSLStage.RayGen..TGUSLStage.Callable:begin
   Model:=(SpvRayGenKHR+ord(Kernel.Stage))-ord(TGUSLStage.RayGen);
  end;
  TGUSLStage.Vertex:begin
   Model:=SpvExecutionModelVertex;
   if length(fProgram.FeedbackBuffers)>0 then begin
    fModule.Capability(SpvCapabilityTransformFeedback);
    fModule.ExecutionMode(Entry,SpvExecutionModeXfb,[]);
   end;
  end;
  TGUSLStage.Fragment:begin
   Model:=SpvExecutionModelFragment;
   fModule.ExecutionMode(Entry,SpvExecutionModeOriginUpperLeft,[]);
   if Kernel.Interlock<>TGUSLInterlock.None then begin
    fModule.Extension('SPV_EXT_fragment_shader_interlock');
    if Kernel.Interlock in [TGUSLInterlock.PixelOrdered,TGUSLInterlock.PixelUnordered] then begin
     fModule.Capability(5378);
    end else begin
     fModule.Capability(5363);
    end;
    fModule.ExecutionMode(Entry,5365+ord(Kernel.Interlock),[]);
   end;
   if Kernel.EarlyFragmentTests then begin
    fModule.ExecutionMode(Entry,9,[]);
   end;
   if Kernel.PostDepthCoverage then begin
    fModule.Extension('SPV_KHR_post_depth_coverage');
    fModule.Capability(4447); // SampleMaskPostDepthCoverage
    fModule.ExecutionMode(Entry,4446,[]); // PostDepthCoverage
   end;
   if fBuiltinIDs[TGUSLBuiltinVariable.FragDepth]<>0 then begin
    fModule.ExecutionMode(Entry,12,[]);
    if Kernel.FragmentDepth in [TGUSLFragmentDepth.Greater..TGUSLFragmentDepth.Unchanged] then begin
     fModule.ExecutionMode(Entry,14+ord(Kernel.FragmentDepth)-ord(TGUSLFragmentDepth.Greater),[]);
    end;
   end;
  end;
  else begin
   Model:=SpvExecutionModelGLCompute;
   if Kernel.Stage=TGUSLStage.Task then begin
    Model:=SpvExecutionModelTaskEXT;
   end;
   if Kernel.Stage=TGUSLStage.Mesh then begin
    Model:=SpvExecutionModelMeshEXT;
    fModule.ExecutionMode(Entry,SpvMeshTopologyModes[Kernel.Topology],[]);
    fModule.ExecutionMode(Entry,SpvExecutionModeOutputVertices,[TGUSLUInt32(Kernel.MaxVertices)]);
    fModule.ExecutionMode(Entry,SpvExecutionModeOutputPrimitivesEXT,[TGUSLUInt32(Kernel.MaxPrimitives)]);
   end;
   ExplicitSize:=false;
   for Mode in fProgram.SPIRVModes do begin
    if (Mode.Name='LocalSize') or (Mode.Name='LocalSizeId') or (Mode.Name='TileShadingRateQCOM') then begin
     ExplicitSize:=true;
     break;
    end;
   end;
   if not ExplicitSize then begin
    fModule.ExecutionMode(Entry,SpvExecutionModeLocalSize,[TGUSLUInt32(Kernel.KernelSizes[0].Value),TGUSLUInt32(Kernel.KernelSizes[1].Value),
                                                          TGUSLUInt32(Kernel.KernelSizes[2].Value)]);
   end;
  end;
 end;
 fModule.EntryPoint(Model,Entry,Kernel.Name,Interface_);
 for Mode in fProgram.SPIRVModes do begin
  ModeWords:=fModule.SpecifierWords(Mode,2);
  ModeWords[0]:=Entry;
  ModeWords[1]:=GUSLRegistryEnums[Mode.RegistryIndex].Code;
  if (length(Mode.Arguments)>0) and (Mode.Arguments[0].Kind<>TGUSLSPIRVArgumentKind.Literal) then begin
   fModule.AppendExecutionMode(331,ModeWords);
  end else begin
   fModule.AppendExecutionMode(SpvOpExecutionMode,ModeWords);
  end;
 end;
 fModule.Name(Entry,Kernel.Name);

end;

// Emit the module declarations, functions and compute entry point.
function TGUSLSPIRVWriter.Write:TGUSLWords;
var Index:TGUSLInt32;
    Capability,ID:TGUSLUInt32;
    Extension:TGUSLUTF8String;
    Variable:TGUSLVariable;
    Decoration:TGUSLSPIRVSpecifier;
    Words:TGUSLWords;
begin

 if assigned(fIRModule) then begin
  fIRModule.NameFunctions;
 end else begin
  GUSLNameFunctions(fProgram,not assigned(fIR));
 end;
 GUSLLayoutProgram(fProgram);
 fModule.Capability(SpvCapabilityShader);
 for Capability in fProgram.RequiredCapabilities do begin
  fModule.Capability(Capability);
  if Capability=SpvCapabilityVulkanMemoryModel then begin
   fModule.fVulkanMemoryModel:=true;
  end;
 end;
 for Extension in fProgram.RequiredExtensions do begin
  fModule.Extension(Extension);
 end;
 if fProgram.EntryPoint.Stage in [TGUSLStage.Task,TGUSLStage.Mesh] then begin
  fNode:=fProgram.EntryPoint;
  if fOptions.Version<TGUSLSPIRVVersion.SPIRV14 then begin
   Fail('Task and mesh stages require SPIR-V 1.4 or newer');
  end;
  fModule.Capability(SpvCapabilityMeshShadingEXT);
  fModule.Extension('SPV_EXT_mesh_shader');
 end;
 if fProgram.UsesRayQuery or (length(fProgram.RayGlobals)>0) then begin
  fNode:=fProgram.EntryPoint;
  if fProgram.UsesPrimitiveCulling or (TGUSLCapability.RayTraversalPrimitiveCulling in fOptions.Capabilities) then begin
   fModule.Capability(SpvCapabilityRayTraversalPrimitiveCullingKHR);
  end;
  if (fProgram.EntryPoint.Stage in GUSLRayStages) or not (TGUSLCapability.RayQuery in fOptions.Capabilities) then begin
   if fOptions.Version<TGUSLSPIRVVersion.SPIRV14 then begin
    Fail('Ray tracing pipelines require SPIR-V 1.4 or newer');
   end;
   fModule.Capability(SpvCapabilityRayTracingKHR);
   fModule.Extension('SPV_KHR_ray_tracing');
  end;
  if fProgram.UsesRayQuery or
     ((not (fProgram.EntryPoint.Stage in GUSLRayStages)) and (TGUSLCapability.RayQuery in fOptions.Capabilities)) then begin
   fModule.Capability(SpvCapabilityRayQueryKHR);
   fModule.Extension('SPV_KHR_ray_query');
  end;
 end;
 if fProgram.UsesCooperativeMatrix then begin
  fModule.fVulkanMemoryModel:=true;
  fModule.Capability(SpvCapabilityVulkanMemoryModel);
  if fOptions.Version<TGUSLSPIRVVersion.SPIRV15 then begin
   fModule.Extension('SPV_KHR_vulkan_memory_model');
  end;
 end;
 WriteResources;
 SetLength(fSPIRVGlobalIDs,length(fProgram.SPIRVGlobals));
 for Variable in fProgram.SPIRVGlobals do begin
  ID:=fModule.GlobalVariable(fModule.TypeOf(Variable.VariableType),GUSLRegistryEnums[Variable.SPIRVStorage.RegistryIndex].Code);
  fSPIRVGlobalIDs[Variable.Slot]:=ID;
  fModule.Name(ID,Variable.Name);
  for Decoration in Variable.SPIRVDecorations do begin
   Words:=fModule.SpecifierWords(Decoration,2);
   Words[0]:=ID;
   Words[1]:=GUSLRegistryEnums[Decoration.RegistryIndex].Code;
   if (length(Decoration.Arguments)=1) and (Decoration.Arguments[0].Kind=TGUSLSPIRVArgumentKind.StringLiteral) then begin
    fModule.AppendString(fModule.fDecorations,5632,[ID,Words[1]],Decoration.Arguments[0].StringValue,[]);
   end else if (length(Decoration.Arguments)>0) and (Decoration.Arguments[0].Kind in [TGUSLSPIRVArgumentKind.ConstantID,TGUSLSPIRVArgumentKind.TypeID]) then begin
    fModule.Append(fModule.fDecorations,332,Words);
   end else begin
    fModule.Append(fModule.fDecorations,SpvOpDecorate,Words);
   end;
  end;
  AddInterface(ID);
 end;
 WriteRayResources;
 WriteStageInterface;

 // The functions, their numbers given first, so that a call finds the one it calls
 fFunctionIDs:=nil;
 SetLength(fFunctionIDs,length(fProgram.Functions));

 for Index:=0 to length(fProgram.Functions)-1 do begin
  fFunctionIDs[Index]:=fModule.NewID;
 end;

 // Emit function bodies after assigning their identifiers.
 for Index:=0 to length(fProgram.Functions)-1 do begin
  WriteFunction(fProgram.Functions[Index]);
 end;

 WriteEntry;

 if fModule.fVulkanMemoryModel and fModule.fDeviceScope then begin
  if not (TGUSLCapability.VulkanMemoryModelDeviceScope in fOptions.Capabilities) then begin
   Fail('Device scope with cooperative matrices needs the capability VulkanMemoryModelDeviceScope');
  end;

  fModule.Capability(SpvCapabilityVulkanMemoryModelDeviceScope);
 end;

 // Drop the scratch loop stack after all functions have been emitted.
 SetLength(fLoops,fLoopCount);

 // Return the completed SPIR-V module words.
 result:=fModule.Words;

end;

function GUSLWriteSPIRV(const aProgram:TGUSLProgram;out aCapabilities:TGUSLUInt32DynamicArray;
                        out aExtensions:TGUSLUTF8StringDynamicArray):TGUSLWords;
begin
 result:=GUSLWriteSPIRV(aProgram,aCapabilities,aExtensions,nil);
end;

function GUSLWriteSPIRV(const aProgram:TGUSLProgram;out aCapabilities:TGUSLUInt32DynamicArray;
                        out aExtensions:TGUSLUTF8StringDynamicArray;const aIR:TGUSLIRFunction;const aModule:TGUSLIRModule):TGUSLWords;
var Writer:TGUSLSPIRVWriter;
begin
 Writer:=TGUSLSPIRVWriter.Create(aProgram);
 try
  Writer.fIR:=aIR;
  Writer.fIRModule:=aModule;
  result:=Writer.Write;
  aCapabilities:=Copy(Writer.fModule.fCapabilityList,0,Writer.fModule.fCountCapabilities);
  aExtensions:=Copy(Writer.fModule.fExtensionList,0,Writer.fModule.fCountExtensions);
 finally
  FreeAndNil(Writer);
 end;
end;

function GUSLSPIRVCapabilityName(const aCapability:TGUSLUInt32):TGUSLUTF8String;
var Index:TGUSLInt32;
begin
 case aCapability of
  5055:begin
   result:='ShaderClockKHR';
  end;
  5297:begin
   result:='GroupNonUniformPartitionedEXT';
  end;
  SpvCapabilityRayTraversalPrimitiveCullingKHR:begin
   result:='RayTraversalPrimitiveCullingKHR';
  end;
  SpvCapabilityRayTracingKHR:begin
   result:='RayTracingKHR';
  end;
  SpvCapabilityRayQueryKHR:begin
   result:='RayQueryKHR';
  end;
  SpvCapabilityMeshShadingEXT:begin
   result:='MeshShadingEXT';
  end;
  SpvCapabilityShader:begin
   result:='Shader';
  end;
  SpvCapabilityFloat16:begin
   result:='Float16';
  end;
  SpvCapabilityInt64:begin
   result:='Int64';
  end;
  SpvCapabilityInt64Atomics:begin
   result:='Int64Atomics';
  end;
  SpvCapabilityPhysicalStorageBufferAddresses:begin
   result:='PhysicalStorageBufferAddresses';
  end;
  SpvCapabilityInt16:begin
   result:='Int16';
  end;
  SpvCapabilityInt8:begin
   result:='Int8';
  end;
  SpvCapabilityGroupNonUniform:begin
   result:='GroupNonUniform';
  end;
  SpvCapabilityGroupNonUniformArithmetic:begin
   result:='GroupNonUniformArithmetic';
  end;
  SpvCapabilityGroupNonUniformBallot:begin
   result:='GroupNonUniformBallot';
  end;
  SpvCapabilityGroupNonUniformShuffle:begin
   result:='GroupNonUniformShuffle';
  end;
  SpvCapabilityStorageBuffer16BitAccess:begin
   result:='StorageBuffer16BitAccess';
  end;
  SpvCapabilityStorageBuffer8BitAccess:begin
   result:='StorageBuffer8BitAccess';
  end;
  SpvCapabilityDotProductInput4x8BitPacked:begin
   result:='DotProductInput4x8BitPacked';
  end;
  SpvCapabilityDotProduct:begin
   result:='DotProduct';
  end;
  SpvCapabilityVulkanMemoryModel:begin
   result:='VulkanMemoryModel';
  end;
  SpvCapabilityVulkanMemoryModelDeviceScope:begin
   result:='VulkanMemoryModelDeviceScope';
  end;
  SpvCapabilityCooperativeMatrixKHR:begin
   result:='CooperativeMatrixKHR';
  end;
  else begin
   Index:=GUSLRegistryOperand('Capability','',aCapability);
   if Index>=0 then begin
    result:=GUSLRegistryEnums[Index].Name;
   end else begin
    result:=TGUSLUTF8String(IntToStr(aCapability));
   end;
  end;
 end;
end;

function GUSLSPIRVVersionWord(const aVersion:TGUSLSPIRVVersion):TGUSLUInt32;
begin
 case aVersion of
  TGUSLSPIRVVersion.SPIRV10:begin
   result:=$00010000;
  end;
  TGUSLSPIRVVersion.SPIRV13:begin
   result:=$00010300;
  end;
  TGUSLSPIRVVersion.SPIRV14:begin
   result:=$00010400;
  end;
  TGUSLSPIRVVersion.SPIRV15:begin
   result:=$00010500;
  end;
  else begin
   result:=$00010600;
  end;
 end;
end;

end.
