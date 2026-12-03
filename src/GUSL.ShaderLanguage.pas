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

unit GUSL.ShaderLanguage;
{$i GUSL.inc}

// Compiles GUSL shaders to SPIR-V, Metal Shading Language or desktop OpenGL GLSL. Each backend supports
// the stages available on its target. Reflection describes the stage interface and pipeline resources.
//  - descriptor kinds, logical sets and bindings, uniform block member offsets and storage buffer element strides;
//  - the push constants, each at its offset in one block, and the size of the block;
//  - the spec constants with their IDs, names, types and values by default, each four bytes in the data of the
//    specialization;
//  - the size of the workgroup, each of its three a number or the ID of a spec constant;
//  - the required extensions and capabilities, the shared memory bounds and the generated OpenGL binding names.
//
//   Compiler:=TGUSLCompiler.Create;
//   Compiler.Version:=TGUSLSPIRVVersion.SPIRV13;
//   Compiler.Capabilities:=[TGUSLCapability.StorageBuffer8Bit];
//   Compiler.ModuleSource:=Library_.Resolve;
//   if Compiler.Compile(Source) then begin
//    ... Compiler.Words, Compiler.Reflection.Bindings ...
//   end else begin
//    ... Compiler.ErrorLine, Compiler.ErrorColumn, Compiler.ErrorMessage ...
//   end;

interface

uses SysUtils,
     Classes,
     Math,
     GUSL.Types,
     GUSL.ShaderLanguage.Lexer,
     GUSL.ShaderLanguage.Types,
     GUSL.ShaderLanguage.Syntax,
     GUSL.ShaderLanguage.Parser,
     GUSL.ShaderLanguage.Checker,
     GUSL.ShaderLanguage.Layout,
     GUSL.ShaderLanguage.GLSL,
     GUSL.ShaderLanguage.MSL,
     GUSL.ShaderLanguage.SPIRV,
     GUSL.ShaderLanguage.SPIRVValidator;

type // How a kernel may use a buffer
     TGUSLAccess=
      (
       ReadWrite,
       ReadOnly,
       WriteOnly
      );

     // Descriptor types exposed by the source language.
     TGUSLBindingKind=
      (
       StorageBuffer,
       AccelerationStructure,
       CombinedImageSampler,
       SampledImage,
       Sampler,
       UniformBuffer,
       StorageImage,
       InputAttachment,
       UniformTexelBuffer,
       StorageTexelBuffer,
       SPIRVResource
      );

     { TGUSLBlockMemberInfo }

     TGUSLBlockMemberInfo=record
      public type TMembers=array of TGUSLBlockMemberInfo;
      public
       Name:TGUSLUTF8String;
       TypeName:TGUSLUTF8String;
       Offset:TGUSLInt32;
       Size:TGUSLInt32;
       ArrayLength:TGUSLInt32;
       ArrayStride:TGUSLInt32;
       ArrayDimensions:TGUSLInt32DynamicArray;
       ArrayStrides:TGUSLInt32DynamicArray;
       MatrixStride:TGUSLInt32;
       RowMajor:boolean;
       Members:TMembers;
     end;

     { TGUSLBufferReferenceInfo }

     // Host layout of one element and the alignment promised for the base device address.
     TGUSLBufferReferenceInfo=record
      Name:TGUSLUTF8String;
      Element:TGUSLBlockMemberInfo;
      ElementStride:TGUSLInt32;
      Alignment:TGUSLInt32;
      ReadOnly:boolean;
     end;

     TGUSLBufferReferenceInfos=array of TGUSLBufferReferenceInfo;

     { TGUSLBindingInfo }

     // Logical descriptor coordinates and the corresponding stage-local backend slots, or -1 for unused slots.
     TGUSLBindingInfo=record
      Kind:TGUSLBindingKind;
      Binding:TGUSLInt32;
      DescriptorSet:TGUSLInt32;
      BufferIndex:TGUSLInt32;
      TextureIndex:TGUSLInt32;
      SamplerIndex:TGUSLInt32;
      DescriptorLength:TGUSLInt32;
      DescriptorDimensions:TGUSLInt32DynamicArray;
      // Argument ID of the runtime tail count inside a Metal storage buffer table element, or -1.
      MSLElementLengthID:TGUSLInt32;
      ArgumentBufferIndex:TGUSLInt32;
      ArgumentID:TGUSLInt32;
      ImageFormat:TGUSLImageFormat;
      InputAttachmentIndex:TGUSLInt32;
      TextureType:TGUSLTextureType;
      BlockLayout:TGUSLBlockLayout;
      Block:TGUSLBlockMemberInfo;
      GLSLBlockName:TGUSLUTF8String;
      GLSLName:TGUSLUTF8String;
      Name:TGUSLUTF8String;
      Access:TGUSLAccess;
      MemoryQualifiers:TGUSLMemoryQualifiers;
      ElementTypeName:TGUSLUTF8String;
      ElementBase:TGUSLBase;
      ElementComponents:TGUSLInt32;
      ElementStride:TGUSLInt32;
     end;

     PGUSLBindingInfo=^TGUSLBindingInfo;

     // Resources in declaration order, independent of their descriptor numbers.
     TGUSLBindingInfos=array of TGUSLBindingInfo;

     // OpenGL atomic counter storage, measured in bytes relative to the bound buffer range.
     TGUSLAtomicCounterInfo=record
      Name:TGUSLUTF8String;
      Binding:TGUSLInt32;
      Offset:TGUSLInt32;
      Count:TGUSLInt32;
     end;
     TGUSLAtomicCounterInfos=array of TGUSLAtomicCounterInfo;

     { TGUSLUniformValueInfo }

     TGUSLUniformValueInfo=record
      Name:TGUSLUTF8String;
      GLSLName:TGUSLUTF8String;
      TypeName:TGUSLUTF8String;
      Location:TGUSLInt32;
     end;
     TGUSLUniformValueInfos=array of TGUSLUniformValueInfo;

     { TGUSLSubroutineInfo }

     TGUSLSubroutineInfo=record
      Name:TGUSLUTF8String;
      GLSLName:TGUSLUTF8String;
      Kind:TGUSLSubroutineKind;
      Types:TGUSLUTF8StringDynamicArray;
      IndexOrLocation:TGUSLInt32;
      Count:TGUSLInt32;
     end;
     TGUSLSubroutineInfos=array of TGUSLSubroutineInfo;

     { TGUSLSamplingPairInfo }

     // Indices into Bindings and the OpenGL sampler uniform to assign to their shared texture unit.
     TGUSLSamplingPairInfo=record
      Texture:TGUSLInt32;
      Sampler:TGUSLInt32;
      GLSLName:TGUSLUTF8String;
      GLSLTableBlock:TGUSLUTF8String;
      GLSLTableStrideName:TGUSLUTF8String;
      property GLSLTableStride:TGUSLUTF8String read GLSLTableStrideName write GLSLTableStrideName;
     end;

     TGUSLSamplingPairInfos=array of TGUSLSamplingPairInfo;

     { TGUSLPushConstantInfo }

     // A push constant: its name, its type, its offset and its bytes
     TGUSLPushConstantInfo=record
      Name:TGUSLUTF8String;
      GLSLName:TGUSLUTF8String;
      TypeName:TGUSLUTF8String;
      Offset:TGUSLInt32;
      Size:TGUSLInt32;
     end;

     TGUSLPushConstantInfos=array of TGUSLPushConstantInfo;

     { TGUSLSpecConstantInfo }

     // A spec constant: its ID, its name, its type, its value by default as an integer (a bool as nought or one), as a
     // float and as the word of the data of the specialization, and the bytes of that data
     TGUSLSpecConstantInfo=record
      ID:TGUSLInt32;
      Name:TGUSLUTF8String;
      GLSLName:TGUSLUTF8String;
      TypeName:TGUSLUTF8String;
      Base:TGUSLBase;
      DefaultInt:TGUSLInt64;
      DefaultFloat:TGUSLDouble;
      DefaultBits:TGUSLUInt32;
      DefaultBits64:TGUSLUInt64;
      Size:TGUSLInt32;
     end;

     PGUSLSpecConstantInfo=^TGUSLSpecConstantInfo;

     TGUSLSpecConstantInfos=array of TGUSLSpecConstantInfo;

     { TGUSLWorkgroupSizeInfo }

     // A size of the workgroup: its number, or the value by default of its spec constant and that one's ID (-1 for a
     // number)
     TGUSLWorkgroupSizeInfo=record
      Value:TGUSLUInt32;
      SpecID:TGUSLInt32;
     end;

     TGUSLWorkgroupSizeInfos=array[0..2] of TGUSLWorkgroupSizeInfo;

     TGUSLDynamicSharedInfo=record
      SpecID:TGUSLInt32;
      ElementStride:TGUSLInt32;
     end;

     TGUSLDynamicSharedInfos=array of TGUSLDynamicSharedInfo;

     // A location occupies one scalar or vector slot. Names are informational when matching stages.
     TGUSLStageVariableInfo=record
      Component:TGUSLInt32;
      ColorIndex:TGUSLInt32;
      InvariantOutput:boolean;
      Name:TGUSLUTF8String;
      GLSLName:TGUSLUTF8String;
      TypeName:TGUSLUTF8String;
      Location:TGUSLInt32;
      Flat:boolean;
      FeedbackBuffer:TGUSLInt32;
      FeedbackOffset:TGUSLInt32;
      FeedbackStride:TGUSLInt32;
      Interpolation:TGUSLInterpolations;
      PerPrimitive:boolean;
     end;
     TGUSLStageVariableInfos=array of TGUSLStageVariableInfo;

     TGUSLRayInterfaceKind=(PayloadOut,PayloadIn,HitAttribute,CallableOut,CallableIn,ShaderRecord);
     TGUSLRayInterfaceInfo=record
      Kind:TGUSLRayInterfaceKind;
      Name:TGUSLUTF8String;
      TypeName:TGUSLUTF8String;
      LayoutSignature:TGUSLUTF8String;
      Size:TGUSLInt32;
     end;
     TGUSLRayInterfaceInfos=array of TGUSLRayInterfaceInfo;

     TGUSLParamInfo=GUSL.ShaderLanguage.Types.TGUSLParamInfo;
     TGUSLParamInfos=GUSL.ShaderLanguage.Types.TGUSLParamInfos;

     { TGUSLReflection }

     // What the host needs to know of a compiled kernel
     TGUSLReflection=class
      private
       fEntryPoint:TGUSLUTF8String;
       fStage:TGUSLStage;
       fTopology:TGUSLTopology;
       fMaxVertices:TGUSLInt32;
       fMaxPrimitives:TGUSLInt32;
       fPayloadSize:TGUSLInt32;
       fPayloadType:TGUSLUTF8String;
       fPayloadSignature:TGUSLUTF8String;
       fRayInterfaces:TGUSLRayInterfaceInfos;
       fInputs:TGUSLStageVariableInfos;
       fOutputs:TGUSLStageVariableInfos;
       fBindings:TGUSLBindingInfos;
       fParams:TGUSLParamInfos;
       fAtomicCounters:TGUSLAtomicCounterInfos;
       fUniformValues:TGUSLUniformValueInfos;
       fSubroutines:TGUSLSubroutineInfos;
       fInvariantPosition:boolean;
       fFragmentDepth:TGUSLFragmentDepth;
       fOriginUpperLeft:boolean;
       fPixelCenterInteger:boolean;
       fFeedbackBuffers:TGUSLFeedbackBuffers;
       fBufferReferences:TGUSLBufferReferenceInfos;
       fSamplingPairs:TGUSLSamplingPairInfos;
       fMSLPushBufferIndex:TGUSLInt32;
       fMSLBufferLengthsIndex:TGUSLInt32;
       fPushConstants:TGUSLPushConstantInfos;
       fPushConstantSize:TGUSLInt32;
       fSpecConstants:TGUSLSpecConstantInfos;
       fWorkgroupSize:TGUSLWorkgroupSizeInfos;
       fCapabilities:TGUSLUInt32DynamicArray;
       fCapabilityNames:TGUSLUTF8StringDynamicArray;
       fExtensions:TGUSLUTF8StringDynamicArray;
       fSharedMemorySize:TGUSLInt64;
       fDynamicShared:TGUSLDynamicSharedInfos;
       function GetWorkgroupSize(const aIndex:TGUSLInt32):TGUSLWorkgroupSizeInfo;
      public
       constructor Create;
       destructor Destroy; override;
       procedure Clear;
       // The index of a buffer, a push constant or a spec constant by its name, -1 for none
       function IndexOfBinding(const aName:TGUSLUTF8String):TGUSLInt32;
       function IndexOfParam(const aName:TGUSLUTF8String):TGUSLInt32;
       function IndexOfPushConstant(const aName:TGUSLUTF8String):TGUSLInt32;
       function IndexOfSpecConstant(const aName:TGUSLUTF8String):TGUSLInt32;
       // The name of the entry point, which is that of the kernel
       property EntryPoint:TGUSLUTF8String read fEntryPoint;
       property Stage:TGUSLStage read fStage;
       property Topology:TGUSLTopology read fTopology;
       property MaxVertices:TGUSLInt32 read fMaxVertices;
       property MaxPrimitives:TGUSLInt32 read fMaxPrimitives;
       property PayloadType:TGUSLUTF8String read fPayloadType;
       property PayloadSize:TGUSLInt32 read fPayloadSize;
       property RayInterfaces:TGUSLRayInterfaceInfos read fRayInterfaces;
       property Inputs:TGUSLStageVariableInfos read fInputs;
       property Outputs:TGUSLStageVariableInfos read fOutputs;
       property Bindings:TGUSLBindingInfos read fBindings;
       property Params:TGUSLParamInfos read fParams;
       property AtomicCounters:TGUSLAtomicCounterInfos read fAtomicCounters;
       property UniformValues:TGUSLUniformValueInfos read fUniformValues;
       property Subroutines:TGUSLSubroutineInfos read fSubroutines;
       property InvariantPosition:boolean read fInvariantPosition;
       property FragmentDepth:TGUSLFragmentDepth read fFragmentDepth;
       property OriginUpperLeft:boolean read fOriginUpperLeft;
       property PixelCenterInteger:boolean read fPixelCenterInteger;
       property FeedbackBuffers:TGUSLFeedbackBuffers read fFeedbackBuffers;
       property BufferReferences:TGUSLBufferReferenceInfos read fBufferReferences;
       property SamplingPairs:TGUSLSamplingPairInfos read fSamplingPairs;
       property MSLPushBufferIndex:TGUSLInt32 read fMSLPushBufferIndex;
       property MSLBufferLengthsIndex:TGUSLInt32 read fMSLBufferLengthsIndex;
       property PushConstants:TGUSLPushConstantInfos read fPushConstants;
       // The bytes of the block of the push constants, a multiple of four
       property PushConstantSize:TGUSLInt32 read fPushConstantSize;
       property SpecConstants:TGUSLSpecConstantInfos read fSpecConstants;
       property WorkgroupSize[const aIndex:TGUSLInt32]:TGUSLWorkgroupSizeInfo read GetWorkgroupSize;
       // The capabilities the SPIR-V declares, by their numbers and their names, and its extensions
       property Capabilities:TGUSLUInt32DynamicArray read fCapabilities;
       property CapabilityNames:TGUSLUTF8StringDynamicArray read fCapabilityNames;
       property Extensions:TGUSLUTF8StringDynamicArray read fExtensions;
       // The bytes of the shared arrays by std430, their lengths from spec constants by default; a driver may need more
       property SharedMemorySize:TGUSLInt64 read fSharedMemorySize;
       // Arrays sized by a function constant, in order of their Metal threadgroup argument indices
       property DynamicShared:TGUSLDynamicSharedInfos read fDynamicShared;
     end;

     { TGUSLLibrary }

     // Modules for import by their names; Resolve is the module source of the options
     TGUSLLibrary=class
      private
       fNames:TStringList;
       fSources:TGUSLUTF8StringDynamicArray;
       fCount:TGUSLInt32;
      public
       constructor Create;
       destructor Destroy; override;
       procedure Clear;
       // A module, or another source for one of that name
       procedure Add(const aName,aSource:TGUSLUTF8String);
       function Resolve(const aName:TGUSLUTF8String;out aSource:TGUSLUTF8String):boolean;
       property Count:TGUSLInt32 read fCount;
     end;

     TGUSLTarget=GUSL.ShaderLanguage.Types.TGUSLTarget;

     { TGUSLCompiler }

     // Compile returns the target code and reflection on success or the first diagnostic on failure.
     // Validate enables the built-in validator for SPIR-V output.
     TGUSLCompiler=class
      private
       fOptions:TGUSLOptions;
       fValidate:boolean;
       fCollectDiagnostics:boolean;
       fDiagnostics:TGUSLDiagnostics;
       fWords:TGUSLWords;
       fMSL:TGUSLUTF8String;
       fGLSL:TGUSLUTF8String;
       fReflection:TGUSLReflection;
       fErrorMessage:TGUSLUTF8String;
       fErrorLine:TGUSLInt32;
       fErrorColumn:TGUSLInt32;
       fErrorModule:TGUSLUTF8String;
       procedure Reflect(const aProgram:TGUSLProgram;const aCapabilities:TGUSLUInt32DynamicArray;const aExtensions:TGUSLUTF8StringDynamicArray);
      public
       constructor Create;
       destructor Destroy; override;
       // True where aSource compiled; else the error says why and where
       function Compile(const aSource:TGUSLUTF8String;const aTarget:TGUSLTarget=TGUSLTarget.SPIRV):boolean;
       property Options:TGUSLOptions read fOptions write fOptions;
       property Version:TGUSLSPIRVVersion read fOptions.Version write fOptions.Version;
       property GLSLVersion:TGUSLGLSLVersion read fOptions.GLSLVersion write fOptions.GLSLVersion;
       property GLSLCompatibility:boolean read fOptions.GLSLCompatibility write fOptions.GLSLCompatibility;
       property MSLArgumentBuffers:boolean read fOptions.MSLArgumentBuffers write fOptions.MSLArgumentBuffers;
       property ParamsAsPushConstants:boolean read fOptions.ParamsAsPushConstants write fOptions.ParamsAsPushConstants;
       property AutoParamPushLimit:TGUSLUInt32 read fOptions.AutoParamPushLimit write fOptions.AutoParamPushLimit;
       property Capabilities:TGUSLCapabilities read fOptions.Capabilities write fOptions.Capabilities;
       property SPIRVCapabilities:TGUSLUInt32DynamicArray read fOptions.SPIRVCapabilities write fOptions.SPIRVCapabilities;
       function EnableSPIRVCapability(const aName:TGUSLUTF8String):boolean;
       property ModuleSource:TGUSLModuleSource read fOptions.ModuleSource write fOptions.ModuleSource;
       property DebugNames:boolean read fOptions.DebugNames write fOptions.DebugNames;
       property OptimizeAST:boolean read fOptions.OptimizeAST write fOptions.OptimizeAST;
       property OptimizeSPIRV:boolean read fOptions.OptimizeSPIRV write fOptions.OptimizeSPIRV;
       property OptimizeSPIRVSSA:boolean read fOptions.OptimizeSPIRVSSA write fOptions.OptimizeSPIRVSSA;
       property CodegenPath:TGUSLCodegenPath read fOptions.CodegenPath write fOptions.CodegenPath;
       property Validate:boolean read fValidate write fValidate;
       // Continues after independent statement errors in the parser and checker.
       property CollectDiagnostics:boolean read fCollectDiagnostics write fCollectDiagnostics;
       property Diagnostics:TGUSLDiagnostics read fDiagnostics;
       property Words:TGUSLWords read fWords;
       property GLSL:TGUSLUTF8String read fGLSL;
       property MSL:TGUSLUTF8String read fMSL;
       property Reflection:TGUSLReflection read fReflection;
       property ErrorMessage:TGUSLUTF8String read fErrorMessage;
       property ErrorLine:TGUSLInt32 read fErrorLine;
       property ErrorColumn:TGUSLInt32 read fErrorColumn;
       // The module of the library the error stands in, empty for the source itself
       property ErrorModule:TGUSLUTF8String read fErrorModule;
     end;

// Whether the task and mesh stages agree on their payload layout.
function GUSLCheckTaskMeshInterface(const aTask,aMesh:TGUSLReflection;out aMessage:string):boolean;

// Whether every fragment input has a matching vertex or mesh output.
function GUSLCheckGraphicsInterface(const aVertex,aFragment:TGUSLReflection;out aMessage:string):boolean;

// The words of SPIR-V as the bytes of a file, little endian
function GUSLWordsToBytes(const aWords:TGUSLWords):TGUSLUInt8DynamicArray;

implementation

uses GUSL.ShaderLanguage.ASTOptimizer,
     GUSL.ShaderLanguage.IR,
     GUSL.ShaderLanguage.IR.Builder,
     GUSL.ShaderLanguage.IR.Module,
     GUSL.ShaderLanguage.IR.Verify,
     GUSL.ShaderLanguage.SPIRVSSA,
     GUSL.ShaderLanguage.SPIRVOptimizer;

function GUSLCheckTaskMeshInterface(const aTask,aMesh:TGUSLReflection;out aMessage:string):boolean;
begin
 result:=false;
 if (((not assigned(aTask)) or not assigned(aMesh)) or (aTask.fStage<>TGUSLStage.Task)) or
    (aMesh.fStage<>TGUSLStage.Mesh) then begin
  aMessage:='Expected a compiled task stage followed by a compiled mesh stage';
 end else if aTask.fPayloadSignature<>aMesh.fPayloadSignature then begin
  aMessage:='Task and mesh payload layouts differ';
 end else begin
  aMessage:='';
  result:=true;
 end;
end;

function GUSLCheckGraphicsInterface(const aVertex,aFragment:TGUSLReflection;out aMessage:string):boolean;
var Input,Output:TGUSLStageVariableInfo;
    Found:boolean;
begin
 result:=false;
 if (((not assigned(aVertex)) or not assigned(aFragment)) or
     not (aVertex.fStage in [TGUSLStage.Vertex,TGUSLStage.Mesh])) or (aFragment.fStage<>TGUSLStage.Fragment) then begin
  aMessage:='Expected a compiled vertex or mesh stage followed by a compiled fragment stage';
  exit;
 end;

 // Locations link the stages even when they use different names for the same varying.
 for Input in aFragment.fInputs do begin
  Found:=false;
  for Output in aVertex.fOutputs do begin
   if (Input.Location=Output.Location) and (max(0,Input.Component)=max(0,Output.Component)) then begin
    if Input.TypeName<>Output.TypeName then begin
     aMessage:=Format('Location %d: stage output "%s" is %s, fragment input "%s" is %s',
                      [Input.Location,String(Output.Name),String(Output.TypeName),String(Input.Name),String(Input.TypeName)]);
     exit;
    end;
    if Input.PerPrimitive<>Output.PerPrimitive then begin
     aMessage:=Format('Location %d: different per-vertex and per-primitive interfaces',[Input.Location]);
     exit;
    end;
    if (Input.Flat<>Output.Flat) or
       ((TGUSLInterpolation.NoPerspective in Input.Interpolation)<>(TGUSLInterpolation.NoPerspective in Output.Interpolation)) then begin
     aMessage:=Format('Location %d: stage output "%s" and fragment input "%s" use different interpolation',
                      [Input.Location,String(Output.Name),String(Input.Name)]);
     exit;
    end;
    Found:=true;
    break;
   end;
  end;
  if not Found then begin
   aMessage:=Format('Location %d: fragment input "%s" has no matching output',[Input.Location,String(Input.Name)]);
   exit;
  end;
 end;
 aMessage:='';
 result:=true;
end;

// Serialize SPIR-V words into a byte array.
function GUSLWordsToBytes(const aWords:TGUSLWords):TGUSLUInt8DynamicArray;
var Index:TGUSLInt32;
    Word:TGUSLUInt32;
begin

 result:=nil;
 SetLength(result,length(aWords)*4);

 for Index:=0 to length(aWords)-1 do begin
  Word:=aWords[Index];
  result[(Index*4)+0]:=TGUSLUInt8(Word and $ff);
  result[(Index*4)+1]:=TGUSLUInt8((Word shr 8) and $ff);
  result[(Index*4)+2]:=TGUSLUInt8((Word shr 16) and $ff);
  result[(Index*4)+3]:=TGUSLUInt8((Word shr 24) and $ff);
 end;

end;

{ TGUSLReflection }

constructor TGUSLReflection.Create;
begin
 inherited Create;
 Clear;
end;

destructor TGUSLReflection.Destroy;
begin
 Clear;
 inherited Destroy;
end;

// Restores the empty stage reflection and the default workgroup dimensions.
procedure TGUSLReflection.Clear;
var Index:TGUSLInt32;
begin

 fEntryPoint:='';
 fStage:=TGUSLStage.None;
 fTopology:=TGUSLTopology.Points;
 fMaxVertices:=0;
 fMaxPrimitives:=0;
 fPayloadType:='';
 fPayloadSignature:='';
 fPayloadSize:=0;
 fInputs:=nil;
 fOutputs:=nil;
 fBindings:=nil;
 fParams:=nil;
 fAtomicCounters:=nil;
 fUniformValues:=nil;
 fSubroutines:=nil;
 fInvariantPosition:=false;
 fFragmentDepth:=TGUSLFragmentDepth.Default_;
 fOriginUpperLeft:=false;
 fPixelCenterInteger:=false;
 fFeedbackBuffers:=nil;
 fBufferReferences:=nil;
 fSamplingPairs:=nil;
 fMSLPushBufferIndex:=-1;
 fMSLBufferLengthsIndex:=-1;
 fRayInterfaces:=nil;
 fPushConstants:=nil;
 fPushConstantSize:=0;
 fSpecConstants:=nil;

 for Index:=0 to 2 do begin
  fWorkgroupSize[Index].Value:=1;
  fWorkgroupSize[Index].SpecID:=-1;
 end;

 fCapabilities:=nil;
 fCapabilityNames:=nil;
 fExtensions:=nil;
 fSharedMemorySize:=0;
 fDynamicShared:=nil;

end;

function TGUSLReflection.GetWorkgroupSize(const aIndex:TGUSLInt32):TGUSLWorkgroupSizeInfo;
begin
 result:=fWorkgroupSize[aIndex];
end;

function TGUSLCompiler.EnableSPIRVCapability(const aName:TGUSLUTF8String):boolean;
begin
 result:=GUSLEnableSPIRVCapability(fOptions,aName);
end;

function TGUSLReflection.IndexOfBinding(const aName:TGUSLUTF8String):TGUSLInt32;
var Index:TGUSLInt32;
begin
 for Index:=0 to length(fBindings)-1 do begin
  if fBindings[Index].Name=aName then begin
   result:=Index;
   exit;
  end;
 end;
 result:=-1;
end;

function TGUSLReflection.IndexOfParam(const aName:TGUSLUTF8String):TGUSLInt32;
var Index:TGUSLInt32;
begin
 for Index:=0 to length(fParams)-1 do begin
  if fParams[Index].Name=aName then begin
   result:=Index;
   exit;
  end;
 end;
 result:=-1;
end;

function TGUSLReflection.IndexOfPushConstant(const aName:TGUSLUTF8String):TGUSLInt32;
var Index:TGUSLInt32;
begin
 for Index:=0 to length(fPushConstants)-1 do begin
  if fPushConstants[Index].Name=aName then begin
   result:=Index;
   exit;
  end;
 end;
 result:=-1;
end;

function TGUSLReflection.IndexOfSpecConstant(const aName:TGUSLUTF8String):TGUSLInt32;
var Index:TGUSLInt32;
begin
 for Index:=0 to length(fSpecConstants)-1 do begin
  if fSpecConstants[Index].Name=aName then begin
   result:=Index;
   exit;
  end;
 end;
 result:=-1;
end;

{ TGUSLLibrary }

constructor TGUSLLibrary.Create;
begin
 inherited Create;
 fNames:=TStringList.Create;
 fNames.CaseSensitive:=true;
 fNames.Sorted:=true;
 fSources:=nil;
 fCount:=0;
end;

destructor TGUSLLibrary.Destroy;
begin
 FreeAndNil(fNames);
 fSources:=nil;
 inherited Destroy;
end;

procedure TGUSLLibrary.Clear;
begin
 fNames.Clear;
 fSources:=nil;
 fCount:=0;
end;

// Adds a source module or replaces the source previously registered under its name.
procedure TGUSLLibrary.Add(const aName,aSource:TGUSLUTF8String);
var Index:TGUSLInt32;
begin

 Index:=fNames.IndexOf(String(aName));

 if Index>=0 then begin
  fSources[TGUSLPtrInt(fNames.Objects[Index])]:=aSource;
 end else begin

  if length(fSources)<=fCount then begin
   SetLength(fSources,(fCount*2)+8);
  end;

  fSources[fCount]:=aSource;
  fNames.AddObject(String(aName),TObject(TGUSLPtrInt(fCount)));
  inc(fCount);

 end;

end;

function TGUSLLibrary.Resolve(const aName:TGUSLUTF8String;out aSource:TGUSLUTF8String):boolean;
var Index:TGUSLInt32;
begin
 Index:=fNames.IndexOf(String(aName));
 result:=Index>=0;
 if result then begin
  aSource:=fSources[TGUSLPtrInt(fNames.Objects[Index])];
 end else begin
  aSource:='';
 end;
end;

{ TGUSLCompiler }

constructor TGUSLCompiler.Create;
begin
 inherited Create;
 fOptions:=TGUSLOptions.Default;
 fValidate:=true;
 fWords:=nil;
 fReflection:=TGUSLReflection.Create;
 fDiagnostics:=TGUSLDiagnostics.Create;
 fErrorMessage:='';
 fErrorLine:=0;
 fErrorColumn:=0;
 fErrorModule:='';
end;

destructor TGUSLCompiler.Destroy;
begin
 FreeAndNil(fDiagnostics);
 FreeAndNil(fReflection);
 fWords:=nil;
 inherited Destroy;
end;

// What the host needs to know of the checked program and the SPIR-V written of it
procedure TGUSLCompiler.Reflect(const aProgram:TGUSLProgram;const aCapabilities:TGUSLUInt32DynamicArray;const aExtensions:TGUSLUTF8StringDynamicArray);
var Index,Count:TGUSLInt32;
    ShaderFunction:TGUSLFunction;
    Variable:TGUSLVariable;
    Binding:PGUSLBindingInfo;
    Spec:PGUSLSpecConstantInfo;
    InputCount,OutputCount:TGUSLInt32;
    Info:TGUSLStageVariableInfo;
    RayInfo:TGUSLRayInterfaceInfo;
    Decoration:TGUSLSPIRVSpecifier;
    Module:TGUSLModule;
    Reference:TGUSLBufferReferenceDeclaration;

 procedure DescribeBlock(var aInfo:TGUSLBlockMemberInfo;const aType:TGUSLType;const aLayout:TGUSLBlockLayout);
 var MemberIndex,Dimension:TGUSLInt32;
     Element:TGUSLType;
 begin
  aInfo.TypeName:=aType.Name;
  aInfo.Size:=GUSLBlockSize(aType,aLayout);
  if aLayout in [TGUSLBlockLayout.Shared_,TGUSLBlockLayout.Packed_] then begin
   aInfo.Offset:=-1;
   aInfo.Size:=-1;
  end;
  aInfo.ArrayLength:=aType.ArrayLength;
  if aType.ArrayLength<>0 then begin
   Element:=aType;
   SetLength(aInfo.ArrayDimensions,length(Element.InnerLengths)+1);
   SetLength(aInfo.ArrayStrides,length(aInfo.ArrayDimensions));
   for Dimension:=0 to length(aInfo.ArrayDimensions)-1 do begin
    aInfo.ArrayDimensions[Dimension]:=Element.ArrayLength;
    Element:=Element.ElementType;
    aInfo.ArrayStrides[Dimension]:=GUSLBlockStride(Element,aLayout);
    if aInfo.Size<0 then begin
     aInfo.ArrayStrides[Dimension]:=-1;
    end;
   end;
   aInfo.ArrayStride:=aInfo.ArrayStrides[0];
  end;
  if aType.Matrix then begin
   aInfo.RowMajor:=aType.RowMajorStorage;
   aInfo.MatrixStride:=GUSLBlockStride(aType.StorageVector,aLayout);
   if aInfo.Size<0 then begin
    aInfo.MatrixStride:=-1;
   end;
  end else if aType.IsStruct then begin
   SetLength(aInfo.Members,aType.Struct.Count);
   for MemberIndex:=0 to aType.Struct.Count-1 do begin
    aInfo.Members[MemberIndex].Name:=aType.Struct[MemberIndex]^.Name;
    aInfo.Members[MemberIndex].Offset:=GUSLBlockOffset(aType,MemberIndex,aLayout);
    DescribeBlock(aInfo.Members[MemberIndex],aType.StorageMemberType(MemberIndex),aLayout);
   end;
  end;
 end;

 function PayloadSignature(const aType:TGUSLType):TGUSLUTF8String;
 var Index:TGUSLInt32;
 begin
  if aType.ArrayLength>0 then begin
   result:='['+IntToStr(aType.ArrayLength)+']'+PayloadSignature(aType.ElementType);
  end else if aType.IsStruct then begin
   result:='{';
   for Index:=0 to aType.Struct.Count-1 do begin
    result:=result+PayloadSignature(aType.Struct[Index]^.MemberType)+';';
   end;
   result:=result+'}';
  end else begin
   result:=aType.Name;
  end;
 end;
begin

 fReflection.Clear;
 fReflection.fEntryPoint:=aProgram.EntryPoint.Name;
 fReflection.fStage:=aProgram.EntryPoint.Stage;
 fReflection.fMSLBufferLengthsIndex:=aProgram.MSLBufferLengthsIndex;
 fReflection.fTopology:=aProgram.EntryPoint.Topology;
 fReflection.fMaxVertices:=aProgram.EntryPoint.MaxVertices;
 fReflection.fMaxPrimitives:=aProgram.EntryPoint.MaxPrimitives;
 if assigned(aProgram.Payload) then begin
  fReflection.fPayloadType:=aProgram.Payload.VariableType.Name;
  fReflection.fPayloadSize:=GUSLSize(aProgram.Payload.VariableType);
  fReflection.fPayloadSignature:=PayloadSignature(aProgram.Payload.VariableType);
 end;

 InputCount:=0;
 OutputCount:=0;
 SetLength(fReflection.fInputs,length(aProgram.StageVariables));
 SetLength(fReflection.fOutputs,length(aProgram.StageVariables));
 for Variable in aProgram.StageVariables do begin
  if Variable.MeshBuiltin then begin
   continue;
  end;
  Info.PerPrimitive:=Variable.PerPrimitive;
  Info.Name:=Variable.Name;
  if fGLSL<>'' then begin
   Info.GLSLName:=GUSLGLSLInterfaceName(aProgram.EntryPoint.Stage,Variable);
  end;
  Info.TypeName:=Variable.VariableType.Name;
  Info.Location:=Variable.Location;
  Info.FeedbackBuffer:=Variable.FeedbackBuffer;
  Info.FeedbackOffset:=Variable.FeedbackOffset;
  Info.FeedbackStride:=Variable.FeedbackStride;
  Info.Flat:=Variable.Flat;
  Info.Component:=Variable.LocationComponent;
  Info.ColorIndex:=Variable.ColorIndex;
  Info.InvariantOutput:=Variable.InvariantOutput;
  Info.Interpolation:=Variable.Interpolation;
  if Variable.Kind=TGUSLVariableKind.Input then begin
   fReflection.fInputs[InputCount]:=Info;
   inc(InputCount);
  end else begin
   fReflection.fOutputs[OutputCount]:=Info;
   inc(OutputCount);
  end;
 end;
 SetLength(fReflection.fInputs,InputCount);
 SetLength(fReflection.fOutputs,OutputCount);

 fReflection.fFeedbackBuffers:=copy(aProgram.FeedbackBuffers);
 fReflection.fInvariantPosition:=aProgram.InvariantPosition;
 fReflection.fFragmentDepth:=aProgram.EntryPoint.FragmentDepth;
 fReflection.fOriginUpperLeft:=(aProgram.EntryPoint.Stage=TGUSLStage.Fragment) and
                               ((fGLSL='') or aProgram.EntryPoint.OriginUpperLeft);
 fReflection.fPixelCenterInteger:=aProgram.EntryPoint.PixelCenterInteger;
 Count:=0;
 SetLength(fReflection.fSubroutines,length(aProgram.Functions));
 for ShaderFunction in aProgram.Functions do begin
  if ShaderFunction.SubroutineKind<>TGUSLSubroutineKind.None then begin
   fReflection.fSubroutines[Count].Name:=ShaderFunction.Name;
   fReflection.fSubroutines[Count].GLSLName:=ShaderFunction.EmitName;
   fReflection.fSubroutines[Count].Kind:=ShaderFunction.SubroutineKind;
   fReflection.fSubroutines[Count].IndexOrLocation:=ShaderFunction.SubroutineLocation;
   fReflection.fSubroutines[Count].Count:=max(1,ShaderFunction.SubroutineCount);
   SetLength(fReflection.fSubroutines[Count].Types,length(ShaderFunction.SubroutineTypes));
   for Index:=0 to length(ShaderFunction.SubroutineTypes)-1 do begin
    fReflection.fSubroutines[Count].Types[Index]:=ShaderFunction.SubroutineTypes[Index].Name;
   end;
   inc(Count);
  end;
 end;
 SetLength(fReflection.fSubroutines,Count);
 SetLength(fReflection.fUniformValues,length(aProgram.UniformValues));
 for Index:=0 to length(aProgram.UniformValues)-1 do begin
  Variable:=aProgram.UniformValues[Index];
  fReflection.fUniformValues[Index].Name:=Variable.Name;
  fReflection.fUniformValues[Index].GLSLName:='gusl_uniform_'+Variable.Name;
  fReflection.fUniformValues[Index].TypeName:=Variable.VariableType.Name;
  fReflection.fUniformValues[Index].Location:=Variable.Location;
 end;
 SetLength(fReflection.fAtomicCounters,length(aProgram.AtomicCounters));
 for Index:=0 to length(aProgram.AtomicCounters)-1 do begin
  Variable:=aProgram.AtomicCounters[Index];
  fReflection.fAtomicCounters[Index].Name:=Variable.Name;
  fReflection.fAtomicCounters[Index].Binding:=Variable.BufferIndex;
  fReflection.fAtomicCounters[Index].Offset:=Variable.CounterOffset;
  if Variable.DescriptorLength>0 then begin
   fReflection.fAtomicCounters[Index].Count:=Variable.DescriptorLength;
  end else begin
   fReflection.fAtomicCounters[Index].Count:=1;
  end;
 end;

 // Pipeline interfaces are independent of descriptor bindings.
 SetLength(fReflection.fRayInterfaces,length(aProgram.RayGlobals));
 Count:=0;
 for Variable in aProgram.RayGlobals do begin
  case Variable.Kind of
   TGUSLVariableKind.RayPayloadOut:begin
    RayInfo.Kind:=TGUSLRayInterfaceKind.PayloadOut;
   end;
   TGUSLVariableKind.RayPayloadIn:begin
    RayInfo.Kind:=TGUSLRayInterfaceKind.PayloadIn;
   end;
   TGUSLVariableKind.HitAttribute:begin
    RayInfo.Kind:=TGUSLRayInterfaceKind.HitAttribute;
   end;
   TGUSLVariableKind.CallableOut:begin
    RayInfo.Kind:=TGUSLRayInterfaceKind.CallableOut;
   end;
   TGUSLVariableKind.CallableIn:begin
    RayInfo.Kind:=TGUSLRayInterfaceKind.CallableIn;
   end;
   TGUSLVariableKind.ShaderRecord:begin
    RayInfo.Kind:=TGUSLRayInterfaceKind.ShaderRecord;
   end;
   else begin
    continue;
   end;
  end;
  RayInfo.Name:=Variable.Name;
  RayInfo.TypeName:=Variable.VariableType.Name;
  RayInfo.Size:=GUSLSize(Variable.VariableType);
  RayInfo.LayoutSignature:=PayloadSignature(Variable.VariableType);
  fReflection.fRayInterfaces[Count]:=RayInfo;
  inc(Count);
 end;
 SetLength(fReflection.fRayInterfaces,Count);

 // Copy the reference layouts before releasing the program arena.
 Count:=0;
 for Module in aProgram.Modules do begin
  inc(Count,length(Module.References));
 end;
 SetLength(fReflection.fBufferReferences,Count);
 Index:=0;
 for Module in aProgram.Modules do begin
  for Reference in Module.References do begin
   fReflection.fBufferReferences[Index].Name:=Reference.Description^.Name;
   fReflection.fBufferReferences[Index].Alignment:=Reference.Description^.Alignment;
   fReflection.fBufferReferences[Index].ReadOnly:=Reference.Description^.ReadOnly;
   fReflection.fBufferReferences[Index].ElementStride:=GUSLArrayStride(Reference.Description^.ElementType);
   DescribeBlock(fReflection.fBufferReferences[Index].Element,Reference.Description^.ElementType,TGUSLBlockLayout.STD430);
   inc(Index);
  end;
 end;

 // Each backend can bind the same logical resource using its own index space.
 SetLength(fReflection.fBindings,aProgram.BindingCount);
 for Variable in aProgram.Descriptors do begin
  Binding:=@fReflection.fBindings[Variable.Binding];
  Binding^.Binding:=Variable.DescriptorBinding;
  Binding^.DescriptorSet:=Variable.DescriptorSet;
  Binding^.BufferIndex:=Variable.BufferIndex;
  Binding^.TextureIndex:=Variable.TextureIndex;
  Binding^.SamplerIndex:=Variable.SamplerIndex;
  Binding^.DescriptorLength:=Variable.DescriptorLength;
  Binding^.DescriptorDimensions:=Variable.DescriptorDimensions;
  if (Variable.DescriptorLength<>0) and (length(Binding^.DescriptorDimensions)=0) then begin
   SetLength(Binding^.DescriptorDimensions,1);
   Binding^.DescriptorDimensions[0]:=Variable.DescriptorLength;
  end;
  if Variable.UsesElementLength then begin
   Binding^.MSLElementLengthID:=1;
  end else begin
   Binding^.MSLElementLengthID:=-1;
  end;
  Binding^.TextureType:=Variable.TextureType;
  Binding^.InputAttachmentIndex:=-1;
  Binding^.ArgumentBufferIndex:=-1;
  Binding^.ArgumentID:=-1;
  if aProgram.UsesArgumentBuffers then begin
   Binding^.ArgumentBufferIndex:=Variable.ArgumentBuffer;
   Binding^.ArgumentID:=Variable.ArgumentID;
  end;
  Binding^.Name:=Variable.Name;
  Binding^.Access:=TGUSLAccess.ReadOnly;
  Binding^.MemoryQualifiers:=Variable.MemoryQualifiers;
  case Variable.Kind of
   TGUSLVariableKind.SPIRVGlobal:begin
    Binding^.Kind:=TGUSLBindingKind.SPIRVResource;
    Binding^.ElementTypeName:=Variable.VariableType.WithoutArrays.Name;
    Binding^.DescriptorDimensions:=copy(Variable.InnerLengths);
    if length(Variable.InnerLengths)>0 then begin
     Binding^.DescriptorLength:=1;
     for Count in Variable.InnerLengths do begin
      if Binding^.DescriptorLength>(high(TGUSLInt32) div Count) then begin
       raise EGUSLError.CreateAt(Variable.Position,'Descriptor array exceeds the supported range',Variable.Module);
      end;
      Binding^.DescriptorLength:=Binding^.DescriptorLength*Count;
     end;
    end;
    Binding^.Access:=TGUSLAccess.ReadWrite;
    for Decoration in Variable.SPIRVDecorations do begin
     if Decoration.Name='NonWritable' then begin
      Binding^.Access:=TGUSLAccess.ReadOnly;
     end else if Decoration.Name='NonReadable' then begin
      Binding^.Access:=TGUSLAccess.WriteOnly;
     end;
    end;
   end;
   TGUSLVariableKind.UniformBuffer:begin
    Binding^.Kind:=TGUSLBindingKind.UniformBuffer;
    Binding^.GLSLBlockName:=GUSLGLSLBlockName(aProgram.EntryPoint.Stage,Variable);
    Binding^.BlockLayout:=Variable.BlockLayout;
    Binding^.Block.Name:=Variable.Name;
    DescribeBlock(Binding^.Block,Variable.VariableType,Variable.BlockLayout);
    Binding^.ElementTypeName:=Variable.VariableType.Name;
    Binding^.ElementBase:=Variable.VariableType.Base;
   end;
   TGUSLVariableKind.StorageImage:begin
    Binding^.Kind:=TGUSLBindingKind.StorageImage;
    if Variable.TextureType.Shape=TGUSLTextureShape.TextureBuffer then begin
     Binding^.Kind:=TGUSLBindingKind.StorageTexelBuffer;
    end;
    Binding^.ImageFormat:=Variable.ImageFormat;
    Binding^.TextureType.Base:=Variable.VariableType.Base;
    Binding^.GLSLName:=GUSLGLSLBlockName(aProgram.EntryPoint.Stage,Variable)+'_value';
    Binding^.ElementTypeName:=Variable.VariableType.Name;
    Binding^.ElementBase:=Variable.VariableType.Base;
    Binding^.ElementComponents:=4;
    if Variable.WriteOnly then begin
     Binding^.Access:=TGUSLAccess.WriteOnly;
    end else if not Variable.ReadOnly then begin
     Binding^.Access:=TGUSLAccess.ReadWrite;
    end;
   end;
   TGUSLVariableKind.Buffer:begin
    Binding^.Kind:=TGUSLBindingKind.StorageBuffer;
    Binding^.BlockLayout:=Variable.BlockLayout;
    Binding^.Block.Name:=Variable.Name;
    DescribeBlock(Binding^.Block,Variable.VariableType,Binding^.BlockLayout);
    Binding^.GLSLBlockName:=GUSLGLSLBlockName(aProgram.EntryPoint.Stage,Variable);
    if Variable.WriteOnly then begin
     Binding^.Access:=TGUSLAccess.WriteOnly;
    end else if not Variable.ReadOnly then begin
     Binding^.Access:=TGUSLAccess.ReadWrite;
    end;
    Binding^.ElementTypeName:=Variable.VariableType.Name;
    Binding^.ElementBase:=Variable.VariableType.Base;
    Binding^.ElementComponents:=Max(1,Variable.VariableType.Components);
    if Variable.DirectBlock then begin
     Binding^.ElementStride:=0;
    end else if Binding^.Block.Size<0 then begin
     Binding^.ElementStride:=-1;
    end else begin
     Binding^.ElementStride:=GUSLBlockStride(Variable.VariableType,Variable.BlockLayout);
    end;
   end;
   TGUSLVariableKind.AccelerationStructure:begin
    Binding^.Kind:=TGUSLBindingKind.AccelerationStructure;
    Binding^.ElementBase:=TGUSLBase.AccelerationStructure;
    Binding^.ElementTypeName:=Variable.VariableType.Name;
   end;
   TGUSLVariableKind.SampledImage,TGUSLVariableKind.Texture:begin
    if Variable.TextureType.IsAttachment then begin
     Binding^.Kind:=TGUSLBindingKind.InputAttachment;
     Binding^.InputAttachmentIndex:=Variable.InputAttachmentIndex;
    end else if Variable.TextureType.Shape=TGUSLTextureShape.TextureBuffer then begin
     Binding^.Kind:=TGUSLBindingKind.UniformTexelBuffer;
    end else if Variable.Kind=TGUSLVariableKind.SampledImage then begin
     Binding^.Kind:=TGUSLBindingKind.CombinedImageSampler;
    end else begin
     Binding^.Kind:=TGUSLBindingKind.SampledImage;
    end;
    Binding^.ElementBase:=Variable.TextureType.Base;
    if Variable.TextureType.Shadow then begin
     Binding^.ElementComponents:=1;
    end else begin
     Binding^.ElementComponents:=4;
    end;
    Binding^.ElementTypeName:=TGUSLType.Make(Binding^.ElementBase,Binding^.ElementComponents).Name;
   end;
   TGUSLVariableKind.Sampler:begin
    Binding^.Kind:=TGUSLBindingKind.Sampler;
   end;
   else begin
   end;
  end;
 end;

 fReflection.fParams:=copy(aProgram.Params);
 for Index:=0 to length(fReflection.fParams)-1 do begin
  if assigned(aProgram.ParamBlock) then begin
   Binding:=@fReflection.fBindings[aProgram.ParamBlock.Binding];
   fReflection.fParams[Index].BindingIndex:=aProgram.ParamBlock.Binding;
   fReflection.fParams[Index].Offset:=Binding^.Block.Members[Index].Offset;
  end else begin
   fReflection.fParams[Index].Offset:=aProgram.PushOffsets[fReflection.fParams[Index].PushConstantIndex];
  end;
 end;

 SetLength(fReflection.fSamplingPairs,length(aProgram.SamplingPairs));
 for Index:=0 to length(aProgram.SamplingPairs)-1 do begin
  fReflection.fSamplingPairs[Index].Texture:=aProgram.SamplingPairs[Index].Texture.Binding;
  fReflection.fSamplingPairs[Index].Sampler:=aProgram.SamplingPairs[Index].Sampler.Binding;
  if aProgram.SamplingPairs[Index].Sampler.Kind=TGUSLVariableKind.Texture then begin
   fReflection.fSamplingPairs[Index].Sampler:=-1;
  end;
  fReflection.fSamplingPairs[Index].GLSLName:=GUSLGLSLSamplerName(aProgram.EntryPoint.Stage,Index);
  if (aProgram.SamplingPairs[Index].Texture.DescriptorLength<>0) or (aProgram.SamplingPairs[Index].Sampler.DescriptorLength<>0) then begin
   fReflection.fSamplingPairs[Index].GLSLTableBlock:=fReflection.fSamplingPairs[Index].GLSLName+'_table';
   if (aProgram.SamplingPairs[Index].Texture<>aProgram.SamplingPairs[Index].Sampler) and
      (aProgram.SamplingPairs[Index].Texture.DescriptorLength<>0) and (aProgram.SamplingPairs[Index].Sampler.DescriptorLength<>0) then begin
    fReflection.fSamplingPairs[Index].GLSLTableStrideName:=fReflection.fSamplingPairs[Index].GLSLName+'_stride';
   end;
  end;
 end;
 if length(aProgram.PushConstants)>0 then begin
  if aProgram.UsesArgumentBuffers then begin
   fReflection.fMSLPushBufferIndex:=aProgram.ArgumentBufferCount;
  end else begin
   fReflection.fMSLPushBufferIndex:=aProgram.BufferBindingCount;
  end;
 end;

 // The push constants at their offsets
 SetLength(fReflection.fPushConstants,length(aProgram.PushConstants));

 for Index:=0 to length(aProgram.PushConstants)-1 do begin
  Variable:=aProgram.PushConstants[Index];
  fReflection.fPushConstants[Index].Name:=Variable.Name;
  if fGLSL<>'' then begin
   fReflection.fPushConstants[Index].GLSLName:=GUSLGLSLPushName(aProgram.EntryPoint.Stage,Variable);
  end;
  fReflection.fPushConstants[Index].TypeName:=Variable.VariableType.Name;
  fReflection.fPushConstants[Index].Offset:=aProgram.PushOffsets[Index];
  fReflection.fPushConstants[Index].Size:=GUSLSize(Variable.VariableType);
 end;

 fReflection.fPushConstantSize:=aProgram.PushSize;

 // The spec constants by their IDs, each four bytes
 SetLength(fReflection.fSpecConstants,length(aProgram.Specs));

 for Index:=0 to length(aProgram.Specs)-1 do begin

  Variable:=aProgram.Specs[Index];
  Spec:=@fReflection.fSpecConstants[Index];
  Spec^.ID:=Variable.Slot;
  Spec^.Name:=Variable.Name;
  if fGLSL<>'' then begin
   Spec^.GLSLName:=GUSLGLSLSpecName(Variable);
  end;
  Spec^.TypeName:=Variable.VariableType.Name;
  Spec^.Base:=Variable.VariableType.Base;
  Spec^.Size:=Max(4,Variable.VariableType.ScalarBytes);
  Spec^.DefaultBits64:=Variable.SpecializationBits;
  Spec^.DefaultBits:=TGUSLUInt32(Spec^.DefaultBits64);

  if Variable.VariableType.Base in [TGUSLBase.Float,TGUSLBase.Double_] then begin
   Spec^.DefaultFloat:=Variable.SpecFloat;
   if (Variable.SpecFloat>=-9223372036854775808.0) and (Variable.SpecFloat<9223372036854775808.0) then begin
    Spec^.DefaultInt:=Trunc(Variable.SpecFloat);
   end;
  end else begin
   Spec^.DefaultInt:=Variable.SpecInt;
   Spec^.DefaultFloat:=Variable.SpecInt;
  end;

 end;

 // The size of the workgroup
 for Index:=0 to 2 do begin

  fReflection.fWorkgroupSize[Index].Value:=TGUSLUInt32(aProgram.Kernel.KernelSizes[Index].Value);

  if assigned(aProgram.Kernel.KernelSizes[Index].Spec) then begin
   fReflection.fWorkgroupSize[Index].SpecID:=aProgram.Kernel.KernelSizes[Index].Spec.Slot;
  end else begin
   fReflection.fWorkgroupSize[Index].SpecID:=-1;
  end;

 end;

 // The capabilities and the extensions, the bytes of the shared arrays
 fReflection.fCapabilities:=Copy(aCapabilities,0,length(aCapabilities));
 SetLength(fReflection.fCapabilityNames,length(aCapabilities));

 for Index:=0 to length(aCapabilities)-1 do begin
  fReflection.fCapabilityNames[Index]:=GUSLSPIRVCapabilityName(aCapabilities[Index]);
 end;

 fReflection.fExtensions:=Copy(aExtensions,0,length(aExtensions));
 fReflection.fSharedMemorySize:=0;
 if (fGLSL<>'') and (aProgram.EntryPoint.Stage=TGUSLStage.Mesh) then begin
  // The NV mesh stage gathers workgroup outputs before it writes the final vertex and primitive arrays.
  fReflection.fSharedMemorySize:=8;
  for Variable in aProgram.StageRoots do begin
   if Variable.PerPrimitive then begin
    Count:=aProgram.EntryPoint.MaxPrimitives;
   end else begin
    Count:=aProgram.EntryPoint.MaxVertices;
   end;
   inc(fReflection.fSharedMemorySize,TGUSLInt64(Count)*GUSLArrayStride(Variable.VariableType));
  end;
 end;
 SetLength(fReflection.fDynamicShared,length(aProgram.Shareds));
 Count:=0;

 for Index:=0 to length(aProgram.Shareds)-1 do begin

  Variable:=aProgram.Shareds[Index];
  inc(fReflection.fSharedMemorySize,TGUSLInt64(GUSLArrayStride(Variable.VariableType))*Variable.ArrayLength);

  if assigned(Variable.ArraySpec) then begin
   fReflection.fDynamicShared[Count].SpecID:=Variable.ArraySpec.Slot;
   fReflection.fDynamicShared[Count].ElementStride:=GUSLArrayStride(Variable.VariableType);
   inc(Count);
  end;

 end;

 SetLength(fReflection.fDynamicShared,Count);

end;

// Compile the shader source and retain the first compilation diagnostic.
function TGUSLCompiler.Compile(const aSource:TGUSLUTF8String;const aTarget:TGUSLTarget):boolean;
var Program_:TGUSLProgram;
    IR:TGUSLIRFunction;
    IRModule:TGUSLIRModule;
    Issues:TGUSLDiagnostics;
    First:TGUSLDiagnostic;
    Capabilities_:TGUSLUInt32DynamicArray;
    Extensions_:TGUSLUTF8StringDynamicArray;
    Message_:string;
begin

 result:=false;
 fWords:=nil;
 fMSL:='';
 fGLSL:='';
 fReflection.Clear;
 fDiagnostics.Clear;
 fErrorMessage:='';
 fErrorLine:=0;
 fErrorColumn:=0;
 fErrorModule:='';

 try

  Issues:=nil;
  if fCollectDiagnostics then begin
   Issues:=fDiagnostics;
  end;
  Program_:=GUSLCheck(aSource,fOptions,aTarget,Issues);
  IR:=nil;
  IRModule:=nil;
  try
   if fOptions.OptimizeAST then begin
    GUSLOptimizeAST(Program_);
   end;
   if fOptions.CodegenPath=TGUSLCodegenPath.SSA then begin
    IR:=GUSLBuildNumericKernel(Program_);
    if assigned(IR) then begin
     GUSLVerifyIR(IR);
    end else begin
     IRModule:=TGUSLIRModule.Create(Program_);
     IRModule.PrepareGlobals;
    end;
   end;

   if aTarget=TGUSLTarget.GLSL then begin
    fGLSL:=GUSLWriteGLSL(Program_,Extensions_,IR,IRModule);
    Reflect(Program_,nil,Extensions_);
   end else if aTarget=TGUSLTarget.Metal then begin
    fMSL:=GUSLWriteMSL(Program_,IR,IRModule);
    Reflect(Program_,nil,nil);
   end else begin
    fWords:=GUSLWriteSPIRV(Program_,Capabilities_,Extensions_,IR,IRModule);
    // The structured IR shares storage for incoming versions. Recover register phis
    // during SPIR-V legalization, including loop backedges and switch fall-through.
    if fOptions.OptimizeSPIRVSSA or assigned(IRModule) then begin
     fWords:=GUSLPromoteSPIRVLocals(fWords);
    end;
    if fOptions.OptimizeSPIRV then begin
     fWords:=GUSLOptimizeSPIRV(fWords);
    end;
    Reflect(Program_,Capabilities_,Extensions_);
   end;
  finally
   FreeAndNil(IRModule);
   FreeAndNil(IR);
   FreeAndNil(Program_);
  end;

  // The words checked once more by the validator of the shading language
  if ((aTarget=TGUSLTarget.SPIRV) and fValidate) and not GUSLValidateSPIRV(fWords,Message_) then begin
   raise EGUSLError.Create('The SPIR-V written is not valid: '+Message_);
  end;

  result:=true;

 except
  on Error:EGUSLError do begin
   fDiagnostics.Add(Error);
   First:=fDiagnostics[0];
   fErrorMessage:=TGUSLUTF8String(First.MessageText);
   fErrorLine:=First.Position.Line;
   fErrorColumn:=First.Position.Column;
   fErrorModule:=First.Module;
   fWords:=nil;
   fMSL:='';
   fGLSL:='';
   fReflection.Clear;
  end;
 end;

end;

end.
