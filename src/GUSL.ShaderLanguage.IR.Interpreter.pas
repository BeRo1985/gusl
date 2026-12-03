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

unit GUSL.ShaderLanguage.IR.Interpreter;
{$i GUSL.inc}

// A reference interpreter for one invocation of a compute function.

interface

uses GUSL.Types,
     GUSL.ShaderLanguage.IR;

type TGUSLIRGlobalID=array[0..2] of TGUSLUInt32;
     TGUSLIRBuffers=array of TGUSLUInt32DynamicArray;

     // Workgroup geometry and the host's reflected push-constant words.
     TGUSLIRInvocation=record
      GlobalID:TGUSLIRGlobalID;
      GroupSize:TGUSLIRGlobalID;
      GroupCount:TGUSLIRGlobalID;
      PushWords:TGUSLUInt32DynamicArray;
     end;

// Execute one invocation of a verified function. Storage buffers are supplied in slot order.
procedure GUSLRunIR(const aIR:TGUSLIRFunction;const aGlobalID:TGUSLIRGlobalID;var aBuffers:TGUSLIRBuffers;
                    const aBlockBudget:TGUSLInt32=1000000); overload;
procedure GUSLRunIR(const aIR:TGUSLIRFunction;const aInvocation:TGUSLIRInvocation;var aBuffers:TGUSLIRBuffers;
                    const aBlockBudget:TGUSLInt32=1000000); overload;

implementation

uses Math,
     GUSL.ShaderLanguage.Lexer,
     GUSL.ShaderLanguage.Types,
     GUSL.ShaderLanguage.Syntax;

type TGUSLIRLanes=array[0..3] of TGUSLUInt32;
     TGUSLIRRegisterFile=array of TGUSLIRLanes;

function Evaluate(const aOperator:TGUSLBinaryOperator;const aSigned:boolean;const aLeft,aRight:TGUSLUInt32):TGUSLUInt32;
var Left,Right:TGUSLInt64;
begin
 if aSigned then begin
  Left:=TGUSLInt32(aLeft);
  Right:=TGUSLInt32(aRight);
 end else begin
  Left:=aLeft;
  Right:=aRight;
 end;

 // Widen before division so INT_MIN / -1 has a representable intermediate result.
 case aOperator of
  TGUSLBinaryOperator.Add:begin
   result:=TGUSLUInt32(Left+Right);
  end;
  TGUSLBinaryOperator.Subtract:begin
   result:=TGUSLUInt32(Left-Right);
  end;
  TGUSLBinaryOperator.Multiply:begin
   result:=TGUSLUInt32(TGUSLUInt64(aLeft)*aRight);
  end;
  TGUSLBinaryOperator.Divide,TGUSLBinaryOperator.Modulo:begin
   if Right=0 then begin
    result:=0;
   end else if aOperator=TGUSLBinaryOperator.Divide then begin
    result:=TGUSLUInt32(Left div Right);
   end else begin
    result:=TGUSLUInt32(Left mod Right);
   end;
  end;
  TGUSLBinaryOperator.Equal:begin
   result:=ord(Left=Right);
  end;
  TGUSLBinaryOperator.NotEqual:begin
   result:=ord(Left<>Right);
  end;
  TGUSLBinaryOperator.Less:begin
   result:=ord(Left<Right);
  end;
  TGUSLBinaryOperator.LessEqual:begin
   result:=ord(Left<=Right);
  end;
  TGUSLBinaryOperator.Greater:begin
   result:=ord(Left>Right);
  end;
  TGUSLBinaryOperator.GreaterEqual:begin
   result:=ord(Left>=Right);
  end;
  else begin
   raise EGUSLError.Create('Invalid SSA interpreter operator');
  end;
 end;
end;

function EvaluateFloat(const aOperator:TGUSLBinaryOperator;const aLeft,aRight:TGUSLUInt32):TGUSLUInt32;
var Left,Right,Value,Integral:TGUSLFloat;
    Saved:TFPUExceptionMask;
begin
 Move(aLeft,Left,SizeOf(Left));
 Move(aRight,Right,SizeOf(Right));
 Saved:=SetExceptionMask([exInvalidOp,exDenormalized,exZeroDivide,exOverflow,exUnderflow,exPrecision]);
 try
  case aOperator of
   TGUSLBinaryOperator.Add:begin
    Value:=Left+Right;
   end;
   TGUSLBinaryOperator.Subtract:begin
    Value:=Left-Right;
   end;
   TGUSLBinaryOperator.Multiply:begin
    Value:=Left*Right;
   end;
   TGUSLBinaryOperator.Divide:begin
    Value:=Left/Right;
   end;
   TGUSLBinaryOperator.Modulo:begin
    Value:=Left/Right;
    Integral:=int(Value);
    if Value<Integral then begin
     Integral:=Integral-1.0;
    end;
    Value:=Left-(Right*Integral);
   end;
   else begin
    case aOperator of
     TGUSLBinaryOperator.Equal:begin
      result:=ord(Left=Right);
     end;
     TGUSLBinaryOperator.NotEqual:begin
      result:=ord(Left<>Right);
     end;
     TGUSLBinaryOperator.Less:begin
      result:=ord(Left<Right);
     end;
     TGUSLBinaryOperator.LessEqual:begin
      result:=ord(Left<=Right);
     end;
     TGUSLBinaryOperator.Greater:begin
      result:=ord(Left>Right);
     end;
     TGUSLBinaryOperator.GreaterEqual:begin
      result:=ord(Left>=Right);
     end;
     else begin
      raise EGUSLError.Create('Invalid SSA floating-point operator');
     end;
    end;
    exit;
   end;
  end;
  Move(Value,result,SizeOf(result));
 finally
  SetExceptionMask(Saved);
 end;
end;

procedure GUSLRunIR(const aIR:TGUSLIRFunction;const aInvocation:TGUSLIRInvocation;var aBuffers:TGUSLIRBuffers;
                    const aBlockBudget:TGUSLInt32);
var Registers,Incoming:TGUSLIRRegisterFile;
    Current,Previous,Parent,Position,ID,Remaining,Axis:TGUSLInt32;
    Block:PGUSLIRBlock;
    LocalID,GroupID:TGUSLIRGlobalID;

 procedure Execute(const aID:TGUSLInt32);
 var Instruction:PGUSLIRInstruction;
     Left,Right,Lane,Size,Stride:TGUSLInt32;
     Offset:TGUSLUInt64;
 begin
  Instruction:=aIR.Value(aID);
  case Instruction^.Opcode of
   TGUSLIROp.Literal:begin
    Registers[aID][0]:=Instruction^.Immediate;
   end;
   TGUSLIROp.GlobalID:begin
    for Lane:=0 to 2 do begin
     Registers[aID][Lane]:=aInvocation.GlobalID[Lane];
    end;
   end;
   TGUSLIROp.DispatchInput:begin
    case TGUSLBuiltinVariable(Instruction^.Slot) of
     TGUSLBuiltinVariable.LocalIndex:begin
      Registers[aID][0]:=LocalID[0]+(aInvocation.GroupSize[0]*(LocalID[1]+(aInvocation.GroupSize[1]*LocalID[2])));
     end;
     else begin
      for Lane:=0 to 2 do begin
       case TGUSLBuiltinVariable(Instruction^.Slot) of
        TGUSLBuiltinVariable.LocalID:begin
         Registers[aID][Lane]:=LocalID[Lane];
        end;
        TGUSLBuiltinVariable.GroupID:begin
         Registers[aID][Lane]:=GroupID[Lane];
        end;
        else begin
         Registers[aID][Lane]:=aInvocation.GroupCount[Lane];
        end;
       end;
      end;
     end;
    end;
   end;
   TGUSLIROp.PushLoad:begin
    Offset:=TGUSLUInt32(aIR.PushOffsets[Instruction^.Slot]) div 4;
    Size:=Instruction^.ValueType.Size;
    if (Offset+TGUSLUInt32(Size))>TGUSLUInt64(length(aInvocation.PushWords)) then begin
     raise EGUSLError.Create('SSA interpreter push access out of bounds');
    end;
    for Lane:=0 to Size-1 do begin
     Registers[aID][Lane]:=aInvocation.PushWords[Offset+TGUSLUInt32(Lane)];
    end;
   end;
   TGUSLIROp.Extract:begin
    Left:=aIR.Resolve(Instruction^.Arguments[0]);
    Registers[aID][0]:=Registers[Left][Instruction^.Immediate];
   end;
   TGUSLIROp.Splat:begin
    Left:=aIR.Resolve(Instruction^.Arguments[0]);
    for Lane:=0 to Instruction^.ValueType.Size-1 do begin
     Registers[aID][Lane]:=Registers[Left][0];
    end;
   end;
   TGUSLIROp.Negate:begin
    Left:=aIR.Resolve(Instruction^.Arguments[0]);
    for Lane:=0 to Instruction^.ValueType.Size-1 do begin
     if Instruction^.ValueType.Base=TGUSLBase.Float then begin
      Registers[aID][Lane]:=Registers[Left][Lane] xor $80000000;
     end else begin
      Registers[aID][Lane]:=TGUSLUInt32(0)-Registers[Left][Lane];
     end;
    end;
   end;
   TGUSLIROp.Binary:begin
    Left:=aIR.Resolve(Instruction^.Arguments[0]);
    Right:=aIR.Resolve(Instruction^.Arguments[1]);
    for Lane:=0 to Instruction^.ValueType.Size-1 do begin
     if aIR.Value(Left)^.ValueType.Base=TGUSLBase.Float then begin
      Registers[aID][Lane]:=EvaluateFloat(Instruction^.Operator_,Registers[Left][Lane],Registers[Right][Lane]);
     end else begin
      Registers[aID][Lane]:=Evaluate(Instruction^.Operator_,aIR.Value(Left)^.ValueType.Base=TGUSLBase.Int,
                                     Registers[Left][Lane],Registers[Right][Lane]);
     end;
    end;
   end;
   TGUSLIROp.BufferLoad,TGUSLIROp.BufferStore:begin
    Size:=aIR.BufferTypes[Instruction^.Slot].Size;
    Stride:=Size;
    if Size=3 then begin
     Stride:=4;
    end;
    Left:=aIR.Resolve(Instruction^.Arguments[0]);
    Offset:=TGUSLUInt64(Registers[Left][0])*TGUSLUInt32(Stride);
    if (Offset+TGUSLUInt32(Size))>TGUSLUInt64(length(aBuffers[Instruction^.Slot])) then begin
     raise EGUSLError.Create('SSA interpreter buffer access out of bounds');
    end;

    if Instruction^.Opcode=TGUSLIROp.BufferLoad then begin
     for Lane:=0 to Size-1 do begin
      Registers[aID][Lane]:=aBuffers[Instruction^.Slot][Offset+TGUSLUInt32(Lane)];
     end;
    end else begin
     Right:=aIR.Resolve(Instruction^.Arguments[1]);
     for Lane:=0 to Size-1 do begin
      aBuffers[Instruction^.Slot][Offset+TGUSLUInt32(Lane)]:=Registers[Right][Lane];
     end;
    end;
   end;
   else begin
    raise EGUSLError.Create('Invalid SSA interpreter instruction');
   end;
  end;
 end;

begin

 if length(aBuffers)<>length(aIR.BufferTypes) then begin
  raise EGUSLError.Create('SSA interpreter buffer count mismatch');
 end;
 for Axis:=0 to 2 do begin
  if aInvocation.GroupSize[Axis]=0 then begin
   raise EGUSLError.Create('SSA interpreter requires a positive workgroup size');
  end;
  GroupID[Axis]:=aInvocation.GlobalID[Axis] div aInvocation.GroupSize[Axis];
  LocalID[Axis]:=aInvocation.GlobalID[Axis] mod aInvocation.GroupSize[Axis];
 end;
 SetLength(Registers,aIR.ValueCount);
 Current:=0;
 Previous:=-1;
 Remaining:=aBlockBudget;

 repeat
  if Remaining<=0 then begin
   raise EGUSLError.Create('SSA interpreter block budget exceeded');
  end;
  dec(Remaining);
  Block:=aIR.Block(Current);

  // A backedge can swap two live phis. All incoming operands refer to the previous iteration.
  if Block^.Phis.Count>0 then begin
   Parent:=0;
   while Block^.Parents.Items[Parent]<>Previous do begin
    inc(Parent);
   end;
   SetLength(Incoming,Block^.Phis.Count);
   for Position:=0 to Block^.Phis.Count-1 do begin
    ID:=Block^.Phis.Items[Position];
    if aIR.Value(ID)^.Alias<0 then begin
     Incoming[Position]:=Registers[aIR.Resolve(aIR.Value(ID)^.Arguments[Parent])];
    end;
   end;
   for Position:=0 to Block^.Phis.Count-1 do begin
    ID:=Block^.Phis.Items[Position];
    if aIR.Value(ID)^.Alias<0 then begin
     Registers[ID]:=Incoming[Position];
    end;
   end;
  end;

  for Position:=0 to Block^.Instructions.Count-1 do begin
   Execute(Block^.Instructions.Items[Position]);
  end;
  Previous:=Current;
  case Block^.Terminator of
   TGUSLIRTerminator.Jump:begin
    Current:=Block^.Target;
   end;
   TGUSLIRTerminator.Branch:begin
    if Registers[aIR.Resolve(Block^.Condition)][0]<>0 then begin
     Current:=Block^.Target;
    end else begin
     Current:=Block^.ElseTarget;
    end;
   end;
   else begin
    exit;
   end;
  end;
 until false;

end;

procedure GUSLRunIR(const aIR:TGUSLIRFunction;const aGlobalID:TGUSLIRGlobalID;var aBuffers:TGUSLIRBuffers;
                    const aBlockBudget:TGUSLInt32);
var Invocation:TGUSLIRInvocation;
    Axis:TGUSLInt32;
begin
 Invocation:=Default(TGUSLIRInvocation);
 Invocation.GlobalID:=aGlobalID;
 for Axis:=0 to 2 do begin
  Invocation.GroupSize[Axis]:=1;
  Invocation.GroupCount[Axis]:=1;
 end;
 GUSLRunIR(aIR,Invocation,aBuffers,aBlockBudget);
end;

end.
