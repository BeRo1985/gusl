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

unit GUSL.ShaderLanguage.Checker;
{$i GUSL.inc}

// The checker of the shading language: a source and the modules it imports parsed and checked into a
// TGUSLProgram shared by the SPIR-V, Metal and OpenGL backends.
//
// What it settles beyond GLSL:
//  - Signed and unsigned 32-bit integers convert to float or double, and float converts to double.
//    These conversions preserve vector width. A scalar of the same base type can fill a vector.
//  - Vector equality yields one bool. Ordered vector comparisons and the named comparison functions yield
//    component masks, and ?: with a mask chooses each component.
//  - A generic function has a specialization for each tuple of inferred scalar or vector types.
//  - Parameters may have defaults, and arguments may name their parameter (fbm(p, octaves: 5)).
//  - Imports share types, functions, global resources and stage interfaces. Each module contributes its
//    declarations once, after its dependencies. The main source supplies the entry point.
//  - % of floats is mod; an integer divided or taken modulo by nought gives nought (the output writes that).
//  - auto takes the type of its value; a matrix is constructed and indexed by columns. In mat2(a, b, c, d), m[0] contains
//    (a, b) and m[1] contains (c, d).
//  - Descriptors use explicit coordinates or free bindings in set zero. Push constants are the members of one block
//    in their order, a spec constant has its place among them as its ID. A buffer and a shared array are only
//    indexed; a readonly buffer is not written and a writeonly one not read, not even by an atomic.
//  - int8, uint8, int16 and uint16 are the types of elements of buffers and shared arrays only.
//  - Each program has one stage entry. The stage selects the built-ins, interfaces and permitted operations.
//    Compute, task and mesh entries also specify their workgroup size.
//  - What needs a capability of the device, 8- and 16-bit types in buffers and shared arrays and the operations of
//    subgroups, is checked against the capabilities of the options; what halves need is checked by the output.
// Direct and indirect recursion are rejected. By default EGUSLError reports the first error and its source
// position. A caller that supplies a diagnostics list can also collect independent errors within function bodies.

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
     GUSL.ShaderLanguage.Parser;

type // What the built-in functions do
     TGUSLBuiltinCode=
      (
       Sin,Cos,Tan,Tanh,Asin,Acos,Atan,Atan2,Pow,Exp,Log,Exp2,Log2,Sqrt,InverseSqrt,
       Abs,Sign,Floor,Ceil,Fract,Round,RoundEven,Trunc,Mod_,Min_,Max_,Clamp,Mix,Step,SmoothStep,
       Length_,Distance,Dot,Cross,Normalize,Reflect,Refract,Radians,Degrees,
       IntAbs,IntMin,IntMax,IntClamp,
       UIntMin,UIntMax,UIntClamp,
       Any,All,Not_,
       Transpose,
       Barrier,MemoryBarrier,
       AtomicAdd,AtomicAnd,AtomicOr,AtomicXor,AtomicMax,AtomicMin,AtomicExchange,AtomicCompareExchange,
       SubgroupAdd,SubgroupMax,SubgroupMin,SubgroupShuffle,SubgroupShuffleXor,SubgroupBroadcast,SubgroupBroadcastFirst,
       FloatBitsToUInt,UIntBitsToFloat,FloatBitsToInt,IntBitsToFloat,PackHalf2x16,UnpackHalf2x16,
       Dot4I8Packed,Dot4U8Packed,CoopMatMulI8,SIMDMatMulHalf8x8,SetMeshOutputs,EmitMeshTasks,
       DFDX,DFDY,FWidth,DFDXFine,DFDYFine,FWidthFine,DFDXCoarse,DFDYCoarse,FWidthCoarse,
       FMA,IsNaN,IsInf,Inverse,Determinant,BitCount,FindLSB,FindMSB,BitReverse,BitExtract,BitInsert,
       PackSnorm4x8,PackUnorm4x8,PackSnorm2x16,PackUnorm2x16,
       UnpackSnorm4x8,UnpackUnorm4x8,UnpackSnorm2x16,UnpackUnorm2x16,
       MemoryBarrierBuffer,MemoryBarrierShared,MemoryBarrierImage,GroupMemoryBarrier,
       SubgroupElect,SubgroupBallot,SubgroupInclusiveAdd,SubgroupExclusiveAdd,SubgroupMul,SubgroupInclusiveMul,SubgroupExclusiveMul,
       Demote,IsHelperInvocation,
       Sinh,Cosh,Asinh,Acosh,Atanh,FaceForward,IntSign,MatrixCompMult,OuterProduct,PackDouble2x32,UnpackDouble2x32,Ldexp,
       SubgroupInclusiveMin,SubgroupExclusiveMin,SubgroupInclusiveMax,SubgroupExclusiveMax,
       SubgroupAnd,SubgroupInclusiveAnd,SubgroupExclusiveAnd,SubgroupOr,SubgroupInclusiveOr,SubgroupExclusiveOr,
       SubgroupXor,SubgroupInclusiveXor,SubgroupExclusiveXor,
       Modf,Frexp,UAddCarry,USubBorrow,UMulExtended,IMulExtended,BooleanMix,
       SubgroupAll,SubgroupAny,SubgroupAllEqual,
       SubgroupInverseBallot,SubgroupBallotBitExtract,SubgroupBallotBitCount,SubgroupBallotInclusiveBitCount,
       SubgroupBallotExclusiveBitCount,SubgroupBallotFindLSB,SubgroupBallotFindMSB,
       SubgroupShuffleUp,SubgroupShuffleDown,SubgroupQuadBroadcast,SubgroupQuadSwapHorizontal,SubgroupQuadSwapVertical,
       SubgroupQuadSwapDiagonal,SubgroupClusteredAdd,SubgroupClusteredMul,SubgroupClusteredMin,SubgroupClusteredMax,
       SubgroupClusteredAnd,SubgroupClusteredOr,SubgroupClusteredXor,SubgroupBarrier,SubgroupMemoryBarrier,
       SubgroupMemoryBarrierBuffer,SubgroupMemoryBarrierShared,SubgroupMemoryBarrierImage,SubgroupRotate,SubgroupClusteredRotate,
       AtomicLoad,AtomicStore,
       SubgroupPartition,SubgroupClock,DeviceClock,SubgroupClock64,DeviceClock64
      );

     // What a parameter of a built-in function takes, and what it gives: a float or a vector of floats alike for all
     // of them (Gen), a float, an int or a vector of ints alike (IntGen), an int, a uint or a vector of uints alike
     // (UIntGen), a uint, a bool, a vector of bools, a vector of 2, 3 or 4 floats, a matrix alike for all, a number or
     // a vector of numbers alike (Number), the same or bools (Value), an int or a uint element of a buffer or a shared
     // array (Atomic) and a value of its type (AtomicValue); given only: an int, a uint or a float or a vector of as
     // many as a Gen, IntGen or UIntGen has, and nothing
     TGUSLSpec=
      (
       Gen,
       Float,
       Half,
       IntGen,
       Int,
       UIntGen,
       UInt,
       Bool,
       BoolVector,
       Vec2,
       Vec3,
       Vec4,
       UVec4,
       UVec2,
       UInt64_,
       Matrix,
       Number,
       Value,
       Atomic,
       AtomicValue,
       IntFromGen,
       UIntFromGen,
       GenFromInt,
       GenFromUInt,
       BoolFromGen,
       IntFromWord,
       Void
      );

     TGUSLSpecs=array of TGUSLSpec;

     TGUSLBuiltin=record
      Name:TGUSLUTF8String;
      Code:TGUSLBuiltinCode;
      Parameters:TGUSLSpecs;
      Result:TGUSLSpec;
      FirstOutput:TGUSLInt32;
     end;

     PGUSLBuiltin=^TGUSLBuiltin;

     TGUSLBuiltinVariables=array[TGUSLBuiltinVariable] of TGUSLVariable;

     TGUSLStructTypes=array of TGUSLStructType;

     // The texture and sampler used together by one or more sample expressions.
     TGUSLSamplingPair=record
      Texture:TGUSLVariable;
      Sampler:TGUSLVariable;
     end;

     TGUSLSamplingPairs=array of TGUSLSamplingPair;

     { TGUSLProgram }

     // A checked source: the options it was checked with, its modules, the kernel, the functions it calls with their
     // callees first, the constants in their order, the structs, the buffers, push constants, spec constants and
     // shared arrays each in their order, and the values of the device it reads; the layout sets the offsets of the
     // push constants and their size
     TGUSLProgram=class
      private
       fArena:TGUSLArena;
       fOptions:TGUSLOptions;
       fModules:TGUSLModules;
       fSPIRVModes:TGUSLSPIRVSpecifiers;
       fInvariantPosition:boolean;
       fEntryPoint:TGUSLFunction;
       fStageVariables:TGUSLVariables;
       fStageRoots:TGUSLVariables;
       fAtomicCounters:TGUSLVariables;
       fUniformValues:TGUSLVariables;
       fPrecise:boolean;
       fFeedbackBuffers:TGUSLFeedbackBuffers;
       fMSLBufferLengthsIndex:TGUSLInt32;
       fPayload:TGUSLVariable;
       fRayGlobals:TGUSLVariables;
       fSPIRVGlobals:TGUSLVariables;
       fRequiredCapabilities:TGUSLUInt32DynamicArray;
       fRequiredExtensions:TGUSLUTF8StringDynamicArray;
       fRayType:TGUSLType;
       fBindingCount:TGUSLInt32;
       fBufferBindingCount:TGUSLInt32;
       fArgumentBufferCount:TGUSLInt32;
       fUsesArgumentBuffers:boolean;
       fDescriptors:TGUSLVariables;
       fSamplingPairs:TGUSLSamplingPairs;
       fSamplingPairCount:TGUSLInt32;
       fUsesRayQuery:boolean;
       fUsesPhysicalStorage:boolean;
       fUsesPrimitiveCulling:boolean;
       fFunctions:TGUSLFunctions;
       fConstants:TGUSLDeclarations;
       fStructs:TGUSLStructTypes;
       fBuffers:TGUSLVariables;
       fPushConstants:TGUSLVariables;
       fPushOffsets:TGUSLInt32DynamicArray;
       fPushSize:TGUSLInt32;
       fParamBlock:TGUSLVariable;
       fParams:TGUSLParamInfos;
       fSpecs:TGUSLVariables;
       fShareds:TGUSLVariables;
       fUsesHalfMatrix:boolean;
       fUsesCooperativeMatrix:boolean;
       fBuiltins:TGUSLBuiltinVariables;
      public
       constructor Create; reintroduce;
       destructor Destroy; override;
       property Arena:TGUSLArena read fArena write fArena;
       property Options:TGUSLOptions read fOptions write fOptions;
       property Modules:TGUSLModules read fModules write fModules;
       property SPIRVModes:TGUSLSPIRVSpecifiers read fSPIRVModes;
       property InvariantPosition:boolean read fInvariantPosition;
       property EntryPoint:TGUSLFunction read fEntryPoint write fEntryPoint;
       property Kernel:TGUSLFunction read fEntryPoint write fEntryPoint;
       property StageVariables:TGUSLVariables read fStageVariables write fStageVariables;
       property StageRoots:TGUSLVariables read fStageRoots write fStageRoots;
       property AtomicCounters:TGUSLVariables read fAtomicCounters;
       property UniformValues:TGUSLVariables read fUniformValues;
       property Precise:boolean read fPrecise;
       property FeedbackBuffers:TGUSLFeedbackBuffers read fFeedbackBuffers;
       property MSLBufferLengthsIndex:TGUSLInt32 read fMSLBufferLengthsIndex;
       property Payload:TGUSLVariable read fPayload write fPayload;
       property RayGlobals:TGUSLVariables read fRayGlobals write fRayGlobals;
       property SPIRVGlobals:TGUSLVariables read fSPIRVGlobals;
       property RequiredCapabilities:TGUSLUInt32DynamicArray read fRequiredCapabilities;
       property RequiredExtensions:TGUSLUTF8StringDynamicArray read fRequiredExtensions;
       property RayType:TGUSLType read fRayType write fRayType;
       property BindingCount:TGUSLInt32 read fBindingCount write fBindingCount;
       property Descriptors:TGUSLVariables read fDescriptors;
       property BufferBindingCount:TGUSLInt32 read fBufferBindingCount;
       property ArgumentBufferCount:TGUSLInt32 read fArgumentBufferCount;
       property UsesArgumentBuffers:boolean read fUsesArgumentBuffers;
       property SamplingPairs:TGUSLSamplingPairs read fSamplingPairs;
       property UsesRayQuery:boolean read fUsesRayQuery write fUsesRayQuery;
       property UsesPhysicalStorage:boolean read fUsesPhysicalStorage;
       property UsesPrimitiveCulling:boolean read fUsesPrimitiveCulling write fUsesPrimitiveCulling;
       property Functions:TGUSLFunctions read fFunctions write fFunctions;
       property Constants:TGUSLDeclarations read fConstants write fConstants;
       property Structs:TGUSLStructTypes read fStructs write fStructs;
       property Buffers:TGUSLVariables read fBuffers write fBuffers;
       property PushConstants:TGUSLVariables read fPushConstants write fPushConstants;
       property PushOffsets:TGUSLInt32DynamicArray read fPushOffsets write fPushOffsets;
       property PushSize:TGUSLInt32 read fPushSize write fPushSize;
       property ParamBlock:TGUSLVariable read fParamBlock;
       property Params:TGUSLParamInfos read fParams;
       property Specs:TGUSLVariables read fSpecs write fSpecs;
       property Shareds:TGUSLVariables read fShareds write fShareds;
       property UsesHalfMatrix:boolean read fUsesHalfMatrix write fUsesHalfMatrix;
       property UsesCooperativeMatrix:boolean read fUsesCooperativeMatrix;
       property Builtins:TGUSLBuiltinVariables read fBuiltins write fBuiltins;
     end;

// The built-in functions, all their forms
function GUSLBuiltinCount:TGUSLInt32;
function GUSLBuiltinAt(const aIndex:TGUSLInt32):TGUSLBuiltin;

// Whether an argument is passed by value, copied out or copied in and out.
function GUSLCallArgumentMode(const aCall:TGUSLCall;const aIndex:TGUSLInt32):TGUSLParameterMode;

// How the source calls a value of the device
function GUSLBuiltinVariableName(const aBuiltin:TGUSLBuiltinVariable):TGUSLUTF8String;

// aSource checked by aOptions, the modules it imports read through their module source; raises EGUSLError at
// the first fault
function GUSLCheck(const aSource:TGUSLUTF8String;const aOptions:TGUSLOptions;const aTarget:TGUSLTarget=TGUSLTarget.SPIRV;
                   const aDiagnostics:TGUSLDiagnostics=nil):TGUSLProgram;

// The components a member names, -1 for none of them: x y z w, r g b a or s t p q, not mixed
function GUSLSwizzleIndex(const aCharacter:AnsiChar;out aSet:TGUSLInt32):TGUSLInt32;

implementation

uses GUSL.ShaderLanguage.Layout;

type TGUSLBuiltinTable=array of TGUSLBuiltin;

// Made once when the unit is loaded, unchanged after
var Builtins:TGUSLBuiltinTable=nil;
    CountBuiltins:TGUSLInt32=0;

// Register a built-in shader function and its signature.
procedure AddBuiltin(const aName:TGUSLUTF8String;const aCode:TGUSLBuiltinCode;const aParameters:array of TGUSLSpec;const aResult:TGUSLSpec;
                     const aFirstOutput:TGUSLInt32=-1);
var Index:TGUSLInt32;
    Builtin:PGUSLBuiltin;
begin

 if length(Builtins)<=CountBuiltins then begin
  SetLength(Builtins,(CountBuiltins*2)+16);
 end;

 Builtin:=@Builtins[CountBuiltins];
 inc(CountBuiltins);
 Builtin^.Name:=aName;
 Builtin^.Code:=aCode;
 Builtin^.FirstOutput:=aFirstOutput;
 SetLength(Builtin^.Parameters,length(aParameters));

 for Index:=0 to length(aParameters)-1 do begin
  Builtin^.Parameters[Index]:=aParameters[Index];
 end;

 Builtin^.Result:=aResult;

end;

// Register the built-in shader functions and their argument types.
procedure MakeBuiltins;
begin

 if CountBuiltins>0 then begin
  exit;
 end;

 // The functions of GLSL, abs, min, max and clamp also for ints
 AddBuiltin('sin',TGUSLBuiltinCode.Sin,[TGUSLSpec.Gen],TGUSLSpec.Gen);
 AddBuiltin('dFdx',TGUSLBuiltinCode.DFDX,[TGUSLSpec.Gen],TGUSLSpec.Gen);
 AddBuiltin('dFdxFine',TGUSLBuiltinCode.DFDXFine,[TGUSLSpec.Gen],TGUSLSpec.Gen);
 AddBuiltin('dFdyFine',TGUSLBuiltinCode.DFDYFine,[TGUSLSpec.Gen],TGUSLSpec.Gen);
 AddBuiltin('fwidthFine',TGUSLBuiltinCode.FWidthFine,[TGUSLSpec.Gen],TGUSLSpec.Gen);
 AddBuiltin('dFdxCoarse',TGUSLBuiltinCode.DFDXCoarse,[TGUSLSpec.Gen],TGUSLSpec.Gen);
 AddBuiltin('dFdyCoarse',TGUSLBuiltinCode.DFDYCoarse,[TGUSLSpec.Gen],TGUSLSpec.Gen);
 AddBuiltin('fwidthCoarse',TGUSLBuiltinCode.FWidthCoarse,[TGUSLSpec.Gen],TGUSLSpec.Gen);
 AddBuiltin('dFdy',TGUSLBuiltinCode.DFDY,[TGUSLSpec.Gen],TGUSLSpec.Gen);
 AddBuiltin('fwidth',TGUSLBuiltinCode.FWidth,[TGUSLSpec.Gen],TGUSLSpec.Gen);
 AddBuiltin('cos',TGUSLBuiltinCode.Cos,[TGUSLSpec.Gen],TGUSLSpec.Gen);
 AddBuiltin('tan',TGUSLBuiltinCode.Tan,[TGUSLSpec.Gen],TGUSLSpec.Gen);
 AddBuiltin('tanh',TGUSLBuiltinCode.Tanh,[TGUSLSpec.Gen],TGUSLSpec.Gen);
 AddBuiltin('asin',TGUSLBuiltinCode.Asin,[TGUSLSpec.Gen],TGUSLSpec.Gen);
 AddBuiltin('acos',TGUSLBuiltinCode.Acos,[TGUSLSpec.Gen],TGUSLSpec.Gen);
 AddBuiltin('atan',TGUSLBuiltinCode.Atan,[TGUSLSpec.Gen],TGUSLSpec.Gen);
 AddBuiltin('atan',TGUSLBuiltinCode.Atan2,[TGUSLSpec.Gen,TGUSLSpec.Gen],TGUSLSpec.Gen);
 AddBuiltin('pow',TGUSLBuiltinCode.Pow,[TGUSLSpec.Gen,TGUSLSpec.Gen],TGUSLSpec.Gen);
 AddBuiltin('exp',TGUSLBuiltinCode.Exp,[TGUSLSpec.Gen],TGUSLSpec.Gen);
 AddBuiltin('log',TGUSLBuiltinCode.Log,[TGUSLSpec.Gen],TGUSLSpec.Gen);
 AddBuiltin('exp2',TGUSLBuiltinCode.Exp2,[TGUSLSpec.Gen],TGUSLSpec.Gen);
 AddBuiltin('log2',TGUSLBuiltinCode.Log2,[TGUSLSpec.Gen],TGUSLSpec.Gen);
 AddBuiltin('sqrt',TGUSLBuiltinCode.Sqrt,[TGUSLSpec.Gen],TGUSLSpec.Gen);
 AddBuiltin('inversesqrt',TGUSLBuiltinCode.InverseSqrt,[TGUSLSpec.Gen],TGUSLSpec.Gen);
 AddBuiltin('abs',TGUSLBuiltinCode.Abs,[TGUSLSpec.Gen],TGUSLSpec.Gen);
 AddBuiltin('abs',TGUSLBuiltinCode.IntAbs,[TGUSLSpec.IntGen],TGUSLSpec.IntGen);
 AddBuiltin('sign',TGUSLBuiltinCode.Sign,[TGUSLSpec.Gen],TGUSLSpec.Gen);
 AddBuiltin('floor',TGUSLBuiltinCode.Floor,[TGUSLSpec.Gen],TGUSLSpec.Gen);
 AddBuiltin('ceil',TGUSLBuiltinCode.Ceil,[TGUSLSpec.Gen],TGUSLSpec.Gen);
 AddBuiltin('fract',TGUSLBuiltinCode.Fract,[TGUSLSpec.Gen],TGUSLSpec.Gen);
 AddBuiltin('round',TGUSLBuiltinCode.Round,[TGUSLSpec.Gen],TGUSLSpec.Gen);
 AddBuiltin('roundEven',TGUSLBuiltinCode.RoundEven,[TGUSLSpec.Gen],TGUSLSpec.Gen);
 AddBuiltin('trunc',TGUSLBuiltinCode.Trunc,[TGUSLSpec.Gen],TGUSLSpec.Gen);
 AddBuiltin('mod',TGUSLBuiltinCode.Mod_,[TGUSLSpec.Gen,TGUSLSpec.Gen],TGUSLSpec.Gen);
 AddBuiltin('min',TGUSLBuiltinCode.Min_,[TGUSLSpec.Gen,TGUSLSpec.Gen],TGUSLSpec.Gen);
 AddBuiltin('min',TGUSLBuiltinCode.IntMin,[TGUSLSpec.IntGen,TGUSLSpec.IntGen],TGUSLSpec.IntGen);
 AddBuiltin('max',TGUSLBuiltinCode.Max_,[TGUSLSpec.Gen,TGUSLSpec.Gen],TGUSLSpec.Gen);
 AddBuiltin('max',TGUSLBuiltinCode.IntMax,[TGUSLSpec.IntGen,TGUSLSpec.IntGen],TGUSLSpec.IntGen);
 AddBuiltin('clamp',TGUSLBuiltinCode.Clamp,[TGUSLSpec.Gen,TGUSLSpec.Gen,TGUSLSpec.Gen],TGUSLSpec.Gen);
 AddBuiltin('clamp',TGUSLBuiltinCode.IntClamp,[TGUSLSpec.IntGen,TGUSLSpec.IntGen,TGUSLSpec.IntGen],TGUSLSpec.IntGen);
 AddBuiltin('mix',TGUSLBuiltinCode.Mix,[TGUSLSpec.Gen,TGUSLSpec.Gen,TGUSLSpec.Gen],TGUSLSpec.Gen);
 AddBuiltin('mix',TGUSLBuiltinCode.BooleanMix,[TGUSLSpec.Value,TGUSLSpec.Value,TGUSLSpec.Bool],TGUSLSpec.Value);
 AddBuiltin('step',TGUSLBuiltinCode.Step,[TGUSLSpec.Gen,TGUSLSpec.Gen],TGUSLSpec.Gen);
 AddBuiltin('smoothstep',TGUSLBuiltinCode.SmoothStep,[TGUSLSpec.Gen,TGUSLSpec.Gen,TGUSLSpec.Gen],TGUSLSpec.Gen);
 AddBuiltin('length',TGUSLBuiltinCode.Length_,[TGUSLSpec.Gen],TGUSLSpec.Float);
 AddBuiltin('distance',TGUSLBuiltinCode.Distance,[TGUSLSpec.Gen,TGUSLSpec.Gen],TGUSLSpec.Float);
 AddBuiltin('dot',TGUSLBuiltinCode.Dot,[TGUSLSpec.Gen,TGUSLSpec.Gen],TGUSLSpec.Float);
 AddBuiltin('cross',TGUSLBuiltinCode.Cross,[TGUSLSpec.Vec3,TGUSLSpec.Vec3],TGUSLSpec.Vec3);
 AddBuiltin('normalize',TGUSLBuiltinCode.Normalize,[TGUSLSpec.Gen],TGUSLSpec.Gen);
 AddBuiltin('reflect',TGUSLBuiltinCode.Reflect,[TGUSLSpec.Gen,TGUSLSpec.Gen],TGUSLSpec.Gen);
 AddBuiltin('refract',TGUSLBuiltinCode.Refract,[TGUSLSpec.Gen,TGUSLSpec.Gen,TGUSLSpec.Float],TGUSLSpec.Gen);
 AddBuiltin('radians',TGUSLBuiltinCode.Radians,[TGUSLSpec.Gen],TGUSLSpec.Gen);
 AddBuiltin('degrees',TGUSLBuiltinCode.Degrees,[TGUSLSpec.Gen],TGUSLSpec.Gen);
 AddBuiltin('any',TGUSLBuiltinCode.Any,[TGUSLSpec.BoolVector],TGUSLSpec.Bool);
 AddBuiltin('all',TGUSLBuiltinCode.All,[TGUSLSpec.BoolVector],TGUSLSpec.Bool);
 AddBuiltin('not',TGUSLBuiltinCode.Not_,[TGUSLSpec.BoolVector],TGUSLSpec.BoolVector);
 AddBuiltin('transpose',TGUSLBuiltinCode.Transpose,[TGUSLSpec.Matrix],TGUSLSpec.Matrix);
 AddBuiltin('inverse',TGUSLBuiltinCode.Inverse,[TGUSLSpec.Matrix],TGUSLSpec.Matrix);
 AddBuiltin('determinant',TGUSLBuiltinCode.Determinant,[TGUSLSpec.Matrix],TGUSLSpec.Float);
 AddBuiltin('fma',TGUSLBuiltinCode.FMA,[TGUSLSpec.Gen,TGUSLSpec.Gen,TGUSLSpec.Gen],TGUSLSpec.Gen);
 AddBuiltin('isnan',TGUSLBuiltinCode.IsNaN,[TGUSLSpec.Gen],TGUSLSpec.BoolFromGen);
 AddBuiltin('isinf',TGUSLBuiltinCode.IsInf,[TGUSLSpec.Gen],TGUSLSpec.BoolFromGen);
 AddBuiltin('sinh',TGUSLBuiltinCode.Sinh,[TGUSLSpec.Gen],TGUSLSpec.Gen);
 AddBuiltin('cosh',TGUSLBuiltinCode.Cosh,[TGUSLSpec.Gen],TGUSLSpec.Gen);
 AddBuiltin('asinh',TGUSLBuiltinCode.Asinh,[TGUSLSpec.Gen],TGUSLSpec.Gen);
 AddBuiltin('acosh',TGUSLBuiltinCode.Acosh,[TGUSLSpec.Gen],TGUSLSpec.Gen);
 AddBuiltin('atanh',TGUSLBuiltinCode.Atanh,[TGUSLSpec.Gen],TGUSLSpec.Gen);
 AddBuiltin('faceforward',TGUSLBuiltinCode.FaceForward,[TGUSLSpec.Gen,TGUSLSpec.Gen,TGUSLSpec.Gen],TGUSLSpec.Gen);
 AddBuiltin('sign',TGUSLBuiltinCode.IntSign,[TGUSLSpec.IntGen],TGUSLSpec.IntGen);
 AddBuiltin('matrixCompMult',TGUSLBuiltinCode.MatrixCompMult,[TGUSLSpec.Matrix,TGUSLSpec.Matrix],TGUSLSpec.Matrix);
 AddBuiltin('outerProduct',TGUSLBuiltinCode.OuterProduct,[TGUSLSpec.Gen,TGUSLSpec.Gen],TGUSLSpec.Matrix);
 AddBuiltin('packDouble2x32',TGUSLBuiltinCode.PackDouble2x32,[TGUSLSpec.UIntGen],TGUSLSpec.Float);
 AddBuiltin('unpackDouble2x32',TGUSLBuiltinCode.UnpackDouble2x32,[TGUSLSpec.Float],TGUSLSpec.UIntFromGen);
 AddBuiltin('ldexp',TGUSLBuiltinCode.Ldexp,[TGUSLSpec.Gen,TGUSLSpec.IntGen],TGUSLSpec.Gen);
 AddBuiltin('modf',TGUSLBuiltinCode.Modf,[TGUSLSpec.Gen,TGUSLSpec.Gen],TGUSLSpec.Gen,1);
 AddBuiltin('frexp',TGUSLBuiltinCode.Frexp,[TGUSLSpec.Gen,TGUSLSpec.IntGen],TGUSLSpec.Gen,1);
 AddBuiltin('uaddCarry',TGUSLBuiltinCode.UAddCarry,[TGUSLSpec.UIntGen,TGUSLSpec.UIntGen,TGUSLSpec.UIntGen],TGUSLSpec.UIntGen,2);
 AddBuiltin('usubBorrow',TGUSLBuiltinCode.USubBorrow,[TGUSLSpec.UIntGen,TGUSLSpec.UIntGen,TGUSLSpec.UIntGen],TGUSLSpec.UIntGen,2);
 AddBuiltin('umulExtended',TGUSLBuiltinCode.UMulExtended,[TGUSLSpec.UIntGen,TGUSLSpec.UIntGen,TGUSLSpec.UIntGen,TGUSLSpec.UIntGen],TGUSLSpec.Void,2);
 AddBuiltin('imulExtended',TGUSLBuiltinCode.IMulExtended,[TGUSLSpec.IntGen,TGUSLSpec.IntGen,TGUSLSpec.IntGen,TGUSLSpec.IntGen],TGUSLSpec.Void,2);

 // Queries return signed indices or counts for both signed and unsigned words.
 AddBuiltin('bitCount',TGUSLBuiltinCode.BitCount,[TGUSLSpec.IntGen],TGUSLSpec.IntFromWord);
 AddBuiltin('bitCount',TGUSLBuiltinCode.BitCount,[TGUSLSpec.UIntGen],TGUSLSpec.IntFromWord);
 AddBuiltin('findLSB',TGUSLBuiltinCode.FindLSB,[TGUSLSpec.IntGen],TGUSLSpec.IntFromWord);
 AddBuiltin('findLSB',TGUSLBuiltinCode.FindLSB,[TGUSLSpec.UIntGen],TGUSLSpec.IntFromWord);
 AddBuiltin('findMSB',TGUSLBuiltinCode.FindMSB,[TGUSLSpec.IntGen],TGUSLSpec.IntFromWord);
 AddBuiltin('findMSB',TGUSLBuiltinCode.FindMSB,[TGUSLSpec.UIntGen],TGUSLSpec.IntFromWord);
 AddBuiltin('bitfieldReverse',TGUSLBuiltinCode.BitReverse,[TGUSLSpec.IntGen],TGUSLSpec.IntGen);
 AddBuiltin('bitfieldReverse',TGUSLBuiltinCode.BitReverse,[TGUSLSpec.UIntGen],TGUSLSpec.UIntGen);
 AddBuiltin('bitfieldExtract',TGUSLBuiltinCode.BitExtract,[TGUSLSpec.IntGen,TGUSLSpec.Int,TGUSLSpec.Int],TGUSLSpec.IntGen);
 AddBuiltin('bitfieldExtract',TGUSLBuiltinCode.BitExtract,[TGUSLSpec.UIntGen,TGUSLSpec.Int,TGUSLSpec.Int],TGUSLSpec.UIntGen);
 AddBuiltin('bitfieldInsert',TGUSLBuiltinCode.BitInsert,[TGUSLSpec.IntGen,TGUSLSpec.IntGen,TGUSLSpec.Int,TGUSLSpec.Int],TGUSLSpec.IntGen);
 AddBuiltin('bitfieldInsert',TGUSLBuiltinCode.BitInsert,[TGUSLSpec.UIntGen,TGUSLSpec.UIntGen,TGUSLSpec.Int,TGUSLSpec.Int],TGUSLSpec.UIntGen);

 AddBuiltin('packSnorm4x8',TGUSLBuiltinCode.PackSnorm4x8,[TGUSLSpec.Vec4],TGUSLSpec.UInt);
 AddBuiltin('packUnorm4x8',TGUSLBuiltinCode.PackUnorm4x8,[TGUSLSpec.Vec4],TGUSLSpec.UInt);
 AddBuiltin('packSnorm2x16',TGUSLBuiltinCode.PackSnorm2x16,[TGUSLSpec.Vec2],TGUSLSpec.UInt);
 AddBuiltin('packUnorm2x16',TGUSLBuiltinCode.PackUnorm2x16,[TGUSLSpec.Vec2],TGUSLSpec.UInt);
 AddBuiltin('unpackSnorm4x8',TGUSLBuiltinCode.UnpackSnorm4x8,[TGUSLSpec.UInt],TGUSLSpec.Vec4);
 AddBuiltin('unpackUnorm4x8',TGUSLBuiltinCode.UnpackUnorm4x8,[TGUSLSpec.UInt],TGUSLSpec.Vec4);
 AddBuiltin('unpackSnorm2x16',TGUSLBuiltinCode.UnpackSnorm2x16,[TGUSLSpec.UInt],TGUSLSpec.Vec2);
 AddBuiltin('unpackUnorm2x16',TGUSLBuiltinCode.UnpackUnorm2x16,[TGUSLSpec.UInt],TGUSLSpec.Vec2);
 AddBuiltin('memoryBarrierBuffer',TGUSLBuiltinCode.MemoryBarrierBuffer,[],TGUSLSpec.Void);
 AddBuiltin('memoryBarrierShared',TGUSLBuiltinCode.MemoryBarrierShared,[],TGUSLSpec.Void);
 AddBuiltin('memoryBarrierImage',TGUSLBuiltinCode.MemoryBarrierImage,[],TGUSLSpec.Void);
 AddBuiltin('groupMemoryBarrier',TGUSLBuiltinCode.GroupMemoryBarrier,[],TGUSLSpec.Void);

 // min, max and clamp of uints
 AddBuiltin('min',TGUSLBuiltinCode.UIntMin,[TGUSLSpec.UIntGen,TGUSLSpec.UIntGen],TGUSLSpec.UIntGen);
 AddBuiltin('max',TGUSLBuiltinCode.UIntMax,[TGUSLSpec.UIntGen,TGUSLSpec.UIntGen],TGUSLSpec.UIntGen);
 AddBuiltin('clamp',TGUSLBuiltinCode.UIntClamp,[TGUSLSpec.UIntGen,TGUSLSpec.UIntGen,TGUSLSpec.UIntGen],TGUSLSpec.UIntGen);

 // The barriers of a workgroup: barrier() waits for all its invocations and makes what they wrote to shared arrays and
 // buffers visible to each other, memoryBarrier() only orders the writes of one invocation
 AddBuiltin('barrier',TGUSLBuiltinCode.Barrier,[],TGUSLSpec.Void);
 AddBuiltin('memoryBarrier',TGUSLBuiltinCode.MemoryBarrier,[],TGUSLSpec.Void);

 // Atomic operations on an int or a uint element of a buffer or a shared array, each giving the value before
 AddBuiltin('atomicAdd',TGUSLBuiltinCode.AtomicAdd,[TGUSLSpec.Atomic,TGUSLSpec.AtomicValue],TGUSLSpec.AtomicValue);
 AddBuiltin('atomicLoad',TGUSLBuiltinCode.AtomicLoad,[TGUSLSpec.Atomic],TGUSLSpec.AtomicValue);
 AddBuiltin('atomicStore',TGUSLBuiltinCode.AtomicStore,[TGUSLSpec.Atomic,TGUSLSpec.AtomicValue],TGUSLSpec.Void);
 AddBuiltin('atomicAnd',TGUSLBuiltinCode.AtomicAnd,[TGUSLSpec.Atomic,TGUSLSpec.AtomicValue],TGUSLSpec.AtomicValue);
 AddBuiltin('atomicOr',TGUSLBuiltinCode.AtomicOr,[TGUSLSpec.Atomic,TGUSLSpec.AtomicValue],TGUSLSpec.AtomicValue);
 AddBuiltin('atomicXor',TGUSLBuiltinCode.AtomicXor,[TGUSLSpec.Atomic,TGUSLSpec.AtomicValue],TGUSLSpec.AtomicValue);
 AddBuiltin('atomicMax',TGUSLBuiltinCode.AtomicMax,[TGUSLSpec.Atomic,TGUSLSpec.AtomicValue],TGUSLSpec.AtomicValue);
 AddBuiltin('atomicMin',TGUSLBuiltinCode.AtomicMin,[TGUSLSpec.Atomic,TGUSLSpec.AtomicValue],TGUSLSpec.AtomicValue);
 AddBuiltin('atomicExchange',TGUSLBuiltinCode.AtomicExchange,[TGUSLSpec.Atomic,TGUSLSpec.AtomicValue],TGUSLSpec.AtomicValue);
 AddBuiltin('atomicCompareExchange',TGUSLBuiltinCode.AtomicCompareExchange,[TGUSLSpec.Atomic,TGUSLSpec.AtomicValue,TGUSLSpec.AtomicValue],
            TGUSLSpec.AtomicValue);
 AddBuiltin('atomicCompSwap',TGUSLBuiltinCode.AtomicCompareExchange,[TGUSLSpec.Atomic,TGUSLSpec.AtomicValue,TGUSLSpec.AtomicValue],
            TGUSLSpec.AtomicValue);

 // The operations of a subgroup: its sum, maximum and minimum, the value of another invocation by its index, by the
 // index of this one xor a mask, of one and of the first active one
 AddBuiltin('subgroupAdd',TGUSLBuiltinCode.SubgroupAdd,[TGUSLSpec.Number],TGUSLSpec.Number);
 AddBuiltin('subgroupMax',TGUSLBuiltinCode.SubgroupMax,[TGUSLSpec.Number],TGUSLSpec.Number);
 AddBuiltin('subgroupMin',TGUSLBuiltinCode.SubgroupMin,[TGUSLSpec.Number],TGUSLSpec.Number);
 AddBuiltin('subgroupShuffle',TGUSLBuiltinCode.SubgroupShuffle,[TGUSLSpec.Value,TGUSLSpec.UInt],TGUSLSpec.Value);
 AddBuiltin('subgroupShuffleXor',TGUSLBuiltinCode.SubgroupShuffleXor,[TGUSLSpec.Value,TGUSLSpec.UInt],TGUSLSpec.Value);
 AddBuiltin('subgroupBroadcast',TGUSLBuiltinCode.SubgroupBroadcast,[TGUSLSpec.Value,TGUSLSpec.UInt],TGUSLSpec.Value);
 AddBuiltin('subgroupBroadcastFirst',TGUSLBuiltinCode.SubgroupBroadcastFirst,[TGUSLSpec.Value],TGUSLSpec.Value);
 AddBuiltin('subgroupElect',TGUSLBuiltinCode.SubgroupElect,[],TGUSLSpec.Bool);
 AddBuiltin('demote',TGUSLBuiltinCode.Demote,[],TGUSLSpec.Void);
 AddBuiltin('isHelperInvocation',TGUSLBuiltinCode.IsHelperInvocation,[],TGUSLSpec.Bool);
 AddBuiltin('subgroupBallot',TGUSLBuiltinCode.SubgroupBallot,[TGUSLSpec.Bool],TGUSLSpec.UVec4);
 AddBuiltin('subgroupAll',TGUSLBuiltinCode.SubgroupAll,[TGUSLSpec.Bool],TGUSLSpec.Bool);
 AddBuiltin('subgroupAny',TGUSLBuiltinCode.SubgroupAny,[TGUSLSpec.Bool],TGUSLSpec.Bool);
 AddBuiltin('subgroupAllEqual',TGUSLBuiltinCode.SubgroupAllEqual,[TGUSLSpec.Value],TGUSLSpec.Bool);
 AddBuiltin('subgroupInverseBallot',TGUSLBuiltinCode.SubgroupInverseBallot,[TGUSLSpec.UVec4],TGUSLSpec.Bool);
 AddBuiltin('subgroupBallotBitExtract',TGUSLBuiltinCode.SubgroupBallotBitExtract,[TGUSLSpec.UVec4,TGUSLSpec.UInt],TGUSLSpec.Bool);
 AddBuiltin('subgroupBallotBitCount',TGUSLBuiltinCode.SubgroupBallotBitCount,[TGUSLSpec.UVec4],TGUSLSpec.UInt);
 AddBuiltin('subgroupBallotInclusiveBitCount',TGUSLBuiltinCode.SubgroupBallotInclusiveBitCount,[TGUSLSpec.UVec4],TGUSLSpec.UInt);
 AddBuiltin('subgroupBallotExclusiveBitCount',TGUSLBuiltinCode.SubgroupBallotExclusiveBitCount,[TGUSLSpec.UVec4],TGUSLSpec.UInt);
 AddBuiltin('subgroupBallotFindLSB',TGUSLBuiltinCode.SubgroupBallotFindLSB,[TGUSLSpec.UVec4],TGUSLSpec.UInt);
 AddBuiltin('subgroupBallotFindMSB',TGUSLBuiltinCode.SubgroupBallotFindMSB,[TGUSLSpec.UVec4],TGUSLSpec.UInt);
 AddBuiltin('subgroupShuffleUp',TGUSLBuiltinCode.SubgroupShuffleUp,[TGUSLSpec.Value,TGUSLSpec.UInt],TGUSLSpec.Value);
 AddBuiltin('subgroupShuffleDown',TGUSLBuiltinCode.SubgroupShuffleDown,[TGUSLSpec.Value,TGUSLSpec.UInt],TGUSLSpec.Value);
 AddBuiltin('subgroupQuadBroadcast',TGUSLBuiltinCode.SubgroupQuadBroadcast,[TGUSLSpec.Value,TGUSLSpec.UInt],TGUSLSpec.Value);
 AddBuiltin('subgroupQuadSwapHorizontal',TGUSLBuiltinCode.SubgroupQuadSwapHorizontal,[TGUSLSpec.Value],TGUSLSpec.Value);
 AddBuiltin('subgroupQuadSwapVertical',TGUSLBuiltinCode.SubgroupQuadSwapVertical,[TGUSLSpec.Value],TGUSLSpec.Value);
 AddBuiltin('subgroupQuadSwapDiagonal',TGUSLBuiltinCode.SubgroupQuadSwapDiagonal,[TGUSLSpec.Value],TGUSLSpec.Value);
 AddBuiltin('subgroupClusteredAdd',TGUSLBuiltinCode.SubgroupClusteredAdd,[TGUSLSpec.Number,TGUSLSpec.UInt],TGUSLSpec.Number);
 AddBuiltin('subgroupClusteredMul',TGUSLBuiltinCode.SubgroupClusteredMul,[TGUSLSpec.Number,TGUSLSpec.UInt],TGUSLSpec.Number);
 AddBuiltin('subgroupClusteredMin',TGUSLBuiltinCode.SubgroupClusteredMin,[TGUSLSpec.Number,TGUSLSpec.UInt],TGUSLSpec.Number);
 AddBuiltin('subgroupClusteredMax',TGUSLBuiltinCode.SubgroupClusteredMax,[TGUSLSpec.Number,TGUSLSpec.UInt],TGUSLSpec.Number);
 AddBuiltin('subgroupClusteredAnd',TGUSLBuiltinCode.SubgroupClusteredAnd,[TGUSLSpec.Value,TGUSLSpec.UInt],TGUSLSpec.Value);
 AddBuiltin('subgroupClusteredOr',TGUSLBuiltinCode.SubgroupClusteredOr,[TGUSLSpec.Value,TGUSLSpec.UInt],TGUSLSpec.Value);
 AddBuiltin('subgroupClusteredXor',TGUSLBuiltinCode.SubgroupClusteredXor,[TGUSLSpec.Value,TGUSLSpec.UInt],TGUSLSpec.Value);
 AddBuiltin('subgroupBarrier',TGUSLBuiltinCode.SubgroupBarrier,[],TGUSLSpec.Void);
 AddBuiltin('subgroupMemoryBarrier',TGUSLBuiltinCode.SubgroupMemoryBarrier,[],TGUSLSpec.Void);
 AddBuiltin('subgroupMemoryBarrierBuffer',TGUSLBuiltinCode.SubgroupMemoryBarrierBuffer,[],TGUSLSpec.Void);
 AddBuiltin('subgroupMemoryBarrierShared',TGUSLBuiltinCode.SubgroupMemoryBarrierShared,[],TGUSLSpec.Void);
 AddBuiltin('subgroupMemoryBarrierImage',TGUSLBuiltinCode.SubgroupMemoryBarrierImage,[],TGUSLSpec.Void);
 AddBuiltin('subgroupRotate',TGUSLBuiltinCode.SubgroupRotate,[TGUSLSpec.Value,TGUSLSpec.UInt],TGUSLSpec.Value);
 AddBuiltin('subgroupClusteredRotate',TGUSLBuiltinCode.SubgroupClusteredRotate,[TGUSLSpec.Value,TGUSLSpec.UInt,TGUSLSpec.UInt],TGUSLSpec.Value);
 AddBuiltin('subgroupPartition',TGUSLBuiltinCode.SubgroupPartition,[TGUSLSpec.Value],TGUSLSpec.UVec4);
 AddBuiltin('subgroupClock',TGUSLBuiltinCode.SubgroupClock,[],TGUSLSpec.UVec2);
 AddBuiltin('deviceClock',TGUSLBuiltinCode.DeviceClock,[],TGUSLSpec.UVec2);
 AddBuiltin('subgroupClock64',TGUSLBuiltinCode.SubgroupClock64,[],TGUSLSpec.UInt64_);
 AddBuiltin('deviceClock64',TGUSLBuiltinCode.DeviceClock64,[],TGUSLSpec.UInt64_);
 AddBuiltin('subgroupInclusiveAdd',TGUSLBuiltinCode.SubgroupInclusiveAdd,[TGUSLSpec.Number],TGUSLSpec.Number);
 AddBuiltin('subgroupExclusiveAdd',TGUSLBuiltinCode.SubgroupExclusiveAdd,[TGUSLSpec.Number],TGUSLSpec.Number);
 AddBuiltin('subgroupMul',TGUSLBuiltinCode.SubgroupMul,[TGUSLSpec.Number],TGUSLSpec.Number);
 AddBuiltin('subgroupInclusiveMul',TGUSLBuiltinCode.SubgroupInclusiveMul,[TGUSLSpec.Number],TGUSLSpec.Number);
 AddBuiltin('subgroupExclusiveMul',TGUSLBuiltinCode.SubgroupExclusiveMul,[TGUSLSpec.Number],TGUSLSpec.Number);
 AddBuiltin('subgroupInclusiveMin',TGUSLBuiltinCode.SubgroupInclusiveMin,[TGUSLSpec.Number],TGUSLSpec.Number);
 AddBuiltin('subgroupExclusiveMin',TGUSLBuiltinCode.SubgroupExclusiveMin,[TGUSLSpec.Number],TGUSLSpec.Number);
 AddBuiltin('subgroupInclusiveMax',TGUSLBuiltinCode.SubgroupInclusiveMax,[TGUSLSpec.Number],TGUSLSpec.Number);
 AddBuiltin('subgroupExclusiveMax',TGUSLBuiltinCode.SubgroupExclusiveMax,[TGUSLSpec.Number],TGUSLSpec.Number);
 AddBuiltin('subgroupAnd',TGUSLBuiltinCode.SubgroupAnd,[TGUSLSpec.Number],TGUSLSpec.Number);
 AddBuiltin('subgroupInclusiveAnd',TGUSLBuiltinCode.SubgroupInclusiveAnd,[TGUSLSpec.Number],TGUSLSpec.Number);
 AddBuiltin('subgroupExclusiveAnd',TGUSLBuiltinCode.SubgroupExclusiveAnd,[TGUSLSpec.Number],TGUSLSpec.Number);
 AddBuiltin('subgroupOr',TGUSLBuiltinCode.SubgroupOr,[TGUSLSpec.Number],TGUSLSpec.Number);
 AddBuiltin('subgroupInclusiveOr',TGUSLBuiltinCode.SubgroupInclusiveOr,[TGUSLSpec.Number],TGUSLSpec.Number);
 AddBuiltin('subgroupExclusiveOr',TGUSLBuiltinCode.SubgroupExclusiveOr,[TGUSLSpec.Number],TGUSLSpec.Number);
 AddBuiltin('subgroupXor',TGUSLBuiltinCode.SubgroupXor,[TGUSLSpec.Number],TGUSLSpec.Number);
 AddBuiltin('subgroupInclusiveXor',TGUSLBuiltinCode.SubgroupInclusiveXor,[TGUSLSpec.Number],TGUSLSpec.Number);
 AddBuiltin('subgroupExclusiveXor',TGUSLBuiltinCode.SubgroupExclusiveXor,[TGUSLSpec.Number],TGUSLSpec.Number);

 // The bits of floats as integers and back, two halves packed into a uint and back
 AddBuiltin('floatBitsToUint',TGUSLBuiltinCode.FloatBitsToUInt,[TGUSLSpec.Gen],TGUSLSpec.UIntFromGen);
 AddBuiltin('floatBitsToInt',TGUSLBuiltinCode.FloatBitsToInt,[TGUSLSpec.Gen],TGUSLSpec.IntFromGen);
 AddBuiltin('uintBitsToFloat',TGUSLBuiltinCode.UIntBitsToFloat,[TGUSLSpec.UIntGen],TGUSLSpec.GenFromUInt);
 AddBuiltin('intBitsToFloat',TGUSLBuiltinCode.IntBitsToFloat,[TGUSLSpec.IntGen],TGUSLSpec.GenFromInt);
 AddBuiltin('packHalf2x16',TGUSLBuiltinCode.PackHalf2x16,[TGUSLSpec.Vec2],TGUSLSpec.UInt);
 AddBuiltin('unpackHalf2x16',TGUSLBuiltinCode.UnpackHalf2x16,[TGUSLSpec.UInt],TGUSLSpec.Vec2);

 // The dot products of four signed or unsigned bytes packed into two uints
 AddBuiltin('dot4I8Packed',TGUSLBuiltinCode.Dot4I8Packed,[TGUSLSpec.UInt,TGUSLSpec.UInt],TGUSLSpec.Int);
 AddBuiltin('dot4U8Packed',TGUSLBuiltinCode.Dot4U8Packed,[TGUSLSpec.UInt,TGUSLSpec.UInt],TGUSLSpec.UInt);
 AddBuiltin('coopMatMulI8',TGUSLBuiltinCode.CoopMatMulI8,
            [TGUSLSpec.Int,TGUSLSpec.Int,TGUSLSpec.Int,TGUSLSpec.UInt,TGUSLSpec.UInt,TGUSLSpec.UInt],
            TGUSLSpec.Void);
 AddBuiltin('coopMatMulI8',TGUSLBuiltinCode.CoopMatMulI8,
            [TGUSLSpec.UInt,TGUSLSpec.UInt,TGUSLSpec.Int,TGUSLSpec.UInt,TGUSLSpec.UInt,TGUSLSpec.UInt],
            TGUSLSpec.Void);
 AddBuiltin('simdMatMulHalf8x8',TGUSLBuiltinCode.SIMDMatMulHalf8x8,
            [TGUSLSpec.Half,TGUSLSpec.Half,TGUSLSpec.Float,TGUSLSpec.UInt],TGUSLSpec.Void);
 AddBuiltin('setMeshOutputs',TGUSLBuiltinCode.SetMeshOutputs,[TGUSLSpec.UInt,TGUSLSpec.UInt],TGUSLSpec.Void);
 AddBuiltin('emitMeshTasks',TGUSLBuiltinCode.EmitMeshTasks,[TGUSLSpec.UInt,TGUSLSpec.UInt,TGUSLSpec.UInt],TGUSLSpec.Void);
 SetLength(Builtins,CountBuiltins);

end;

function GUSLBuiltinCount:TGUSLInt32;
begin
 MakeBuiltins;
 result:=CountBuiltins;
end;

function GUSLBuiltinAt(const aIndex:TGUSLInt32):TGUSLBuiltin;
begin
 MakeBuiltins;
 result:=Builtins[aIndex];
end;

function GUSLCallArgumentMode(const aCall:TGUSLCall;const aIndex:TGUSLInt32):TGUSLParameterMode;
var FirstOutput:TGUSLInt32;
begin
 result:=TGUSLParameterMode.Input;
 if aCall.Kind=TGUSLCallKind.Function_ then begin
  result:=aCall.Callee.Parameters[aIndex].Mode;
 end else if aCall.Kind=TGUSLCallKind.Builtin then begin
  FirstOutput:=Builtins[aCall.Builtin].FirstOutput;
  if (FirstOutput>=0) and (aIndex>=FirstOutput) then begin
   result:=TGUSLParameterMode.Output;
  end;
 end;
end;

function GUSLSwizzleIndex(const aCharacter:AnsiChar;out aSet:TGUSLInt32):TGUSLInt32;
begin
 aSet:=-1;
 result:=-1;
 case aCharacter of
  'x':begin
   aSet:=0;
   result:=0;
  end;
  'y':begin
   aSet:=0;
   result:=1;
  end;
  'z':begin
   aSet:=0;
   result:=2;
  end;
  'w':begin
   aSet:=0;
   result:=3;
  end;
  'r':begin
   aSet:=1;
   result:=0;
  end;
  'g':begin
   aSet:=1;
   result:=1;
  end;
  'b':begin
   aSet:=1;
   result:=2;
  end;
  'a':begin
   aSet:=1;
   result:=3;
  end;
  's':begin
   aSet:=2;
   result:=0;
  end;
  't':begin
   aSet:=2;
   result:=1;
  end;
  'p':begin
   aSet:=2;
   result:=2;
  end;
  'q':begin
   aSet:=2;
   result:=3;
  end;
  else begin
  end;
 end;
end;

function GUSLBuiltinVariableName(const aBuiltin:TGUSLBuiltinVariable):TGUSLUTF8String;
begin
 case aBuiltin of
  TGUSLBuiltinVariable.GlobalID:begin
   result:='globalID';
  end;
  TGUSLBuiltinVariable.LocalID:begin
   result:='localID';
  end;
  TGUSLBuiltinVariable.GroupID:begin
   result:='groupID';
  end;
  TGUSLBuiltinVariable.GroupCount:begin
   result:='groupCount';
  end;
  TGUSLBuiltinVariable.LocalIndex:begin
   result:='localIndex';
  end;
  TGUSLBuiltinVariable.SubgroupSize:begin
   result:='subgroupSize';
  end;
  TGUSLBuiltinVariable.SubgroupInvocation:begin
   result:='subgroupInvocation';
  end;
  TGUSLBuiltinVariable.SubgroupID:begin
   result:='subgroupID';
  end;
  TGUSLBuiltinVariable.VertexIndex:begin
   result:='vertexIndex';
  end;
  TGUSLBuiltinVariable.InstanceIndex:begin
   result:='instanceIndex';
  end;
  TGUSLBuiltinVariable.FragCoord:begin
   result:='fragCoord';
  end;
  TGUSLBuiltinVariable.FrontFacing:begin
   result:='frontFacing';
  end;
  TGUSLBuiltinVariable.SampleID:begin
   result:='sampleID';
  end;
  TGUSLBuiltinVariable.SamplePosition:begin
   result:='samplePosition';
  end;
  TGUSLBuiltinVariable.HelperInvocation:begin
   result:='helperInvocation';
  end;
  TGUSLBuiltinVariable.ViewIndex:begin
   result:='viewIndex';
  end;
  TGUSLBuiltinVariable.FragDepth:begin
   result:='fragDepth';
  end;
  TGUSLBuiltinVariable.PointSize:begin
   result:='pointSize';
  end;
  TGUSLBuiltinVariable.ClipDistance:begin
   result:='clipDistance';
  end;
  TGUSLBuiltinVariable.SampleMaskIn:begin
   result:='sampleMaskIn';
  end;
  TGUSLBuiltinVariable.SampleMask:begin
   result:='sampleMask';
  end;
  TGUSLBuiltinVariable.BaryCoord:begin
   result:='baryCoord';
  end;
  TGUSLBuiltinVariable.BaryCoordNoPersp:begin
   result:='baryCoordNoPersp';
  end;
  TGUSLBuiltinVariable.BaseVertex:begin
   result:='baseVertex';
  end;
  TGUSLBuiltinVariable.BaseInstance:begin
   result:='baseInstance';
  end;
  TGUSLBuiltinVariable.DrawID:begin
   result:='drawID';
  end;
  TGUSLBuiltinVariable.PointCoord:begin
   result:='pointCoord';
  end;
  TGUSLBuiltinVariable.PrimitiveID:begin
   result:='primitiveID';
  end;
  TGUSLBuiltinVariable.Layer:begin
   result:='layer';
  end;
  TGUSLBuiltinVariable.ViewportIndex:begin
   result:='viewportIndex';
  end;
  TGUSLBuiltinVariable.NumSamples:begin
   result:='numSamples';
  end;
  TGUSLBuiltinVariable.WorkgroupSize:begin
   result:='workgroupSize';
  end;
  TGUSLBuiltinVariable.CullDistance:begin
   result:='cullDistance';
  end;
  else begin
   result:='subgroupCount';
  end;
 end;
end;

{ TGUSLProgram }

// Create the syntax arena and initialize the checked program's declarations.
constructor TGUSLProgram.Create;
var Builtin:TGUSLBuiltinVariable;
begin

 inherited Create;
 fArena:=TGUSLArena.Create;
 fOptions:=TGUSLOptions.Default;
 fMSLBufferLengthsIndex:=-1;
 fModules:=nil;
 fEntryPoint:=nil;
 fFunctions:=nil;
 fConstants:=nil;
 fStructs:=nil;
 fBuffers:=nil;
 fPushConstants:=nil;
 fPushOffsets:=nil;
 fPushSize:=0;
 fSpecs:=nil;
 fShareds:=nil;
 fUsesHalfMatrix:=false;

 for Builtin:=Low(TGUSLBuiltinVariable) to High(TGUSLBuiltinVariable) do begin
  fBuiltins[Builtin]:=nil;
 end;

end;

destructor TGUSLProgram.Destroy;
begin
 FreeAndNil(fArena);
 inherited Destroy;
end;

// Resolves names declared in a shader block and its enclosing scopes.
type { TGUSLScope }

     TGUSLScope=class
      private
       fNames:TStringList;
       fParent:TGUSLScope;
      public
       constructor Create(const aParent:TGUSLScope); reintroduce;
       destructor Destroy; override;
       function Find(const aName:TGUSLUTF8String):TGUSLVariable;
       function FindHere(const aName:TGUSLUTF8String):TGUSLVariable;
       procedure Add(const aVariable:TGUSLVariable);
       property Parent:TGUSLScope read fParent;
     end;

     TGUSLArgumentTargets=array of TGUSLType;

     // Resolves shader types, declarations, specializations and control flow.
     { TGUSLChecker }

     TGUSLChecker=class
      private
       fProgram:TGUSLProgram;
       fModuleCount:TGUSLInt32;
       fDependencyModules:TGUSLModules;
       fDependencyCount:TGUSLInt32;
       fGlobalDeclarations:TGUSLGlobalDeclarations;
       fParamPushVariables:TGUSLVariables;
       fFunctionCount:TGUSLInt32;
       fOptions:TGUSLOptions;
       fTarget:TGUSLTarget;
       fGlobals:TGUSLScope;
       fScope:TGUSLScope;
       fFunctions:TStringList;
       fStructs:TStringList;
       fCurrent:TGUSLFunction;
       fGenericType:TGUSLType;
       fDiagnostics:TGUSLDiagnostics;
       fLoopDepth:TGUSLInt32;
       fSwitchDepth:TGUSLInt32;
       fModule:TGUSLUTF8String;
       // Whether the expression checked now is written to, not read: the target of = and what it stands in
       fWriting:boolean;
       fStatementExpression:TGUSLExpression;
       procedure Fail(const aNode:TGUSLNode;const aMessage:string);
       // A fault of a whole expression, at the place it begins
       class function StartOf(const aExpression:TGUSLExpression):TGUSLPosition; static;
       procedure FailAtStart(const aExpression:TGUSLExpression;const aMessage:string);
       class function CallHasEffect(const aCall:TGUSLCall):boolean; static;
       class function WritesExternal(const aTarget:TGUSLExpression):boolean; static;
       class function HasEffect(const aExpression:TGUSLExpression):boolean; static;
       procedure LoadModule(const aName:TGUSLUTF8String;const aSource:TGUSLUTF8String;const aPosition:TGUSLPosition;const aFrom:TGUSLUTF8String);
       function TypeOfName(const aNode:TGUSLNode;const aName:TGUSLUTF8String):TGUSLType;
       // A type a value can have: no type of the elements of buffers only
       function ValueTypeOfName(const aNode:TGUSLNode;const aName,aWhat:TGUSLUTF8String):TGUSLType;
       function NewNode(const aNode:TGUSLNode;const aAt:TGUSLNode):TGUSLNode;
       // A capability of the device for aWhat, at aNode
       procedure Require(const aNode:TGUSLNode;const aCapability:TGUSLCapability;const aWhat:string);
       procedure RequireRegistry(const aNode:TGUSLNode;const aName,aCapabilities,aExtensions:TGUSLUTF8String;
                                 const aVersion:TGUSLInt32);
       procedure CheckSpecifier(const aNode:TGUSLNode;const aSpec:TGUSLSPIRVSpecifier;const aType:boolean=false);
       // The variable an index or a member stands in, nil for none
       class function RootVariable(const aExpression:TGUSLExpression):TGUSLVariable; static;
       // Conversions the language makes by itself
       class function IsIntLiteral(const aExpression:TGUSLExpression):boolean; static;
       class function IsFloatLiteral(const aExpression:TGUSLExpression):boolean; static;
       class function IsUIntLiteral(const aExpression:TGUSLExpression):boolean; static;
       class function LiteralValue(const aExpression:TGUSLExpression):TGUSLDouble; static;
       function FoldLiteral(const aExpression:TGUSLExpression):TGUSLExpression;
       function ConversionCost(const aExpression:TGUSLExpression;const aTarget:TGUSLType):TGUSLInt32;
       function ConvertTo(const aExpression:TGUSLExpression;const aTarget:TGUSLType;const aWhat:string):TGUSLExpression;
       function CommonType(const aLeft,aRight:TGUSLExpression;out aType:TGUSLType):boolean;
       // Checking
       procedure CheckStructs;
       procedure CheckPrototypes;
       procedure AddGLSLState;
       procedure CheckAddressProfile(const aNode:TGUSLNode);
       procedure CheckAddressElement(const aNode:TGUSLNode;const aType:TGUSLType);
       procedure CheckAddressConversion(const aNode:TGUSLNode;const aType:TGUSLType);
       procedure CheckAddressCall(const aCall:TGUSLCall);
       procedure CheckGlobals;
       procedure PrepareParams;
       procedure CollectModuleGlobals;
       procedure CheckParamDefaults;
       procedure ResolveFeedbackBuffers;
       procedure CheckEntryPoint;
       procedure CheckMeshOutputOrder;
       procedure CheckConstants;
       procedure CheckFunction(const aFunction:TGUSLFunction);
       procedure CheckInstructionSignature(const aFunction:TGUSLFunction);
       procedure CheckInstructionCall(const aCall:TGUSLCall;const aInstruction:TGUSLInt32;const aScope:TGUSLInt32=-1);
       function Instance(const aGeneric:TGUSLFunction;const aActual:TGUSLTypes;const aArguments:TGUSLExpressions):TGUSLFunction;
       procedure CheckStatement(const aStatement:TGUSLStatement);
       procedure CheckDeclaration(const aDeclaration:TGUSLDeclaration;const aScope:TGUSLScope);
       function CheckInitializer(const aValue:TGUSLExpression;const aType:TGUSLType):TGUSLExpression;
       function Returns(const aStatement:TGUSLStatement):boolean;
       function CheckExpression(const aExpression:TGUSLExpression;const aIndexBase:boolean=false;const aOpaqueArgument:boolean=false;
                                const aBlockBase:boolean=false;const aAllowIncompleteArray:boolean=false):TGUSLExpression;
       function CheckCondition(const aExpression:TGUSLExpression;const aWhat:string):TGUSLExpression;
       function CheckBinary(const aBinary:TGUSLBinary):TGUSLExpression;
       function CheckUnary(const aUnary:TGUSLUnary):TGUSLExpression;
       function CheckConditional(const aConditional:TGUSLConditional):TGUSLExpression;
       function CheckAssignment(const aAssignment:TGUSLAssignment):TGUSLExpression;
       function CheckMember(const aMember:TGUSLMember):TGUSLExpression;
       function ExpandBlockMember(const aName:TGUSLNameExpression;const aVariable:TGUSLVariable):TGUSLMember;
       function CheckIndex(const aIndex:TGUSLIndex):TGUSLExpression;
       function CheckBlockIndices(const aIndex:TGUSLIndex;const aLengthQuery:boolean):TGUSLInt32;
       procedure CheckRayCall(const aCall:TGUSLCall;const aOp:TGUSLRayOperation);
       procedure CheckSample(const aCall:TGUSLCall);
       procedure RegisterSampler(const aCall:TGUSLCall;const aTexture,aSampler:TGUSLVariable);
       function CheckCompatibilityTexture(const aCall:TGUSLCall):boolean;
       function ResourceOperand(const aExpression:TGUSLExpression):TGUSLVariable;
       function CheckResource(var aExpression:TGUSLExpression):TGUSLVariable;
       procedure CheckImage(const aCall:TGUSLCall);
       function CheckCall(const aCall:TGUSLCall):TGUSLExpression;
       function CheckCounterCall(const aCall:TGUSLCall):boolean;
       function CheckArrayLength(const aCall:TGUSLCall):TGUSLExpression;
       function CheckInterpolation(const aCall:TGUSLCall):TGUSLExpression;
       function CheckConstruct(const aCall:TGUSLCall;const aType:TGUSLType):TGUSLExpression;
       function MatchBuiltin(const aBuiltin:TGUSLBuiltin;const aArguments:TGUSLExpressions;out aTargets:TGUSLArgumentTargets;out aResult:TGUSLType):TGUSLInt32;
       function MatchFunction(const aFunction:TGUSLFunction;const aCall:TGUSLCall;out aArguments:TGUSLExpressions;
                              out aTargets:TGUSLArgumentTargets;out aActual:TGUSLTypes):TGUSLInt32;
       // The target of an atomic operation: an int or a uint element of a buffer or a shared array that can be written
       procedure CheckAtomicTarget(const aCall:TGUSLCall;const aTarget:TGUSLExpression);
       procedure CheckFloatAtomic(const aCall:TGUSLCall;const aType:TGUSLType;const aStorage:TGUSLVariableKind);
       procedure CheckCooperativeMatrix(const aCall:TGUSLCall);
       procedure CheckHalfMatrix(const aCall:TGUSLCall);
      public
       constructor Create(const aOptions:TGUSLOptions;const aTarget:TGUSLTarget); reintroduce;
       destructor Destroy; override;
       function Check(const aSource:TGUSLUTF8String):TGUSLProgram;
     end;

{ TGUSLScope }

constructor TGUSLScope.Create(const aParent:TGUSLScope);
begin
 inherited Create;
 fParent:=aParent;
 fNames:=TStringList.Create;
 fNames.CaseSensitive:=true;
 fNames.Sorted:=true;
 fNames.Duplicates:=dupError;
end;

destructor TGUSLScope.Destroy;
begin
 FreeAndNil(fNames);
 inherited Destroy;
end;

function TGUSLScope.FindHere(const aName:TGUSLUTF8String):TGUSLVariable;
var Index:TGUSLInt32;
begin
 if fNames.Find(String(aName),Index) then begin
  result:=TGUSLVariable(fNames.Objects[Index]);
 end else begin
  result:=nil;
 end;
end;

// Look up the name in this scope and then its enclosing scopes.
function TGUSLScope.Find(const aName:TGUSLUTF8String):TGUSLVariable;
var Scope:TGUSLScope;
begin

 Scope:=self;

 while assigned(Scope) do begin

  result:=Scope.FindHere(aName);

  if assigned(result) then begin
   if result.VariableType.IsVoid then begin
    result.RaiseInitializerError;
   end;
   exit;
  end;

  Scope:=Scope.fParent;

 end;

 result:=nil;

end;

procedure TGUSLScope.Add(const aVariable:TGUSLVariable);
begin
 fNames.AddObject(String(aVariable.Name),aVariable);
end;

{ TGUSLChecker }

constructor TGUSLChecker.Create(const aOptions:TGUSLOptions;const aTarget:TGUSLTarget);
begin
 inherited Create;
 MakeBuiltins;
 fOptions:=aOptions;
 fTarget:=aTarget;
 fProgram:=nil;
 fGlobals:=TGUSLScope.Create(nil);
 fScope:=fGlobals;
 fFunctions:=TStringList.Create;
 fFunctions.CaseSensitive:=true;
 fStructs:=TStringList.Create;
 fStructs.CaseSensitive:=true;
 fCurrent:=nil;
 fGenericType:=TGUSLType.VoidType;
 fLoopDepth:=0;
 fModule:='';
 fWriting:=false;
end;

destructor TGUSLChecker.Destroy;
begin
 while assigned(fScope) and (fScope<>fGlobals) do begin
  fScope:=fScope.fParent;
 end;
 FreeAndNil(fGlobals);
 FreeAndNil(fFunctions);
 FreeAndNil(fStructs);
 inherited Destroy;
end;

procedure TGUSLChecker.Fail(const aNode:TGUSLNode;const aMessage:string);
begin
 if assigned(aNode) then begin
  raise EGUSLError.CreateAt(aNode.Position,aMessage,aNode.Module);
 end else begin
  raise EGUSLError.CreateAt(TGUSLPosition.Create(1,1),aMessage,fModule);
 end;
end;

// Its leftmost part: a binary, a member, an index, a conditional, an assignment and an operation after its operand
// begin with what stands at their left, not where their operator stands
class function TGUSLChecker.StartOf(const aExpression:TGUSLExpression):TGUSLPosition;
var Expression:TGUSLExpression;
begin

 Expression:=aExpression;

 while assigned(Expression) do begin
  if Expression is TGUSLBinary then begin
   Expression:=TGUSLBinary(Expression).Left;
  end else if Expression is TGUSLMember then begin
   Expression:=TGUSLMember(Expression).Target;
  end else if Expression is TGUSLIndex then begin
   Expression:=TGUSLIndex(Expression).Target;
  end else if Expression is TGUSLConditional then begin
   Expression:=TGUSLConditional(Expression).Condition;
  end else if Expression is TGUSLAssignment then begin
   Expression:=TGUSLAssignment(Expression).Target;
  end else if (Expression is TGUSLUnary) and
              (TGUSLUnary(Expression).Operator_ in [TGUSLUnaryOperator.PostIncrement,TGUSLUnaryOperator.PostDecrement]) then begin
   Expression:=TGUSLUnary(Expression).Operand;
  end else if Expression is TGUSLConvert then begin
   Expression:=TGUSLConvert(Expression).Value;
  end else begin
   break;
  end;
 end;

 if assigned(Expression) then begin
  result:=Expression.Position;
 end else begin
  result:=aExpression.Position;
 end;

end;

// A call can modify invocation or device state even if it has no output parameter.
class function TGUSLChecker.CallHasEffect(const aCall:TGUSLCall):boolean;
begin
 case aCall.Kind of
  TGUSLCallKind.SPIRVInstruction:begin
   result:=GUSLInstruction(aCall.Builtin).Signature in [TGUSLInstructionSignature.Clock,TGUSLInstructionSignature.Registry];
  end;
  TGUSLCallKind.Function_:begin
   result:=aCall.Callee.HasExternalEffects or (aCall.Callee.SubroutineKind=TGUSLSubroutineKind.Uniform_);
  end;
  TGUSLCallKind.Builtin:begin
   result:=Builtins[aCall.Builtin].Code in [TGUSLBuiltinCode.Barrier..TGUSLBuiltinCode.AtomicCompareExchange,
                                            TGUSLBuiltinCode.MemoryBarrierBuffer..TGUSLBuiltinCode.GroupMemoryBarrier,
                                            TGUSLBuiltinCode.SubgroupBarrier..TGUSLBuiltinCode.SubgroupMemoryBarrierImage,
                                            TGUSLBuiltinCode.AtomicLoad,TGUSLBuiltinCode.AtomicStore,
                                            TGUSLBuiltinCode.CoopMatMulI8..TGUSLBuiltinCode.EmitMeshTasks,TGUSLBuiltinCode.Demote];
  end;
  TGUSLCallKind.AtomicCounter:begin
   result:=aCall.Name<>'atomicCounter';
  end;
  TGUSLCallKind.RayOperation:begin
   result:=TGUSLRayOperation(aCall.Builtin)<=TGUSLRayOperation.Terminate;
  end;
  else begin
   result:=aCall.Kind in [TGUSLCallKind.AddressStore,TGUSLCallKind.ImageStore,TGUSLCallKind.ImageAtomic];
  end;
 end;
end;

// A write to module or resource storage is visible outside the current function.
class function TGUSLChecker.WritesExternal(const aTarget:TGUSLExpression):boolean;
var Variable:TGUSLVariable;
begin
 Variable:=RootVariable(aTarget);
 result:=((not assigned(Variable)) or Variable.ModuleVariable) or
         not (Variable.Kind in [TGUSLVariableKind.Local,TGUSLVariableKind.Parameter,TGUSLVariableKind.Constant]);
end;

// Include transitive calls and both the destination and operands of a write.
class function TGUSLChecker.HasEffect(const aExpression:TGUSLExpression):boolean;
var Index:TGUSLInt32;
begin

 result:=false;

 if not assigned(aExpression) then begin
  exit;
 end;

 if aExpression is TGUSLAssignment then begin
  result:=true;
 end else if aExpression is TGUSLUnary then begin
  result:=(TGUSLUnary(aExpression).Operator_ in [TGUSLUnaryOperator.PreIncrement,TGUSLUnaryOperator.PreDecrement,
                                                    TGUSLUnaryOperator.PostIncrement,TGUSLUnaryOperator.PostDecrement]) or
          HasEffect(TGUSLUnary(aExpression).Operand);
 end else if aExpression is TGUSLBinary then begin
  result:=HasEffect(TGUSLBinary(aExpression).Left) or HasEffect(TGUSLBinary(aExpression).Right);
 end else if aExpression is TGUSLConditional then begin
  result:=(HasEffect(TGUSLConditional(aExpression).Condition) or HasEffect(TGUSLConditional(aExpression).IfTrue)) or
          HasEffect(TGUSLConditional(aExpression).IfFalse);
 end else if aExpression is TGUSLCall then begin
  if CallHasEffect(TGUSLCall(aExpression)) then begin
   result:=true;
   exit;
  end;
  for Index:=0 to length(TGUSLCall(aExpression).Arguments)-1 do begin
   if (GUSLCallArgumentMode(TGUSLCall(aExpression),Index)<>TGUSLParameterMode.Input) or
      HasEffect(TGUSLCall(aExpression).Arguments[Index]) then begin
    result:=true;
    exit;
   end;
  end;
 end else if aExpression is TGUSLMember then begin
  result:=HasEffect(TGUSLMember(aExpression).Target);
 end else if aExpression is TGUSLIndex then begin
  result:=HasEffect(TGUSLIndex(aExpression).Target) or HasEffect(TGUSLIndex(aExpression).Index);
 end else if aExpression is TGUSLConvert then begin
  result:=HasEffect(TGUSLConvert(aExpression).Value);
 end;

end;

procedure TGUSLChecker.FailAtStart(const aExpression:TGUSLExpression;const aMessage:string);
begin
 if assigned(aExpression) then begin
  raise EGUSLError.CreateAt(StartOf(aExpression),aMessage,aExpression.Module);
 end else begin
  Fail(nil,aMessage);
 end;
end;

function TGUSLChecker.NewNode(const aNode:TGUSLNode;const aAt:TGUSLNode):TGUSLNode;
begin
 fProgram.fArena.Own(aNode);
 aNode.Position:=aAt.Position;
 aNode.Module:=aAt.Module;
 result:=aNode;
end;

// A module and those it imports, each once; its functions known by their names from then on
procedure TGUSLChecker.LoadModule(const aName:TGUSLUTF8String;const aSource:TGUSLUTF8String;const aPosition:TGUSLPosition;const aFrom:TGUSLUTF8String);
var Module:TGUSLModule;
    Index:TGUSLInt32;
    Source:TGUSLUTF8String;
    Found:boolean;

 procedure CheckSubroutineLocation(const aFunction:TGUSLFunction);
 var Previous:TGUSLFunction;
     FunctionIndex:TGUSLInt32;
     Limit,PreviousLimit:TGUSLInt64;
 begin
  if aFunction.SubroutineLocation<0 then begin
   exit;
  end;
  Limit:=TGUSLInt64(aFunction.SubroutineLocation)+Max(1,aFunction.SubroutineCount);
 if Limit>(TGUSLInt64(high(TGUSLInt32))+1) then begin
   Fail(aFunction,'The subroutine location range exceeds the supported integer range');
  end;
  for FunctionIndex:=0 to fFunctions.Count-1 do begin
   Previous:=TGUSLFunction(fFunctions.Objects[FunctionIndex]);
   if (Previous.SubroutineKind=aFunction.SubroutineKind) and (Previous.SubroutineLocation>=0) then begin
    PreviousLimit:=TGUSLInt64(Previous.SubroutineLocation)+Max(1,Previous.SubroutineCount);
    if (aFunction.SubroutineLocation<PreviousLimit) and (Previous.SubroutineLocation<Limit) then begin
     Fail(aFunction,'Overlapping subroutine indices or uniform locations');
    end;
   end;
  end;
 end;
begin

 for Index:=0 to fModuleCount-1 do begin
  if fProgram.fModules[Index].Name=aName then begin
   exit;
  end;
 end;

 // Resolve an imported source once, even when several modules depend on it.
 if aName='' then begin
  Source:=aSource;
 end else begin
  Found:=assigned(fOptions.ModuleSource) and fOptions.ModuleSource(aName,Source);
  if not Found then begin
   raise EGUSLError.CreateAt(aPosition,'There is no module "'+string(aName)+'"',aFrom);
  end;
 end;

 Module:=GUSLParse(Source,aName,fProgram.fArena,fDiagnostics);
 fProgram.fPrecise:=fProgram.fPrecise or Module.Precise;
 if assigned(fDiagnostics) then begin
  fDiagnostics.RaiseFirst;
 end;

 if length(fProgram.fModules)<=fModuleCount then begin
  SetLength(fProgram.fModules,(fModuleCount*2)+16);
 end;

 fProgram.fModules[fModuleCount]:=Module;
 inc(fModuleCount);

 // Check function declarations before loading imported modules.
 for Index:=0 to length(Module.Functions)-1 do begin
  if Module.Functions[Index].Prototype then begin
   if (Module.Functions[Index].Stage<>TGUSLStage.None) or (Module.Functions[Index].SubroutineKind<>TGUSLSubroutineKind.None) then begin
    Fail(Module.Functions[Index],'A stage entry or subroutine implementation requires a body');
   end;
   continue;
  end;
  if Module.Functions[Index].SubroutineKind<>TGUSLSubroutineKind.None then begin
   CheckSubroutineLocation(Module.Functions[Index]);
   if fTarget<>TGUSLTarget.GLSL then begin
    Fail(Module.Functions[Index],'Shader subroutines require the OpenGL backend');
   end;
   if fFunctions.IndexOf(string(Module.Functions[Index].Name))>=0 then begin
    Fail(Module.Functions[Index],'A subroutine name must be unique');
   end;
  end;
  if Module.Functions[Index].Stage<>TGUSLStage.None then begin
   if length(aName)>0 then begin
    if Module.Functions[Index].IsKernel then begin
     Fail(Module.Functions[Index],'A module of the library has no kernel');
    end;
    Fail(Module.Functions[Index],'A library module cannot declare an entry point');
   end;
   if assigned(fProgram.fEntryPoint) then begin
    if Module.Functions[Index].IsKernel and fProgram.fEntryPoint.IsKernel then begin
     Fail(Module.Functions[Index],'A program has one kernel, "'+String(fProgram.fEntryPoint.Name)+'" is the first');
    end;
    Fail(Module.Functions[Index],'A source module has only one entry point');
   end;
   fProgram.fEntryPoint:=Module.Functions[Index];
  end;

  fFunctions.AddObject(String(Module.Functions[Index].Name),Module.Functions[Index]);
 end;

 for Index:=0 to length(Module.Imports)-1 do begin
  LoadModule(Module.Imports[Index],'',Module.ImportPositions[Index],aName);
 end;

 // Each module contributes its declarations once, after its dependencies.
 if fDependencyCount=length(fDependencyModules) then begin
  SetLength(fDependencyModules,(fDependencyCount*2)+16);
 end;
 fDependencyModules[fDependencyCount]:=Module;
 inc(fDependencyCount);

end;

// Resolve a built-in type or a declared struct by name.
function TGUSLChecker.TypeOfName(const aNode:TGUSLNode;const aName:TGUSLUTF8String):TGUSLType;
var Index:TGUSLInt32;
begin

 if assigned(fCurrent) then begin
  Index:=fCurrent.GenericIndex(aName);
  if (Index>=0) and (Index<length(fCurrent.ActualTypes)) then begin
   result:=fCurrent.ActualTypes[Index];
   exit;
  end;
 end;

 if not TGUSLType.Parse(aName,result) then begin

  Index:=fStructs.IndexOf(String(aName));

  if Index<0 then begin
   Fail(aNode,'"'+String(aName)+'" is no type');
  end;

  if fStructs.Objects[Index] is TGUSLBufferReferenceDeclaration then begin
   result:=TGUSLType.Make(TGUSLBase.BufferReference);
   result.Reference:=TGUSLBufferReferenceDeclaration(fStructs.Objects[Index]).Description;
  end else begin
   result:=TGUSLType.MakeStruct(TGUSLStructType(fStructs.Objects[Index]));
   if result.Struct.HasNativeType then begin
    result:=result.Struct.NativeType;
   end;
  end;

 end;

 if result.Base=TGUSLBase.Generic then begin
  if fGenericType.IsVoid then begin
   Fail(aNode,'T is a type only in a generic function');
  end;

  result:=fGenericType;
 end;
 if result.Base in [TGUSLBase.Int64_,TGUSLBase.UInt64_] then begin
  Require(aNode,TGUSLCapability.Int64,'64-bit integers');
 end else if result.Base=TGUSLBase.Double_ then begin
  Require(aNode,TGUSLCapability.Float64,'64-bit floating point');
  if fTarget=TGUSLTarget.Metal then begin
   Fail(aNode,'Metal has no native 64-bit floating-point type');
  end;
 end;

end;

// Resolve a type name in the current generic specialization.
function TGUSLChecker.ValueTypeOfName(const aNode:TGUSLNode;const aName,aWhat:TGUSLUTF8String):TGUSLType;
begin
 result:=TypeOfName(aNode,aName);
 if result.IsStruct and result.Struct.InterfaceBlock then begin
  Fail(aNode,'An interface block is accessed through its instance');
 end;
 if result.IsStorageOnly then begin
  Fail(aNode,String(aWhat)+' cannot be of the type '+String(result.Name)+', which is a type of the elements of buffers and shared arrays only');
 end;
end;

// Record the capability required by the operation or report its absence.
procedure TGUSLChecker.Require(const aNode:TGUSLNode;const aCapability:TGUSLCapability;const aWhat:string);
begin
 if not (aCapability in fOptions.Capabilities) then begin
  Fail(aNode,aWhat+' needs the capability '+String(GUSLCapabilityText(aCapability))+', which the device has not');
 end;
end;

procedure TGUSLChecker.RequireRegistry(const aNode:TGUSLNode;const aName,aCapabilities,aExtensions:TGUSLUTF8String;
                                       const aVersion:TGUSLInt32);
var Alternatives,Name,Extensions,Selected:TGUSLUTF8String;
    Index,Count:TGUSLInt32;
    Code:TGUSLUInt32;

 procedure AddExtension(const aExtension:TGUSLUTF8String);
 var Existing:TGUSLUTF8String;
     Slot:TGUSLInt32;
 begin
  for Existing in fProgram.fRequiredExtensions do begin
   if Existing=aExtension then begin
    exit;
   end;
  end;
  Slot:=length(fProgram.fRequiredExtensions);
  SetLength(fProgram.fRequiredExtensions,Slot+1);
  fProgram.fRequiredExtensions[Slot]:=aExtension;
 end;

begin

 if fTarget<>TGUSLTarget.SPIRV then begin
  Fail(aNode,string(aName)+' requires the Vulkan SPIR-V backend');
 end;
 Alternatives:=aCapabilities;
 Selected:='';
 while Alternatives<>'' do begin
  Name:=GUSLRegistryNext(Alternatives);
  Index:=GUSLRegistryOperand('Capability',Name);
  if (Index>=0) and GUSLHasSPIRVCapability(fOptions,Index) then begin
   Count:=length(fProgram.fRequiredCapabilities);
   for Code in fProgram.fRequiredCapabilities do begin
    if Code=GUSLRegistryEnums[Index].Code then begin
     Count:=-1;
     break;
    end;
   end;
   if Count>=0 then begin
    SetLength(fProgram.fRequiredCapabilities,Count+1);
    fProgram.fRequiredCapabilities[Count]:=GUSLRegistryEnums[Index].Code;
   end;
   if (GUSLRegistryEnums[Index].Version=0) or (GUSLRegistryEnums[Index].Version>GUSLSPIRVVersions[fOptions.Version]) then begin
    Extensions:=GUSLRegistryEnums[Index].Extensions;
    Selected:=GUSLRegistryNext(Extensions);
    if Selected<>'' then begin
     AddExtension(Selected);
    end;
   end;
   if (GUSLRegistryEnums[Index].Code=6022) or (GUSLRegistryEnums[Index].Code=5357) then begin
    fProgram.fUsesCooperativeMatrix:=true;
   end;
   break;
  end else if Alternatives='' then begin
   Fail(aNode,string(aName)+' requires a device capability from '+string(aCapabilities));
  end;
 end;

 // When KHR and vendor spellings share a number, prefer the extension of the enabled capability.
 if (aVersion=0) or (aVersion>GUSLSPIRVVersions[fOptions.Version]) then begin
  Extensions:=aExtensions;
  if Extensions<>'' then begin
   if (Selected='') or (pos(','+Selected+',',','+Extensions+',')=0) then begin
    Selected:=GUSLRegistryNext(Extensions);
   end;
   AddExtension(Selected);
  end else if (aVersion>0) and (Selected='') then begin
   Fail(aNode,string(aName)+' requires a newer SPIR-V target');
  end;
 end;

end;

procedure TGUSLChecker.CheckSpecifier(const aNode:TGUSLNode;const aSpec:TGUSLSPIRVSpecifier;const aType:boolean);
var Index,Slot:TGUSLInt32;
    Argument:TGUSLSPIRVArgument;
begin
 Index:=aSpec.RegistryIndex;
 if aType then begin
  RequireRegistry(aNode,aSpec.Name,GUSLRegistryOps[Index].Capabilities,GUSLRegistryOps[Index].Extensions,GUSLRegistryOps[Index].Version);
 end else begin
  RequireRegistry(aNode,aSpec.Name,GUSLRegistryEnums[Index].Capabilities,GUSLRegistryEnums[Index].Extensions,GUSLRegistryEnums[Index].Version);
 end;
 for Slot:=0 to high(aSpec.Arguments) do begin
  Argument:=aSpec.Arguments[Slot];
  if Argument.Kind=TGUSLSPIRVArgumentKind.TypeID then begin
   aSpec.Arguments[Slot].ValueType:=TypeOfName(aNode,Argument.TypeName);
  end;
  Index:=Argument.EnumIndex;
  if Index>=0 then begin
   RequireRegistry(aNode,GUSLRegistryEnums[Index].Name,GUSLRegistryEnums[Index].Capabilities,
                   GUSLRegistryEnums[Index].Extensions,GUSLRegistryEnums[Index].Version);
  end;
 end;
end;

// Follow member and index selections back to their underlying variable.
class function TGUSLChecker.RootVariable(const aExpression:TGUSLExpression):TGUSLVariable;
var Expression:TGUSLExpression;
begin

 Expression:=aExpression;

 while assigned(Expression) do begin
  if Expression is TGUSLIndex then begin
   Expression:=TGUSLIndex(Expression).Target;
  end else if Expression is TGUSLMember then begin
   Expression:=TGUSLMember(Expression).Target;
  end else begin
   break;
  end;
 end;

 if Expression is TGUSLNameExpression then begin
  result:=TGUSLNameExpression(Expression).Variable;
 end else begin
  result:=nil;
 end;

end;

// Extract the integer literal when the expression represents one.
class function TGUSLChecker.IsIntLiteral(const aExpression:TGUSLExpression):boolean;
begin
 result:=((aExpression is TGUSLLiteral) and (TGUSLLiteral(aExpression).Kind=TGUSLLiteralKind.Int)) or
         (((aExpression is TGUSLUnary) and (TGUSLUnary(aExpression).Operator_ in [TGUSLUnaryOperator.Negate,TGUSLUnaryOperator.Plus])) and
          IsIntLiteral(TGUSLUnary(aExpression).Operand));
end;

// Extract the floating-point literal when the expression represents one.
class function TGUSLChecker.IsFloatLiteral(const aExpression:TGUSLExpression):boolean;
begin
 result:=((aExpression is TGUSLLiteral) and (TGUSLLiteral(aExpression).Kind=TGUSLLiteralKind.Float)) or
         (((aExpression is TGUSLUnary) and (TGUSLUnary(aExpression).Operator_ in [TGUSLUnaryOperator.Negate,TGUSLUnaryOperator.Plus])) and
          IsFloatLiteral(TGUSLUnary(aExpression).Operand));
end;

class function TGUSLChecker.IsUIntLiteral(const aExpression:TGUSLExpression):boolean;
begin
 result:=(aExpression is TGUSLLiteral) and (TGUSLLiteral(aExpression).Kind=TGUSLLiteralKind.UInt);
end;

// The value of a number with its signs
class function TGUSLChecker.LiteralValue(const aExpression:TGUSLExpression):TGUSLDouble;
begin
 if aExpression is TGUSLLiteral then begin
  result:=TGUSLLiteral(aExpression).FloatValue;
 end else if (aExpression is TGUSLUnary) and (TGUSLUnary(aExpression).Operator_=TGUSLUnaryOperator.Negate) then begin
  result:=-LiteralValue(TGUSLUnary(aExpression).Operand);
 end else if aExpression is TGUSLUnary then begin
  result:=LiteralValue(TGUSLUnary(aExpression).Operand);
 end else begin
  result:=0.0;
 end;
end;

// A number with its signs as one literal, which becomes another type as a whole
function TGUSLChecker.FoldLiteral(const aExpression:TGUSLExpression):TGUSLExpression;
var Literal:TGUSLLiteral;
    Value:TGUSLDouble;
begin

 if aExpression is TGUSLLiteral then begin
  result:=aExpression;
  exit;
 end;

 // Evaluate the literal value used for conversion.
 Value:=LiteralValue(aExpression);
 result:=TGUSLUnary(aExpression).Operand;

 while result is TGUSLUnary do begin
  result:=TGUSLUnary(result).Operand;
 end;

 Literal:=TGUSLLiteral(result);
 Literal.Position:=aExpression.Position;
 Literal.FloatValue:=Value;

 if Literal.Kind=TGUSLLiteralKind.Int then begin
  Literal.IntValue:=Round(Value);
 end;

end;

// Exact matches cost zero. Literal conversions, numeric promotions and scalar broadcasts rank after them.
function TGUSLChecker.ConversionCost(const aExpression:TGUSLExpression;const aTarget:TGUSLType):TGUSLInt32;
var Source:TGUSLType;
 function NumberCost:TGUSLInt32;
 begin
  if aTarget.Size=1 then begin
   result:=1;
  end else begin
   result:=3;
  end;
  if (Source.Base=TGUSLBase.Int) and (aTarget.Base=TGUSLBase.Double_) then begin
   inc(result);
  end;
 end;
begin

 Source:=aExpression.ExpressionType;

 if Source.Equals(aTarget) then begin
  result:=0;
 end else if ((Source.ArrayLength<>0) or (aTarget.ArrayLength<>0)) or (aTarget.Matrix or aTarget.IsStruct) then begin
  result:=-1;
 end else if IsIntLiteral(aExpression) and (aTarget.Base in [TGUSLBase.Float,TGUSLBase.Half,TGUSLBase.Double_]) then begin
  result:=NumberCost;
 end else if IsIntLiteral(aExpression) and ((aTarget.Base=TGUSLBase.Int64_) or
             ((aTarget.Base=TGUSLBase.UInt64_) and (LiteralValue(aExpression)>=0.0))) then begin
  result:=NumberCost;
 end else if (IsIntLiteral(aExpression) and (aTarget.Base=TGUSLBase.UInt)) and (LiteralValue(aExpression)>=0.0) then begin
  result:=NumberCost;
 end else if IsFloatLiteral(aExpression) and (aTarget.Base in [TGUSLBase.Half,TGUSLBase.Double_]) then begin
  result:=NumberCost;
 end else if (Source.IsScalar and aTarget.IsVector) and (Source.Base=aTarget.Base) then begin
  result:=2;
 end else if ((Source.Size=aTarget.Size) and not Source.Matrix) and
             ((Source.Base in [TGUSLBase.Half,TGUSLBase.Int,TGUSLBase.UInt]) and (aTarget.Base=TGUSLBase.Float)) then begin
  result:=2;
 end else if ((Source.Size=aTarget.Size) and not Source.Matrix) and (aTarget.Base=TGUSLBase.Double_) and
             (Source.Base in [TGUSLBase.Int,TGUSLBase.UInt,TGUSLBase.Float]) then begin
  // An integer prefers the float overload when both floating-point widths are available.
  if Source.Base=TGUSLBase.Float then begin
   result:=1;
  end else begin
   result:=3;
  end;
 end else begin
  result:=-1;
 end;

end;

// Literals take their destination type directly. Other conversions remain explicit in the checked tree.
function TGUSLChecker.ConvertTo(const aExpression:TGUSLExpression;const aTarget:TGUSLType;const aWhat:string):TGUSLExpression;
var Convert:TGUSLConvert;
    Literal:TGUSLLiteral;
begin

 result:=aExpression;

 if aExpression.ExpressionType.Equals(aTarget) then begin
  exit;
 end;

 if ConversionCost(aExpression,aTarget)<0 then begin
  if aExpression.ExpressionType.IsInteger and (aTarget.Base in [TGUSLBase.Float,TGUSLBase.Half]) then begin
   FailAtStart(aExpression,aWhat+': an '+String(aExpression.ExpressionType.Name)+' where a '+String(aTarget.Name)+' is wanted; '+String(aTarget.ScalarType.Name)+
               '(...) makes it one');
  end else if aExpression.ExpressionType.IsInteger and aTarget.IsInteger then begin
   FailAtStart(aExpression,aWhat+': an '+String(aExpression.ExpressionType.Name)+' where a '+String(aTarget.Name)+' is wanted; '+String(aTarget.ScalarType.Name)+
               '(...) makes it one');
  end else begin
   FailAtStart(aExpression,aWhat+': '+String(aExpression.ExpressionType.Name)+' where '+String(aTarget.Name)+' is wanted');
  end;
 end;

 // A number of another kind: one literal of the scalar of the target
 if ((IsIntLiteral(aExpression) or IsFloatLiteral(aExpression)) and
     (aTarget.Base in [TGUSLBase.Float,TGUSLBase.Half,TGUSLBase.UInt,TGUSLBase.Double_])) or
    (IsUIntLiteral(aExpression) and (aTarget.Base in [TGUSLBase.Float,TGUSLBase.Double_])) then begin

  result:=FoldLiteral(aExpression);
  Literal:=TGUSLLiteral(result);

  if aTarget.Base=TGUSLBase.UInt then begin
   Literal.Kind:=TGUSLLiteralKind.UInt;
   Literal.IntValue:=Round(Literal.FloatValue);
  end else if aTarget.Base=TGUSLBase.Double_ then begin
   if Literal.Kind=TGUSLLiteralKind.Float then begin
    Literal.FloatValue:=TGUSLFloat(Literal.FloatValue);
   end;
   Literal.Kind:=TGUSLLiteralKind.Double_;
  end else begin
   Literal.Kind:=TGUSLLiteralKind.Float;
  end;

  Literal.ExpressionType:=aTarget.ScalarType;

 end;

 if result.ExpressionType.Equals(aTarget) then begin
  exit;
 end;

 // Represent the implicit conversion explicitly in the syntax tree.
 Convert:=TGUSLConvert(NewNode(TGUSLConvert.Create,result));
 Convert.Value:=result;
 Convert.ExpressionType:=aTarget;
 result:=Convert;

end;

// Pick the shared operand type for a binary expression using the same conversions as assignment.
function TGUSLChecker.CommonType(const aLeft,aRight:TGUSLExpression;out aType:TGUSLType):boolean;
var Left,Right:TGUSLType;
begin

 Left:=aLeft.ExpressionType;
 Right:=aRight.ExpressionType;
 result:=true;

 if Left.Equals(Right) then begin
  aType:=Left;
 end else if ConversionCost(aRight,Left)>=0 then begin
  aType:=Left;
 end else if ConversionCost(aLeft,Right)>=0 then begin
  aType:=Right;
 end else if IsIntLiteral(aLeft) and IsIntLiteral(aRight) then begin
  aType:=TGUSLType.IntType;
 end else if ((IsIntLiteral(aRight) and Left.IsScalar) and (Left.Base=TGUSLBase.Float)) or
             ((IsIntLiteral(aLeft) and Right.IsScalar) and (Right.Base=TGUSLBase.Float)) then begin
  aType:=TGUSLType.FloatType;
 end else begin
  aType:=TGUSLType.VoidType;
  result:=false;
 end;

end;

// OpenGL supplies the implementation limits and fixed-function state without resource bindings.
procedure TGUSLChecker.AddGLSLState;
const MatrixSuffixes:array[0..3] of shortstring=('','Inverse','Transpose','InverseTranspose');
      Coordinates:array[0..3] of char=('S','T','R','Q');
var Index:TGUSLInt32;
    Struct:TGUSLStructType;
    Scalar,Vector3,Vector4,Matrix4:TGUSLType;
    Stage:TGUSLStage;
    Version:TGUSLInt32;
 procedure Add(const aName:TGUSLUTF8String;const aType:TGUSLType;const aArray:boolean=false;const aWritable:boolean=false);
 var Variable:TGUSLVariable;
 begin
  Variable:=TGUSLVariable(fProgram.fArena.Own(TGUSLVariable.Create));
  Variable.Kind:=TGUSLVariableKind.GLSLBuiltin;
  Variable.Name:=aName;
  Variable.VariableType:=aType;
  Variable.IsArray:=aArray;
  Variable.ReadOnly:=not aWritable;
  fGlobals.Add(Variable);
 end;
 procedure Limits(const aVersion:TGUSLInt32;const aNames:array of shortstring);
 var Name:shortstring;
 begin
  if Version>=aVersion then begin
   for Name in aNames do begin
    Add('gl_'+Name,TGUSLType.IntType);
   end;
  end;
 end;
 procedure AddStruct(const aName:TGUSLUTF8String);
 begin
  Struct:=TGUSLStructType(fProgram.fArena.Own(TGUSLStructType.Create(aName,'')));
  Struct.GLSLBuiltin:=true;
  fStructs.AddObject(string(aName),Struct);
  SetLength(fProgram.fStructs,length(fProgram.fStructs)+1);
  fProgram.fStructs[high(fProgram.fStructs)]:=Struct;
 end;
begin

 Scalar:=TGUSLType.FloatType;
 Vector3:=TGUSLType.Vec(3);
 Vector4:=TGUSLType.Vec(4);
 Struct:=nil;
 Matrix4:=TGUSLType.MakeMatrix(TGUSLBase.Float,4,4);
 Stage:=fProgram.EntryPoint.Stage;
 Version:=GUSLGLSLVersions[fOptions.GLSLVersion];
 Limits(140,['MaxVertexAttribs','MaxVertexUniformComponents','MaxVaryingComponents','MaxVertexTextureImageUnits',
             'MaxCombinedTextureImageUnits','MaxTextureImageUnits','MaxFragmentUniformComponents','MaxDrawBuffers','MaxClipDistances']);
 Limits(150,['MaxVertexOutputComponents','MaxFragmentInputComponents','MaxGeometryInputComponents','MaxGeometryOutputComponents',
             'MaxGeometryOutputVertices','MaxGeometryTotalOutputComponents','MaxGeometryUniformComponents','MaxGeometryTextureImageUnits',
             'MaxGeometryVaryingComponents']);
 Limits(400,['MaxPatchVertices','MaxTessGenLevel','MaxTessPatchComponents','MaxTessControlInputComponents',
             'MaxTessControlOutputComponents','MaxTessControlTextureImageUnits','MaxTessControlTotalOutputComponents',
             'MaxTessControlUniformComponents','MaxTessEvaluationInputComponents','MaxTessEvaluationOutputComponents',
             'MaxTessEvaluationTextureImageUnits','MaxTessEvaluationUniformComponents']);
 Limits(410,['MaxVertexUniformVectors','MaxFragmentUniformVectors','MaxVaryingVectors','MaxViewports']);
 Limits(420,['MinProgramTexelOffset','MaxProgramTexelOffset','MaxImageUnits','MaxImageSamples','MaxVertexImageUniforms',
             'MaxFragmentImageUniforms','MaxGeometryImageUniforms','MaxTessControlImageUniforms','MaxTessEvaluationImageUniforms',
             'MaxCombinedImageUniforms','MaxCombinedImageUnitsAndFragmentOutputs','MaxAtomicCounterBindings','MaxAtomicCounterBufferSize',
             'MaxCombinedAtomicCounterBuffers','MaxCombinedAtomicCounters','MaxVertexAtomicCounters','MaxFragmentAtomicCounters',
             'MaxGeometryAtomicCounters','MaxTessControlAtomicCounters','MaxTessEvaluationAtomicCounters','MaxVertexAtomicCounterBuffers',
             'MaxFragmentAtomicCounterBuffers','MaxGeometryAtomicCounterBuffers','MaxTessControlAtomicCounterBuffers','MaxTessEvaluationAtomicCounterBuffers']);
 Limits(430,['MaxComputeTextureImageUnits','MaxComputeUniformComponents','MaxComputeImageUniforms','MaxComputeAtomicCounters',
             'MaxComputeAtomicCounterBuffers','MaxCombinedShaderOutputResources']);
 Limits(440,['MaxTransformFeedbackBuffers','MaxTransformFeedbackInterleavedComponents']);
 Limits(450,['MaxCullDistances','MaxCombinedClipAndCullDistances','MaxSamples']);
 if Version>=430 then begin
  Add('gl_MaxComputeWorkGroupCount',TGUSLType.Make(TGUSLBase.Int,3));
  Add('gl_MaxComputeWorkGroupSize',TGUSLType.Make(TGUSLBase.Int,3));
 end;
 if Stage=TGUSLStage.Fragment then begin
  AddStruct('gl_DepthRangeParameters');
  Struct.AddMember('near',Scalar);
  Struct.AddMember('far',Scalar);
  Struct.AddMember('diff',Scalar);
  Add('gl_DepthRange',TGUSLType.MakeStruct(Struct));
  if Version>=400 then begin
   Add('gl_NumSamples',TGUSLType.IntType);
  end;
 end;

 if not fOptions.GLSLCompatibility then begin
  exit;
 end;

 // Array limits refer to the current OpenGL implementation.
 Add('gl_MaxLights',TGUSLType.IntType);
 Add('gl_MaxClipPlanes',TGUSLType.IntType);
 Add('gl_MaxTextureUnits',TGUSLType.IntType);
 Add('gl_MaxTextureCoords',TGUSLType.IntType);
 Add('gl_MaxVaryingFloats',TGUSLType.IntType);
 for Index:=0 to high(MatrixSuffixes) do begin
  Add('gl_ModelViewMatrix'+MatrixSuffixes[Index],Matrix4);
  Add('gl_ProjectionMatrix'+MatrixSuffixes[Index],Matrix4);
  Add('gl_ModelViewProjectionMatrix'+MatrixSuffixes[Index],Matrix4);
  Add('gl_TextureMatrix'+MatrixSuffixes[Index],Matrix4,true);
 end;
 Add('gl_NormalMatrix',TGUSLType.MakeMatrix(TGUSLBase.Float,3,3));
 Add('gl_NormalScale',Scalar);
 Add('gl_ClipPlane',Vector4,true);
 Add('gl_TextureEnvColor',Vector4,true);
 for Index:=0 to high(Coordinates) do begin
  Add('gl_EyePlane'+Coordinates[Index],Vector4,true);
  Add('gl_ObjectPlane'+Coordinates[Index],Vector4,true);
 end;

 AddStruct('gl_PointParameters');
 Struct.AddMember('size',Scalar);
 Struct.AddMember('sizeMin',Scalar);
 Struct.AddMember('sizeMax',Scalar);
 Struct.AddMember('fadeThresholdSize',Scalar);
 Struct.AddMember('distanceConstantAttenuation',Scalar);
 Struct.AddMember('distanceLinearAttenuation',Scalar);
 Struct.AddMember('distanceQuadraticAttenuation',Scalar);
 Add('gl_Point',TGUSLType.MakeStruct(Struct));

 AddStruct('gl_MaterialParameters');
 Struct.AddMember('emission',Vector4);
 Struct.AddMember('ambient',Vector4);
 Struct.AddMember('diffuse',Vector4);
 Struct.AddMember('specular',Vector4);
 Struct.AddMember('shininess',Scalar);
 Add('gl_FrontMaterial',TGUSLType.MakeStruct(Struct));
 Add('gl_BackMaterial',TGUSLType.MakeStruct(Struct));

 AddStruct('gl_LightSourceParameters');
 Struct.AddMember('ambient',Vector4);
 Struct.AddMember('diffuse',Vector4);
 Struct.AddMember('specular',Vector4);
 Struct.AddMember('position',Vector4);
 Struct.AddMember('halfVector',Vector4);
 Struct.AddMember('spotDirection',Vector3);
 Struct.AddMember('spotExponent',Scalar);
 Struct.AddMember('spotCutoff',Scalar);
 Struct.AddMember('spotCosCutoff',Scalar);
 Struct.AddMember('constantAttenuation',Scalar);
 Struct.AddMember('linearAttenuation',Scalar);
 Struct.AddMember('quadraticAttenuation',Scalar);
 Add('gl_LightSource',TGUSLType.MakeStruct(Struct),true);

 AddStruct('gl_LightModelParameters');
 Struct.AddMember('ambient',Vector4);
 Add('gl_LightModel',TGUSLType.MakeStruct(Struct));
 AddStruct('gl_LightModelProducts');
 Struct.AddMember('sceneColor',Vector4);
 Add('gl_FrontLightModelProduct',TGUSLType.MakeStruct(Struct));
 Add('gl_BackLightModelProduct',TGUSLType.MakeStruct(Struct));
 AddStruct('gl_LightProducts');
 Struct.AddMember('ambient',Vector4);
 Struct.AddMember('diffuse',Vector4);
 Struct.AddMember('specular',Vector4);
 Add('gl_FrontLightProduct',TGUSLType.MakeStruct(Struct),true);
 Add('gl_BackLightProduct',TGUSLType.MakeStruct(Struct),true);
 AddStruct('gl_FogParameters');
 Struct.AddMember('color',Vector4);
 Struct.AddMember('density',Scalar);
 Struct.AddMember('start',Scalar);
 Struct.AddMember('end',Scalar);
 Struct.AddMember('scale',Scalar);
 Add('gl_Fog',TGUSLType.MakeStruct(Struct));

 // Conventional attributes and varyings are provided only in the stages that own them.
 if Stage in [TGUSLStage.Vertex,TGUSLStage.Fragment] then begin
  Add('gl_Color',Vector4);
  Add('gl_SecondaryColor',Vector4);
  Add('gl_TexCoord',Vector4,true,Stage=TGUSLStage.Vertex);
  Add('gl_FogFragCoord',Scalar,false,Stage=TGUSLStage.Vertex);
 end;
 if Stage=TGUSLStage.Vertex then begin
  Add('gl_Vertex',Vector4);
  Add('gl_Normal',Vector3);
  Add('gl_FogCoord',Scalar);
  for Index:=0 to 7 do begin
   Add('gl_MultiTexCoord'+IntToStr(Index),Vector4);
  end;
  Add('gl_FrontColor',Vector4,false,true);
  Add('gl_BackColor',Vector4,false,true);
  Add('gl_FrontSecondaryColor',Vector4,false,true);
  Add('gl_BackSecondaryColor',Vector4,false,true);
  Add('gl_ClipVertex',Vector4,false,true);
 end else if Stage=TGUSLStage.Fragment then begin
  Add('gl_FragColor',Vector4,false,true);
  Add('gl_FragData',Vector4,true,true);
 end;

end;

// Prototypes describe an overload. Parameter names may differ between its declarations.
procedure TGUSLChecker.CheckPrototypes;
var Module:TGUSLModule;
    Declaration,Other:TGUSLFunction;
    Index,Previous,ParameterIndex:TGUSLInt32;
    Same:boolean;

 // Array bounds participate in overload selection.
 function DimensionsMatch(const aLeft,aRight:TGUSLInt32DynamicArray):boolean;
 var Dimension:TGUSLInt32;
 begin
  result:=length(aLeft)=length(aRight);
  if result then begin
   for Dimension:=0 to length(aLeft)-1 do begin
    if aLeft[Dimension]<>aRight[Dimension] then begin
     result:=false;
     exit;
    end;
   end;
  end;
 end;

begin

 for Module in fProgram.Modules do begin
  fModule:=Module.Name;
  for Index:=0 to length(Module.Functions)-1 do begin
   Declaration:=Module.Functions[Index];
   if not Declaration.Prototype then begin
    continue;
   end;

   // Concrete declarations can be checked before their definitions are visited.
   if not Declaration.Generic then begin
    TypeOfName(Declaration,Declaration.ReturnTypeName);
    for ParameterIndex:=0 to length(Declaration.Parameters)-1 do begin
     ValueTypeOfName(Declaration.Parameters[ParameterIndex],Declaration.Parameters[ParameterIndex].TypeName,'A parameter');
    end;
   end;

   // Only declarations of the same overload must agree on return type and qualifiers.
   for Previous:=0 to length(Module.Functions)-1 do begin
    Other:=Module.Functions[Previous];
    if ((Other=Declaration) or (Other.Name<>Declaration.Name)) or
       (length(Other.Parameters)<>length(Declaration.Parameters)) then begin
     continue;
    end;

    Same:=true;
    for ParameterIndex:=0 to length(Declaration.Parameters)-1 do begin
     if (Other.Parameters[ParameterIndex].TypeName<>Declaration.Parameters[ParameterIndex].TypeName) or
        not DimensionsMatch(Other.Parameters[ParameterIndex].Dimensions,Declaration.Parameters[ParameterIndex].Dimensions) then begin
      Same:=false;
      break;
     end;
    end;

    if Same then begin
     if (Other.ReturnTypeName<>Declaration.ReturnTypeName) or not DimensionsMatch(Other.ReturnDimensions,Declaration.ReturnDimensions) then begin
      Fail(Declaration,'Function declarations disagree on the return type of '+string(Declaration.Name));
     end;
     for ParameterIndex:=0 to length(Declaration.Parameters)-1 do begin
      if (Other.Parameters[ParameterIndex].Mode<>Declaration.Parameters[ParameterIndex].Mode) or
         (Other.Parameters[ParameterIndex].ReadOnly<>Declaration.Parameters[ParameterIndex].ReadOnly) then begin
       Fail(Declaration,'Function declarations disagree on a parameter qualifier of '+string(Declaration.Name));
      end;
     end;
    end;
   end;
  end;
 end;

 fModule:='';

end;

// Imported structs precede the module that uses them. Members may refer to any earlier struct.
procedure TGUSLChecker.CheckStructs;
var ModuleIndex,Index,MemberIndex,Count:TGUSLInt32;
    Module:TGUSLModule;
    Declaration:TGUSLStructDeclaration;
    Reference:TGUSLBufferReferenceDeclaration;
    Struct:TGUSLStructType;
    MemberType,Dummy:TGUSLType;
    Position:TGUSLNode;

 // Map a declaration that describes a GUSL value to the same interned SPIR-V type.
 function NativeType(const aSpecifier:TGUSLSPIRVSpecifier;out aType:TGUSLType):boolean;
 var Base:TGUSLBase;
     Component:TGUSLType;
     Width:TGUSLUInt32;
 begin
  result:=true;
  case GUSLRegistryOps[aSpecifier.RegistryIndex].Code of
   20:begin
    aType:=TGUSLType.Make(TGUSLBase.Bool);
   end;
   21:begin
    case aSpecifier.Arguments[0].WordValue of
     8:Base:=TGUSLBase.Int8;
     16:Base:=TGUSLBase.Int16;
     32:Base:=TGUSLBase.Int;
     64:Base:=TGUSLBase.Int64_;
     else begin
      Fail(Declaration,'Invalid integer component width');
      exit(false);
     end;
    end;
    if aSpecifier.Arguments[1].WordValue=0 then begin
     Base:=succ(Base);
    end else if aSpecifier.Arguments[1].WordValue<>1 then begin
     Fail(Declaration,'Integer signedness must be 0 or 1');
    end;
    aType:=TGUSLType.Make(Base);
   end;
   22:begin
    // Alternative floating-point encodings have their own SPIR-V type identity.
    if length(aSpecifier.Arguments)>1 then begin
     exit(false);
    end;
    case aSpecifier.Arguments[0].WordValue of
     16:Base:=TGUSLBase.Half;
     32:Base:=TGUSLBase.Float;
     64:Base:=TGUSLBase.Double_;
     else begin
      Fail(Declaration,'Invalid floating-point component width');
      exit(false);
     end;
    end;
    aType:=TGUSLType.Make(Base);
   end;
   23,24:begin
    Component:=aSpecifier.Arguments[0].ValueType;
    Width:=aSpecifier.Arguments[1].WordValue;
    if (Width<2) or (Width>4) then begin
     exit(false);
    end;
    if GUSLRegistryOps[aSpecifier.RegistryIndex].Code=23 then begin
     if not Component.IsScalar then begin
      exit(false);
     end;
     aType:=TGUSLType.Make(Component.Base,Width);
    end else begin
     if not (Component.IsVector and (Component.Base in [TGUSLBase.Half,TGUSLBase.Float,TGUSLBase.Double_])) then begin
      Fail(Declaration,'A matrix column must be a floating-point vector');
     end;
     aType:=TGUSLType.MakeMatrix(Component.Base,Component.Size,Width);
    end;
   end;
   4472:begin
    aType:=TGUSLType.Make(TGUSLBase.RayQuery);
   end;
   5341:begin
    aType:=TGUSLType.Make(TGUSLBase.AccelerationStructure);
   end;
   else begin
    result:=false;
   end;
  end;
 end;

begin

 Count:=length(fProgram.fStructs);

 if (fOptions.Capabilities*[TGUSLCapability.RayQuery,TGUSLCapability.RayTracingPipeline])<>[] then begin
  Struct:=TGUSLStructType(fProgram.fArena.Own(TGUSLStructType.Create('ray','')));
  Struct.AddMember('origin',TGUSLType.Vec(3));
  Struct.AddMember('tMin',TGUSLType.FloatType);
  Struct.AddMember('direction',TGUSLType.Vec(3));
  Struct.AddMember('tMax',TGUSLType.FloatType);
  fProgram.fRayType:=TGUSLType.MakeStruct(Struct);
  fStructs.AddObject('ray',Struct);
  SetLength(fProgram.fStructs,Count+1);
  fProgram.fStructs[Count]:=Struct;
  inc(Count);
 end;

 // Register reference names first so a struct can contain a reference to another instance of itself.
 for Module in fProgram.fModules do begin
  for Reference in Module.References do begin
   CheckAddressProfile(Reference);
   if (TGUSLType.Parse(Reference.Description^.Name,Dummy) or (fStructs.IndexOf(string(Reference.Description^.Name))>=0)) or
      (fFunctions.IndexOf(string(Reference.Description^.Name))>=0) then begin
    Fail(Reference,'Duplicate type or function "'+string(Reference.Description^.Name)+'"');
   end;
   fStructs.AddObject(string(Reference.Description^.Name),Reference);
  end;
 end;

 for ModuleIndex:=0 to length(fDependencyModules)-1 do begin

  Module:=fDependencyModules[ModuleIndex];
  fModule:=Module.Name;

  for Index:=0 to length(Module.Structs)-1 do begin

   Declaration:=Module.Structs[Index];

   if TGUSLType.Parse(Declaration.Name,Dummy) or (fStructs.IndexOf(String(Declaration.Name))>=0) then begin
    Fail(Declaration,'"'+String(Declaration.Name)+'" is a type already');
   end;

   if fFunctions.IndexOf(String(Declaration.Name))>=0 then begin
    Fail(Declaration,'"'+String(Declaration.Name)+'" is a function already');
   end;

   Struct:=TGUSLStructType(fProgram.fArena.Own(TGUSLStructType.Create(Declaration.Name,Module.Name)));
   Struct.InterfaceBlock:=Declaration.InterfaceBlock;

   if Declaration.SPIRVType.Name<>'' then begin
    CheckSpecifier(Declaration,Declaration.SPIRVType,true);
    Struct.SPIRVType:=Declaration.SPIRVType;
    if NativeType(Struct.SPIRVType,MemberType) then begin
     Struct.NativeType:=MemberType;
     Struct.HasNativeType:=true;
    end;
    if GUSLRegistryOps[Struct.SPIRVType.RegistryIndex].Code=4456 then begin
     if (Struct.SPIRVType.Arguments[0].Kind<>TGUSLSPIRVArgumentKind.TypeID) or
        not ((Struct.SPIRVType.Arguments[0].ValueType.IsScalar and Struct.SPIRVType.Arguments[0].ValueType.IsNumeric) or
             Struct.SPIRVType.Arguments[0].ValueType.IsStorageOnly) then begin
      Fail(Declaration,'A cooperative matrix needs a numeric component type');
     end;
     for MemberIndex:=1 to 4 do begin
      if Struct.SPIRVType.Arguments[MemberIndex].Kind<>TGUSLSPIRVArgumentKind.ConstantID then begin
       Fail(Declaration,'Matrix scope, dimensions and use must be constants');
      end;
     end;
     if ((Struct.SPIRVType.Arguments[2].WordValue=0) or (Struct.SPIRVType.Arguments[3].WordValue=0)) or
        (Struct.SPIRVType.Arguments[4].WordValue>2) then begin
      Fail(Declaration,'Invalid cooperative matrix dimensions or use');
     end;
    end;
   end else if length(Declaration.MemberNames)=0 then begin
    Fail(Declaration,'The struct "'+String(Declaration.Name)+'" has no members');
   end;

   // Each member its type, which may not be void, T or a type of the elements of buffers only, and a name of its own
   Position:=TGUSLNode(fProgram.fArena.Own(TGUSLNode.Create));
   Position.Module:=Module.Name;

   for MemberIndex:=0 to length(Declaration.MemberNames)-1 do begin

    Position.Position:=Declaration.MemberPositions[MemberIndex];

    if Declaration.MemberTypeNames[MemberIndex]='T' then begin
     Fail(Position,'A member of a struct is not of the type T');
    end;

    MemberType:=ValueTypeOfName(Position,Declaration.MemberTypeNames[MemberIndex],'A member of a struct');

    if MemberType.IsStruct and MemberType.Struct.InterfaceBlock then begin
     Fail(Position,'Interface blocks cannot be nested');
    end;
    if MemberType.Matrix or MemberType.IsStruct then begin
     if Declaration.MemberLayouts[MemberIndex].MatrixOrderSpecified then begin
      MemberType.RowMajorStorage:=not Declaration.MemberLayouts[MemberIndex].ColumnMajor;
     end else if assigned(Declaration.BlockVariable) then begin
      MemberType.RowMajorStorage:=Declaration.BlockVariable.BlockRowMajor;
     end;
    end;

    if MemberType.Base in [TGUSLBase.AccelerationStructure,TGUSLBase.RayQuery] then begin
     Fail(Position,'An opaque ray handle cannot be a struct field');
    end;
    if MemberType.IsVoid then begin
     Fail(Position,'A member of a struct has a type other than void');
    end;

    if Struct.IndexOf(Declaration.MemberNames[MemberIndex])>=0 then begin
     Fail(Position,'"'+String(Declaration.MemberNames[MemberIndex])+'" is a member twice');
    end;

    MemberType.ArrayLength:=Declaration.MemberLengths[MemberIndex];
    if (MemberType.ArrayLength<0) and (MemberIndex<>(length(Declaration.MemberNames)-1)) then begin
     Fail(Position,'A runtime array must be the last member of a storage block');
    end;
    MemberType.InnerLengths:=Declaration.MemberInnerLengths[MemberIndex];
    Struct.AddMember(Declaration.MemberNames[MemberIndex],MemberType);
    Struct[MemberIndex]^.Flat:=Declaration.MemberFlat[MemberIndex];
    Struct[MemberIndex]^.Interpolation:=Declaration.MemberInterpolation[MemberIndex];
    Struct[MemberIndex]^.Layout:=Declaration.MemberLayouts[MemberIndex];

   end;

   // A type from here on, and one of the program
   Declaration.Struct:=Struct;
   fStructs.AddObject(String(Declaration.Name),Struct);

   if length(fProgram.fStructs)<=Count then begin
    SetLength(fProgram.fStructs,(Count*2)+8);
   end;

   fProgram.fStructs[Count]:=Struct;
   inc(Count);

  end;

 end;

 SetLength(fProgram.fStructs,Count);
 for Module in fProgram.fModules do begin
  for Reference in Module.References do begin
   MemberType:=TypeOfName(Reference,Reference.ElementName);
   CheckAddressElement(Reference,MemberType);
   if Reference.Description^.Alignment<MemberType.ScalarAlignment then begin
    Fail(Reference,'Buffer reference alignment is smaller than the largest scalar in '+string(MemberType.Name));
   end;
   Reference.Description^.ElementType:=MemberType;
  end;
 end;
 fModule:='';

end;

// Resolves capture strides after all output declarations are known.
procedure TGUSLChecker.ResolveFeedbackBuffers;
var Declaration:TGUSLGlobalDeclaration;
    Variable,Other:TGUSLVariable;
    Stream:TGUSLFeedbackBuffer;
    StreamIndex,StreamCount,Index,Previous,Alignment:TGUSLInt32;
    Limit,Size:TGUSLInt64;
begin

 // A stride belongs to the binding, regardless of which declaration supplied it.
 StreamCount:=0;
 for Declaration in fGlobalDeclarations do begin
  Variable:=Declaration.Variable;
  if Variable.FeedbackBuffer<0 then begin
   continue;
  end;
  StreamIndex:=0;
  while (StreamIndex<StreamCount) and (fProgram.fFeedbackBuffers[StreamIndex].Binding<>Variable.FeedbackBuffer) do begin
   inc(StreamIndex);
  end;
  if StreamIndex=StreamCount then begin
   if StreamCount=length(fProgram.fFeedbackBuffers) then begin
    SetLength(fProgram.fFeedbackBuffers,(StreamCount*2)+8);
   end;
   fProgram.fFeedbackBuffers[StreamIndex].Binding:=Variable.FeedbackBuffer;
   fProgram.fFeedbackBuffers[StreamIndex].Stride:=-1;
   inc(StreamCount);
  end;
  if Variable.FeedbackStride>=0 then begin
   if (fProgram.fFeedbackBuffers[StreamIndex].Stride>=0) and
      (fProgram.fFeedbackBuffers[StreamIndex].Stride<>Variable.FeedbackStride) then begin
    Fail(Variable,'Conflicting transform feedback strides for the same buffer');
   end;
   fProgram.fFeedbackBuffers[StreamIndex].Stride:=Variable.FeedbackStride;
  end;
 end;
 SetLength(fProgram.fFeedbackBuffers,StreamCount);

 // Flattened interface fields share a byte stream. An implicit stride ends at its last field.
 for StreamIndex:=0 to StreamCount-1 do begin
  Stream:=fProgram.fFeedbackBuffers[StreamIndex];
  Size:=0;
  Alignment:=4;
  for Index:=0 to length(fProgram.fStageVariables)-1 do begin
   Variable:=fProgram.fStageVariables[Index];
   if (Variable.FeedbackBuffer<>Stream.Binding) or (Variable.FeedbackOffset<0) then begin
    continue;
   end;
   Alignment:=max(Alignment,Variable.VariableType.ScalarAlignment);
   Limit:=Variable.FeedbackOffset+Variable.VariableType.FeedbackBytes;
   if (Stream.Stride>=0) and (Limit>Stream.Stride) then begin
    Fail(Variable.Root,'Transform feedback field exceeds the declared stride');
   end;

   // Each captured field occupies a distinct byte range within its stream.
   for Previous:=0 to Index-1 do begin
    Other:=fProgram.fStageVariables[Previous];
    if ((Other.FeedbackBuffer=Stream.Binding) and (Other.FeedbackOffset>=0)) and
       ((Other.FeedbackOffset<Limit) and (Variable.FeedbackOffset<(Other.FeedbackOffset+Other.VariableType.FeedbackBytes))) then begin
     Fail(Variable.Root,'Overlapping transform feedback fields');
    end;
   end;
   Size:=max(Size,Limit);
  end;

  if Stream.Stride<0 then begin
   Size:=(((Size+Alignment)-1) div Alignment)*Alignment;
   if Size>high(TGUSLInt32) then begin
    Fail(fProgram.EntryPoint,'Transform feedback stride exceeds the 32-bit range');
   end;
   Stream.Stride:=Size;
   fProgram.fFeedbackBuffers[StreamIndex].Stride:=Stream.Stride;
  end else if (Stream.Stride mod Alignment)<>0 then begin
   Fail(fProgram.EntryPoint,'Transform feedback stride must align all captured scalar types');
  end;
  for Variable in fProgram.fStageVariables do begin
   if Variable.FeedbackBuffer=Stream.Binding then begin
    Variable.FeedbackStride:=Stream.Stride;
   end;
  end;
 end;

end;

// The stage shares its imported declarations. Each module keeps its own syntax and source locations.
procedure TGUSLChecker.CollectModuleGlobals;
var Module:TGUSLModule;
    Declaration:TGUSLGlobalDeclaration;
    Specifier:TGUSLSPIRVSpecifier;
    GlobalCount,ModeCount:TGUSLInt32;
begin

 GlobalCount:=0;
 ModeCount:=0;
 for Module in fDependencyModules do begin
  inc(GlobalCount,length(Module.Globals));
  inc(ModeCount,length(Module.SPIRVModes));
  fProgram.fInvariantPosition:=fProgram.fInvariantPosition or Module.InvariantPosition;
 end;
 SetLength(fGlobalDeclarations,GlobalCount);
 SetLength(fProgram.fSPIRVModes,ModeCount);

 // Declaration order determines automatic bindings, specialization IDs and push offsets.
 GlobalCount:=0;
 ModeCount:=0;
 for Module in fDependencyModules do begin
  for Declaration in Module.Globals do begin
   fGlobalDeclarations[GlobalCount]:=Declaration;
   inc(GlobalCount);
  end;
  for Specifier in Module.SPIRVModes do begin
   fProgram.fSPIRVModes[ModeCount]:=Specifier;
   inc(ModeCount);
  end;
 end;

end;

// Runtime controls use either one uniform block or individual fields of the existing push data.
procedure TGUSLChecker.PrepareParams;
var Global,Block,First:TGUSLGlobalDeclaration;
    Struct:TGUSLStructType;
    TypeName:TGUSLUTF8String;
    ValueType,StorageType:TGUSLType;
    PushVariable:TGUSLVariable;
    Info:TGUSLParamInfo;
    Count,Index:TGUSLInt32;

 function NameTaken:boolean;
 var Declaration:TGUSLGlobalDeclaration;
 begin
  result:=(fStructs.IndexOf(string(TypeName))>=0) or (fFunctions.IndexOf(string(TypeName))>=0);
  if not result then begin
   for Declaration in fGlobalDeclarations do begin
    if Declaration.Variable.Name=TypeName then begin
     result:=true;
     exit;
    end;
   end;
  end;
 end;

 // Explicit push fields precede all controls, including when a later import declares a push field.
 function ParamsFitPush:boolean;
 var Declaration:TGUSLGlobalDeclaration;
     PushType:TGUSLType;
     PushLayout:TGUSLPushLayout;
     DeclaredStruct:TGUSLStructType;
     StructsReady:boolean;
 begin

  PushLayout:=default(TGUSLPushLayout);
  StructsReady:=false;
  for Declaration in fGlobalDeclarations do begin
   if Declaration.Variable.Kind=TGUSLVariableKind.Push then begin
    PushType:=TypeOfName(Declaration,Declaration.TypeName);
    if PushType.IsStruct and not StructsReady then begin
     for DeclaredStruct in fProgram.fStructs do begin
      GUSLLayoutStruct(DeclaredStruct);
     end;
     StructsReady:=true;
    end;
    PushLayout.Add(PushType);
   end;
  end;

  // Logical bools and their physical uint representation have the same size and alignment.
  for Declaration in fGlobalDeclarations do begin
   if Declaration.Variable.Kind=TGUSLVariableKind.HostParam then begin
    PushLayout.Add(Declaration.Variable.VariableType);
   end;
  end;
  result:=(PushLayout.Size<=fOptions.AutoParamPushLimit) and (PushLayout.Size<=high(TGUSLInt32));

 end;

begin

 Count:=0;
 First:=nil;
 for Global in fGlobalDeclarations do begin
  if Global.Variable.Kind=TGUSLVariableKind.HostParam then begin
   if ((not TGUSLType.Parse(Global.TypeName,ValueType)) or not (ValueType.IsScalar or ValueType.IsVector)) or
      not (ValueType.Base in [TGUSLBase.Float,TGUSLBase.Int,TGUSLBase.UInt,TGUSLBase.Bool]) then begin
    Fail(Global,'A param requires a 32-bit float, integer or boolean scalar or vector');
   end;
   Global.Variable.VariableType:=ValueType;
   if not assigned(First) then begin
    First:=Global;
   end;
   inc(Count);
  end;
 end;
 if Count=0 then begin
  exit;
 end;

 Block:=nil;
 Struct:=nil;
 if fOptions.ParamsAsPushConstants or ((fOptions.AutoParamPushLimit>0) and ParamsFitPush) then begin
  SetLength(fParamPushVariables,Count);
 end else begin
  // GLSL 1.40 can expose the whole struct as a member of an unnamed uniform block.
  TypeName:='GUSLParams';
  while NameTaken do begin
   TypeName:=TypeName+'_';
  end;
  Struct:=TGUSLStructType(fProgram.fArena.Own(TGUSLStructType.Create(TypeName,'')));
  Block:=TGUSLGlobalDeclaration(NewNode(TGUSLGlobalDeclaration.Create,First));
  Block.TypeName:=TypeName;
  Block.Variable:=TGUSLVariable(NewNode(TGUSLVariable.Create,First));
  Block.Variable.Name:=TypeName;
  Block.Variable.Kind:=TGUSLVariableKind.UniformBuffer;
  Block.Variable.ReadOnly:=true;
  Block.Variable.VariableType:=TGUSLType.MakeStruct(Struct);
  Block.Variable.BlockLayout:=TGUSLBlockLayout.STD140;
  Block.Variable.BlockNames:=TGUSLBlockNames.TypeOnly;
  Block.Variable.DescriptorBinding:=-1;
  fProgram.fParamBlock:=Block.Variable;
 end;

 SetLength(fProgram.fParams,Count);
 Index:=0;
 for Global in fGlobalDeclarations do begin
  if Global.Variable.Kind<>TGUSLVariableKind.HostParam then begin
   continue;
  end;
  ValueType:=Global.Variable.VariableType;
  Info:=Global.ParamInfo;
  if Info.Color and ((ValueType.Base<>TGUSLBase.Float) or not (ValueType.Size in [3,4])) then begin
   Fail(Global,'A color parameter requires vec3 (RGB) or vec4 (RGBA)');
  end;
  Info.Name:=Global.Variable.Name;
  Info.TypeName:=Global.TypeName;
  Info.Components:=ValueType.Size;
  Info.BindingIndex:=-1;
  Info.PushConstantIndex:=-1;
  fProgram.fParams[Index]:=Info;
  Global.Variable.Slot:=Index;

  // Host buffer booleans occupy a uint32 per component on all three targets.
  StorageType:=ValueType;
  if StorageType.Base=TGUSLBase.Bool then begin
   StorageType.Base:=TGUSLBase.UInt;
  end;
  if assigned(Block) then begin
   Global.Variable.BlockOwner:=Block.Variable;
   Struct.AddMember(Info.Name,StorageType);
  end else begin
   PushVariable:=TGUSLVariable(NewNode(TGUSLVariable.Create,Global.Variable));
   PushVariable.Name:=Info.Name;
   PushVariable.Kind:=TGUSLVariableKind.Push;
   PushVariable.ReadOnly:=true;
   PushVariable.VariableType:=StorageType;
   fParamPushVariables[Index]:=PushVariable;
  end;
  inc(Index);
 end;

 // Append the backing resource so earlier automatic binding numbers keep their meaning.
 if not assigned(Block) then begin
  exit;
 end;
 Index:=length(fProgram.fStructs);
 SetLength(fProgram.fStructs,Index+1);
 fProgram.fStructs[Index]:=Struct;
 Index:=length(fGlobalDeclarations);
 SetLength(fGlobalDeclarations,Index+1);
 fGlobalDeclarations[Index]:=Block;

end;

// Register module resources and flatten stage interfaces into numbered locations.
procedure TGUSLChecker.CheckGlobals;
var Module:TGUSLModule;
    Index:TGUSLInt32;
    Global:TGUSLGlobalDeclaration;
    Variable,LengthVariable:TGUSLVariable;
    VariableType:TGUSLType;
    Default:TGUSLExpression;
    BufferCount,PushCount,SpecCount,SharedCount,InterfaceCount,NextBinding:TGUSLInt32;
    TextureCount,SamplerCount,CounterCount,UniformCount,Previous:TGUSLInt32;
    Stage:TGUSLStage;
    Specifier:TGUSLSPIRVSpecifier;
    Storage:TGUSLUInt32;
    StencilMode,WorkgroupMode:boolean;

 // Members of a block without an instance enter the surrounding scope.
 procedure RegisterBlockMembers;
 var MemberIndex:TGUSLInt32;
     Member:TGUSLVariable;
 begin
  for MemberIndex:=0 to Variable.VariableType.Struct.Count-1 do begin
   Member:=TGUSLVariable(NewNode(TGUSLVariable.Create,Variable));
   Member.BlockOwner:=Variable;
   Member.Name:=Variable.VariableType.Struct[MemberIndex]^.Name;
   if (assigned(fGlobals.FindHere(Member.Name)) or (fFunctions.IndexOf(string(Member.Name))>=0)) or
      (fStructs.IndexOf(string(Member.Name))>=0) then begin
    Fail(Member,'Duplicate block member name "'+string(Member.Name)+'" in the global scope');
   end;
   fGlobals.Add(Member);
  end;
 end;

 // Reserve explicit bindings from every module before allocating automatic slots.
 function Occupied(const aVariable:TGUSLVariable;const aBinding:TGUSLInt32;const aAllowImageAliases:boolean):boolean;
 var Declaration:TGUSLGlobalDeclaration;
 begin
  for Declaration in fGlobalDeclarations do begin
   if (Declaration.Variable<>aVariable) and (Declaration.Variable.DescriptorSet=aVariable.DescriptorSet) and
      (Declaration.Variable.DescriptorBinding=aBinding) then begin
    // Different views into a Vulkan image table share one descriptor set layout binding.
    if (aAllowImageAliases and (fTarget=TGUSLTarget.SPIRV)) and
       ((aVariable.Kind in [TGUSLVariableKind.SampledImage,TGUSLVariableKind.Texture,TGUSLVariableKind.StorageImage]) and
        (Declaration.Variable.Kind=aVariable.Kind)) and
       ((Declaration.Variable.DescriptorLength=aVariable.DescriptorLength) and
        (Declaration.Variable.TextureType.IsAttachment=aVariable.TextureType.IsAttachment)) and
       ((Declaration.Variable.TextureType.Shape=TGUSLTextureShape.TextureBuffer)=(aVariable.TextureType.Shape=TGUSLTextureShape.TextureBuffer)) then begin
     continue;
    end;
    result:=true;
    exit;
   end;
  end;
  result:=false;
 end;

 // Assign the next binding slot within the variable's storage class.
 procedure Append(var aVariables:TGUSLVariables;var aCount:TGUSLInt32);
 begin
  Variable.Slot:=aCount;
  if length(aVariables)<=aCount then begin
   SetLength(aVariables,(aCount*2)+16);
  end;
  aVariables[aCount]:=Variable;
  inc(aCount);
 end;

 // Atomic counter bindings are independent of all descriptor binding points.
 procedure AddCounter;
 var PreviousIndex:TGUSLInt32;
     Start,Limit,PreviousEnd:TGUSLInt64;
     Other:TGUSLVariable;
 begin
  if fTarget<>TGUSLTarget.GLSL then begin
   Fail(Variable,'OpenGL atomic counter buffers require the desktop GLSL backend');
  end;
  if fOptions.GLSLVersion<TGUSLGLSLVersion.GLSL420 then begin
   Fail(Variable,'Atomic counters require GLSL 420');
  end;
  Start:=0;
  for PreviousIndex:=0 to Index-1 do begin
   Other:=fGlobalDeclarations[PreviousIndex].Variable;
   if (Other.Kind=TGUSLVariableKind.AtomicCounter) and (Other.BufferIndex=Variable.BufferIndex) then begin
    Start:=Other.CounterOffset;
    if Other.Name<>'' then begin
     inc(Start,4*TGUSLInt64(max(1,Other.DescriptorLength)));
    end;
   end;
  end;
  if Variable.CounterOffset>=0 then begin
   Start:=Variable.CounterOffset;
  end;
  if ((Start and 3)<>0) or (Start>high(TGUSLInt32)) then begin
   Fail(Variable,'Atomic counter offsets must be four-byte aligned and fit in 32 bits');
  end;
  Variable.CounterOffset:=Start;
  if Variable.Name='' then begin
   exit;
  end;

  Limit:=Start+(4*TGUSLInt64(max(1,Variable.DescriptorLength)));
  if Limit>high(TGUSLInt32) then begin
   Fail(Variable,'Atomic counter range exceeds the 32-bit buffer size');
  end;
  for PreviousIndex:=0 to CounterCount-1 do begin
   Other:=fProgram.fAtomicCounters[PreviousIndex];
   PreviousEnd:=Other.CounterOffset+(4*TGUSLInt64(max(1,Other.DescriptorLength)));
   if (Other.BufferIndex=Variable.BufferIndex) and ((Start<PreviousEnd) and (Other.CounterOffset<Limit)) then begin
    Fail(Variable,'Overlapping atomic counters at binding '+IntToStr(Variable.BufferIndex));
   end;
  end;
  Variable.ReadOnly:=true;
  Variable.VariableType:=TGUSLType.VoidType;
  Append(fProgram.fAtomicCounters,CounterCount);
  fGlobals.Add(Variable);
 end;

 procedure AddInterface(const aRoot:TGUSLVariable);
 var Location,FeedbackOffset:TGUSLInt64;

  procedure Field(const aName:TGUSLUTF8String;const aType:TGUSLType;const aFlat:boolean;const aInterpolation:TGUSLInterpolations);
  var Index:TGUSLInt32;
      Leaf,Other:TGUSLVariable;
      Varying,GLVertexInput:boolean;
      Locations:TGUSLInt64;

   procedure CheckType(const aValue:TGUSLType);
   var Member:TGUSLInt32;
   begin
    if aValue.IsStruct then begin
     for Member:=0 to aValue.Struct.Count-1 do begin
      CheckType(aValue.Struct[Member]^.MemberType);
     end;
    end else begin
     if (not aRoot.MeshBuiltin) and
        not (aValue.Base in [TGUSLBase.Float,TGUSLBase.Int,TGUSLBase.UInt,TGUSLBase.Double_,TGUSLBase.Int64_,TGUSLBase.UInt64_]) then begin
      Fail(aRoot,'Stage locations require floating-point or integer components');
     end;

     if (Varying and (aValue.IsInteger or (aValue.Base=TGUSLBase.Double_))) and ((not aFlat) and not aRoot.MeshBuiltin) then begin
      Fail(aRoot,'An integer or double varying requires flat interpolation');
     end;
     if ((Stage=TGUSLStage.Fragment) and (aRoot.Kind=TGUSLVariableKind.Output)) and
        (aValue.Matrix or (aValue.ScalarBytes>4)) then begin
      Fail(aRoot,'Fragment colors require 32-bit scalar or vector elements');
     end;
    end;
   end;
  begin
   Varying:=((Stage in [TGUSLStage.Vertex,TGUSLStage.Mesh]) and (aRoot.Kind=TGUSLVariableKind.Output)) or
            ((Stage=TGUSLStage.Fragment) and (aRoot.Kind=TGUSLVariableKind.Input));
   if aType.IsStruct and (aType.ArrayLength=0) then begin
    for Index:=0 to aType.Struct.Count-1 do begin
     if Varying then begin
      Field(aName+'.'+aType.Struct[Index]^.Name,aType.Struct[Index]^.MemberType,aFlat or aType.Struct[Index]^.Flat,
            aInterpolation+aType.Struct[Index]^.Interpolation);
     end else begin
      Field(aName+'.'+aType.Struct[Index]^.Name,aType.Struct[Index]^.MemberType,aFlat,aInterpolation);
     end;
    end;
    exit;
   end;

   // Component and color indices narrow a single interface location.
   CheckType(aType);
   if aRoot.LocationComponent>=0 then begin
    if (((aRoot.LocationComponent>3) or aRoot.VariableType.IsStruct) or aType.Matrix) or
       (((aType.ScalarBytes=8) and odd(aRoot.LocationComponent)) or
        ((aRoot.LocationComponent+((aType.ScalarBytes div 4)*aType.Size))>4)) then begin
     Fail(aRoot,'The component range must fit a four-component location');
    end;
   end;
   if (aRoot.ColorIndex>=0) and (((Stage<>TGUSLStage.Fragment) or (aRoot.Kind<>TGUSLVariableKind.Output)) or (aRoot.ColorIndex>1)) then begin
    Fail(aRoot,'A color index is 0 or 1 on a fragment output');
   end;

   // Vertex attributes and interpolated varyings use different location-count rules.
   GLVertexInput:=((fTarget=TGUSLTarget.GLSL) and (Stage=TGUSLStage.Vertex)) and (aRoot.Kind=TGUSLVariableKind.Input);
   Locations:=aType.InterfaceLocations(GLVertexInput);
   if aFlat and not Varying then begin
    Fail(aRoot,'Only varyings can specify flat interpolation');
   end;
   if (aInterpolation<>[]) and (((not Varying) or aFlat) or
      (aRoot.PerPrimitive or ([TGUSLInterpolation.Centroid,TGUSLInterpolation.Sample]<=aInterpolation))) then begin
    Fail(aRoot,'Incompatible varying interpolation qualifiers');
   end;
   if TGUSLInterpolation.Sample in aInterpolation then begin
    Require(aRoot,TGUSLCapability.SampleRateShading,'Sample interpolation');
   end;

   // Overlapping locations may carry disjoint components with matching interpolation.
   if ((Location+Locations)-1)>high(TGUSLInt32) then begin
    Fail(aRoot,'Interface location exceeds the 32-bit range');
   end;
   for Index:=0 to InterfaceCount-1 do begin
    Other:=fProgram.fStageVariables[Index];
    if (((not aRoot.MeshBuiltin) and not Other.MeshBuiltin) and
        ((Other.Kind=aRoot.Kind) and (max(0,Other.ColorIndex)=max(0,aRoot.ColorIndex)))) and
       ((Location<(Other.Location+Other.VariableType.InterfaceLocations(GLVertexInput))) and (Other.Location<(Location+Locations))) then begin
     if ((((aRoot.LocationComponent<0) and (Other.LocationComponent<0)) or (Other.VariableType.Matrix or aType.Matrix)) or
         ((Other.VariableType.IsStruct or aType.IsStruct) or (Other.VariableType.Base<>aType.Base))) or
        (((Other.Flat<>aFlat) or (Other.Interpolation<>aInterpolation)) or
         ((max(0,Other.LocationComponent)<(max(0,aRoot.LocationComponent)+((aType.ScalarBytes div 4)*aType.Size))) and
          (max(0,aRoot.LocationComponent)<(max(0,Other.LocationComponent)+((Other.VariableType.ScalarBytes div 4)*Other.VariableType.Size))))) then begin
      Fail(aRoot,'Duplicate interface location '+IntToStr(Location));
     end;
    end;
   end;

   // Each reflected field retains the root declaration and its own interface type.
   if aRoot.VariableType.IsStruct and (aRoot.VariableType.ArrayLength=0) then begin
    Leaf:=TGUSLVariable(fProgram.fArena.Own(TGUSLVariable.Create));
    Leaf.Kind:=aRoot.Kind;
    Leaf.Name:=aName;
    Leaf.VariableType:=aType;
    Leaf.IsArray:=aRoot.IsArray;
    Leaf.PerPrimitive:=aRoot.PerPrimitive;
   end else begin
    Leaf:=aRoot;
   end;
   Leaf.Flat:=aFlat;
   Leaf.InvariantOutput:=aRoot.InvariantOutput;
   Leaf.Interpolation:=aInterpolation;
   Leaf.Location:=Location;
   Leaf.LocationComponent:=aRoot.LocationComponent;
   Leaf.ColorIndex:=aRoot.ColorIndex;
   if FeedbackOffset>=0 then begin
    if aRoot.VariableType.IsStruct and (aRoot.VariableType.ArrayLength=0) then begin
    FeedbackOffset:=(((FeedbackOffset+aType.ScalarAlignment)-1) div aType.ScalarAlignment)*aType.ScalarAlignment;
    end;
    if (FeedbackOffset mod aType.ScalarAlignment)<>0 then begin
     Fail(aRoot,'Transform feedback offset must align the captured scalar type');
    end;
    Leaf.FeedbackBuffer:=aRoot.FeedbackBuffer;
    Leaf.FeedbackOffset:=FeedbackOffset;
    inc(FeedbackOffset,aType.FeedbackBytes);
    if FeedbackOffset>high(TGUSLInt32) then begin
     Fail(aRoot,'Transform feedback range exceeds the 32-bit buffer size');
    end;
   end;
   Leaf.Root:=aRoot;
   Leaf.Slot:=InterfaceCount;
   if InterfaceCount=length(fProgram.fStageVariables) then begin
    SetLength(fProgram.fStageVariables,(InterfaceCount*2)+8);
   end;
   fProgram.fStageVariables[InterfaceCount]:=Leaf;
   inc(InterfaceCount);
   inc(Location,Locations);
  end;
 begin
  aRoot.Slot:=InterfaceCount;
  FeedbackOffset:=aRoot.FeedbackOffset;
  Location:=aRoot.Location;
  SetLength(fProgram.fStageRoots,length(fProgram.fStageRoots)+1);
  fProgram.fStageRoots[length(fProgram.fStageRoots)-1]:=aRoot;
  Field(aRoot.Name,aRoot.VariableType,aRoot.Flat,aRoot.Interpolation);
 end;

 procedure MeshOutput(const aName:TGUSLUTF8String;const aType:TGUSLType;const aPrimitive:boolean;const aBuiltinID:TGUSLUInt32);
 var Output:TGUSLVariable;
 begin
  Output:=TGUSLVariable(fProgram.fArena.Own(TGUSLVariable.Create));
  Output.Name:=aName;
  Output.Kind:=TGUSLVariableKind.Output;
  Output.VariableType:=aType;
  Output.MeshBuiltin:=true;
  Output.MeshBuiltinID:=aBuiltinID;
  Output.WriteOnly:=true;
  Output.IsArray:=true;
  Output.PerPrimitive:=aPrimitive;
  Output.Location:=-1;
  AddInterface(Output);
  fGlobals.Add(Output);
 end;

 procedure AddRayGlobal(const aVariable:TGUSLVariable);
 begin
  aVariable.Slot:=length(fProgram.fRayGlobals);
  SetLength(fProgram.fRayGlobals,aVariable.Slot+1);
  fProgram.fRayGlobals[aVariable.Slot]:=aVariable;
 end;

 procedure RayBuiltin(const aName:TGUSLUTF8String;const aType:TGUSLType;const aBuiltin:TGUSLInt32);
 var BuiltinVariable:TGUSLVariable;
 begin
  BuiltinVariable:=TGUSLVariable(fProgram.fArena.Own(TGUSLVariable.Create));
  BuiltinVariable.Name:=aName;
  BuiltinVariable.VariableType:=aType;
  BuiltinVariable.Kind:=TGUSLVariableKind.RayBuiltin;
  BuiltinVariable.ReadOnly:=true;
  BuiltinVariable.Location:=aBuiltin;
  AddRayGlobal(BuiltinVariable);
  fGlobals.Add(BuiltinVariable);
 end;

begin

 NextBinding:=0;
 TextureCount:=0;
 SamplerCount:=0;
 fProgram.fUsesArgumentBuffers:=(fTarget=TGUSLTarget.Metal) and fOptions.MSLArgumentBuffers;
 SetLength(fProgram.fDescriptors,length(fGlobalDeclarations));
 BufferCount:=0;
 PushCount:=0;
 SpecCount:=0;
 SharedCount:=0;
 InterfaceCount:=0;
 CounterCount:=0;
 UniformCount:=0;
 Stage:=fProgram.fEntryPoint.Stage;
 StencilMode:=false;
 WorkgroupMode:=false;
 for Module in fDependencyModules do begin
  if Module.InvariantPosition and (Stage<>TGUSLStage.Vertex) then begin
   Fail(Module,'invariant gl_Position requires a vertex entry point');
  end;
  for Specifier in Module.SPIRVModes do begin
   CheckSpecifier(Module,Specifier);
   if Specifier.Name='StencilRefReplacingEXT' then begin
    if (Stage<>TGUSLStage.Fragment) or StencilMode then begin
     Fail(Module,'StencilRefReplacingEXT requires a fragment entry and can occur only once');
    end;
    StencilMode:=true;
   end else if ((Specifier.Name='LocalSize') or (Specifier.Name='LocalSizeId')) or (Specifier.Name='TileShadingRateQCOM') then begin
    if WorkgroupMode or not (Stage in [TGUSLStage.Compute,TGUSLStage.Task,TGUSLStage.Mesh]) then begin
     Fail(Module,'A workgroup entry can have one workgroup size mode');
    end;
    WorkgroupMode:=true;
    if Specifier.Name='TileShadingRateQCOM' then begin
     if Stage<>TGUSLStage.Compute then begin
      Fail(Module,'Tile shading rate requires a compute entry point');
     end;
    end else begin
     if (Specifier.Name='LocalSizeId') and (fOptions.Version<TGUSLSPIRVVersion.SPIRV16) then begin
      Fail(Module,'LocalSizeId requires the Vulkan 1.3 target');
     end;
     for Index:=0 to 2 do begin
      if (fProgram.EntryPoint.KernelSizes[Index].Name<>'') or
         (fProgram.EntryPoint.KernelSizes[Index].Value<>Specifier.Arguments[Index].WordValue) then begin
       Fail(Module,'The SPIR-V workgroup size must match the entry point dimensions');
      end;
     end;
    end;
   end;
  end;
 end;
 if Stage in GUSLRayStages then begin
  RayBuiltin('launchID',TGUSLType.Make(TGUSLBase.UInt,3),5319);
  RayBuiltin('launchSize',TGUSLType.Make(TGUSLBase.UInt,3),5320);
  if Stage in [TGUSLStage.Intersection,TGUSLStage.AnyHit,TGUSLStage.ClosestHit,TGUSLStage.Miss] then begin
   RayBuiltin('worldRayOrigin',TGUSLType.Vec(3),5321);
   RayBuiltin('worldRayDirection',TGUSLType.Vec(3),5322);
   RayBuiltin('rayTMin',TGUSLType.FloatType,5325);
   RayBuiltin('rayTMax',TGUSLType.FloatType,5326);
   RayBuiltin('incomingRayFlags',TGUSLType.UIntType,5351);
  end;
  if Stage in [TGUSLStage.Intersection,TGUSLStage.AnyHit,TGUSLStage.ClosestHit] then begin
   RayBuiltin('instanceID',TGUSLType.UIntType,6);
   RayBuiltin('primitiveID',TGUSLType.UIntType,7);
   RayBuiltin('instanceCustomIndex',TGUSLType.UIntType,5327);
   RayBuiltin('geometryIndex',TGUSLType.UIntType,5352);
   RayBuiltin('objectToWorld',TGUSLType.Make(TGUSLBase.Float,4,true),5330);
   RayBuiltin('worldToObject',TGUSLType.Make(TGUSLBase.Float,4,true),5331);
   RayBuiltin('objectRayOrigin',TGUSLType.Vec(3),5323);
   RayBuiltin('objectRayDirection',TGUSLType.Vec(3),5324);
  end;
  if Stage in [TGUSLStage.AnyHit,TGUSLStage.ClosestHit] then begin
   RayBuiltin('hitKind',TGUSLType.UIntType,5333);
  end;
 end;
 if Stage=TGUSLStage.Mesh then begin
  MeshOutput('meshPosition',TGUSLType.Vec(4),false,0);
  MeshOutput('primitiveIndices',TGUSLType.Make(TGUSLBase.UInt,ord(fProgram.fEntryPoint.Topology)+1),true,
             5294+ord(fProgram.fEntryPoint.Topology));
  if fTarget=TGUSLTarget.SPIRV then begin
   MeshOutput('meshPointSize',TGUSLType.FloatType,false,1);
   MeshOutput('primitiveID',TGUSLType.IntType,true,7);
   MeshOutput('primitiveLayer',TGUSLType.IntType,true,9);
   MeshOutput('primitiveViewportIndex',TGUSLType.IntType,true,10);
   MeshOutput('primitiveCull',TGUSLType.BoolType,true,5299);

   VariableType:=TGUSLType.FloatType;
   if fProgram.EntryPoint.ClipDistanceCount>0 then begin
    Require(fProgram.EntryPoint,TGUSLCapability.ClipDistance,'Mesh clip distances');
    VariableType.ArrayLength:=fProgram.EntryPoint.ClipDistanceCount;
    MeshOutput('meshClipDistance',VariableType,false,3);
   end;
   if fProgram.EntryPoint.CullDistanceCount>0 then begin
    Require(fProgram.EntryPoint,TGUSLCapability.CullDistance,'Mesh cull distances');
    VariableType.ArrayLength:=fProgram.EntryPoint.CullDistanceCount;
    MeshOutput('meshCullDistance',VariableType,false,4);
   end;
  end else if (fProgram.EntryPoint.ClipDistanceCount>0) or (fProgram.EntryPoint.CullDistanceCount>0) then begin
   Fail(fProgram.EntryPoint,'Mesh distance outputs require the Vulkan backend');
  end;
 end;
 fModule:='';

 for Index:=0 to length(fGlobalDeclarations)-1 do begin

  Global:=fGlobalDeclarations[Index];
  Variable:=Global.Variable;

  if Variable.Kind=TGUSLVariableKind.HostParam then begin
   if (assigned(fGlobals.FindHere(Variable.Name)) or (fFunctions.IndexOf(string(Variable.Name))>=0)) or
      (fStructs.IndexOf(string(Variable.Name))>=0) then begin
    Fail(Variable,'Duplicate parameter name "'+string(Variable.Name)+'"');
   end;
   fGlobals.Add(Variable);
   continue;
  end;
  if Variable.Kind=TGUSLVariableKind.AtomicCounter then begin
   if (assigned(fGlobals.FindHere(Variable.Name)) or (fFunctions.IndexOf(string(Variable.Name))>=0)) or
      (fStructs.IndexOf(string(Variable.Name))>=0) then begin
    Fail(Variable,'Duplicate atomic counter name "'+string(Variable.Name)+'"');
   end;
   AddCounter;
   continue;
  end;
  if Variable.FeedbackBuffer>=0 then begin
   if (Stage<>TGUSLStage.Vertex) or (fTarget=TGUSLTarget.Metal) then begin
    Fail(Variable,'Transform feedback requires a Vulkan or OpenGL vertex shader');
   end;
   if fTarget=TGUSLTarget.SPIRV then begin
    Require(Variable,TGUSLCapability.TransformFeedback,'Vertex transform feedback');
   end;
   if ((Variable.FeedbackOffset>=0) and ((Variable.FeedbackOffset and 3)<>0)) or
      ((Variable.FeedbackStride>=0) and ((Variable.FeedbackStride and 3)<>0)) then begin
    Fail(Variable,'Transform feedback offsets and strides must be four-byte aligned');
   end;
   if Variable.Name='' then begin
    continue;
   end;
  end;

  if Variable.Kind in [TGUSLVariableKind.Texture,TGUSLVariableKind.SampledImage,TGUSLVariableKind.StorageImage] then begin
   if (Variable.TextureType.Shape=TGUSLTextureShape.TextureRect) and (fTarget<>TGUSLTarget.GLSL) then begin
    Fail(Variable,'Rectangle textures require desktop GLSL');
   end;
   if ((fTarget=TGUSLTarget.Metal) and Variable.TextureType.Shadow) and
      (Variable.TextureType.Shape in [TGUSLTextureShape.Texture1D,TGUSLTextureShape.Texture1DArray]) then begin
    Fail(Variable,'Metal has no one-dimensional depth texture');
   end;
  end;
  if (assigned(fGlobals.FindHere(Variable.Name)) or (fFunctions.IndexOf(string(Variable.Name))>=0)) or
     ((Variable.BlockNames=TGUSLBlockNames.TypeAndInstance) and (fStructs.IndexOf(string(Variable.Name))>=0)) then begin
   Fail(Variable,'"'+String(Variable.Name)+'" is there already');
  end;

  if Global.TypeName='T' then begin
   Fail(Global,'T is a type only in a generic function');
  end;

  if Variable.Kind=TGUSLVariableKind.StorageImage then begin
   if Variable.ImageFormat=TGUSLImageFormat.Unknown then begin
    if Variable.TextureType.Base in [TGUSLBase.Int64_,TGUSLBase.UInt64_] then begin
     Fail(Variable,'A 64-bit storage image requires r64i or r64ui');
    end;
    if fTarget<>TGUSLTarget.SPIRV then begin
     Fail(Variable,'A storage image on this backend requires an explicit format');
    end;
    VariableType:=TGUSLType.Make(Variable.TextureType.Base,4);
   end else begin
    VariableType:=TGUSLType.Make(GUSLImageFormatBase(Variable.ImageFormat),4);
   end;
   if Variable.ImageFormat in [TGUSLImageFormat.R64UI,TGUSLImageFormat.R64I] then begin
    if fTarget<>TGUSLTarget.SPIRV then begin
     Fail(Variable,'64-bit storage images require the Vulkan backend');
    end;
    Require(Variable,TGUSLCapability.Int64,'64-bit image components');
    Require(Variable,TGUSLCapability.ShaderImageInt64Atomics,'64-bit storage images');
   end;
   if (Variable.TextureType.Base<>TGUSLBase.Float) and (Variable.TextureType.Base<>VariableType.Base) then begin
    Fail(Variable,'Integer image type and storage format disagree');
   end;
  end else if Variable.Kind in [TGUSLVariableKind.SampledImage,TGUSLVariableKind.Texture,TGUSLVariableKind.Sampler] then begin
   if Variable.TextureType.IsAttachment then begin
    if (fTarget<>TGUSLTarget.SPIRV) or (Stage<>TGUSLStage.Fragment) then begin
     Fail(Variable,'Input attachments require a Vulkan fragment shader');
    end;
   end;
   // Resource handles can only appear as named operands of a sampling operation.
   VariableType:=TGUSLType.VoidType;
  end else begin
   if Variable=fProgram.fParamBlock then begin
    VariableType:=Variable.VariableType;
   end else begin
    VariableType:=TypeOfName(Global,Global.TypeName);
   end;
   if (Variable.BlockRowMajor and not Variable.DirectBlock) and (VariableType.Matrix or VariableType.IsStruct) then begin
    VariableType.RowMajorStorage:=true;
   end;
   if (Variable.DirectBlock and VariableType.Struct.HasRuntimeArray) and (Variable.Kind<>TGUSLVariableKind.Buffer) then begin
    Fail(Variable,'A runtime array requires a storage block');
   end;
   if (VariableType.IsStruct and VariableType.Struct.InterfaceBlock) and not Variable.DirectBlock then begin
    Fail(Variable,'An interface-block name is reserved for its own declaration');
   end;
   if Variable.Kind=TGUSLVariableKind.Shared then begin
    VariableType:=VariableType.WithDimensions(Variable.InnerLengths);
   end;

   if VariableType.IsVoid then begin
    Fail(Global,'A variable has a type other than void');
   end;
  end;

  if (VariableType.Base in [TGUSLBase.AccelerationStructure,TGUSLBase.RayQuery]) and
     (Variable.Kind<>TGUSLVariableKind.AccelerationStructure) then begin
   Fail(Variable,'Invalid storage for an opaque ray handle');
  end;
  Variable.VariableType:=VariableType;
  if Variable.Kind in [TGUSLVariableKind.Buffer,TGUSLVariableKind.AccelerationStructure,TGUSLVariableKind.SampledImage,
                       TGUSLVariableKind.Texture,TGUSLVariableKind.Sampler,TGUSLVariableKind.StorageImage,TGUSLVariableKind.UniformBuffer] then begin
   if Variable.DescriptorLength<>0 then begin
    Require(Variable,TGUSLCapability.DescriptorIndexing,'Descriptor arrays');
    if fTarget=TGUSLTarget.Metal then begin
     fProgram.fUsesArgumentBuffers:=true;
    end;
   end;
   if Variable.DescriptorBinding<0 then begin
    while Occupied(Variable,NextBinding,false) do begin
     inc(NextBinding);
    end;
    Variable.DescriptorBinding:=NextBinding;
    inc(NextBinding);
   end else if Occupied(Variable,Variable.DescriptorBinding,true) then begin
    Fail(Variable,'Duplicate descriptor in set '+IntToStr(Variable.DescriptorSet)+' at binding '+IntToStr(Variable.DescriptorBinding));
   end;
   Variable.Binding:=fProgram.fBindingCount;
   Variable.BufferIndex:=-1;
   Variable.TextureIndex:=-1;
   Variable.SamplerIndex:=-1;
   if Variable.Kind in [TGUSLVariableKind.Buffer,TGUSLVariableKind.AccelerationStructure,TGUSLVariableKind.UniformBuffer] then begin
    Variable.BufferIndex:=fProgram.fBufferBindingCount;
    if (fTarget=TGUSLTarget.GLSL) and (Variable.Kind=TGUSLVariableKind.Buffer) then begin
     // OpenGL gives each array element a separate consecutive buffer binding point.
     if (TGUSLInt64(Variable.BufferIndex)+max(1,Variable.DescriptorLength))>high(TGUSLInt32) then begin
      Fail(Variable,'Storage buffer bindings exceed the supported range');
     end;
     inc(fProgram.fBufferBindingCount,max(1,Variable.DescriptorLength));
    end else begin
     inc(fProgram.fBufferBindingCount);
    end;
   end else begin
    if Variable.Kind in [TGUSLVariableKind.SampledImage,TGUSLVariableKind.Texture,TGUSLVariableKind.StorageImage] then begin
     Variable.TextureIndex:=TextureCount;
     inc(TextureCount);
    end;
    if Variable.Kind in [TGUSLVariableKind.SampledImage,TGUSLVariableKind.Sampler] then begin
     Variable.SamplerIndex:=SamplerCount;
     inc(SamplerCount);
    end;
   end;
   fProgram.fDescriptors[Variable.Binding]:=Variable;
   inc(fProgram.fBindingCount);
  end;

  case Variable.Kind of
   TGUSLVariableKind.SPIRVGlobal:begin
    Variable.VariableType:=VariableType.WithDimensions(Variable.InnerLengths);
    CheckSpecifier(Variable,Variable.SPIRVStorage);
    Storage:=GUSLRegistryEnums[Variable.SPIRVStorage.RegistryIndex].Code;
    if Variable.DescriptorBinding>=0 then begin
     if not (Storage in [0,2,12]) then begin
      Fail(Variable,'Descriptor decorations require descriptor storage');
     end;
     if Occupied(Variable,Variable.DescriptorBinding,false) then begin
      Fail(Variable,'Duplicate descriptor in set '+IntToStr(Variable.DescriptorSet)+' at binding '+IntToStr(Variable.DescriptorBinding));
     end;
     Variable.Binding:=fProgram.fBindingCount;
     fProgram.fDescriptors[Variable.Binding]:=Variable;
     inc(fProgram.fBindingCount);
     Variable.BufferIndex:=-1;
     Variable.TextureIndex:=-1;
     Variable.SamplerIndex:=-1;
    end;
    if Storage=7 then begin
     Fail(Variable,'Function storage is local to a function');
    end else if Storage=5339 then begin
     if not (Stage in [TGUSLStage.Intersection,TGUSLStage.AnyHit,TGUSLStage.ClosestHit]) then begin
      Fail(Variable,'HitAttributeKHR requires a hit stage');
     end;
     Variable.ReadOnly:=Stage<>TGUSLStage.Intersection;
    end else begin
     Variable.ReadOnly:=Storage in [0,1,2,9];
    end;
    for Specifier in Variable.SPIRVDecorations do begin
     CheckSpecifier(Variable,Specifier);
     if (Specifier.Name='BuiltIn') and (Specifier.Arguments[0].WordValue=5014) then begin
      if ((Storage<>3) or not VariableType.Equals(TGUSLType.IntType)) or not StencilMode then begin
       Fail(Variable,'FragStencilRefEXT requires an int output and StencilRefReplacingEXT');
      end;
     end;
    end;
    if Storage=4172 then begin
     if Stage<>TGUSLStage.Fragment then begin
      Fail(Variable,'A tile image requires a fragment entry point');
     end;
     Variable.ReadOnly:=true;
    end;
    Variable.Slot:=length(fProgram.fSPIRVGlobals);
    SetLength(fProgram.fSPIRVGlobals,Variable.Slot+1);
    fProgram.fSPIRVGlobals[Variable.Slot]:=Variable;
   end;
   TGUSLVariableKind.UniformValue:begin
    if fTarget<>TGUSLTarget.GLSL then begin
     Fail(Variable,'Default-block uniforms require the OpenGL backend');
    end;
    VariableType.ArrayLength:=Variable.ArrayLength;
    VariableType.InnerLengths:=Variable.InnerLengths;
    Variable.VariableType:=VariableType;
    if Variable.Location>=0 then begin
     if ((Variable.Location+VariableType.UniformLocations)-1)>high(TGUSLInt32) then begin
      Fail(Variable,'Uniform locations exceed the 32-bit range');
     end;
     for Previous:=0 to UniformCount-1 do begin
      LengthVariable:=fProgram.fUniformValues[Previous];
      if (LengthVariable.Location>=0) and
         ((Variable.Location<(LengthVariable.Location+LengthVariable.VariableType.UniformLocations)) and
          (LengthVariable.Location<(Variable.Location+VariableType.UniformLocations))) then begin
       Fail(Variable,'Overlapping default-block uniform locations');
      end;
     end;
    end;
    Append(fProgram.fUniformValues,UniformCount);
   end;

   // A buffer: any type but bools, its binding its place among the buffers; 8- and 16-bit types need their storage
   TGUSLVariableKind.Buffer:begin
    if Variable.BlockLayout=TGUSLBlockLayout.Default_ then begin
     Variable.BlockLayout:=TGUSLBlockLayout.STD430;
    end;
    if (Variable.BlockLayout in [TGUSLBlockLayout.Shared_,TGUSLBlockLayout.Packed_]) and (fTarget<>TGUSLTarget.GLSL) then begin
     Fail(Variable,'Driver-defined storage layouts require OpenGL');
    end;
    if Variable.BlockLayout=TGUSLBlockLayout.Scalar then begin
     Require(Variable,TGUSLCapability.ScalarBlockLayout,'Scalar storage buffers');
     if fTarget=TGUSLTarget.GLSL then begin
      Fail(Variable,'Scalar storage layout is unavailable in desktop OpenGL');
     end;
    end;
    if VariableType.ContainsBool then begin
     Fail(Global,'A buffer holds no bools, which have no size the host knows');
    end;

    if VariableType.ContainsInt8 then begin
     Require(Global,TGUSLCapability.StorageBuffer8Bit,'A buffer of '+String(VariableType.Name));
    end;

    if VariableType.ContainsInt16 or VariableType.ContainsHalf then begin
     Require(Global,TGUSLCapability.StorageBuffer16Bit,'A buffer of '+String(VariableType.Name));
    end;

    Append(fProgram.fBuffers,BufferCount);
   end;

   // A push constant: a member of the block of the push constants, of 32-bit types
   TGUSLVariableKind.Push:begin
    if VariableType.IsStorageOnly or VariableType.ContainsHalf then begin
     Fail(Global,'A push constant has no types of eight or sixteen bits');
    end;

    if VariableType.ContainsBool then begin
     Fail(Global,'A push constant holds no bools, which have no size the host knows');
    end;

    Append(fProgram.fPushConstants,PushCount);
   end;

   // A spec constant: a bool, an int, a uint or a float with its value by default, its ID its place among them
   TGUSLVariableKind.Spec:begin
    if not (VariableType.IsScalar and (VariableType.Base in [TGUSLBase.Bool,TGUSLBase.Int,TGUSLBase.UInt,TGUSLBase.Float,TGUSLBase.Double_])) then begin
     Fail(Global,'A spec constant is a bool, an int, a uint, a float or a double');
    end;

    try
     Default:=ConvertTo(CheckExpression(Global.Default),VariableType,'The value of "'+string(Variable.Name)+'"');
     Global.Default:=Default;

     if Default is TGUSLLiteral then begin
      case TGUSLLiteral(Default).Kind of
       TGUSLLiteralKind.Bool:begin
        Variable.SpecInt:=ord(TGUSLLiteral(Default).BoolValue);
       end;
       TGUSLLiteralKind.Float,TGUSLLiteralKind.Double_:begin
        Variable.SpecFloat:=TGUSLLiteral(Default).FloatValue;
       end;
       else begin
        Variable.SpecInt:=TGUSLLiteral(Default).IntValue;
       end;
      end;
     end else if ((VariableType.Base in [TGUSLBase.Float,TGUSLBase.Double_]) and (Default is TGUSLUnary)) and
                 ((TGUSLUnary(Default).Operator_ in [TGUSLUnaryOperator.Negate,TGUSLUnaryOperator.Plus]) and
                  (TGUSLUnary(Default).Operand is TGUSLLiteral)) then begin
      Variable.SpecFloat:=LiteralValue(Default);
     end else if (VariableType.Base=TGUSLBase.Int) and IsIntLiteral(Default) then begin
      Variable.SpecInt:=round(LiteralValue(Default));
     end else begin
      FailAtStart(Default,'The value of a spec constant is a number, true or false');
     end;

     if (VariableType.Base=TGUSLBase.Int) and ((Variable.SpecInt<low(TGUSLInt32)) or (Variable.SpecInt>high(TGUSLInt32))) then begin
      FailAtStart(Default,'The value of "'+string(Variable.Name)+'" is no int');
     end;
    except
     on Error:EGUSLError do begin
      if not assigned(fDiagnostics) then begin
       raise;
      end;
      fDiagnostics.Add(Error);
      // Shared arrays and workgroups still need a positive extent while checking the rest of the shader.
      Variable.SpecInt:=1;
     end;
    end;

    Append(fProgram.fSpecs,SpecCount);
   end;

   TGUSLVariableKind.Input,TGUSLVariableKind.Output:begin
    if Variable.InvariantOutput then begin
     if Variable.Kind<>TGUSLVariableKind.Output then begin
      Fail(Variable,'invariant requires a stage output');
     end;
     if fTarget=TGUSLTarget.Metal then begin
      Fail(Variable,'Metal supports invariant on the vertex position');
     end;
    end;
    VariableType.ArrayLength:=Variable.ArrayLength;
    VariableType.InnerLengths:=Variable.InnerLengths;
    Variable.VariableType:=VariableType;
    if not (Stage in [TGUSLStage.Vertex,TGUSLStage.Fragment,TGUSLStage.Mesh]) then begin
     Fail(Variable,'Stage inputs and outputs require a graphics entry point');
    end;
    if (Stage=TGUSLStage.Mesh) and (Variable.Kind=TGUSLVariableKind.Input) then begin
     Fail(Variable,'A mesh stage receives its inputs from resources and its task payload');
    end;
    if Variable.IsArray<>(Stage=TGUSLStage.Mesh) then begin
     Fail(Variable,'Only mesh outputs are declared as unsized arrays');
    end;
    if Variable.PerPrimitive and not ((Stage=TGUSLStage.Mesh) or
       ((Stage=TGUSLStage.Fragment) and (Variable.Kind=TGUSLVariableKind.Input))) then begin
     Fail(Variable,'perPrimitive requires a mesh output or a fragment input');
    end;
    if Variable.Location<0 then begin
     if not VariableType.IsStruct then begin
      Fail(Variable,'A scalar or vector interface needs an explicit location');
     end;
     Variable.Location:=0;
    end;
    if Variable.PerPrimitive then begin
     Require(Variable,TGUSLCapability.MeshShader,'A per-primitive interface');
    end;
    Variable.WriteOnly:=Stage=TGUSLStage.Mesh;
    AddInterface(Variable);
   end;
   TGUSLVariableKind.SampledImage,TGUSLVariableKind.Texture,TGUSLVariableKind.Sampler:begin
    Variable.ReadOnly:=true;
   end;
   TGUSLVariableKind.StorageImage:begin
    if Variable.TextureType.Multisampled then begin
     if fTarget=TGUSLTarget.SPIRV then begin
      Require(Variable,TGUSLCapability.StorageImageMultisample,'Multisampled storage images');
    end else if (fTarget=TGUSLTarget.Metal) and not Variable.ReadOnly then begin
      Fail(Variable,'Metal multisample textures require readonly access');
     end;
    end;
   end;
   TGUSLVariableKind.UniformBuffer:begin
    Variable.ReadOnly:=true;
    if VariableType.ContainsBool or VariableType.ContainsHalf or VariableType.ContainsInt8 or VariableType.ContainsInt16 or
       (VariableType.Base in [TGUSLBase.RayQuery,TGUSLBase.AccelerationStructure,TGUSLBase.Generic]) then begin
     Fail(Variable,'Uniform blocks require 32-bit floats or 32-bit or 64-bit integers');
    end;
    if Variable.BlockLayout=TGUSLBlockLayout.Default_ then begin
     if TGUSLCapability.UniformBufferStandardLayout in fOptions.Capabilities then begin
      Variable.BlockLayout:=TGUSLBlockLayout.STD430;
     end else begin
      Variable.BlockLayout:=TGUSLBlockLayout.STD140;
     end;
    end;
    if Variable.BlockLayout=TGUSLBlockLayout.STD430 then begin
     Require(Variable,TGUSLCapability.UniformBufferStandardLayout,'std430 uniform blocks');
    end else if (Variable.BlockLayout in [TGUSLBlockLayout.Shared_,TGUSLBlockLayout.Packed_]) and (fTarget<>TGUSLTarget.GLSL) then begin
     Fail(Variable,'Driver-defined uniform layouts require OpenGL');
    end else if Variable.BlockLayout=TGUSLBlockLayout.Scalar then begin
     Require(Variable,TGUSLCapability.ScalarBlockLayout,'Scalar uniform blocks');
    end;
   end;
   TGUSLVariableKind.AccelerationStructure:begin
    if (fOptions.Capabilities*[TGUSLCapability.RayQuery,TGUSLCapability.RayTracingPipeline])=[] then begin
     Fail(Variable,'An acceleration structure requires RayQuery or RayTracingPipeline');
    end;
    Variable.ReadOnly:=true;
    AddRayGlobal(Variable);
   end;
   TGUSLVariableKind.RayPayloadIn,TGUSLVariableKind.RayPayloadOut,TGUSLVariableKind.HitAttribute,
   TGUSLVariableKind.CallableIn,TGUSLVariableKind.CallableOut,TGUSLVariableKind.ShaderRecord:begin
    if not (Stage in GUSLRayStages) then begin
     Fail(Variable,'A ray interface requires a ray tracing pipeline stage');
    end;
    case Variable.Kind of
     TGUSLVariableKind.RayPayloadIn:begin
      if not (Stage in [TGUSLStage.Miss,TGUSLStage.AnyHit,TGUSLStage.ClosestHit]) then begin
       Fail(Variable,'This stage has no incoming ray payload');
      end;
     end;
     TGUSLVariableKind.RayPayloadOut:begin
      if not (Stage in [TGUSLStage.RayGen,TGUSLStage.Miss,TGUSLStage.ClosestHit]) then begin
       Fail(Variable,'This stage cannot trace another ray');
      end;
     end;
     TGUSLVariableKind.CallableIn:begin
      if Stage<>TGUSLStage.Callable then begin
       Fail(Variable,'Incoming callable data requires a callable stage');
      end;
     end;
     TGUSLVariableKind.CallableOut:begin
      if not (Stage in [TGUSLStage.RayGen,TGUSLStage.ClosestHit,TGUSLStage.Miss,TGUSLStage.Callable]) then begin
       Fail(Variable,'This stage cannot execute a callable');
      end;
     end;
     TGUSLVariableKind.HitAttribute:begin
      if not (Stage in [TGUSLStage.AnyHit,TGUSLStage.Intersection,TGUSLStage.ClosestHit]) then begin
       Fail(Variable,'This stage has no hit attributes');
      end;
      Variable.ReadOnly:=Stage<>TGUSLStage.Intersection;
     end;
     TGUSLVariableKind.ShaderRecord:begin
      if not VariableType.IsStruct then begin
       Fail(Variable,'Shader record data requires a struct');
      end;
      Variable.ReadOnly:=true;
     end;
     else begin
     end;
    end;
    if (VariableType.IsStorageOnly or VariableType.ContainsHalf) or VariableType.ContainsBool then begin
     Fail(Variable,'Ray interface fields require 32-bit numeric types');
    end;
    if not (Variable.Kind in [TGUSLVariableKind.RayPayloadOut,TGUSLVariableKind.CallableOut]) then begin
     for LengthVariable in fProgram.fRayGlobals do begin
      if LengthVariable.Kind=Variable.Kind then begin
       Fail(Variable,'Duplicate ray interface declaration');
      end;
     end;
    end;
    AddRayGlobal(Variable);
   end;
   TGUSLVariableKind.Payload:begin
    if not (Stage in [TGUSLStage.Task,TGUSLStage.Mesh]) then begin
     Fail(Variable,'A payload requires a task or mesh entry point');
    end;
    if assigned(fProgram.fPayload) then begin
     Fail(Variable,'A stage has at most one task payload');
    end;
    if not VariableType.IsStruct then begin
     Fail(Variable,'A task payload must be a struct');
    end;
    if VariableType.ContainsBool then begin
     Fail(Variable,'A portable payload uses integers for boolean fields');
    end;
    if VariableType.ContainsHalf then begin
     Require(Variable,TGUSLCapability.Float16,'A half-precision payload');
    end;
    Variable.ReadOnly:=Stage=TGUSLStage.Mesh;
    fProgram.fPayload:=Variable;
   end;

   // A shared array: of any type, its length a number or a spec constant of integers above nought; 8- and 16-bit
   // types and halves need their arithmetic there
   else begin
    if not (Stage in [TGUSLStage.Compute,TGUSLStage.Task,TGUSLStage.Mesh]) then begin
     Fail(Variable,'Shared storage requires a compute, task or mesh entry point');
    end;
    if VariableType.ContainsInt8 then begin
     Require(Global,TGUSLCapability.Int8,'A shared array of '+String(VariableType.Name));
    end;

    if VariableType.ContainsInt16 then begin
     Require(Global,TGUSLCapability.Int16,'A shared array of '+String(VariableType.Name));
    end;

    if VariableType.ContainsHalf then begin
     Require(Global,TGUSLCapability.Float16,'A shared array of '+String(VariableType.Name));
    end;

    if length(Global.LengthName)>0 then begin

     LengthVariable:=fGlobals.FindHere(Global.LengthName);

     if not ((assigned(LengthVariable) and (LengthVariable.Kind=TGUSLVariableKind.Spec)) and LengthVariable.VariableType.IsInteger) then begin
      raise EGUSLError.CreateAt(Global.LengthPosition,'The length of a shared array is a number or a spec constant of an int or a uint, declared before it',Global.Module);
     end;

     if LengthVariable.SpecInt<=0 then begin
      raise EGUSLError.CreateAt(Global.LengthPosition,'The spec constant "'+string(Global.LengthName)+'" is nought or less by default',Global.Module);
     end;

     Variable.ArraySpec:=LengthVariable;
     Variable.ArrayLength:=LengthVariable.SpecInt;

    end else begin
     if Global.LengthValue<=0 then begin
      raise EGUSLError.CreateAt(Global.LengthPosition,'A shared array is longer than nought',Global.Module);
     end;

     Variable.ArrayLength:=Global.LengthValue;
    end;

    Append(fProgram.fShareds,SharedCount);
   end;
  end;

  if Variable.BlockNames=TGUSLBlockNames.TypeOnly then begin
   if Variable<>fProgram.fParamBlock then begin
    RegisterBlockMembers;
   end;
  end else begin
   fGlobals.Add(Variable);
  end;

 end;

 SetLength(fProgram.fDescriptors,fProgram.fBindingCount);
 if fProgram.fUsesArgumentBuffers then begin
  for Index:=0 to fProgram.fBindingCount-1 do begin
   Variable:=fProgram.fDescriptors[Index];
   Previous:=0;
   while (Previous<Index) and (fProgram.fDescriptors[Previous].DescriptorSet<>Variable.DescriptorSet) do begin
    inc(Previous);
   end;
   if Previous=Index then begin
    Variable.ArgumentBuffer:=fProgram.fArgumentBufferCount;
    inc(fProgram.fArgumentBufferCount);
   end else begin
    Variable.ArgumentBuffer:=fProgram.fDescriptors[Previous].ArgumentBuffer;
   end;
   // Each descriptor has two available IDs, including the sampler of a combined image.
   if Variable.DescriptorBinding>(high(TGUSLInt32) div 2) then begin
    Fail(Variable,'Descriptor binding exceeds Metal argument ID range');
   end;
   Variable.ArgumentID:=Variable.DescriptorBinding*2;
  end;
 end;
 SetLength(fProgram.fBuffers,BufferCount);

 // Explicit push declarations keep their layout when the host changes the parameter storage option.
 for Index:=0 to length(fParamPushVariables)-1 do begin
  Variable:=fParamPushVariables[Index];
  fProgram.fParams[Index].PushConstantIndex:=PushCount;
  Append(fProgram.fPushConstants,PushCount);
 end;
 SetLength(fProgram.fPushConstants,PushCount);

 SetLength(fProgram.fSpecs,SpecCount);
 SetLength(fProgram.fShareds,SharedCount);
 SetLength(fProgram.fStageVariables,InterfaceCount);
 SetLength(fProgram.fAtomicCounters,CounterCount);
 SetLength(fProgram.fUniformValues,UniformCount);
 ResolveFeedbackBuffers;

end;

// Check the entry signature and the workgroup size of a compute stage.
procedure TGUSLChecker.CheckEntryPoint;
var SizeIndex:TGUSLInt32;
    Kernel:TGUSLFunction;
    Sizes:TGUSLKernelSizes;
    Size:PGUSLKernelSize;
    Variable:TGUSLVariable;
begin

 Kernel:=fProgram.fEntryPoint;
 if Kernel.Stage in GUSLRayStages then begin
  Require(Kernel,TGUSLCapability.RayTracingPipeline,'A ray tracing entry point');
  if (Kernel.Generic or (length(Kernel.Parameters)>0)) or (Kernel.ReturnTypeName<>'void') then begin
   Fail(Kernel,'A ray entry point returns void and has no parameters');
  end;
  CheckFunction(Kernel);
  exit;
 end;
 if Kernel.Stage=TGUSLStage.Mesh then begin
  Require(Kernel,TGUSLCapability.MeshShader,'A mesh entry point');
 end;
 if Kernel.Stage=TGUSLStage.Task then begin
  Require(Kernel,TGUSLCapability.TaskShader,'A task entry point');
 end;
 if Kernel.Stage in [TGUSLStage.Vertex,TGUSLStage.Fragment] then begin
  if Kernel.Generic or (length(Kernel.Parameters)>0) then begin
   Fail(Kernel,'A graphics entry point has no type or value parameters');
  end;
  if (Kernel.Stage=TGUSLStage.Vertex) and (Kernel.ReturnTypeName<>'vec4') then begin
   Fail(Kernel,'A vertex entry point returns the clip position as vec4');
  end;
  if (Kernel.Stage=TGUSLStage.Fragment) and (Kernel.ReturnTypeName<>'void') then begin
   Fail(Kernel,'A fragment entry point returns void and writes its declared outputs');
  end;
  CheckFunction(Kernel);
  exit;
 end;

 if (Kernel.Generic or (Kernel.ReturnTypeName<>'void')) or (length(Kernel.Parameters)<>0) then begin
  if Kernel.Stage=TGUSLStage.Compute then begin
   Fail(Kernel,'A kernel is void and has no parameters: kernel(x, y, z) void '+String(Kernel.Name)+'()');
  end else begin
   Fail(Kernel,'A task or mesh entry point returns void and has no parameters');
  end;
 end;

 // Validate all three kernel workgroup dimensions.
 Sizes:=Kernel.KernelSizes;
 for SizeIndex:=0 to 2 do begin

  Size:=@Sizes[SizeIndex];

  if length(Size^.Name)>0 then begin

   Variable:=fGlobals.FindHere(Size^.Name);

   if not ((assigned(Variable) and (Variable.Kind=TGUSLVariableKind.Spec)) and Variable.VariableType.Equals(TGUSLType.UIntType)) then begin
    raise EGUSLError.CreateAt(Size^.Position,'A size of the workgroup is a number or a spec constant of a uint','');
   end;

   if Variable.SpecInt<=0 then begin
    raise EGUSLError.CreateAt(Size^.Position,'The spec constant "'+String(Size^.Name)+'" is nought by default','');
   end;

   Size^.Spec:=Variable;
   Size^.Value:=Variable.SpecInt;

  end else if (Size^.Value<=0) or (Size^.Value>High(TGUSLUInt32)) then begin
   raise EGUSLError.CreateAt(Size^.Position,'A size of the workgroup is above nought','');
  end;

 end;

 Kernel.KernelSizes:=Sizes;
 CheckFunction(Kernel);

end;

// Follow mesh output counts through the checked call graph. Each bit denotes a possible
// state at a program point. Returns, breaks and continues leave their enclosing block.
procedure TGUSLChecker.CheckMeshOutputOrder;
const BeforeCounts=1;
      AfterCounts=2;
type TFlow=byte;
     TExits=record
      Returns:TFlow;
      Breaks:TFlow;
      Continues:TFlow;
     end;
     TSummary=record
      Known:boolean;
      Flow:TFlow;
     end;
     TFlowSummaries=array[0..3] of TSummary;
     TSummaries=array of TFlowSummaries;
var Summaries:TSummaries;

 function VisitFunction(const aFunction:TGUSLFunction;const aFlow:TFlow):TFlow; forward;

 function Expression(const aNode:TGUSLExpression;const aFlow:TFlow):TFlow;
 var Argument:TGUSLExpression;
     Call:TGUSLCall;
     Binary:TGUSLBinary;
     Variable:TGUSLVariable;
     Left:TFlow;
 begin
  result:=aFlow;
  if (result=0) or not assigned(aNode) then begin
   exit;
  end;
  if aNode is TGUSLAssignment then begin
   result:=Expression(TGUSLAssignment(aNode).Value,result);
   result:=Expression(TGUSLAssignment(aNode).Target,result);
   Variable:=RootVariable(TGUSLAssignment(aNode).Target);
   if (assigned(Variable) and (Variable.Kind=TGUSLVariableKind.Output)) and ((result and BeforeCounts)<>0) then begin
    Fail(aNode,'setMeshOutputs must precede every mesh output write');
   end;
  end else if aNode is TGUSLCall then begin
   Call:=TGUSLCall(aNode);
   for Argument in Call.Arguments do begin
    result:=Expression(Argument,result);
   end;
   if Call.Kind=TGUSLCallKind.Function_ then begin
    result:=VisitFunction(Call.Callee,result);
   end else if (Call.Kind=TGUSLCallKind.Builtin) and (Builtins[Call.Builtin].Code=TGUSLBuiltinCode.SetMeshOutputs) then begin
    if (result and AfterCounts)<>0 then begin
     Fail(Call,'setMeshOutputs may execute more than once');
    end;
    result:=AfterCounts;
   end;
  end else if aNode is TGUSLMember then begin
   result:=Expression(TGUSLMember(aNode).Target,result);
  end else if aNode is TGUSLIndex then begin
   result:=Expression(TGUSLIndex(aNode).Target,result);
   result:=Expression(TGUSLIndex(aNode).Index,result);
  end else if aNode is TGUSLConvert then begin
   result:=Expression(TGUSLConvert(aNode).Value,result);
  end else if aNode is TGUSLUnary then begin
   result:=Expression(TGUSLUnary(aNode).Operand,result);
  end else if aNode is TGUSLBinary then begin
   Binary:=TGUSLBinary(aNode);
   Left:=Expression(Binary.Left,result);
   result:=Expression(Binary.Right,Left);
   if Binary.Operator_ in [TGUSLBinaryOperator.LogicalOr,TGUSLBinaryOperator.LogicalAnd] then begin
    result:=result or Left;
   end;
  end else if aNode is TGUSLConditional then begin
   Left:=Expression(TGUSLConditional(aNode).Condition,result);
   result:=Expression(TGUSLConditional(aNode).IfTrue,Left) or Expression(TGUSLConditional(aNode).IfFalse,Left);
  end;
 end;

 function Statement(const aNode:TGUSLStatement;const aFlow:TFlow;var aExits:TExits):TFlow;
 var Child,Body:TGUSLStatement;
     Init,Condition,Step:TGUSLExpression;
     LoopExits:TExits;
     Seen,Pending,Branch:TFlow;
     Arm:TGUSLSwitchArm;
     HasDefault,TestAfterBody:boolean;
 begin
  result:=aFlow;
  if (result=0) or not assigned(aNode) then begin
   exit;
  end;
  if aNode is TGUSLBlock then begin
   for Child in TGUSLBlock(aNode).Statements do begin
    result:=Statement(Child,result,aExits);
   end;
  end else if aNode is TGUSLDeclaration then begin
   for Init in TGUSLDeclaration(aNode).Initializers do begin
    result:=Expression(Init,result);
   end;
  end else if aNode is TGUSLExpressionStatement then begin
   result:=Expression(TGUSLExpressionStatement(aNode).Expression,result);
  end else if aNode is TGUSLReturn then begin
   aExits.Returns:=aExits.Returns or Expression(TGUSLReturn(aNode).Value,result);
   result:=0;
  end else if aNode is TGUSLBreak then begin
   aExits.Breaks:=aExits.Breaks or result;
   result:=0;
  end else if aNode is TGUSLContinue then begin
   aExits.Continues:=aExits.Continues or result;
   result:=0;
  end else if aNode is TGUSLIf then begin
   Condition:=TGUSLIf(aNode).Condition;
   Branch:=Expression(Condition,result);
   if (Condition is TGUSLLiteral) then begin
    if TGUSLLiteral(Condition).BoolValue then begin
     result:=Statement(TGUSLIf(aNode).ThenPart,Branch,aExits);
    end else begin
     result:=Statement(TGUSLIf(aNode).ElsePart,Branch,aExits);
    end;
   end else begin
    result:=Statement(TGUSLIf(aNode).ThenPart,Branch,aExits) or Statement(TGUSLIf(aNode).ElsePart,Branch,aExits);
   end;
  end else if aNode is TGUSLSwitch then begin
   Branch:=Expression(TGUSLSwitch(aNode).Selector,result);
   Pending:=0;
   HasDefault:=false;
   FillChar(LoopExits,SizeOf(LoopExits),0);
   for Arm in TGUSLSwitch(aNode).Arms do begin
    HasDefault:=HasDefault or Arm.IsDefault;
    Pending:=Statement(Arm.Body,Branch or Pending,LoopExits);
   end;
   result:=Pending or LoopExits.Breaks;
   if not HasDefault then begin
    result:=result or Branch;
   end;
   aExits.Returns:=aExits.Returns or LoopExits.Returns;
   aExits.Continues:=aExits.Continues or LoopExits.Continues;
  end else if (aNode is TGUSLFor) or (aNode is TGUSLWhile) then begin
   TestAfterBody:=(aNode is TGUSLWhile) and TGUSLWhile(aNode).TestAfterBody;
   Step:=nil;
   if aNode is TGUSLFor then begin
    result:=Statement(TGUSLFor(aNode).Init,result,aExits);
    Condition:=TGUSLFor(aNode).Condition;
    Step:=TGUSLFor(aNode).Step;
    Body:=TGUSLFor(aNode).Body;
   end else begin
    Condition:=TGUSLWhile(aNode).Condition;
    Body:=TGUSLWhile(aNode).Body;
   end;
   Pending:=result;
   Seen:=0;
   result:=0;
   while Pending<>0 do begin
    Seen:=Seen or Pending;
    Branch:=Pending;
    if not TestAfterBody then begin
     if aNode is TGUSLFor then begin
      Branch:=Statement(TGUSLFor(aNode).ConditionDeclaration,Branch,aExits);
     end;
     Branch:=Expression(Condition,Branch);
     if assigned(Condition) and ((not (Condition is TGUSLLiteral)) or not TGUSLLiteral(Condition).BoolValue) then begin
      result:=result or Branch;
     end;
     if (Condition is TGUSLLiteral) and not TGUSLLiteral(Condition).BoolValue then begin
      break;
     end;
    end;
    FillChar(LoopExits,SizeOf(LoopExits),0);
    Pending:=Statement(Body,Branch,LoopExits);
    aExits.Returns:=aExits.Returns or LoopExits.Returns;
    result:=result or LoopExits.Breaks;
    Pending:=Expression(Step,Pending or LoopExits.Continues);
    if TestAfterBody then begin
     Pending:=Expression(Condition,Pending);
     if (not (Condition is TGUSLLiteral)) or not TGUSLLiteral(Condition).BoolValue then begin
      result:=result or Pending;
     end;
     if (Condition is TGUSLLiteral) and not TGUSLLiteral(Condition).BoolValue then begin
      break;
     end;
    end;
    Pending:=Pending and not Seen;
   end;
  end;
 end;

 function VisitFunction(const aFunction:TGUSLFunction;const aFlow:TFlow):TFlow;
 var Exits:TExits;
 begin
  if not Summaries[aFunction.Number,aFlow].Known then begin
   FillChar(Exits,SizeOf(Exits),0);
   result:=Statement(aFunction.Body,aFlow,Exits);
   Summaries[aFunction.Number,aFlow].Flow:=result or Exits.Returns;
   Summaries[aFunction.Number,aFlow].Known:=true;
  end;
  result:=Summaries[aFunction.Number,aFlow].Flow;
 end;

begin
 SetLength(Summaries,fFunctionCount);
 VisitFunction(fProgram.fEntryPoint,BeforeCounts);
end;

// Evaluate the initial host values after module constants have been resolved.
procedure TGUSLChecker.CheckParamDefaults;
var Global:TGUSLGlobalDeclaration;
    Slot,Lane:TGUSLInt32;

 function Component(const aValue:TGUSLExpression;const aLane:TGUSLInt32):TGUSLDouble;
 var Literal:TGUSLLiteral;
     Variable:TGUSLVariable;
     Argument:TGUSLExpression;
     Index,Width:TGUSLInt32;
     InputBase:TGUSLBase;
 begin
  InputBase:=aValue.ExpressionType.Base;
  if aValue is TGUSLLiteral then begin
   Literal:=TGUSLLiteral(aValue);
   case Literal.Kind of
    TGUSLLiteralKind.Bool:begin
     result:=ord(Literal.BoolValue);
    end;
    TGUSLLiteralKind.Float,TGUSLLiteralKind.Double_:begin
     result:=Literal.FloatValue;
    end;
    else begin
     result:=Literal.IntValue;
    end;
   end;
  end else if aValue is TGUSLNameExpression then begin
   Variable:=TGUSLNameExpression(aValue).Variable;
   if (not Variable.ModuleConstant) or not assigned(Variable.ConstantValue) then begin
    Fail(aValue,'A parameter default requires a constant value');
   end;
   result:=Component(Variable.ConstantValue,aLane);
  end else if (aValue is TGUSLUnary) and
              (TGUSLUnary(aValue).Operator_ in [TGUSLUnaryOperator.Negate,TGUSLUnaryOperator.Plus]) then begin
   result:=Component(TGUSLUnary(aValue).Operand,aLane);
   if TGUSLUnary(aValue).Operator_=TGUSLUnaryOperator.Negate then begin
    result:=-result;
   end;
  end else if aValue is TGUSLConvert then begin
   Argument:=TGUSLConvert(aValue).Value;
   InputBase:=Argument.ExpressionType.Base;
   result:=Component(Argument,aLane mod Argument.ExpressionType.Components);
  end else if (aValue is TGUSLCall) and (TGUSLCall(aValue).Kind=TGUSLCallKind.Construct) then begin
   // A single scalar fills every lane. Otherwise the arguments supply consecutive lanes.
   Index:=aLane;
   result:=0.0;
   for Argument in TGUSLCall(aValue).Arguments do begin
    Width:=Argument.ExpressionType.Components;
    if (Index<Width) or (length(TGUSLCall(aValue).Arguments)=1) then begin
     InputBase:=Argument.ExpressionType.Base;
     result:=Component(Argument,Index mod Width);
     break;
    end;
    dec(Index,Width);
   end;
  end else begin
   Fail(aValue,'A parameter default requires numeric or boolean constants or constructors');
   result:=0.0;
   exit;
  end;

  // Signed and unsigned integer constructors preserve the low 32 bits.
  case aValue.ExpressionType.Base of
   TGUSLBase.Bool:begin
    result:=ord(result<>0.0);
   end;
   TGUSLBase.Int:begin
    if InputBase in [TGUSLBase.Int,TGUSLBase.UInt] then begin
     result:=TGUSLInt32(trunc(result));
    end else if (result<=-2147483649.0) or (result>=2147483648.0) then begin
     Fail(aValue,'Parameter default exceeds the int range');
    end;
    result:=trunc(result);
   end;
   TGUSLBase.UInt:begin
    if InputBase in [TGUSLBase.Int,TGUSLBase.UInt] then begin
     result:=TGUSLUInt32(trunc(result));
    end else if (result<=-1.0) or (result>=4294967296.0) then begin
     Fail(aValue,'Parameter default exceeds the uint range');
    end;
    result:=trunc(result);
   end;
   else begin
   end;
  end;
 end;

begin

 // Each reflected value keeps its logical type, including booleans stored in unsigned buffer fields.
 for Global in fGlobalDeclarations do begin
  if Global.Variable.Kind=TGUSLVariableKind.HostParam then begin
   Slot:=Global.Variable.Slot;
   if assigned(Global.Default) then begin
    try
     Global.Default:=ConvertTo(CheckExpression(Global.Default),Global.Variable.VariableType,'The parameter default');
     for Lane:=0 to fProgram.fParams[Slot].Components-1 do begin
      fProgram.fParams[Slot].Defaults[Lane]:=Component(Global.Default,Lane);
     end;
    except
     on Error:EGUSLError do begin
      if not assigned(fDiagnostics) then begin
       raise;
      end;
      fDiagnostics.Add(Error);
     end;
    end;
   end else begin
    fProgram.fParams[Slot].Defaults[0]:=fProgram.fParams[Slot].Minimum;
   end;
  end;
 end;

end;

// The constants of all modules, those of the imported ones first, each in its order
procedure TGUSLChecker.CheckConstants;
var ModuleIndex,Index,Count:TGUSLInt32;
    Module:TGUSLModule;
    Declaration:TGUSLGlobalDeclaration;
    Variable:TGUSLVariable;

 function ConstantInitializer(const aValue:TGUSLExpression):boolean;
 var Call:TGUSLCall;
     Argument:TGUSLExpression;
     Named:TGUSLVariable;
 begin
  if aValue is TGUSLLiteral then begin
   result:=true;
  end else if aValue is TGUSLNameExpression then begin
   Named:=TGUSLNameExpression(aValue).Variable;
   result:=(Named.ModuleConstant and assigned(Named.ConstantValue)) and ConstantInitializer(Named.ConstantValue);
  end else if aValue is TGUSLConvert then begin
   result:=ConstantInitializer(TGUSLConvert(aValue).Value);
  end else if aValue is TGUSLUnary then begin
   result:=(not HasEffect(aValue)) and ConstantInitializer(TGUSLUnary(aValue).Operand);
  end else if aValue is TGUSLBinary then begin
   result:=(TGUSLBinary(aValue).Operator_<>TGUSLBinaryOperator.Sequence) and
           ConstantInitializer(TGUSLBinary(aValue).Left) and ConstantInitializer(TGUSLBinary(aValue).Right);
  end else if aValue is TGUSLConditional then begin
   result:=(ConstantInitializer(TGUSLConditional(aValue).Condition) and ConstantInitializer(TGUSLConditional(aValue).IfTrue)) and
           ConstantInitializer(TGUSLConditional(aValue).IfFalse);
  end else if aValue is TGUSLMember then begin
   result:=ConstantInitializer(TGUSLMember(aValue).Target);
  end else if aValue is TGUSLIndex then begin
   result:=ConstantInitializer(TGUSLIndex(aValue).Target) and ConstantInitializer(TGUSLIndex(aValue).Index);
  end else if aValue is TGUSLCall then begin
   Call:=TGUSLCall(aValue);
   result:=Call.Kind in [TGUSLCallKind.Construct,TGUSLCallKind.Builtin];
   if result and (Call.Kind=TGUSLCallKind.Builtin) then begin
    result:=((Builtins[Call.Builtin].FirstOutput<0) and not CallHasEffect(Call)) and
            not (Builtins[Call.Builtin].Code in [TGUSLBuiltinCode.DFDX..TGUSLBuiltinCode.FWidthCoarse,
                  TGUSLBuiltinCode.SubgroupAdd..TGUSLBuiltinCode.SubgroupBroadcastFirst,TGUSLBuiltinCode.SubgroupElect..TGUSLBuiltinCode.SubgroupExclusiveMul,
                  TGUSLBuiltinCode.SubgroupInclusiveMin..TGUSLBuiltinCode.SubgroupExclusiveXor,TGUSLBuiltinCode.IsHelperInvocation,
                  TGUSLBuiltinCode.SubgroupAll..TGUSLBuiltinCode.SubgroupClusteredRotate]);
   end;
   for Argument in Call.Arguments do begin
    result:=result and ConstantInitializer(Argument);
   end;
  end else begin
   result:=false;
  end;
 end;
begin

 Count:=0;

 for ModuleIndex:=0 to length(fDependencyModules)-1 do begin

  Module:=fDependencyModules[ModuleIndex];
  fModule:=Module.Name;

  for Index:=0 to length(Module.Constants)-1 do begin

   CheckDeclaration(Module.Constants[Index],fGlobals);

   if length(fProgram.fConstants)<=Count then begin
    SetLength(fProgram.fConstants,(Count*2)+16);
   end;

   fProgram.fConstants[Count]:=Module.Constants[Index];
   inc(Count);

  end;

 end;

 SetLength(fProgram.fConstants,Count);
 for Declaration in fGlobalDeclarations do begin
  Variable:=Declaration.Variable;
  if (Variable.Kind=TGUSLVariableKind.UniformValue) and assigned(Declaration.Default) then begin
   try
    Variable.ConstantValue:=ConvertTo(CheckInitializer(Declaration.Default,Variable.VariableType),Variable.VariableType,'Uniform initializer');
    if not ConstantInitializer(Variable.ConstantValue) then begin
     Fail(Variable,'A default-block uniform requires a constant initializer');
    end;
   except
    on Error:EGUSLError do begin
     if not assigned(fDiagnostics) then begin
      raise;
     end;
     fDiagnostics.Add(Error);
    end;
   end;
  end;
 end;

end;

// Find or type-check a specialization of the generic shader function.
function TGUSLChecker.Instance(const aGeneric:TGUSLFunction;const aActual:TGUSLTypes;const aArguments:TGUSLExpressions):TGUSLFunction;
var Index,TypeIndex,ParameterIndex:TGUSLInt32;
    Module:TGUSLModule;
begin

 for Index:=0 to aGeneric.InstanceCount-1 do begin
  if aGeneric.Instances[Index].Checking then begin
   Fail(aGeneric,'A generic shader function cannot call itself');
  end;
  TypeIndex:=0;
  while (TypeIndex<length(aActual)) and aGeneric.Instances[Index].ActualTypes[TypeIndex].Equals(aActual[TypeIndex]) do begin
   inc(TypeIndex);
  end;
  if TypeIndex=length(aActual) then begin
   for ParameterIndex:=0 to length(aArguments)-1 do begin
    if aGeneric.Parameters[ParameterIndex].ResourceParameter and
       (aGeneric.Instances[Index].Parameters[ParameterIndex].Resource<>GUSLResourceVariable(aArguments[ParameterIndex])) then begin
     break;
    end;
    if ParameterIndex=(length(aArguments)-1) then begin
     result:=aGeneric.Instances[Index];
     exit;
    end;
   end;
  end;
 end;

 // Resolve the generic function's declaring module.
 Module:=nil;

 for Index:=0 to length(fProgram.fModules)-1 do begin
  if fProgram.fModules[Index].Name=aGeneric.Module then begin
   Module:=fProgram.fModules[Index];
  end;
 end;

 result:=GUSLParseFunction(Module,aGeneric.FirstToken,fProgram.fArena);
 result.GenericOf:=aGeneric;
 result.ActualTypes:=aActual;
 for ParameterIndex:=0 to length(aArguments)-1 do begin
  if result.Parameters[ParameterIndex].ResourceParameter then begin
   result.Parameters[ParameterIndex].Resource:=GUSLResourceVariable(aArguments[ParameterIndex]);
  end;
 end;
 Index:=aGeneric.GenericIndex('T');
 if Index>=0 then begin
  result.Actual:=aActual[Index];
 end;

 if length(aGeneric.Instances)<=aGeneric.InstanceCount then begin
  aGeneric.ResizeInstances((aGeneric.InstanceCount*2)+16);
 end;

 aGeneric.Instances[aGeneric.InstanceCount]:=result;
 aGeneric.InstanceCount:=aGeneric.InstanceCount+1;
 CheckFunction(result);

end;

// A function with its parameters in a scope of their own, after the functions it calls
procedure TGUSLChecker.CheckInstructionSignature(const aFunction:TGUSLFunction);
var Info:TGUSLInstructionInfo;
    Parameter:TGUSLParameter;
    ReturnType,Operand:TGUSLType;
    Count:TGUSLInt32;
    Valid,DynamicOperands:boolean;
    Operands,Kind:TGUSLUTF8String;
begin

 Info:=GUSLInstruction(aFunction.Instruction);
 ReturnType:=aFunction.ReturnType;
 if Info.Signature=TGUSLInstructionSignature.Registry then begin
  Operands:=GUSLRegistryOps[aFunction.Instruction-length(GUSLInstructions)].Operands;
  if copy(Operands,1,12)='IdResultType' then begin
   GUSLRegistryNext(Operands);
   GUSLRegistryNext(Operands);
   if ReturnType.IsVoid then begin
    Fail(aFunction,'This SPIR-V instruction requires a result type');
   end;
  end else if not ReturnType.IsVoid then begin
   Fail(aFunction,'This SPIR-V instruction returns void');
  end;
  DynamicOperands:=false;
  for Parameter in aFunction.Parameters do begin
   Kind:=GUSLRegistryTakeOperand(Operands);
   if ((Kind='') and not DynamicOperands) or (Parameter.Mode<>TGUSLParameterMode.Input) then begin
    Fail(Parameter,'Unexpected SPIR-V instruction parameter');
   end;
   if (not DynamicOperands) and (Parameter.SPIRVLiteral<>(copy(Kind,1,2)<>'Id')) then begin
    Fail(Parameter,'The '+string(Kind)+' operand requires a matching spirv_literal or ID parameter');
   end;
   if Parameter.SPIRVLiteral and not (Parameter.ParameterType.IsScalar and Parameter.ParameterType.IsInteger) then begin
    Fail(Parameter,'A literal SPIR-V parameter must be an integer scalar');
   end;
   if (Parameter.ParameterType.Base=TGUSLBase.RayQuery) and not Parameter.SPIRVByReference then begin
    Fail(Parameter,'A ray query operand requires spirv_by_reference');
   end;
   DynamicOperands:=DynamicOperands or ((Kind<>'') and (pos(','+Kind+',',GUSLRegistryExtendedGroups)>0));
  end;
  if (not DynamicOperands) and GUSLRegistryNeedsOperand(Operands) then begin
   Fail(aFunction,'Missing operand for '+string(Info.Name));
  end;

  case GUSLRegistryOps[aFunction.Instruction-length(GUSLInstructions)].Code of
   61,62:begin
    Parameter:=aFunction.Parameters[0];
    if not Parameter.SPIRVByReference then begin
     Fail(Parameter,'The memory operand requires spirv_by_reference');
    end;
    if ReturnType.IsVoid then begin
     Operand:=aFunction.Parameters[1].ParameterType;
    end else begin
     Operand:=ReturnType;
    end;
    if not Operand.Equals(Parameter.ParameterType) then begin
     Fail(aFunction,'The value type must match the memory operand');
    end;
   end;
   4477:begin
    if ((aFunction.Parameters[0].ParameterType.Base<>TGUSLBase.RayQuery) or
        not aFunction.Parameters[0].SPIRVByReference) or not ReturnType.Equals(TGUSLType.Make(TGUSLBase.Bool)) then begin
     Fail(aFunction,'Ray query proceed requires a query by reference and returns bool');
    end;
   end;
  end;
  exit;
 end;
 if Info.Signature in [TGUSLInstructionSignature.IntegerBinary,TGUSLInstructionSignature.FloatBinary] then begin
  Count:=2;
 end else begin
  Count:=1;
 end;
 if length(aFunction.Parameters)<>Count then begin
  Fail(aFunction,string(Info.Name)+' requires '+IntToStr(Count)+' input operand(s)');
 end;

 for Parameter in aFunction.Parameters do begin
  if Parameter.Mode<>TGUSLParameterMode.Input then begin
   Fail(Parameter,'A SPIR-V value instruction takes only input parameters');
  end;
  if not (Parameter.ParameterType.IsScalar or Parameter.ParameterType.IsVector) then begin
   Fail(Parameter,'A SPIR-V value operand must be a scalar or vector');
  end;
 end;

 // The result of a partition or clock has a fixed shape independent of its input.
 Operand:=aFunction.Parameters[0].ParameterType;
 case Info.Signature of
  TGUSLInstructionSignature.Partition:begin
   Valid:=(ReturnType.IsVector and (ReturnType.Size=4)) and (ReturnType.Base in [TGUSLBase.Int,TGUSLBase.UInt]);
  end;
  TGUSLInstructionSignature.Clock:begin
   Valid:=Operand.Equals(TGUSLType.UIntType) and
          (ReturnType.Equals(TGUSLType.Make(TGUSLBase.UInt,2)) or ReturnType.Equals(TGUSLType.Make(TGUSLBase.UInt64_)));
  end;
  else begin
   if Info.Signature in [TGUSLInstructionSignature.IntegerUnary,TGUSLInstructionSignature.IntegerBinary] then begin
    Valid:=Operand.IsInteger;
   end else begin
    Valid:=Operand.Base in [TGUSLBase.Half,TGUSLBase.Float,TGUSLBase.Double_];
   end;
   if (Info.Opcode=204) or (Info.Opcode=205) then begin
    Valid:=Valid and (Operand.ScalarBytes=4);
   end;
   Valid:=Valid and ReturnType.Equals(Operand);
   if Count=2 then begin
    Valid:=Valid and Operand.Equals(aFunction.Parameters[1].ParameterType);
   end;
  end;
 end;
 if not Valid then begin
  Fail(aFunction,'Invalid operand or result type for '+string(Info.Name));
 end;

end;

procedure TGUSLChecker.CheckFunction(const aFunction:TGUSLFunction);
var Index:TGUSLInt32;
    Signature:TGUSLFunction;
    Parameter:TGUSLParameter;
    SavedScope:TGUSLScope;
    SavedCurrent:TGUSLFunction;
    SavedStatement:TGUSLExpression;
    SavedGeneric:TGUSLType;
    SavedLoopDepth,SavedSwitchDepth,ErrorCount:TGUSLInt32;
    Scope:TGUSLScope;
begin

 if aFunction.Checked then begin
  exit;
 end;

 if aFunction.Checking then begin
  Fail(aFunction,'"'+String(aFunction.Name)+'" calls itself, which a shader cannot');
 end;

 // The state of the checker for this function, which may be checked amid another, given back after it
 aFunction.Checking:=true;
 SavedScope:=fScope;
 SavedCurrent:=fCurrent;
 SavedStatement:=fStatementExpression;
 SavedGeneric:=fGenericType;
 SavedLoopDepth:=fLoopDepth;
 SavedSwitchDepth:=fSwitchDepth;
 Scope:=TGUSLScope.Create(fGlobals);

 try

  fScope:=Scope;
  fCurrent:=aFunction;
  fLoopDepth:=0;
  fSwitchDepth:=0;

  if assigned(aFunction.GenericOf) then begin
   fGenericType:=aFunction.Actual;
  end else begin
   fGenericType:=TGUSLType.VoidType;
  end;

  // Its return type and its parameters, each a variable of its scope
  aFunction.ReturnType:=ValueTypeOfName(aFunction,aFunction.ReturnTypeName,'What a function returns').WithDimensions(aFunction.ReturnDimensions);
  if (length(aFunction.ReturnDimensions)>0) and (aFunction.ReturnType.IsVoid or (aFunction=fProgram.EntryPoint)) then begin
   Fail(aFunction,'An array return requires an ordinary function with a value type');
  end;
  if aFunction.ReturnType.Base in [TGUSLBase.RayQuery,TGUSLBase.AccelerationStructure] then Fail(aFunction,'An opaque ray handle cannot be returned');

  for Index:=0 to length(aFunction.Parameters)-1 do begin

   Parameter:=aFunction.Parameters[Index];
   if (Parameter.SPIRVLiteral or Parameter.SPIRVByReference) and (aFunction.Instruction<length(GUSLInstructions)) then begin
    Fail(Parameter,'Operand modifiers require a matching SPIR-V instruction');
   end;
   if Parameter.ResourceParameter then begin
    // The descriptor binding is fixed by specialization. Only its array index travels with the call.
    Parameter.ParameterType:=TGUSLType.UIntType;
   end else begin
    Parameter.ParameterType:=ValueTypeOfName(Parameter,Parameter.TypeName,'A parameter').WithDimensions(Parameter.Dimensions);
   end;
   if Parameter.ParameterType.Base=TGUSLBase.RayQuery then begin
    if Parameter.Mode<>TGUSLParameterMode.Input then begin
     Fail(Parameter,'A ray query is already passed by reference');
    end;
    Require(Parameter,TGUSLCapability.RayQuery,'A ray query parameter');
    fProgram.fUsesRayQuery:=true;
    if assigned(Parameter.Default) then Fail(Parameter,'A ray query parameter has no default');
   end;
   if Parameter.ParameterType.Base=TGUSLBase.AccelerationStructure then Fail(Parameter,'Declare acceleration structures as resources');

   if Parameter.ParameterType.IsVoid then begin
    Fail(Parameter,'A parameter has a type other than void');
   end;

   if (Parameter.Name<>'') and assigned(Scope.FindHere(Parameter.Name)) then begin
    Fail(Parameter,'"'+String(Parameter.Name)+'" is a parameter twice');
   end;

   Parameter.Variable:=TGUSLVariable(NewNode(TGUSLVariable.Create,Parameter));
   Parameter.Variable.Name:=Parameter.Name;
   Parameter.Variable.VariableType:=Parameter.ParameterType;
   Parameter.Variable.Kind:=TGUSLVariableKind.Parameter;
   Parameter.Variable.Resource:=Parameter.Resource;
   Parameter.Variable.ReadOnly:=Parameter.ReadOnly;
   Parameter.Variable.Number:=-1;
   Parameter.Variable.Slot:=-1;
   if Parameter.Name<>'' then begin
    Scope.Add(Parameter.Variable);
   end;

   // The default, in the type of the parameter, constant
   if assigned(Parameter.Default) then begin

    fScope:=fGlobals;

    try
     Parameter.Default:=ConvertTo(CheckExpression(Parameter.Default),Parameter.ParameterType,'The default of "'+String(Parameter.Name)+'"');
    except
     on Error:EGUSLError do begin
      if not assigned(fDiagnostics) then begin
       raise;
      end;
      fDiagnostics.Add(Error);
      Parameter.Variable.RememberInitializerError(Error);
     end;
    end;
    fScope:=Scope;

   end else if (Index>0) and assigned(aFunction.Parameters[Index-1].Default) then begin
    Fail(Parameter,'A parameter without a default after one with a default');
   end;

  end;

  // The body, and a value returned on every way through where it has a type
  ErrorCount:=0;
  if assigned(fDiagnostics) then begin
   ErrorCount:=fDiagnostics.Count;
  end;
  for Signature in aFunction.SubroutineTypes do begin
   CheckFunction(Signature);
   if (not aFunction.ReturnType.Equals(Signature.ReturnType)) or (length(aFunction.Parameters)<>length(Signature.Parameters)) then begin
    Fail(aFunction,'Subroutine signature does not match '+string(Signature.Name));
   end;
   for Index:=0 to length(aFunction.Parameters)-1 do begin
    Parameter:=aFunction.Parameters[Index];
     if (Parameter.Mode<>Signature.Parameters[Index].Mode) or not Parameter.ParameterType.Equals(Signature.Parameters[Index].ParameterType) then begin
     Fail(Parameter,'Subroutine parameter does not match '+string(Signature.Name));
    end;
   end;
  end;
  if assigned(aFunction.Body) then begin
   CheckStatement(aFunction.Body);
  end;

  if (assigned(aFunction.Body) and ((not assigned(fDiagnostics)) or (ErrorCount=fDiagnostics.Count))) and
     ((not aFunction.ReturnType.IsVoid) and not Returns(aFunction.Body)) then begin
   Fail(aFunction,'"'+String(aFunction.Name)+'" may end without returning a '+String(aFunction.ReturnType.Name));
  end;

 finally
  aFunction.Checking:=false;
  fScope:=SavedScope;
  fCurrent:=SavedCurrent;
  fStatementExpression:=SavedStatement;
  fGenericType:=SavedGeneric;
  fLoopDepth:=SavedLoopDepth;
  fSwitchDepth:=SavedSwitchDepth;
  FreeAndNil(Scope);
 end;

 // Checked: it joins the functions of the program after those it calls
 if aFunction.Instruction>=0 then begin
  CheckInstructionSignature(aFunction);
  aFunction.Checked:=true;
  exit;
 end;
 aFunction.Checked:=true;
 aFunction.Number:=fFunctionCount;

 if length(fProgram.fFunctions)<=fFunctionCount then begin
  SetLength(fProgram.fFunctions,(fFunctionCount*2)+16);
 end;

 fProgram.fFunctions[fFunctionCount]:=aFunction;
 inc(fFunctionCount);

end;

// Whether every way through returns
function TGUSLChecker.Returns(const aStatement:TGUSLStatement):boolean;
type TExitKind=(Next,Return_,Break_,Continue_);
     TExits=set of TExitKind;

 function Exits(const aNode:TGUSLStatement):TExits;
 var Child:TGUSLStatement;
     Arm:TGUSLSwitchArm;
     Paths:TExits;
     HasDefault:boolean;
 begin
  result:=[TExitKind.Next];
  if (aNode is TGUSLReturn) or (aNode is TGUSLDiscard) then begin
   result:=[TExitKind.Return_];
  end else if aNode is TGUSLBreak then begin
   result:=[TExitKind.Break_];
  end else if aNode is TGUSLContinue then begin
   result:=[TExitKind.Continue_];
  end else if aNode is TGUSLBlock then begin
   for Child in TGUSLBlock(aNode).Statements do begin
    if not (TExitKind.Next in result) then begin
     break;
    end;
    result:=(result-[TExitKind.Next])+Exits(Child);
   end;
  end else if aNode is TGUSLIf then begin
   result:=Exits(TGUSLIf(aNode).ThenPart)+Exits(TGUSLIf(aNode).ElsePart);
  end else if aNode is TGUSLSwitch then begin
   result:=[];
   Paths:=[];
   HasDefault:=false;
   for Arm in TGUSLSwitch(aNode).Arms do begin
    HasDefault:=HasDefault or Arm.IsDefault;
    Paths:=Exits(Arm.Body);
    result:=result+(Paths-[TExitKind.Next]);
   end;
   if (not HasDefault) or (TExitKind.Next in Paths) or (TExitKind.Break_ in result) then begin
    result:=(result-[TExitKind.Break_])+[TExitKind.Next];
   end;
  end else if (aNode is TGUSLWhile) and TGUSLWhile(aNode).TestAfterBody then begin
   Paths:=Exits(TGUSLWhile(aNode).Body);
   if Paths=[TExitKind.Return_] then begin
    result:=Paths;
   end;
  end;
 end;

begin
 result:=Exits(aStatement)=[TExitKind.Return_];
end;

// Each pair of braces initializes one aggregate level. The first element sizes an inferred inner array.
function TGUSLChecker.CheckInitializer(const aValue:TGUSLExpression;const aType:TGUSLType):TGUSLExpression;
var List:TGUSLCall;
    Aggregate,Element:TGUSLType;
    Index,Count,Dimension:TGUSLInt32;
begin
 if (not (aValue is TGUSLCall)) or (TGUSLCall(aValue).Name<>'') then begin
  result:=CheckExpression(aValue,(aType.ArrayLength<>0) or aType.IsVoid);
  exit;
 end;

 List:=TGUSLCall(aValue);
 Aggregate:=aType;
 if Aggregate.ArrayLength<>0 then begin
  Aggregate.InnerLengths:=copy(aType.InnerLengths);
  if Aggregate.ArrayLength<0 then begin
   Aggregate.ArrayLength:=length(List.Arguments);
  end;
  Count:=Aggregate.ArrayLength;
 end else if Aggregate.IsStruct then begin
  Count:=Aggregate.Struct.Count;
 end else if Aggregate.Matrix or Aggregate.IsVector then begin
  Count:=Aggregate.Size;
 end else begin
  Fail(List,'An initializer list requires a declared array, vector, matrix or struct type');
  Count:=0;
 end;
 if length(List.Arguments)<>Count then begin
  Fail(List,'Expected '+IntToStr(Count)+' elements in the initializer list');
 end;

 for Index:=0 to Count-1 do begin
  if Aggregate.ArrayLength>0 then begin
   Element:=Aggregate.ElementType;
  end else if Aggregate.IsStruct then begin
   Element:=Aggregate.Struct[Index]^.MemberType;
  end else begin
   Element:=Aggregate.ColumnType;
  end;
  List.Arguments[Index]:=CheckInitializer(List.Arguments[Index],Element);
  if (Index=0) and (length(Aggregate.InnerLengths)>0) then begin
   Element:=Element.ResolveDimensions(List.Arguments[Index].ExpressionType);
   Aggregate.InnerLengths[0]:=Element.ArrayLength;
   for Dimension:=0 to length(Element.InnerLengths)-1 do begin
    Aggregate.InnerLengths[Dimension+1]:=Element.InnerLengths[Dimension];
   end;
  end;
   if Element.IsVector and not List.Arguments[Index].ExpressionType.IsVector then begin
   Fail(List.Arguments[Index],'An initializer for a vector member or matrix column must have the declared shape');
  end;
  List.Arguments[Index]:=ConvertTo(List.Arguments[Index],Element,'An initializer list element');
 end;
 List.Name:=Aggregate.WithoutArrays.Name;
 List.ArrayLength:=Aggregate.ArrayLength;
 List.InnerLengths:=Aggregate.InnerLengths;
 List.Kind:=TGUSLCallKind.Construct;
 List.ExpressionType:=Aggregate;
 result:=List;
end;

// An empty bracket at any level leaves an array extent to be supplied by the initializer.
function HasUnsizedDimension(const aType:TGUSLType):boolean;
var Dimension:TGUSLInt32;
begin
 if aType.ArrayLength<0 then begin
  result:=true;
  exit;
 end;
 for Dimension in aType.InnerLengths do begin
  if Dimension<0 then begin
   result:=true;
   exit;
  end;
 end;
 result:=false;
end;

// Resolve declaration types and initializers in the current scope.
procedure TGUSLChecker.CheckDeclaration(const aDeclaration:TGUSLDeclaration;const aScope:TGUSLScope);
var Index:TGUSLInt32;
    Variable:TGUSLVariable;
    DeclaredType:TGUSLType;
    Initializer:TGUSLExpression;
begin

 if aDeclaration.TypeName='auto' then begin
  DeclaredType:=TGUSLType.VoidType;
 end else begin
  DeclaredType:=ValueTypeOfName(aDeclaration,aDeclaration.TypeName,'A variable');

  if DeclaredType.IsVoid then begin
   Fail(aDeclaration,'A variable has a type other than void');
  end;
 end;

 // Check each initializer before binding its name, so it can still refer to an outer declaration.
 for Index:=0 to length(aDeclaration.Variables)-1 do begin

  Variable:=aDeclaration.Variables[Index];
  Variable.ModuleVariable:=aScope=fGlobals;
  DeclaredType.ArrayLength:=Variable.ArrayLength;
  DeclaredType.InnerLengths:=Variable.InnerLengths;
  if (Variable.ArrayLength<>0) and (aDeclaration.TypeName='auto') then begin
   Fail(Variable,'An explicitly sized array requires an element type');
  end;

  if assigned(aScope.FindHere(Variable.Name)) then begin
   Fail(Variable,'"'+String(Variable.Name)+'" is there already');
  end;

  Initializer:=aDeclaration.Initializers[Index];
  if (not assigned(Initializer)) and HasUnsizedDimension(DeclaredType) then begin
   Fail(Variable,'An inferred array size requires an initializer');
  end;
  if DeclaredType.Base=TGUSLBase.RayQuery then begin
   Require(Variable,TGUSLCapability.RayQuery,'A ray query variable');
   if (not assigned(fCurrent)) or aDeclaration.IsConst then begin
    Fail(Variable,'A ray query requires uninitialized local storage');
   end;
   fProgram.fUsesRayQuery:=true;
  end;
  if DeclaredType.Base=TGUSLBase.AccelerationStructure then Fail(Variable,'Declare acceleration structures as resources');

  Variable.VariableType:=DeclaredType;
  Variable.ModuleConstant:=aDeclaration.IsConst and Variable.ModuleVariable;

  if assigned(Initializer) then begin
   try
    if DeclaredType.Base=TGUSLBase.RayQuery then begin
     Fail(Variable,'A ray query requires uninitialized local storage');
    end;
    Initializer:=CheckInitializer(Initializer,DeclaredType);
    if Initializer.ExpressionType.Base in [TGUSLBase.RayQuery,TGUSLBase.AccelerationStructure] then begin
     Fail(Initializer,'An opaque ray handle cannot be copied');
    end;

    if aDeclaration.TypeName='auto' then begin
     if Initializer.ExpressionType.IsVoid then begin
      Fail(Initializer,'"'+string(Variable.Name)+'" cannot take the type of nothing');
     end;
     Variable.VariableType:=Initializer.ExpressionType;
    end else begin
     Variable.VariableType:=DeclaredType.ResolveDimensions(Initializer.ExpressionType);
     Initializer:=ConvertTo(Initializer,Variable.VariableType,'The value of "'+string(Variable.Name)+'"');
    end;

    aDeclaration.Initializers[Index]:=Initializer;
    if aDeclaration.IsConst then begin
     Variable.ConstantValue:=Initializer;
    end;
   except
    on Error:EGUSLError do begin
     if not assigned(fDiagnostics) then begin
      raise;
     end;
     fDiagnostics.Add(Error);
     Variable.RememberInitializerError(Error);
    end;
   end;
  end;

  aScope.Add(Variable);

 end;

end;

// Check statement types, nested scopes and control flow.
procedure TGUSLChecker.CheckStatement(const aStatement:TGUSLStatement);
var Index,Previous:TGUSLInt32;
    Block:TGUSLBlock;
    Selection:TGUSLSwitch;
    Arm:TGUSLSwitchArm;
    Scope,SavedScope:TGUSLScope;
    Return_:TGUSLReturn;
begin

 if not assigned(aStatement) then begin
  exit;
 end;

 if aStatement is TGUSLBlock then begin

  // A block owns a scope that is visible to its child statements.
  Block:=TGUSLBlock(aStatement);
  SavedScope:=fScope;
  Scope:=TGUSLScope.Create(fScope);

  try
   fScope:=Scope;

   for Index:=0 to length(Block.Statements)-1 do begin
    try
     CheckStatement(Block.Statements[Index]);
    except
     on Error:EGUSLError do begin
      if not assigned(fDiagnostics) then begin
       raise;
      end;
      fDiagnostics.Add(Error);
     end;
    end;
   end;
  finally
   fScope:=SavedScope;
   FreeAndNil(Scope);
  end;

 end else if aStatement is TGUSLDeclaration then begin
  CheckDeclaration(TGUSLDeclaration(aStatement),fScope);
 end else if aStatement is TGUSLIf then begin
  TGUSLIf(aStatement).Condition:=CheckCondition(TGUSLIf(aStatement).Condition,'The condition of if');
  CheckStatement(TGUSLIf(aStatement).ThenPart);
  CheckStatement(TGUSLIf(aStatement).ElsePart);
 end else if aStatement is TGUSLFor then begin

  SavedScope:=fScope;
  Scope:=TGUSLScope.Create(fScope);

  try

   fScope:=Scope;

   // Resolve the initializer before checking its uses in the condition and step.
   CheckStatement(TGUSLFor(aStatement).Init);
   CheckStatement(TGUSLFor(aStatement).ConditionDeclaration);

   if assigned(TGUSLFor(aStatement).Condition) then begin
    TGUSLFor(aStatement).Condition:=CheckCondition(TGUSLFor(aStatement).Condition,'The condition of for');
   end;

   if assigned(TGUSLFor(aStatement).Step) then begin
    TGUSLFor(aStatement).Step:=CheckExpression(TGUSLFor(aStatement).Step);
   end;

   // Allow loop control statements while checking the body.
   inc(fLoopDepth);

   try
    CheckStatement(TGUSLFor(aStatement).Body);
   finally
    dec(fLoopDepth);
   end;

  finally
   fScope:=SavedScope;
   FreeAndNil(Scope);
  end;

 end else if aStatement is TGUSLWhile then begin

  TGUSLWhile(aStatement).Condition:=CheckCondition(TGUSLWhile(aStatement).Condition,'The condition of while');
  inc(fLoopDepth);

  try
   CheckStatement(TGUSLWhile(aStatement).Body);
  finally
   dec(fLoopDepth);
  end;

 end else if aStatement is TGUSLReturn then begin

  // Match the optional return expression to the enclosing function's result type.
  Return_:=TGUSLReturn(aStatement);

  if not assigned(fCurrent) then begin
   Fail(aStatement,'return outside a function');
  end;

  if assigned(Return_.Value) then begin
   if fCurrent.ReturnType.IsVoid then begin
    Fail(Return_.Value,'"'+String(fCurrent.Name)+'" returns nothing');
   end;

   Return_.Value:=ConvertTo(CheckExpression(Return_.Value,fCurrent.ReturnType.ArrayLength>0),fCurrent.ReturnType,'What "'+String(fCurrent.Name)+'" returns');
  end else if not fCurrent.ReturnType.IsVoid then begin
   Fail(aStatement,'"'+String(fCurrent.Name)+'" returns a '+String(fCurrent.ReturnType.Name));
  end;

 end else if aStatement is TGUSLSwitch then begin
  Selection:=TGUSLSwitch(aStatement);
  Selection.Selector:=CheckExpression(Selection.Selector);
  if (not Selection.Selector.ExpressionType.IsScalar) or
      not (Selection.Selector.ExpressionType.Base in [TGUSLBase.Int,TGUSLBase.UInt]) then begin
   Fail(Selection,'switch requires an int or uint selector');
  end;
  inc(fSwitchDepth);
  try
   for Index:=0 to length(Selection.Arms)-1 do begin
    Arm:=Selection.Arms[Index];
    if not Arm.IsDefault then begin
     if Selection.Selector.ExpressionType.Base=TGUSLBase.UInt then begin
      if (Arm.Value<0) or (Arm.Value>high(TGUSLUInt32)) then begin
       Fail(Arm.Body,'Case label outside uint range');
      end;
     end else if (Arm.Value<low(TGUSLInt32)) or (Arm.Value>high(TGUSLInt32)) then begin
      Fail(Arm.Body,'Case label outside int range');
     end;
    end;
    for Previous:=0 to Index-1 do begin
     if (Arm.IsDefault=Selection.Arms[Previous].IsDefault) and (Arm.IsDefault or (Arm.Value=Selection.Arms[Previous].Value)) then begin
      Fail(Arm.Body,'Duplicate switch label');
     end;
    end;
    CheckStatement(Arm.Body);
   end;
  finally
   dec(fSwitchDepth);
  end;
 end else if aStatement is TGUSLDiscard then begin
  fCurrent.HasExternalEffects:=true;
  if fProgram.fEntryPoint.Stage<>TGUSLStage.Fragment then begin
   Fail(aStatement,'discard requires a fragment shader');
  end;
 end else if (aStatement is TGUSLBreak) or (aStatement is TGUSLContinue) then begin
  if (fLoopDepth=0) and ((fSwitchDepth=0) or (aStatement is TGUSLContinue)) then begin
   Fail(aStatement,'break requires a loop or switch and continue requires a loop');
  end;
 end else if aStatement is TGUSLExpressionStatement then begin
  fStatementExpression:=TGUSLExpressionStatement(aStatement).Expression;
  try
   TGUSLExpressionStatement(aStatement).Expression:=CheckExpression(fStatementExpression,fStatementExpression is TGUSLAssignment);
  finally
   fStatementExpression:=nil;
  end;
 end;

end;

// Check the expression and require a scalar Boolean result.
function TGUSLChecker.CheckCondition(const aExpression:TGUSLExpression;const aWhat:string):TGUSLExpression;
begin
 result:=CheckExpression(aExpression);
 if not result.ExpressionType.Equals(TGUSLType.BoolType) then begin
  if result.ExpressionType.Base=TGUSLBase.Bool then begin
   FailAtStart(result,aWhat+' is a '+String(result.ExpressionType.Name)+'; any(...) or all(...) makes a bool of it');
  end else begin
   FailAtStart(result,aWhat+' is a '+String(result.ExpressionType.Name)+', not a bool');
  end;
 end;
end;

// Resolve the expression's type and whether it can be assigned to.
function TGUSLChecker.CheckExpression(const aExpression:TGUSLExpression;const aIndexBase,aOpaqueArgument,aBlockBase,aAllowIncompleteArray:boolean):TGUSLExpression;
var Name:TGUSLNameExpression;
    Dimensions,Conversion:TGUSLCall;
    Dimension,Index:TGUSLInt32;
    Variable:TGUSLVariable;
    Literal:TGUSLLiteral;
    RayConstant:TGUSLUInt32;
    SavedWriting:boolean;
begin

 result:=aExpression;
 aExpression.Assignable:=false;

 // Only a name, an index and a member pass on that they are written to; anything else in them is read
 SavedWriting:=fWriting;

 if not (((aExpression is TGUSLNameExpression) or (aExpression is TGUSLIndex)) or (aExpression is TGUSLMember)) then begin
  fWriting:=false;
 end;

 // Resolve the expression and its type in the active scope.
 try

  if aExpression is TGUSLLiteral then begin

   Literal:=TGUSLLiteral(aExpression);

   if (Literal.Kind=TGUSLLiteralKind.Int) and (Literal.IntValue>High(TGUSLInt32)) then begin

    // A number too large for an int is a uint
    Literal.Kind:=TGUSLLiteralKind.UInt;
   end;

   // Assign the scalar type corresponding to the literal.
   case Literal.Kind of
    TGUSLLiteralKind.Int64_,TGUSLLiteralKind.UInt64_:begin
     Require(Literal,TGUSLCapability.Int64,'64-bit integer literals');
     if Literal.Kind=TGUSLLiteralKind.Int64_ then begin
      Literal.ExpressionType:=TGUSLType.Make(TGUSLBase.Int64_);
     end else begin
      Literal.ExpressionType:=TGUSLType.Make(TGUSLBase.UInt64_);
     end;
    end;
    TGUSLLiteralKind.Int:begin
     Literal.ExpressionType:=TGUSLType.IntType;
    end;
    TGUSLLiteralKind.UInt:begin
     Literal.ExpressionType:=TGUSLType.UIntType;
    end;
    TGUSLLiteralKind.Float:begin
     Literal.ExpressionType:=TGUSLType.FloatType;
    end;
    TGUSLLiteralKind.Double_:begin
     Literal.ExpressionType:=TypeOfName(Literal,'double');
    end;
    else begin
     Literal.ExpressionType:=TGUSLType.BoolType;
    end;
   end;

  end else if aExpression is TGUSLNameExpression then begin

   Name:=TGUSLNameExpression(aExpression);
   if assigned(Name.Variable) and (Name.Variable.BlockNames=TGUSLBlockNames.TypeOnly) then begin
    Variable:=Name.Variable;
   end else begin
    Variable:=fScope.Find(Name.Name);
    if assigned(Variable) and (assigned(Variable.BlockOwner) or (Variable.Kind=TGUSLVariableKind.HostParam)) then begin
     if assigned(Variable.BlockOwner) then begin
      result:=CheckExpression(ExpandBlockMember(Name,Variable),aIndexBase,aOpaqueArgument,aBlockBase);
     end else begin
      Name.Variable:=fParamPushVariables[Variable.Slot];
      Name.Variable.Referenced:=true;
      Name.ExpressionType:=Name.Variable.VariableType;
      Name.Assignable:=false;
      result:=Name;
     end;
     if (Variable.Kind=TGUSLVariableKind.HostParam) and (Variable.VariableType.Base=TGUSLBase.Bool) then begin
      Conversion:=TGUSLCall(NewNode(TGUSLCall.Create,Name));
      Conversion.Kind:=TGUSLCallKind.Construct;
      Conversion.ExpressionType:=Variable.VariableType;
      Conversion.Name:=Variable.VariableType.Name;
      Conversion.ResizeArguments(1);
      Conversion.Arguments[0]:=result;
      result:=Conversion;
     end;
     exit;
    end;
   end;
   if (not assigned(Variable)) and GUSLRayConstant(Name.Name,RayConstant) then begin
    if (RayConstant=256) or (RayConstant=512) then begin
     if not (TGUSLCapability.RayQuery in fOptions.Capabilities) then begin
      Require(Name,TGUSLCapability.RayTraversalPrimitiveCulling,'Skipping a ray primitive type');
     end;
     fProgram.fUsesPrimitiveCulling:=true;
    end;
    Literal:=TGUSLLiteral(NewNode(TGUSLLiteral.Create,Name));
    Literal.Kind:=TGUSLLiteralKind.UInt;
    Literal.IntValue:=RayConstant;
    Literal.ExpressionType:=TGUSLType.UIntType;
    result:=Literal;
    exit;
   end;

   if not assigned(Variable) then begin
    if fFunctions.IndexOf(String(Name.Name))>=0 then begin
     Fail(Name,'"'+String(Name.Name)+'" is a function; it is called with ( )');
    end;

    Fail(Name,'unknown name "'+String(Name.Name)+'"');
   end else if Variable.Kind=TGUSLVariableKind.AtomicCounter then begin
    Fail(Name,'An atomic counter requires an atomic counter operation');
   end else if assigned(Variable.Resource) or (Variable.Kind in [TGUSLVariableKind.SampledImage,TGUSLVariableKind.Texture,TGUSLVariableKind.Sampler,TGUSLVariableKind.StorageImage]) then begin
    Fail(Name,'A texture or sampler must be used by a sampling operation or an image operation');
   end else if (Variable.DescriptorLength<>0) and not aIndexBase then begin
    Fail(Name,'A descriptor array requires an index');
   end else if Variable.IsArray then begin
    Fail(Name,'"'+String(Name.Name)+'" is an array, which is only indexed');
   end;

   if (Variable.Kind=TGUSLVariableKind.Builtin) and
      (TGUSLBuiltinVariable(Variable.Slot) in [TGUSLBuiltinVariable.SubgroupSize,TGUSLBuiltinVariable.SubgroupInvocation,
                                                         TGUSLBuiltinVariable.SubgroupID,TGUSLBuiltinVariable.SubgroupCount]) then begin
    Require(Name,TGUSLCapability.SubgroupBasic,'"'+String(Name.Name)+'"');
   end;

   Variable.Referenced:=true;
   if Variable.Kind=TGUSLVariableKind.Builtin then begin
    case TGUSLBuiltinVariable(Variable.Slot) of
     TGUSLBuiltinVariable.WorkgroupSize:begin
      Dimensions:=TGUSLCall(NewNode(TGUSLCall.Create,Name));
      Dimensions.Name:='uvec3';
      Dimensions.ResizeArguments(3);
      for Dimension:=0 to 2 do begin
       if assigned(fProgram.EntryPoint.KernelSizes[Dimension].Spec) then begin
        Name:=TGUSLNameExpression(NewNode(TGUSLNameExpression.Create,aExpression));
        Name.Name:=fProgram.EntryPoint.KernelSizes[Dimension].Spec.Name;
        Dimensions.Arguments[Dimension]:=Name;
       end else begin
        Literal:=TGUSLLiteral(NewNode(TGUSLLiteral.Create,aExpression));
        Literal.Kind:=TGUSLLiteralKind.UInt;
        Literal.IntValue:=fProgram.EntryPoint.KernelSizes[Dimension].Value;
        Literal.FloatValue:=Literal.IntValue;
        Dimensions.Arguments[Dimension]:=Literal;
       end;
      end;
      result:=CheckCall(Dimensions);
      exit;
     end;
     TGUSLBuiltinVariable.BaseVertex,TGUSLBuiltinVariable.BaseInstance,TGUSLBuiltinVariable.DrawID:begin
      if fTarget=TGUSLTarget.SPIRV then begin
       Require(Name,TGUSLCapability.DrawParameters,'Shader draw parameters');
      end else if (fTarget=TGUSLTarget.Metal) and (TGUSLBuiltinVariable(Variable.Slot)=TGUSLBuiltinVariable.DrawID) then begin
       Fail(Name,'Metal has no native draw ID');
      end;
     end;
     TGUSLBuiltinVariable.PrimitiveID:begin
      if fTarget=TGUSLTarget.SPIRV then begin
       Require(Name,TGUSLCapability.Geometry,'Fragment primitive ID');
      end;
     end;
     TGUSLBuiltinVariable.Layer,TGUSLBuiltinVariable.ViewportIndex:begin
      if fTarget=TGUSLTarget.SPIRV then begin
       if TGUSLBuiltinVariable(Variable.Slot)=TGUSLBuiltinVariable.Layer then begin
        Require(Name,TGUSLCapability.ShaderOutputLayer,'Shader layer');
       end else begin
        Require(Name,TGUSLCapability.ShaderOutputViewportIndex,'Shader viewport index');
       end;
      end;
     end;
     TGUSLBuiltinVariable.NumSamples:begin
      if fTarget<>TGUSLTarget.GLSL then begin
       Fail(Name,'The sample count uniform requires OpenGL');
      end;
     end;
     TGUSLBuiltinVariable.CullDistance:begin
      if fTarget=TGUSLTarget.Metal then begin
       Fail(Name,'Metal has no user cull distance output or input');
      end;
      Require(Name,TGUSLCapability.CullDistance,'User cull distances');
     end;
     TGUSLBuiltinVariable.BaryCoord,TGUSLBuiltinVariable.BaryCoordNoPersp:begin
      Require(Name,TGUSLCapability.FragmentBarycentric,'Fragment barycentric coordinates');
      if ((fTarget=TGUSLTarget.Metal) and fProgram.Builtins[TGUSLBuiltinVariable.BaryCoord].Referenced) and
         fProgram.Builtins[TGUSLBuiltinVariable.BaryCoordNoPersp].Referenced then begin
       Fail(Name,'Metal allows only one barycentric input per fragment shader: choose baryCoord or baryCoordNoPersp');
      end;
     end;
     TGUSLBuiltinVariable.ClipDistance:begin
      Require(Name,TGUSLCapability.ClipDistance,'User clip distances');
      if (fTarget=TGUSLTarget.Metal) and (fProgram.EntryPoint.Stage=TGUSLStage.Fragment) then begin
       Fail(Name,'Metal exposes clip distances as vertex outputs');
      end;
     end;
     TGUSLBuiltinVariable.SampleMaskIn,TGUSLBuiltinVariable.SampleMask:begin
      if (fTarget=TGUSLTarget.Metal) and (Variable.VariableType.ArrayLength>1) then begin
       Fail(Name,'The Metal sample mask contains one 32-bit word');
      end;
     end;
     TGUSLBuiltinVariable.SampleID,TGUSLBuiltinVariable.SamplePosition:begin
      Require(Name,TGUSLCapability.SampleRateShading,'Per-sample fragment input');
     end;
     TGUSLBuiltinVariable.ViewIndex:begin
      Require(Name,TGUSLCapability.Multiview,'The multiview index');
      if fTarget<>TGUSLTarget.SPIRV then begin
       Fail(Name,'viewIndex requires Vulkan multiview');
      end;
     end;
     else begin
     end;
    end;
   end;
   if (Variable.DirectBlock and Variable.WriteOnly) and not fWriting then begin
    Fail(Name,'Cannot read a writeonly buffer');
   end;
   Name.Variable:=Variable;
   Name.ExpressionType:=Variable.VariableType;
   Name.Assignable:=not Variable.ReadOnly;
   if Variable.Kind=TGUSLVariableKind.Shared then begin
    Name.ExpressionType:=Name.ExpressionType.LoadedType;
   end;
  end else if aExpression is TGUSLUnary then begin
   result:=CheckUnary(TGUSLUnary(aExpression));

  end else if aExpression is TGUSLBinary then begin
   result:=CheckBinary(TGUSLBinary(aExpression));
  end else if aExpression is TGUSLConditional then begin
   result:=CheckConditional(TGUSLConditional(aExpression));
  end else if aExpression is TGUSLAssignment then begin
   result:=CheckAssignment(TGUSLAssignment(aExpression));
  end else if aExpression is TGUSLMember then begin
   result:=CheckMember(TGUSLMember(aExpression));
  end else if aExpression is TGUSLIndex then begin
   result:=CheckIndex(TGUSLIndex(aExpression));
  end else if aExpression is TGUSLCall then begin
   result:=CheckCall(TGUSLCall(aExpression));
  end else if aExpression is TGUSLConvert then begin

   // Made by the checker itself, already of its type
  end else begin
   Fail(aExpression,'An expression the checker does not know');
  end;

  if assigned(fCurrent) and not fCurrent.HasExternalEffects then begin
   if result is TGUSLAssignment then begin
    fCurrent.HasExternalEffects:=WritesExternal(TGUSLAssignment(result).Target);
   end else if result is TGUSLUnary then begin
    if TGUSLUnary(result).Operator_ in [TGUSLUnaryOperator.PreIncrement,TGUSLUnaryOperator.PreDecrement,
                                        TGUSLUnaryOperator.PostIncrement,TGUSLUnaryOperator.PostDecrement] then begin
     fCurrent.HasExternalEffects:=WritesExternal(TGUSLUnary(result).Operand);
    end;
   end else if result is TGUSLCall then begin
    fCurrent.HasExternalEffects:=CallHasEffect(TGUSLCall(result));
    for Index:=0 to length(TGUSLCall(result).Arguments)-1 do begin
     if (GUSLCallArgumentMode(TGUSLCall(result),Index)<>TGUSLParameterMode.Input) and WritesExternal(TGUSLCall(result).Arguments[Index]) then begin
      fCurrent.HasExternalEffects:=true;
      break;
     end;
    end;
   end;
  end;
  if (result.ExpressionType.Base in [TGUSLBase.RayQuery,TGUSLBase.AccelerationStructure]) and not aOpaqueArgument then begin
   Fail(aExpression,'Opaque ray handles can only be used as call arguments');
  end;
  if (result.ExpressionType.IsStruct and result.ExpressionType.Struct.InterfaceBlock) and not aBlockBase then begin
   FailAtStart(result,'An interface block is accessed through its members');
  end;
  if (result.ExpressionType.ArrayLength<>0) and not aIndexBase then begin
   FailAtStart(result,'An array member must be indexed');
  end;

  // Indexing only needs the element type. Passing the array as a value needs its full shape.
  if ((result.ExpressionType.ArrayLength<>0) and not aAllowIncompleteArray) and HasUnsizedDimension(result.ExpressionType) then begin
   Variable:=RootVariable(result);
   if assigned(Variable) then begin
    Variable.RaiseInitializerError;
   end;
  end;

 finally
  fWriting:=SavedWriting;
 end;

end;

// Check the operand type and assign the result type of the unary operator.
function TGUSLChecker.CheckUnary(const aUnary:TGUSLUnary):TGUSLExpression;
var Operand:TGUSLType;
begin

 result:=aUnary;
 aUnary.Operand:=CheckExpression(aUnary.Operand);
 Operand:=aUnary.Operand.ExpressionType;

 case aUnary.Operator_ of
  TGUSLUnaryOperator.Invert:begin
   if not Operand.Equals(TGUSLType.BoolType) then begin
    Fail(aUnary,'"!" is for a bool; not(...) inverts a bvec');
   end;
  end;
  TGUSLUnaryOperator.BitNot:begin
   if not Operand.IsInteger then begin
    Fail(aUnary,'"~" is for ints and uints, not for a '+String(Operand.Name));
   end;
  end;
  TGUSLUnaryOperator.Negate,TGUSLUnaryOperator.Plus:begin
   if not Operand.IsNumeric then begin
    Fail(aUnary,'A sign is for numbers, not for a '+String(Operand.Name));
   end;
  end;
  else begin
   if not (Operand.IsNumeric and aUnary.Operand.Assignable) then begin
    Fail(aUnary,'++ and -- are for a variable of numbers');
   end;
  end;
 end;

 aUnary.ExpressionType:=Operand;

end;

// Check both operands and choose the result type of the binary operation.
function TGUSLChecker.CheckBinary(const aBinary:TGUSLBinary):TGUSLExpression;
var Left,Right,Common:TGUSLType;
    Size:TGUSLInt32;
begin

 result:=aBinary;
 aBinary.Left:=CheckExpression(aBinary.Left,aBinary.Operator_ in [TGUSLBinaryOperator.Equal,TGUSLBinaryOperator.NotEqual]);
 aBinary.Right:=CheckExpression(aBinary.Right,aBinary.Operator_ in [TGUSLBinaryOperator.Equal,TGUSLBinaryOperator.NotEqual]);
 Left:=aBinary.Left.ExpressionType;
 Right:=aBinary.Right.ExpressionType;

 case aBinary.Operator_ of
  TGUSLBinaryOperator.Sequence:begin
   aBinary.ExpressionType:=Right;
  end;
  TGUSLBinaryOperator.LogicalAnd,TGUSLBinaryOperator.LogicalOr,TGUSLBinaryOperator.LogicalXor:begin
   if not (Left.Equals(TGUSLType.BoolType) and Right.Equals(TGUSLType.BoolType)) then begin
    Fail(aBinary,'&&, ^^ and || require boolean operands');
   end;

   aBinary.ExpressionType:=TGUSLType.BoolType;
  end;

  TGUSLBinaryOperator.Equal,TGUSLBinaryOperator.NotEqual,TGUSLBinaryOperator.Less,TGUSLBinaryOperator.LessEqual,
  TGUSLBinaryOperator.Greater,TGUSLBinaryOperator.GreaterEqual:begin
 if ((Left.Matrix or Right.Matrix) or (Left.IsStruct or Right.IsStruct)) or ((Left.ArrayLength>0) or (Right.ArrayLength>0)) then begin
  if (not Left.Equals(Right)) or not (aBinary.Operator_ in [TGUSLBinaryOperator.Equal,TGUSLBinaryOperator.NotEqual]) then begin
     Fail(aBinary,'Aggregate equality requires operands of the same type and shape');
    end;
    aBinary.ExpressionType:=TGUSLType.BoolType;
    exit;
   end;
   if (Left.Base=TGUSLBase.BufferReference) or (Right.Base=TGUSLBase.BufferReference) then begin
    Fail(aBinary,'Compare the address bits of a buffer reference explicitly');
   end;

   if not CommonType(aBinary.Left,aBinary.Right,Common) then begin
    Fail(aBinary,'A '+String(Left.Name)+' and a '+String(Right.Name)+' are not compared');
   end;

   if (aBinary.Operator_ in [TGUSLBinaryOperator.Less,TGUSLBinaryOperator.LessEqual,TGUSLBinaryOperator.Greater,TGUSLBinaryOperator.GreaterEqual]) and
     not Common.IsNumeric then begin
    Fail(aBinary,'<, <=, > and >= are for numbers');
   end;

   aBinary.Left:=ConvertTo(aBinary.Left,Common,'The left side');
   aBinary.Right:=ConvertTo(aBinary.Right,Common,'The right side');
   if aBinary.Operator_ in [TGUSLBinaryOperator.Equal,TGUSLBinaryOperator.NotEqual] then begin
    aBinary.ExpressionType:=TGUSLType.BoolType;
   end else begin
    aBinary.ExpressionType:=TGUSLType.Make(TGUSLBase.Bool,Common.Size);
   end;
  end;
  TGUSLBinaryOperator.BitAnd,TGUSLBinaryOperator.BitOr,TGUSLBinaryOperator.BitXor:begin

   // Integers of one type, the scalar spread where the other side is a vector
   if not CommonType(aBinary.Left,aBinary.Right,Common) then begin
    if (Left.IsInteger and Right.IsInteger) and (Left.Base<>Right.Base) then begin
     Fail(aBinary,'An int and a uint: uint(...) or int(...) makes one the other');
    end;

    Fail(aBinary,'A '+String(Left.Name)+' and a '+String(Right.Name)+' do not go together');
   end;

   if not Common.IsInteger then begin
    Fail(aBinary,'&, | and ^ are for ints and uints, not for a '+String(Common.Name));
   end;

   aBinary.Left:=ConvertTo(aBinary.Left,Common,'The left side');
   aBinary.Right:=ConvertTo(aBinary.Right,Common,'The right side');
   aBinary.ExpressionType:=Common;
  end;
  TGUSLBinaryOperator.ShiftLeft,TGUSLBinaryOperator.ShiftRight:begin

   // An integer shifted by integers, a scalar or as many as it has; it keeps its type
   if not (Left.IsInteger and Right.IsInteger) then begin
    Fail(aBinary,'<< and >> are for ints and uints, not for a '+String(Left.Name)+' and a '+String(Right.Name));
   end;

   if (Right.Size>1) and (Right.Size<>Left.Size) then begin
    Fail(aBinary,'A '+String(Left.Name)+' is shifted by a scalar or by a vector of its size');
   end;

   if IsIntLiteral(aBinary.Right) and (Left.Base=TGUSLBase.UInt) then begin
    aBinary.Right:=ConvertTo(aBinary.Right,TGUSLType.UIntType,'The shift');
   end;

   aBinary.ExpressionType:=Left;
  end;
  else begin

   // The inner dimensions must agree. Convert a vector to the matrix's scalar type before multiplication.
   if (aBinary.Operator_=TGUSLBinaryOperator.Multiply) and (Left.Matrix or Right.Matrix) then begin
    if (Left.Matrix and Right.Matrix) and ((Left.Columns=Right.Rows) and (Left.Base=Right.Base)) then begin
     aBinary.ExpressionType:=TGUSLType.MakeMatrix(Left.Base,Left.Rows,Right.Columns);
     aBinary.MatrixProduct:=true;
    end else if (Left.Matrix and Right.IsVector) and (Right.Size=Left.Columns) then begin
     aBinary.Right:=ConvertTo(aBinary.Right,Right.WithBase(Left.Base),'The column vector');
     aBinary.ExpressionType:=Left.ColumnType;
     aBinary.MatrixProduct:=true;
    end else if (Right.Matrix and Left.IsVector) and (Left.Size=Right.Rows) then begin
     aBinary.Left:=ConvertTo(aBinary.Left,Right.ColumnType,'The row vector');
     aBinary.ExpressionType:=TGUSLType.Make(Right.Base,Right.Columns);
     aBinary.MatrixProduct:=true;
    end else if (Left.Matrix and Right.IsScalar) and (ConversionCost(aBinary.Right,Left.ScalarType)>=0) then begin
     aBinary.Right:=ConvertTo(aBinary.Right,Left.ScalarType,'The factor');
     aBinary.ExpressionType:=Left;
    end else if (Right.Matrix and Left.IsScalar) and (ConversionCost(aBinary.Left,Right.ScalarType)>=0) then begin
     aBinary.Left:=ConvertTo(aBinary.Left,Right.ScalarType,'The factor');
     aBinary.ExpressionType:=Right;
    end else begin
     Fail(aBinary,'A '+String(Left.Name)+' is not multiplied by a '+String(Right.Name));
    end;

    exit;
   end;

   // Anything else of matrices: a sum or a difference of two of one size
   if Left.Matrix or Right.Matrix then begin

    if not (Left.Equals(Right) and (aBinary.Operator_ in [TGUSLBinaryOperator.Add,TGUSLBinaryOperator.Subtract])) then begin
     Fail(aBinary,'Matrices are added to, taken from and multiplied by matrices of their size');
    end;

    aBinary.ExpressionType:=Left;
    exit;

   end;

   // Numbers of one type, the scalar spread where the other side is a vector
   if not CommonType(aBinary.Left,aBinary.Right,Common) then begin

    if (Left.IsInteger and Right.IsInteger) and (Left.Base<>Right.Base) then begin
     Fail(aBinary,'An int and a uint: uint(...) or int(...) makes one the other');
    end;

    if Left.IsInteger<>Right.IsInteger then begin
     Fail(aBinary,'An integer and a float: float(...) makes the integer one');
    end;

    Fail(aBinary,'A '+String(Left.Name)+' and a '+String(Right.Name)+' do not go together');

   end;

   if not Common.IsNumeric then begin
    Fail(aBinary,'Arithmetic is for numbers, not for a '+String(Common.Name));
   end;

   Size:=Common.Size;
   aBinary.Left:=ConvertTo(aBinary.Left,Common,'The left side');
   aBinary.Right:=ConvertTo(aBinary.Right,Common,'The right side');
   aBinary.ExpressionType:=Common.WithSize(Size);
  end;
 end;

end;

// The condition a bool, or a bvec choosing each component of the vectors of its size
function TGUSLChecker.CheckConditional(const aConditional:TGUSLConditional):TGUSLExpression;
var Condition,Common:TGUSLType;

 // Fixed arrays are values. A descriptor table or an unsized storage tail requires an index.
 function CheckArm(const aArm:TGUSLExpression):TGUSLExpression;
 begin
  result:=CheckExpression(aArm,true);
  if (result.ExpressionType.ArrayLength<0) or
     ((result is TGUSLNameExpression) and (TGUSLNameExpression(result).Variable.DescriptorLength<>0)) then begin
   FailAtStart(result,'A conditional arm requires a value of fixed size');
  end;
 end;

begin

 result:=aConditional;
 aConditional.Condition:=CheckExpression(aConditional.Condition);
 aConditional.IfTrue:=CheckArm(aConditional.IfTrue);
 aConditional.IfFalse:=CheckArm(aConditional.IfFalse);
 Condition:=aConditional.Condition.ExpressionType;

 if Condition.Base<>TGUSLBase.Bool then begin
  FailAtStart(aConditional.Condition,'The condition of ?: is a bool or a bvec');
 end;

 // A scalar condition evaluates one arm. A vector mask needs both values.
 if not CommonType(aConditional.IfTrue,aConditional.IfFalse,Common) then begin
  Fail(aConditional,'The two sides of ?: are a '+string(aConditional.IfTrue.ExpressionType.Name)+' and a '+
       string(aConditional.IfFalse.ExpressionType.Name));
 end;

 if Condition.Size>1 then begin
  if HasEffect(aConditional.IfTrue) or HasEffect(aConditional.IfFalse) then begin
   Fail(aConditional,'Both arms of a vector ?: must be free of side effects');
  end;
  if Common.Base=TGUSLBase.BufferReference then begin
   Fail(aConditional,'Choosing a buffer reference requires a scalar bool');
  end;
  if (not (Common.IsScalar or Common.IsVector)) or (Common.Size>Condition.Size) then begin
   Fail(aConditional,'A '+string(Condition.Name)+' chooses between vectors of its size');
  end;

  Common:=Common.WithSize(Condition.Size);
 end;

 aConditional.IfTrue:=ConvertTo(aConditional.IfTrue,Common,'The first side of ?:');
 aConditional.IfFalse:=ConvertTo(aConditional.IfFalse,Common,'The second side of ?:');
 aConditional.ExpressionType:=Common;

end;

// An unqualified block member uses the same access checks and storage path as an explicit member.
function TGUSLChecker.ExpandBlockMember(const aName:TGUSLNameExpression;const aVariable:TGUSLVariable):TGUSLMember;
var Owner:TGUSLNameExpression;
begin
 Owner:=TGUSLNameExpression(NewNode(TGUSLNameExpression.Create,aName));
 Owner.Variable:=aVariable.BlockOwner;
 Owner.Name:=Owner.Variable.Name;
 result:=TGUSLMember(NewNode(TGUSLMember.Create,aName));
 result.Target:=Owner;
 result.Name:=aVariable.Name;
end;

// Validate the assignment target and convert the assigned value.
function TGUSLChecker.CheckAssignment(const aAssignment:TGUSLAssignment):TGUSLExpression;
var Target:TGUSLType;
    Variable:TGUSLVariable;
    SavedWriting:boolean;
begin

 result:=aAssignment;

 // The target of = is written only, that of the other assignments read as well
 SavedWriting:=fWriting;
 fWriting:=aAssignment.Operator_=TGUSLAssignmentOperator.Assign;

 try
  aAssignment.Target:=CheckExpression(aAssignment.Target,true);
 finally
  fWriting:=SavedWriting;
 end;

 aAssignment.Value:=CheckExpression(aAssignment.Value,aAssignment.Target.ExpressionType.ArrayLength>0);
 if aAssignment.Target.ExpressionType.ArrayLength<0 then begin
  Fail(aAssignment,'Index the runtime array before assigning a value');
 end;

 if not aAssignment.Target.Assignable then begin

  if assigned(GUSLPhysicalElement(aAssignment.Target)) then begin
   FailAtStart(aAssignment.Target,'This physical buffer element is readonly or cannot be assigned to');
  end;
  Variable:=RootVariable(aAssignment.Target);

  if assigned(Variable) then begin
   case Variable.Kind of
    TGUSLVariableKind.Buffer:begin
     FailAtStart(aAssignment.Target,'"'+String(Variable.Name)+'" is a readonly buffer, which is not written');
    end;
    TGUSLVariableKind.Push:begin
     FailAtStart(aAssignment.Target,'"'+String(Variable.Name)+'" is a push constant, which is not written');
    end;
    TGUSLVariableKind.Spec:begin
     FailAtStart(aAssignment.Target,'"'+String(Variable.Name)+'" is a spec constant, which is not written');
    end;
    TGUSLVariableKind.Builtin:begin
     FailAtStart(aAssignment.Target,'"'+String(Variable.Name)+'" is given by the device and not written');
    end;
    TGUSLVariableKind.Constant:begin
     FailAtStart(aAssignment.Target,'"'+String(Variable.Name)+'" is a constant, which is not written');
    end;
    else begin
    end;
   end;
  end;

  FailAtStart(aAssignment.Target,'This cannot be assigned to');

 end;

 // Check the assignment against the destination type.
 Target:=aAssignment.Target.ExpressionType;
 if (Target.ArrayLength>0) and (aAssignment.Operator_<>TGUSLAssignmentOperator.Assign) then begin
  Fail(aAssignment,'Only simple assignment is defined for arrays');
 end;
 if Target.Base in [TGUSLBase.RayQuery,TGUSLBase.AccelerationStructure] then Fail(aAssignment,'An opaque ray handle cannot be assigned');

 if aAssignment.Operator_ in [TGUSLAssignmentOperator.BitAnd,TGUSLAssignmentOperator.BitOr,TGUSLAssignmentOperator.BitXor,
                              TGUSLAssignmentOperator.ShiftLeft,TGUSLAssignmentOperator.ShiftRight] then begin

  // &=, |=, ^=, <<= and >>= of integers; a shift by a scalar or by as many as the target has
  if not Target.IsInteger then begin
   Fail(aAssignment,'&=, |=, ^=, <<= and >>= are for ints and uints, not for a '+String(Target.Name));
  end;

  if aAssignment.Operator_ in [TGUSLAssignmentOperator.ShiftLeft,TGUSLAssignmentOperator.ShiftRight] then begin

   if not aAssignment.Value.ExpressionType.IsInteger then begin
    FailAtStart(aAssignment.Value,'A shift is by ints or uints');
   end;

   if (aAssignment.Value.ExpressionType.Size>1) and (aAssignment.Value.ExpressionType.Size<>Target.Size) then begin
    FailAtStart(aAssignment.Value,'A '+String(Target.Name)+' is shifted by a scalar or by a vector of its size');
   end;

   if IsIntLiteral(aAssignment.Value) and (Target.Base=TGUSLBase.UInt) then begin
    aAssignment.Value:=ConvertTo(aAssignment.Value,TGUSLType.UIntType,'The shift');
   end;

   aAssignment.ExpressionType:=Target;
   exit;

  end;
 end else if aAssignment.Operator_<>TGUSLAssignmentOperator.Assign then begin

  if not Target.IsNumeric then begin
   Fail(aAssignment,'Arithmetic is for numbers, not for a '+String(Target.Name));
  end;

  if (Target.Matrix and (aAssignment.Operator_=TGUSLAssignmentOperator.Multiply)) and aAssignment.Value.ExpressionType.Matrix then begin
   if ((Target.Columns<>aAssignment.Value.ExpressionType.Columns) or (Target.Columns<>aAssignment.Value.ExpressionType.Rows)) or
      (Target.Base<>aAssignment.Value.ExpressionType.Base) then begin
    Fail(aAssignment,'Matrix product does not fit its destination');
   end;
   aAssignment.ExpressionType:=Target;
   exit;
  end else if Target.Matrix and (aAssignment.Operator_=TGUSLAssignmentOperator.Multiply) then begin
   aAssignment.Value:=ConvertTo(aAssignment.Value,Target.ScalarType,'The matrix factor');
   aAssignment.ExpressionType:=Target;
   exit;
  end else if Target.Matrix and (aAssignment.Operator_ in [TGUSLAssignmentOperator.Divide,TGUSLAssignmentOperator.Modulo]) then begin
   Fail(aAssignment,'Matrix compound assignment supports addition, subtraction and multiplication');
  end;

 end;

 aAssignment.Value:=ConvertTo(aAssignment.Value,Target,'The value assigned');
 aAssignment.ExpressionType:=Target;

end;

// Resolve a struct member or vector swizzle.
function TGUSLChecker.CheckMember(const aMember:TGUSLMember):TGUSLExpression;
var Target:TGUSLType;
    Swizzle:TGUSLSwizzle;
    Index,Set_,FirstSet,Component,Other:TGUSLInt32;
    Repeated:boolean;
begin

 result:=aMember;
 aMember.Target:=CheckExpression(aMember.Target,false,false,true);
 Target:=aMember.Target.ExpressionType;

 // A member of a struct by its name
 if Target.IsStruct then begin

  aMember.MemberIndex:=Target.Struct.IndexOf(aMember.Name);

  if aMember.MemberIndex<0 then begin
   Fail(aMember,'The struct '+String(Target.Name)+' has no member "'+String(aMember.Name)+'"');
  end;

  aMember.Count:=1;
  aMember.ExpressionType:=Target.StorageMemberType(aMember.MemberIndex);
  aMember.Assignable:=aMember.Target.Assignable;
  exit;

 end;

 if not (Target.IsVector or Target.IsScalar) then begin
  Fail(aMember,'A '+String(Target.Name)+' has no members');
 end;

 if (length(aMember.Name)<1) or (length(aMember.Name)>4) then begin
  Fail(aMember,'"'+String(aMember.Name)+'" takes one to four components');
 end;

 // Each component below the size of the target, all of one set
 FirstSet:=-1;
 Repeated:=false;
 Swizzle:=aMember.Swizzle;

 for Index:=1 to length(aMember.Name) do begin

  Component:=GUSLSwizzleIndex(aMember.Name[Index],Set_);

  if (Component<0) or (Component>=Target.Size) then begin
   Fail(aMember,'A '+String(Target.Name)+' has no component "'+String(aMember.Name[Index])+'"');
  end;

  if (FirstSet>=0) and (Set_<>FirstSet) then begin
   Fail(aMember,'"'+String(aMember.Name)+'" mixes x y z w, r g b a and s t p q');
  end;

  FirstSet:=Set_;

  for Other:=0 to Index-2 do begin
   if Swizzle[Other]=Component then begin
    Repeated:=true;
   end;
  end;

  Swizzle[Index-1]:=Component;

 end;

 // Assignable where the target is and no component comes twice
 aMember.Swizzle:=Swizzle;
 aMember.Count:=length(aMember.Name);
 aMember.ExpressionType:=Target.ScalarType.WithSize(aMember.Count);
 aMember.Assignable:=aMember.Target.Assignable and not Repeated;

end;

function ConstantComponent(const aExpression:TGUSLExpression;const aIndex:TGUSLInt32;out aValue:TGUSLInt32):boolean; forward;

// Each API exposes one descriptor range. The last source subscript varies fastest within that range.
function TGUSLChecker.CheckBlockIndices(const aIndex:TGUSLIndex;const aLengthQuery:boolean):TGUSLInt32;
var Target,Linear,Operand:TGUSLExpression;
    Name:TGUSLNameExpression;
    Variable:TGUSLVariable;
    Subscripts:TGUSLExpressions;
    Index,Count,Rank,Bound,Component:TGUSLInt32;
    Value:TGUSLInt64;
    Conversion:TGUSLConvert;
    SavedWriting,Known:boolean;

 // The flat descriptor index is unsigned even when its source subscripts have different types.
 function IndexLiteral(const aValue:TGUSLUInt32):TGUSLLiteral;
 begin
  result:=TGUSLLiteral(NewNode(TGUSLLiteral.Create,Operand));
  result.Kind:=TGUSLLiteralKind.UInt;
  result.IntValue:=aValue;
  result.FloatValue:=aValue;
  result.ExpressionType:=TGUSLType.UIntType;
 end;

 // Multiplication by the next dimension's extent and addition of its subscript use the same type.
 function IndexOperation(const aOperator:TGUSLBinaryOperator;const aLeft,aRight:TGUSLExpression):TGUSLBinary;
 begin
  result:=TGUSLBinary(NewNode(TGUSLBinary.Create,Operand));
  result.Operator_:=aOperator;
  result.Left:=aLeft;
  result.Right:=aRight;
  result.ExpressionType:=TGUSLType.UIntType;
 end;

begin

 // Only subscripts directly on the block name form descriptor coordinates.
 result:=0;
 Target:=aIndex;
 Count:=0;
 while Target is TGUSLIndex do begin
  inc(Count);
  Target:=TGUSLIndex(Target).Target;
 end;
 if not (Target is TGUSLNameExpression) then begin
  exit;
 end;
 Name:=TGUSLNameExpression(Target);
 Variable:=fScope.Find(Name.Name);
 if (not assigned(Variable)) or (length(Variable.DescriptorDimensions)=0) then begin
  exit;
 end;

 Rank:=length(Variable.DescriptorDimensions);
 if aIndex.StorageBlockElement then begin
  Rank:=1;
 end;
 if (Count>Rank) or ((Count<Rank) and not aLengthQuery) then begin
  Fail(aIndex,'A storage block instance requires one index per descriptor dimension');
 end;
 if aLengthQuery and (Count=Rank) then begin
  Fail(aIndex,'A storage block instance has no length of its own');
 end;

 // Check the subscripts from the outermost to the innermost. Writes still read their indices.
 SetLength(Subscripts,Count);
 Target:=aIndex;
 for Index:=Count-1 downto 0 do begin
  Subscripts[Index]:=TGUSLIndex(Target).Index;
  Target:=TGUSLIndex(Target).Target;
 end;
 Linear:=nil;
 SavedWriting:=fWriting;
 fWriting:=false;
 try
  for Index:=0 to Count-1 do begin
   Operand:=CheckExpression(Subscripts[Index]);
   if not (Operand.ExpressionType.IsInteger and Operand.ExpressionType.IsScalar) then begin
    FailAtStart(Operand,'A descriptor index must be an integer');
   end;
   Bound:=Variable.DescriptorDimensions[Index];
   if aIndex.StorageBlockElement then begin
    Bound:=Variable.DescriptorLength;
   end;
   Known:=Operand is TGUSLLiteral;
   if Known then begin
    Value:=TGUSLLiteral(Operand).IntValue;
   end else if (Operand.ExpressionType.ScalarBytes<=4) and ConstantComponent(Operand,0,Component) then begin
    Known:=true;
    if Operand.ExpressionType.Base=TGUSLBase.UInt then begin
     Value:=TGUSLUInt32(Component);
    end else begin
     Value:=Component;
    end;
   end;
   if Known then begin
    if ((Value<0) or (Value>high(TGUSLUInt32))) or ((Bound>0) and (Value>=Bound)) then begin
     FailAtStart(Operand,'Storage block index outside its declared dimension');
    end;
   end;
   if aLengthQuery then begin
    if HasEffect(Operand) then begin
     FailAtStart(Operand,'The operand of a compile-time length() must have no side effects');
    end;
    continue;
   end;

   if Known then begin
    Operand:=IndexLiteral(TGUSLUInt32(Value));
   end else if (Count>1) and not Operand.ExpressionType.Equals(TGUSLType.UIntType) then begin
    Conversion:=TGUSLConvert(NewNode(TGUSLConvert.Create,Operand));
    Conversion.Value:=Operand;
    Conversion.ExpressionType:=TGUSLType.UIntType;
    Operand:=Conversion;
   end;
   if Index=0 then begin
    Linear:=Operand;
   end else if Known and (Linear is TGUSLLiteral) then begin
    Value:=(TGUSLLiteral(Linear).IntValue*Bound)+Value;
    if Value>high(TGUSLUInt32) then begin
     FailAtStart(Operand,'Storage block descriptor index exceeds the supported range');
    end;
    Linear:=IndexLiteral(TGUSLUInt32(Value));
   end else begin
    Linear:=IndexOperation(TGUSLBinaryOperator.Multiply,Linear,IndexLiteral(Bound));
    Linear:=IndexOperation(TGUSLBinaryOperator.Add,Linear,Operand);
   end;
  end;
 finally
  fWriting:=SavedWriting;
 end;

 if aLengthQuery then begin
  result:=Variable.DescriptorDimensions[Count];
 end else begin
  if Variable.WriteOnly and not fWriting then begin
   Fail(Name,'Cannot read a writeonly buffer');
  end;
  Name.Variable:=Variable;
  Name.ExpressionType:=Variable.VariableType;
  Variable.Referenced:=true;
  aIndex.Target:=Name;
  aIndex.Index:=Linear;
  aIndex.StorageBlockElement:=true;
  aIndex.ExpressionType:=Variable.VariableType;
  aIndex.Assignable:=not Variable.ReadOnly;
  result:=-1;
 end;

end;

// Check the subscript and determine the indexed element's type.
function TGUSLChecker.CheckIndex(const aIndex:TGUSLIndex):TGUSLExpression;
var Target:TGUSLType;
    Name:TGUSLNameExpression;
    Variable:TGUSLVariable;
    SavedWriting:boolean;
begin

 result:=aIndex;
 if CheckBlockIndices(aIndex,false)<>0 then begin
  exit;
 end;

 // The index is read even where the element is written
 SavedWriting:=fWriting;
 fWriting:=false;

 try
  aIndex.Index:=CheckExpression(aIndex.Index);
 finally
  fWriting:=SavedWriting;
 end;

 if not (aIndex.Index.ExpressionType.IsScalar and aIndex.Index.ExpressionType.IsInteger) then begin
  FailAtStart(aIndex.Index,'An index is an int or a uint');
 end;

 // An element of a buffer or of a shared array: what it holds, as a value an int or a uint for 8- and 16-bit
 // integers; a writeonly buffer is not read
 if aIndex.Target is TGUSLNameExpression then begin

  Name:=TGUSLNameExpression(aIndex.Target);
  Variable:=fScope.Find(Name.Name);

  if (assigned(Variable) and (Variable.Kind=TGUSLVariableKind.UniformBuffer)) and (Variable.DescriptorLength<>0) then begin
   Name.Variable:=Variable;
   Name.ExpressionType:=Variable.VariableType;
   Variable.Referenced:=true;
   aIndex.ExpressionType:=Variable.VariableType;
   aIndex.Assignable:=false;
   exit;
  end else if assigned(Variable) and Variable.IsArray then begin

   Variable.Referenced:=true;

   if Variable.WriteOnly and not fWriting then begin
    if Variable.Kind=TGUSLVariableKind.Output then begin
     Fail(Name,'Mesh outputs are write-only');
    end;
    Fail(Name,'"'+String(Variable.Name)+'" is a writeonly buffer, which is not read');
   end;

   Name.Variable:=Variable;
   Name.ExpressionType:=Variable.VariableType;
   Name.Assignable:=not Variable.ReadOnly;
   aIndex.ExpressionType:=Variable.VariableType.LoadedType;
   aIndex.Assignable:=Name.Assignable;
   exit;

  end;

 end;

 aIndex.Target:=CheckExpression(aIndex.Target,true,false,false,true);
 Target:=aIndex.Target.ExpressionType;

 if Target.ArrayLength<>0 then begin
  aIndex.ExpressionType:=Target.ElementType;
 end else if Target.Base=TGUSLBase.BufferReference then begin
  CheckAddressConversion(aIndex,Target.Reference^.ElementType);
  fProgram.fUsesPhysicalStorage:=true;
  aIndex.AddressReference:=Target.Reference;
  aIndex.ExpressionType:=Target.Reference^.ElementType.LoadedType;
  aIndex.Assignable:=not Target.Reference^.ReadOnly;
  Variable:=RootVariable(aIndex.Target);
  if assigned(Variable) and Variable.WriteOnly then begin
   Fail(aIndex,'A device address cannot be read from writeonly storage');
  end;
  exit;
 end else if Target.Matrix then begin
  aIndex.ExpressionType:=Target.ColumnType;
 end else if Target.IsVector then begin
  aIndex.ExpressionType:=Target.ScalarType;
 end else begin
  Fail(aIndex,'A '+String(Target.Name)+' has no index');
 end;

 aIndex.Assignable:=aIndex.Target.Assignable;

end;

// A built-in function against the arguments: their cost, the types they become and what it gives; -1 where they
// do not fit
function TGUSLChecker.MatchBuiltin(const aBuiltin:TGUSLBuiltin;const aArguments:TGUSLExpressions;out aTargets:TGUSLArgumentTargets;out aResult:TGUSLType):TGUSLInt32;
var Index,GenSize,IntSize,UIntSize,BoolSize,Cost:TGUSLInt32;
    FloatBase:TGUSLBase;
    Argument:TGUSLType;
    Target:TGUSLType;
    NumberType,AtomicType:TGUSLType;
begin

 result:=-1;
 aTargets:=nil;
 aResult:=TGUSLType.VoidType;

 if length(aArguments)<>length(aBuiltin.Parameters) then begin
  exit;
 end;

 if aBuiltin.Code=TGUSLBuiltinCode.BooleanMix then begin
  Argument:=aArguments[0].ExpressionType;
  if (((not Argument.IsScalar) and not Argument.IsVector) or (Argument.ArrayLength<>0)) or
     (((not (Argument.IsNumeric or (Argument.Base=TGUSLBase.Bool))) or not Argument.Equals(aArguments[1].ExpressionType)) or
      not Argument.WithBase(TGUSLBase.Bool).Equals(aArguments[2].ExpressionType)) then begin
   exit;
  end;
  SetLength(aTargets,3);
  aTargets[0]:=Argument;
  aTargets[1]:=Argument;
  aTargets[2]:=aArguments[2].ExpressionType;
  aResult:=Argument;
  result:=0;
  exit;
 end;

 if aBuiltin.FirstOutput>=0 then begin
  Argument:=aArguments[0].ExpressionType;
  if not (Argument.IsScalar or Argument.IsVector) then begin
   exit;
  end;
  case aBuiltin.Code of
   TGUSLBuiltinCode.Modf,TGUSLBuiltinCode.Frexp:begin
    if not (Argument.Base in [TGUSLBase.Float,TGUSLBase.Double_]) then begin
     exit;
    end;
   end;
   TGUSLBuiltinCode.IMulExtended:begin
    if Argument.Base<>TGUSLBase.Int then begin
     exit;
    end;
   end;
   else begin
    if Argument.Base<>TGUSLBase.UInt then begin
     exit;
    end;
   end;
  end;
  SetLength(aTargets,length(aArguments));
  for Index:=0 to length(aArguments)-1 do begin
   Target:=Argument;
   if (aBuiltin.Code=TGUSLBuiltinCode.Frexp) and (Index=1) then begin
    Target:=Argument.WithBase(TGUSLBase.Int);
   end;
    if (not Target.Equals(aArguments[Index].ExpressionType)) or ((Index>=aBuiltin.FirstOutput) and not aArguments[Index].Assignable) then begin
    exit;
   end;
   aTargets[Index]:=Target;
  end;
  if aBuiltin.Result=TGUSLSpec.Void then begin
   aResult:=TGUSLType.VoidType;
  end else begin
   aResult:=Argument;
  end;
  result:=0;
  exit;
 end;

 // These signatures relate the dimensions of different types or vector widths.
 if aBuiltin.Code in [TGUSLBuiltinCode.MatrixCompMult..TGUSLBuiltinCode.Ldexp] then begin
  Argument:=aArguments[0].ExpressionType;
  case aBuiltin.Code of
   TGUSLBuiltinCode.MatrixCompMult:begin
    if (not Argument.Matrix) or not Argument.Equals(aArguments[1].ExpressionType) then begin
     exit;
    end;
    aResult:=Argument;
   end;
   TGUSLBuiltinCode.OuterProduct:begin
    Target:=aArguments[1].ExpressionType;
    if ((not Argument.IsVector) or not Target.IsVector) or
       ((Argument.Base<>Target.Base) or not (Argument.Base in [TGUSLBase.Float,TGUSLBase.Double_])) then begin
     exit;
    end;
    aResult:=TGUSLType.MakeMatrix(Argument.Base,Argument.Size,Target.Size);
   end;
   TGUSLBuiltinCode.PackDouble2x32:begin
    if not Argument.Equals(TGUSLType.Make(TGUSLBase.UInt,2)) then begin
     exit;
    end;
    aResult:=TGUSLType.Make(TGUSLBase.Double_);
   end;
   TGUSLBuiltinCode.UnpackDouble2x32:begin
    if not Argument.Equals(TGUSLType.Make(TGUSLBase.Double_)) then begin
     exit;
    end;
    aResult:=TGUSLType.Make(TGUSLBase.UInt,2);
   end;
   TGUSLBuiltinCode.Ldexp:begin
    if ((not (Argument.IsScalar or Argument.IsVector)) or not (Argument.Base in [TGUSLBase.Float,TGUSLBase.Double_])) or
       not aArguments[1].ExpressionType.Equals(Argument.WithBase(TGUSLBase.Int)) then begin
     exit;
    end;
    aResult:=Argument;
   end;
  end;
  SetLength(aTargets,length(aArguments));
  for Index:=0 to length(aTargets)-1 do begin
   aTargets[Index]:=aArguments[Index].ExpressionType;
  end;
  result:=0;
  exit;
 end;

 // What the alike parameters are: the largest vector among their arguments; a number or a value of the first that is
 // no number of the source
 GenSize:=0;
 IntSize:=0;
 UIntSize:=0;
 BoolSize:=0;
 FloatBase:=TGUSLBase.Float;
 NumberType:=TGUSLType.VoidType;
 AtomicType:=TGUSLType.VoidType;

 for Index:=0 to length(aArguments)-1 do begin

  Argument:=aArguments[Index].ExpressionType;
  if (Argument.Base=TGUSLBase.Double_) and
     (aBuiltin.Code in [TGUSLBuiltinCode.Sqrt,TGUSLBuiltinCode.InverseSqrt,TGUSLBuiltinCode.Abs..TGUSLBuiltinCode.Refract,
                        TGUSLBuiltinCode.Inverse,TGUSLBuiltinCode.Determinant,TGUSLBuiltinCode.FMA,TGUSLBuiltinCode.IsNaN,TGUSLBuiltinCode.IsInf,
                        TGUSLBuiltinCode.FaceForward]) then begin
   FloatBase:=TGUSLBase.Double_;
  end;

  case aBuiltin.Parameters[Index] of
   TGUSLSpec.UIntGen:begin
    if (Argument.Base=TGUSLBase.UInt) and not Argument.Matrix then begin
     UIntSize:=Max(UIntSize,Argument.Size);
    end else if IsIntLiteral(aArguments[Index]) and (LiteralValue(aArguments[Index])>=0.0) then begin
     UIntSize:=Max(UIntSize,1);
    end else begin
     exit;
    end;
   end;
   TGUSLSpec.Number,TGUSLSpec.Value:begin
    if Argument.Matrix or not (Argument.IsScalar or Argument.IsVector) then begin
     exit;
    end;

    if (aBuiltin.Parameters[Index]=TGUSLSpec.Number) and not Argument.IsNumeric then begin
     exit;
    end;

    if not (IsIntLiteral(aArguments[Index]) or IsFloatLiteral(aArguments[Index])) then begin
     if NumberType.IsVoid or ((Argument.Base in [TGUSLBase.Float,TGUSLBase.Double_]) and
        (NumberType.Base in [TGUSLBase.Int,TGUSLBase.UInt])) or
        ((Argument.Base=TGUSLBase.Double_) and (NumberType.Base=TGUSLBase.Float)) then begin
      NumberType:=Argument;
     end;
    end;
   end;
   TGUSLSpec.Atomic:begin
    if not Argument.IsScalar then begin
     exit;
    end;

    AtomicType:=Argument;
   end;
   TGUSLSpec.Gen:begin
    if (Argument.IsFloatLike or (((Argument.Base=TGUSLBase.Double_) and (FloatBase=TGUSLBase.Double_)) and not Argument.Matrix)) or
       ((Argument.Base in [TGUSLBase.Int,TGUSLBase.UInt]) and (Argument.IsScalar or Argument.IsVector)) then begin
     if not IsIntLiteral(aArguments[Index]) then begin
      GenSize:=Max(GenSize,Argument.Size);
     end else begin
      GenSize:=Max(GenSize,1);
     end;
    end else begin
     exit;
    end;
   end;
   TGUSLSpec.IntGen:begin
    if (Argument.Base=TGUSLBase.Int) and not Argument.Matrix then begin
     IntSize:=Max(IntSize,Argument.Size);
    end else begin
     exit;
    end;
   end;
   TGUSLSpec.BoolVector:begin
    if Argument.IsVector and (Argument.Base=TGUSLBase.Bool) then begin
     BoolSize:=Max(BoolSize,Argument.Size);
    end else begin
     exit;
    end;
   end;
   TGUSLSpec.Matrix:begin
    if (not Argument.Matrix) or ((Argument.Size<>Argument.Rows) and (aBuiltin.Code<>TGUSLBuiltinCode.Transpose)) then begin
     exit;
    end;
   end;
   else begin
   end;
  end;

 end;

 // A number or a value only of numbers of the source: the type of the first of them
 if NumberType.IsVoid then begin
  for Index:=0 to length(aArguments)-1 do begin
   if aBuiltin.Parameters[Index] in [TGUSLSpec.Number,TGUSLSpec.Value] then begin
    NumberType:=aArguments[Index].ExpressionType;
    break;
   end;
  end;
 end;

 // Each argument against its parameter
 SetLength(aTargets,length(aArguments));
 result:=0;

 for Index:=0 to length(aArguments)-1 do begin

  case aBuiltin.Parameters[Index] of
   TGUSLSpec.Gen:begin
    Target:=TGUSLType.Make(FloatBase,GenSize);
   end;
   TGUSLSpec.Float:begin
    Target:=TGUSLType.Make(FloatBase);
   end;
   TGUSLSpec.Half:begin
    Target:=TGUSLType.Make(TGUSLBase.Half);
   end;
   TGUSLSpec.IntGen:begin
    Target:=TGUSLType.Make(TGUSLBase.Int,IntSize);
   end;
   TGUSLSpec.Int:begin
    Target:=TGUSLType.IntType;
   end;
   TGUSLSpec.UIntGen:begin
    Target:=TGUSLType.Make(TGUSLBase.UInt,UIntSize);
   end;
   TGUSLSpec.UInt:begin
    Target:=TGUSLType.UIntType;
   end;
   TGUSLSpec.Number,TGUSLSpec.Value:begin
    Target:=NumberType;
   end;
   TGUSLSpec.Atomic,TGUSLSpec.AtomicValue:begin
    Target:=AtomicType;
   end;
   TGUSLSpec.Bool:begin
    Target:=TGUSLType.BoolType;
   end;
   TGUSLSpec.BoolVector:begin
    Target:=TGUSLType.Make(TGUSLBase.Bool,BoolSize);
   end;
   TGUSLSpec.Vec2:begin
    Target:=TGUSLType.Vec(2);
   end;
   TGUSLSpec.Vec3:begin
    Target:=TGUSLType.Make(FloatBase,3);
   end;
   TGUSLSpec.Vec4:begin
    Target:=TGUSLType.Vec(4);
   end;
   TGUSLSpec.UVec4:begin
    Target:=TGUSLType.Make(TGUSLBase.UInt,4);
   end;
   else begin
    Target:=aArguments[Index].ExpressionType;
   end;
  end;

  if (Target.Size=0) or Target.IsVoid then begin
   result:=-1;
   exit;
  end;

  Cost:=ConversionCost(aArguments[Index],Target);

  if Cost<0 then begin
   result:=-1;
   exit;
  end;

  aTargets[Index]:=Target;
  inc(result,Cost);

 end;

 // What it gives
 case aBuiltin.Result of
  TGUSLSpec.Gen:begin
   aResult:=TGUSLType.Make(FloatBase,GenSize);
  end;
  TGUSLSpec.IntGen:begin
   aResult:=TGUSLType.Make(TGUSLBase.Int,IntSize);
  end;
  TGUSLSpec.BoolVector:begin
   aResult:=TGUSLType.Make(TGUSLBase.Bool,BoolSize);
  end;
  TGUSLSpec.Matrix:begin
   aResult:=aArguments[0].ExpressionType;
   if aBuiltin.Code=TGUSLBuiltinCode.Transpose then begin
    aResult:=TGUSLType.MakeMatrix(aResult.Base,aResult.Size,aResult.Rows);
   end;
  end;
  TGUSLSpec.Float:begin
   aResult:=TGUSLType.Make(FloatBase);
  end;
  TGUSLSpec.Int:begin
   aResult:=TGUSLType.IntType;
  end;
  TGUSLSpec.Bool:begin
   aResult:=TGUSLType.BoolType;
  end;
  TGUSLSpec.Vec2:begin
   aResult:=TGUSLType.Vec(2);
  end;
  TGUSLSpec.Vec3:begin
   aResult:=TGUSLType.Make(FloatBase,3);
  end;
  TGUSLSpec.Vec4:begin
   aResult:=TGUSLType.Vec(4);
  end;
  TGUSLSpec.UVec4:begin
   aResult:=TGUSLType.Make(TGUSLBase.UInt,4);
  end;
  TGUSLSpec.UVec2:begin
   aResult:=TGUSLType.Make(TGUSLBase.UInt,2);
  end;
  TGUSLSpec.UInt64_:begin
   aResult:=TGUSLType.Make(TGUSLBase.UInt64_);
  end;
  TGUSLSpec.UIntGen:begin
   aResult:=TGUSLType.Make(TGUSLBase.UInt,UIntSize);
  end;
  TGUSLSpec.UInt:begin
   aResult:=TGUSLType.UIntType;
  end;
  TGUSLSpec.Number,TGUSLSpec.Value:begin
   aResult:=NumberType;
  end;
  TGUSLSpec.Atomic,TGUSLSpec.AtomicValue:begin
   aResult:=AtomicType;
  end;
  TGUSLSpec.IntFromGen:begin
   aResult:=TGUSLType.Make(TGUSLBase.Int,GenSize);
  end;
  TGUSLSpec.BoolFromGen:begin
   aResult:=TGUSLType.Make(TGUSLBase.Bool,GenSize);
  end;
  TGUSLSpec.IntFromWord:begin
   aResult:=TGUSLType.Make(TGUSLBase.Int,Max(IntSize,UIntSize));
  end;
  TGUSLSpec.UIntFromGen:begin
   aResult:=TGUSLType.Make(TGUSLBase.UInt,GenSize);
  end;
  TGUSLSpec.GenFromInt:begin
   aResult:=TGUSLType.Vec(IntSize);
  end;
  TGUSLSpec.GenFromUInt:begin
   aResult:=TGUSLType.Vec(UIntSize);
  end;
  else begin
   aResult:=TGUSLType.VoidType;
  end;
 end;

end;

// A function of the source against the arguments of a call: the arguments in the order of its parameters with the
// defaults filled in, the types they become, T where it is generic, and the cost; -1 where they do not fit
function TGUSLChecker.MatchFunction(const aFunction:TGUSLFunction;const aCall:TGUSLCall;out aArguments:TGUSLExpressions;
                                out aTargets:TGUSLArgumentTargets;out aActual:TGUSLTypes):TGUSLInt32;
var Index,ParameterIndex,Cost,TypeIndex,StructIndex:TGUSLInt32;
    Parameter:TGUSLParameter;
    ParameterType,Argument:TGUSLType;
    Resource:TGUSLVariable;
    ResourceName:TGUSLUTF8String;
    Found:boolean;
begin

 result:=-1;
 aArguments:=nil;
 aTargets:=nil;
 aActual:=nil;

 if length(aCall.Arguments)>length(aFunction.Parameters) then begin
  exit;
 end;

 // The arguments at their parameters: in their order, then by their names
 SetLength(aArguments,length(aFunction.Parameters));

 for Index:=0 to length(aArguments)-1 do begin
  aArguments[Index]:=nil;
 end;

 // Bind each supplied argument to its formal parameter.
 for Index:=0 to length(aCall.Arguments)-1 do begin
  if length(aCall.ArgumentNames[Index])=0 then begin
   aArguments[Index]:=aCall.Arguments[Index];
  end else begin

   Found:=false;

   for ParameterIndex:=0 to length(aFunction.Parameters)-1 do begin
    if aFunction.Parameters[ParameterIndex].Name=aCall.ArgumentNames[Index] then begin

     if assigned(aArguments[ParameterIndex]) then begin
      exit;
     end;

     aArguments[ParameterIndex]:=aCall.Arguments[Index];
     Found:=true;

    end;
   end;

   if not Found then begin
    exit;
   end;

  end;
 end;

 // Every parameter its argument or its default
 for Index:=0 to length(aArguments)-1 do begin
  if not (assigned(aArguments[Index]) or assigned(aFunction.Parameters[Index].Default)) then begin
   exit;
  end;
 end;

 // Infer each declared type separately. Untyped integer literals follow a typed operand when available.
 SetLength(aActual,length(aFunction.GenericNames));
 for TypeIndex:=0 to length(aActual)-1 do begin
  Found:=false;
  for Index:=0 to length(aArguments)-1 do begin
   if (aFunction.Parameters[Index].TypeName=aFunction.GenericNames[TypeIndex]) and assigned(aArguments[Index]) then begin
    Found:=true;
    if IsIntLiteral(aArguments[Index]) then begin
     continue;
    end;
    Argument:=aArguments[Index].ExpressionType;
    if not (Argument.IsScalar or Argument.IsVector) then begin
     exit;
    end;
    if aActual[TypeIndex].IsVoid then begin
     aActual[TypeIndex]:=Argument;
    end else if (Argument.Base<>aActual[TypeIndex].Base) or
                ((Argument.Size<>aActual[TypeIndex].Size) and Argument.IsVector and aActual[TypeIndex].IsVector) then begin
     exit;
    end else if Argument.IsVector then begin
     aActual[TypeIndex]:=Argument;
    end;
   end;
  end;
  if not Found then begin
   exit;
  end else if aActual[TypeIndex].IsVoid then begin
   aActual[TypeIndex]:=TGUSLType.FloatType;
  end;
 end;

 // Each argument against the type of its parameter
 SetLength(aTargets,length(aArguments));
 result:=0;

 for Index:=0 to length(aArguments)-1 do begin

  Parameter:=aFunction.Parameters[Index];

  if Parameter.ResourceParameter then begin
   Resource:=GUSLResourceVariable(aArguments[Index]);
   ResourceName:='';
   if assigned(Resource) then begin
    case Resource.Kind of
     TGUSLVariableKind.SampledImage:begin
      ResourceName:=Resource.TextureType.TypeName('sampler');
     end;
     TGUSLVariableKind.Texture:begin
      if Resource.TextureType.IsAttachment then begin
       ResourceName:=Resource.TextureType.TypeName('subpassInput');
      end else begin
       ResourceName:=Resource.TextureType.TypeName('texture');
      end;
     end;
     TGUSLVariableKind.Sampler:begin
      ResourceName:='sampler';
     end;
     TGUSLVariableKind.StorageImage:begin
      ResourceName:=Resource.TextureType.TypeName('image');
     end;
     TGUSLVariableKind.AtomicCounter:begin
      ResourceName:='atomic_uint';
     end;
     else begin
     end;
    end;
   end;
   if ResourceName<>Parameter.TypeName then begin
    result:=-1;
    exit;
   end;
   aTargets[Index]:=TGUSLType.UIntType;
   continue;
  end;

  TypeIndex:=aFunction.GenericIndex(Parameter.TypeName);
  if TypeIndex>=0 then begin
   ParameterType:=aActual[TypeIndex];
  end else if not TGUSLType.Parse(Parameter.TypeName,ParameterType) then begin

   StructIndex:=fStructs.IndexOf(String(Parameter.TypeName));

   if StructIndex<0 then begin
    result:=-1;
    exit;
   end;

   ParameterType:=TypeOfName(aFunction,Parameter.TypeName);

  end;

  ParameterType:=ParameterType.WithDimensions(Parameter.Dimensions);
  aTargets[Index]:=ParameterType;

  if assigned(aArguments[Index]) then begin

   Cost:=ConversionCost(aArguments[Index],ParameterType);

   Resource:=RootVariable(aArguments[Index]);
  if (assigned(Resource) and Resource.WriteOnly) and (Parameter.Mode<>TGUSLParameterMode.Output) then begin
    Cost:=-1;
   end;
   if (Parameter.Mode<>TGUSLParameterMode.Input) and
     ((not aArguments[Index].Assignable) or not aArguments[Index].ExpressionType.Equals(ParameterType)) then begin
    Cost:=-1;
   end;

   if Cost<0 then begin
    result:=-1;
    exit;
   end;

   inc(result,Cost);

  end;

 end;

end;

// A vector, a matrix or a scalar made of the arguments: as many components as it has, or one spread over all; a
// matrix by columns, or of one number on its diagonal
function TGUSLChecker.CheckConstruct(const aCall:TGUSLCall;const aType:TGUSLType):TGUSLExpression;
var Index,Count:TGUSLInt32;
    Argument:TGUSLType;
    Prefix:TGUSLMember;
    Components:TGUSLSwizzle;
begin

 result:=aCall;
 aCall.Kind:=TGUSLCallKind.Construct;
 aCall.ExpressionType:=aType;
 if aType.Base in [TGUSLBase.Int64_,TGUSLBase.UInt64_] then begin
  Require(aCall,TGUSLCapability.Int64,'64-bit integer constructors');
 end else if aType.Base=TGUSLBase.Double_ then begin
  TypeOfName(aCall,aType.Name);
 end;

 for Index:=0 to length(aCall.ArgumentNames)-1 do begin
  if length(aCall.ArgumentNames[Index])>0 then begin
   Fail(aCall,'A '+String(aType.Name)+' is made of its components, which have no names');
  end;
 end;

 if length(aCall.Arguments)=0 then begin
  Fail(aCall,'A '+String(aType.Name)+' is made of something');
 end;

 if aType.IsStorageOnly then begin
  Fail(aCall,'There are no values of the type '+String(aType.Name)+', which is a type of the elements of buffers and shared arrays only');
 end;

 if aType.Base in [TGUSLBase.RayQuery,TGUSLBase.AccelerationStructure] then Fail(aCall,'Opaque ray handles have no constructor');
 // A struct of its members in their order
 if aType.IsStruct then begin

  if length(aCall.Arguments)<>aType.Struct.Count then begin
   Fail(aCall,'The struct '+String(aType.Name)+' has '+IntToStr(aType.Struct.Count)+' members, not '+IntToStr(length(aCall.Arguments)));
  end;

  // Convert constructor arguments to their declared member types.
  for Index:=0 to length(aCall.Arguments)-1 do begin
   aCall.Arguments[Index]:=ConvertTo(aCall.Arguments[Index],aType.Struct[Index]^.MemberType,'The member "'+String(aType.Struct[Index]^.Name)+'"');
  end;

  exit;

 end;

 if (aType.Matrix and (length(aCall.Arguments)=1)) and
    (aCall.Arguments[0].ExpressionType.Matrix and (aCall.Arguments[0].ExpressionType.ArrayLength=0)) then begin
  exit;
 end;

 // The final vector argument may supply more components than the constructor needs.
 Count:=0;

 for Index:=0 to length(aCall.Arguments)-1 do begin

  Argument:=aCall.Arguments[Index].ExpressionType;

  if ((Argument.ArrayLength<>0) or (Argument.Matrix or Argument.IsVoid)) or
     (Argument.IsStruct or (Argument.Base in [TGUSLBase.AccelerationStructure,TGUSLBase.RayQuery,TGUSLBase.BufferReference])) then begin
   Fail(aCall.Arguments[Index],'A '+String(aType.Name)+' is made of scalars and vectors');
  end;

  if ((Index=(length(aCall.Arguments)-1)) and Argument.IsVector) and
     ((Count<aType.Components) and ((Count+Argument.Size)>aType.Components)) then begin
   Prefix:=TGUSLMember(NewNode(TGUSLMember.Create,aCall.Arguments[Index]));
   Prefix.Target:=aCall.Arguments[Index];
   Prefix.Count:=aType.Components-Count;
   Prefix.Name:=copy('xyzw',1,Prefix.Count);
   Components[0]:=0;
   Components[1]:=1;
   Components[2]:=2;
   Components[3]:=3;
   Prefix.Swizzle:=Components;
   Prefix.MemberIndex:=-1;
   Prefix.ExpressionType:=Argument.WithSize(Prefix.Count);
   aCall.Arguments[Index]:=Prefix;
   Count:=aType.Components;
  end else begin
   inc(Count,Argument.Components);
  end;

 end;

 // A scalar of one scalar; anything else of all its components or of one scalar for all
 if aType.IsScalar then begin
  if (length(aCall.Arguments)<>1) or not aCall.Arguments[0].ExpressionType.IsScalar then begin
   Fail(aCall,'A '+String(aType.Name)+' is made of one scalar');
  end;

  exit;
 end;

 if not ((Count=aType.Components) or ((length(aCall.Arguments)=1) and aCall.Arguments[0].ExpressionType.IsScalar)) then begin
  Fail(aCall,'A '+String(aType.Name)+' has '+IntToStr(aType.Components)+' components, not '+IntToStr(Count));
 end;

 // Numbers into the kind of the vector
 for Index:=0 to length(aCall.Arguments)-1 do begin
  if ((IsIntLiteral(aCall.Arguments[Index]) and (aType.Base in [TGUSLBase.Float,TGUSLBase.Half,TGUSLBase.Double_])) or
     ((IsIntLiteral(aCall.Arguments[Index]) and (aType.Base=TGUSLBase.UInt)) and (LiteralValue(aCall.Arguments[Index])>=0.0))) or
     (IsFloatLiteral(aCall.Arguments[Index]) and (aType.Base=TGUSLBase.Half)) then begin
   aCall.Arguments[Index]:=ConvertTo(aCall.Arguments[Index],aType.ScalarType,'A component');
  end;
 end;

end;

// Vulkan device addresses also work on profiles with two 32-bit words and no integer-64 arithmetic.
procedure TGUSLChecker.CheckAddressProfile(const aNode:TGUSLNode);
begin
 if fTarget<>TGUSLTarget.SPIRV then begin
  Fail(aNode,'Buffer device addresses require the Vulkan SPIR-V target');
 end;
 Require(aNode,TGUSLCapability.BufferDeviceAddress,'Physical storage access');
end;

// Physical storage follows the same narrow-storage rules as descriptor-backed storage buffers.
procedure TGUSLChecker.CheckAddressElement(const aNode:TGUSLNode;const aType:TGUSLType);
begin
 if (aType.IsVoid or aType.ContainsBool) or (aType.Base in [TGUSLBase.RayQuery,TGUSLBase.AccelerationStructure]) then begin
  Fail(aNode,'A physical buffer element needs a host-visible storage type');
 end;
 if aType.ContainsInt8 then begin
  Require(aNode,TGUSLCapability.StorageBuffer8Bit,'8-bit physical buffer elements');
 end;
 if aType.ContainsHalf or aType.ContainsInt16 then begin
  Require(aNode,TGUSLCapability.StorageBuffer16Bit,'16-bit physical buffer elements');
 end;
end;

// Converting two words to a physical pointer with OpBitcast also checks the pointee's arithmetic widths.
procedure TGUSLChecker.CheckAddressConversion(const aNode:TGUSLNode;const aType:TGUSLType);
begin
 if TGUSLCapability.Int64 in fOptions.Capabilities then begin
  exit;
 end;
 if aType.ContainsInt8 then begin
  Require(aNode,TGUSLCapability.Int8,'Address conversion for 8-bit storage on a profile without Int64');
 end;
 if aType.ContainsInt16 then begin
  Require(aNode,TGUSLCapability.Int16,'Address conversion for 16-bit integer storage on a profile without Int64');
 end;
 if aType.ContainsHalf then begin
  Require(aNode,TGUSLCapability.Float16,'Address conversion for half storage on a profile without Int64');
 end;
end;

// Raw loads and stores specify the layout type explicitly and take a byte address.
procedure TGUSLChecker.CheckAddressCall(const aCall:TGUSLCall);
var Index,Count:TGUSLInt32;
    Element:TGUSLType;
begin

 CheckAddressProfile(aCall);
 fProgram.fUsesPhysicalStorage:=true;
 Element:=TypeOfName(aCall,aCall.TypeArgument);
 CheckAddressElement(aCall,Element);
 CheckAddressConversion(aCall,Element);
 aCall.AddressElement:=Element;
 if aCall.Name='store' then begin
  aCall.Kind:=TGUSLCallKind.AddressStore;
  aCall.ExpressionType:=TGUSLType.VoidType;
  Count:=2;
 end else begin
  aCall.Kind:=TGUSLCallKind.AddressLoad;
  aCall.ExpressionType:=Element.LoadedType;
  Count:=1;
 end;

 if length(aCall.Arguments)<>Count then begin
  Fail(aCall,string(aCall.Name)+' expects '+IntToStr(Count)+' positional arguments');
 end;
 for Index:=0 to Count-1 do begin
  if aCall.ArgumentNames[Index]<>'' then begin
   Fail(aCall,'Address operations take positional arguments');
  end;
 end;
 if not (aCall.Arguments[0].ExpressionType.Equals(TGUSLType.Make(TGUSLBase.UInt64_)) or
         aCall.Arguments[0].ExpressionType.Equals(TGUSLType.Make(TGUSLBase.UInt,2))) then begin
  Fail(aCall,'A physical access requires a uint64 or uvec2 byte address');
 end;
 if aCall.Kind=TGUSLCallKind.AddressStore then begin
  aCall.Arguments[1]:=ConvertTo(aCall.Arguments[1],Element.LoadedType,'The value stored at a device address');
 end;

end;

// The stage, argument types and storage classes required by a ray operation.
procedure TGUSLChecker.CheckRayCall(const aCall:TGUSLCall;const aOp:TGUSLRayOperation);
type TRayStorageKinds=set of TGUSLVariableKind;
     TArgumentNames=array of shortstring;
var Names:TArgumentNames;
    Args:TGUSLExpressions;
    Index,Slot:TGUSLInt32;
    Stage:TGUSLStage;
    Info:TGUSLRayOperationInfo;
 procedure Signature(const aNames:array of shortstring);
 var NameIndex:TGUSLInt32;
 begin
  SetLength(Names,length(aNames));
  for NameIndex:=0 to length(aNames)-1 do begin
   Names[NameIndex]:=aNames[NameIndex];
  end;
 end;

 procedure Argument(const aIndex:TGUSLInt32;const aType:TGUSLType);
 begin
  aCall.Arguments[aIndex]:=ConvertTo(aCall.Arguments[aIndex],aType,'Argument '+string(Names[aIndex]));
 end;

 procedure Storage(const aIndex:TGUSLInt32;const aKinds:TRayStorageKinds);
 begin
  if (not (aCall.Arguments[aIndex] is TGUSLNameExpression)) or
     not (TGUSLNameExpression(aCall.Arguments[aIndex]).Variable.Kind in aKinds) then begin
   Fail(aCall,'Invalid storage for '+string(Names[aIndex]));
  end;
 end;
begin
 Names:=nil;
 Info:=GUSLRayOperations[aOp];
 Stage:=fProgram.fEntryPoint.Stage;
 if aOp>=TGUSLRayOperation.Init then begin
  Require(aCall,TGUSLCapability.RayQuery,'An inline ray query');
  fProgram.fUsesRayQuery:=true;
 end else if not (Stage in GUSLRayStages) then begin
  Fail(aCall,'This operation requires a ray tracing pipeline stage');
 end;

 // The signature determines the position of each named argument.
 case aOp of
  TGUSLRayOperation.Trace:begin
   Signature(['scene','ray','payload','flags','mask','hitOffset','hitStride','missIndex']);
  end;
  TGUSLRayOperation.Init:begin
   Signature(['query','scene','ray','flags','mask']);
  end;
  TGUSLRayOperation.Ignore,TGUSLRayOperation.TerminateRay:begin
   Signature([]);
  end;
  TGUSLRayOperation.Report:begin
   Signature(['t','hitKind']);
  end;
  TGUSLRayOperation.Execute:begin
   Signature(['index','data']);
  end;
  TGUSLRayOperation.Generate:begin
   Signature(['query','t']);
  end;
  else begin
   Signature(['query']);
  end;
 end;
 if length(Names)<>length(aCall.Arguments) then begin
  Fail(aCall,string(aCall.Name)+' expects '+IntToStr(length(Names))+' arguments');
 end;
 SetLength(Args,length(Names));
 for Index:=0 to length(Args)-1 do begin
  Slot:=Index;
  if aCall.ArgumentNames[Index]<>'' then begin
   Slot:=0;
   while (Slot<length(Names)) and (Names[Slot]<>aCall.ArgumentNames[Index]) do begin
    inc(Slot);
   end;
   if Slot=length(Names) then begin
    Fail(aCall,'Unknown argument '+string(aCall.ArgumentNames[Index]));
   end;
  end;
  if assigned(Args[Slot]) then begin
   Fail(aCall,'Duplicate argument '+string(Names[Slot]));
  end;
  Args[Slot]:=aCall.Arguments[Index];
 end;
 aCall.Arguments:=Args;
 aCall.Kind:=TGUSLCallKind.RayOperation;
 aCall.Builtin:=ord(aOp);
 aCall.ExpressionType:=TGUSLType.Make(Info.Base,Info.Components,aOp>=TGUSLRayOperation.CandidateObjectToWorld);
 if aOp>=TGUSLRayOperation.Init then begin
  Argument(0,TGUSLType.Make(TGUSLBase.RayQuery));
  if not (Args[0] is TGUSLNameExpression) then begin
   Fail(aCall,'A ray query requires a local variable or query parameter');
  end;
 end;
 case aOp of
  TGUSLRayOperation.Trace:begin
   if not (Stage in [TGUSLStage.RayGen,TGUSLStage.ClosestHit,TGUSLStage.Miss]) then begin
    Fail(aCall,'This stage cannot trace rays');
   end;
   Storage(0,[TGUSLVariableKind.AccelerationStructure]);
   Argument(1,fProgram.fRayType);
   Storage(2,[TGUSLVariableKind.RayPayloadOut,TGUSLVariableKind.RayPayloadIn]);
   for Index:=3 to 7 do begin
    Argument(Index,TGUSLType.UIntType);
   end;
  end;
  TGUSLRayOperation.Init:begin
   Storage(1,[TGUSLVariableKind.AccelerationStructure]);
   Argument(2,fProgram.fRayType);
   Argument(3,TGUSLType.UIntType);
   Argument(4,TGUSLType.UIntType);
  end;
  TGUSLRayOperation.Report:begin
   if Stage<>TGUSLStage.Intersection then begin
    Fail(aCall,'reportIntersection requires an intersection stage');
   end;
   Argument(0,TGUSLType.FloatType);
   Argument(1,TGUSLType.UIntType);
  end;
  TGUSLRayOperation.Ignore,TGUSLRayOperation.TerminateRay:begin
   if (Stage<>TGUSLStage.AnyHit) or (aCall<>fStatementExpression) then begin
    Fail(aCall,'A terminating any-hit instruction must be a statement in an any-hit shader');
   end;
  end;
  TGUSLRayOperation.Execute:begin
   if not (Stage in [TGUSLStage.RayGen,TGUSLStage.ClosestHit,TGUSLStage.Miss,TGUSLStage.Callable]) then begin
    Fail(aCall,'This stage cannot execute a callable');
   end;
   Argument(0,TGUSLType.UIntType);
   Storage(1,[TGUSLVariableKind.CallableOut,TGUSLVariableKind.CallableIn]);
  end;
  TGUSLRayOperation.Generate:begin
   Argument(1,TGUSLType.FloatType);
  end;
  else begin
  end;
 end;
end;

// The bound resource underlying a descriptor argument or one of its indexed elements.
function TGUSLChecker.ResourceOperand(const aExpression:TGUSLExpression):TGUSLVariable;
var Target:TGUSLExpression;
begin
 result:=nil;
 Target:=aExpression;
 if Target is TGUSLIndex then begin
  Target:=TGUSLIndex(Target).Target;
 end;
 if Target is TGUSLNameExpression then begin
  result:=fScope.Find(TGUSLNameExpression(Target).Name);
 if (assigned(result) and not assigned(result.Resource)) and
    not (result.Kind in [TGUSLVariableKind.SampledImage,TGUSLVariableKind.Texture,TGUSLVariableKind.Sampler,
                         TGUSLVariableKind.StorageImage,TGUSLVariableKind.AtomicCounter]) then begin
   result:=nil;
  end;
 end;
end;

// An indexed descriptor names the resource declaration and supplies a scalar integer subscript.
function TGUSLChecker.CheckResource(var aExpression:TGUSLExpression):TGUSLVariable;
var Name:TGUSLNameExpression;
    BoundName:TGUSLNameExpression;
    Element:TGUSLIndex;
begin
 Element:=nil;
 Name:=nil;
 if aExpression is TGUSLNameExpression then begin
  Name:=TGUSLNameExpression(aExpression);
 end else if (aExpression is TGUSLIndex) and (TGUSLIndex(aExpression).Target is TGUSLNameExpression) then begin
  Element:=TGUSLIndex(aExpression);
  Name:=TGUSLNameExpression(Element.Target);
 end else begin
  Fail(aExpression,'Expected a resource name or a descriptor table element');
 end;
 result:=fScope.Find(Name.Name);
 if not assigned(result) then begin
  Fail(Name,'Unknown resource "'+string(Name.Name)+'"');
 end else if assigned(result.Resource) then begin
  if assigned(Element) then begin
   Fail(Name,'A resource parameter already names one descriptor');
  end;
  Name.Variable:=result;
  Name.ExpressionType:=result.VariableType;
  result:=result.Resource;
  BoundName:=TGUSLNameExpression(NewNode(TGUSLNameExpression.Create,Name));
  BoundName.Name:=result.Name;
  BoundName.Variable:=result;
  if result.DescriptorLength<>0 then begin
   Element:=TGUSLIndex(NewNode(TGUSLIndex.Create,Name));
   Element.Target:=BoundName;
   Element.Index:=Name;
   aExpression:=Element;
  end else begin
   aExpression:=BoundName;
  end;
  exit;
 end else if assigned(Element)<>(result.DescriptorLength<>0) then begin
  Fail(Name,'Descriptor index does not match the resource declaration');
 end;
 Name.Variable:=result;
 if assigned(Element) then begin
  Element.Index:=CheckExpression(Element.Index);
  if (not Element.Index.ExpressionType.IsInteger) or not Element.Index.ExpressionType.IsScalar then begin
   Fail(Element.Index,'A descriptor index must be int or uint');
  end;
 end;
end;

procedure TGUSLChecker.CheckImage(const aCall:TGUSLCall);
var Image:TGUSLVariable;
    Index,ArgumentCount,ValueIndex:TGUSLInt32;
    AtomicName:TGUSLUTF8String;
    FloatExchange:boolean;
begin
 AtomicName:='';
 if length(aCall.Arguments)=0 then begin
  Fail(aCall,'Expected a storage image');
 end;
 Image:=CheckResource(aCall.Arguments[0]);
 if Image.Kind<>TGUSLVariableKind.StorageImage then begin
  Fail(aCall,'Expected a storage image');
 end;
 ValueIndex:=2+ord(Image.TextureType.Multisampled);
 if (aCall.Name='imageSize') or (aCall.Name='imageSamples') then begin
  ArgumentCount:=1;
 end else begin
  ArgumentCount:=ValueIndex+ord(aCall.Name='imageStore');
 end;
 if copy(aCall.Name,1,11)='imageAtomic' then begin
  AtomicName:='atomic'+copy(aCall.Name,12,MaxInt);
  if AtomicName='atomicCompSwap' then begin
   AtomicName:='atomicCompareExchange';
  end;
  ArgumentCount:=(ValueIndex+ord(AtomicName<>'atomicLoad'))+ord(AtomicName='atomicCompareExchange');
 end;
 if length(aCall.Arguments)<>ArgumentCount then begin
  Fail(aCall,'Invalid argument count for '+string(aCall.Name));
 end;
 for Index:=0 to length(aCall.ArgumentNames)-1 do begin
  if aCall.ArgumentNames[Index]<>'' then begin
   Fail(aCall,'Image operations use positional arguments');
  end;
 end;
 if aCall.Name='imageSamples' then begin
  if not Image.TextureType.Multisampled then begin
   Fail(aCall,'imageSamples requires a multisampled storage image');
  end;
  aCall.Kind:=TGUSLCallKind.ImageSamples;
  aCall.ExpressionType:=TGUSLType.IntType;
  exit;
 end else if aCall.Name='imageSize' then begin
  aCall.Kind:=TGUSLCallKind.ImageSize;
  aCall.ExpressionType:=TGUSLType.Make(TGUSLBase.Int,Image.TextureType.ExtentSize);
  exit;
 end;
 if Image.TextureType.Shape=TGUSLTextureShape.TextureCubeArray then begin
  // For storage, the third coordinate numbers the faces of consecutive cubes.
  Index:=3;
 end else begin
  Index:=Image.TextureType.CoordinateSize;
 end;
 aCall.Arguments[1]:=ConvertTo(CheckExpression(aCall.Arguments[1]),TGUSLType.Make(TGUSLBase.Int,Index),'image coordinates');
 if Image.TextureType.Multisampled then begin
  aCall.Arguments[2]:=ConvertTo(CheckExpression(aCall.Arguments[2]),TGUSLType.IntType,'sample index');
 end;
 if AtomicName<>'' then begin
  if (Image.ReadOnly and (AtomicName<>'atomicLoad')) or (Image.WriteOnly and (AtomicName<>'atomicStore')) then begin
   Fail(aCall,'Image atomics require a read-write image');
  end;

  // Desktop GLSL also permits exchange on a single floating-point component.
  FloatExchange:=((Image.ImageFormat=TGUSLImageFormat.R32F) and (AtomicName='atomicExchange')) and (fTarget=TGUSLTarget.GLSL);
  if ((not FloatExchange) and not ((fTarget=TGUSLTarget.SPIRV) and (Image.ImageFormat=TGUSLImageFormat.R32F))) and
     not (Image.ImageFormat in [TGUSLImageFormat.R32I,TGUSLImageFormat.R32UI,TGUSLImageFormat.R64I,TGUSLImageFormat.R64UI]) then begin
   Fail(aCall,'Image atomics require r32i, r32ui or a single-component format supported by the target operation');
  end;

  Index:=0;
  while (Index<length(Builtins)) and (Builtins[Index].Name<>AtomicName) do begin
   inc(Index);
  end;
  if Index=length(Builtins) then begin
   Fail(aCall,'Unknown image atomic operation '+string(aCall.Name));
  end;
  aCall.Kind:=TGUSLCallKind.ImageAtomic;
  aCall.Builtin:=Index;
  aCall.ExpressionType:=Image.VariableType.ScalarType;
  if (Image.ImageFormat=TGUSLImageFormat.R32F) and not FloatExchange then begin
   CheckFloatAtomic(aCall,aCall.ExpressionType,Image.Kind);
  end;
  if (fTarget<>TGUSLTarget.SPIRV) and (Builtins[Index].Code in [TGUSLBuiltinCode.AtomicLoad,TGUSLBuiltinCode.AtomicStore]) then begin
   Fail(aCall,'Atomic loads and stores require the Vulkan backend');
  end;
  for Index:=ValueIndex to length(aCall.Arguments)-1 do begin
   aCall.Arguments[Index]:=ConvertTo(CheckExpression(aCall.Arguments[Index]),aCall.ExpressionType,'image atomic operand');
  end;
  if AtomicName='atomicStore' then begin
   aCall.ExpressionType:=TGUSLType.VoidType;
  end;
 end else if aCall.Name='imageStore' then begin
  if Image.ReadOnly then begin
   Fail(aCall,'Cannot write a readonly image');
  end;
  aCall.Kind:=TGUSLCallKind.ImageStore;
  if Image.ImageFormat=TGUSLImageFormat.Unknown then begin
   Require(aCall,TGUSLCapability.StorageImageWriteWithoutFormat,'Writing a formatless image');
  end;
  aCall.ExpressionType:=TGUSLType.VoidType;
  aCall.Arguments[ValueIndex]:=ConvertTo(CheckExpression(aCall.Arguments[ValueIndex]),Image.VariableType,'image texel');
 end else begin
  if Image.WriteOnly then begin
   Fail(aCall,'Cannot read a writeonly image');
  end;
  aCall.Kind:=TGUSLCallKind.ImageLoad;
  if Image.ImageFormat=TGUSLImageFormat.Unknown then begin
   Require(aCall,TGUSLCapability.StorageImageReadWithoutFormat,'Reading a formatless image');
  end;
  aCall.ExpressionType:=Image.VariableType;
 end;
end;

// Evaluate one component of an integer constant used as a sampler offset or channel.
function ConstantComponent(const aExpression:TGUSLExpression;const aIndex:TGUSLInt32;out aValue:TGUSLInt32):boolean;
var Argument:TGUSLExpression;
    Index,Width,Left,Right:TGUSLInt32;
begin

 result:=false;

 if aExpression is TGUSLLiteral then begin
  aValue:=TGUSLLiteral(aExpression).IntValue;
  result:=aExpression.ExpressionType.IsInteger;
 end else if aExpression is TGUSLNameExpression then begin
  result:=ConstantComponent(TGUSLNameExpression(aExpression).Variable.ConstantValue,aIndex,aValue);
 end else if aExpression is TGUSLConvert then begin
  result:=ConstantComponent(TGUSLConvert(aExpression).Value,aIndex,aValue);
 end else if aExpression is TGUSLUnary then begin
  result:=ConstantComponent(TGUSLUnary(aExpression).Operand,aIndex,aValue);
  if not result then begin
   exit;
  end;

  case TGUSLUnary(aExpression).Operator_ of
   TGUSLUnaryOperator.Negate:begin
    aValue:=-aValue;
   end;
   TGUSLUnaryOperator.BitNot:begin
    aValue:=not aValue;
   end;
   TGUSLUnaryOperator.Plus:begin
   end;
   else begin
    result:=false;
   end;
  end;
 end else if aExpression is TGUSLBinary then begin
  if ConstantComponent(TGUSLBinary(aExpression).Left,aIndex,Left) and ConstantComponent(TGUSLBinary(aExpression).Right,aIndex,Right) then begin
   result:=true;
   case TGUSLBinary(aExpression).Operator_ of
    TGUSLBinaryOperator.Add:begin
     aValue:=Left+Right;
    end;
    TGUSLBinaryOperator.Subtract:begin
     aValue:=Left-Right;
    end;
    TGUSLBinaryOperator.Multiply:begin
     aValue:=Left*Right;
    end;
    TGUSLBinaryOperator.BitAnd:begin
     aValue:=Left and Right;
    end;
    TGUSLBinaryOperator.BitOr:begin
     aValue:=Left or Right;
    end;
    TGUSLBinaryOperator.BitXor:begin
     aValue:=Left xor Right;
    end;
    else begin
     result:=false;
    end;
   end;
  end;
 end else if (aExpression is TGUSLCall) and (TGUSLCall(aExpression).Kind=TGUSLCallKind.Construct) then begin

  // The chosen component may come from any of the constructor's scalar or vector arguments.
  Index:=aIndex;
  for Argument in TGUSLCall(aExpression).Arguments do begin
   Width:=Argument.ExpressionType.Components;
   if (Index<Width) or (length(TGUSLCall(aExpression).Arguments)=1) then begin
    result:=ConstantComponent(Argument,Index mod Width,aValue);
    exit;
   end;
   dec(Index,Width);
  end;
 end;

end;

// Resolves resource operands separately from the coordinate and level expressions.
procedure TGUSLChecker.CheckSample(const aCall:TGUSLCall);
var Texture,Sampler:TGUSLVariable;
    CoordinateIndex,ArgumentCount,Index:TGUSLInt32;
    Query,Offset,FourOffsets:boolean;
    Operation:TGUSLUTF8String;
    OffsetType:TGUSLType;
    Values:TGUSLInt32DynamicArray;
    Component:TGUSLInt32;

 procedure Argument(const aIndex:TGUSLInt32;const aType:TGUSLType);
 begin
  aCall.Arguments[aIndex]:=ConvertTo(CheckExpression(aCall.Arguments[aIndex]),aType,aCall.Name);
 end;

begin

 if length(aCall.Arguments)<1 then begin
  Fail(aCall,'A texture and coordinates are required');
 end;
 Texture:=CheckResource(aCall.Arguments[0]);
 Operation:=aCall.Name;
 aCall.Projected:=copy(Operation,1,11)='textureProj';
 if aCall.Projected then begin
  if not (Texture.TextureType.Shape in [TGUSLTextureShape.Texture1D,TGUSLTextureShape.Texture2D,
                                        TGUSLTextureShape.Texture3D,TGUSLTextureShape.TextureRect]) then begin
   Fail(aCall,'Projective sampling requires a 1D, 2D, rectangle or 3D texture');
  end;
  delete(Operation,8,4);
 end;
 FourOffsets:=Operation='textureGatherOffsets';
 Offset:=FourOffsets or (copy(Operation,length(Operation)-5,6)='Offset');
 if Offset then begin
  delete(Operation,pos('Offset',Operation),MaxInt);
  if ((not Texture.TextureType.HasMipLevels) and (Texture.TextureType.Shape<>TGUSLTextureShape.TextureRect)) or
     (Texture.TextureType.Shape in [TGUSLTextureShape.TextureCube,TGUSLTextureShape.TextureCubeArray]) then begin
   Fail(aCall,'Offsets require a non-cube mipmapped texture');
  end;
 end;
 if Operation='texture' then begin
  Operation:='sample';
 end else if Operation='textureLod' then begin
  Operation:='sampleLod';
 end else if Operation='textureGrad' then begin
  Operation:='sampleGrad';
 end;
 Query:=((Operation='texelFetch') or (aCall.Name='textureSize')) or
        ((aCall.Name='textureSamples') or (aCall.Name='textureQueryLevels'));
 if not (Texture.Kind in [TGUSLVariableKind.SampledImage,TGUSLVariableKind.Texture]) then begin
  Fail(aCall.Arguments[0],'Expected a sampled texture');
 end;
 Sampler:=Texture;
 if Texture.TextureType.IsAttachment then begin
  if (aCall.Name<>'subpassLoad') or (length(aCall.Arguments)<>(1+ord(Texture.TextureType.Multisampled))) then begin
   Fail(aCall,'subpassLoad takes an input attachment and a sample index for MSAA');
  end;
  if Texture.TextureType.Multisampled then begin
   Argument(1,TGUSLType.IntType);
  end;
  aCall.Kind:=TGUSLCallKind.SubpassLoad;
  aCall.ExpressionType:=TGUSLType.Make(Texture.TextureType.Base,4);
  exit;
 end else if aCall.Name='subpassLoad' then begin
  Fail(aCall,'subpassLoad requires an input attachment');
 end;
 if (Texture.TextureType.Shape=TGUSLTextureShape.TextureRect) and
    ((Operation='sampleLod') or (Operation='sampleBias') or (Operation='textureQueryLod')) then begin
  Fail(aCall,'Rectangle textures have no mip levels');
 end;
  if ((not Query) and not Texture.TextureType.HasMipLevels) and (Texture.TextureType.Shape<>TGUSLTextureShape.TextureRect) then begin
  Fail(aCall,'A multisample or buffer texture supports unfiltered reads and size queries');
 end;
 CoordinateIndex:=1;
 if (Texture.Kind=TGUSLVariableKind.Texture) and not Query then begin
  if length(aCall.Arguments)<2 then begin
   Fail(aCall,'Expected a sampler for the separate texture');
  end;
  Sampler:=CheckResource(aCall.Arguments[1]);
  if Sampler.Kind<>TGUSLVariableKind.Sampler then begin
   Fail(aCall.Arguments[1],'Expected a sampler for the separate texture');
  end;
  CoordinateIndex:=2;
 end;

 ArgumentCount:=CoordinateIndex+1;
 if Operation='texelFetch' then begin
  if Texture.TextureType.Shadow or (Texture.TextureType.Shape in [TGUSLTextureShape.TextureCube,TGUSLTextureShape.TextureCubeArray]) then begin
   Fail(aCall,'texelFetch requires a non-shadow 2D, array or 3D texture');
  end;
  if not (Texture.TextureType.Shape in [TGUSLTextureShape.TextureBuffer,TGUSLTextureShape.TextureRect]) then begin
   inc(ArgumentCount);
  end;
  aCall.Kind:=TGUSLCallKind.TexelFetch;
 end else if aCall.Name='textureSize' then begin
  if not Texture.TextureType.HasMipLevels then begin
   dec(ArgumentCount);
  end;
  aCall.Kind:=TGUSLCallKind.TextureSize;
 end else if aCall.Name='textureSamples' then begin
  if not Texture.TextureType.Multisampled then begin
   Fail(aCall,'textureSamples requires a multisampled texture');
  end;
  dec(ArgumentCount);
  aCall.Kind:=TGUSLCallKind.TextureSamples;
 end else if aCall.Name='textureQueryLevels' then begin
  if not Texture.TextureType.HasMipLevels then begin
   Fail(aCall,'textureQueryLevels requires a mipmapped texture type');
  end;
  dec(ArgumentCount);
  aCall.Kind:=TGUSLCallKind.TextureQueryLevels;
 end else if aCall.Name='textureQueryLod' then begin
  if (fTarget=TGUSLTarget.Metal) and (Texture.TextureType.Shape in [TGUSLTextureShape.Texture1D,TGUSLTextureShape.Texture1DArray]) then begin
   Fail(aCall,'Metal has no one-dimensional texture LOD query');
  end;
  if fProgram.fEntryPoint.Stage<>TGUSLStage.Fragment then begin
   Fail(aCall,'textureQueryLod requires a fragment stage');
  end;
  aCall.Kind:=TGUSLCallKind.TextureQueryLod;
 end else if Operation='textureGather' then begin
  if Texture.TextureType.Shape in [TGUSLTextureShape.Texture1D,TGUSLTextureShape.Texture1DArray,TGUSLTextureShape.Texture3D] then begin
   Fail(aCall,'Texture gathering requires a 2D, cube or array view');
  end;
  aCall.Kind:=TGUSLCallKind.Gather;
 end else if Operation='sampleLod' then begin
  inc(ArgumentCount);
  aCall.Kind:=TGUSLCallKind.SampleLod;
 end else if Operation='sampleGrad' then begin
  inc(ArgumentCount,2);
  aCall.Kind:=TGUSLCallKind.SampleGrad;
 end else if fProgram.fEntryPoint.Stage=TGUSLStage.Fragment then begin
  if aCall.Name='sampleBias' then begin
   inc(ArgumentCount);
   aCall.Kind:=TGUSLCallKind.SampleBias;
  end else begin
   aCall.Kind:=TGUSLCallKind.Sample;
  end;
 end else if (Operation='sample') and (copy(aCall.Name,1,7)='texture') then begin
  aCall.Kind:=TGUSLCallKind.Sample;
  aCall.ZeroLod:=true;
 end else begin
  Fail(aCall,'Implicit LOD requires a fragment stage; use sampleLod with an explicit level');
 end;
 if (Texture.TextureType.Shadow and not aCall.Projected) and ((not Query) and (aCall.Kind<>TGUSLCallKind.TextureQueryLod)) then begin
  inc(ArgumentCount);
 end;
 if Offset then begin
  aCall.OffsetArgument:=ArgumentCount;
  inc(ArgumentCount);
 end;
 if ((aCall.Kind=TGUSLCallKind.Sample) and (copy(aCall.Name,1,7)='texture')) and (length(aCall.Arguments)=(ArgumentCount+1)) then begin
  if aCall.ZeroLod or (Texture.TextureType.Shape=TGUSLTextureShape.TextureRect) then begin
   Fail(aCall,'A texture LOD bias requires a fragment stage and a mipmapped texture');
  end;
  aCall.Kind:=TGUSLCallKind.SampleBias;
  aCall.BiasArgument:=ArgumentCount;
  inc(ArgumentCount);
 end;
 if ((aCall.Kind=TGUSLCallKind.Gather) and not Texture.TextureType.Shadow) and (length(aCall.Arguments)=(ArgumentCount+1)) then begin
  Argument(ArgumentCount,TGUSLType.IntType);
  if (not ConstantComponent(aCall.Arguments[ArgumentCount],0,Component)) or ((Component<0) or (Component>3)) then begin
   Fail(aCall,'Gather component must be a constant from 0 to 3');
  end;
  aCall.GatherComponent:=Component;
  inc(ArgumentCount);
 end;
 if length(aCall.Arguments)<>ArgumentCount then begin
  Fail(aCall,'Invalid argument count for '+string(aCall.Name));
 end;
 for Index:=0 to length(aCall.ArgumentNames)-1 do begin
  if aCall.ArgumentNames[Index]<>'' then begin
   Fail(aCall,'Sampling uses positional arguments');
  end;
 end;
 aCall.ExpressionType:=TGUSLType.Make(Texture.TextureType.Base,4);
 if Offset then begin
  OffsetType:=TGUSLType.Make(TGUSLBase.Int,Texture.TextureType.CoordinateSize-ord(Texture.TextureType.Arrayed));
  SetLength(Values,OffsetType.Size);
  if FourOffsets then begin
   OffsetType.ArrayLength:=4;
   SetLength(Values,4*OffsetType.Size);
  end;
  Index:=aCall.OffsetArgument;
  aCall.Arguments[Index]:=CheckExpression(aCall.Arguments[Index],FourOffsets);
  if not aCall.Arguments[Index].ExpressionType.Equals(OffsetType) then begin
   Fail(aCall,'Expected '+string(OffsetType.Name)+' for texel offsets');
  end;
  // OpenGL accepts a computed offset for a single gather. Other offset operands stay constant.
  if (fTarget<>TGUSLTarget.GLSL) or (aCall.Name<>'textureGatherOffset') then begin
   for Component:=0 to length(Values)-1 do begin
    if not ConstantComponent(aCall.Arguments[Index],Component,Values[Component]) then begin
     Fail(aCall,'Texture offsets must be integer constants');
    end;
   end;
   aCall.OffsetValues:=Values;
  end;
 end;
 if aCall.Kind=TGUSLCallKind.TextureSize then begin
  if Texture.TextureType.HasMipLevels then begin
   Argument(CoordinateIndex,TGUSLType.IntType);
  end;
  aCall.ExpressionType:=TGUSLType.Make(TGUSLBase.Int,Texture.TextureType.ExtentSize);
 end else if aCall.Kind in [TGUSLCallKind.TextureSamples,TGUSLCallKind.TextureQueryLevels] then begin
  aCall.ExpressionType:=TGUSLType.IntType;
 end else if aCall.Kind=TGUSLCallKind.TextureQueryLod then begin
  Argument(CoordinateIndex,TGUSLType.Vec(Texture.TextureType.CoordinateSize-ord(Texture.TextureType.Arrayed)));
  aCall.ExpressionType:=TGUSLType.Vec(2);
 end else if aCall.Kind=TGUSLCallKind.TexelFetch then begin
  Argument(CoordinateIndex,TGUSLType.Make(TGUSLBase.Int,Texture.TextureType.CoordinateSize));
  if not (Texture.TextureType.Shape in [TGUSLTextureShape.TextureBuffer,TGUSLTextureShape.TextureRect]) then begin
   Argument(CoordinateIndex+1,TGUSLType.IntType);
  end;
 end else begin
  if aCall.Projected then begin
   aCall.Arguments[CoordinateIndex]:=CheckExpression(aCall.Arguments[CoordinateIndex]);
   OffsetType:=aCall.Arguments[CoordinateIndex].ExpressionType;
   if ((not OffsetType.IsVector) or (OffsetType.Base<>TGUSLBase.Float)) or
      ((OffsetType.Size<>4) and (Texture.TextureType.Shadow or (OffsetType.Size<>(Texture.TextureType.CoordinateSize+1)))) then begin
    Fail(aCall,'Projected coordinates need the texture dimensions followed by q, or a vec4');
   end;
  end else begin
   Argument(CoordinateIndex,TGUSLType.Vec(Texture.TextureType.CoordinateSize));
  end;
  Index:=CoordinateIndex+1;
  if Texture.TextureType.Shadow then begin
   if not aCall.Projected then begin
    Argument(Index,TGUSLType.FloatType);
    inc(Index);
   end;
   if aCall.Kind<>TGUSLCallKind.Gather then begin
    aCall.ExpressionType:=TGUSLType.FloatType;
   end;
  end;
  if aCall.Kind=TGUSLCallKind.SampleGrad then begin
   Argument(Index,TGUSLType.Vec(Texture.TextureType.CoordinateSize-ord(Texture.TextureType.Arrayed)));
   Argument(Index+1,aCall.Arguments[Index].ExpressionType);
  end else if aCall.BiasArgument>=0 then begin
   Argument(aCall.BiasArgument,TGUSLType.FloatType);
  end else if aCall.Kind in [TGUSLCallKind.SampleLod,TGUSLCallKind.SampleBias] then begin
   Argument(Index,TGUSLType.FloatType);
  end;
 end;

 RegisterSampler(aCall,Texture,Sampler);

end;

// OpenGL exposes one sampler uniform per distinct texture and sampler pair.
procedure TGUSLChecker.RegisterSampler(const aCall:TGUSLCall;const aTexture,aSampler:TGUSLVariable);
var Index:TGUSLInt32;
    Pair:TGUSLSamplingPair;
begin
 Index:=0;
 while Index<fProgram.fSamplingPairCount do begin
  Pair:=fProgram.fSamplingPairs[Index];
  if (Pair.Texture=aTexture) and (Pair.Sampler=aSampler) then begin
   break;
  end;
  inc(Index);
 end;
 if Index=fProgram.fSamplingPairCount then begin
  if Index=length(fProgram.fSamplingPairs) then begin
   SetLength(fProgram.fSamplingPairs,(Index*2)+8);
  end;
  fProgram.fSamplingPairs[Index].Texture:=aTexture;
  fProgram.fSamplingPairs[Index].Sampler:=aSampler;
  inc(fProgram.fSamplingPairCount);
 end;
 aCall.SamplingPair:=Index;

end;

// Compatibility lookups take a combined sampler and pack projection and depth into the coordinate.
function TGUSLChecker.CheckCompatibilityTexture(const aCall:TGUSLCall):boolean;
var Family,Suffix:TGUSLUTF8String;
    Coordinate:TGUSLType;
    Texture:TGUSLVariable;
    Shape:TGUSLTextureShape;
    Index,Width:TGUSLInt32;
    Shadow,Projected,ExplicitLod:boolean;
begin

 result:=false;
 Shadow:=copy(aCall.Name,1,6)='shadow';
 if Shadow then begin
  Family:=copy(aCall.Name,7,MaxInt);
 end else if copy(aCall.Name,1,7)='texture' then begin
  Family:=copy(aCall.Name,8,MaxInt);
 end else begin
  exit;
 end;
 if copy(Family,1,2)='1D' then begin
  Shape:=TGUSLTextureShape.Texture1D;
  Suffix:=copy(Family,3,MaxInt);
 end else if copy(Family,1,2)='2D' then begin
  Shape:=TGUSLTextureShape.Texture2D;
  Suffix:=copy(Family,3,MaxInt);
 end else if (not Shadow) and (copy(Family,1,2)='3D') then begin
  Shape:=TGUSLTextureShape.Texture3D;
  Suffix:=copy(Family,3,MaxInt);
 end else if (not Shadow) and (copy(Family,1,4)='Cube') then begin
  Shape:=TGUSLTextureShape.TextureCube;
  Suffix:=copy(Family,5,MaxInt);
 end else begin
  exit;
 end;
 Projected:=(Suffix='Proj') or (Suffix='ProjLod');
 ExplicitLod:=(Suffix='Lod') or (Suffix='ProjLod');
 if ((Suffix<>'') and not (Projected or ExplicitLod)) or (Projected and (Shape=TGUSLTextureShape.TextureCube)) then begin
  exit;
 end;

 if ((length(aCall.Arguments)<2) or (length(aCall.Arguments)>3)) or (ExplicitLod and (length(aCall.Arguments)<>3)) then begin
  Fail(aCall,'Expected a sampler, coordinates and an optional bias or required explicit level');
 end;
 if ((not ExplicitLod) and (length(aCall.Arguments)=3)) and (fProgram.EntryPoint.Stage<>TGUSLStage.Fragment) then begin
  Fail(aCall,'Texture bias requires a fragment shader');
 end;
 for Index:=0 to length(aCall.ArgumentNames)-1 do begin
  if aCall.ArgumentNames[Index]<>'' then begin
   Fail(aCall,'Compatibility texture functions take positional arguments');
  end;
 end;
 Texture:=CheckResource(aCall.Arguments[0]);
 if ((Texture.Kind<>TGUSLVariableKind.SampledImage) or (Texture.TextureType.Shape<>Shape)) or
    (Texture.TextureType.Shadow<>Shadow) or (Texture.TextureType.Base<>TGUSLBase.Float) then begin
  Fail(aCall,'The sampler type does not match '+string(aCall.Name));
 end;

 aCall.Arguments[1]:=CheckExpression(aCall.Arguments[1]);
 Coordinate:=aCall.Arguments[1].ExpressionType;
 if Shadow then begin
  Width:=3+ord(Projected);
 end else begin
  Width:=Texture.TextureType.CoordinateSize+ord(Projected);
  if Projected and (Coordinate.Size=4) then begin
   Width:=4;
  end;
 end;
 aCall.Arguments[1]:=ConvertTo(aCall.Arguments[1],TGUSLType.Vec(Width),'Compatibility texture coordinates');
 if length(aCall.Arguments)=3 then begin
  aCall.Arguments[2]:=ConvertTo(CheckExpression(aCall.Arguments[2]),TGUSLType.FloatType,'Texture bias or mip level');
 end;
 aCall.Kind:=TGUSLCallKind.GLSLCompatibilitySample;
 aCall.ExpressionType:=TGUSLType.Vec(4);
 RegisterSampler(aCall,Texture,Texture);
 result:=true;

end;

// Interpolation built-ins require a fragment input and a valid sampling location.
function TGUSLChecker.CheckInterpolation(const aCall:TGUSLCall):TGUSLExpression;
var Target:TGUSLExpression;
    Variable,Leaf:TGUSLVariable;
    Path:TGUSLUTF8String;
    Index:TGUSLInt32;
begin
 if (fProgram.EntryPoint.Stage<>TGUSLStage.Fragment) or
    (length(aCall.Arguments)<>1+ord(aCall.Name<>'interpolateAtCentroid')) then begin
  Fail(aCall,'Interpolation requires a fragment input and the matching sample or offset argument');
 end;
 for Index:=0 to high(aCall.ArgumentNames) do begin
  if aCall.ArgumentNames[Index]<>'' then begin
   Fail(aCall,'Interpolation uses positional arguments');
  end;
 end;

 // Interpolation applies to the complete varying before its swizzle is evaluated.
 result:=aCall;
 Target:=CheckExpression(aCall.Arguments[0]);
 if (Target is TGUSLMember) and (TGUSLMember(Target).MemberIndex<0) then begin
  result:=Target;
  Target:=TGUSLMember(result).Target;
  TGUSLMember(result).Target:=aCall;
  result.Assignable:=false;
 end;
 aCall.Arguments[0]:=Target;
 aCall.ExpressionType:=Target.ExpressionType;
 if (aCall.ExpressionType.Base<>TGUSLBase.Float) or not (aCall.ExpressionType.IsScalar or aCall.ExpressionType.IsVector) then begin
  Fail(aCall,'Interpolation requires a float or float vector input');
 end;

 // A struct splits into separate inputs up to the first array. Keep later selectors on that input.
 aCall.InterpolantBase:=Target;
 Path:='';
 while (Target is TGUSLMember) or ((fTarget=TGUSLTarget.GLSL) and (Target is TGUSLIndex)) do begin
  if Target is TGUSLIndex then begin
   Target:=TGUSLIndex(Target).Target;
   aCall.InterpolantBase:=Target;
   Path:='';
  end else if (fTarget=TGUSLTarget.GLSL) and (TGUSLMember(Target).MemberIndex<0) then begin
   Target:=TGUSLMember(Target).Target;
   aCall.InterpolantBase:=Target;
   Path:='';
  end else begin
   Path:='.'+TGUSLMember(Target).Name+Path;
   Target:=TGUSLMember(Target).Target;
  end;
 end;
 if not (Target is TGUSLNameExpression) then begin
  Fail(aCall,'Interpolation requires a fragment varying');
 end;

 // Interface blocks retain the reflected path of each interpolated field.
 Variable:=TGUSLNameExpression(Target).Variable;
 for Leaf in fProgram.fStageVariables do begin
  if (((Leaf.Root=Variable) and (Leaf.Name=(Variable.Name+Path))) and (Leaf.Kind=TGUSLVariableKind.Input)) and
     (((fTarget=TGUSLTarget.GLSL) or not Leaf.Flat) and not Leaf.PerPrimitive) then begin
   aCall.Interpolant:=Leaf;
   Leaf.PullInterpolation:=true;
   if TGUSLInterpolation.Sample in Leaf.Interpolation then begin
    fProgram.Builtins[TGUSLBuiltinVariable.SampleID].Referenced:=true;
   end;
   break;
  end;
 end;
 if not assigned(aCall.Interpolant) then begin
  Fail(aCall,'Interpolation requires a floating-point varying with smooth or noperspective interpolation');
 end;

 if aCall.Name='interpolateAtSample' then begin
  aCall.Arguments[1]:=ConvertTo(CheckExpression(aCall.Arguments[1]),TGUSLType.IntType,'sample index');
 end else if aCall.Name='interpolateAtOffset' then begin
  aCall.Arguments[1]:=ConvertTo(CheckExpression(aCall.Arguments[1]),TGUSLType.Vec(2),'interpolation offset');
 end;
 aCall.Kind:=TGUSLCallKind.Interpolate;

end;

// Resolves OpenGL atomic counter operations before ordinary value overloads.
function TGUSLChecker.CheckCounterCall(const aCall:TGUSLCall):boolean;
var Count,Index:TGUSLInt32;
    Variable:TGUSLVariable;
begin

 // The operation determines the number of operands following the counter.
 result:=true;
 if aCall.Name='memoryBarrierAtomicCounter' then begin
  Count:=0;
 end else if ((aCall.Name='atomicCounter') or (aCall.Name='atomicCounterIncrement')) or (aCall.Name='atomicCounterDecrement') then begin
  Count:=1;
 end else if (((aCall.Name='atomicCounterAdd') or (aCall.Name='atomicCounterSubtract')) or
              ((aCall.Name='atomicCounterMin') or (aCall.Name='atomicCounterMax'))) or
             (((aCall.Name='atomicCounterAnd') or (aCall.Name='atomicCounterOr')) or
              ((aCall.Name='atomicCounterXor') or (aCall.Name='atomicCounterExchange'))) then begin
  Count:=2;
 end else if aCall.Name='atomicCounterCompSwap' then begin
  Count:=3;
 end else begin
  result:=false;
  exit;
 end;

 if fTarget<>TGUSLTarget.GLSL then begin
  Fail(aCall,'Atomic counter operations require the desktop GLSL backend');
 end;
 if (length(aCall.Arguments)<>Count) or ((aCall.TypeArgument<>'') or (aCall.ArrayLength<>0)) then begin
  Fail(aCall,'Invalid argument count or type arguments for '+string(aCall.Name));
 end;
 for Index:=0 to Count-1 do begin
  if aCall.ArgumentNames[Index]<>'' then begin
   Fail(aCall,'Atomic counter operations take positional arguments');
  end;
 end;

 aCall.Kind:=TGUSLCallKind.AtomicCounter;
 if Count=0 then begin
  aCall.ExpressionType:=TGUSLType.VoidType;
  exit;
 end;

 // Only the first operand identifies storage. Each following operand is an unsigned value.
 Variable:=CheckResource(aCall.Arguments[0]);
 if Variable.Kind<>TGUSLVariableKind.AtomicCounter then begin
  Fail(aCall,'The first operand must be an atomic_uint');
 end;
 for Index:=1 to Count-1 do begin
  aCall.Arguments[Index]:=ConvertTo(CheckExpression(aCall.Arguments[Index]),TGUSLType.UIntType,'An atomic counter operand');
 end;
 aCall.ExpressionType:=TGUSLType.UIntType;
end;

// Fixed dimensions produce a constant. A storage buffer obtains its element count from the bound range.
function TGUSLChecker.CheckArrayLength(const aCall:TGUSLCall):TGUSLExpression;
var Operand:TGUSLExpression;
    Variable:TGUSLVariable;
    Name:TGUSLNameExpression;
    Literal:TGUSLLiteral;
    Size:TGUSLInt64;
    SavedWriting:boolean;
begin

 Operand:=aCall.Arguments[0];
 Variable:=nil;
 if Operand is TGUSLNameExpression then begin
  Variable:=fScope.Find(TGUSLNameExpression(Operand).Name);
  if assigned(Variable) and assigned(Variable.BlockOwner) then begin
   Operand:=ExpandBlockMember(TGUSLNameExpression(Operand),Variable);
   aCall.Arguments[0]:=Operand;
   Variable:=nil;
  end else if (assigned(Variable) and (Variable.Kind=TGUSLVariableKind.Buffer)) and Variable.IsArray then begin
   TGUSLNameExpression(Operand).Variable:=Variable;
   aCall.LengthBuffer:=Variable;
  end;
 end;
 if Operand is TGUSLMember then begin
  // The bound range supplies the length even when the texels or elements are write-only.
  SavedWriting:=fWriting;
  fWriting:=true;
  try
   Operand:=CheckExpression(Operand,true,false,false,true);
  finally
   fWriting:=SavedWriting;
  end;
  if Operand.ExpressionType.ArrayLength<0 then begin
   aCall.LengthBuffer:=RootVariable(Operand);
  end;
 end;
 if assigned(aCall.LengthBuffer) then begin
  aCall.LengthBuffer.Referenced:=true;
  aCall.ExpressionType:=TGUSLType.IntType;
  if (fTarget=TGUSLTarget.Metal) and (aCall.LengthBuffer.DescriptorLength<>0) then begin
   aCall.LengthBuffer.UsesElementLength:=true;
  end else if fTarget=TGUSLTarget.Metal then begin
   if fProgram.fUsesArgumentBuffers then begin
    fProgram.fMSLBufferLengthsIndex:=fProgram.fArgumentBufferCount;
   end else begin
    fProgram.fMSLBufferLengthsIndex:=fProgram.fBufferBindingCount;
   end;
   if length(fProgram.fPushConstants)>0 then begin
    inc(fProgram.fMSLBufferLengthsIndex);
   end;
  end;
  result:=aCall;
  exit;
 end;

 if assigned(Variable) and assigned(Variable.ArraySpec) then begin
  Name:=TGUSLNameExpression(NewNode(TGUSLNameExpression.Create,aCall));
  Name.Variable:=Variable.ArraySpec;
  Name.Name:=Name.Variable.Name;
  Name.ExpressionType:=Name.Variable.VariableType;
  if Name.ExpressionType.Base=TGUSLBase.Int then begin
   result:=Name;
  end else begin
   result:=TGUSLConvert(NewNode(TGUSLConvert.Create,aCall));
   TGUSLConvert(result).Value:=Name;
   result.ExpressionType:=TGUSLType.IntType;
  end;
  exit;
 end;

 Size:=0;
 if Operand is TGUSLIndex then begin
  Size:=CheckBlockIndices(TGUSLIndex(Operand),true);
 end;
 if assigned(Variable) and (length(Variable.DescriptorDimensions)>0) then begin
  Size:=Variable.DescriptorDimensions[0];
 end else if assigned(Variable) and (Variable.DescriptorLength<>0) then begin
  Size:=Variable.DescriptorLength;
 end else if assigned(Variable) and Variable.IsArray then begin
  Size:=Variable.ArrayLength;
  if (Variable.Kind=TGUSLVariableKind.Output) and (fProgram.EntryPoint.Stage=TGUSLStage.Mesh) then begin
   if Variable.PerPrimitive then begin
    Size:=fProgram.EntryPoint.MaxPrimitives;
   end else begin
    Size:=fProgram.EntryPoint.MaxVertices;
   end;
  end;
 end else if Size=0 then begin
  if not (Operand is TGUSLMember) then begin
   Operand:=CheckExpression(Operand,true,false,false,true);
  end;
  if HasEffect(Operand) then begin
   Fail(aCall,'The operand of a compile-time length() must have no side effects');
  end;
  Size:=Operand.ExpressionType.ArrayLength;
  if (Size=0) and (Operand.ExpressionType.IsVector or Operand.ExpressionType.Matrix) then begin
   Size:=Operand.ExpressionType.Size;
  end;
 end;
 if Size<=0 then begin
  if Size<0 then begin
   Variable:=RootVariable(Operand);
   if assigned(Variable) then begin
    Variable.RaiseInitializerError;
   end;
  end;
  Fail(aCall,'length() requires a vector, matrix, sized array or storage buffer');
 end;
 Literal:=TGUSLLiteral(NewNode(TGUSLLiteral.Create,aCall));
 Literal.Kind:=TGUSLLiteralKind.Int;
 Literal.IntValue:=Size;
 Literal.FloatValue:=Size;
 Literal.ExpressionType:=TGUSLType.IntType;
 result:=Literal;

end;

// Resolves calls to source functions, built-ins and type constructors.
// Both source spellings arrive here after overload resolution.
procedure TGUSLChecker.CheckInstructionCall(const aCall:TGUSLCall;const aInstruction,aScope:TGUSLInt32);
var Scope,Index,RegistryIndex:TGUSLInt32;
    Literal:TGUSLLiteral;
    Parameter:TGUSLParameter;
    Operands,Kind,Additional,Kinds:TGUSLUTF8String;
    EnumIndices:TGUSLInt32DynamicArray;
    EnumIndex:TGUSLInt32;
begin

 if fTarget<>TGUSLTarget.SPIRV then begin
  Fail(aCall,string(aCall.Name)+' requires the Vulkan SPIR-V backend');
 end;
 aCall.Kind:=TGUSLCallKind.SPIRVInstruction;
 aCall.Builtin:=aInstruction;

 case GUSLInstruction(aInstruction).Signature of
  TGUSLInstructionSignature.Registry:begin
   RegistryIndex:=aInstruction-length(GUSLInstructions);
   Kind:=aCall.Callee.InstructionCapability;
   if Kind='' then begin
    Kind:=GUSLRegistryOps[RegistryIndex].Capabilities;
   end;
   RequireRegistry(aCall,GUSLRegistryOps[RegistryIndex].Name,Kind,
                   GUSLRegistryOps[RegistryIndex].Extensions,GUSLRegistryOps[RegistryIndex].Version);
   Operands:=GUSLRegistryOps[RegistryIndex].Operands;
   Kinds:='';
   if not aCall.ExpressionType.IsVoid then begin
    GUSLRegistryNext(Operands);
    GUSLRegistryNext(Operands);
   end;
   for Index:=0 to high(aCall.Arguments) do begin
    Kind:=GUSLRegistryTakeOperand(Operands);
    Parameter:=aCall.Callee.Parameters[Index];
    if (Kind='') or (Parameter.SPIRVLiteral<>(copy(Kind,1,2)<>'Id')) then begin
     Fail(aCall,'Unexpected operand for '+string(GUSLRegistryOps[RegistryIndex].Name));
    end;
    if Kind='IdType' then begin
     if Parameter.SPIRVByReference or not (aCall.Arguments[Index] is TGUSLNameExpression) then begin
      Fail(aCall,'A SPIR-V type operand requires a named variable of that type');
     end;
     Kinds:=Kinds+'T';
    end else begin
     Kinds:=Kinds+'V';
    end;
    if GUSLRegistryOps[RegistryIndex].Code=4460 then begin
     if (not (aCall.Arguments[Index] is TGUSLNameExpression)) or
        (not Parameter.ParameterType.IsStruct) or (Parameter.ParameterType.Struct.SPIRVType.Name<>'OpTypeCooperativeMatrixKHR') then begin
      Fail(aCall,'Cooperative matrix length requires a variable of a cooperative matrix type');
     end;
     if not aCall.ExpressionType.Equals(TGUSLType.UIntType) then begin
      Fail(aCall,'Cooperative matrix length returns uint');
     end;
    end;
    if Parameter.SPIRVByReference then begin
     if (not assigned(RootVariable(aCall.Arguments[Index]))) or
        ((aCall.Arguments[Index] is TGUSLMember) and (TGUSLMember(aCall.Arguments[Index]).Count>1)) then begin
      Fail(aCall,'spirv_by_reference requires addressable storage');
     end;
     if ((Index=0) and (GUSLRegistryOps[RegistryIndex].Code=62)) and not aCall.Arguments[Index].Assignable then begin
      Fail(aCall,'OpStore cannot write read-only storage');
     end;
    end else if (Parameter.SPIRVLiteral or (Kind='IdScope')) or (Kind='IdMemorySemantics') then begin
     if not ConstantComponent(aCall.Arguments[Index],0,Scope) then begin
      Fail(aCall,'This SPIR-V operand must be a constant integer');
     end;
     if Kind='IdScope' then begin
      Kind:='Scope';
     end else if Kind='IdMemorySemantics' then begin
      Kind:='MemorySemantics';
     end;
     if copy(Kind,1,7)<>'Literal' then begin
      if not GUSLRegistryEnumerants(Kind,TGUSLUInt32(Scope),EnumIndices,Additional) then begin
       Fail(aCall,'Invalid SPIR-V '+string(Kind)+' operand');
      end;
      for EnumIndex in EnumIndices do begin
       RequireRegistry(aCall,GUSLRegistryEnums[EnumIndex].Name,GUSLRegistryEnums[EnumIndex].Capabilities,
                       GUSLRegistryEnums[EnumIndex].Extensions,GUSLRegistryEnums[EnumIndex].Version);
      end;
      if Additional<>'' then begin
       if Operands<>'' then begin
        Additional:=Additional+',';
       end;
       Operands:=Additional+Operands;
      end;
     end;
     Literal:=TGUSLLiteral(NewNode(TGUSLLiteral.Create,aCall));
     Literal.Kind:=TGUSLLiteralKind.UInt;
     Literal.IntValue:=TGUSLUInt32(Scope);
     Literal.ExpressionType:=TGUSLType.UIntType;
     aCall.Arguments[Index]:=Literal;
    end;
   end;
   if GUSLRegistryNeedsOperand(Operands) then begin
    Fail(aCall,'Missing operand for '+string(GUSLRegistryOps[RegistryIndex].Name));
   end;
   aCall.SPIRVOperandKinds:=Kinds;
  end;
  TGUSLInstructionSignature.Partition:begin
   Require(aCall,TGUSLCapability.SubgroupPartitioned,string(aCall.Name));
  end;
  TGUSLInstructionSignature.Clock:begin
   Scope:=aScope;
   if Scope<0 then begin
    if not ConstantComponent(aCall.Arguments[0],0,Scope) then begin
     Fail(aCall,'The shader clock scope must be a constant');
    end;
   end;
   case Scope of
    1:begin
     Require(aCall,TGUSLCapability.ShaderDeviceClock,string(aCall.Name));
    end;
    3:begin
     Require(aCall,TGUSLCapability.ShaderSubgroupClock,string(aCall.Name));
    end;
    else begin
     Fail(aCall,'The shader clock scope must be Device (1) or Subgroup (3)');
    end;
   end;
   if aCall.ExpressionType.Base=TGUSLBase.UInt64_ then begin
    Require(aCall,TGUSLCapability.Int64,string(aCall.Name));
   end;

   // The scope operand must be a constant ID even with optimization disabled.
   Literal:=TGUSLLiteral(NewNode(TGUSLLiteral.Create,aCall));
   Literal.Kind:=TGUSLLiteralKind.UInt;
   Literal.IntValue:=Scope;
   Literal.FloatValue:=Scope;
   aCall.ResizeArguments(1);
   aCall.Arguments[0]:=CheckExpression(Literal);
  end;
  else begin
  end;
 end;

end;

function TGUSLChecker.CheckCall(const aCall:TGUSLCall):TGUSLExpression;
var Index,Cost,BestCost,BestBuiltin,Ties,FirstOutput,ClusterSize:TGUSLInt32;
    SubgroupFeature:TGUSLCapability;
    Comparison:TGUSLBinaryOperator;
    Binary:TGUSLBinary;
    ConstructType,Result_,BestActual:TGUSLType;
    Actual,BestTypes:TGUSLTypes;
    Targets,BestTargets:TGUSLArgumentTargets;
    Arguments,BestArguments:TGUSLExpressions;
    Candidate,Best:TGUSLFunction;
    Signature:TGUSLFunction;
    RayOp:TGUSLRayOperation;
    Found,SavedWriting:boolean;
    Literal:TGUSLLiteral;
    Conversion:TGUSLConvert;
    Variable:TGUSLVariable;
 // Resolve an output destination without reading it before overload resolution.
 function MayWriteOutput(const aIndex:TGUSLInt32):boolean;
 var FunctionIndex,ParameterIndex:TGUSLInt32;
     Declaration:TGUSLFunction;
 begin
  for FunctionIndex:=0 to fFunctions.Count-1 do begin
   if fFunctions[FunctionIndex]=string(aCall.Name) then begin
    Declaration:=TGUSLFunction(fFunctions.Objects[FunctionIndex]);
    for ParameterIndex:=0 to length(Declaration.Parameters)-1 do begin
     if (Declaration.Parameters[ParameterIndex].Mode=TGUSLParameterMode.Output) and
        (((aCall.ArgumentNames[aIndex]='') and (aIndex=ParameterIndex)) or
         (aCall.ArgumentNames[aIndex]=Declaration.Parameters[ParameterIndex].Name)) then begin
      result:=true;
      exit;
     end;
    end;
   end;
  end;
  result:=false;
 end;
begin

 result:=aCall;

 if assigned(aCall.Selector) then begin
  Index:=fFunctions.IndexOf(string(aCall.Name));
  if (Index<0) or (TGUSLFunction(fFunctions.Objects[Index]).SubroutineCount=0) then begin
   Fail(aCall,'An indexed call requires a subroutine uniform array');
  end;
  aCall.Selector:=CheckExpression(aCall.Selector);
   if (not aCall.Selector.ExpressionType.IsScalar) or not (aCall.Selector.ExpressionType.Base in [TGUSLBase.Int,TGUSLBase.UInt]) then begin
   Fail(aCall,'A subroutine selector must be int or uint');
  end;
 end;
 if aCall.Kind=TGUSLCallKind.ArrayLength then begin
  result:=CheckArrayLength(aCall);
  exit;
 end;
 if CheckCounterCall(aCall) then begin
  exit;
 end;
 if (fTarget=TGUSLTarget.GLSL) and
    (((aCall.Name='anyInvocation') or (aCall.Name='allInvocations')) or (aCall.Name='allInvocationsEqual')) then begin
  if (length(aCall.Arguments)<>1) or (aCall.ArgumentNames[0]<>'') then begin
   Fail(aCall,string(aCall.Name)+' takes one positional bool');
  end;
  aCall.Arguments[0]:=CheckCondition(aCall.Arguments[0],string(aCall.Name));
  aCall.Kind:=TGUSLCallKind.GLSLGroupVote;
  aCall.ExpressionType:=TGUSLType.BoolType;
  exit;
 end;
 if ((fTarget=TGUSLTarget.GLSL) and (length(aCall.Name)=6)) and
    ((copy(aCall.Name,1,5)='noise') and (aCall.Name[6] in ['1'..'4'])) then begin
  if (length(aCall.Arguments)<>1) or (aCall.ArgumentNames[0]<>'') then begin
   Fail(aCall,'A GLSL noise function takes one float or float vector');
  end;
  aCall.Arguments[0]:=CheckExpression(aCall.Arguments[0]);
  ConstructType:=aCall.Arguments[0].ExpressionType;
  if (ConstructType.Base<>TGUSLBase.Float) or not (ConstructType.IsScalar or ConstructType.IsVector) then begin
   Fail(aCall,'A GLSL noise function takes one float or float vector');
  end;
  aCall.Kind:=TGUSLCallKind.GLSLCompatibility;
  aCall.ExpressionType:=TGUSLType.Make(TGUSLBase.Float,ord(aCall.Name[6])-ord('0'));
  exit;
 end;
 if ((fTarget=TGUSLTarget.GLSL) and fOptions.GLSLCompatibility) and (aCall.Name='ftransform') then begin
  if (fProgram.EntryPoint.Stage<>TGUSLStage.Vertex) or (length(aCall.Arguments)<>0) then begin
   Fail(aCall,'ftransform() takes no arguments and requires a compatibility vertex shader');
  end;
  aCall.Kind:=TGUSLCallKind.GLSLCompatibility;
  aCall.ExpressionType:=TGUSLType.Vec(4);
  exit;
 end;
 if ((fTarget=TGUSLTarget.GLSL) and fOptions.GLSLCompatibility) and CheckCompatibilityTexture(aCall) then begin
  exit;
 end;
 if ((aCall.Name='interpolateAtCentroid') or (aCall.Name='interpolateAtSample')) or (aCall.Name='interpolateAtOffset') then begin
  result:=CheckInterpolation(aCall);
  exit;
 end;
 if (aCall.Name='sample') or (aCall.Name='sampleLod') or (aCall.Name='sampleGrad') or (aCall.Name='sampleBias') or
    (aCall.Name='texture') or (aCall.Name='textureLod') or (aCall.Name='textureGrad') or
    (aCall.Name='textureProj') or (aCall.Name='textureProjOffset') or (aCall.Name='textureProjLod') or
    (aCall.Name='textureProjLodOffset') or (aCall.Name='textureProjGrad') or (aCall.Name='textureProjGradOffset') or
    (aCall.Name='texelFetch') or (aCall.Name='textureSize') or (aCall.Name='textureSamples') or
    (aCall.Name='textureQueryLevels') or (aCall.Name='textureQueryLod') or (aCall.Name='subpassLoad') or
    (aCall.Name='textureGather') or (aCall.Name='textureGatherOffset') or (aCall.Name='textureGatherOffsets') or
    (aCall.Name='textureOffset') or (aCall.Name='textureLodOffset') or (aCall.Name='textureGradOffset') or (aCall.Name='texelFetchOffset') then begin
  CheckSample(aCall);
  exit;
 end else if (((aCall.Name='imageLoad') or (aCall.Name='imageStore')) or ((aCall.Name='imageSize') or (aCall.Name='imageSamples'))) or
             (copy(aCall.Name,1,11)='imageAtomic') then begin
  CheckImage(aCall);
  exit;
 end;

 // Even when the call constructs a reference on the left of an assignment, its arguments are read.
 SavedWriting:=fWriting;
 fWriting:=false;
 FirstOutput:=-1;
 for Index:=0 to length(Builtins)-1 do begin
  if (Builtins[Index].FirstOutput>=0) and (Builtins[Index].Name=aCall.Name) then begin
   FirstOutput:=Builtins[Index].FirstOutput;
   break;
  end;
 end;
 try
  for Index:=0 to length(aCall.Arguments)-1 do begin
   if (fFunctions.IndexOf(string(aCall.Name))>=0) and assigned(ResourceOperand(aCall.Arguments[Index])) then begin
    CheckResource(aCall.Arguments[Index]);
   end else begin
    fWriting:=((FirstOutput>=0) and (Index>=FirstOutput)) or ((fFunctions.IndexOf(string(aCall.Name))>=0) and MayWriteOutput(Index));
    if (Index=0) and (aCall.Name='atomicStore') then begin
     fWriting:=true;
    end;
    aCall.Arguments[Index]:=CheckExpression(aCall.Arguments[Index],(aCall.ArrayLength<>0) or (fFunctions.IndexOf(string(aCall.Name))>=0),true);
   end;
  end;
 finally
  fWriting:=SavedWriting;
 end;

 if aCall.TypeArgument<>'' then begin
  CheckAddressCall(aCall);
  exit;
 end;
 for Comparison:=low(GUSLComparisonNames) to high(GUSLComparisonNames) do begin
  if aCall.Name=GUSLComparisonNames[Comparison] then begin
   if (length(aCall.Arguments)<>2) or (aCall.ArrayLength<>0) then begin
    Fail(aCall,'A vector comparison requires two vectors');
   end;
   ConstructType:=aCall.Arguments[0].ExpressionType;
   if (((not ConstructType.IsVector) or (ConstructType.ArrayLength<>0)) or not ConstructType.Equals(aCall.Arguments[1].ExpressionType)) or
      (((ConstructType.Base=TGUSLBase.Bool) and (Comparison>TGUSLBinaryOperator.NotEqual)) or
       ((aCall.ArgumentNames[0]<>'') or (aCall.ArgumentNames[1]<>''))) then begin
    Fail(aCall,'A vector comparison requires matching vectors; boolean vectors support equal and notEqual');
   end;
   Binary:=TGUSLBinary(NewNode(TGUSLBinary.Create,aCall));
   Binary.Operator_:=Comparison;
   Binary.Left:=aCall.Arguments[0];
   Binary.Right:=aCall.Arguments[1];
   Binary.ExpressionType:=ConstructType.WithBase(TGUSLBase.Bool);
   result:=Binary;
   exit;
  end;
 end;
 if aCall.ArrayLength<>0 then begin
  if aCall.ArrayLength=-1 then begin
   aCall.ArrayLength:=length(aCall.Arguments);
  end;
  ConstructType:=ValueTypeOfName(aCall,aCall.Name,'An array element');
  if ((aCall.ArrayLength=0) or (ConstructType.IsVoid or (ConstructType.Base in [TGUSLBase.RayQuery,TGUSLBase.AccelerationStructure]))) or
     (length(aCall.Arguments)<>aCall.ArrayLength) then begin
   Fail(aCall,'An array constructor requires one value per element');
  end;
  ConstructType.ArrayLength:=aCall.ArrayLength;
  ConstructType.InnerLengths:=copy(aCall.InnerLengths);
  Result_:=aCall.Arguments[0].ExpressionType;
  for Index:=0 to length(ConstructType.InnerLengths)-1 do begin
   if ConstructType.InnerLengths[Index]<0 then begin
    if Result_.ArrayLength<=0 then begin
     Fail(aCall,'Cannot infer an array dimension from a scalar element');
    end;
    ConstructType.InnerLengths[Index]:=Result_.ArrayLength;
   end;
   Result_:=Result_.ElementType;
  end;
  for Index:=0 to length(aCall.Arguments)-1 do begin
   if aCall.ArgumentNames[Index]<>'' then begin
    Fail(aCall,'Array constructors take positional elements');
   end;
   aCall.Arguments[Index]:=ConvertTo(aCall.Arguments[Index],ConstructType.ElementType,'An array element');
  end;
  aCall.Kind:=TGUSLCallKind.Construct;
  aCall.ExpressionType:=ConstructType;
  exit;
 end;
 if ((aCall.Name='uint64') or (aCall.Name='uvec2')) and (length(aCall.Arguments)=1) then begin
  if (aCall.Arguments[0].ExpressionType.Base=TGUSLBase.BufferReference) and (aCall.Arguments[0].ExpressionType.ArrayLength=0) then begin
   if aCall.ArgumentNames[0]<>'' then begin
    Fail(aCall,'Address casts take one positional argument');
   end;
   aCall.Kind:=TGUSLCallKind.AddressCast;
   aCall.ExpressionType:=TypeOfName(aCall,aCall.Name);
   exit;
  end;
 end;

 for RayOp:=low(RayOp) to high(RayOp) do begin
  if aCall.Name=GUSLRayOperations[RayOp].Name then begin
   CheckRayCall(aCall,RayOp);
   exit;
  end;
 end;

 // A constructor
 if assigned(fCurrent) and (fCurrent.GenericIndex(aCall.Name)>=0) then begin
  result:=CheckConstruct(aCall,TypeOfName(aCall,aCall.Name));
  exit;
 end else if TGUSLType.Parse(aCall.Name,ConstructType) then begin

  if ConstructType.Base=TGUSLBase.Generic then begin
   ConstructType:=TypeOfName(aCall,aCall.Name);
  end;

  if ConstructType.IsVoid then begin
   Fail(aCall,'void makes nothing');
  end;

  result:=CheckConstruct(aCall,ConstructType);
  exit;

 end;

 // Resolve constructor syntax before searching for function overloads.
 if fStructs.IndexOf(String(aCall.Name))>=0 then begin
  ConstructType:=TypeOfName(aCall,aCall.Name);
  if ConstructType.Base=TGUSLBase.BufferReference then begin
   if (length(aCall.Arguments)<>1) or (aCall.ArgumentNames[0]<>'') then begin
    Fail(aCall,'A buffer reference constructor takes one byte address');
   end;
   if not (aCall.Arguments[0].ExpressionType.Equals(TGUSLType.Make(TGUSLBase.UInt64_)) or
           aCall.Arguments[0].ExpressionType.Equals(TGUSLType.Make(TGUSLBase.UInt,2))) then begin
    Fail(aCall,'A buffer reference requires a uint64 or uvec2 address');
   end;
   aCall.Kind:=TGUSLCallKind.AddressCast;
   aCall.ExpressionType:=ConstructType;
  end else begin
   result:=CheckConstruct(aCall,ConstructType);
  end;
  exit;
 end;

 // The functions of the source by the name, the cheapest; then the built-in ones
 Best:=nil;
 BestBuiltin:=-1;
 BestArguments:=nil;
 BestTargets:=nil;
 BestActual:=TGUSLType.VoidType;
 BestCost:=High(TGUSLInt32);
 Ties:=0;
 Found:=false;

 for Index:=0 to fFunctions.Count-1 do begin
  if fFunctions[Index]=String(aCall.Name) then begin

   Found:=true;
   Candidate:=TGUSLFunction(fFunctions.Objects[Index]);
   if Candidate.SubroutineKind=TGUSLSubroutineKind.Signature then begin
    continue;
   end;
   Cost:=MatchFunction(Candidate,aCall,Arguments,Targets,Actual);

   if Cost>=0 then begin
    if Cost<BestCost then begin
     BestCost:=Cost;
     Best:=Candidate;
     BestArguments:=Arguments;
     BestTargets:=Targets;
     BestTypes:=Actual;
     Ties:=0;
    end else if Cost=BestCost then begin
     inc(Ties);
    end;
   end;

  end;
 end;

 if not assigned(Best) then begin
  for Index:=0 to length(Builtins)-1 do begin
   if Builtins[Index].Name=aCall.Name then begin

    Found:=true;

    for Cost:=0 to length(aCall.ArgumentNames)-1 do begin
     Variable:=RootVariable(aCall.Arguments[Cost]);
     if ((assigned(Variable) and Variable.WriteOnly) and ((Builtins[Index].FirstOutput<0) or (Cost<Builtins[Index].FirstOutput))) and
        not ((Builtins[Index].Code=TGUSLBuiltinCode.AtomicStore) and (Cost=0)) then begin
      Fail(aCall.Arguments[Cost],'A builtin cannot read a writeonly value');
     end;
     if length(aCall.ArgumentNames[Cost])>0 then begin
      Fail(aCall,'The arguments of "'+String(aCall.Name)+'" have no names');
     end;
    end;

    Cost:=MatchBuiltin(Builtins[Index],aCall.Arguments,Targets,Result_);

    if (Cost>=0) and (Cost<BestCost) then begin
     BestCost:=Cost;
     BestBuiltin:=Index;
     BestTargets:=Targets;
     BestActual:=Result_;
     Ties:=0;
    end else if (Cost>=0) and (Cost=BestCost) then begin
     inc(Ties);
    end;

   end;
  end;
 end;

 // One to call, or why there is none
 if not Found then begin
  Fail(aCall,'unknown function "'+String(aCall.Name)+'"');
 end;

 if (not assigned(Best)) and (BestBuiltin<0) then begin
  Fail(aCall,'"'+String(aCall.Name)+'" takes no such arguments');
 end;

 if Ties>0 then begin
  Fail(aCall,'"'+String(aCall.Name)+'" could be more than one function with these arguments');
 end;

 if assigned(Best) then begin

  // The arguments in the order of the parameters, the defaults filled in, the instance for T
  if Best.IsKernel then begin
   Fail(aCall,'"'+String(aCall.Name)+'" is the kernel, which nothing calls');
  end else if Best.Stage<>TGUSLStage.None then begin
   Fail(aCall,'An entry point cannot be called from another function');
  end;

  if Best.Generic then begin
   Best:=Instance(Best,BestTypes,BestArguments);
  end else begin
   CheckFunction(Best);
  end;
  // Every implementation of the uniform's signature is a possible call edge.
  if Best.SubroutineKind=TGUSLSubroutineKind.Uniform_ then begin
   for Index:=0 to fFunctions.Count-1 do begin
    Candidate:=TGUSLFunction(fFunctions.Objects[Index]);
    if Candidate.SubroutineKind=TGUSLSubroutineKind.Implementation_ then begin
     for Signature in Candidate.SubroutineTypes do begin
      if Signature=Best.SubroutineTypes[0] then begin
       CheckFunction(Candidate);
       break;
      end;
     end;
    end;
   end;
  end;

  aCall.Kind:=TGUSLCallKind.Function_;
  if (Best.SubroutineCount>0) and not assigned(aCall.Selector) then begin
   Fail(aCall,'A subroutine uniform array needs an index');
  end;
  aCall.Callee:=Best;
  aCall.ResizeArguments(length(BestArguments));

  for Index:=0 to length(BestArguments)-1 do begin

   aCall.ArgumentNames[Index]:='';

   if Best.Parameters[Index].ResourceParameter then begin
    if BestArguments[Index] is TGUSLIndex then begin
     aCall.Arguments[Index]:=TGUSLIndex(BestArguments[Index]).Index;
     if not aCall.Arguments[Index].ExpressionType.Equals(TGUSLType.UIntType) then begin
      Conversion:=TGUSLConvert(NewNode(TGUSLConvert.Create,aCall.Arguments[Index]));
      Conversion.Value:=aCall.Arguments[Index];
      Conversion.ExpressionType:=TGUSLType.UIntType;
      aCall.Arguments[Index]:=Conversion;
     end;
    end else begin
     Literal:=TGUSLLiteral(NewNode(TGUSLLiteral.Create,aCall));
     Literal.Kind:=TGUSLLiteralKind.UInt;
     Literal.ExpressionType:=TGUSLType.UIntType;
     aCall.Arguments[Index]:=Literal;
    end;
   end else if assigned(BestArguments[Index]) then begin
    aCall.Arguments[Index]:=ConvertTo(BestArguments[Index],Best.Parameters[Index].ParameterType,'The argument "'+String(Best.Parameters[Index].Name)+'"');
   end else begin
    Best.Parameters[Index].Variable.RaiseInitializerError;
    aCall.Arguments[Index]:=Best.Parameters[Index].Default;
   end;

  end;

  aCall.ExpressionType:=Best.ReturnType;
  if Best.Instruction>=0 then begin
   CheckInstructionCall(aCall,Best.Instruction);
  end;

 end else begin

  // The arguments made of the types of the built-in function
  aCall.Kind:=TGUSLCallKind.Builtin;
  aCall.Builtin:=BestBuiltin;

  for Index:=0 to length(aCall.Arguments)-1 do begin
   aCall.Arguments[Index]:=ConvertTo(aCall.Arguments[Index],BestTargets[Index],'An argument of "'+String(aCall.Name)+'"');
  end;

  aCall.ExpressionType:=BestActual;
  if Builtins[BestBuiltin].Code=TGUSLBuiltinCode.PackDouble2x32 then begin
   TypeOfName(aCall,'double');
  end;

  // What the operations need: an element to work on for an atomic one, the capabilities of the device for those of
  // subgroups, an index from a constant for a broadcast before SPIR-V 1.5
  if (Builtins[BestBuiltin].Code in [TGUSLBuiltinCode.DFDX..TGUSLBuiltinCode.FWidthCoarse]) and
     (fProgram.fEntryPoint.Stage<>TGUSLStage.Fragment) then begin
   Fail(aCall,string(aCall.Name)+' requires a fragment shader');
  end;
  if (Builtins[BestBuiltin].Code=TGUSLBuiltinCode.SetMeshOutputs) and (fProgram.fEntryPoint.Stage<>TGUSLStage.Mesh) then begin
   Fail(aCall,'setMeshOutputs requires a mesh entry point');
  end;
  if (Builtins[BestBuiltin].Code=TGUSLBuiltinCode.EmitMeshTasks) and
     (((fCurrent<>fProgram.fEntryPoint) or (fProgram.fEntryPoint.Stage<>TGUSLStage.Task)) or (aCall<>fStatementExpression)) then begin
   Fail(aCall,'emitMeshTasks terminates a task entry point');
  end;
  if (Builtins[BestBuiltin].Code=TGUSLBuiltinCode.SetMeshOutputs) and assigned(fCurrent) then begin
   if (aCall.Arguments[0] is TGUSLLiteral) and (TGUSLLiteral(aCall.Arguments[0]).IntValue>fProgram.fEntryPoint.MaxVertices) then begin
    Fail(aCall,'Vertex count exceeds maxVertices');
   end;
   if (aCall.Arguments[1] is TGUSLLiteral) and (TGUSLLiteral(aCall.Arguments[1]).IntValue>fProgram.fEntryPoint.MaxPrimitives) then begin
    Fail(aCall,'Primitive count exceeds maxPrimitives');
   end;
  end;
  if ((not (fProgram.fEntryPoint.Stage in [TGUSLStage.Compute,TGUSLStage.Task,TGUSLStage.Mesh])) and
      (Builtins[BestBuiltin].Code in [TGUSLBuiltinCode.Barrier,TGUSLBuiltinCode.MemoryBarrierShared,TGUSLBuiltinCode.GroupMemoryBarrier])) or
     ((fProgram.fEntryPoint.Stage<>TGUSLStage.Compute) and
      (Builtins[BestBuiltin].Code in [TGUSLBuiltinCode.CoopMatMulI8,TGUSLBuiltinCode.SIMDMatMulHalf8x8])) then begin
   Fail(aCall,String(aCall.Name)+' requires a compute entry point');
  end;
  case Builtins[BestBuiltin].Code of
   TGUSLBuiltinCode.Demote,TGUSLBuiltinCode.IsHelperInvocation:begin
    if fProgram.EntryPoint.Stage<>TGUSLStage.Fragment then begin
     Fail(aCall,'Helper invocations require a fragment shader');
    end;
    Require(aCall,TGUSLCapability.DemoteToHelperInvocation,string(aCall.Name));
    if (fTarget=TGUSLTarget.Metal) and (Builtins[BestBuiltin].Code=TGUSLBuiltinCode.Demote) then begin
     Fail(aCall,'Metal has no explicit demote-to-helper operation');
    end;
   end;
   TGUSLBuiltinCode.CoopMatMulI8:begin
    CheckCooperativeMatrix(aCall);
   end;
   TGUSLBuiltinCode.SIMDMatMulHalf8x8:begin
    CheckHalfMatrix(aCall);
   end;

   TGUSLBuiltinCode.AtomicAdd..TGUSLBuiltinCode.AtomicCompareExchange,TGUSLBuiltinCode.AtomicLoad,TGUSLBuiltinCode.AtomicStore:begin
    CheckAtomicTarget(aCall,aCall.Arguments[0]);
   end;
   TGUSLBuiltinCode.SubgroupElect:begin
    Require(aCall,TGUSLCapability.SubgroupBasic,string(aCall.Name));
   end;
   TGUSLBuiltinCode.SubgroupPartition:begin
    CheckInstructionCall(aCall,GUSLFindInstruction('OpGroupNonUniformPartitionEXT'));
   end;
   TGUSLBuiltinCode.SubgroupClock,TGUSLBuiltinCode.SubgroupClock64:begin
    CheckInstructionCall(aCall,GUSLFindInstruction('OpReadClockKHR'),3);
   end;
   TGUSLBuiltinCode.DeviceClock,TGUSLBuiltinCode.DeviceClock64:begin
    CheckInstructionCall(aCall,GUSLFindInstruction('OpReadClockKHR'),1);
   end;
   TGUSLBuiltinCode.SubgroupAll..TGUSLBuiltinCode.SubgroupClusteredRotate:begin
    if fTarget<>TGUSLTarget.SPIRV then begin
     Fail(aCall,string(aCall.Name)+' requires the Vulkan backend');
    end;
    case Builtins[BestBuiltin].Code of
     TGUSLBuiltinCode.SubgroupAll..TGUSLBuiltinCode.SubgroupAllEqual:begin
      SubgroupFeature:=TGUSLCapability.SubgroupVote;
     end;
     TGUSLBuiltinCode.SubgroupInverseBallot..TGUSLBuiltinCode.SubgroupBallotFindMSB:begin
      SubgroupFeature:=TGUSLCapability.SubgroupBallot;
     end;
     TGUSLBuiltinCode.SubgroupShuffleUp,TGUSLBuiltinCode.SubgroupShuffleDown:begin
      SubgroupFeature:=TGUSLCapability.SubgroupShuffleRelative;
     end;
     TGUSLBuiltinCode.SubgroupQuadBroadcast..TGUSLBuiltinCode.SubgroupQuadSwapDiagonal:begin
      SubgroupFeature:=TGUSLCapability.SubgroupQuad;
     end;
     TGUSLBuiltinCode.SubgroupClusteredAdd..TGUSLBuiltinCode.SubgroupClusteredXor:begin
      SubgroupFeature:=TGUSLCapability.SubgroupClustered;
      if (Builtins[BestBuiltin].Code>=TGUSLBuiltinCode.SubgroupClusteredAnd) and
         ((not BestActual.IsInteger) and (BestActual.Base<>TGUSLBase.Bool)) then begin
       Fail(aCall,'Bitwise subgroup operations require integer or boolean operands');
      end;
     end;
     TGUSLBuiltinCode.SubgroupRotate,TGUSLBuiltinCode.SubgroupClusteredRotate:begin
      SubgroupFeature:=TGUSLCapability.SubgroupRotate;
     end;
     else begin
      SubgroupFeature:=TGUSLCapability.SubgroupBasic;
     end;
    end;
    Require(aCall,TGUSLCapability.SubgroupBasic,string(aCall.Name));
    Require(aCall,SubgroupFeature,string(aCall.Name));

    // The cluster width is a constant ID even when optimizations are disabled.
    if Builtins[BestBuiltin].Code in [TGUSLBuiltinCode.SubgroupClusteredAdd..TGUSLBuiltinCode.SubgroupClusteredXor,
                                      TGUSLBuiltinCode.SubgroupClusteredRotate] then begin
     Index:=length(aCall.Arguments)-1;
     if (not ConstantComponent(aCall.Arguments[Index],0,ClusterSize)) or
        ((ClusterSize<=0) or ((ClusterSize and (ClusterSize-1))<>0)) then begin
      Fail(aCall,'The subgroup cluster size must be a constant positive power of two');
     end;
     Literal:=TGUSLLiteral(NewNode(TGUSLLiteral.Create,aCall.Arguments[Index]));
     Literal.Kind:=TGUSLLiteralKind.UInt;
     Literal.IntValue:=ClusterSize;
     Literal.FloatValue:=ClusterSize;
     aCall.Arguments[Index]:=CheckExpression(Literal);
    end;
   end;
   TGUSLBuiltinCode.SubgroupAdd,TGUSLBuiltinCode.SubgroupMax,TGUSLBuiltinCode.SubgroupMin,
   TGUSLBuiltinCode.SubgroupInclusiveAdd..TGUSLBuiltinCode.SubgroupExclusiveMul,
   TGUSLBuiltinCode.SubgroupInclusiveMin..TGUSLBuiltinCode.SubgroupExclusiveXor:begin
  if (Builtins[BestBuiltin].Code>=TGUSLBuiltinCode.SubgroupAnd) and not BestActual.IsInteger then begin
     Fail(aCall,'Bitwise subgroup operations require integer operands');
    end;
    Require(aCall,TGUSLCapability.SubgroupBasic,'"'+String(aCall.Name)+'"');
    Require(aCall,TGUSLCapability.SubgroupArithmetic,'"'+String(aCall.Name)+'"');
   end;
   TGUSLBuiltinCode.SubgroupShuffle,TGUSLBuiltinCode.SubgroupShuffleXor:begin
    Require(aCall,TGUSLCapability.SubgroupBasic,'"'+String(aCall.Name)+'"');
    Require(aCall,TGUSLCapability.SubgroupShuffle,'"'+String(aCall.Name)+'"');
   end;
   TGUSLBuiltinCode.SubgroupBroadcast,TGUSLBuiltinCode.SubgroupBroadcastFirst,TGUSLBuiltinCode.SubgroupBallot:begin
    Require(aCall,TGUSLCapability.SubgroupBasic,'"'+String(aCall.Name)+'"');
    Require(aCall,TGUSLCapability.SubgroupBallot,'"'+String(aCall.Name)+'"');

    if (fTarget<>TGUSLTarget.GLSL) and ((Builtins[BestBuiltin].Code=TGUSLBuiltinCode.SubgroupBroadcast) and (fOptions.Version<TGUSLSPIRVVersion.SPIRV15)) and
       not ((aCall.Arguments[1] is TGUSLLiteral) or
            ((aCall.Arguments[1] is TGUSLNameExpression) and
             (TGUSLNameExpression(aCall.Arguments[1]).Variable.Kind=TGUSLVariableKind.Spec))) then begin
     FailAtStart(aCall.Arguments[1],'Before SPIR-V 1.5 the index of subgroupBroadcast is a number or a spec constant');
    end;
   end;
   else begin
   end;
  end;

 end;

end;

// The two contiguous signed byte tiles and their signed integer product start at elements of shared arrays
procedure TGUSLChecker.CheckCooperativeMatrix(const aCall:TGUSLCall);
var Index:TGUSLInt32;
    Argument:TGUSLExpression;
    Variable:TGUSLVariable;
    Base:TGUSLBase;
begin

 Require(aCall,TGUSLCapability.CooperativeMatrix,'"coopMatMulI8"');
 fProgram.fUsesCooperativeMatrix:=true;
 Require(aCall,TGUSLCapability.Int8,'"coopMatMulI8"');

 for Index:=0 to 2 do begin

  Argument:=aCall.Arguments[Index];
  Variable:=RootVariable(Argument);

  if Index=2 then begin
   Base:=TGUSLBase.Int;
  end else if aCall.Arguments[0].ExpressionType.Base=TGUSLBase.UInt then begin
   Base:=TGUSLBase.UInt;
  end else begin
   Base:=TGUSLBase.Int8;
  end;

  if not ((((Argument is TGUSLIndex) and assigned(Variable)) and
          (Variable.Kind=TGUSLVariableKind.Shared)) and
          Variable.VariableType.Equals(TGUSLType.Make(Base))) then begin
   FailAtStart(Argument,'A cooperative matrix tile must start at a shared '+String(TGUSLType.Make(Base).Name)+' element');
  end;

 end;

 // Each shape becomes part of a SPIR-V type
 for Index:=3 to 5 do begin
  Argument:=aCall.Arguments[Index];

  if not ((Argument is TGUSLLiteral) and (TGUSLLiteral(Argument).IntValue>0)) then begin
   FailAtStart(Argument,'A cooperative matrix dimension must be a positive integer literal');
  end;
 end;

 if (aCall.Arguments[0].ExpressionType.Base=TGUSLBase.UInt) and ((TGUSLLiteral(aCall.Arguments[5]).IntValue and 3)<>0) then begin
  FailAtStart(aCall.Arguments[5],'Packed cooperative matrix rows must contain whole words');
 end;

end;

// Validate the storage and shape required by the half matrix operation.
procedure TGUSLChecker.CheckHalfMatrix(const aCall:TGUSLCall);
var Index:TGUSLInt32;
    Argument:TGUSLExpression;
    Variable:TGUSLVariable;
    Base:TGUSLBase;
begin

 Require(aCall,TGUSLCapability.SIMDGroupMatrixHalf,'"simdMatMulHalf8x8"');
 fProgram.fUsesHalfMatrix:=true;

 for Index:=0 to 2 do begin

  Argument:=aCall.Arguments[Index];
  Variable:=RootVariable(Argument);

  if Index=2 then begin
   Base:=TGUSLBase.Float;
  end else begin
   Base:=TGUSLBase.Half;
  end;

  if not ((((Argument is TGUSLIndex) and assigned(Variable)) and
          (Variable.Kind=TGUSLVariableKind.Shared)) and Variable.VariableType.Equals(TGUSLType.Make(Base))) then begin
   FailAtStart(Argument,'A SIMD matrix tile must start at a shared '+String(TGUSLType.Make(Base).Name)+' element');
  end;

 end;

 // Check the required alignment of the matrix tile stride.
 Argument:=aCall.Arguments[3];

 if not (((Argument is TGUSLLiteral) and (TGUSLLiteral(Argument).IntValue>0)) and
         ((TGUSLLiteral(Argument).IntValue and 7)=0)) then begin
  FailAtStart(Argument,'A SIMD matrix depth must be a positive literal multiple of eight');
 end;

end;

// Vulkan exposes separate features for the storage class, scalar width and atomic operation.
procedure TGUSLChecker.CheckFloatAtomic(const aCall:TGUSLCall;const aType:TGUSLType;const aStorage:TGUSLVariableKind);
var Feature:TGUSLCapability;
begin

 if fTarget<>TGUSLTarget.SPIRV then begin
  Fail(aCall,'Floating-point atomics require the Vulkan backend');
 end;
 if aStorage=TGUSLVariableKind.StorageImage then begin
  Feature:=TGUSLCapability.ShaderImageFloat32Atomics;
 end else begin
  if aStorage in [TGUSLVariableKind.Shared,TGUSLVariableKind.Payload] then begin
   Feature:=TGUSLCapability.ShaderSharedFloat16Atomics;
  end else begin
   Feature:=TGUSLCapability.ShaderBufferFloat16Atomics;
  end;
  case aType.Base of
   TGUSLBase.Float:begin
    inc(Feature,3);
   end;
   TGUSLBase.Double_:begin
    inc(Feature,6);
   end;
   else begin
   end;
  end;
 end;

 case Builtins[aCall.Builtin].Code of
  TGUSLBuiltinCode.AtomicAdd:begin
   inc(Feature);
  end;
  TGUSLBuiltinCode.AtomicMin,TGUSLBuiltinCode.AtomicMax:begin
   inc(Feature,2);
  end;
  TGUSLBuiltinCode.AtomicExchange,TGUSLBuiltinCode.AtomicLoad,TGUSLBuiltinCode.AtomicStore:begin
  end;
  else begin
   Fail(aCall,'This atomic operation requires integer storage');
  end;
 end;
 Require(aCall,Feature,string(aCall.Name));

end;

// The pointer operand determines the atomic storage class and device features.
procedure TGUSLChecker.CheckAtomicTarget(const aCall:TGUSLCall;const aTarget:TGUSLExpression);
var Variable:TGUSLVariable;
    Physical:TGUSLIndex;
begin

 Physical:=GUSLPhysicalElement(aTarget);
 if (fTarget<>TGUSLTarget.SPIRV) and (Builtins[aCall.Builtin].Code in [TGUSLBuiltinCode.AtomicLoad,TGUSLBuiltinCode.AtomicStore]) then begin
  Fail(aCall,'Atomic loads and stores require the Vulkan backend');
 end;
 if assigned(Physical) then begin
  if (Builtins[aCall.Builtin].Code<>TGUSLBuiltinCode.AtomicLoad) and not aTarget.Assignable then begin
   FailAtStart(aTarget,'Atomic operations require a writable physical buffer element');
  end;
  if (not (aTarget.ExpressionType.IsScalar and aTarget.ExpressionType.IsNumeric)) or
     ((Physical=aTarget) and Physical.AddressReference^.ElementType.IsStorageOnly) then begin
   FailAtStart(aTarget,'A physical atomic requires a 32-bit or 64-bit integer element');
  end;
  if not aTarget.ExpressionType.IsInteger then begin
   CheckFloatAtomic(aCall,aTarget.ExpressionType,TGUSLVariableKind.Buffer);
  end else if aTarget.ExpressionType.ScalarBytes=8 then begin
   Require(aCall,TGUSLCapability.StorageBufferInt64Atomics,'64-bit physical buffer atomics');
  end;
  exit;
 end;

 Variable:=RootVariable(aTarget);

 if not ((assigned(Variable) and ((Variable.Kind in [TGUSLVariableKind.Buffer,TGUSLVariableKind.Shared]) or
          ((Variable.Kind=TGUSLVariableKind.Payload) and (fTarget=TGUSLTarget.SPIRV)))) and
         ((aTarget is TGUSLIndex) or ((aTarget is TGUSLMember) and (TGUSLMember(aTarget).Count=1)) or
          ((Variable.Kind=TGUSLVariableKind.Shared) and (not Variable.IsArray) and (aTarget is TGUSLNameExpression)))) then begin
  FailAtStart(aTarget,'"'+String(aCall.Name)+'" works on an element of a buffer or of a shared array');
 end;

 if not (aTarget.ExpressionType.IsScalar and aTarget.ExpressionType.IsNumeric) then begin
  FailAtStart(aTarget,'"'+String(aCall.Name)+'" works on an int or a uint, not on a '+String(aTarget.ExpressionType.Name));
 end;

 if Variable.VariableType.IsStorageOnly and ((aTarget is TGUSLNameExpression) or
    ((aTarget is TGUSLIndex) and (TGUSLIndex(aTarget).Target is TGUSLNameExpression))) then begin
  FailAtStart(aTarget,'"'+String(aCall.Name)+'" works on 32-bit integers, not on a '+String(Variable.VariableType.Name));
 end;

 if Variable.ReadOnly and (Builtins[aCall.Builtin].Code<>TGUSLBuiltinCode.AtomicLoad) then begin
  FailAtStart(aTarget,'"'+String(Variable.Name)+'" is a readonly buffer, which is not written');
 end;

 Variable.AtomicAccess:=true;
 if not aTarget.ExpressionType.IsInteger then begin
  CheckFloatAtomic(aCall,aTarget.ExpressionType,Variable.Kind);
 end else if aTarget.ExpressionType.ScalarBytes=8 then begin
  if Variable.Kind in [TGUSLVariableKind.Shared,TGUSLVariableKind.Payload] then begin
   Require(aCall,TGUSLCapability.SharedInt64Atomics,'64-bit shared atomics');
  end else begin
   Require(aCall,TGUSLCapability.StorageBufferInt64Atomics,'64-bit buffer atomics');
  end;
  if (fTarget=TGUSLTarget.Metal) and
     ((Variable.Kind<>TGUSLVariableKind.Buffer) or (aTarget.ExpressionType.Base<>TGUSLBase.UInt64_) or
      (not (GUSLBuiltinAt(aCall.Builtin).Code in [TGUSLBuiltinCode.AtomicMin,TGUSLBuiltinCode.AtomicMax])) or
      (aCall<>fStatementExpression)) then begin
   Fail(aCall,'Metal supports 64-bit atomicMin and atomicMax on uint64 device data as standalone statements');
  end;
 end;

end;

// Load and type-check the shader modules and their kernel.
function TGUSLChecker.Check(const aSource:TGUSLUTF8String):TGUSLProgram;
var Builtin:TGUSLBuiltinVariable;
    ArrayType:TGUSLType;
    Variable:TGUSLVariable;
    Index:TGUSLInt32;
    Declaration:TGUSLFunction;
begin

 fModuleCount:=0;
 fFunctionCount:=0;
 fProgram:=TGUSLProgram.Create;

 try

  fProgram.fOptions:=fOptions;

  LoadModule('',aSource,TGUSLPosition.Create(1,1),'');
  SetLength(fProgram.fModules,fModuleCount);
  SetLength(fDependencyModules,fDependencyCount);
  CollectModuleGlobals;
  if not assigned(fProgram.fEntryPoint) then begin
   raise EGUSLError.CreateAt(TGUSLPosition.Create(1,1),'The kernel is missing, or a vertex or fragment entry point is required','');
  end;

  // What the device gives each invocation of this stage
  if fProgram.EntryPoint.PostDepthCoverage then begin
   if fTarget=TGUSLTarget.Metal then begin
    Fail(fProgram.EntryPoint,'Post-depth coverage requires a Vulkan or OpenGL fragment shader');
   end;
   Require(fProgram.EntryPoint,TGUSLCapability.SampleMaskPostDepthCoverage,'Post-depth sample coverage');
  end;
  case fProgram.EntryPoint.Interlock of
   TGUSLInterlock.PixelOrdered,TGUSLInterlock.PixelUnordered:begin
    Require(fProgram.EntryPoint,TGUSLCapability.FragmentPixelInterlock,'Pixel interlock');
    if fTarget=TGUSLTarget.Metal then begin
     Fail(fProgram.EntryPoint,'Metal raster order groups order per sample during per-sample shading');
    end;
   end;
   TGUSLInterlock.SampleOrdered,TGUSLInterlock.SampleUnordered:begin
    Require(fProgram.EntryPoint,TGUSLCapability.FragmentSampleInterlock,'Sample interlock');
   end;
   else begin
   end;
  end;
  for Builtin:=Low(TGUSLBuiltinVariable) to High(TGUSLBuiltinVariable) do begin

   case fProgram.fEntryPoint.Stage of
    TGUSLStage.RayGen..TGUSLStage.Callable:begin
     continue;
    end;
    TGUSLStage.Vertex:begin
     if not (Builtin in [TGUSLBuiltinVariable.VertexIndex,TGUSLBuiltinVariable.InstanceIndex,TGUSLBuiltinVariable.ViewIndex,
                         TGUSLBuiltinVariable.PointSize,TGUSLBuiltinVariable.ClipDistance,TGUSLBuiltinVariable.BaseVertex..TGUSLBuiltinVariable.DrawID,
                         TGUSLBuiltinVariable.Layer,TGUSLBuiltinVariable.ViewportIndex,TGUSLBuiltinVariable.CullDistance]) then begin
      continue;
     end;
    end;
    TGUSLStage.Fragment:begin
     if not (Builtin in [TGUSLBuiltinVariable.FragCoord..TGUSLBuiltinVariable.FragDepth,TGUSLBuiltinVariable.SampleMaskIn..TGUSLBuiltinVariable.BaryCoordNoPersp,
                         TGUSLBuiltinVariable.PointCoord..TGUSLBuiltinVariable.NumSamples,TGUSLBuiltinVariable.CullDistance]) then begin
      continue;
     end;
    end;
    else begin
     if ((Builtin>TGUSLBuiltinVariable.SubgroupCount) and (Builtin<>TGUSLBuiltinVariable.WorkgroupSize)) and
        not ((Builtin in [TGUSLBuiltinVariable.ViewIndex,TGUSLBuiltinVariable.DrawID]) and
             (fProgram.fEntryPoint.Stage in [TGUSLStage.Mesh,TGUSLStage.Task])) then begin
      continue;
     end;
    end;
   end;
   if ((Builtin=TGUSLBuiltinVariable.ClipDistance) and (fProgram.EntryPoint.ClipDistanceCount=0)) or
      ((Builtin=TGUSLBuiltinVariable.CullDistance) and (fProgram.EntryPoint.CullDistanceCount=0)) then begin
    continue;
   end;
   Variable:=TGUSLVariable(fProgram.fArena.Own(TGUSLVariable.Create));
   Variable.Position:=TGUSLPosition.Create(1,1);
   Variable.Name:=GUSLBuiltinVariableName(Builtin);

   if Builtin in [TGUSLBuiltinVariable.GlobalID,TGUSLBuiltinVariable.LocalID,TGUSLBuiltinVariable.GroupID,
                  TGUSLBuiltinVariable.GroupCount] then begin
    Variable.VariableType:=TGUSLType.Make(TGUSLBase.UInt,3);
   end else if Builtin in [TGUSLBuiltinVariable.BaseVertex,TGUSLBuiltinVariable.Layer,TGUSLBuiltinVariable.ViewportIndex] then begin
    Variable.VariableType:=TGUSLType.IntType;
   end else if Builtin=TGUSLBuiltinVariable.PointCoord then begin
    Variable.VariableType:=TGUSLType.Vec(2);
   end else if Builtin=TGUSLBuiltinVariable.FragCoord then begin
    Variable.VariableType:=TGUSLType.Vec(4);
   end else if Builtin in [TGUSLBuiltinVariable.FrontFacing,TGUSLBuiltinVariable.HelperInvocation] then begin
    Variable.VariableType:=TGUSLType.BoolType;
   end else if Builtin in [TGUSLBuiltinVariable.SampleID,TGUSLBuiltinVariable.ViewIndex] then begin
    Variable.VariableType:=TGUSLType.IntType;
   end else if Builtin=TGUSLBuiltinVariable.SamplePosition then begin
    Variable.VariableType:=TGUSLType.Vec(2);
   end else if Builtin in [TGUSLBuiltinVariable.FragDepth,TGUSLBuiltinVariable.PointSize] then begin
    Variable.VariableType:=TGUSLType.FloatType;
   end else begin
    Variable.VariableType:=TGUSLType.UIntType;
   end;

   if Builtin in [TGUSLBuiltinVariable.SampleMaskIn,TGUSLBuiltinVariable.SampleMask] then begin
    ArrayType:=TGUSLType.IntType;
    ArrayType.ArrayLength:=fProgram.EntryPoint.SampleMaskWords;
    Variable.VariableType:=ArrayType;
   end else if Builtin=TGUSLBuiltinVariable.ClipDistance then begin
    ArrayType:=TGUSLType.FloatType;
    ArrayType.ArrayLength:=fProgram.EntryPoint.ClipDistanceCount;
    Variable.VariableType:=ArrayType;
   end else if Builtin=TGUSLBuiltinVariable.CullDistance then begin
    ArrayType:=TGUSLType.FloatType;
    ArrayType.ArrayLength:=fProgram.EntryPoint.CullDistanceCount;
    Variable.VariableType:=ArrayType;
   end else if Builtin in [TGUSLBuiltinVariable.BaryCoord,TGUSLBuiltinVariable.BaryCoordNoPersp] then begin
    Variable.VariableType:=TGUSLType.Vec(3);
   end;
   Variable.Kind:=TGUSLVariableKind.Builtin;
   Variable.ReadOnly:=(not (Builtin in [TGUSLBuiltinVariable.FragDepth,TGUSLBuiltinVariable.PointSize,TGUSLBuiltinVariable.SampleMask])) and
                      ((not (Builtin in [TGUSLBuiltinVariable.ClipDistance,TGUSLBuiltinVariable.CullDistance,TGUSLBuiltinVariable.Layer,TGUSLBuiltinVariable.ViewportIndex])) or
                       (fProgram.EntryPoint.Stage=TGUSLStage.Fragment));
   Variable.Number:=-1;
   Variable.Slot:=Ord(Builtin);
   fProgram.fBuiltins[Builtin]:=Variable;
   fGlobals.Add(Variable);

  end;

  // The main source and the modules it imports, the structs, the buffers and their kin, the constants, the kernel with
  // what it calls, and every other function of the main source that is not generic
  fModule:='';
  if fTarget=TGUSLTarget.GLSL then begin
   AddGLSLState;
  end;
  CheckStructs;
  PrepareParams;
  CheckPrototypes;
  CheckGlobals;
  CheckConstants;
  CheckParamDefaults;
  CheckEntryPoint;

  for Index:=0 to length(fProgram.fModules[0].Functions)-1 do begin
   if (not fProgram.fModules[0].Functions[Index].Generic) and not fProgram.fModules[0].Functions[Index].Prototype then begin
    CheckFunction(fProgram.fModules[0].Functions[Index]);
   end;
  end;

  // Expose only checked functions and instantiated signatures to the writers.
  if assigned(fDiagnostics) then begin
   fDiagnostics.RaiseFirst;
  end;
  SetLength(fProgram.fFunctions,fFunctionCount);
  SetLength(fProgram.fSamplingPairs,fProgram.fSamplingPairCount);
  if fProgram.fEntryPoint.Stage=TGUSLStage.Mesh then begin
   CheckMeshOutputOrder;
  end;

  for Index:=0 to fFunctions.Count-1 do begin
   Declaration:=TGUSLFunction(fFunctions.Objects[Index]);
   Declaration.ResizeInstances(Declaration.InstanceCount);
  end;

  result:=fProgram;
  fProgram:=nil;

 finally
  FreeAndNil(fProgram);
 end;

end;

function GUSLCheck(const aSource:TGUSLUTF8String;const aOptions:TGUSLOptions;const aTarget:TGUSLTarget;
                   const aDiagnostics:TGUSLDiagnostics):TGUSLProgram;
var Checker:TGUSLChecker;
begin
 Checker:=TGUSLChecker.Create(aOptions,aTarget);
 try
  Checker.fDiagnostics:=aDiagnostics;
  result:=Checker.Check(aSource);
 finally
  FreeAndNil(Checker);
 end;
end;

initialization
 MakeBuiltins;
finalization
 Builtins:=nil;
 CountBuiltins:=0;
end.
