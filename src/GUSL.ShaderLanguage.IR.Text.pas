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

unit GUSL.ShaderLanguage.IR.Text;
{$i GUSL.inc}

// Readable IR dumps and structured function bodies for GLSL and Metal.

interface

uses Classes,
     SysUtils,
     GUSL.Types,
     GUSL.ShaderLanguage.Types,
     GUSL.ShaderLanguage.Syntax,
     GUSL.ShaderLanguage.Checker,
     GUSL.ShaderLanguage.IR;

type TGUSLIRLine=procedure(const aText:TGUSLUTF8String) of object;
     TGUSLIRTypeName=function(const aType:TGUSLType):TGUSLUTF8String of object;
     TGUSLIRVariableName=function(const aVariable:TGUSLVariable):TGUSLUTF8String of object;
     TGUSLIRDivision=function(const aOperator:TGUSLBinaryOperator;const aType:TGUSLType;
                              const aLeft,aRight:TGUSLUTF8String):TGUSLUTF8String of object;

// Textual definitions, predecessor/value pairs and branch targets of a verified function.
function GUSLIRDump(const aIR:TGUSLIRFunction):TGUSLUTF8String;

// Each target supplies the names for its types, bindings and integer division helpers.
procedure GUSLWriteIRBody(const aIR:TGUSLIRFunction;const aProgram:TGUSLProgram;const aLine:TGUSLIRLine;
                          const aTypeName:TGUSLIRTypeName;const aNameOf:TGUSLIRVariableName;const aDivision:TGUSLIRDivision);

implementation

uses TypInfo,GUSL.ShaderLanguage.Lexer;

function GUSLIRDump(const aIR:TGUSLIRFunction):TGUSLUTF8String;
const Names:array[TGUSLIROp] of shortstring=('literal','phi','binary','load','store','globalID','extract','splat');
var Lines:TStringList;
    Index,BlockID,Position,ID,Operand:TGUSLInt32;
    Block:PGUSLIRBlock;
    Instruction:PGUSLIRInstruction;
    Text:string;
begin
 Lines:=TStringList.Create;
 try
  for Index:=0 to aIR.Order.Count-1 do begin
   BlockID:=aIR.Order.Items[Index];
   Block:=aIR.Block(BlockID);
   Lines.Add('@'+IntToStr(BlockID));
   for Position:=0 to (Block^.Phis.Count+Block^.Instructions.Count)-1 do begin
    if Position<Block^.Phis.Count then begin
     ID:=Block^.Phis.Items[Position];
    end else begin
     ID:=Block^.Instructions.Items[Position-Block^.Phis.Count];
    end;
    Instruction:=aIR.Value(ID);
    if Instruction^.Alias>=0 then begin
     continue;
    end;
    Text:='  %'+IntToStr(ID)+' '+string(Instruction^.ValueType.Name)+' = '+string(Names[Instruction^.Opcode]);
    case Instruction^.Opcode of
     TGUSLIROp.Binary:begin
      Text:=Text+' '+GetEnumName(TypeInfo(TGUSLBinaryOperator),ord(Instruction^.Operator_));
     end;
     TGUSLIROp.BufferLoad,TGUSLIROp.BufferStore:begin
      Text:=Text+' buffer'+IntToStr(Instruction^.Slot);
     end;
     TGUSLIROp.Literal,TGUSLIROp.Extract:begin
      Text:=Text+' '+IntToStr(Instruction^.Immediate);
     end;
     else begin
     end;
    end;
    for Operand:=0 to length(Instruction^.Arguments)-1 do begin
     if Instruction^.Opcode=TGUSLIROp.Phi then begin
      Text:=Text+' [@'+IntToStr(Block^.Parents.Items[Operand])+' %'+IntToStr(aIR.Resolve(Instruction^.Arguments[Operand]))+']';
     end else begin
      Text:=Text+' %'+IntToStr(aIR.Resolve(Instruction^.Arguments[Operand]));
     end;
    end;
    Lines.Add(Text);
   end;
   case Block^.Terminator of
    TGUSLIRTerminator.Jump:begin
     Lines.Add('  jump @'+IntToStr(Block^.Target));
    end;
    TGUSLIRTerminator.Branch:begin
     Text:='  branch %'+IntToStr(aIR.Resolve(Block^.Condition))+' @'+IntToStr(Block^.Target)+' @'+IntToStr(Block^.ElseTarget)+
           ' merge @'+IntToStr(Block^.Merge);
     if Block^.ContinueTarget>=0 then begin
      Text:=Text+' continue @'+IntToStr(Block^.ContinueTarget);
     end;
     Lines.Add(Text);
    end;
    else begin
     Lines.Add('  return');
    end;
   end;
  end;
  result:=TGUSLUTF8String(Lines.Text);
 finally
  FreeAndNil(Lines);
 end;
end;

procedure GUSLWriteIRBody(const aIR:TGUSLIRFunction;const aProgram:TGUSLProgram;const aLine:TGUSLIRLine;
                          const aTypeName:TGUSLIRTypeName;const aNameOf:TGUSLIRVariableName;const aDivision:TGUSLIRDivision);
const Symbols:array[TGUSLBinaryOperator.Add..TGUSLBinaryOperator.GreaterEqual] of shortstring=
       ('+','-','*','/','%','&','|','^','<<','>>','==','!=','<','<=','>','>=');
var Indent,Index:TGUSLInt32;
    Value:PGUSLIRInstruction;

 procedure Line(const aText:TGUSLUTF8String);
 begin
  aLine(TGUSLUTF8String(StringOfChar(' ',Indent))+aText);
 end;

 function Name(const aValue:TGUSLInt32):TGUSLUTF8String;
 begin
  result:='gusl_ssa'+IntToStr(aIR.Resolve(aValue));
 end;

 procedure Copies(const aFrom,aTo:TGUSLInt32);
 var Block:PGUSLIRBlock;
     Parent,Position,ID:TGUSLInt32;
 begin
  Block:=aIR.Block(aTo);
  Parent:=0;
  while Block^.Parents.Items[Parent]<>aFrom do begin
   inc(Parent);
  end;

  // Snapshot every incoming value before assigning any phi on this edge.
  for Position:=0 to Block^.Phis.Count-1 do begin
   ID:=Block^.Phis.Items[Position];
   if aIR.Value(ID)^.Alias<0 then begin
    Line('gusl_edge'+IntToStr(ID)+' = '+Name(aIR.Value(ID)^.Arguments[Parent])+';');
   end;
  end;
  for Position:=0 to Block^.Phis.Count-1 do begin
   ID:=Block^.Phis.Items[Position];
   if aIR.Value(ID)^.Alias<0 then begin
    Line(Name(ID)+' = gusl_edge'+IntToStr(ID)+';');
   end;
  end;
 end;

 procedure Emit(const aID:TGUSLInt32);
 var Instruction:PGUSLIRInstruction;
     Text,Left,Right:TGUSLUTF8String;
 begin
  Instruction:=aIR.Value(aID);
  case Instruction^.Opcode of
   TGUSLIROp.Literal:begin
    case Instruction^.ValueType.Base of
     TGUSLBase.Bool:begin
      if Instruction^.Immediate<>0 then begin
       Text:='true';
      end else begin
       Text:='false';
      end;
     end;
     TGUSLBase.Int:begin
      if Instruction^.Immediate=$80000000 then begin
       Text:='(-2147483647-1)';
      end else begin
       Text:=IntToStr(TGUSLInt32(Instruction^.Immediate));
      end;
     end;
     else begin
      Text:=IntToStr(Instruction^.Immediate)+'u';
     end;
    end;
   end;
   TGUSLIROp.Binary:begin
    Left:=Name(Instruction^.Arguments[0]);
    Right:=Name(Instruction^.Arguments[1]);
    if Instruction^.Operator_ in [TGUSLBinaryOperator.Divide,TGUSLBinaryOperator.Modulo] then begin
     Text:=aDivision(Instruction^.Operator_,Instruction^.ValueType,Left,Right);
    end else begin
     Text:=Left+' '+TGUSLUTF8String(Symbols[Instruction^.Operator_])+' '+Right;
    end;
   end;
   TGUSLIROp.BufferLoad,TGUSLIROp.BufferStore:begin
    Text:=aNameOf(aProgram.Buffers[Instruction^.Slot])+'['+Name(Instruction^.Arguments[0])+']';
    if Instruction^.Opcode=TGUSLIROp.BufferStore then begin
     Line(Text+' = '+Name(Instruction^.Arguments[1])+';');
     exit;
    end;
   end;
   TGUSLIROp.GlobalID:begin
    Text:=aNameOf(aProgram.Builtins[TGUSLBuiltinVariable.GlobalID]);
   end;
   TGUSLIROp.Extract:begin
    Text:=Name(Instruction^.Arguments[0])+'['+IntToStr(Instruction^.Immediate)+']';
   end;
   TGUSLIROp.Splat:begin
    Text:=aTypeName(Instruction^.ValueType)+'('+Name(Instruction^.Arguments[0])+')';
   end;
   else begin
    raise EGUSLError.Create('Invalid SSA text instruction');
   end;
  end;
  Line(Name(aID)+' = '+Text+';');
 end;

 procedure Region(aBlock:TGUSLInt32;const aStop:TGUSLInt32);
 var Block:PGUSLIRBlock;
     Position:TGUSLInt32;
 begin
  while aBlock<>aStop do begin
   Block:=aIR.Block(aBlock);
   if Block^.ContinueTarget>=0 then begin
    Line('for (;;) {');
    inc(Indent);
   end;
   for Position:=0 to Block^.Instructions.Count-1 do begin
    Emit(Block^.Instructions.Items[Position]);
   end;
   case Block^.Terminator of
    TGUSLIRTerminator.Jump:begin
     Copies(aBlock,Block^.Target);
     aBlock:=Block^.Target;
    end;
    TGUSLIRTerminator.Branch:begin
     if Block^.ContinueTarget>=0 then begin
      Line('if (!'+Name(Block^.Condition)+') {');
      inc(Indent);
      Copies(aBlock,Block^.Merge);
      Line('break;');
      dec(Indent);
      Line('}');
      Copies(aBlock,Block^.Target);
      Region(Block^.Target,Block^.ContinueTarget);
      Region(Block^.ContinueTarget,aBlock);
     end else begin
      Line('if ('+Name(Block^.Condition)+') {');
      inc(Indent);
      Copies(aBlock,Block^.Target);
      Region(Block^.Target,Block^.Merge);
      dec(Indent);
      Line('} else {');
      inc(Indent);
      Copies(aBlock,Block^.ElseTarget);
      Region(Block^.ElseTarget,Block^.Merge);
     end;
     dec(Indent);
     Line('}');
     aBlock:=Block^.Merge;
    end;
    else begin
     Line('return;');
     exit;
    end;
   end;
  end;
 end;

begin

 Indent:=0;
 Line('{');
 inc(Indent);
 for Index:=0 to aIR.ValueCount-1 do begin
  Value:=aIR.Value(Index);
  if (Value^.Alias<0) and not Value^.ValueType.IsVoid then begin
   Line(aTypeName(Value^.ValueType)+' '+Name(Index)+';');
   if Value^.Opcode=TGUSLIROp.Phi then begin
    Line(aTypeName(Value^.ValueType)+' gusl_edge'+IntToStr(Index)+';');
   end;
  end;
 end;
 Region(0,-1);
 dec(Indent);
 Line('}');

end;

end.
