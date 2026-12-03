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

unit GUSL.ShaderLanguage.IR;
{$i GUSL.inc}

// Typed values and structured control flow shared by shader backends.

interface

uses GUSL.Types,
     GUSL.ShaderLanguage.Types,
     GUSL.ShaderLanguage.Syntax;

// An ordered list of function-local IDs.
type TGUSLIRList=record
      Items:TGUSLInt32DynamicArray;
      Count:TGUSLInt32;
      procedure Add(const aItem:TGUSLInt32);
     end;

     // Value definitions and ordered storage effects.
     TGUSLIROp=(
      Literal,
      Phi,
      Binary,
      BufferLoad,
      BufferStore,
      GlobalID,
      Extract,
      Splat,
      PushLoad,
      DispatchInput,
      Negate
     );

     // How control leaves a block.
     TGUSLIRTerminator=(
      Open,
      Jump,
      Branch,
      Return_
     );

     // The operands of a phi correspond to its block's predecessor list.
     TGUSLIRInstruction=record
      Opcode:TGUSLIROp;
      ValueType:TGUSLType;
      Block:TGUSLInt32;
      Position:TGUSLInt32;
      Arguments:TGUSLInt32DynamicArray;
      Operator_:TGUSLBinaryOperator;
      Immediate:TGUSLUInt32;
      Slot:TGUSLInt32;
      Alias:TGUSLInt32;
     end;
     PGUSLIRInstruction=^TGUSLIRInstruction;
     TGUSLIRInstructions=array of TGUSLIRInstruction;

     // Merge and continue targets preserve the structure of selections and loops.
     TGUSLIRBlock=record
      Parents:TGUSLIRList;
      Phis:TGUSLIRList;
      Instructions:TGUSLIRList;
      Terminator:TGUSLIRTerminator;
      Condition:TGUSLInt32;
      Target:TGUSLInt32;
      ElseTarget:TGUSLInt32;
      Merge:TGUSLInt32;
      ContinueTarget:TGUSLInt32;
     end;
     PGUSLIRBlock=^TGUSLIRBlock;
     TGUSLIRBlocks=array of TGUSLIRBlock;

     { TGUSLIRFunction }

     // Block and value IDs stay valid as the function grows.
     TGUSLIRFunction=class
      private
       fBlocks:TGUSLIRBlocks;
       fValues:TGUSLIRInstructions;
       fOrder:TGUSLIRList;
       fBlockCount:TGUSLInt32;
       fValueCount:TGUSLInt32;
       fBufferTypes:TGUSLTypes;
       fPushTypes:TGUSLTypes;
       fPushOffsets:TGUSLInt32DynamicArray;
      public
       constructor Create(const aBuffers:TGUSLVariables); reintroduce;
       destructor Destroy; override;
       procedure SetPushLayout(const aVariables:TGUSLVariables);
       // Allocation precedes emission order so that forward branch targets have stable IDs.
       function NewBlock:TGUSLInt32;
       procedure EnterBlock(const aBlock:TGUSLInt32);
       // Phis and ordinary instructions occupy separate ordered lists within the block.
       function Append(const aBlock:TGUSLInt32;const aOpcode:TGUSLIROp;const aType:TGUSLType;
                       const aArguments:array of TGUSLInt32):TGUSLInt32;
       // Pointers are valid until the respective block or value array grows.
       function Block(const aID:TGUSLInt32):PGUSLIRBlock;
       function Value(const aID:TGUSLInt32):PGUSLIRInstruction;
       // The live definition reached through trivial phi aliases.
       function Resolve(const aID:TGUSLInt32):TGUSLInt32;
       // Phis with a single distinct reaching value forward to that definition.
       procedure SimplifyPhis;
       property BlockCount:TGUSLInt32 read fBlockCount;
       property ValueCount:TGUSLInt32 read fValueCount;
       property Order:TGUSLIRList read fOrder;
       property BufferTypes:TGUSLTypes read fBufferTypes;
       property PushTypes:TGUSLTypes read fPushTypes;
       property PushOffsets:TGUSLInt32DynamicArray read fPushOffsets;
     end;

implementation

uses GUSL.ShaderLanguage.Layout;

procedure TGUSLIRList.Add(const aItem:TGUSLInt32);
begin
 if Count=length(Items) then begin
  SetLength(Items,(Count*2)+4);
 end;
 Items[Count]:=aItem;
 inc(Count);
end;

{ TGUSLIRFunction }

constructor TGUSLIRFunction.Create(const aBuffers:TGUSLVariables);
var Index:TGUSLInt32;
begin
 inherited Create;
 SetLength(fBufferTypes,length(aBuffers));
 for Index:=0 to length(aBuffers)-1 do begin
  fBufferTypes[Index]:=aBuffers[Index].VariableType;
 end;
end;

destructor TGUSLIRFunction.Destroy;
begin
 inherited Destroy;
end;

procedure TGUSLIRFunction.SetPushLayout(const aVariables:TGUSLVariables);
var Index:TGUSLInt32;
    Layout:TGUSLPushLayout;
begin
 Layout:=Default(TGUSLPushLayout);
 SetLength(fPushTypes,length(aVariables));
 SetLength(fPushOffsets,length(aVariables));
 for Index:=0 to length(aVariables)-1 do begin
  fPushTypes[Index]:=aVariables[Index].VariableType;
  fPushOffsets[Index]:=Layout.Add(fPushTypes[Index]);
 end;
end;

function TGUSLIRFunction.NewBlock:TGUSLInt32;
begin
 result:=fBlockCount;
 if result=length(fBlocks) then begin
  SetLength(fBlocks,(result*2)+8);
 end;
 inc(fBlockCount);
 fBlocks[result].Merge:=-1;
 fBlocks[result].ContinueTarget:=-1;
end;

procedure TGUSLIRFunction.EnterBlock(const aBlock:TGUSLInt32);
begin
 fOrder.Add(aBlock);
end;

function TGUSLIRFunction.Append(const aBlock:TGUSLInt32;const aOpcode:TGUSLIROp;const aType:TGUSLType;
                                const aArguments:array of TGUSLInt32):TGUSLInt32;
var Index:TGUSLInt32;
    Instruction:PGUSLIRInstruction;
begin

 result:=fValueCount;
 if result=length(fValues) then begin
  SetLength(fValues,(result*2)+32);
 end;
 inc(fValueCount);
 Instruction:=@fValues[result];
 Instruction^.Opcode:=aOpcode;
 Instruction^.Block:=aBlock;
 Instruction^.ValueType:=aType;
 Instruction^.Alias:=-1;
 SetLength(Instruction^.Arguments,length(aArguments));
 for Index:=0 to length(aArguments)-1 do begin
  Instruction^.Arguments[Index]:=aArguments[Index];
 end;

 // Late discovery of a phi must still place it before the ordinary instructions.
 if aOpcode=TGUSLIROp.Phi then begin
  Instruction^.Position:=-1;
  fBlocks[aBlock].Phis.Add(result);
 end else begin
  Instruction^.Position:=fBlocks[aBlock].Instructions.Count;
  fBlocks[aBlock].Instructions.Add(result);
 end;

end;

function TGUSLIRFunction.Block(const aID:TGUSLInt32):PGUSLIRBlock;
begin
 result:=@fBlocks[aID];
end;

function TGUSLIRFunction.Value(const aID:TGUSLInt32):PGUSLIRInstruction;
begin
 result:=@fValues[aID];
end;

function TGUSLIRFunction.Resolve(const aID:TGUSLInt32):TGUSLInt32;
begin
 result:=aID;
 while fValues[result].Alias>=0 do begin
  result:=fValues[result].Alias;
 end;
end;

procedure TGUSLIRFunction.SimplifyPhis;
var Index,Incoming,Source,Common:TGUSLInt32;
    Changed:boolean;
begin

 // A self-reference on a loop backedge contributes no new definition.
 repeat
  Changed:=false;
  for Index:=0 to fValueCount-1 do begin
   if (fValues[Index].Opcode=TGUSLIROp.Phi) and (fValues[Index].Alias<0) then begin
    Common:=-1;
    for Incoming in fValues[Index].Arguments do begin
     Source:=Resolve(Incoming);
     if Source<>Index then begin
      if (Common>=0) and (Common<>Source) then begin
       Common:=-1;
       break;
      end;
      Common:=Source;
     end;
    end;
    if Common>=0 then begin
     fValues[Index].Alias:=Common;
     Changed:=true;
    end;
   end;
  end;
 until not Changed;

end;

end.
