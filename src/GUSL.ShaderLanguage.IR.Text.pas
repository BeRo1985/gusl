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
     GUSL.ShaderLanguage.IR,
     GUSL.ShaderLanguage.IR.Module;

type TGUSLIRLine=procedure(const aText:TGUSLUTF8String) of object;
     TGUSLIRExpressionText=function(const aValue:TGUSLOperand;const aTarget:boolean):TGUSLUTF8String of object;
     TGUSLIRStatementText=procedure(const aRegion:TGUSLIRRegion) of object;
     TGUSLIRTypeName=function(const aType:TGUSLType):TGUSLUTF8String of object;
     TGUSLIRVariableName=function(const aVariable:TGUSLVariable):TGUSLUTF8String of object;
     TGUSLIRDivision=function(const aOperator:TGUSLBinaryOperator;const aType:TGUSLType;
                              const aLeft,aRight:TGUSLUTF8String):TGUSLUTF8String of object;

// Textual definitions, predecessor/value pairs and branch targets of a verified function.
function GUSLIRDump(const aIR:TGUSLIRFunction):TGUSLUTF8String;

procedure GUSLWriteIRRegions(const aModule:TGUSLIRModule;const aFunction:TGUSLInt32;var aIndent:TGUSLInt32;
                             const aLine:TGUSLIRLine;const aExpression:TGUSLIRExpressionText;
                             const aLeaf:TGUSLIRStatementText;const aNameOf:TGUSLIRVariableName;const aTypeName:TGUSLIRTypeName);

// Each target supplies the names for its types, bindings and integer division helpers.
procedure GUSLWriteIRBody(const aIR:TGUSLIRFunction;const aProgram:TGUSLProgram;const aLine:TGUSLIRLine;
                          const aTypeName:TGUSLIRTypeName;const aNameOf:TGUSLIRVariableName;const aDivision:TGUSLIRDivision);

implementation

uses TypInfo,GUSL.ShaderLanguage.Lexer,GUSL.ShaderLanguage.Layout;

function GUSLIRDump(const aIR:TGUSLIRFunction):TGUSLUTF8String;
const Names:array[TGUSLIROp] of shortstring=('literal','phi','binary','load','store','globalID','extract','splat','push','dispatch','negate');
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
     TGUSLIROp.PushLoad,TGUSLIROp.DispatchInput:begin
      Text:=Text+' '+IntToStr(Instruction^.Slot);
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
     FloatValue:TGUSLFloat;
 begin
  Instruction:=aIR.Value(aID);
  case Instruction^.Opcode of
   TGUSLIROp.Literal:begin
    case Instruction^.ValueType.Base of
     TGUSLBase.Float:begin
      Move(Instruction^.Immediate,FloatValue,SizeOf(FloatValue));
      Text:=GUSLFloatText(FloatValue)+'f';
     end;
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
    if (Instruction^.ValueType.Base=TGUSLBase.Float) and (Instruction^.Operator_=TGUSLBinaryOperator.Divide) then begin
     Text:=Left+' / '+Right;
    end else if Instruction^.Operator_ in [TGUSLBinaryOperator.Divide,TGUSLBinaryOperator.Modulo] then begin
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
   TGUSLIROp.DispatchInput:begin
    Text:=aNameOf(aProgram.Builtins[TGUSLBuiltinVariable(Instruction^.Slot)]);
   end;
   TGUSLIROp.PushLoad:begin
    Text:=aNameOf(aProgram.PushConstants[Instruction^.Slot]);
   end;
   TGUSLIROp.Extract:begin
    Text:=Name(Instruction^.Arguments[0])+'['+IntToStr(Instruction^.Immediate)+']';
   end;
   TGUSLIROp.Splat:begin
    Text:=aTypeName(Instruction^.ValueType)+'('+Name(Instruction^.Arguments[0])+')';
   end;
   TGUSLIROp.Negate:begin
    Text:='-'+Name(Instruction^.Arguments[0]);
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

procedure GUSLWriteIRRegions(const aModule:TGUSLIRModule;const aFunction:TGUSLInt32;var aIndent:TGUSLInt32;
                             const aLine:TGUSLIRLine;const aExpression:TGUSLIRExpressionText;
                             const aLeaf:TGUSLIRStatementText;const aNameOf:TGUSLIRVariableName;const aTypeName:TGUSLIRTypeName);
var Graph:TGUSLIRFlowGraph;
    Root,Version:TGUSLInt32;
    Storage:TGUSLIRRegion;

 function Name(const aVersion:TGUSLInt32):TGUSLUTF8String;
 begin
  result:=aNameOf(Graph.Versions[Graph.Versions[aVersion].Representative].Storage);
 end;

 function Sequence(const aFirst,aSecond:TGUSLUTF8String):TGUSLUTF8String;
 begin
  if length(aFirst)=0 then begin
   result:=aSecond;
  end else if length(aSecond)=0 then begin
   result:=aFirst;
  end else begin
   result:=aFirst+','+aSecond;
  end;
 end;

 // Capture every incoming value before modifying any destination of this edge.
 function Copies(const aFrom,aTo:TGUSLInt32):TGUSLUTF8String;
 var Block:TGUSLIRFlowBlock;
     Parent,Index,Phi,Incoming:TGUSLInt32;
     Writes,Temporary:TGUSLUTF8String;
 begin
  result:='';
  if (aFrom<0) or (aTo<0) then begin
   exit;
  end;
  Block:=Graph.Blocks[aTo];
  if Block.Phis.Count=0 then begin
   exit;
  end;
  Parent:=0;
  while (Parent<Block.Parents.Count) and (Block.Parents.Items[Parent]<>aFrom) do begin
   inc(Parent);
  end;
  if Parent=Block.Parents.Count then begin
   raise EGUSLError.Create('Missing SSA predecessor for a source edge');
  end;

  Writes:='';
  for Index:=0 to Block.Phis.Count-1 do begin
   Phi:=Block.Phis.Items[Index];
   if Graph.Versions[Phi].Representative=Phi then begin
    Incoming:=Graph.Versions[Phi].Incoming[Parent];
    if Graph.Versions[Incoming].Representative<>Phi then begin
     Temporary:='gusl_edge'+IntToStr(Phi);
     result:=Sequence(result,Temporary+'='+Name(Incoming));
     Writes:=Sequence(Writes,Name(Phi)+'='+Temporary);
    end;
   end;
  end;
  result:=Sequence(result,Writes);
 end;

 procedure Edge(const aFrom,aTo:TGUSLInt32);
 var Transfers:TGUSLUTF8String;
 begin
  Transfers:=Copies(aFrom,aTo);
  if length(Transfers)>0 then begin
   aLine(Transfers+';');
  end;
 end;

 function After(const aChild,aEmptyBlock:TGUSLInt32):TGUSLInt32;
 begin
  if aChild>=0 then begin
   result:=aModule.RegionAt(aChild).ExitBlock;
  end else begin
   result:=aEmptyBlock;
  end;
 end;

 function Text(const aValue:TGUSLInt32):TGUSLUTF8String;
 var Value:TGUSLOperand;
     Written,Previous:TGUSLInt32;
 begin
  Value:=aModule.ValueRef(aValue);
  result:=aExpression(Value,false);
  if (Value.Op=TGUSLIRValueOp.Store) or ((Value.Op=TGUSLIRValueOp.Unary) and
     (Value.Data.UnaryOperator in [TGUSLUnaryOperator.PreIncrement..TGUSLUnaryOperator.PostDecrement])) then begin
   Written:=Value.Input(0).LocalVersion;
   if Written>0 then begin
    Previous:=Graph.Versions[Written].Previous;
    if Previous>0 then begin
     result:='('+Name(Written)+'='+Name(Previous)+','+result+')';
    end;
   end;
  end;
 end;

 procedure WriteRegion(const aID:TGUSLInt32); forward;

 procedure Arm(const aChild,aFrom,aEntry,aExit:TGUSLInt32);
 begin
  aLine('{');
  inc(aIndent);
  Edge(aFrom,aEntry);
  WriteRegion(aChild);
  Edge(After(aChild,aEntry),aExit);
  dec(aIndent);
  aLine('}');
 end;

 procedure WriteLoop(const aRegion:TGUSLIRRegion);
 var Head,Test,Body,Step,Merge,FromBlock,Child:TGUSLInt32;
     Condition,Update,ContinueCondition:TGUSLUTF8String;
     Declaration:TGUSLIRRegion;
 begin
  Head:=aRegion.LoopHead;
  Test:=Graph.Blocks[Head].Target;
  Body:=Graph.Blocks[Test].Target;
  Step:=Graph.Blocks[Head].ContinueTarget;
  Merge:=Graph.Blocks[Head].Merge;
  FromBlock:=aRegion.EntryBlock;
  Child:=aRegion.Children[length(aRegion.Children)-1];

  aLine('{');
  inc(aIndent);
  Condition:='true';
  Update:='';
  if aRegion.Inputs[0]>=0 then begin
   Condition:=Text(aRegion.Inputs[0]);
  end;
  if aRegion.ForLoop then begin
   WriteRegion(aRegion.Children[0]);
   FromBlock:=After(aRegion.Children[0],FromBlock);
   if aRegion.Children[1]>=0 then begin
    Declaration:=aModule.RegionAt(aRegion.Children[1]);
    aLine('bool '+aNameOf(Declaration.Variables[0])+';');
    Condition:='('+aNameOf(Declaration.Variables[0])+'='+Text(Declaration.Inputs[0])+')';
   end;
   if aRegion.Inputs[1]>=0 then begin
    Update:=Text(aRegion.Inputs[1]);
   end;
  end;

  Edge(FromBlock,Head);
  if aRegion.TestAfterBody then begin
   aLine('do {');
  end else begin
   Update:=Sequence(Update,Copies(Step,Head));
   aLine('for(;;'+Update+') {');
  end;
  inc(aIndent);
  Edge(Head,Test);
  if (not aRegion.TestAfterBody) and (aRegion.Inputs[0]>=0) then begin
   aLine('if(!('+Condition+')) {');
   inc(aIndent);
   Edge(Test,Merge);
   aLine('break;');
   dec(aIndent);
   aLine('}');
  end;
  Edge(Test,Body);
  WriteRegion(Child);
  Edge(After(Child,Body),Step);
  dec(aIndent);
  if aRegion.TestAfterBody then begin
   ContinueCondition:=Sequence(Copies(Step,Head),'true');
   Update:=Sequence(Copies(Step,Merge),'false');
   aLine('} while(('+Condition+')?('+ContinueCondition+'):('+Update+'));');
  end else begin
   aLine('}');
  end;
  dec(aIndent);
  aLine('}');
 end;

 procedure WriteSwitch(const aID:TGUSLInt32;const aRegion:TGUSLIRRegion);
 var Dispatch:TGUSLIRFlowBlock;
     Index,Entry,Next:TGUSLInt32;
     Flag,Suffix,Transfers:TGUSLUTF8String;
     TrackDispatch:boolean;
 begin
  Dispatch:=Graph.Blocks[aRegion.EntryBlock];
  Flag:='gusl_dispatch'+IntToStr(aID);
  Suffix:=':';
  if aModule.ValueRef(aRegion.Inputs[0]).ExpressionType.Base=TGUSLBase.UInt then begin
   Suffix:='u:';
  end;
  aLine('{');
  inc(aIndent);
  // Distinguish dispatch from fall-through only at labels with incoming copies.
  TrackDispatch:=(Dispatch.Target=Dispatch.Merge) and (length(Copies(aRegion.EntryBlock,Dispatch.Merge))>0);
  for Index:=0 to Dispatch.Cases.Count-1 do begin
   if length(Copies(aRegion.EntryBlock,Dispatch.Cases.Items[Index]))>0 then begin
    TrackDispatch:=true;
    break;
   end;
  end;
  if TrackDispatch then begin
   aLine('bool '+Flag+'=true;');
  end;
  aLine('switch('+Text(aRegion.Inputs[0])+') {');
  inc(aIndent);
  for Index:=0 to length(aRegion.Cases)-1 do begin
   Entry:=Dispatch.Cases.Items[Index];
   if aRegion.Cases[Index].IsDefault then begin
    aLine('default:');
   end else begin
    aLine('case '+IntToStr(aRegion.Cases[Index].Value)+Suffix);
   end;
   Transfers:=Copies(aRegion.EntryBlock,Entry);
   if length(Transfers)>0 then begin
    aLine('if('+Flag+') { '+Transfers+'; }');
   end;
   if TrackDispatch then begin
    aLine(Flag+'=false;');
   end;
   WriteRegion(aRegion.Children[Index]);
   if (Index+1)<length(aRegion.Children) then begin
    Next:=Dispatch.Cases.Items[Index+1];
   end else begin
    Next:=Dispatch.Merge;
   end;
   Edge(After(aRegion.Children[Index],Entry),Next);
  end;
  if Dispatch.Target=Dispatch.Merge then begin
   Transfers:=Copies(aRegion.EntryBlock,Dispatch.Merge);
   if length(Transfers)>0 then begin
    // A final fall-through has already transferred its values into the merge.
    aLine('default: if('+Flag+') { '+Transfers+'; }');
   end;
  end;
  dec(aIndent);
  aLine('}');
  dec(aIndent);
  aLine('}');
 end;

 procedure WriteRegion(const aID:TGUSLInt32);
 var Region,Item:TGUSLIRRegion;
     Block:TGUSLIRFlowBlock;
     Index,Definition:TGUSLInt32;
     Value:TGUSLOperand;
 begin
  if aID<0 then begin
   exit;
  end;
  Region:=aModule.RegionAt(aID);
  if Region.EntryBlock<0 then begin
   exit;
  end;
  Block:=Graph.Blocks[Region.EntryBlock];
  case Region.Op of
   TGUSLIRRegionOp.Block:begin
    aLine('{');
    inc(aIndent);
    for Index in Region.Children do begin
     WriteRegion(Index);
    end;
    dec(aIndent);
    aLine('}');
   end;
   TGUSLIRRegionOp.Selection:begin
    aLine('if('+Text(Region.Inputs[0])+')');
    Arm(Region.Children[0],Region.EntryBlock,Block.Target,Block.Merge);
    aLine('else');
    Arm(Region.Children[1],Region.EntryBlock,Block.FalseTarget,Block.Merge);
   end;
   TGUSLIRRegionOp.Loop:begin
    WriteLoop(Region);
   end;
   TGUSLIRRegionOp.Switch:begin
    WriteSwitch(aID,Region);
   end;
   TGUSLIRRegionOp.Break_,TGUSLIRRegionOp.Continue_:begin
    Edge(Region.EntryBlock,Block.Target);
    if Region.Op=TGUSLIRRegionOp.Break_ then begin
     aLine('break;');
    end else begin
     aLine('continue;');
    end;
   end;
   TGUSLIRRegionOp.Declare:begin
    for Index:=0 to length(Region.Variables)-1 do begin
     Definition:=Region.Definitions[Index];
     if Definition>0 then begin
      if Region.Inputs[Index]>=0 then begin
       aLine(Name(Definition)+'='+Text(Region.Inputs[Index])+';');
      end;
     end else begin
      Item:=Region;
      Item.Variables:=[Region.Variables[Index]];
      Item.Inputs:=[Region.Inputs[Index]];
      aLeaf(Item);
     end;
    end;
   end;
   TGUSLIRRegionOp.Evaluate:begin
    Value:=aModule.ValueRef(Region.Inputs[0]);
    if Value.Valid then begin
     aLine(Text(Region.Inputs[0])+';');
     if ((Value.Op=TGUSLIRValueOp.Call) and (Value.Info.Kind=TGUSLCallKind.Builtin)) and
        (GUSLBuiltinAt(Value.Info.Builtin).Code=TGUSLBuiltinCode.EmitMeshTasks) then begin
      aLine('return;');
     end;
    end;
   end;
   TGUSLIRRegionOp.Return_:begin
    if Region.Inputs[0]>=0 then begin
     aLine('return '+Text(Region.Inputs[0])+';');
    end else begin
     aLine('return;');
    end;
   end;
   else begin
    aLeaf(Region);
   end;
  end;
 end;

begin

 Graph:=aModule.Graph(aFunction);
 Root:=aModule.FunctionRoot(aFunction);
 aLine('{');
 inc(aIndent);
 Storage:=Default(TGUSLIRRegion);
 Storage.Op:=TGUSLIRRegionOp.Declare;
 Storage.Inputs:=[-1];
 for Version:=1 to length(Graph.Versions)-1 do begin
  if Graph.Versions[Version].Representative=Version then begin
   Storage.Variables:=[Graph.Versions[Version].Storage];
   aLeaf(Storage);
   if Graph.Versions[Version].Phi and (length(Graph.Versions[Version].Incoming)>0) then begin
    aLine(aTypeName(Storage.Variables[0].VariableType)+' gusl_edge'+IntToStr(Version)+';');
   end;
  end;
 end;
 WriteRegion(Root);
 dec(aIndent);
 aLine('}');

end;

end.
