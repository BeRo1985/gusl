(******************************************************************************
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
 *****************************************************************************)

unit GUSL.ShaderLanguage.SPIRVOptimizer;
{$i GUSL.inc}

// Dead result elimination for the SPIR-V instructions emitted by GUSL.

interface

uses GUSL.Types,
     GUSL.ShaderLanguage.SPIRV;

// Returns the generated module with unused, side-effect-free calculations removed.
function GUSLOptimizeSPIRV(const aWords:TGUSLWords):TGUSLWords;

implementation

// These instructions only compute an SSA value. Everything else is retained, including all loads.
function IsPureCalculation(const aOpcode:TGUSLUInt32):boolean;
begin
 case aOpcode of
  SpvOpAccessChain,SpvOpVectorExtractDynamic,SpvOpVectorShuffle,SpvOpCompositeConstruct,SpvOpCompositeExtract,
  SpvOpTranspose,SpvOpConvertFToU,SpvOpConvertFToS,SpvOpConvertSToF,SpvOpConvertUToF,SpvOpUConvert,SpvOpSConvert,
  SpvOpFConvert,SpvOpConvertUToPtr,SpvOpBitcast,SpvOpSNegate,SpvOpFNegate,SpvOpIAdd,SpvOpFAdd,SpvOpISub,SpvOpFSub,SpvOpIMul,
  SpvOpFMul,SpvOpUDiv,SpvOpSDiv,SpvOpFDiv,SpvOpUMod,SpvOpSRem,SpvOpFMod,SpvOpVectorTimesScalar,
  SpvOpMatrixTimesScalar,SpvOpVectorTimesMatrix,SpvOpMatrixTimesVector,SpvOpMatrixTimesMatrix,SpvOpDot,SpvOpAny,
  SpvOpAll,SpvOpLogicalEqual,SpvOpLogicalNotEqual,SpvOpLogicalOr,SpvOpLogicalAnd,SpvOpLogicalNot,SpvOpSelect,
  SpvOpIEqual,SpvOpINotEqual,SpvOpUGreaterThan,SpvOpSGreaterThan,SpvOpUGreaterThanEqual,SpvOpSGreaterThanEqual,
  SpvOpULessThan,SpvOpSLessThan,SpvOpULessThanEqual,SpvOpSLessThanEqual,SpvOpFOrdEqual,SpvOpFUnordNotEqual,
  SpvOpFOrdLessThan,SpvOpFOrdGreaterThan,SpvOpFOrdLessThanEqual,SpvOpFOrdGreaterThanEqual,SpvOpShiftRightLogical,
  SpvOpShiftRightArithmetic,SpvOpShiftLeftLogical,SpvOpBitwiseOr,SpvOpBitwiseXor,SpvOpBitwiseAnd,SpvOpNot,
  SpvOpBitFieldSExtract,SpvOpBitFieldUExtract,SpvOpPhi:begin
   result:=true;
  end;
  else begin
   result:=false;
  end;
 end;
end;

function GUSLOptimizeSPIRV(const aWords:TGUSLWords):TGUSLWords;
type TGUSLDefinition=record
      Offset:TGUSLInt32;
      Live:boolean;
     end;
     TGUSLDefinitions=array of TGUSLDefinition;
var Definitions:TGUSLDefinitions;
    Pending:TGUSLInt32DynamicArray;
    Optimized:TGUSLWords;
    Offset,WordCount,OutputOffset,DeadWords,PendingCount:TGUSLInt32;
    Opcode,ResultID:TGUSLUInt32;

 // An ID enters the worklist once, when an instruction first requires its result.
 procedure Mark(const aID:TGUSLUInt32);
 var DefinitionOffset:TGUSLInt32;
 begin
  if aID<TGUSLUInt32(length(Definitions)) then begin
   DefinitionOffset:=Definitions[aID].Offset;
  if (DefinitionOffset<>0) and not Definitions[aID].Live then begin
    Definitions[aID].Live:=true;
    dec(DeadWords,aWords[DefinitionOffset] shr 16);
    Pending[PendingCount]:=DefinitionOffset;
    inc(PendingCount);
   end;
  end;
 end;

 // Types, scalar literals and execution modes cannot consume a function-local calculation.
 // Unknown operands are treated as potential IDs, so new extensions can keep a value live.
 procedure MarkOperands(const aOffset,aCount:TGUSLInt32;const aOpcode:TGUSLUInt32;const aPure:boolean);
 var First,Limit,Index:TGUSLInt32;
 begin
  First:=1;
  Limit:=aCount;
  if aPure then begin
   First:=3;
   case aOpcode of
    SpvOpCompositeExtract:begin
     Limit:=4;
    end;
    SpvOpVectorShuffle:begin
     Limit:=5;
    end;
    else begin
    end;
   end;
  end else begin
   case aOpcode of
    SpvOpCapability,SpvOpExtension,SpvOpExtInstImport,SpvOpMemoryModel,SpvOpEntryPoint,SpvOpExecutionMode,
    SpvOpTypeVoid..SpvOpTypeFunction,SpvOpConstantTrue..SpvOpConstantComposite,
    SpvOpSpecConstantTrue..SpvOpSpecConstantComposite:begin
     exit;
    end;
    SpvOpName,SpvOpMemberName:begin
     Limit:=2;
    end;
    SpvOpDecorate,SpvOpMemberDecorate:begin
     // Bindings, offsets and other layout literals may coincide with an unrelated result ID.
     if aOpcode=SpvOpDecorate then begin
      Index:=2;
     end else begin
      Index:=3;
     end;
     if Index<aCount then begin
      case aWords[aOffset+Index] of
       SpvDecorationSpecID,SpvDecorationBlock,SpvDecorationColMajor,SpvDecorationArrayStride,
       SpvDecorationMatrixStride,SpvDecorationBuiltIn,SpvDecorationFlat,SpvDecorationNonWritable,
       SpvDecorationNonReadable,SpvDecorationLocation,SpvDecorationBinding,SpvDecorationDescriptorSet,
       SpvDecorationOffset,SpvDecorationPerPrimitiveEXT:begin
        Limit:=2;
       end;
       else begin
       end;
      end;
     end;
    end;
    else begin
    end;
   end;
  end;
  if Limit>aCount then begin
   Limit:=aCount;
  end;
  for Index:=First to Limit-1 do begin
   Mark(aWords[aOffset+Index]);
  end;
 end;

begin

 // The writer uses dense IDs. Malformed instruction lengths are left for the validator.
 result:=aWords;
 if (length(aWords)<5) or (length(aWords)>high(TGUSLInt32)) then begin
  exit;
 end;
 if ((aWords[0]<>SpvMagic) or (aWords[3]=0)) or (aWords[3]>TGUSLUInt32(length(aWords))) then begin
  exit;
 end;
 SetLength(Definitions,aWords[3]);
 DeadWords:=0;
 Offset:=5;
 while Offset<length(aWords) do begin
  WordCount:=aWords[Offset] shr 16;
  if (WordCount=0) or (WordCount>(length(aWords)-Offset)) then begin
   exit;
  end;
  Opcode:=aWords[Offset] and $ffff;
  if IsPureCalculation(Opcode) then begin
   if (WordCount<3) or ((WordCount=3) and (Opcode<>SpvOpCompositeConstruct)) then begin
    exit;
   end;
   if (Opcode=SpvOpVectorShuffle) and (WordCount<5) then begin
    exit;
   end;
   ResultID:=aWords[Offset+2];
   if (ResultID=0) or (ResultID>=aWords[3]) then begin
    exit;
   end;
   if Definitions[ResultID].Offset<>0 then begin
    exit;
   end;
   Definitions[ResultID].Offset:=Offset;
   inc(DeadWords,WordCount);
  end;
  inc(Offset,WordCount);
 end;
 if DeadWords=0 then begin
  exit;
 end;

 // Control flow, memory operations, calls and metadata root the dependency graph.
 SetLength(Pending,length(Definitions));
 PendingCount:=0;
 Offset:=5;
 while Offset<length(aWords) do begin
  WordCount:=aWords[Offset] shr 16;
  Opcode:=aWords[Offset] and $ffff;
  if not IsPureCalculation(Opcode) then begin
   MarkOperands(Offset,WordCount,Opcode,false);
  end;
  inc(Offset,WordCount);
 end;
 while PendingCount>0 do begin
  dec(PendingCount);
  Offset:=Pending[PendingCount];
  MarkOperands(Offset,aWords[Offset] shr 16,aWords[Offset] and $ffff,true);
 end;
 if DeadWords=0 then begin
  exit;
 end;

 // The surviving instructions keep their IDs, order, decorations and original header bound.
 SetLength(Optimized,length(aWords)-DeadWords);
 Move(aWords[0],Optimized[0],5*SizeOf(TGUSLUInt32));
 Offset:=5;
 OutputOffset:=5;
 while Offset<length(aWords) do begin
  WordCount:=aWords[Offset] shr 16;
  if (not IsPureCalculation(aWords[Offset] and $ffff)) or Definitions[aWords[Offset+2]].Live then begin
   Move(aWords[Offset],Optimized[OutputOffset],WordCount*SizeOf(TGUSLUInt32));
   inc(OutputOffset,WordCount);
  end;
  inc(Offset,WordCount);
 end;
 result:=Optimized;

end;

end.
