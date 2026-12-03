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

unit GUSL.ShaderLanguage.Types;
{$i GUSL.inc}

// Shader values include booleans, 32-bit and 64-bit integers, floats, halves, their vectors, square float matrices
// and user-defined structs. Generic functions specialize on scalar and vector types. int8, uint8, int16 and uint16
// are storage types for elements of buffers and shared arrays. Loads widen them to int or uint, and stores keep the
// low bits. Struct types are identified by their declared names.
//
// Also the options of a compilation: the version of SPIR-V written and the capabilities the device has.

interface

uses SysUtils,
     Classes,
     Math,
     GUSL.Types,
     GUSL.SPIRV.Registry;

type TGUSLTarget=(SPIRV,Metal,GLSL);
     TGUSLStage=(None,Compute,Vertex,Fragment,Task,Mesh,RayGen,Intersection,AnyHit,ClosestHit,Miss,Callable);
     TGUSLStages=set of TGUSLStage;

     // Storage image formats specify the shader scalar type and the matching Vulkan image format.
     TGUSLImageFormat=(
      RGBA8,
      RGBA16F,
      RGBA32F,
      R32F,
      RGBA32I,
      R32I,
      RGBA32UI,
      R32UI,
      RGBA8Snorm,
      RG32F,RG16F,R11FG11FB10F,R16F,
      RGBA16,RGB10A2,RG16,RG8,R16,R8,
      RGBA16Snorm,RG16Snorm,RG8Snorm,R16Snorm,R8Snorm,
      RGBA16I,RGBA8I,RG32I,RG16I,RG8I,R16I,R8I,
      RGBA16UI,RGBA8UI,RGB10A2UI,RG32UI,RG16UI,RG8UI,R16UI,R8UI,
      R64UI,R64I,Unknown
     );

     TGUSLMemoryQualifier=(Coherent,Volatile_,Restrict_);
     TGUSLMemoryQualifiers=set of TGUSLMemoryQualifier;

     // Selects the byte layout shared by the host and the shader.
     TGUSLBlockLayout=(
      Default_,
      STD140,
      STD430,
      Scalar,
      Shared_,
      Packed_
     );

const GUSLRayStages:TGUSLStages=[TGUSLStage.RayGen..TGUSLStage.Callable];
      GUSLMemoryQualifierNames:array[TGUSLMemoryQualifier] of shortstring=('coherent','volatile','restrict');
      GUSLImageFormatNames:array[TGUSLImageFormat] of shortstring=
       (
        'rgba8','rgba16f','rgba32f','r32f','rgba32i','r32i','rgba32ui','r32ui','rgba8_snorm',
        'rg32f','rg16f','r11f_g11f_b10f','r16f','rgba16','rgb10_a2','rg16','rg8','r16','r8',
        'rgba16_snorm','rg16_snorm','rg8_snorm','r16_snorm','r8_snorm',
        'rgba16i','rgba8i','rg32i','rg16i','rg8i','r16i','r8i',
        'rgba16ui','rgba8ui','rgb10_a2ui','rg32ui','rg16ui','rg8ui','r16ui','r8ui','r64ui','r64i',''
       );
      GUSLImageFormatSPIRV:array[TGUSLImageFormat] of TGUSLUInt32=
       (
        4,2,1,3,21,24,30,33,5,6,7,8,9,10,11,12,13,14,15,16,17,18,19,20,
        22,23,25,26,27,28,29,31,32,34,35,36,37,38,39,40,41,0
       );
      GUSLBlockLayoutNames:array[TGUSLBlockLayout] of shortstring=('','std140','std430','scalar','shared','packed');
      GUSLStageNames:array[TGUSLStage] of shortstring=(
       '','kernel','vertex','fragment','task','mesh','rayGen','intersection','anyHit','closestHit','miss','callable'
      );

type TGUSLTopology=(Points,Lines,Triangles);
     TGUSLInterpolation=(NoPerspective,Centroid,Sample);
     TGUSLInterpolations=set of TGUSLInterpolation;
     TGUSLInterlock=(None,PixelOrdered,PixelUnordered,SampleOrdered,SampleUnordered);
     TGUSLFragmentDepth=(Default_,Any,Greater,Less,Unchanged);

const GUSLFragmentDepthNames:array[TGUSLFragmentDepth] of shortstring=('','depth_any','depth_greater','depth_less','depth_unchanged');

const GUSLInterlockNames:array[TGUSLInterlock] of shortstring=
       ('','pixel_interlock_ordered','pixel_interlock_unordered','sample_interlock_ordered','sample_interlock_unordered');

type
     // What a type is made of
     TGUSLBase=
      (
       Void,
       Bool,
       Int,
       UInt,
       Float,
       Half,
       Int8,
       UInt8,
       Int16,
       UInt16,
       Struct,
       Generic,
       AccelerationStructure,
       RayQuery,
       Int64_,
       UInt64_,
       BufferReference,
       Double_
      );

     TGUSLStructType=class;
     PGUSLBufferReferenceType=^TGUSLBufferReferenceType;

     // Shape of one image view, independent of the number of descriptors in the binding.
     TGUSLTextureShape=(
      Texture2D,
      Texture3D,
      TextureCube,
      Texture2DArray,
      TextureCubeArray,
      Texture2DMS,
      Texture2DMSArray,
      TextureBuffer,
      SubpassInput,
      SubpassInputMS,
      Texture1D,
      Texture1DArray,
      TextureRect
     );

     { TGUSLTextureType }

     // View dimensions, texel base type and depth-comparison state.
     TGUSLTextureType=record
      Shape:TGUSLTextureShape;
      Base:TGUSLBase;
      Shadow:boolean;
      function Arrayed:boolean;
      function Multisampled:boolean;
      function IsAttachment:boolean;
      function HasMipLevels:boolean;
      function CoordinateSize:TGUSLInt32;
      function ExtentSize:TGUSLInt32;
      function TypeName(const aFamily:TGUSLUTF8String):TGUSLUTF8String;
      class function Parse(const aName:TGUSLUTF8String;out aFamily:TGUSLUTF8String;out aType:TGUSLTextureType):boolean; static;
     end;

     // Scalar, vector, matrix or struct type used by the shader checker.
     { TGUSLType }

     TGUSLType=record
      public
       Base:TGUSLBase;

       // Vector width or matrix column count. Each matrix column contains Rows scalars.
       Size:TGUSLInt32;
       Rows:TGUSLInt32;
       Matrix:boolean;
       RowMajorStorage:boolean;
       ArrayLength:TGUSLInt32;
       InnerLengths:TGUSLInt32DynamicArray;

       // The struct of a struct type, nil for any other
       Struct:TGUSLStructType;
       Reference:PGUSLBufferReferenceType;
       function ElementType:TGUSLType;
       // The member type with the enclosing block member's matrix storage order.
       function StorageMemberType(const aIndex:TGUSLInt32):TGUSLType;
       function ArraySuffix:TGUSLUTF8String;
       function WithoutArrays:TGUSLType;
       function WithDimensions(const aDimensions:TGUSLInt32DynamicArray):TGUSLType;
       function ResolveDimensions(const aSource:TGUSLType):TGUSLType;
       function InterfaceSlots:TGUSLInt32;
       function InterfaceLocations(const aGLVertexInput:boolean):TGUSLInt64;
       function UniformLocations:TGUSLInt64;
       function FeedbackBytes:TGUSLInt64;
       class function Make(const aBase:TGUSLBase;const aSize:TGUSLInt32=1;const aMatrix:boolean=false):TGUSLType; static;
       class function MakeStruct(const aStruct:TGUSLStructType):TGUSLType; static;
       class function MakeMatrix(const aBase:TGUSLBase;const aRows,aColumns:TGUSLInt32):TGUSLType; static;
       class function VoidType:TGUSLType; static;
       class function BoolType:TGUSLType; static;
       class function IntType:TGUSLType; static;
       class function UIntType:TGUSLType; static;
       class function FloatType:TGUSLType; static;
       class function HalfType:TGUSLType; static;
       class function Vec(const aSize:TGUSLInt32):TGUSLType; static;
       class function GenericType:TGUSLType; static;
       // The type of a name as the source writes it, false for none; the names of structs are the checker's
       class function Parse(const aName:TGUSLUTF8String;out aType:TGUSLType):boolean; static;
       function IsVoid:boolean;
       function IsScalar:boolean;
       function IsVector:boolean;
       function IsNumeric:boolean;
       function IsFloatLike:boolean;
       function IsStruct:boolean;
       // A signed or unsigned 32-bit or 64-bit integer scalar or vector
       function IsInteger:boolean;
       // int8, uint8, int16 or uint16: a type of the elements of buffers and shared arrays only
       function IsStorageOnly:boolean;
       // Whether it is or holds a half, a bool, or a type of eight or sixteen bits of integers
       function ContainsHalf:boolean;
       function ContainsBool:boolean;
       function ContainsInt8:boolean;
       function ContainsInt16:boolean;
       // How many scalars it holds
       function Components:TGUSLInt32;
       // The bytes of one of its scalars
       function ScalarBytes:TGUSLInt32;
       // Minimum alignment for a physical access, including the scalar components of nested structs.
       function ScalarAlignment:TGUSLInt32;
       // The type of one of its scalars, and of one of its columns where it is a matrix
       function ScalarType:TGUSLType;
       function ColumnType:TGUSLType;
       function StorageVector:TGUSLType;
       // The type a value read from an element of this type has: int for int8 and int16, uint for uint8 and uint16
       function LoadedType:TGUSLType;
       // A vector of aSize of its scalar, the scalar for one
       function WithSize(const aSize:TGUSLInt32):TGUSLType;
       function WithBase(const aBase:TGUSLBase):TGUSLType;
       function Equals(const aOther:TGUSLType):boolean;
       // How the source writes it
       function Name:TGUSLUTF8String;
       // T replaced by aActual
       function Resolve(const aActual:TGUSLType):TGUSLType;
       property Columns:TGUSLInt32 read Size write Size;
     end;

     TGUSLTypes=array of TGUSLType;

     { TGUSLBufferReferenceType }

     // A nominal reference is an eight-byte device address wherever it is stored.
     TGUSLBufferReferenceType=record
      Name:TGUSLUTF8String;
      ElementType:TGUSLType;
      Alignment:TGUSLInt32;
      ReadOnly:boolean;
     end;

     // Explicit byte and matrix layout of a direct interface-block member.
     TGUSLMemberLayout=record
      Offset:TGUSLInt32;
      Alignment:TGUSLInt32;
      MatrixOrderSpecified:boolean;
      ColumnMajor:boolean;
     end;

     TGUSLMemberLayouts=array of TGUSLMemberLayout;

     TGUSLSPIRVArgumentKind=(Literal,ConstantID,TypeID,StringLiteral);

     { TGUSLSPIRVArgument }

     TGUSLSPIRVArgument=record
      Kind:TGUSLSPIRVArgumentKind;
      WordValue:TGUSLUInt32;
      StringValue:TGUSLUTF8String;
      TypeName:TGUSLUTF8String;
      ValueType:TGUSLType;
      EnumIndex:TGUSLInt32;
     end;

     TGUSLSPIRVArguments=array of TGUSLSPIRVArgument;

     { TGUSLSPIRVSpecifier }

     TGUSLSPIRVSpecifier=record
      Name:TGUSLUTF8String;
      RegistryIndex:TGUSLInt32;
      Arguments:TGUSLSPIRVArguments;
     end;

     TGUSLSPIRVSpecifiers=array of TGUSLSPIRVSpecifier;

     { TGUSLStructMember }

     TGUSLStructMember=record
      Name:TGUSLUTF8String;
      MemberType:TGUSLType;
      Flat:boolean;
      Interpolation:TGUSLInterpolations;
      Layout:TGUSLMemberLayout;
      BlockOffset:TGUSLInt32;

      // Where it stands in a struct laid out by std430, in bytes
      Offset:TGUSLInt32;
      UniformOffset:TGUSLInt32;
      ScalarOffset:TGUSLInt32;
     end;

     PGUSLStructMember=^TGUSLStructMember;

     TGUSLStructMembers=array of TGUSLStructMember;

     // Offsets and padding for a struct whose nested matrices use row-major storage.
     TGUSLStructStorageLayout=record
      Size:TGUSLInt32;
      Alignment:TGUSLInt32;
      Offsets:TGUSLInt32DynamicArray;
     end;
     PGUSLStructStorageLayout=^TGUSLStructStorageLayout;

     { TGUSLStructType }

     // A struct of a program: its members in their order, and how std430 lays it out
     TGUSLStructType=class
      private
       fName:TGUSLUTF8String;
       fModule:TGUSLUTF8String;
       fMembers:TGUSLStructMembers;
       fGLSLBuiltin:boolean;
       fSPIRVType:TGUSLSPIRVSpecifier;
       fNativeType:TGUSLType;
       fHasNativeType:boolean;
       fInterfaceBlock:boolean;
       fBlockSize:TGUSLInt32;
       fBlockAlignment:TGUSLInt32;
       fRowMajorLayouts:array[TGUSLBlockLayout.STD140..TGUSLBlockLayout.Scalar] of TGUSLStructStorageLayout;
       fCount:TGUSLInt32;
       fSize:TGUSLInt32;
       fAlignment:TGUSLInt32;
       fUniformSize:TGUSLInt32;
       fScalarAlignment:TGUSLInt32;
       fScalarSize:TGUSLInt32;
       function GetMember(const aIndex:TGUSLInt32):PGUSLStructMember;
      public
       constructor Create(const aName,aModule:TGUSLUTF8String); reintroduce;
       destructor Destroy; override;
       procedure AddMember(const aName:TGUSLUTF8String;const aType:TGUSLType);
       // The index of a member by its name, -1 for none
       function IndexOf(const aName:TGUSLUTF8String):TGUSLInt32;
       function HasRuntimeArray:boolean;
       function RowMajorLayout(const aLayout:TGUSLBlockLayout):PGUSLStructStorageLayout;
       property Name:TGUSLUTF8String read fName;
       property Module:TGUSLUTF8String read fModule;
       property GLSLBuiltin:boolean read fGLSLBuiltin write fGLSLBuiltin;
       property SPIRVType:TGUSLSPIRVSpecifier read fSPIRVType write fSPIRVType;
       property NativeType:TGUSLType read fNativeType write fNativeType;
       property HasNativeType:boolean read fHasNativeType write fHasNativeType;
       property InterfaceBlock:boolean read fInterfaceBlock write fInterfaceBlock;
       property BlockSize:TGUSLInt32 read fBlockSize write fBlockSize;
       property BlockAlignment:TGUSLInt32 read fBlockAlignment write fBlockAlignment;
       property Count:TGUSLInt32 read fCount;
       property Members[const aIndex:TGUSLInt32]:PGUSLStructMember read GetMember; default;
       // Set by the layout: its bytes and its alignment by std430
       property Size:TGUSLInt32 read fSize write fSize;
       property Alignment:TGUSLInt32 read fAlignment write fAlignment;
       property UniformSize:TGUSLInt32 read fUniformSize write fUniformSize;
       property ScalarAlignment:TGUSLInt32 read fScalarAlignment write fScalarAlignment;
       property ScalarSize:TGUSLInt32 read fScalarSize write fScalarSize;
     end;

     TGUSLGLSLVersion=(GLSL140,GLSL150,GLSL330,GLSL400,GLSL410,GLSL420,GLSL430,GLSL440,GLSL450,GLSL460);

const GUSLGLSLVersions:array[TGUSLGLSLVersion] of TGUSLInt32=(140,150,330,400,410,420,430,440,450,460);

type
     // Vulkan 1.0 uses SPIR-V 1.0, Vulkan 1.1 uses 1.3 or 1.4 with the extension,
     // Vulkan 1.2 uses 1.5 and Vulkan 1.3 uses 1.6.
     TGUSLSPIRVVersion=
      (
       SPIRV10,
       SPIRV13,
       SPIRV14,
       SPIRV15,
       SPIRV16
      );

const GUSLSPIRVVersions:array[TGUSLSPIRVVersion] of TGUSLInt32=(10,13,14,15,16);

type
     // What a device can do beyond the core, each a feature of Vulkan: arithmetic of 8- and 16-bit integers and of
     // halves, 8- and 16-bit types in storage buffers, the basic, arithmetic, shuffle and ballot operations of
     // subgroups, and the packed integer dot products
     TGUSLCapability=
      (
       Int8,
       Int16,
       Float16,
       StorageBuffer8Bit,
       StorageBuffer16Bit,
       SubgroupBasic,
       SubgroupArithmetic,
       SubgroupShuffle,
       SubgroupBallot,
       IntegerDotProduct,
       CooperativeMatrix,
       VulkanMemoryModelDeviceScope,
       SIMDGroupMatrixHalf,
       TaskShader,
       MeshShader,
       RayQuery,
       RayTracingPipeline,
       RayTraversalPrimitiveCulling,
       DescriptorIndexing,
       UniformBufferStandardLayout,
       ScalarBlockLayout,
       Int64,
       StorageBufferInt64Atomics,
       SharedInt64Atomics,
       BufferDeviceAddress,
       Multiview,
       SampleRateShading,
       Float64,
       ClipDistance,
       FragmentBarycentric,
       FragmentPixelInterlock,
       FragmentSampleInterlock,
       DemoteToHelperInvocation,
       StorageImageMultisample,
       TransformFeedback,
       DrawParameters,
       ShaderOutputLayer,
       ShaderOutputViewportIndex,
       Geometry,
       CullDistance,
       SampleMaskPostDepthCoverage,
       SubgroupVote,
       SubgroupQuad,
       SubgroupShuffleRelative,
       SubgroupClustered,
       StorageImageReadWithoutFormat,
       StorageImageWriteWithoutFormat,
       SubgroupRotate,
       ShaderImageInt64Atomics,
       ShaderBufferFloat16Atomics,ShaderBufferFloat16AtomicAdd,ShaderBufferFloat16AtomicMinMax,
       ShaderBufferFloat32Atomics,ShaderBufferFloat32AtomicAdd,ShaderBufferFloat32AtomicMinMax,
       ShaderBufferFloat64Atomics,ShaderBufferFloat64AtomicAdd,ShaderBufferFloat64AtomicMinMax,
       ShaderSharedFloat16Atomics,ShaderSharedFloat16AtomicAdd,ShaderSharedFloat16AtomicMinMax,
       ShaderSharedFloat32Atomics,ShaderSharedFloat32AtomicAdd,ShaderSharedFloat32AtomicMinMax,
       ShaderSharedFloat64Atomics,ShaderSharedFloat64AtomicAdd,ShaderSharedFloat64AtomicMinMax,
       ShaderImageFloat32Atomics,ShaderImageFloat32AtomicAdd,ShaderImageFloat32AtomicMinMax,
       SubgroupPartitioned,
       ShaderSubgroupClock,
       ShaderDeviceClock,
       Maintenance8
      );

     TGUSLCapabilities=set of TGUSLCapability;

     // Binding point and record stride for a transform feedback stream.
     TGUSLFeedbackBuffer=record
      Binding:TGUSLInt32;
      Stride:TGUSLInt32;
     end;
     TGUSLFeedbackBuffers=array of TGUSLFeedbackBuffer;

     // Nested array dimensions for a list of declarators.
     TGUSLArrayDimensions=array of TGUSLInt32DynamicArray;

     TGUSLParamDefaults=array[0..3] of TGUSLDouble;

     { TGUSLParamInfo }

     // Host-editable values in declaration order, with their uniform binding or push constant index.
     TGUSLParamInfo=record
      Name:TGUSLUTF8String;
      TypeName:TGUSLUTF8String;
      Components:TGUSLInt32;
      Defaults:TGUSLParamDefaults;
      HasDefault:boolean;
      Minimum:TGUSLDouble;
      Maximum:TGUSLDouble;
      HasRange:boolean;
      Color:boolean;
      BindingIndex:TGUSLInt32;
      PushConstantIndex:TGUSLInt32;
      Offset:TGUSLInt32;
     end;

     PGUSLParamInfo=^TGUSLParamInfo;
     TGUSLParamInfos=array of TGUSLParamInfo;

     // A module of a library by its name, for import; false where there is none
     TGUSLModuleSource=function(const aName:TGUSLUTF8String;out aSource:TGUSLUTF8String):boolean of object;

     // Target version, capabilities and import resolution for shader compilation.
     // Selects the representation used to generate shader function bodies.
     TGUSLCodegenPath=(
      Direct,
      SSA
     );

     { TGUSLOptions }

     TGUSLOptions=record
      public
       Version:TGUSLSPIRVVersion;
       GLSLVersion:TGUSLGLSLVersion;
       GLSLCompatibility:boolean;
       Capabilities:TGUSLCapabilities;
       SPIRVCapabilities:TGUSLUInt32DynamicArray;
       ModuleSource:TGUSLModuleSource;

       // Whether the names of functions and variables go into the SPIR-V
       DebugNames:boolean;
       MSLArgumentBuffers:boolean;
       ParamsAsPushConstants:boolean;
       AutoParamPushLimit:TGUSLUInt32;
       OptimizeAST:boolean;
       OptimizeSPIRV:boolean;
       OptimizeSPIRVSSA:boolean;
       CodegenPath:TGUSLCodegenPath;

       // SPIR-V 1.3, no capabilities, no library, with names
       class function Default:TGUSLOptions; static;
     end;

type TGUSLInstructionSignature=(IntegerUnary,IntegerBinary,FloatUnary,FloatBinary,Partition,Clock,Registry);

     { TGUSLInstructionInfo }

     TGUSLInstructionInfo=record
      Name:shortstring;
      Opcode:TGUSLInt32;
      Signature:TGUSLInstructionSignature;
      Capability:TGUSLUInt32;
      Extension:shortstring;
     end;

// Value instructions whose operand types the checker can verify at declaration time.
const GUSLInstructions:array[0..17] of TGUSLInstructionInfo=(
       (Name:'OpBitReverse';Opcode:204;Signature:TGUSLInstructionSignature.IntegerUnary;Capability:0;Extension:''),
       (Name:'OpBitCount';Opcode:205;Signature:TGUSLInstructionSignature.IntegerUnary;Capability:0;Extension:''),
       (Name:'OpNot';Opcode:200;Signature:TGUSLInstructionSignature.IntegerUnary;Capability:0;Extension:''),
       (Name:'OpIAdd';Opcode:128;Signature:TGUSLInstructionSignature.IntegerBinary;Capability:0;Extension:''),
       (Name:'OpISub';Opcode:130;Signature:TGUSLInstructionSignature.IntegerBinary;Capability:0;Extension:''),
       (Name:'OpIMul';Opcode:132;Signature:TGUSLInstructionSignature.IntegerBinary;Capability:0;Extension:''),
       (Name:'OpBitwiseOr';Opcode:197;Signature:TGUSLInstructionSignature.IntegerBinary;Capability:0;Extension:''),
       (Name:'OpBitwiseXor';Opcode:198;Signature:TGUSLInstructionSignature.IntegerBinary;Capability:0;Extension:''),
       (Name:'OpBitwiseAnd';Opcode:199;Signature:TGUSLInstructionSignature.IntegerBinary;Capability:0;Extension:''),
       (Name:'OpFNegate';Opcode:127;Signature:TGUSLInstructionSignature.FloatUnary;Capability:0;Extension:''),
       (Name:'OpFAdd';Opcode:129;Signature:TGUSLInstructionSignature.FloatBinary;Capability:0;Extension:''),
       (Name:'OpFSub';Opcode:131;Signature:TGUSLInstructionSignature.FloatBinary;Capability:0;Extension:''),
       (Name:'OpFMul';Opcode:133;Signature:TGUSLInstructionSignature.FloatBinary;Capability:0;Extension:''),
       (Name:'OpFDiv';Opcode:136;Signature:TGUSLInstructionSignature.FloatBinary;Capability:0;Extension:''),
       (Name:'OpFRem';Opcode:140;Signature:TGUSLInstructionSignature.FloatBinary;Capability:0;Extension:''),
       (Name:'OpFMod';Opcode:141;Signature:TGUSLInstructionSignature.FloatBinary;Capability:0;Extension:''),
       (Name:'OpGroupNonUniformPartitionEXT';Opcode:5296;Signature:TGUSLInstructionSignature.Partition;Capability:5297;Extension:'SPV_NV_shader_subgroup_partitioned'),
       (Name:'OpReadClockKHR';Opcode:5056;Signature:TGUSLInstructionSignature.Clock;Capability:5055;Extension:'SPV_KHR_shader_clock')
      );

function GUSLFindInstruction(const aName:TGUSLUTF8String;const aOpcode:TGUSLInt32=-1):TGUSLInt32;
function GUSLInstruction(const aIndex:TGUSLInt32):TGUSLInstructionInfo;
function GUSLEnableSPIRVCapability(var aOptions:TGUSLOptions;const aName:TGUSLUTF8String):boolean;
function GUSLHasSPIRVCapability(const aOptions:TGUSLOptions;const aIndex:TGUSLInt32):boolean;

// How a version and a capability are called in messages
function GUSLVersionText(const aVersion:TGUSLSPIRVVersion):TGUSLUTF8String;
function GUSLCapabilityText(const aCapability:TGUSLCapability):TGUSLUTF8String;

// Scalar result of reading a texel with the declared storage format.
function GUSLImageFormatBase(const aFormat:TGUSLImageFormat):TGUSLBase;

implementation

// The EXT and NV spellings identify the same binary instruction.
function GUSLFindInstruction(const aName:TGUSLUTF8String;const aOpcode:TGUSLInt32):TGUSLInt32;
var Index:TGUSLInt32;
begin
 for Index:=low(GUSLInstructions) to high(GUSLInstructions) do begin
  if ((aOpcode=GUSLInstructions[Index].Opcode) or (aName=GUSLInstructions[Index].Name)) or
     ((aName='OpGroupNonUniformPartitionNV') and (GUSLInstructions[Index].Signature=TGUSLInstructionSignature.Partition)) then begin
   result:=Index;
   exit;
  end;
 end;
 Index:=GUSLRegistryOpcode(aName,aOpcode);
 if GUSLRegistryCallable(Index) then begin
  result:=length(GUSLInstructions)+Index;
 end else begin
  result:=-1;
 end;
end;

function GUSLInstruction(const aIndex:TGUSLInt32):TGUSLInstructionInfo;
var Index:TGUSLInt32;
begin
 if aIndex<length(GUSLInstructions) then begin
  result:=GUSLInstructions[aIndex];
 end else begin
  Index:=aIndex-length(GUSLInstructions);
  result:=default(TGUSLInstructionInfo);
  result.Name:=TGUSLUTF8String(GUSLRegistryOps[Index].Name);
  result.Opcode:=GUSLRegistryOps[Index].Code;
  result.Signature:=TGUSLInstructionSignature.Registry;
 end;
end;

// Device features with public GUSL names different from their SPIR-V capability.
function RegistryFeature(const aIndex:TGUSLInt32;out aFeature:TGUSLCapability):boolean;
const Subgroups:array[61..68] of TGUSLCapability=
       (
        TGUSLCapability.SubgroupBasic,TGUSLCapability.SubgroupVote,TGUSLCapability.SubgroupArithmetic,
        TGUSLCapability.SubgroupBallot,TGUSLCapability.SubgroupShuffle,TGUSLCapability.SubgroupShuffleRelative,
        TGUSLCapability.SubgroupClustered,TGUSLCapability.SubgroupQuad
       );
var Name:TGUSLUTF8String;
    Feature:TGUSLCapability;
begin
 result:=true;
 case GUSLRegistryEnums[aIndex].Code of
  61..68:begin
   aFeature:=Subgroups[GUSLRegistryEnums[aIndex].Code];
  end;
  4479:begin
   aFeature:=TGUSLCapability.RayTracingPipeline;
  end;
  else begin
   Name:=GUSLRegistryEnums[aIndex].Name;
   for Feature:=low(TGUSLCapability) to high(TGUSLCapability) do begin
    if (Name=GUSLCapabilityText(Feature)) or (Name=GUSLCapabilityText(Feature)+'KHR') then begin
     aFeature:=Feature;
     exit;
    end;
   end;
   result:=false;
  end;
 end;
end;

function GUSLEnableSPIRVCapability(var aOptions:TGUSLOptions;const aName:TGUSLUTF8String):boolean;
var Index,Count:TGUSLInt32;
    Code:TGUSLUInt32;
    Feature:TGUSLCapability;
begin
 Index:=GUSLRegistryOperand('Capability',aName);
 result:=Index>=0;
 if result then begin
  if RegistryFeature(Index,Feature) then begin
   Include(aOptions.Capabilities,Feature);
  end;
  for Code in aOptions.SPIRVCapabilities do begin
   if Code=GUSLRegistryEnums[Index].Code then begin
    exit;
   end;
  end;
  Count:=length(aOptions.SPIRVCapabilities);
  SetLength(aOptions.SPIRVCapabilities,Count+1);
  aOptions.SPIRVCapabilities[Count]:=GUSLRegistryEnums[Index].Code;
 end;
end;

function GUSLHasSPIRVCapability(const aOptions:TGUSLOptions;const aIndex:TGUSLInt32):boolean;
var Code:TGUSLUInt32;
    Feature:TGUSLCapability;
begin
 result:=true;
 if GUSLRegistryEnums[aIndex].Baseline then begin
  exit;
 end;
 for Code in aOptions.SPIRVCapabilities do begin
  if Code=GUSLRegistryEnums[aIndex].Code then begin
   exit;
  end;
 end;
 result:=RegistryFeature(aIndex,Feature) and (Feature in aOptions.Capabilities);
end;

{ TGUSLType }

class function TGUSLType.Make(const aBase:TGUSLBase;const aSize:TGUSLInt32;const aMatrix:boolean):TGUSLType;
begin
 result.Base:=aBase;
 result.Size:=aSize;
 result.Rows:=aSize;
 result.Matrix:=aMatrix;
 result.RowMajorStorage:=false;
 result.ArrayLength:=0;
 result.InnerLengths:=nil;
 result.Struct:=nil;
 result.Reference:=nil;
end;

class function TGUSLType.MakeStruct(const aStruct:TGUSLStructType):TGUSLType;
begin
 result.Base:=TGUSLBase.Struct;
 result.Size:=1;
 result.Rows:=1;
 result.Matrix:=false;
 result.RowMajorStorage:=false;
 result.ArrayLength:=0;
 result.InnerLengths:=nil;
 result.Struct:=aStruct;
 result.Reference:=nil;
end;

// The source type name lists columns first. This factory accepts the mathematical row and column counts.
class function TGUSLType.MakeMatrix(const aBase:TGUSLBase;const aRows,aColumns:TGUSLInt32):TGUSLType;
begin
 result:=Make(aBase,aColumns,true);
 result.Rows:=aRows;
end;

class function TGUSLType.VoidType:TGUSLType;
begin
 result:=Make(TGUSLBase.Void);
end;

class function TGUSLType.BoolType:TGUSLType;
begin
 result:=Make(TGUSLBase.Bool);
end;

class function TGUSLType.IntType:TGUSLType;
begin
 result:=Make(TGUSLBase.Int);
end;

class function TGUSLType.UIntType:TGUSLType;
begin
 result:=Make(TGUSLBase.UInt);
end;

class function TGUSLType.FloatType:TGUSLType;
begin
 result:=Make(TGUSLBase.Float);
end;

class function TGUSLType.HalfType:TGUSLType;
begin
 result:=Make(TGUSLBase.Half);
end;

class function TGUSLType.Vec(const aSize:TGUSLInt32):TGUSLType;
begin
 result:=Make(TGUSLBase.Float,aSize);
end;

class function TGUSLType.GenericType:TGUSLType;
begin
 result:=Make(TGUSLBase.Generic);
end;

// Recognize the shader type name and its vector or matrix dimensions.
class function TGUSLType.Parse(const aName:TGUSLUTF8String;out aType:TGUSLType):boolean;
var Size:TGUSLInt32;
    Name:TGUSLUTF8String;
begin

 result:=true;
 Name:=aName;

 if (copy(Name,1,4)='dmat') and Parse(copy(Name,2,MaxInt),aType) then begin
  aType.Base:=TGUSLBase.Double_;
  exit;
 end;
 if Name='rayQuery' then begin
  aType:=Make(TGUSLBase.RayQuery);
 end else if Name='accelerationStructure' then begin
  aType:=Make(TGUSLBase.AccelerationStructure);
 end else if Name='void' then begin
  aType:=VoidType;
 end else if Name='bool' then begin
  aType:=BoolType;
 end else if Name='int' then begin
  aType:=IntType;
 end else if Name='uint' then begin
  aType:=UIntType;
 end else if Name='int64' then begin
  aType:=Make(TGUSLBase.Int64_);
 end else if Name='uint64' then begin
  aType:=Make(TGUSLBase.UInt64_);
 end else if Name='double' then begin
  aType:=Make(TGUSLBase.Double_);
 end else if ((length(Name)=5) and (copy(Name,1,4)='dvec')) and (Name[5] in ['2'..'4']) then begin
  aType:=Make(TGUSLBase.Double_,ord(Name[5])-ord('0'));
 end else if (length(Name)=7) and (Name[7] in ['2'..'4']) and
             ((copy(Name,1,6)='i64vec') or (copy(Name,1,6)='u64vec')) then begin
  if Name[1]='i' then begin
   aType:=Make(TGUSLBase.Int64_,ord(Name[7])-ord('0'));
  end else begin
   aType:=Make(TGUSLBase.UInt64_,ord(Name[7])-ord('0'));
  end;
 end else if Name='float' then begin
  aType:=FloatType;
 end else if Name='half' then begin
  aType:=HalfType;
 end else if Name='int8' then begin
  aType:=Make(TGUSLBase.Int8);
 end else if Name='uint8' then begin
  aType:=Make(TGUSLBase.UInt8);
 end else if Name='int16' then begin
  aType:=Make(TGUSLBase.Int16);
 end else if Name='uint16' then begin
  aType:=Make(TGUSLBase.UInt16);
 end else if Name='T' then begin
  aType:=GenericType;
 end else if ((length(Name)=4) and (Copy(Name,1,3)='vec')) and (Name[4] in ['2'..'4']) then begin
  aType:=Vec(Ord(Name[4])-Ord('0'));
 end else if ((length(Name)=5) and (Copy(Name,1,4)='ivec')) and (Name[5] in ['2'..'4']) then begin
  aType:=Make(TGUSLBase.Int,Ord(Name[5])-Ord('0'));
 end else if ((length(Name)=5) and (Copy(Name,1,4)='uvec')) and (Name[5] in ['2'..'4']) then begin
  aType:=Make(TGUSLBase.UInt,Ord(Name[5])-Ord('0'));
 end else if ((length(Name)=5) and (Copy(Name,1,4)='hvec')) and (Name[5] in ['2'..'4']) then begin
  aType:=Make(TGUSLBase.Half,Ord(Name[5])-Ord('0'));
 end else if ((length(Name)=5) and (Copy(Name,1,4)='bvec')) and (Name[5] in ['2'..'4']) then begin
  aType:=Make(TGUSLBase.Bool,Ord(Name[5])-Ord('0'));
 end else if ((length(Name)=4) and (Copy(Name,1,3)='mat')) and (Name[4] in ['2'..'4']) then begin
  Size:=Ord(Name[4])-Ord('0');
  aType:=Make(TGUSLBase.Float,Size,true);
 end else if (((length(Name)=6) and (copy(Name,1,3)='mat')) and (Name[4] in ['2'..'4'])) and
             ((Name[5]='x') and (Name[6] in ['2'..'4'])) then begin
  aType:=MakeMatrix(TGUSLBase.Float,ord(Name[6])-ord('0'),ord(Name[4])-ord('0'));
 end else begin
  aType:=VoidType;
  result:=false;
 end;

end;

function TGUSLTextureType.Arrayed:boolean;
begin
 result:=Shape in [TGUSLTextureShape.Texture1DArray,TGUSLTextureShape.Texture2DArray,TGUSLTextureShape.TextureCubeArray,TGUSLTextureShape.Texture2DMSArray];
end;

// Multisampled textures and input attachments address individual samples.
function TGUSLTextureType.Multisampled:boolean;
begin
 result:=Shape in [TGUSLTextureShape.Texture2DMS,TGUSLTextureShape.Texture2DMSArray,TGUSLTextureShape.SubpassInputMS];
end;

// Input attachments read data from the current render pass.
function TGUSLTextureType.IsAttachment:boolean;
begin
 result:=Shape in [TGUSLTextureShape.SubpassInput,TGUSLTextureShape.SubpassInputMS];
end;

// Texture shapes that admit more than one mip level.
function TGUSLTextureType.HasMipLevels:boolean;
begin
 result:=(Shape<=TGUSLTextureShape.TextureCubeArray) or (Shape in [TGUSLTextureShape.Texture1D,TGUSLTextureShape.Texture1DArray]);
end;

function TGUSLTextureType.CoordinateSize:TGUSLInt32;
begin
 case Shape of
  TGUSLTextureShape.Texture1D,TGUSLTextureShape.TextureBuffer:begin
   result:=1;
  end;
  TGUSLTextureShape.Texture1DArray,TGUSLTextureShape.TextureRect,TGUSLTextureShape.Texture2D,TGUSLTextureShape.Texture2DMS,
  TGUSLTextureShape.SubpassInput,TGUSLTextureShape.SubpassInputMS:begin
   result:=2;
  end;
  TGUSLTextureShape.TextureCubeArray:begin
   result:=4;
  end;
  else begin
   result:=3;
  end;
 end;
end;

function TGUSLTextureType.ExtentSize:TGUSLInt32;
begin
 if Shape in [TGUSLTextureShape.Texture1D,TGUSLTextureShape.TextureBuffer] then begin
  result:=1;
 end else if Shape in [TGUSLTextureShape.Texture1DArray,TGUSLTextureShape.TextureRect,TGUSLTextureShape.Texture2D,
                       TGUSLTextureShape.TextureCube,TGUSLTextureShape.Texture2DMS] then begin
  result:=2;
 end else begin
  result:=3;
 end;
end;

function TGUSLTextureType.TypeName(const aFamily:TGUSLUTF8String):TGUSLUTF8String;
const Suffixes:array[TGUSLTextureShape] of shortstring=('2D','3D','Cube','2DArray','CubeArray','2DMS','2DMSArray','Buffer','','MS','1D','1DArray','2DRect');
begin
 if IsAttachment then begin
  result:='subpassInput'+Suffixes[Shape];
 end else begin
  result:=aFamily+Suffixes[Shape];
 end;
 if Shadow then begin
  result:=result+'Shadow';
 end else if Base=TGUSLBase.Int then begin
  result:='i'+result;
 end else if Base=TGUSLBase.UInt then begin
  result:='u'+result;
 end else if Base=TGUSLBase.Int64_ then begin
  result:='i64'+result;
 end else if Base=TGUSLBase.UInt64_ then begin
  result:='u64'+result;
 end;
end;

class function TGUSLTextureType.Parse(const aName:TGUSLUTF8String;out aFamily:TGUSLUTF8String;out aType:TGUSLTextureType):boolean;
var Name:TGUSLUTF8String;
    Shape:TGUSLTextureShape;
begin
 result:=false;
 Name:=aName;
 aType.Base:=TGUSLBase.Float;
 if copy(Name,1,8)='i64image' then begin
  aType.Base:=TGUSLBase.Int64_;
  delete(Name,1,3);
 end else if copy(Name,1,8)='u64image' then begin
  aType.Base:=TGUSLBase.UInt64_;
  delete(Name,1,3);
 end else if (copy(Name,1,1)='i') and (copy(Name,1,5)<>'image') then begin
  aType.Base:=TGUSLBase.Int;
  delete(Name,1,1);
 end else if copy(Name,1,1)='u' then begin
  aType.Base:=TGUSLBase.UInt;
  delete(Name,1,1);
 end;
 if copy(Name,1,7)='texture' then begin
  aFamily:='texture';
 end else if (Name='subpassInput') or (Name='subpassInputMS') then begin
  aFamily:='subpassInput';
 end else if copy(Name,1,7)='sampler' then begin
  aFamily:='sampler';
 end else if copy(Name,1,5)='image' then begin
  aFamily:='image';
 end else begin
  exit;
 end;
 aType.Shadow:=copy(Name,length(Name)-5,6)='Shadow';
 for Shape:=low(Shape) to high(Shape) do begin
  aType.Shape:=Shape;
  if aType.IsAttachment<>(aFamily='subpassInput') then begin
   continue;
  end;
   if ((not aType.HasMipLevels) and (Shape<>TGUSLTextureShape.TextureRect)) and aType.Shadow then begin
   continue;
  end;
   if aType.Shadow and (((Shape=TGUSLTextureShape.Texture3D) or (aType.Base<>TGUSLBase.Float)) or (aFamily='image')) then begin
   continue;
  end;
  if aType.TypeName(aFamily)=aName then begin
   result:=true;
   exit;
  end;
 end;
end;

function GUSLImageFormatBase(const aFormat:TGUSLImageFormat):TGUSLBase;
begin
 case GUSLImageFormatSPIRV[aFormat] of
  21..29:begin
   result:=TGUSLBase.Int;
  end;
  30..39:begin
   result:=TGUSLBase.UInt;
  end;
  40:begin
   result:=TGUSLBase.UInt64_;
  end;
  41:begin
   result:=TGUSLBase.Int64_;
  end;
  else begin
   result:=TGUSLBase.Float;
  end;
 end;
end;

function TGUSLType.IsVoid:boolean;
begin
 result:=Base=TGUSLBase.Void;
end;

// Test whether the type represents a scalar value.
function TGUSLType.IsScalar:boolean;
begin
 result:=((Base in [TGUSLBase.Bool,TGUSLBase.Int,TGUSLBase.UInt,TGUSLBase.Float,TGUSLBase.Half,TGUSLBase.Int64_,TGUSLBase.UInt64_,TGUSLBase.Double_]) and
         (Size=1)) and (not Matrix) and (ArrayLength=0);
end;

// Test whether the type represents a vector.
function TGUSLType.IsVector:boolean;
begin
 result:=((Base in [TGUSLBase.Bool,TGUSLBase.Int,TGUSLBase.UInt,TGUSLBase.Float,TGUSLBase.Half,TGUSLBase.Int64_,TGUSLBase.UInt64_,TGUSLBase.Double_]) and
         (Size>1)) and (not Matrix) and (ArrayLength=0);
end;

function TGUSLType.IsNumeric:boolean;
begin
 result:=Base in [TGUSLBase.Int,TGUSLBase.UInt,TGUSLBase.Float,TGUSLBase.Half,TGUSLBase.Int64_,TGUSLBase.UInt64_,TGUSLBase.Double_];
end;

// Recognize the floating-point base types.
function TGUSLType.IsFloatLike:boolean;
begin
 result:=(Base=TGUSLBase.Float) and not Matrix;
end;

function TGUSLType.IsStruct:boolean;
begin
 result:=Base=TGUSLBase.Struct;
end;

// Recognize the signed and unsigned integer types.
function TGUSLType.IsInteger:boolean;
begin
 result:=(Base in [TGUSLBase.Int,TGUSLBase.UInt,TGUSLBase.Int64_,TGUSLBase.UInt64_]) and not Matrix;
end;

function TGUSLType.IsStorageOnly:boolean;
begin
 result:=Base in [TGUSLBase.Int8,TGUSLBase.UInt8,TGUSLBase.Int16,TGUSLBase.UInt16];
end;

// Check whether the type or one of its members uses half precision.
function TGUSLType.ContainsHalf:boolean;
var Index:TGUSLInt32;
begin

 if Base=TGUSLBase.Struct then begin

  result:=false;

  for Index:=0 to Struct.fCount-1 do begin
   if Struct.fMembers[Index].MemberType.ContainsHalf then begin
    result:=true;
    exit;
   end;
  end;

 end else begin
  result:=Base=TGUSLBase.Half;
 end;

end;

// Check whether the type or one of its members contains Boolean values.
function TGUSLType.ContainsBool:boolean;
var Index:TGUSLInt32;
begin

 if Base=TGUSLBase.Struct then begin

  result:=false;

  for Index:=0 to Struct.fCount-1 do begin
   if Struct.fMembers[Index].MemberType.ContainsBool then begin
    result:=true;
    exit;
   end;
  end;

 end else begin
  result:=Base=TGUSLBase.Bool;
 end;

end;

// Check whether the type or one of its members needs eight-bit integer storage.
function TGUSLType.ContainsInt8:boolean;
var Index:TGUSLInt32;
begin

 if Base=TGUSLBase.Struct then begin

  result:=false;

  for Index:=0 to Struct.fCount-1 do begin
   if Struct.fMembers[Index].MemberType.ContainsInt8 then begin
    result:=true;
    exit;
   end;
  end;

 end else begin
  result:=Base in [TGUSLBase.Int8,TGUSLBase.UInt8];
 end;

end;

// Check whether the type or one of its members needs sixteen-bit integer storage.
function TGUSLType.ContainsInt16:boolean;
var Index:TGUSLInt32;
begin

 if Base=TGUSLBase.Struct then begin

  result:=false;

  for Index:=0 to Struct.fCount-1 do begin
   if Struct.fMembers[Index].MemberType.ContainsInt16 then begin
    result:=true;
    exit;
   end;
  end;

 end else begin
  result:=Base in [TGUSLBase.Int16,TGUSLBase.UInt16];
 end;

end;

function TGUSLType.Components:TGUSLInt32;
begin
 if Matrix then begin
  result:=Size*Rows;
 end else if Base in [TGUSLBase.Void,TGUSLBase.Struct] then begin
  result:=0;
 end else begin
  result:=Size;
 end;
end;

function TGUSLType.StorageMemberType(const aIndex:TGUSLInt32):TGUSLType;
begin
 result:=Struct[aIndex]^.MemberType;
 if RowMajorStorage and (result.Matrix or result.IsStruct) then begin
  result.RowMajorStorage:=true;
 end;
end;

function TGUSLType.ElementType:TGUSLType;
begin
 result:=self;
 if length(InnerLengths)>0 then begin
  result.ArrayLength:=InnerLengths[0];
  result.InnerLengths:=copy(InnerLengths,1,length(InnerLengths)-1);
 end else begin
  result.ArrayLength:=0;
 end;
end;

// Dimensions in source order, including brackets.
function TGUSLType.ArraySuffix:TGUSLUTF8String;
var Size_:TGUSLInt32;
begin
 result:='';
 if ArrayLength<>0 then begin
  if ArrayLength<0 then begin
   result:='[]';
  end else begin
   result:='['+IntToStr(ArrayLength)+']';
  end;
  for Size_ in InnerLengths do begin
   result:=result+'['+IntToStr(Size_)+']';
  end;
 end;
end;

// The same element type with the supplied outer and inner bounds.
function TGUSLType.WithDimensions(const aDimensions:TGUSLInt32DynamicArray):TGUSLType;
begin
 result:=self;
 if length(aDimensions)>0 then begin
  result.ArrayLength:=aDimensions[0];
  result.InnerLengths:=copy(aDimensions,1,length(aDimensions)-1);
 end;
end;

// Inferred dimensions in a declaration take their sizes from its initializer.
function TGUSLType.ResolveDimensions(const aSource:TGUSLType):TGUSLType;
var Index:TGUSLInt32;
begin
 result:=self;
 if (ArrayLength=-1) and (aSource.ArrayLength>0) then begin
  result.ArrayLength:=aSource.ArrayLength;
 end;
 result.InnerLengths:=copy(InnerLengths);
 if length(InnerLengths)=length(aSource.InnerLengths) then begin
  for Index:=0 to length(InnerLengths)-1 do begin
   if InnerLengths[Index]=-1 then begin
    result.InnerLengths[Index]:=aSource.InnerLengths[Index];
   end;
  end;
 end;
end;

// The element type after removing every array dimension.
function TGUSLType.WithoutArrays:TGUSLType;
begin
 result:=self;
 result.ArrayLength:=0;
 result.InnerLengths:=nil;
end;

function TGUSLType.InterfaceSlots:TGUSLInt32;
var Index:TGUSLInt32;
begin
 if IsStruct and (ArrayLength=0) then begin
  result:=0;
  for Index:=0 to Struct.fCount-1 do begin
   inc(result,Struct.fMembers[Index].MemberType.InterfaceSlots);
  end;
 end else begin
  result:=1;
 end;
end;

// Wide vertex attributes in OpenGL have different location counts from varyings.
function TGUSLType.InterfaceLocations(const aGLVertexInput:boolean):TGUSLInt64;
var Index:TGUSLInt32;
begin
 if ArrayLength>0 then begin
  result:=ElementType.InterfaceLocations(aGLVertexInput)*ArrayLength;
 end else if IsStruct then begin
  result:=0;
  for Index:=0 to Struct.Count-1 do begin
   inc(result,Struct[Index]^.MemberType.InterfaceLocations(aGLVertexInput));
  end;
 end else if Matrix then begin
  result:=ColumnType.InterfaceLocations(aGLVertexInput)*Size;
 end else if ((ScalarBytes=8) and (Size>2)) and not aGLVertexInput then begin
  result:=2;
 end else begin
  result:=1;
 end;
 result:=min(result,TGUSLInt64(high(TGUSLInt32))+1);
end;

// Default-block uniforms consume one location per leaf, including each array element.
function TGUSLType.UniformLocations:TGUSLInt64;
var Index:TGUSLInt32;
begin
 if ArrayLength>0 then begin
  result:=ElementType.UniformLocations*ArrayLength;
 end else if IsStruct then begin
  result:=0;
  for Index:=0 to Struct.Count-1 do begin
   inc(result,Struct[Index]^.MemberType.UniformLocations);
  end;
 end else begin
  result:=1;
 end;
 result:=min(result,TGUSLInt64(high(TGUSLInt32))+1);
end;

// Transform feedback captures every scalar component with its required alignment.
function TGUSLType.FeedbackBytes:TGUSLInt64;
var Index,Alignment:TGUSLInt32;
begin

 if ArrayLength>0 then begin
  result:=ElementType.FeedbackBytes*ArrayLength;
 end else if IsStruct then begin
  result:=0;
  for Index:=0 to Struct.Count-1 do begin
   Alignment:=Struct[Index]^.MemberType.ScalarAlignment;
   result:=((((result+Alignment)-1) div Alignment)*Alignment)+Struct[Index]^.MemberType.FeedbackBytes;
  end;
  Alignment:=ScalarAlignment;
  result:=(((result+Alignment)-1) div Alignment)*Alignment;
 end else begin
  result:=Components*ScalarBytes;
 end;

 // One byte beyond the largest representable stride is enough to report overflow.
 result:=min(result,TGUSLInt64(high(TGUSLInt32))+1);

end;

function TGUSLType.ScalarBytes:TGUSLInt32;
begin
 case Base of
  TGUSLBase.Int64_,TGUSLBase.UInt64_,TGUSLBase.BufferReference,TGUSLBase.Double_:begin
   result:=8;
  end;
  TGUSLBase.Int8,TGUSLBase.UInt8:begin
   result:=1;
  end;
  TGUSLBase.Half,TGUSLBase.Int16,TGUSLBase.UInt16:begin
   result:=2;
  end;
  else begin
   result:=4;
  end;
 end;
end;

function TGUSLType.ScalarAlignment:TGUSLInt32;
var Index:TGUSLInt32;
begin
 if IsStruct then begin
  result:=1;
  for Index:=0 to Struct.Count-1 do begin
   result:=Max(result,Struct[Index]^.MemberType.ScalarAlignment);
  end;
 end else begin
  result:=ScalarBytes;
 end;
end;

function TGUSLType.ScalarType:TGUSLType;
begin
 if Base in [TGUSLBase.Struct,TGUSLBase.BufferReference] then begin
  result:=self;
 end else begin
  result:=Make(Base);
 end;
end;

function TGUSLType.LoadedType:TGUSLType;
begin
 case Base of
  TGUSLBase.Int8,TGUSLBase.Int16:begin
   result:=Make(TGUSLBase.Int,Size);
  end;
  TGUSLBase.UInt8,TGUSLBase.UInt16:begin
   result:=Make(TGUSLBase.UInt,Size);
  end;
  else begin
   result:=self;
  end;
 end;
end;

function TGUSLType.ColumnType:TGUSLType;
begin
 if Matrix then begin
  result:=Make(Base,Rows);
 end else begin
  result:=ScalarType;
 end;
end;

// The major vector in host memory can differ from a column in a GUSL expression.
function TGUSLType.StorageVector:TGUSLType;
begin
 if Matrix and RowMajorStorage then begin
  result:=Make(Base,Size);
 end else begin
  result:=ColumnType;
 end;
end;

function TGUSLType.WithSize(const aSize:TGUSLInt32):TGUSLType;
begin
 result:=Make(Base,aSize);
end;

function TGUSLType.WithBase(const aBase:TGUSLBase):TGUSLType;
begin
 result:=self;
 result.Base:=aBase;
end;

// Compare the base type, aggregate dimensions and struct identity.
function TGUSLType.Equals(const aOther:TGUSLType):boolean;
var Index:TGUSLInt32;
begin
 result:=(((Base=aOther.Base) and (Size=aOther.Size)) and (Matrix=aOther.Matrix)) and
         ((not Matrix) or (Rows=aOther.Rows)) and
         (((Struct=aOther.Struct) and (Reference=aOther.Reference)) and (ArrayLength=aOther.ArrayLength));
 if result then begin
  result:=length(InnerLengths)=length(aOther.InnerLengths);
  if result then begin
   for Index:=0 to length(InnerLengths)-1 do begin
    if InnerLengths[Index]<>aOther.InnerLengths[Index] then begin
     result:=false;
     exit;
    end;
   end;
  end;
 end;
end;

// Return the source-level spelling of the shader type.
function TGUSLType.Name:TGUSLUTF8String;
begin
 if ArrayLength>0 then begin
  result:=WithoutArrays.Name+ArraySuffix;
  exit;
 end;

 if Matrix then begin
  result:='mat'+TGUSLUTF8String(IntToStr(Size));
  if Base=TGUSLBase.Double_ then begin
   result:='d'+result;
  end;
  if Size<>Rows then begin
   result:=result+'x'+IntToStr(Rows);
  end;
  exit;
 end;

 // Resolve the scalar base type name.
 case Base of
  TGUSLBase.Double_:begin
   if Size=1 then begin
    result:='double';
   end else begin
    result:='dvec'+IntToStr(Size);
   end;
  end;
  TGUSLBase.BufferReference:begin
   result:=Reference^.Name;
  end;
  TGUSLBase.Int64_:begin
   if Size=1 then begin
    result:='int64';
   end else begin
    result:='i64vec'+IntToStr(Size);
   end;
  end;
  TGUSLBase.UInt64_:begin
   if Size=1 then begin
    result:='uint64';
   end else begin
    result:='u64vec'+IntToStr(Size);
   end;
  end;
  TGUSLBase.Void:begin
   result:='void';
  end;
  TGUSLBase.RayQuery:begin
   result:='rayQuery';
  end;
  TGUSLBase.AccelerationStructure:begin
   result:='accelerationStructure';
  end;
  TGUSLBase.Generic:begin
   result:='T';
  end;
  TGUSLBase.Struct:begin
   result:=Struct.fName;
  end;
  TGUSLBase.Int8:begin
   result:='int8';
  end;
  TGUSLBase.UInt8:begin
   result:='uint8';
  end;
  TGUSLBase.Int16:begin
   result:='int16';
  end;
  TGUSLBase.UInt16:begin
   result:='uint16';
  end;
  TGUSLBase.UInt:begin
   if Size=1 then begin
    result:='uint';
   end else begin
    result:='uvec'+TGUSLUTF8String(IntToStr(Size));
   end;
  end;
  TGUSLBase.Half:begin
   if Size=1 then begin
    result:='half';
   end else begin
    result:='hvec'+TGUSLUTF8String(IntToStr(Size));
   end;
  end;
  TGUSLBase.Bool:begin
   if Size=1 then begin
    result:='bool';
   end else begin
    result:='bvec'+TGUSLUTF8String(IntToStr(Size));
   end;
  end;
  TGUSLBase.Int:begin
   if Size=1 then begin
    result:='int';
   end else begin
    result:='ivec'+TGUSLUTF8String(IntToStr(Size));
   end;
  end;
  else begin
   if Size=1 then begin
    result:='float';
   end else begin
    result:='vec'+TGUSLUTF8String(IntToStr(Size));
   end;
  end;
 end;

end;

function TGUSLType.Resolve(const aActual:TGUSLType):TGUSLType;
begin
 if Base=TGUSLBase.Generic then begin
  result:=aActual;
 end else begin
  result:=self;
 end;
end;

{ TGUSLStructType }

constructor TGUSLStructType.Create(const aName,aModule:TGUSLUTF8String);
begin
 inherited Create;
 fName:=aName;
 fModule:=aModule;
 fMembers:=nil;
 fCount:=0;
 fSize:=0;
 fAlignment:=1;
end;

destructor TGUSLStructType.Destroy;
begin
 fMembers:=nil;
 inherited Destroy;
end;

function TGUSLStructType.GetMember(const aIndex:TGUSLInt32):PGUSLStructMember;
begin
 result:=@fMembers[aIndex];
end;

function TGUSLStructType.RowMajorLayout(const aLayout:TGUSLBlockLayout):PGUSLStructStorageLayout;
begin
 if aLayout in [TGUSLBlockLayout.STD140..TGUSLBlockLayout.Scalar] then begin
  result:=@fRowMajorLayouts[aLayout];
 end else begin
  result:=@fRowMajorLayouts[TGUSLBlockLayout.STD430];
 end;
end;

procedure TGUSLStructType.AddMember(const aName:TGUSLUTF8String;const aType:TGUSLType);
var Member:PGUSLStructMember;
begin
 if length(fMembers)<=fCount then begin
  SetLength(fMembers,(fCount*2)+8);
 end;
 Member:=@fMembers[fCount];
 Member^.Name:=aName;
 Member^.MemberType:=aType;
 Member^.Layout.Offset:=-1;
 Member^.Offset:=0;
 inc(fCount);
end;

function TGUSLStructType.IndexOf(const aName:TGUSLUTF8String):TGUSLInt32;
var Index:TGUSLInt32;
begin
 for Index:=0 to fCount-1 do begin
  if fMembers[Index].Name=aName then begin
   result:=Index;
   exit;
  end;
 end;
 result:=-1;
end;

function TGUSLStructType.HasRuntimeArray:boolean;
begin
 result:=(fCount>0) and (fMembers[fCount-1].MemberType.ArrayLength<0);
end;

{ TGUSLOptions }

class function TGUSLOptions.Default:TGUSLOptions;
begin
 result.Version:=TGUSLSPIRVVersion.SPIRV13;
 result.GLSLVersion:=TGUSLGLSLVersion.GLSL140;
 result.GLSLCompatibility:=false;
 result.Capabilities:=[];
 result.SPIRVCapabilities:=nil;
 result.ModuleSource:=nil;
 result.DebugNames:=true;
 result.MSLArgumentBuffers:=false;
 result.ParamsAsPushConstants:=false;
 result.AutoParamPushLimit:=0;
 result.OptimizeAST:=false;
 result.OptimizeSPIRV:=false;
 result.OptimizeSPIRVSSA:=false;
 result.CodegenPath:=TGUSLCodegenPath.Direct;
end;

function GUSLVersionText(const aVersion:TGUSLSPIRVVersion):TGUSLUTF8String;
begin
 case aVersion of
  TGUSLSPIRVVersion.SPIRV10:begin
   result:='SPIR-V 1.0';
  end;
  TGUSLSPIRVVersion.SPIRV13:begin
   result:='SPIR-V 1.3';
  end;
  TGUSLSPIRVVersion.SPIRV14:begin
   result:='SPIR-V 1.4';
  end;
  TGUSLSPIRVVersion.SPIRV15:begin
   result:='SPIR-V 1.5';
  end;
  else begin
   result:='SPIR-V 1.6';
  end;
 end;
end;

function GUSLCapabilityText(const aCapability:TGUSLCapability):TGUSLUTF8String;
const FloatAtomics:array[TGUSLCapability.ShaderBufferFloat16Atomics..TGUSLCapability.ShaderImageFloat32AtomicMinMax] of shortstring=
       (
        'ShaderBufferFloat16Atomics','ShaderBufferFloat16AtomicAdd','ShaderBufferFloat16AtomicMinMax',
        'ShaderBufferFloat32Atomics','ShaderBufferFloat32AtomicAdd','ShaderBufferFloat32AtomicMinMax',
        'ShaderBufferFloat64Atomics','ShaderBufferFloat64AtomicAdd','ShaderBufferFloat64AtomicMinMax',
        'ShaderSharedFloat16Atomics','ShaderSharedFloat16AtomicAdd','ShaderSharedFloat16AtomicMinMax',
        'ShaderSharedFloat32Atomics','ShaderSharedFloat32AtomicAdd','ShaderSharedFloat32AtomicMinMax',
        'ShaderSharedFloat64Atomics','ShaderSharedFloat64AtomicAdd','ShaderSharedFloat64AtomicMinMax',
        'ShaderImageFloat32Atomics','ShaderImageFloat32AtomicAdd','ShaderImageFloat32AtomicMinMax'
       );
begin
 case aCapability of
  TGUSLCapability.ShaderBufferFloat16Atomics..TGUSLCapability.ShaderImageFloat32AtomicMinMax:begin
   result:=FloatAtomics[aCapability];
  end;
  TGUSLCapability.ShaderImageInt64Atomics:begin
   result:='ShaderImageInt64Atomics';
  end;
  TGUSLCapability.DrawParameters:begin
   result:='DrawParameters';
  end;
  TGUSLCapability.ShaderOutputLayer:begin
   result:='ShaderOutputLayer';
  end;
  TGUSLCapability.ShaderOutputViewportIndex:begin
   result:='ShaderOutputViewportIndex';
  end;
  TGUSLCapability.Geometry:begin
   result:='Geometry';
  end;
  TGUSLCapability.CullDistance:begin
   result:='CullDistance';
  end;
  TGUSLCapability.TransformFeedback:begin
   result:='TransformFeedback';
  end;
  TGUSLCapability.Int64:begin
   result:='Int64';
  end;
  TGUSLCapability.StorageBufferInt64Atomics:begin
   result:='StorageBufferInt64Atomics';
  end;
  TGUSLCapability.SharedInt64Atomics:begin
   result:='SharedInt64Atomics';
  end;
  TGUSLCapability.BufferDeviceAddress:begin
   result:='BufferDeviceAddress';
  end;
  TGUSLCapability.Multiview:begin
   result:='Multiview';
  end;
  TGUSLCapability.SampleRateShading:begin
   result:='SampleRateShading';
  end;
  TGUSLCapability.Float64:begin
   result:='Float64';
  end;
  TGUSLCapability.StorageImageMultisample:begin
   result:='StorageImageMultisample';
  end;
  TGUSLCapability.ClipDistance:begin
   result:='ClipDistance';
  end;
  TGUSLCapability.FragmentBarycentric:begin
   result:='FragmentBarycentric';
  end;
  TGUSLCapability.FragmentPixelInterlock:begin
   result:='FragmentPixelInterlock';
  end;
  TGUSLCapability.FragmentSampleInterlock:begin
   result:='FragmentSampleInterlock';
  end;
  TGUSLCapability.DemoteToHelperInvocation:begin
   result:='DemoteToHelperInvocation';
  end;
  TGUSLCapability.DescriptorIndexing:begin
   result:='DescriptorIndexing';
  end;
  TGUSLCapability.UniformBufferStandardLayout:begin
   result:='UniformBufferStandardLayout';
  end;
  TGUSLCapability.ScalarBlockLayout:begin
   result:='ScalarBlockLayout';
  end;
  TGUSLCapability.Int8:begin
   result:='Int8';
  end;
  TGUSLCapability.Int16:begin
   result:='Int16';
  end;
  TGUSLCapability.Float16:begin
   result:='Float16';
  end;
  TGUSLCapability.StorageBuffer8Bit:begin
   result:='StorageBuffer8Bit';
  end;
  TGUSLCapability.StorageBuffer16Bit:begin
   result:='StorageBuffer16Bit';
  end;
  TGUSLCapability.SubgroupBasic:begin
   result:='SubgroupBasic';
  end;
  TGUSLCapability.SubgroupArithmetic:begin
   result:='SubgroupArithmetic';
  end;
  TGUSLCapability.SubgroupShuffle:begin
   result:='SubgroupShuffle';
  end;
  TGUSLCapability.SubgroupBallot:begin
   result:='SubgroupBallot';
  end;
  TGUSLCapability.SampleMaskPostDepthCoverage:begin
   result:='SampleMaskPostDepthCoverage';
  end;
  TGUSLCapability.SubgroupVote:begin
   result:='SubgroupVote';
  end;
  TGUSLCapability.SubgroupQuad:begin
   result:='SubgroupQuad';
  end;
  TGUSLCapability.SubgroupRotate:begin
   result:='SubgroupRotate';
  end;
  TGUSLCapability.SubgroupPartitioned:begin
   result:='SubgroupPartitioned';
  end;
  TGUSLCapability.ShaderSubgroupClock:begin
   result:='ShaderSubgroupClock';
  end;
  TGUSLCapability.ShaderDeviceClock:begin
   result:='ShaderDeviceClock';
  end;
  TGUSLCapability.Maintenance8:begin
   result:='Maintenance8';
  end;
  TGUSLCapability.SubgroupShuffleRelative:begin
   result:='SubgroupShuffleRelative';
  end;
  TGUSLCapability.SubgroupClustered:begin
   result:='SubgroupClustered';
  end;
  TGUSLCapability.StorageImageReadWithoutFormat:begin
   result:='StorageImageReadWithoutFormat';
  end;
  TGUSLCapability.StorageImageWriteWithoutFormat:begin
   result:='StorageImageWriteWithoutFormat';
  end;
  TGUSLCapability.IntegerDotProduct:begin
   result:='IntegerDotProduct';
  end;
  TGUSLCapability.CooperativeMatrix:begin
   result:='CooperativeMatrix';
  end;
  TGUSLCapability.RayQuery:begin
   result:='RayQuery';
  end;
  TGUSLCapability.RayTracingPipeline:begin
   result:='RayTracingPipeline';
  end;
  TGUSLCapability.RayTraversalPrimitiveCulling:begin
   result:='RayTraversalPrimitiveCulling';
  end;
  TGUSLCapability.TaskShader:begin
   result:='TaskShader';
  end;
  TGUSLCapability.MeshShader:begin
   result:='MeshShader';
  end;
  TGUSLCapability.SIMDGroupMatrixHalf:begin
   result:='SIMDGroupMatrixHalf';
  end;
  else begin
   result:='VulkanMemoryModelDeviceScope';
  end;
 end;
end;

end.
