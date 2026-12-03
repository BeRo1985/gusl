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

unit GUSL.ShaderLanguage.IR.Verify;
{$i GUSL.inc}

// Structural, dominance and type checks for the shared shader IR.

interface

uses SysUtils,
     GUSL.Types,
     GUSL.ShaderLanguage.Types,
     GUSL.ShaderLanguage.Syntax,
     GUSL.ShaderLanguage.Lexer,
     GUSL.ShaderLanguage.IR;

// Raises EGUSLError on an invalid function before a writer consumes its operands.
procedure GUSLVerifyIR(const aIR:TGUSLIRFunction);

implementation

procedure Require(const aCondition:boolean;const aMessage:string);
begin
 if not aCondition then begin
  raise EGUSLError.Create('Invalid GUSL SSA IR: '+aMessage);
 end;
end;

procedure GUSLVerifyIR(const aIR:TGUSLIRFunction);
var Rank,Immediate,Owners:TGUSLInt32DynamicArray;
    Visited:TGUSLInt32DynamicArray;
    Block:PGUSLIRBlock;
    Instruction:PGUSLIRInstruction;
    Index,BlockID,ParentIndex,Parent,Common,Position,ID,Operand,Source,Steps:TGUSLInt32;
    Type_,LeftType:TGUSLType;
    Changed:boolean;

 function ValidBlock(const aID:TGUSLInt32):boolean;
 begin
  result:=(aID>=0) and (aID<aIR.BlockCount);
 end;

 function ValidValue(const aID:TGUSLInt32):boolean;
 begin
  result:=(aID>=0) and (aID<aIR.ValueCount);
 end;

 procedure CheckEdge(const aFrom,aTo:TGUSLInt32);
 var Edge,Matches:TGUSLInt32;
 begin
  Require(ValidBlock(aTo),'branch target');
  Matches:=0;
  for Edge:=0 to aIR.Block(aTo)^.Parents.Count-1 do begin
   if aIR.Block(aTo)^.Parents.Items[Edge]=aFrom then begin
    inc(Matches);
   end;
  end;
  Require(Matches=1,'predecessor list disagrees with branch');
 end;

 procedure CheckUse(const aValue,aBlock,aPosition:TGUSLInt32);
 var Definition,Dominator:TGUSLInt32;
 begin
  Require(ValidValue(aValue),'operand ID');
  Definition:=aIR.Value(aValue)^.Block;
  Require(not aIR.Value(aValue)^.ValueType.IsVoid,'use of a void instruction');
  if Definition=aBlock then begin
   Require(aIR.Value(aValue)^.Position<aPosition,'use before definition');
  end else begin
   Dominator:=aBlock;
   while (Dominator<>0) and (Dominator<>Definition) do begin
    Dominator:=Immediate[Dominator];
   end;
   Require(Dominator=Definition,'definition does not dominate use');
  end;
 end;

 procedure CheckList(const aList:TGUSLIRList;const aPhis:boolean);
 var Offset,ValueID:TGUSLInt32;
     Item:PGUSLIRInstruction;
 begin
  for Offset:=0 to aList.Count-1 do begin
   ValueID:=aList.Items[Offset];
   Require(ValidValue(ValueID),'instruction list');
   inc(Owners[ValueID]);
   Item:=aIR.Value(ValueID);
   Require((Item^.Block=BlockID) and ((Item^.Opcode=TGUSLIROp.Phi)=aPhis),'instruction owner');
   if aPhis then begin
    Require(Item^.Position=-1,'phi position');
   end else begin
    Require(Item^.Position=Offset,'instruction position');
   end;
  end;
 end;

 procedure Arity(const aCount:TGUSLInt32);
 begin
  Require(length(Instruction^.Arguments)=aCount,'operand count');
 end;

 function ArgumentType(const aIndex:TGUSLInt32):TGUSLType;
 begin
  result:=aIR.Value(Instruction^.Arguments[aIndex])^.ValueType;
 end;

 // Each selection arm rejoins its merge. Only a loop's continue edge may revisit its header.
 procedure CheckRegion(aBlock:TGUSLInt32;const aStop:TGUSLInt32);
 var Current:PGUSLIRBlock;
 begin
  while aBlock<>aStop do begin
   Require(Visited[aBlock]=0,'overlapping or cyclic control regions');
   Visited[aBlock]:=1;
   Current:=aIR.Block(aBlock);
   case Current^.Terminator of
    TGUSLIRTerminator.Jump:begin
     aBlock:=Current^.Target;
    end;
    TGUSLIRTerminator.Branch:begin
     if Current^.ContinueTarget>=0 then begin
      CheckRegion(Current^.Target,Current^.ContinueTarget);
      CheckRegion(Current^.ContinueTarget,aBlock);
     end else begin
      CheckRegion(Current^.Target,Current^.Merge);
      CheckRegion(Current^.ElseTarget,Current^.Merge);
     end;
     aBlock:=Current^.Merge;
    end;
    else begin
     Require(aStop=-1,'control region returns before its merge');
     exit;
    end;
   end;
  end;
 end;

begin

 Require((aIR.BlockCount>0) and (aIR.Order.Count=aIR.BlockCount),'block order');
 Rank:=nil;
 Immediate:=nil;
 Owners:=nil;
 SetLength(Rank,aIR.BlockCount);
 SetLength(Immediate,aIR.BlockCount);
 SetLength(Owners,aIR.ValueCount);
 for Index:=0 to aIR.BlockCount-1 do begin
  Rank[Index]:=-1;
  Immediate[Index]:=-1;
 end;

 // Validate both directions of the CFG and the ownership of every instruction.
 Require(aIR.Order.Items[0]=0,'entry block');
 for Index:=0 to aIR.BlockCount-1 do begin
  BlockID:=aIR.Order.Items[Index];
  Require(ValidBlock(BlockID),'block ID');
  Require(Rank[BlockID]<0,'duplicate block');
  Rank[BlockID]:=Index;
  Block:=aIR.Block(BlockID);
  Require((Block^.Parents.Count=0)=(BlockID=0),'missing predecessor or edge to entry');
  CheckList(Block^.Phis,true);
  CheckList(Block^.Instructions,false);
  for ParentIndex:=0 to Block^.Parents.Count-1 do begin
   Parent:=Block^.Parents.Items[ParentIndex];
   Require(ValidBlock(Parent),'invalid predecessor');
   case aIR.Block(Parent)^.Terminator of
    TGUSLIRTerminator.Jump:begin
     Require(aIR.Block(Parent)^.Target=BlockID,'spurious predecessor');
    end;
    TGUSLIRTerminator.Branch:begin
     Require((aIR.Block(Parent)^.Target=BlockID) or (aIR.Block(Parent)^.ElseTarget=BlockID),'spurious predecessor');
    end;
    else begin
     Require(false,'predecessor without a branch');
    end;
   end;
  end;
  case Block^.Terminator of
   TGUSLIRTerminator.Jump:begin
    CheckEdge(BlockID,Block^.Target);
   end;
   TGUSLIRTerminator.Branch:begin
    CheckEdge(BlockID,Block^.Target);
    CheckEdge(BlockID,Block^.ElseTarget);
    Require(ValidBlock(Block^.Merge) and (Block^.Target<>Block^.ElseTarget),'selection merge or successors');
    if Block^.ContinueTarget>=0 then begin
     Require(ValidBlock(Block^.ContinueTarget) and (Block^.ElseTarget=Block^.Merge),'loop targets');
      Require((Block^.ContinueTarget<>BlockID) and (Block^.ContinueTarget<>Block^.Merge),'loop continue block');
     CheckEdge(Block^.ContinueTarget,BlockID);
    end;
   end;
   TGUSLIRTerminator.Return_:begin
   end;
   else begin
    Require(false,'unterminated block');
   end;
  end;
 end;

 SetLength(Visited,aIR.BlockCount);
 CheckRegion(0,-1);
 for BlockID:=0 to aIR.BlockCount-1 do begin
  Require(Visited[BlockID]=1,'unreachable block');
 end;

 // Intersect the known predecessor dominator chains until the backedges contribute no changes.
 Immediate[0]:=0;
 repeat
  Changed:=false;
  for Index:=1 to aIR.BlockCount-1 do begin
   BlockID:=aIR.Order.Items[Index];
   Block:=aIR.Block(BlockID);
   Common:=-1;
   for ParentIndex:=0 to Block^.Parents.Count-1 do begin
    Parent:=Block^.Parents.Items[ParentIndex];
    if Immediate[Parent]<0 then begin
     continue;
    end;
    if Common<0 then begin
     Common:=Parent;
    end else begin
     while Common<>Parent do begin
      if Rank[Common]>Rank[Parent] then begin
       Common:=Immediate[Common];
      end else begin
       Parent:=Immediate[Parent];
      end;
     end;
    end;
   end;
   Require((Common>=0) and (Rank[Common]<Index),'block order must follow its dominator');
   if Immediate[BlockID]<>Common then begin
    Immediate[BlockID]:=Common;
    Changed:=true;
   end;
  end;
 until not Changed;

 for ID:=0 to aIR.ValueCount-1 do begin
  Instruction:=aIR.Value(ID);
  Require(Owners[ID]=1,'orphaned or duplicated instruction');
  Block:=aIR.Block(Instruction^.Block);
  Type_:=Instruction^.ValueType;
  Require(Type_.IsVoid or (Type_.Equals(TGUSLType.BoolType) or
          ((Type_.Base in [TGUSLBase.Int,TGUSLBase.UInt,TGUSLBase.Float]) and
           ((Type_.IsScalar or Type_.IsVector) and (Type_.Size<=4)))),'value type');
  if Instruction^.Opcode=TGUSLIROp.Phi then begin
   Arity(Block^.Parents.Count);
   Require((Block^.Parents.Count>0) and not Type_.IsVoid,'empty or void phi');
  end;
  for Position:=0 to length(Instruction^.Arguments)-1 do begin
   Operand:=Instruction^.Arguments[Position];
   if Instruction^.Opcode=TGUSLIROp.Phi then begin
    CheckUse(Operand,Block^.Parents.Items[Position],high(TGUSLInt32));
    Require(ArgumentType(Position).Equals(Type_),'phi operand type');
   end else begin
    CheckUse(Operand,Instruction^.Block,Instruction^.Position);
   end;
  end;

  // Trivial phis may forward to another value, including another simplified phi.
  if Instruction^.Alias>=0 then begin
   Require(Instruction^.Opcode=TGUSLIROp.Phi,'alias on ordinary instruction');
   Source:=ID;
   Steps:=0;
   repeat
    Source:=aIR.Value(Source)^.Alias;
    inc(Steps);
    Require(ValidValue(Source) and (Steps<=aIR.ValueCount),'invalid or cyclic phi alias');
   until aIR.Value(Source)^.Alias<0;
   Require(Type_.Equals(aIR.Value(Source)^.ValueType),'alias type');
  end;

  case Instruction^.Opcode of
   TGUSLIROp.Literal:begin
    Arity(0);
    Require(Type_.IsScalar and (Type_.Base in [TGUSLBase.Int,TGUSLBase.UInt,TGUSLBase.Bool,TGUSLBase.Float]),'literal type');
   end;
   TGUSLIROp.PushLoad:begin
    Arity(0);
    Require((Instruction^.Slot>=0) and (Instruction^.Slot<length(aIR.PushTypes)),'push slot');
    Require(Type_.Equals(aIR.PushTypes[Instruction^.Slot]),'push type');
   end;
   TGUSLIROp.DispatchInput:begin
    Arity(0);
    Require((Instruction^.Slot>=ord(TGUSLBuiltinVariable.LocalID)) and
            (Instruction^.Slot<=ord(TGUSLBuiltinVariable.LocalIndex)),'dispatch input');
    if Instruction^.Slot=ord(TGUSLBuiltinVariable.LocalIndex) then begin
     Require(Type_.Equals(TGUSLType.UIntType),'local index type');
    end else begin
     Require(Type_.Equals(TGUSLType.Make(TGUSLBase.UInt,3)),'dispatch vector type');
    end;
   end;
   TGUSLIROp.GlobalID:begin
    Arity(0);
    Require(Type_.Equals(TGUSLType.Make(TGUSLBase.UInt,3)),'global ID type');
   end;
   TGUSLIROp.Negate:begin
    Arity(1);
    Require(Type_.IsNumeric and Type_.Equals(ArgumentType(0)),'negation type');
   end;
   TGUSLIROp.Extract:begin
    Arity(1);
    LeftType:=ArgumentType(0);
    Require((LeftType.IsVector and (Instruction^.Immediate<TGUSLUInt32(LeftType.Size))) and Type_.Equals(LeftType.ScalarType),'vector component');
   end;
   TGUSLIROp.Splat:begin
    Arity(1);
    Require(Type_.IsVector and ArgumentType(0).Equals(Type_.ScalarType),'splat type');
   end;
   TGUSLIROp.Binary:begin
    Arity(2);
    LeftType:=ArgumentType(0);
    Require(LeftType.IsNumeric and LeftType.Equals(ArgumentType(1)),'binary operand types');
    if Instruction^.Operator_ in [TGUSLBinaryOperator.Equal..TGUSLBinaryOperator.GreaterEqual] then begin
     Require(LeftType.IsScalar and Type_.Equals(TGUSLType.BoolType),'comparison result');
    end else begin
     Require((Instruction^.Operator_ in [TGUSLBinaryOperator.Add..TGUSLBinaryOperator.Modulo]) and LeftType.Equals(Type_),'arithmetic type');
    end;
   end;
   TGUSLIROp.BufferLoad,TGUSLIROp.BufferStore:begin
    Require((Instruction^.Slot>=0) and (Instruction^.Slot<length(aIR.BufferTypes)),'buffer slot');
    if Instruction^.Opcode=TGUSLIROp.BufferLoad then begin
     Arity(1);
     Require(Type_.Equals(aIR.BufferTypes[Instruction^.Slot]),'buffer load type');
    end else begin
     Arity(2);
     Require(Type_.IsVoid and ArgumentType(1).Equals(aIR.BufferTypes[Instruction^.Slot]),'buffer store type');
    end;
    LeftType:=ArgumentType(0);
    Require(LeftType.IsScalar and LeftType.IsInteger,'buffer subscript');
   end;
   else begin
   end;
  end;
 end;

 // At this point every alias chain terminates. A forwarded phi must agree on every incoming edge.
 for ID:=0 to aIR.ValueCount-1 do begin
  Instruction:=aIR.Value(ID);
  if Instruction^.Alias>=0 then begin
   Source:=aIR.Resolve(ID);
   for Operand in Instruction^.Arguments do begin
    Require(aIR.Resolve(Operand)=Source,'phi alias disagrees with incoming value');
   end;
  end;
 end;

 for BlockID:=0 to aIR.BlockCount-1 do begin
  Block:=aIR.Block(BlockID);
  if Block^.Terminator=TGUSLIRTerminator.Branch then begin
   CheckUse(Block^.Condition,BlockID,high(TGUSLInt32));
   Require(aIR.Value(Block^.Condition)^.ValueType.Equals(TGUSLType.BoolType),'branch condition');
  end;
 end;

end;

end.
