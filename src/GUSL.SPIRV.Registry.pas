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


unit GUSL.SPIRV.Registry;
{$i GUSL.inc}

interface

uses SysUtils,GUSL.Types;

type { TGUSLRegistryOp }

     TGUSLRegistryOp=record
      Name:PAnsiChar;
      Code:TGUSLUInt32;
      Group:PAnsiChar;
      Operands:PAnsiChar;
      Shape:PAnsiChar;
      ExtendedOperands:boolean;
      Capabilities:PAnsiChar;
      Extensions:PAnsiChar;
      Version:TGUSLInt32;
     end;

     { TGUSLRegistryEnum }

     TGUSLRegistryEnum=record
      Name:PAnsiChar;
      Code:TGUSLUInt32;
      Group:PAnsiChar;
      Operands:PAnsiChar;
      Baseline:boolean;
      Capabilities:PAnsiChar;
      Extensions:PAnsiChar;
      Version:TGUSLInt32;
     end;

     { TGUSLRegistryBuiltin }

     TGUSLRegistryBuiltin=record
      Code:TGUSLUInt32;
      Inputs:TGUSLUInt32;
      Outputs:TGUSLUInt32;
      Uniforms:TGUSLUInt32;
     end;

{$i GUSL.SPIRV.Registry.inc}

function GUSLRegistryOpcode(const aName:TGUSLUTF8String;const aCode:TGUSLInt64=-1):TGUSLInt32;
function GUSLRegistryOperand(const aGroup,aName:TGUSLUTF8String;const aCode:TGUSLInt64=-1):TGUSLInt32;
function GUSLRegistryNext(var aList:TGUSLUTF8String):TGUSLUTF8String;
function GUSLRegistryCallable(const aIndex:TGUSLInt32):boolean;
function GUSLRegistryTakeOperand(var aList:TGUSLUTF8String):TGUSLUTF8String;
function GUSLRegistryNeedsOperand(const aList:TGUSLUTF8String):boolean;
function GUSLRegistryBuiltinAllowed(const aBuiltin,aModel,aStorage:TGUSLUInt32):boolean;
function GUSLRegistryEnumerants(const aGroup:TGUSLUTF8String;const aWord:TGUSLUInt32;out aIndices:TGUSLInt32DynamicArray;
                                out aOperands:TGUSLUTF8String):boolean;

implementation

function GUSLRegistryOpcode(const aName:TGUSLUTF8String;const aCode:TGUSLInt64):TGUSLInt32;
var Index,First,Last:TGUSLInt32;
begin
 // Binary lookup is used for every binary instruction. Source names are resolved once per declaration.
 if aCode>=0 then begin
  First:=0;
  Last:=length(GUSLRegistryOps);
  while First<Last do begin
   Index:=First+((Last-First) shr 1);
   if GUSLRegistryOps[Index].Code<aCode then begin
    First:=Index+1;
   end else begin
    Last:=Index;
   end;
  end;
  if (First<length(GUSLRegistryOps)) and (GUSLRegistryOps[First].Code=aCode) then begin
   result:=First;
  end else begin
   result:=-1;
  end;
  exit;
 end;
 for Index:=0 to high(GUSLRegistryOps) do begin
  if TGUSLUTF8String(GUSLRegistryOps[Index].Name)=aName then begin
   result:=Index;
   exit;
  end;
 end;
 result:=-1;
end;

function GUSLRegistryOperand(const aGroup,aName:TGUSLUTF8String;const aCode:TGUSLInt64):TGUSLInt32;
var Index:TGUSLInt32;
begin
 result:=-1;
 for Index:=0 to high(GUSLRegistryEnums) do begin
  if ((aGroup='') or (aGroup=TGUSLUTF8String(GUSLRegistryEnums[Index].Group))) and
     ((GUSLRegistryEnums[Index].Code=aCode) or (aName=TGUSLUTF8String(GUSLRegistryEnums[Index].Name))) then begin
   if aGroup<>'' then begin
    result:=Index;
    exit;
   end;
   if (result>=0) and (GUSLRegistryEnums[Index].Code<>GUSLRegistryEnums[result].Code) then begin
    result:=-1;
    exit;
   end;
   result:=Index;
  end;
 end;
end;

// Operand and requirement lists are small and have no empty elements.
function GUSLRegistryNext(var aList:TGUSLUTF8String):TGUSLUTF8String;
var Separator:TGUSLInt32;
begin
 Separator:=pos(',',aList);
 if Separator=0 then begin
  result:=aList;
  aList:='';
 end else begin
  result:=copy(aList,1,Separator-1);
  delete(aList,1,Separator);
 end;
end;

function GUSLRegistryTakeOperand(var aList:TGUSLUTF8String):TGUSLUTF8String;
var Remaining:TGUSLUTF8String;
begin
 Remaining:=aList;
 result:=GUSLRegistryNext(Remaining);
 if result<>'' then begin
  if result[length(result)]<>'*' then begin
   aList:=Remaining;
  end;
  if result[length(result)] in ['?','*'] then begin
   SetLength(result,length(result)-1);
  end;
 end;
end;

function GUSLRegistryNeedsOperand(const aList:TGUSLUTF8String):boolean;
var Remaining,Kind:TGUSLUTF8String;
begin
 Remaining:=aList;
 result:=false;
 while Remaining<>'' do begin
  Kind:=GUSLRegistryNext(Remaining);
  if not (Kind[length(Kind)] in ['?','*']) then begin
   result:=true;
   exit;
  end;
 end;
end;

function GUSLRegistryEnumerants(const aGroup:TGUSLUTF8String;const aWord:TGUSLUInt32;out aIndices:TGUSLInt32DynamicArray;
                                out aOperands:TGUSLUTF8String):boolean;
var Remaining,Bit:TGUSLUInt32;
    Index,Count:TGUSLInt32;
    Mask:boolean;
    Additional:TGUSLUTF8String;
begin

 aOperands:='';
 aIndices:=nil;
 Mask:=pos(','+aGroup+',',GUSLRegistryBitGroups)>0;
 Remaining:=aWord;
 repeat
  if Mask and (Remaining<>0) then begin
   Bit:=Remaining and (not (Remaining-1));
   Remaining:=Remaining xor Bit;
  end else begin
   Bit:=Remaining;
   Remaining:=0;
  end;
  Index:=GUSLRegistryOperand(aGroup,'',Bit);
  result:=Index>=0;
  if not result then begin
   exit;
  end;
  Count:=length(aIndices);
  SetLength(aIndices,Count+1);
  aIndices[Count]:=Index;

  Additional:=GUSLRegistryEnums[Index].Operands;
  if Additional<>'' then begin
   if aOperands<>'' then begin
    aOperands:=aOperands+',';
   end;
   aOperands:=aOperands+Additional;
  end;
 until Remaining=0;

end;

function GUSLRegistryCallable(const aIndex:TGUSLInt32):boolean;
var Group,Shape:TGUSLUTF8String;
    Opcode:TGUSLUInt32;
begin
 result:=false;
 if aIndex<0 then begin
  exit;
 end;
 Group:=GUSLRegistryOps[aIndex].Group;
 Shape:=GUSLRegistryOps[aIndex].Shape;
 Opcode:=GUSLRegistryOps[aIndex].Code;

 // Module layout, branching and block termination are owned by the structured writer.
 result:=((Group='Arithmetic') or (Group='Bit') or (Group='Relational_and_Logical') or (Group='Derivative') or
          (Group='Conversion') or (Group='Composite') or (Group='Image') or (Group='Atomic') or (Group='Barrier') or
          (Group='Group') or (Group='Non-Uniform') or (Group='Tensor') or (Group='Reserved') or (Group='Memory') or
          ((Group='Miscellaneous') and (Opcode<>1)) or (Opcode=5380)) and
         (((Shape='') or (copy(Shape,1,2)='TR')) or (pos('R',Shape)=0));
 case Opcode of
  59,4418,4448,4449,5294,5335,5336:begin
   result:=false;
  end;
  else begin
  end;
 end;
end;

function GUSLRegistryBuiltinAllowed(const aBuiltin,aModel,aStorage:TGUSLUInt32):boolean;
var Builtin:TGUSLRegistryBuiltin;
    StageBit,Stages:TGUSLUInt32;
begin
 result:=false;
 case aModel of
  5:begin
   StageBit:=1;
  end;
  0:begin
   StageBit:=2;
  end;
  4:begin
   StageBit:=4;
  end;
  5364,5365:begin
   StageBit:=TGUSLUInt32(8) shl (aModel-5364);
  end;
  5313..5318:begin
   StageBit:=TGUSLUInt32(32) shl (aModel-5313);
  end;
  else begin
   exit;
  end;
 end;
 for Builtin in GUSLRegistryBuiltins do begin
  if Builtin.Code=aBuiltin then begin
   case aStorage of
    0:begin
     Stages:=Builtin.Uniforms;
    end;
    1:begin
     Stages:=Builtin.Inputs;
    end;
    3:begin
     Stages:=Builtin.Outputs;
    end;
    else begin
     exit;
    end;
   end;
   result:=(Stages and StageBit)<>0;
   exit;
  end;
 end;
end;

end.
