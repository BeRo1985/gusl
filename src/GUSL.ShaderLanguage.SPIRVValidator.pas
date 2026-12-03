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

unit GUSL.ShaderLanguage.SPIRVValidator;
{$i GUSL.inc}

// The validator of the SPIR-V the shading language writes, of its own, for the instructions that output uses:
//  - the head: the magic number, version 1.0 or 1.3 through 1.6, the bound of the IDs, the schema nought;
//  - every instruction as long as it says and none past the end, every instruction one it knows;
//  - the sections in their order: capabilities, extensions, imports, the one memory model, entry points, their
//    modes, names, decorations, types, constants and global variables, functions;
//  - every result ID below the bound and given once, every ID an instruction names given somewhere, every type
//    named given before;
//  - the functions: their parameters right after them, blocks beginning with a label and ending with one branch,
//    return or the like, the variables of a function at the start of its first block, the merge instructions right
//    before their branches, every branch to a label of the same function;
//  - a select between scalars, vectors or pointers only, by a condition of as many components as its result;
//  - the capabilities: 8- and 16-bit types, the operations of subgroups and their built-ins, and the integer dot
//    products declared with what they need, and the extensions where the version has them not in its core;
//  - vertex, fragment and compute entry points, their stage-specific modes and built-ins, the global inputs and
//    outputs before SPIR-V 1.4, from then on every global variable the functions use;
//  - the resources: a storage buffer a block in a descriptor set at a binding, a push constant a block, every member
//    of a block at an offset, every runtime array with its stride, no explicit layout in shared, private and
//    function storage, every spec constant with an ID of its own, built-in storage classes, the built-in
//    workgroup size a composite constant;
//  - no store to a buffer that is not written, no load from one that is not read, atomic operations on buffers and
//    shared arrays only, the scopes and semantics of atomic operations and barriers constants.
// The first fault found is said with the instruction it is in.

interface

uses SysUtils,
     Classes,
     Math,
     GUSL.Types,
     GUSL.ShaderLanguage.Types,
     GUSL.ShaderLanguage.SPIRV;

// Whether aWords is valid, and where it is not, why
function GUSLValidateSPIRV(const aWords:TGUSLWords;out aMessage:string):boolean;

// Operand kinds used by the validator and by transformations of generated instructions.
function GUSLSPIRVOperandShape(const aOpcode:TGUSLUInt32;out aShape:string):boolean;
function GUSLSPIRVInstructionShape(const aWords:TGUSLWords;const aOffset,aCount:TGUSLInt32;out aShape:string):boolean;

implementation

uses GUSL.SPIRV.Registry;

const // What decorations an ID has
      DecorationBlock=1;
      DecorationBinding=2;
      DecorationDescriptorSet=4;
      DecorationSpecID=8;
      DecorationBuiltIn=16;
      DecorationArrayStride=32;
      DecorationNonWritable=64;
      DecorationNonReadable=128;
      DecorationLayout=256;
      DecorationLocation=512;
      DecorationBufferBlock=1024;

// How the operands of an instruction are made, false for an instruction it does not know: T a result type, R a
// result ID, I an ID, L a literal word, S a string, and after the last a * repeating it to the end and a ? for one
// that may be missing
function GUSLSPIRVOperandShape(const aOpcode:TGUSLUInt32;out aShape:string):boolean;
var Index:TGUSLInt32;
begin
 result:=true;
 case aOpcode of
  SpvOpTypeImage:begin
   aShape:='RILLLLLL';
  end;
  SpvOpTypeSampledImage:begin
   aShape:='RI';
  end;
  SpvOpImageWrite:begin
   aShape:='IIIL?I?I?';
  end;
  SpvOpImage,SpvOpImageQuerySize,SpvOpImageQueryLevels,SpvOpImageQuerySamples:begin
   aShape:='TRI';
  end;
  SpvOpSampledImage,SpvOpImageQuerySizeLod,SpvOpImageQueryLod:begin
   aShape:='TRII';
  end;
  SpvOpImageSampleImplicitLod,SpvOpImageSampleProjImplicitLod,SpvOpImageFetch,SpvOpImageRead:begin
   aShape:='TRIIL?I?I?';
  end;
  SpvOpImageSampleExplicitLod,SpvOpImageSampleProjExplicitLod:begin
   aShape:='TRIILII?I?';
  end;
  SpvOpImageSampleDrefImplicitLod,SpvOpImageSampleProjDrefImplicitLod,SpvOpImageGather,SpvOpImageDrefGather:begin
   aShape:='TRIIIL?I?I?';
  end;
  SpvOpImageSampleDrefExplicitLod,SpvOpImageSampleProjDrefExplicitLod:begin
   aShape:='TRIIILII?I?';
  end;
  SpvOpTypeSampler,SpvOpTypeAccelerationStructureKHR,SpvOpTypeRayQueryKHR:begin
   aShape:='R';
  end;
  4445:begin
   aShape:='IIIIIIIIIII';
  end;
  4446,4475:begin
   aShape:='II';
  end;
  4448,4449,5364,5365,5380:begin
   aShape:='';
  end;
  5381:begin
   aShape:='TR';
  end;
  4473:begin
   aShape:='IIIIIIII';
  end;
  4474,4476:begin
   aShape:='I';
  end;
  4477,5056,5296,6017,SpvOpGroupNonUniformElect:begin
   aShape:='TRI';
  end;
  334..336,340,343,344,4479,5334,6018..6020,6022..6025,6031,6032,SpvOpGroupNonUniformBallot:begin
   aShape:='TRII';
  end;
  341,347,348,365,366:begin
   aShape:='TRIII';
  end;
  342:begin
   aShape:='TRILI';
  end;
  4431:begin
   aShape:='TRIIII?';
  end;
  SpvOpName:begin
   aShape:='IS';
  end;
  SpvOpMemberName:begin
   aShape:='ILS';
  end;
  SpvOpExtension:begin
   aShape:='S';
  end;
  SpvOpExtInstImport:begin
   aShape:='RS';
  end;
  SpvOpExtInst:begin
   aShape:='TRILI*';
  end;
  SpvOpMemoryModel:begin
   aShape:='LL';
  end;
  SpvOpEntryPoint:begin
   aShape:='LISI*';
  end;
  331,332:begin
   aShape:='ILI*';
  end;
  SpvOpExecutionMode:begin
   aShape:='IL*';
  end;
  SpvOpCapability:begin
   aShape:='L';
  end;
  SpvOpTypeVoid,SpvOpTypeBool,SpvOpLabel:begin
   aShape:='R';
  end;
  SpvOpTypeInt:begin
   aShape:='RLL';
  end;
  SpvOpTypeFloat:begin
   aShape:='RL';
  end;
  SpvOpTypeVector,SpvOpTypeMatrix:begin
   aShape:='RIL';
  end;
  SpvOpTypeArray:begin
   aShape:='RII';
  end;
  SpvOpTypeCooperativeMatrixKHR:begin
   aShape:='RIIIII';
  end;
  SpvOpCooperativeMatrixLoadKHR:begin
   aShape:='TRIII';
  end;
  SpvOpCooperativeMatrixStoreKHR:begin
   aShape:='IIII';
  end;
  SpvOpCooperativeMatrixMulAddKHR:begin
   aShape:='TRIIIL?';
  end;
  SpvOpTypeRuntimeArray:begin
   aShape:='RI';
  end;
  SpvOpTypeStruct:begin
   aShape:='RI*';
  end;
  SpvOpTypePointer:begin
   aShape:='RLI';
  end;
  SpvOpTypeFunction:begin
   aShape:='RII*';
  end;
  SpvOpUndef,SpvOpConstantTrue,SpvOpConstantFalse,SpvOpSpecConstantTrue,SpvOpSpecConstantFalse,SpvOpFunctionParameter:begin
   aShape:='TR';
  end;
  SpvOpConstant,SpvOpSpecConstant:begin
   aShape:='TRL*';
  end;
  SpvOpConstantComposite,SpvOpSpecConstantComposite,SpvOpCompositeConstruct:begin
   aShape:='TRI*';
  end;
  SpvOpFunction:begin
   aShape:='TRLI';
  end;
  SpvOpFunctionEnd,SpvOpReturn,SpvOpKill,SpvOpUnreachable:begin
   aShape:='';
  end;
  SpvOpFunctionCall,SpvOpAccessChain:begin
   aShape:='TRII*';
  end;
  SpvOpPhi:begin
   aShape:='TRIII*';
  end;
  SpvOpArrayLength:begin
   aShape:='TRIL';
  end;
  SpvOpVariable:begin
   aShape:='TRLI?';
  end;
  SpvOpLoad:begin
   aShape:='TRIL?L?';
  end;
  SpvOpStore:begin
   aShape:='IIL?L?';
  end;
  SpvOpDecorate:begin
   aShape:='ILL*';
  end;
  SpvOpMemberDecorate:begin
   aShape:='ILLL*';
  end;
  SpvOpVectorShuffle:begin
   aShape:='TRIIL*';
  end;
  SpvOpCompositeExtract:begin
   aShape:='TRIL*';
  end;
  SpvOpTranspose,SpvOpConvertFToU,SpvOpConvertFToS,SpvOpConvertSToF,SpvOpConvertUToF,SpvOpUConvert,SpvOpSConvert,SpvOpFConvert,SpvOpBitcast,SpvOpConvertUToPtr,
  SpvOpSNegate,SpvOpFNegate,SpvOpAny,SpvOpAll,SpvOpLogicalNot,SpvOpNot,SpvOpDPdx..SpvOpFwidthCoarse,
  SpvOpIsNan,SpvOpIsInf,SpvOpBitReverse,SpvOpBitCount:begin
   aShape:='TRI';
  end;
  140,SpvOpIAddCarry,SpvOpISubBorrow,SpvOpUMulExtended,SpvOpSMulExtended,
  SpvOpVectorExtractDynamic,SpvOpIAdd,SpvOpFAdd,SpvOpISub,SpvOpFSub,SpvOpIMul,SpvOpFMul,SpvOpUDiv,SpvOpSDiv,SpvOpFDiv,SpvOpUMod,SpvOpSRem,SpvOpFMod,
  SpvOpVectorTimesScalar,SpvOpMatrixTimesScalar,SpvOpVectorTimesMatrix,SpvOpMatrixTimesVector,SpvOpMatrixTimesMatrix,SpvOpOuterProduct,SpvOpDot,SpvOpLogicalEqual,
  SpvOpLogicalNotEqual,SpvOpLogicalOr,SpvOpLogicalAnd,SpvOpIEqual,SpvOpINotEqual,SpvOpUGreaterThan,SpvOpSGreaterThan,SpvOpUGreaterThanEqual,
  SpvOpSGreaterThanEqual,SpvOpULessThan,SpvOpSLessThan,SpvOpULessThanEqual,SpvOpSLessThanEqual,SpvOpFOrdEqual,SpvOpFUnordNotEqual,
  SpvOpFOrdLessThan,SpvOpFOrdGreaterThan,SpvOpFOrdLessThanEqual,SpvOpFOrdGreaterThanEqual,SpvOpShiftRightLogical,SpvOpShiftRightArithmetic,
  SpvOpShiftLeftLogical,SpvOpBitwiseOr,SpvOpBitwiseXor,SpvOpBitwiseAnd,SpvOpGroupNonUniformBroadcastFirst:begin
   aShape:='TRII';
  end;
  SpvOpImageTexelPointer,SpvOpSelect,SpvOpBitFieldSExtract,SpvOpBitFieldUExtract,SpvOpGroupNonUniformBroadcast,SpvOpGroupNonUniformShuffle,SpvOpGroupNonUniformShuffleXor:begin
   aShape:='TRIII';
  end;
  SpvOpControlBarrier:begin
   aShape:='III';
  end;
  SpvOpBitFieldInsert:begin
   aShape:='TRIIII';
  end;
  SpvOpEmitMeshTasksEXT:begin
   aShape:='IIII?';
  end;
  SpvOpSetMeshOutputsEXT:begin
   aShape:='II';
  end;
  SpvOpMemoryBarrier:begin
   aShape:='II';
  end;
  SpvOpAtomicLoad:begin
   aShape:='TRIII';
  end;
  SpvOpAtomicStore:begin
   aShape:='IIII';
  end;
  SpvOpAtomicFAddEXT,SpvOpAtomicFMinEXT,SpvOpAtomicFMaxEXT,SpvOpAtomicExchange,SpvOpAtomicIAdd,SpvOpAtomicSMin..SpvOpAtomicXor:begin
   aShape:='TRIIII';
  end;
  SpvOpAtomicCompareExchange:begin
   aShape:='TRIIIIII';
  end;
  SpvOpGroupNonUniformIMul,SpvOpGroupNonUniformFMul,SpvOpGroupNonUniformIAdd,SpvOpGroupNonUniformFAdd,SpvOpGroupNonUniformSMin,SpvOpGroupNonUniformUMin,SpvOpGroupNonUniformFMin,
  SpvOpGroupNonUniformSMax,SpvOpGroupNonUniformUMax,SpvOpGroupNonUniformFMax,SpvOpGroupNonUniformBitwiseAnd..SpvOpGroupNonUniformBitwiseXor:begin
   aShape:='TRILII?';
  end;
  362..364:begin
   aShape:='TRILII?';
  end;
  SpvOpSDot,SpvOpUDot:begin
   aShape:='TRIIL?';
  end;
  SpvOpLoopMerge:begin
   aShape:='IIL';
  end;
  SpvOpSelectionMerge:begin
   aShape:='IL';
  end;
  SpvOpBranch,SpvOpReturnValue:begin
   aShape:='I';
  end;
  SpvOpBranchConditional:begin
   aShape:='IIIL*';
  end;
  SpvOpSwitch:begin
   aShape:='IIL*';
  end;
  else begin
   Index:=GUSLRegistryOpcode('',aOpcode);
   result:=Index>=0;
   if result then begin
    aShape:=string(GUSLRegistryOps[Index].Shape);
    result:=pos('X',aShape)=0;
   end else begin
    aShape:='';
   end;
  end;
 end;
end;

// Masks and enumerants can introduce further operands, including IDs after literal words.
// The validator and SSA renamer must agree on exactly which words name values.
function GUSLSPIRVInstructionShape(const aWords:TGUSLWords;const aOffset,aCount:TGUSLInt32;out aShape:string):boolean;
var Opcode:TGUSLUInt32;
    Index,Offset,Limit:TGUSLInt32;
    Operands,Kind,Additional:TGUSLUTF8String;
    Indices:TGUSLInt32DynamicArray;
begin

 Opcode:=aWords[aOffset] and $ffff;
 Index:=GUSLRegistryOpcode('',Opcode);
 if (Index<0) or not GUSLRegistryOps[Index].ExtendedOperands then begin
  result:=GUSLSPIRVOperandShape(Opcode,aShape);
  exit;
 end;

 result:=false;
 Operands:=GUSLRegistryOps[Index].Operands;
 aShape:='';
 Offset:=aOffset+1;
 Limit:=aOffset+aCount;
 while Offset<Limit do begin
  Kind:=GUSLRegistryTakeOperand(Operands);
  if Kind='' then begin
   exit;
  end else if Kind='IdResultType' then begin
   aShape:=aShape+'T';
  end else if Kind='IdResult' then begin
   aShape:=aShape+'R';
  end else if copy(Kind,1,2)='Id' then begin
   aShape:=aShape+'I';
  end else if Kind='LiteralString' then begin
   aShape:=aShape+'S';
   while (Offset<Limit) and ((aWords[Offset] shr 24)<>0) do begin
    inc(Offset);
   end;
   if Offset=Limit then begin
    exit;
   end;
  end else begin
   aShape:=aShape+'L';
   if pos(','+Kind+',',GUSLRegistryExtendedGroups)>0 then begin
    if not GUSLRegistryEnumerants(Kind,aWords[Offset],Indices,Additional) then begin
     exit;
    end;
    if Additional<>'' then begin
     if Operands<>'' then begin
      Additional:=Additional+',';
     end;
     Operands:=Additional+Operands;
    end;
   end;
  end;
  inc(Offset);
 end;
 result:=not GUSLRegistryNeedsOperand(Operands);

end;

function RegistryType(const aOpcode:TGUSLUInt32):boolean;
var Index:TGUSLInt32;
begin
 result:=false;
 if aOpcode>=4096 then begin
  Index:=GUSLRegistryOpcode('',aOpcode);
  result:=(Index>=0) and (copy(TGUSLUTF8String(GUSLRegistryOps[Index].Name),1,6)='OpType');
 end;
end;

function SectionOf(const aOpcode:TGUSLUInt32;const aStorage:TGUSLUInt32):TGUSLInt32;
begin
 case aOpcode of
  SpvOpCapability:begin
   result:=0;
  end;
  SpvOpExtension:begin
   result:=1;
  end;
  SpvOpExtInstImport:begin
   result:=2;
  end;
  SpvOpMemoryModel:begin
   result:=3;
  end;
  SpvOpEntryPoint:begin
   result:=4;
  end;
  SpvOpExecutionMode,331:begin
   result:=5;
  end;
  SpvOpName,SpvOpMemberName:begin
   result:=6;
  end;
  SpvOpDecorate,SpvOpMemberDecorate,332,5632,5633:begin
   result:=7;
  end;
  SpvOpUndef,SpvOpTypeAccelerationStructureKHR,SpvOpTypeRayQueryKHR,SpvOpTypeVoid..SpvOpTypeFunction,SpvOpTypeCooperativeMatrixKHR,
  SpvOpConstantTrue..SpvOpConstantComposite,SpvOpSpecConstantTrue..SpvOpSpecConstantComposite:begin
   result:=8;
  end;
  SpvOpVariable:begin
   if aStorage=SpvStorageFunction then begin
    result:=9;
   end else begin
    result:=8;
   end;
  end;
  else begin
   if RegistryType(aOpcode) then begin
    result:=8;
   end else begin
    result:=9;
   end;
  end;
 end;
end;

// Validate instruction structure, IDs and control-flow targets in the generated module.
function GUSLValidateSPIRV(const aWords:TGUSLWords;out aMessage:string):boolean;
type TGUSLSPIRVDefinition=record
      Opcode:TGUSLUInt32;
      Position:TGUSLInt32;
      Function_:TGUSLInt32;
      Storage:TGUSLUInt32;

      // Where its instruction begins among the words, and the type of its result, nought for none
      Word:TGUSLInt64;
      ResultType:TGUSLUInt32;

      // Its decorations, its built-in and its spec ID, -1 for none, how many members of it have an offset, and for a
      // pointer the variable it points into
      Decorations:TGUSLUInt32;
      BuiltIn:TGUSLInt64;
      SpecID:TGUSLInt64;
      OffsetCount:TGUSLInt32;
      BaseVariable:TGUSLUInt32;
     end;
     PGUSLSPIRVDefinition=^TGUSLSPIRVDefinition;
     TGUSLSPIRVDefinitions=array of TGUSLSPIRVDefinition;
var Bound,Opcode,Count,Position,Section,LastSection,Operand,ShapeIndex,FunctionNumber,BlockWords:TGUSLInt64;
    Index,Other:TGUSLInt32;
    Shape:string;
    Definitions:TGUSLSPIRVDefinitions;
    Definition:PGUSLSPIRVDefinition;
    Shape_:Char;
    Repeating,InFunction,InBlock,FirstBlock,AfterParameters,SeenMemoryModel,Found:boolean;
    PendingMerge,CurrentLabel:TGUSLUInt32;
    HasPhi,PhiAllowed,StorageBuffer:boolean;
    RayStage,WorkgroupStage,MeshStage,SeenTopology,SeenVertices,SeenPrimitives:boolean;
    HasFragmentOperations,EarlyTests,PostDepthCoverage:boolean;
    ReferenceIDs:TGUSLInt32DynamicArray;
    ReferenceInstructions:TGUSLInt32DynamicArray;
    CountReferences:TGUSLInt32;
    BranchTargets,BranchFunctions,BranchInstructions,BranchSources:TGUSLInt32DynamicArray;
    CountBranches:TGUSLInt32;
    FunctionGlobals:TGUSLInt32DynamicArray;
    CountFunctionGlobals:TGUSLInt32;
    Capabilities:TGUSLInt32DynamicArray;
    CountCapabilities:TGUSLInt32;
    Extensions:TStringList;
    InstructionCount:TGUSLInt32;
    ID,Storage,Condition,Version,Target,Pointee,Model,Mode:TGUSLUInt32;
    aMessage_:string;
 function Fail(const aMessage:string):boolean;
 begin
  aMessage_:=aMessage;
  result:=false;
 end;

 procedure Reference(const aID:TGUSLUInt32);
 begin
  if length(ReferenceIDs)<=CountReferences then begin
   SetLength(ReferenceIDs,(CountReferences*2)+256);
   SetLength(ReferenceInstructions,(CountReferences*2)+256);
  end;
  ReferenceIDs[CountReferences]:=aID;
  ReferenceInstructions[CountReferences]:=InstructionCount;
  inc(CountReferences);
 end;

 // Whether a capability is declared, or implied by one declared: GroupNonUniform by each of its kin
 function HasCapability(const aCapability:TGUSLUInt32):boolean;
 var CapabilityIndex:TGUSLInt32;
     Declared:TGUSLUInt32;
 begin

  for CapabilityIndex:=0 to CountCapabilities-1 do begin

   Declared:=TGUSLUInt32(Capabilities[CapabilityIndex]);

   if (Declared=aCapability) or
      ((aCapability=SpvCapabilityGroupNonUniform) and ((Declared in [62..68]) or (Declared=6026))) then begin
    result:=true;
    exit;
   end;

  end;

  result:=false;

 end;

 // Whether a type, or what it holds as an element or a member, has an explicit layout
 function HasLayout(const aType:TGUSLUInt32):boolean;
 var Word:TGUSLInt64;
     MemberIndex:TGUSLInt32;
 begin

  result:=false;

  if ((aType=0) or (aType>=Bound)) or (Definitions[aType].Word<0) then begin
   exit;
  end;

  if (Definitions[aType].Decorations and DecorationLayout)<>0 then begin
   result:=true;
   exit;
  end;

  Word:=Definitions[aType].Word;

  case Definitions[aType].Opcode of
   SpvOpTypeArray,SpvOpTypeRuntimeArray:begin
    result:=HasLayout(aWords[Word+2]);
   end;
   SpvOpTypeStruct:begin
    for MemberIndex:=2 to TGUSLInt32(aWords[Word] shr 16)-1 do begin
     if HasLayout(aWords[Word+MemberIndex]) then begin
      result:=true;
      exit;
     end;
    end;
   end;
   else begin
   end;
  end;

 end;

 // Whether a type is an integer or a float of a width, or a vector of them
 function IsTypeOfWidth(const aType:TGUSLUInt32;const aOpcode,aWidth:TGUSLUInt32):boolean;
 begin
  result:=(((aType<Bound) and (Definitions[aType].Word>=0)) and (Definitions[aType].Opcode=aOpcode)) and (aWords[Definitions[aType].Word+2]=aWidth);
 end;

 // How many components a value of the type aType has, which an instruction aOpcode gave: those of a vector, one
 // for anything else
 function Components(const aOpcode:TGUSLUInt32;const aType:TGUSLUInt32):TGUSLInt64;
 begin
  if ((aOpcode=SpvOpTypeVector) and (aType<Bound)) and (Definitions[aType].Word>=0) then begin
   result:=aWords[Definitions[aType].Word+3];
  end else begin
   result:=1;
  end;
 end;

 // Record the branch target for control-flow validation.
 procedure BranchTo(const aID:TGUSLUInt32;const aSource:TGUSLUInt32=0);
 begin

  if length(BranchTargets)<=CountBranches then begin
   SetLength(BranchTargets,(CountBranches*2)+64);
   SetLength(BranchFunctions,(CountBranches*2)+64);
   SetLength(BranchInstructions,(CountBranches*2)+64);
   SetLength(BranchSources,(CountBranches*2)+64);
  end;

  BranchTargets[CountBranches]:=aID;
  BranchFunctions[CountBranches]:=FunctionNumber;
  BranchInstructions[CountBranches]:=InstructionCount;
  BranchSources[CountBranches]:=aSource;
  inc(CountBranches);

 end;

 // Backedges may define incoming values after their phi. Check them once all blocks are known.
 function CheckPhis:boolean;
 var FirstEdge,NextEdge,ParentStamp:TGUSLInt32DynamicArray;
     Edge,Offset,WordCount,ParentCount,PairOffset:TGUSLInt32;
     LabelID,ParentID,ValueID:TGUSLUInt32;
 begin

  // Edges from a single terminator are consecutive. Repeated switch targets share one predecessor.
  SetLength(FirstEdge,Bound);
  SetLength(NextEdge,CountBranches);
  SetLength(ParentStamp,Bound);
  for Edge:=0 to CountBranches-1 do begin
   if BranchSources[Edge]<>0 then begin
    LabelID:=BranchTargets[Edge];
    if (FirstEdge[LabelID]=0) or (BranchSources[FirstEdge[LabelID]-1]<>BranchSources[Edge]) then begin
     NextEdge[Edge]:=FirstEdge[LabelID];
     FirstEdge[LabelID]:=Edge+1;
    end;
   end;
  end;

  Offset:=5;
  LabelID:=0;
  while Offset<length(aWords) do begin
   WordCount:=aWords[Offset] shr 16;
   case aWords[Offset] and $ffff of
    SpvOpLabel:begin
     LabelID:=aWords[Offset+1];
    end;
    SpvOpPhi:begin
     ParentCount:=0;
     Edge:=FirstEdge[LabelID];
     while Edge<>0 do begin
      dec(Edge);
      ParentStamp[BranchSources[Edge]]:=Offset;
      inc(ParentCount);
      Edge:=NextEdge[Edge];
     end;
     if WordCount<>(3+(2*ParentCount)) then begin
      result:=Fail('A phi requires one incoming value per predecessor');
      exit;
     end;

     PairOffset:=Offset+3;
     while PairOffset<(Offset+WordCount) do begin
      ValueID:=aWords[PairOffset];
      ParentID:=aWords[PairOffset+1];
      if ParentStamp[ParentID]<>Offset then begin
       result:=Fail('A phi names a duplicate parent or a block outside its predecessors');
       exit;
      end;
      ParentStamp[ParentID]:=0;
      if (Definitions[ValueID].ResultType<>aWords[Offset+1]) or
         ((Definitions[ValueID].Function_>=0) and (Definitions[ValueID].Function_<>Definitions[LabelID].Function_)) then begin
       result:=Fail('A phi incoming value has the wrong type or belongs to another function');
       exit;
      end;
      inc(PairOffset,2);
     end;
    end;
    else begin
    end;
   end;
   inc(Offset,WordCount);
  end;
  result:=true;

 end;

 // Only functions reachable from this entry point constrain its execution model.
 function CallsFragmentOperation(const aEntry:TGUSLUInt32):boolean;
 var Pending:TGUSLUInt32DynamicArray;
     Visited:TGUSLUInt8DynamicArray;
     CountPending:TGUSLInt32;
     Word:TGUSLInt64;
     Callee:TGUSLUInt32;
 begin

  SetLength(Pending,FunctionNumber+1);
  SetLength(Visited,FunctionNumber+1);
  Pending[0]:=aEntry;
  Visited[Definitions[aEntry].Function_]:=1;
  CountPending:=1;

  while CountPending>0 do begin
   dec(CountPending);
   Word:=Definitions[Pending[CountPending]].Word;
   while (aWords[Word] and $ffff)<>SpvOpFunctionEnd do begin
    case aWords[Word] and $ffff of
     SpvOpKill,SpvOpDPdx..SpvOpFwidthCoarse,5364,5365,5380,5381:begin
      result:=true;
      exit;
     end;
     SpvOpFunctionCall:begin
      Callee:=aWords[Word+3];
      if (Definitions[Callee].Opcode=SpvOpFunction) and (Visited[Definitions[Callee].Function_]=0) then begin
       Visited[Definitions[Callee].Function_]:=1;
       Pending[CountPending]:=Callee;
       inc(CountPending);
      end;
     end;
     else begin
     end;
    end;
    inc(Word,aWords[Word] shr 16);
   end;
  end;

  result:=false;

 end;
begin

 aMessage_:='';
 result:=false;
 ReferenceIDs:=nil;
 ReferenceInstructions:=nil;
 CountReferences:=0;
 BranchTargets:=nil;
 BranchFunctions:=nil;
 BranchInstructions:=nil;
 CountBranches:=0;
 FunctionGlobals:=nil;
 CountFunctionGlobals:=0;
 Capabilities:=nil;
 CountCapabilities:=0;
 Extensions:=TStringList.Create;

 try

  // The head
  if length(aWords)<5 then begin
   Fail('Shorter than its head');
   exit;
  end;

  if aWords[0]<>SpvMagic then begin
   Fail('Not the magic number of SPIR-V');
   exit;
  end;

  Version:=aWords[1];

  if (Version<>$00010000) and (((Version<$00010300) or (Version>$00010600)) or ((Version and $ff0000ff)<>0)) then begin
   Fail('Expected SPIR-V 1.0 or 1.3 through 1.6');
   exit;
  end;

  Bound:=aWords[3];

  if (Bound<1) or (aWords[4]<>0) then begin
   Fail('No bound of the IDs, or a schema other than nought');
   exit;
  end;

  // Nothing given yet for any ID below the bound
  Definitions:=nil;
  SetLength(Definitions,Bound);

  for Index:=0 to Bound-1 do begin
   Definition:=@Definitions[Index];
   Definition^.Opcode:=0;
   Definition^.Position:=-1;
   Definition^.Function_:=-1;
   Definition^.Storage:=0;
   Definition^.Word:=-1;
   Definition^.ResultType:=0;
   Definition^.Decorations:=0;
   Definition^.BuiltIn:=-1;
   Definition^.SpecID:=-1;
   Definition^.OffsetCount:=0;
   Definition^.BaseVariable:=0;
  end;

  // The instructions one after the other
  Position:=5;
  LastSection:=0;
  InFunction:=false;
  InBlock:=false;
  FirstBlock:=false;
  AfterParameters:=false;
  SeenMemoryModel:=false;
  HasFragmentOperations:=false;
  HasPhi:=false;
  PhiAllowed:=false;
  CurrentLabel:=0;
  PendingMerge:=0;
  FunctionNumber:=-1;
  BlockWords:=0;
  InstructionCount:=0;

  while Position<length(aWords) do begin

   Opcode:=aWords[Position] and $ffff;
   Count:=aWords[Position] shr 16;

   if (Count<1) or ((Position+Count)>length(aWords)) then begin
    Fail('Instruction '+IntToStr(InstructionCount)+' runs past the end');
    exit;
   end;

   if not GUSLSPIRVInstructionShape(aWords,Position,Count,Shape) then begin
    Fail('Instruction '+IntToStr(InstructionCount)+' has an unknown opcode or invalid operand layout for opcode '+IntToStr(Opcode));
    exit;
   end;

   // Its section, no earlier than the one before
   Storage:=0;

   if (Opcode=SpvOpVariable) and (Count>=4) then begin
    Storage:=aWords[Position+3];
   end;

   Section:=SectionOf(Opcode,Storage);

   if Section<LastSection then begin
    Fail('Instruction '+IntToStr(InstructionCount)+' (opcode '+IntToStr(Opcode)+') stands after the section it belongs to');
    exit;
   end;

   LastSection:=Section;

   if Opcode=SpvOpMemoryModel then begin

    if SeenMemoryModel then begin
     Fail('Two memory models');
     exit;
    end;

    SeenMemoryModel:=true;
    if HasCapability(SpvCapabilityPhysicalStorageBufferAddresses) then begin
     if (Count<>3) or (aWords[Position+1]<>SpvAddressingModelPhysicalStorageBuffer64) then begin
      Fail('Physical storage requires the PhysicalStorageBuffer64 addressing model');
      exit;
     end;
     if (Version<$00010500) and (Extensions.IndexOf('SPV_KHR_physical_storage_buffer')<0) then begin
      Fail('Physical storage requires SPV_KHR_physical_storage_buffer before SPIR-V 1.5');
      exit;
     end;
    end else if (Count=3) and (aWords[Position+1]=SpvAddressingModelPhysicalStorageBuffer64) then begin
     Fail('Physical storage addressing requires PhysicalStorageBufferAddresses');
     exit;
    end;

    if HasCapability(SpvCapabilityCooperativeMatrixKHR) and ((Count<>3) or (aWords[Position+2]<>3)) then begin
     Fail('Cooperative matrices require the Vulkan memory model');
     exit;
    end;

   end;

   // The operands by their shape
   Operand:=Position+1;
   ShapeIndex:=1;
   Repeating:=false;

   while Operand<(Position+Count) do begin

    if ShapeIndex>length(Shape) then begin
     Fail('Instruction '+IntToStr(InstructionCount)+' (opcode '+IntToStr(Opcode)+') has more operands than it takes');
     exit;
    end;

    Shape_:=Shape[ShapeIndex];
    Repeating:=(ShapeIndex<length(Shape)) and (Shape[ShapeIndex+1]='*');

    case Shape_ of
     'T':begin
      ID:=aWords[Operand];

      if (((ID=0) or (ID>=Bound)) or (Definitions[ID].Position<0)) or
         ((Definitions[ID].Opcode<>SpvOpTypeCooperativeMatrixKHR) and (Definitions[ID].Opcode<>SpvOpTypeAccelerationStructureKHR) and
          (Definitions[ID].Opcode<>SpvOpTypeRayQueryKHR) and (not (Definitions[ID].Opcode in [SpvOpTypeVoid..SpvOpTypeFunction])) and
          not RegistryType(Definitions[ID].Opcode)) then begin
       Fail('Instruction '+IntToStr(InstructionCount)+' (opcode '+IntToStr(Opcode)+') names a result type that is no type given before');
       exit;
      end;

      inc(Operand);
     end;
     'R':begin
      ID:=aWords[Operand];

      if (ID=0) or (ID>=Bound) then begin
       Fail('Instruction '+IntToStr(InstructionCount)+' gives the ID '+IntToStr(ID)+', which is not below the bound');
       exit;
      end;

      if Definitions[ID].Position>=0 then begin
       Fail('The ID '+IntToStr(ID)+' is given twice');
       exit;
      end;

      Definitions[ID].Opcode:=Opcode;
      Definitions[ID].Position:=InstructionCount;
      Definitions[ID].Function_:=FunctionNumber;
      Definitions[ID].Storage:=Storage;
      Definitions[ID].Word:=Position;

      if (length(Shape)>0) and (Shape[1]='T') then begin
       Definitions[ID].ResultType:=aWords[Position+1];
      end;

      inc(Operand);
     end;
     'I':begin
      ID:=aWords[Operand];

      if (ID=0) or (ID>=Bound) then begin
       Fail('Instruction '+IntToStr(InstructionCount)+' (opcode '+IntToStr(Opcode)+') names the ID '+IntToStr(ID)+', which is not below the bound');
       exit;
      end;

      Reference(ID);

      if ((InFunction and (Definitions[ID].Opcode=SpvOpVariable)) and (Definitions[ID].Function_<0)) and (Definitions[ID].Position>=0) then begin

       if length(FunctionGlobals)<=CountFunctionGlobals then begin
        SetLength(FunctionGlobals,(CountFunctionGlobals*2)+64);
       end;

       FunctionGlobals[CountFunctionGlobals]:=ID;
       inc(CountFunctionGlobals);

      end;

      inc(Operand);
     end;
     'L':begin
      inc(Operand);
     end;
     'S':begin
      while (Operand<(Position+Count)) and ((aWords[Operand] shr 24)<>0) do begin
       inc(Operand);
      end;

      if Operand>=(Position+Count) then begin
       Fail('Instruction '+IntToStr(InstructionCount)+' has a string without its end');
       exit;
      end;

      inc(Operand);
     end;
     else begin
     end;
    end;

    if not Repeating then begin
     inc(ShapeIndex);

     if (ShapeIndex<=length(Shape)) and (Shape[ShapeIndex]='?') then begin
      inc(ShapeIndex);
     end;
    end;

   end;

   // Operands missing that are not optional or repeated
   while ShapeIndex<=length(Shape) do begin
    if (ShapeIndex<length(Shape)) and (Shape[ShapeIndex+1] in ['*','?']) then begin
     inc(ShapeIndex,2);
    end else if Shape[ShapeIndex] in ['*','?'] then begin
     inc(ShapeIndex);
    end else if Repeating then begin
     inc(ShapeIndex);
    end else begin
     Fail('Instruction '+IntToStr(InstructionCount)+' (opcode '+IntToStr(Opcode)+') has fewer operands than it takes');
     exit;
    end;
   end;

   // A select of SPIR-V 1.0: a scalar, a vector or a pointer, by a condition of bools of as many components
   if Opcode=SpvOpSelect then begin

    ID:=aWords[Position+1];

    if not (Definitions[ID].Opcode in [SpvOpTypeBool,SpvOpTypeInt,SpvOpTypeFloat,SpvOpTypeVector,SpvOpTypePointer]) then begin
     Fail('Instruction '+IntToStr(InstructionCount)+' selects between values which are no scalars, vectors or pointers');
     exit;
    end;

    Condition:=aWords[Position+3];

    if ((Condition<Bound) and (Definitions[Condition].Position>=0)) and
       (Components(Definitions[Definitions[Condition].ResultType].Opcode,Definitions[Condition].ResultType)<>Components(Definitions[ID].Opcode,ID)) then begin
     Fail('Instruction '+IntToStr(InstructionCount)+' selects by a condition of '+
          IntToStr(Components(Definitions[Definitions[Condition].ResultType].Opcode,Definitions[Condition].ResultType))+
          ' components between values of '+IntToStr(Components(Definitions[ID].Opcode,ID)));
     exit;
    end;

   end;

   // What the instruction needs and what it says of others
  if (Opcode in [SpvOpKill,SpvOpDPdx..SpvOpFwidthCoarse]) or
     (((Opcode>=5364) and (Opcode<=5365)) or ((Opcode>=5380) and (Opcode<=5381))) then begin
    HasFragmentOperations:=true;
   end;
   case Opcode of
    SpvOpCapability:begin
     if length(Capabilities)<=CountCapabilities then begin
      SetLength(Capabilities,(CountCapabilities*2)+16);
     end;

     Capabilities[CountCapabilities]:=TGUSLInt32(aWords[Position+1]);
     inc(CountCapabilities);
    end;
    SpvOpExtension:begin
     Extensions.Add(String(TGUSLRawByteString(PAnsiChar(@aWords[Position+1]))));
    end;
    SpvOpTypeInt:begin

      if (aWords[Position+2]=64) and not HasCapability(SpvCapabilityInt64) then begin
      Fail('A 64-bit integer type requires Int64');
      exit;
     end;
     // Integers of 8 and 16 bits as values or in storage buffers
      if (aWords[Position+2]=8) and not (HasCapability(SpvCapabilityInt8) or HasCapability(SpvCapabilityStorageBuffer8BitAccess)) then begin
      Fail('Instruction '+IntToStr(InstructionCount)+' is an 8-bit integer without Int8 or StorageBuffer8BitAccess');
      exit;
     end;

      if (aWords[Position+2]=16) and not (HasCapability(SpvCapabilityInt16) or HasCapability(SpvCapabilityStorageBuffer16BitAccess)) then begin
      Fail('Instruction '+IntToStr(InstructionCount)+' is a 16-bit integer without Int16 or StorageBuffer16BitAccess');
      exit;
     end;
    end;
    SpvOpTypeFloat:begin
      if (aWords[Position+2]=64) and not HasCapability(SpvCapabilityFloat64) then begin
      Fail('Instruction '+IntToStr(InstructionCount)+' declares a double without Float64');
      exit;
     end;
      if (aWords[Position+2]=16) and not (HasCapability(SpvCapabilityFloat16) or HasCapability(SpvCapabilityStorageBuffer16BitAccess)) then begin
      Fail('Instruction '+IntToStr(InstructionCount)+' is a 16-bit float without Float16 or StorageBuffer16BitAccess');
      exit;
     end;
    end;
    SpvOpDecorate:begin

     // What decorates the target, kept with it
     Target:=aWords[Position+1];

     case aWords[Position+2] of
      SpvDecorationLocation:begin
       Definitions[Target].Decorations:=Definitions[Target].Decorations or DecorationLocation;
      end;
      SpvDecorationBlock:begin
       Definitions[Target].Decorations:=Definitions[Target].Decorations or DecorationBlock;
      end;
      SpvDecorationBufferBlock:begin
       if Version>=$00010400 then begin
        Fail('BufferBlock requires SPIR-V 1.3 or earlier');
        exit;
       end;
       Definitions[Target].Decorations:=Definitions[Target].Decorations or DecorationBufferBlock;
      end;
      SpvDecorationBinding:begin
       Definitions[Target].Decorations:=Definitions[Target].Decorations or DecorationBinding;
      end;
      SpvDecorationDescriptorSet:begin
       Definitions[Target].Decorations:=Definitions[Target].Decorations or DecorationDescriptorSet;
      end;
      SpvDecorationSpecID:begin
       Definitions[Target].Decorations:=Definitions[Target].Decorations or DecorationSpecID;
       Definitions[Target].SpecID:=aWords[Position+3];
      end;
      SpvDecorationBuiltIn:begin
       Definitions[Target].Decorations:=Definitions[Target].Decorations or DecorationBuiltIn;
       Definitions[Target].BuiltIn:=aWords[Position+3];

       if (aWords[Position+3] in [SpvBuiltInSubgroupSize,SpvBuiltInNumSubgroups,SpvBuiltInSubgroupID,SpvBuiltInSubgroupLocalInvocationID]) and
         not HasCapability(SpvCapabilityGroupNonUniform) then begin
        Fail('Instruction '+IntToStr(InstructionCount)+' decorates a built-in of subgroups without GroupNonUniform');
        exit;
       end;
      end;
      SpvDecorationArrayStride:begin
       Definitions[Target].Decorations:=(Definitions[Target].Decorations or DecorationArrayStride) or DecorationLayout;
      end;
      else begin
      end;
     end;
    end;
    SpvOpMemberDecorate:begin
     Target:=aWords[Position+1];

     case aWords[Position+3] of
      SpvDecorationOffset:begin
       Definitions[Target].Decorations:=Definitions[Target].Decorations or DecorationLayout;
       inc(Definitions[Target].OffsetCount);
      end;
      SpvDecorationMatrixStride:begin
       Definitions[Target].Decorations:=Definitions[Target].Decorations or DecorationLayout;
      end;
      SpvDecorationNonWritable:begin
       Definitions[Target].Decorations:=Definitions[Target].Decorations or DecorationNonWritable;
      end;
      SpvDecorationNonReadable:begin
       Definitions[Target].Decorations:=Definitions[Target].Decorations or DecorationNonReadable;
      end;
      else begin
      end;
     end;
    end;
    SpvOpTypePointer:begin
     if ((Version=$00010000) and (aWords[Position+2]=SpvStorageStorageBuffer)) and
        ((Extensions.IndexOf('SPV_KHR_storage_buffer_storage_class')<0) and (Extensions.IndexOf('SPV_KHR_variable_pointers')<0)) then begin
      Fail('StorageBuffer pointers require SPV_KHR_storage_buffer_storage_class in SPIR-V 1.0');
      exit;
     end;
     if (aWords[Position+2]=SpvStoragePhysicalStorageBuffer) and
         not HasCapability(SpvCapabilityPhysicalStorageBufferAddresses) then begin
      Fail('A physical storage pointer requires PhysicalStorageBufferAddresses');
      exit;
     end;
    end;
    SpvOpConvertUToPtr:begin
     Target:=aWords[Position+1];
     if (Definitions[Target].Opcode<>SpvOpTypePointer) or
        (aWords[Definitions[Target].Word+2]<>SpvStoragePhysicalStorageBuffer) then begin
      Fail('A device address must convert to a physical storage pointer');
      exit;
     end;
     ID:=Definitions[aWords[Position+3]].ResultType;
     if (Definitions[ID].Opcode<>SpvOpTypeInt) or (aWords[Definitions[ID].Word+2]<>64) then begin
      Fail('Conversion to a physical storage pointer requires a 64-bit integer operand');
      exit;
     end;
    end;
    SpvOpAccessChain:begin

     // The variable a pointer points into
     ID:=aWords[Position+3];

     if Definitions[ID].Opcode=SpvOpVariable then begin
      Definitions[aWords[Position+2]].BaseVariable:=ID;
     end else begin
      Definitions[aWords[Position+2]].BaseVariable:=Definitions[ID].BaseVariable;
     end;
    end;

    SpvOpStore,SpvOpLoad,SpvOpAtomicLoad,SpvOpAtomicStore,SpvOpAtomicFAddEXT,SpvOpAtomicFMinEXT,SpvOpAtomicFMaxEXT,
    SpvOpAtomicExchange,SpvOpAtomicCompareExchange,SpvOpAtomicIAdd,SpvOpAtomicSMin..SpvOpAtomicXor:begin

     // No store to a buffer that is not written, no load from one that is not read, atomic operations on buffers and
     // shared arrays, their scope and semantics constants
     if Opcode in [SpvOpStore,SpvOpAtomicStore] then begin
      ID:=aWords[Position+1];
     end else begin
      ID:=aWords[Position+3];
     end;

     Target:=Definitions[ID].ResultType;
     if (Definitions[Target].Opcode=SpvOpTypePointer) and
        (aWords[Definitions[Target].Word+2]=SpvStoragePhysicalStorageBuffer) then begin
      if Opcode in [SpvOpStore,SpvOpLoad] then begin
       if Opcode=SpvOpStore then begin
        Other:=3;
       end else begin
        Other:=4;
       end;
       if (Count<>(Other+2)) or (aWords[Position+Other]<>SpvMemoryAccessAligned) then begin
        Fail('A physical storage access must specify Aligned and its byte alignment');
        exit;
       end;
       Operand:=aWords[(Position+Other)+1];
       if (Operand=0) or ((Operand and (Operand-1))<>0) then begin
        Fail('Physical storage alignment must be a power of two');
        exit;
       end;
      end;
     end;

     if Definitions[ID].Opcode<>SpvOpVariable then begin
      ID:=Definitions[ID].BaseVariable;
     end;

     StorageBuffer:=false;
     if (ID<>0) and (Definitions[ID].Storage in [SpvStorageStorageBuffer,SpvStorageUniform]) then begin
      Pointee:=aWords[Definitions[Definitions[ID].ResultType].Word+3];
      if Definitions[Pointee].Opcode in [SpvOpTypeArray,SpvOpTypeRuntimeArray] then begin
       Pointee:=aWords[Definitions[Pointee].Word+2];
      end;
      StorageBuffer:=(Definitions[ID].Storage=SpvStorageStorageBuffer) or ((Definitions[Pointee].Decorations and DecorationBufferBlock)<>0);
     end;

     if StorageBuffer then begin
      if (not (Opcode in [SpvOpLoad,SpvOpAtomicLoad])) and ((Definitions[Pointee].Decorations and DecorationNonWritable)<>0) then begin
       Fail('Instruction '+IntToStr(InstructionCount)+' writes to a buffer that is not written');
       exit;
      end;

      if (not (Opcode in [SpvOpStore,SpvOpAtomicStore])) and ((Definitions[Pointee].Decorations and DecorationNonReadable)<>0) then begin
       Fail('Instruction '+IntToStr(InstructionCount)+' reads from a buffer that is not read');
       exit;
      end;

     end;

     if not (Opcode in [SpvOpStore,SpvOpLoad]) then begin

      if ((Definitions[Target].Opcode<>SpvOpTypePointer) or
          ((aWords[Definitions[Target].Word+2]<>SpvStoragePhysicalStorageBuffer) and (aWords[Definitions[Target].Word+2]<>SpvStorageImage))) and
         ((not StorageBuffer) and ((ID=0) or ((Definitions[ID].Storage<>SpvStorageTaskPayloadWorkgroupEXT) and
          (Definitions[ID].Storage<>SpvStorageWorkgroup)))) then begin
       Fail('Instruction '+IntToStr(InstructionCount)+' is an atomic operation outside buffers and shared arrays');
       exit;
      end;

      // Validate the scope and memory semantics operands of the atomic instruction.
      Target:=aWords[Definitions[Target].Word+3];
      if (Definitions[Target].Opcode=SpvOpTypeInt) and (aWords[Definitions[Target].Word+2]=64) and
          not HasCapability(SpvCapabilityInt64Atomics) then begin
       Fail('A 64-bit atomic operation requires Int64Atomics');
       exit;
      end;
      for Other:=4-(2*ord(Opcode=SpvOpAtomicStore)) to (5+ord(Opcode=SpvOpAtomicCompareExchange))-(2*ord(Opcode=SpvOpAtomicStore)) do begin
       if Definitions[aWords[Position+Other]].Opcode<>SpvOpConstant then begin
        Fail('Instruction '+IntToStr(InstructionCount)+' has a scope or semantics that is no constant');
        exit;
       end;
      end;

     end;
    end;
    5056:begin
     if (not HasCapability(5055)) or (Extensions.IndexOf('SPV_KHR_shader_clock')<0) then begin
      Fail('OpReadClockKHR requires ShaderClockKHR and SPV_KHR_shader_clock');
      exit;
     end;
     Definition:=@Definitions[aWords[Position+3]];
     if (Definition^.Opcode<>SpvOpConstant) or not (aWords[Definition^.Word+3] in [1,3]) then begin
      Fail('OpReadClockKHR requires a constant Device or Subgroup scope');
      exit;
     end;
    end;
    5296:begin
     if (not HasCapability(5297)) or ((Extensions.IndexOf('SPV_NV_shader_subgroup_partitioned')<0) and
                                     (Extensions.IndexOf('SPV_EXT_shader_subgroup_partitioned')<0)) then begin
      Fail('OpGroupNonUniformPartitionEXT requires the subgroup partition extension and capability');
      exit;
     end;
    end;
    SpvOpControlBarrier,SpvOpMemoryBarrier:begin
     for Other:=1 to Count-1 do begin
      if Definitions[aWords[Position+Other]].Opcode<>SpvOpConstant then begin
       Fail('Instruction '+IntToStr(InstructionCount)+' has a scope or semantics that is no constant');
       exit;
      end;
     end;
    end;

    334..336,340..344,347,348,362..366,4431,
    SpvOpGroupNonUniformElect,SpvOpGroupNonUniformBallot,SpvOpGroupNonUniformIMul,SpvOpGroupNonUniformFMul,
    SpvOpGroupNonUniformBroadcast,SpvOpGroupNonUniformBroadcastFirst,SpvOpGroupNonUniformShuffle,SpvOpGroupNonUniformShuffleXor,
    SpvOpGroupNonUniformIAdd,SpvOpGroupNonUniformFAdd,SpvOpGroupNonUniformSMin,SpvOpGroupNonUniformUMin,SpvOpGroupNonUniformFMin,
    SpvOpGroupNonUniformSMax,SpvOpGroupNonUniformUMax,SpvOpGroupNonUniformFMax,SpvOpGroupNonUniformBitwiseAnd..SpvOpGroupNonUniformBitwiseXor:begin

     // The operations of subgroups with their capabilities, the scope a constant
     case Opcode of
      334..336:begin
       Target:=62;
      end;
      347,348:begin
       Target:=66;
      end;
      365,366:begin
       Target:=68;
      end;
      4431:begin
       Target:=6026;
      end;
      SpvOpGroupNonUniformElect:begin
       Target:=SpvCapabilityGroupNonUniform;
      end;
      340..344,SpvOpGroupNonUniformBallot,SpvOpGroupNonUniformBroadcast,SpvOpGroupNonUniformBroadcastFirst:begin
       Target:=SpvCapabilityGroupNonUniformBallot;
      end;
      SpvOpGroupNonUniformShuffle,SpvOpGroupNonUniformShuffleXor:begin
       Target:=SpvCapabilityGroupNonUniformShuffle;
      end;
      else begin
       if aWords[Position+4]=3 then begin
        Target:=67;
       end else begin
        Target:=SpvCapabilityGroupNonUniformArithmetic;
       end;
      end;
     end;

     if not (HasCapability(SpvCapabilityGroupNonUniform) and HasCapability(Target)) then begin
      Fail('Instruction '+IntToStr(InstructionCount)+' (opcode '+IntToStr(Opcode)+') is an operation of subgroups without its capabilities');
      exit;
     end;

     if Definitions[aWords[Position+3]].Opcode<>SpvOpConstant then begin
      Fail('Instruction '+IntToStr(InstructionCount)+' has a scope that is no constant');
      exit;
     end;
    end;
    SpvOpTypeAccelerationStructureKHR:begin
     if not ((HasCapability(SpvCapabilityRayTracingKHR) and (Extensions.IndexOf('SPV_KHR_ray_tracing')>=0)) or
             (HasCapability(SpvCapabilityRayQueryKHR) and (Extensions.IndexOf('SPV_KHR_ray_query')>=0))) then begin
      Fail('Acceleration structure type requires a ray tracing or ray query capability and extension');
      exit;
     end;
    end;
    4445,4446,4448,4449,5334:begin
     if (not HasCapability(SpvCapabilityRayTracingKHR)) or (Extensions.IndexOf('SPV_KHR_ray_tracing')<0) then begin
      Fail('Ray tracing instruction requires RayTracingKHR and SPV_KHR_ray_tracing');
      exit;
     end;
    end;
    SpvOpTypeRayQueryKHR,4473..4477,4479,6017..6020,6022..6025,6031,6032:begin
     if (not HasCapability(SpvCapabilityRayQueryKHR)) or (Extensions.IndexOf('SPV_KHR_ray_query')<0) then begin
      Fail('Ray query instruction requires RayQueryKHR and SPV_KHR_ray_query');
      exit;
     end;
    end;
    SpvOpTypeCooperativeMatrixKHR,SpvOpCooperativeMatrixLoadKHR,SpvOpCooperativeMatrixStoreKHR,SpvOpCooperativeMatrixMulAddKHR:begin
     if not HasCapability(SpvCapabilityCooperativeMatrixKHR) then begin
      Fail('Cooperative matrix instruction without its capability');
      exit;
     end;
    end;
    SpvOpSDot,SpvOpUDot:begin
     if not (HasCapability(SpvCapabilityDotProduct) and ((Count<6) or HasCapability(SpvCapabilityDotProductInput4x8BitPacked))) then begin
      Fail('Instruction '+IntToStr(InstructionCount)+' is an integer dot product without its capabilities');
      exit;
     end;
    end;
    else begin
    end;
   end;

   // The structure of the functions
   if InBlock and (Opcode<>SpvOpPhi) then begin
    PhiAllowed:=false;
   end;
   case Opcode of
    SpvOpFunction:begin
     if InFunction then begin
      Fail('A function inside a function');
      exit;
     end;

     InFunction:=true;
     InBlock:=false;
     FirstBlock:=true;
     AfterParameters:=false;
     inc(FunctionNumber);
     Definitions[aWords[Position+2]].Function_:=FunctionNumber;
    end;
    SpvOpFunctionParameter:begin
     if ((not InFunction) or AfterParameters) or InBlock then begin
      Fail('A parameter not right after its function');
      exit;
     end;
    end;
    SpvOpFunctionEnd:begin
     if (not InFunction) or InBlock then begin
      Fail('A function ends inside a block or outside a function');
      exit;
     end;

     InFunction:=false;
    end;
    SpvOpLabel:begin
     if (not InFunction) or InBlock then begin
      Fail('A label outside a function or inside a block that has not ended');
      exit;
     end;

     if AfterParameters then begin
      FirstBlock:=false;
     end;

     AfterParameters:=true;
     InBlock:=true;
     BlockWords:=0;
     CurrentLabel:=aWords[Position+1];
     Definitions[CurrentLabel].Function_:=FunctionNumber;
     PhiAllowed:=not FirstBlock;
    end;
    SpvOpPhi:begin
     if ((not InBlock) or not PhiAllowed) or ((Count<5) or not odd(Count)) then begin
      Fail('A phi requires value/parent pairs at the start of a non-entry block');
      exit;
     end;
     if Definitions[aWords[Position+1]].Opcode=SpvOpTypeVoid then begin
      Fail('A phi requires a non-void result type');
      exit;
     end;
     HasPhi:=true;
    end;
    4448,4449,SpvOpEmitMeshTasksEXT,SpvOpBranch,SpvOpBranchConditional,SpvOpSwitch,SpvOpReturn,SpvOpReturnValue,SpvOpKill,SpvOpUnreachable:begin
     if not InBlock then begin
      Fail('Instruction '+IntToStr(InstructionCount)+' ends a block outside one');
      exit;
     end;

    if (PendingMerge=SpvOpSelectionMerge) and not (Opcode in [SpvOpBranchConditional,SpvOpSwitch]) then begin
      Fail('A selection merge not right before a conditional branch');
      exit;
     end;

    if (PendingMerge=SpvOpLoopMerge) and not (Opcode in [SpvOpBranch,SpvOpBranchConditional]) then begin
      Fail('A loop merge not right before a branch');
      exit;
     end;

     if Opcode=SpvOpBranch then begin
      BranchTo(aWords[Position+1],CurrentLabel);
     end else if Opcode=SpvOpBranchConditional then begin
      BranchTo(aWords[Position+2],CurrentLabel);
      BranchTo(aWords[Position+3],CurrentLabel);
     end else if Opcode=SpvOpSwitch then begin
      if (Count<3) or ((Count mod 2)=0) then begin
       Fail('A switch requires a selector, a default target and literal/label pairs');
       exit;
      end;
      Operand:=Position+2;
      while Operand<(Position+Count) do begin
       ID:=aWords[Operand];
       if (ID=0) or (ID>=Bound) then begin
        Fail('Invalid switch target');
        exit;
       end;
       BranchTo(ID,CurrentLabel);
       inc(Operand,2);
      end;
     end;

     PendingMerge:=0;
     InBlock:=false;
    end;
    else begin
     if InFunction then begin

      if not InBlock then begin
       Fail('Instruction '+IntToStr(InstructionCount)+' (opcode '+IntToStr(Opcode)+') stands outside a block');
       exit;
      end;

      if PendingMerge<>0 then begin
       Fail('A merge instruction not right before its branch');
       exit;
      end;

      if (Opcode=SpvOpVariable) and ((not FirstBlock) or (BlockWords>0)) then begin
       Fail('A variable of a function not at the start of its first block');
       exit;
      end;

      if Opcode in [SpvOpSelectionMerge,SpvOpLoopMerge] then begin

       PendingMerge:=Opcode;
       BranchTo(aWords[Position+1]);

       if Opcode=SpvOpLoopMerge then begin
        BranchTo(aWords[Position+2]);
       end;

      end else if Opcode<>SpvOpVariable then begin
       inc(BlockWords);
      end;

     end;
    end;
   end;

   inc(Position,Count);
   inc(InstructionCount);

  end;

  // At the end: the last function ended, a memory model seen
  if InFunction then begin
   Fail('The last function has no end');
   exit;
  end;

  if not SeenMemoryModel then begin
   Fail('No memory model');
   exit;
  end;

  // Every ID named is given somewhere
  for Index:=0 to CountReferences-1 do begin
   if Definitions[ReferenceIDs[Index]].Position<0 then begin
    Fail('Instruction '+IntToStr(ReferenceInstructions[Index])+' names the ID '+IntToStr(ReferenceIDs[Index])+', which is given nowhere');
    exit;
   end;
  end;

  // Every branch to a label of its own function
  for Index:=0 to CountBranches-1 do begin
   if (Definitions[BranchTargets[Index]].Opcode<>SpvOpLabel) or (Definitions[BranchTargets[Index]].Function_<>BranchFunctions[Index]) then begin
    Fail('Instruction '+IntToStr(BranchInstructions[Index])+' branches to '+IntToStr(BranchTargets[Index])+', which is no label of its function');
    exit;
   end;
  end;

  if HasPhi and not CheckPhis then begin
   exit;
  end;

  // The extensions of what the version has not in its core
  if HasCapability(SpvCapabilityCooperativeMatrixKHR) and
      ((Extensions.IndexOf('SPV_KHR_cooperative_matrix')<0) or not HasCapability(SpvCapabilityVulkanMemoryModel)) then begin
   Fail('CooperativeMatrixKHR without its extension or the Vulkan memory model capability');
   exit;
  end;

  if (HasCapability(SpvCapabilityVulkanMemoryModel) and (Version<$00010500)) and (Extensions.IndexOf('SPV_KHR_vulkan_memory_model')<0) then begin
   Fail('VulkanMemoryModel before SPIR-V 1.5 without the extension SPV_KHR_vulkan_memory_model');
   exit;
  end;

  if (HasCapability(SpvCapabilityStorageBuffer8BitAccess) and (Version<$00010500)) and (Extensions.IndexOf('SPV_KHR_8bit_storage')<0) then begin
   Fail('StorageBuffer8BitAccess before SPIR-V 1.5 without the extension SPV_KHR_8bit_storage');
   exit;
  end;

  if (HasCapability(SpvCapabilityDotProduct) and (Version<$00010600)) and (Extensions.IndexOf('SPV_KHR_integer_dot_product')<0) then begin
   Fail('DotProduct before SPIR-V 1.6 without the extension SPV_KHR_integer_dot_product');
   exit;
  end;

  // The resources and the constants: by their storage classes and kinds, with their decorations
  for Index:=1 to Bound-1 do begin

   Definition:=@Definitions[Index];

   if (Definition^.Decorations and (DecorationBlock or DecorationBufferBlock))=(DecorationBlock or DecorationBufferBlock) then begin
    Fail('A structure cannot have both Block and BufferBlock');
    exit;
   end;
   case Definition^.Opcode of
    SpvOpVariable:begin
     Pointee:=aWords[Definitions[Definition^.ResultType].Word+3];
     if (Definition^.Storage in [SpvStorageUniform,SpvStorageUniformConstant,SpvStorageStorageBuffer]) and
        (Definitions[Pointee].Opcode in [SpvOpTypeArray,SpvOpTypeRuntimeArray]) then begin
      Pointee:=aWords[Definitions[Pointee].Word+2];
     end;

     case Definition^.Storage of
      SpvStorageUniform,SpvStorageStorageBuffer,SpvStoragePushConstant:begin
       if (Definitions[Pointee].Opcode<>SpvOpTypeStruct) or
          (((Definitions[Pointee].Decorations and DecorationBlock)=0) and
           ((Definition^.Storage<>SpvStorageUniform) or ((Definitions[Pointee].Decorations and DecorationBufferBlock)=0))) then begin
        Fail('The variable '+IntToStr(Index)+' of a buffer or of the push constants is no block');
        exit;
       end;

       if Definitions[Pointee].OffsetCount<>(TGUSLInt64(aWords[Definitions[Pointee].Word] shr 16)-2) then begin
        Fail('The block '+IntToStr(Pointee)+' has members without offsets');
        exit;
       end;

       if (Definition^.Storage in [SpvStorageUniform,SpvStorageStorageBuffer]) and
          ((Definition^.Decorations and (DecorationBinding or DecorationDescriptorSet))<>(DecorationBinding or DecorationDescriptorSet)) then begin
        Fail('The buffer '+IntToStr(Index)+' has no descriptor set or no binding');
        exit;
       end;
      end;
      SpvStorageUniformConstant:begin
       if (((Definitions[Pointee].Opcode<>SpvOpTypeAccelerationStructureKHR) and (Definitions[Pointee].Opcode<>4163)) and
           not (Definitions[Pointee].Opcode in [SpvOpTypeImage,SpvOpTypeSampler,SpvOpTypeSampledImage])) or
          ((Definition^.Decorations and (DecorationBinding or DecorationDescriptorSet))<>(DecorationBinding or DecorationDescriptorSet)) then begin
        Fail('Invalid UniformConstant descriptor');
        exit;
       end;
      end;
      4172,4491:begin
       if (Definitions[Pointee].Opcode<>SpvOpTypeImage) or
          ((Definition^.Storage=4172) and ((aWords[Definitions[Pointee].Word+3]<>4173) or ((Definition^.Decorations and DecorationLocation)=0))) then begin
        Fail('Invalid tile image declaration');
        exit;
       end;
      end;
      SpvStorageShaderRecordBufferKHR:begin
       if (Definitions[Pointee].Decorations and DecorationBlock)=0 then begin
        Fail('Shader record storage requires a block');
        exit;
       end;
      end;
      SpvStorageCallableDataKHR,SpvStorageIncomingCallableDataKHR,SpvStorageRayPayloadKHR,SpvStorageIncomingRayPayloadKHR,SpvStorageHitAttributeKHR,
      SpvStorageTaskPayloadWorkgroupEXT,SpvStorageWorkgroup,SpvStoragePrivate,SpvStorageFunction,5385,5411:begin
       if HasLayout(Pointee) then begin
        Fail('The variable '+IntToStr(Index)+' of shared, private or function storage has an explicit layout');
        exit;
       end;
      end;
      SpvStorageInput,SpvStorageOutput:begin
       if (Definition^.Decorations and (DecorationLocation or DecorationBuiltIn))=0 then begin
        Fail('A shader interface variable requires a Location or BuiltIn decoration');
        exit;
       end;
      end;
      else begin
       Fail('The variable '+IntToStr(Index)+' has a storage class the shading language does not write');
       exit;
      end;
     end;

    end;
    SpvOpTypeRuntimeArray:begin
     Pointee:=aWords[Definition^.Word+2];
     if ((Definition^.Decorations and DecorationArrayStride)=0) and
        (((Definitions[Pointee].Decorations and (DecorationBlock or DecorationBufferBlock))=0) and (Definitions[Pointee].Opcode<>4163)) and
       not (Definitions[Pointee].Opcode in [SpvOpTypeImage,SpvOpTypeSampler,SpvOpTypeSampledImage]) then begin
      Fail('The runtime array '+IntToStr(Index)+' has no stride');
      exit;
     end;
    end;
    SpvOpSpecConstantTrue,SpvOpSpecConstantFalse,SpvOpSpecConstant:begin
     if Definition^.SpecID<0 then begin
      Fail('The spec constant '+IntToStr(Index)+' has no SpecId');
      exit;
     end;

     // Check specialization identifiers for duplicates.
     for Other:=Index+1 to Bound-1 do begin
      if Definitions[Other].SpecID=Definition^.SpecID then begin
       Fail('The spec constants '+IntToStr(Index)+' and '+IntToStr(Other)+' have the same SpecId');
       exit;
      end;
     end;
    end;
    else begin
    end;
   end;

    if (Definition^.BuiltIn=SpvBuiltInWorkgroupSize) and not (Definition^.Opcode in [SpvOpConstantComposite,SpvOpSpecConstantComposite]) then begin
    Fail('The built-in WorkgroupSize decorates '+IntToStr(Index)+', which is no composite constant');
    exit;
   end;

  end;

  // Check execution modes and the stage interface for every entry.
  Position:=5;

  while Position<length(aWords) do begin

   Opcode:=aWords[Position] and $ffff;
   Count:=aWords[Position] shr 16;

   if Opcode=SpvOpEntryPoint then begin

    Model:=aWords[Position+1];
    if (not (Model in [SpvExecutionModelVertex,SpvExecutionModelFragment,SpvExecutionModelGLCompute])) and
       (Model<>SpvExecutionModelTaskEXT) and (Model<>SpvExecutionModelMeshEXT) and ((Model<SpvRayGenKHR) or (Model>SpvCallableKHR)) then begin
     Fail('Unsupported shader execution model');
     exit;
    end;

    RayStage:=(Model>=SpvRayGenKHR) and (Model<=SpvCallableKHR);
  if RayStage and (((Version<$00010400) or not HasCapability(SpvCapabilityRayTracingKHR)) or
                     (Extensions.IndexOf('SPV_KHR_ray_tracing')<0)) then begin
     Fail('Missing ray tracing pipeline capability, extension or version');
     exit;
    end;
    MeshStage:=Model=SpvExecutionModelMeshEXT;
    WorkgroupStage:=(MeshStage or (Model=SpvExecutionModelTaskEXT)) or (Model=SpvExecutionModelGLCompute);
    if (MeshStage or (Model=SpvExecutionModelTaskEXT)) and
     (((Version<$00010400) or not HasCapability(SpvCapabilityMeshShadingEXT)) or
        (Extensions.IndexOf('SPV_EXT_mesh_shader')<0)) then begin
     Fail('Task and mesh stages require SPIR-V 1.4 and SPV_EXT_mesh_shader with MeshShadingEXT');
     exit;
    end;
    if Definitions[aWords[Position+2]].Opcode<>SpvOpFunction then begin
     Fail('An entry point names no function');
     exit;
    end;
    if (HasFragmentOperations and (Model<>SpvExecutionModelFragment)) and CallsFragmentOperation(aWords[Position+2]) then begin
     Fail('Fragment termination and derivatives require a fragment entry point');
     exit;
    end;

    // Vertex needs no mode, fragment requires OriginUpperLeft, and compute requires a workgroup size.
    Found:=(Model=SpvExecutionModelVertex) or RayStage;
    SeenTopology:=false;
    SeenVertices:=false;
    SeenPrimitives:=false;
    EarlyTests:=false;
    PostDepthCoverage:=false;
    Other:=5;

    while Other<length(aWords) do begin
     if (((aWords[Other] and $ffff)=SpvOpExecutionMode) or ((aWords[Other] and $ffff)=331)) and
        (aWords[Other+1]=aWords[Position+2]) then begin
      Mode:=aWords[Other+2];
      if ((WorkgroupStage and ((Mode=SpvExecutionModeLocalSize) or (Mode=SpvExecutionModeLocalSizeID))) and ((aWords[Other] shr 16)=6)) or
         (((Model=SpvExecutionModelGLCompute) and (Mode=4490)) and ((aWords[Other] shr 16)=6)) or
         (((Model=SpvExecutionModelFragment) and (Mode=SpvExecutionModeOriginUpperLeft)) and ((aWords[Other] shr 16)=3)) then begin
       Found:=true;
      end else if ((Model=SpvExecutionModelVertex) and (Mode=SpvExecutionModeXfb)) and
                  (((aWords[Other] shr 16)=3) and HasCapability(SpvCapabilityTransformFeedback)) then begin
       // Transform feedback may accompany a vertex entry point.
      end else if ((Model=SpvExecutionModelFragment) and ((Mode in [9,12,14..16]) or ((Mode>=5366) and (Mode<=5369)))) and
                  ((aWords[Other] shr 16)=3) then begin
       // Early tests, conservative depth and interlock modes accompany OriginUpperLeft.
       EarlyTests:=EarlyTests or (Mode=9);
      end else if ((Model=SpvExecutionModelFragment) and (Mode=4446)) and
                  (((aWords[Other] shr 16)=3) and (HasCapability(4447) and (Extensions.IndexOf('SPV_KHR_post_depth_coverage')>=0))) then begin
       PostDepthCoverage:=true;
      end else if ((Model=SpvExecutionModelFragment) and (Mode=5027)) and
                  (((aWords[Other] shr 16)=3) and (HasCapability(5013) and (Extensions.IndexOf('SPV_EXT_shader_stencil_export')>=0))) then begin
       // A fragment invocation may replace the stencil reference written by the host.
      end else if ((Mode>=4459) and (Mode<=4463)) and ((aWords[Other] shr 16)=4) then begin
       if not (aWords[Other+3] in [16,32,64]) then begin
        Fail('A floating-point execution mode requires a width of 16, 32 or 64');
        exit;
       end;
      end else if ((Mode=4421) or (Mode=6023)) and ((aWords[Other] shr 16)=3) then begin
       // Uniform control flow and maximal reconvergence modify the entry as a whole.
      end else if ((Model=SpvExecutionModelFragment) and
                   (((Mode>=4169) and (Mode<=4171)) or (Mode=4489) or (Mode=5017) or ((Mode>=5079) and (Mode<=5084)) or
                    (Mode=5089) or (Mode=5370) or (Mode=5371))) or
                  (WorkgroupStage and ((Mode=5289) or (Mode=5290))) or
                  ((Model=SpvExecutionModelGLCompute) and (((Mode>=5069) and (Mode<=5073)) or (Mode=5077) or (Mode=5102))) or
                  ((Mode=5088) or (Mode=5427) or (Mode=6028) or (Mode=6031)) then begin
       // Extension modes have already had their operand layouts checked against the grammar.
      end else if ((MeshStage and (Mode=SpvExecutionModeOutputVertices)) and ((aWords[Other] shr 16)=4)) and
                  not SeenVertices then begin
       SeenVertices:=aWords[Other+3]>0;
      end else if ((MeshStage and (Mode=SpvExecutionModeOutputPrimitivesEXT)) and ((aWords[Other] shr 16)=4)) and
                  not SeenPrimitives then begin
       SeenPrimitives:=aWords[Other+3]>0;
      end else if ((MeshStage and ((aWords[Other] shr 16)=3)) and not SeenTopology) and
                  (((Mode=SpvMeshTopologyModes[TGUSLTopology.Points]) or (Mode=SpvMeshTopologyModes[TGUSLTopology.Lines])) or
                   (Mode=SpvMeshTopologyModes[TGUSLTopology.Triangles])) then begin
       SeenTopology:=true;
      end else begin
       Fail('Invalid execution mode for this shader stage');
       exit;
      end;
     end;

     inc(Other,aWords[Other] shr 16);
    end;

    if MeshStage and not ((SeenTopology and SeenVertices) and SeenPrimitives) then begin
     Fail('A mesh stage requires a topology and positive vertex and primitive limits');
     exit;
    end;
    if PostDepthCoverage and not EarlyTests then begin
     Fail('PostDepthCoverage requires EarlyFragmentTests');
     exit;
    end;
    if not Found then begin
     if Model=SpvExecutionModelFragment then begin
      Fail('A fragment entry point requires OriginUpperLeft');
     end else begin
      Fail('An entry point of GLCompute without a workgroup size');
     end;
     exit;
    end;

    // The interface after the name, a string whose last word ends in a zero byte
    Operand:=Position+3;

    while (Operand<(Position+Count)) and ((aWords[Operand] shr 24)<>0) do begin
     inc(Operand);
    end;

    inc(Operand);

    for Other:=Operand to (Position+Count)-1 do begin

     ID:=aWords[Other];

     if ((Definitions[ID].Opcode<>SpvOpVariable) or (Definitions[ID].Function_>=0)) or
       ((Version<$00010400) and not (Definitions[ID].Storage in [SpvStorageInput,SpvStorageOutput])) then begin
      Fail('An entry point names '+IntToStr(ID)+' in its interface, which is no global variable it may name');
      exit;
     end;

     Definition:=@Definitions[ID];
     if ((Definition^.Decorations and DecorationLocation)<>0) and
        ((Model=SpvExecutionModelGLCompute) or (Model=SpvExecutionModelTaskEXT) or ((Definition^.Decorations and DecorationBuiltIn)<>0)) then begin
      Fail('Unexpected Location decoration in the entry point interface');
      exit;
     end;
     if (Definition^.Decorations and DecorationBuiltIn)<>0 then begin
      if not GUSLRegistryBuiltinAllowed(Definition^.BuiltIn,Model,Definition^.Storage) then begin
       Fail('Built-in '+IntToStr(Definition^.BuiltIn)+' is unavailable in this stage or storage class');
       exit;
      end;
     end;

    end;

    // Collect the globals required by the entry point interface.
    for Index:=0 to CountFunctionGlobals-1 do begin

     ID:=FunctionGlobals[Index];

     if (Version>=$00010400) or (Definitions[ID].Storage in [SpvStorageInput,SpvStorageOutput]) then begin

      Found:=false;

      for Other:=Operand to (Position+Count)-1 do begin
       if aWords[Other]=ID then begin
        Found:=true;
        break;
       end;
      end;

      if not Found then begin
       Fail('The global variable '+IntToStr(ID)+' is used but not in the interface of the entry point');
       exit;
      end;

     end;

    end;

   end;

   inc(Position,Count);

  end;

  result:=true;

 finally
  FreeAndNil(Extensions);
  aMessage:=aMessage_;
 end;

end;

end.
