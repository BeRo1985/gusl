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

unit GUSL.ShaderLanguage.IR.Builder;
{$i GUSL.inc}

// A sealed-block SSA builder for a checked compute entry point.

interface

uses Classes,
     SysUtils,
     GUSL.Types,
     GUSL.ShaderLanguage.Types,
     GUSL.ShaderLanguage.Lexer,
     GUSL.ShaderLanguage.Syntax,
     GUSL.ShaderLanguage.Checker,
     GUSL.ShaderLanguage.IR;

// The caller owns this interpreter-compatible CFG. Unsupported expressions retain their source location.
function GUSLBuildIR(const aProgram:TGUSLProgram):TGUSLIRFunction;

// A numeric kernel can use direct instruction selection for the compact CFG.
function GUSLBuildNumericKernel(const aProgram:TGUSLProgram):TGUSLIRFunction;

implementation

type EGUSLIRUnsupported=class(EGUSLError);

     TGUSLIRDefinitions=record
      Sealed:boolean;
      Values:TGUSLInt32DynamicArray;
     end;
     TGUSLIRDefinitionBlocks=array of TGUSLIRDefinitions;

     { TGUSLIRBuilder }

     TGUSLIRBuilder=class
      private
       fIR:TGUSLIRFunction;
       fLocals:TList;
       fDefinitions:TGUSLIRDefinitionBlocks;
       fCurrent:TGUSLInt32;
       function NewBlock:TGUSLInt32;
       procedure Enter(const aBlock:TGUSLInt32);
       procedure Jump(const aTarget:TGUSLInt32);
       procedure Branch(const aCondition,aThen,aElse:TGUSLInt32);
       procedure WriteLocal(const aLocal,aBlock,aValue:TGUSLInt32);
       function ReadLocal(const aLocal,aBlock:TGUSLInt32):TGUSLInt32;
       procedure FillPhi(const aPhi:TGUSLInt32);
       procedure Seal(const aBlock:TGUSLInt32);
       function Local(const aName:TGUSLNameExpression):TGUSLInt32;
       function BufferSlot(const aIndex:TGUSLIndex):TGUSLInt32;
       function Literal(const aType:TGUSLType;const aBits:TGUSLUInt32):TGUSLInt32;
       function Binary(const aNode:TGUSLExpression;const aOperator:TGUSLBinaryOperator;const aLeft,aRight:TGUSLInt32):TGUSLInt32;
       function Expression(const aNode:TGUSLExpression):TGUSLInt32;
       procedure Selection(const aNode:TGUSLIf);
       procedure Loop(const aCondition:TGUSLExpression;const aBody:TGUSLStatement;const aStep:TGUSLExpression);
       procedure Statement(const aNode:TGUSLStatement);
      public
       constructor Create(const aIR:TGUSLIRFunction); reintroduce;
       destructor Destroy; override;
       procedure Build(const aProgram:TGUSLProgram);
     end;

procedure Unsupported(const aNode:TGUSLNode;const aFeature:string);
begin
 raise EGUSLIRUnsupported.CreateAt(aNode.Position,'Numeric IR does not support '+aFeature,aNode.Module);
end;

function NumericValueType(const aType:TGUSLType):boolean;
begin
 result:=(aType.Base in [TGUSLBase.Int,TGUSLBase.UInt,TGUSLBase.Float]) and (aType.IsScalar or aType.IsVector);
end;

{ TGUSLIRBuilder }

constructor TGUSLIRBuilder.Create(const aIR:TGUSLIRFunction);
begin
 inherited Create;
 fIR:=aIR;
 fLocals:=TList.Create;
end;

destructor TGUSLIRBuilder.Destroy;
begin
 FreeAndNil(fLocals);
 inherited Destroy;
end;

function TGUSLIRBuilder.NewBlock:TGUSLInt32;
begin
 result:=fIR.NewBlock;
 if result=length(fDefinitions) then begin
  SetLength(fDefinitions,(result*2)+8);
 end;
end;

procedure TGUSLIRBuilder.Enter(const aBlock:TGUSLInt32);
begin
 fCurrent:=aBlock;
 fIR.EnterBlock(aBlock);
end;

procedure TGUSLIRBuilder.Jump(const aTarget:TGUSLInt32);
begin
 fIR.Block(fCurrent)^.Terminator:=TGUSLIRTerminator.Jump;
 fIR.Block(fCurrent)^.Target:=aTarget;
 fIR.Block(aTarget)^.Parents.Add(fCurrent);
end;

procedure TGUSLIRBuilder.Branch(const aCondition,aThen,aElse:TGUSLInt32);
var Block:PGUSLIRBlock;
begin
 Block:=fIR.Block(fCurrent);
 Block^.Terminator:=TGUSLIRTerminator.Branch;
 Block^.Condition:=aCondition;
 Block^.Target:=aThen;
 Block^.ElseTarget:=aElse;
 fIR.Block(aThen)^.Parents.Add(fCurrent);
 fIR.Block(aElse)^.Parents.Add(fCurrent);
end;

procedure TGUSLIRBuilder.WriteLocal(const aLocal,aBlock,aValue:TGUSLInt32);
begin
 if aLocal>=length(fDefinitions[aBlock].Values) then begin
  SetLength(fDefinitions[aBlock].Values,(aLocal*2)+8);
 end;
 fDefinitions[aBlock].Values[aLocal]:=aValue+1;
end;

function TGUSLIRBuilder.ReadLocal(const aLocal,aBlock:TGUSLInt32):TGUSLInt32;
var Variable:TGUSLVariable;
    Parents:TGUSLIRList;
begin

 if aLocal<length(fDefinitions[aBlock].Values) then begin
  result:=fDefinitions[aBlock].Values[aLocal]-1;
  if result>=0 then begin
   exit;
  end;
 end;

 // Install a provisional definition before following a loop backedge.
 Parents:=fIR.Block(aBlock)^.Parents;
 Variable:=TGUSLVariable(fLocals[aLocal]);
 if fDefinitions[aBlock].Sealed and (Parents.Count=1) then begin
  result:=ReadLocal(aLocal,Parents.Items[0]);
  WriteLocal(aLocal,aBlock,result);
 end else begin
  if fDefinitions[aBlock].Sealed and (Parents.Count=0) then begin
   Unsupported(Variable,'a local read without a reaching definition');
  end;
  result:=fIR.Append(aBlock,TGUSLIROp.Phi,Variable.VariableType,[]);
  fIR.Value(result)^.Slot:=aLocal;
  WriteLocal(aLocal,aBlock,result);
  if fDefinitions[aBlock].Sealed then begin
   FillPhi(result);
  end;
 end;

end;

procedure TGUSLIRBuilder.FillPhi(const aPhi:TGUSLInt32);
var Parents:TGUSLIRList;
    Arguments:TGUSLInt32DynamicArray;
    LocalIndex,Index:TGUSLInt32;
begin
 Parents:=fIR.Block(fIR.Value(aPhi)^.Block)^.Parents;
 LocalIndex:=fIR.Value(aPhi)^.Slot;
 Arguments:=nil;
 SetLength(Arguments,Parents.Count);
 for Index:=0 to Parents.Count-1 do begin
  Arguments[Index]:=ReadLocal(LocalIndex,Parents.Items[Index]);
 end;
 fIR.Value(aPhi)^.Arguments:=Arguments;
end;

procedure TGUSLIRBuilder.Seal(const aBlock:TGUSLInt32);
var Index:TGUSLInt32;
    Phis:TGUSLIRList;
begin
 fDefinitions[aBlock].Sealed:=true;
 Phis:=fIR.Block(aBlock)^.Phis;
 for Index:=0 to Phis.Count-1 do begin
  FillPhi(Phis.Items[Index]);
 end;
end;

function TGUSLIRBuilder.Local(const aName:TGUSLNameExpression):TGUSLInt32;
begin
 result:=fLocals.IndexOf(aName.Variable);
 if result<0 then begin
  Unsupported(aName,'the variable "'+string(aName.Name)+'"');
 end;
end;

function TGUSLIRBuilder.BufferSlot(const aIndex:TGUSLIndex):TGUSLInt32;
var Variable:TGUSLVariable;
begin
 if not (aIndex.Target is TGUSLNameExpression) then begin
  Unsupported(aIndex,'this indexed expression');
 end;
 Variable:=TGUSLNameExpression(aIndex.Target).Variable;
 if (not assigned(Variable)) or (Variable.Kind<>TGUSLVariableKind.Buffer) then begin
  Unsupported(aIndex,'indexing this storage class');
 end;
 result:=Variable.Slot;
end;

function TGUSLIRBuilder.Literal(const aType:TGUSLType;const aBits:TGUSLUInt32):TGUSLInt32;
begin
 result:=fIR.Append(fCurrent,TGUSLIROp.Literal,aType,[]);
 fIR.Value(result)^.Immediate:=aBits;
end;

function TGUSLIRBuilder.Binary(const aNode:TGUSLExpression;const aOperator:TGUSLBinaryOperator;const aLeft,aRight:TGUSLInt32):TGUSLInt32;
var OperandType:TGUSLType;
begin
 OperandType:=fIR.Value(aLeft)^.ValueType;
 if not OperandType.Equals(fIR.Value(aRight)^.ValueType) then begin
  Unsupported(aNode,'mixed operand shapes');
 end;
 if aOperator in [TGUSLBinaryOperator.Equal..TGUSLBinaryOperator.GreaterEqual] then begin
  if not (NumericValueType(OperandType) and OperandType.IsScalar) then begin
   Unsupported(aNode,'this comparison');
  end;
 end else if not ((aOperator in [TGUSLBinaryOperator.Add..TGUSLBinaryOperator.Modulo]) and NumericValueType(OperandType)) then begin
  Unsupported(aNode,'this binary operator');
 end;
 result:=fIR.Append(fCurrent,TGUSLIROp.Binary,aNode.ExpressionType,[aLeft,aRight]);
 fIR.Value(result)^.Operator_:=aOperator;
end;

function TGUSLIRBuilder.Expression(const aNode:TGUSLExpression):TGUSLInt32;
var Name:TGUSLNameExpression;
    Assignment:TGUSLAssignment;
    Member:TGUSLMember;
    Unary:TGUSLUnary;
    Call:TGUSLCall;
    Source:TGUSLExpression;
    Left,Right,Slot,Index,LocalIndex:TGUSLInt32;
    Operation:TGUSLBinaryOperator;
    FloatValue:TGUSLFloat;
    Bits:TGUSLUInt32;
begin

 result:=-1;
 if not (NumericValueType(aNode.ExpressionType) or aNode.ExpressionType.Equals(TGUSLType.BoolType)) then begin
  Unsupported(aNode,'values of type '+string(aNode.ExpressionType.Name));
 end;

 if aNode is TGUSLLiteral then begin
  if TGUSLLiteral(aNode).Kind=TGUSLLiteralKind.Bool then begin
   result:=Literal(aNode.ExpressionType,ord(TGUSLLiteral(aNode).BoolValue));
  end else if aNode.ExpressionType.Base=TGUSLBase.Float then begin
   FloatValue:=TGUSLLiteral(aNode).FloatValue;
   Move(FloatValue,Bits,SizeOf(Bits));
   result:=Literal(aNode.ExpressionType,Bits);
  end else begin
   result:=Literal(aNode.ExpressionType,TGUSLUInt32(TGUSLLiteral(aNode).IntValue));
  end;
 end else if aNode is TGUSLNameExpression then begin
  Name:=TGUSLNameExpression(aNode);
  if not assigned(Name.Variable) then begin
   Unsupported(aNode,'an indirect symbol');
  end;
  if (Name.Variable.Kind=TGUSLVariableKind.Builtin) and (Name.Variable.Slot=ord(TGUSLBuiltinVariable.GlobalID)) then begin
   result:=fIR.Append(fCurrent,TGUSLIROp.GlobalID,aNode.ExpressionType,[]);
  end else if (Name.Variable.Kind=TGUSLVariableKind.Builtin) and
              (TGUSLBuiltinVariable(Name.Variable.Slot) in [TGUSLBuiltinVariable.LocalID..TGUSLBuiltinVariable.LocalIndex]) then begin
   result:=fIR.Append(fCurrent,TGUSLIROp.DispatchInput,aNode.ExpressionType,[]);
   fIR.Value(result)^.Slot:=Name.Variable.Slot;
  end else if Name.Variable.Kind=TGUSLVariableKind.Push then begin
   result:=fIR.Append(fCurrent,TGUSLIROp.PushLoad,aNode.ExpressionType,[]);
   fIR.Value(result)^.Slot:=Name.Variable.Slot;
  end else begin
   result:=ReadLocal(Local(Name),fCurrent);
  end;
 end else if aNode is TGUSLMember then begin
  Member:=TGUSLMember(aNode);
  if (Member.Count<>1) or (Member.MemberIndex>=0) then begin
   Unsupported(Member,'this member selection');
  end;
  Left:=Expression(Member.Target);
  result:=fIR.Append(fCurrent,TGUSLIROp.Extract,aNode.ExpressionType,[Left]);
  fIR.Value(result)^.Immediate:=Member.Swizzle[0];
 end else if aNode is TGUSLIndex then begin
  Slot:=BufferSlot(TGUSLIndex(aNode));
  Index:=Expression(TGUSLIndex(aNode).Index);
  result:=fIR.Append(fCurrent,TGUSLIROp.BufferLoad,aNode.ExpressionType,[Index]);
  fIR.Value(result)^.Slot:=Slot;
 end else if aNode is TGUSLBinary then begin
  Left:=Expression(TGUSLBinary(aNode).Left);
  Right:=Expression(TGUSLBinary(aNode).Right);
  result:=Binary(aNode,TGUSLBinary(aNode).Operator_,Left,Right);
 end else if aNode is TGUSLAssignment then begin

  // Evaluate the destination index once, before the value to be stored.
  Assignment:=TGUSLAssignment(aNode);
  LocalIndex:=-1;
  Slot:=-1;
  Index:=-1;
  if Assignment.Target is TGUSLNameExpression then begin
   LocalIndex:=Local(TGUSLNameExpression(Assignment.Target));
  end else if Assignment.Target is TGUSLIndex then begin
   Slot:=BufferSlot(TGUSLIndex(Assignment.Target));
   Index:=Expression(TGUSLIndex(Assignment.Target).Index);
  end else begin
   Unsupported(aNode,'this assignment destination');
  end;
  if Assignment.Operator_<>TGUSLAssignmentOperator.Assign then begin
   if (LocalIndex<0) or not (Assignment.Operator_ in [TGUSLAssignmentOperator.Add..TGUSLAssignmentOperator.Modulo]) then begin
    Unsupported(aNode,'this compound assignment');
   end;
   Left:=ReadLocal(LocalIndex,fCurrent);
   Right:=Expression(Assignment.Value);
   Operation:=TGUSLBinaryOperator(ord(Assignment.Operator_)-ord(TGUSLAssignmentOperator.Add));
   result:=Binary(aNode,Operation,Left,Right);
  end else begin
   result:=Expression(Assignment.Value);
  end;
  if LocalIndex>=0 then begin
   WriteLocal(LocalIndex,fCurrent,result);
  end else begin
   Right:=fIR.Append(fCurrent,TGUSLIROp.BufferStore,TGUSLType.VoidType,[Index,result]);
   fIR.Value(Right)^.Slot:=Slot;
  end;

 end else if aNode is TGUSLUnary then begin
  Unary:=TGUSLUnary(aNode);
  if (Unary.Operator_ in [TGUSLUnaryOperator.PreIncrement..TGUSLUnaryOperator.PostDecrement]) and
     ((Unary.Operand is TGUSLNameExpression) and aNode.ExpressionType.IsScalar) then begin
   LocalIndex:=Local(TGUSLNameExpression(Unary.Operand));
   Left:=ReadLocal(LocalIndex,fCurrent);
   if aNode.ExpressionType.Base=TGUSLBase.Float then begin
    Right:=Literal(aNode.ExpressionType,$3f800000);
   end else begin
    Right:=Literal(aNode.ExpressionType,1);
   end;
   if Unary.Operator_ in [TGUSLUnaryOperator.PreIncrement,TGUSLUnaryOperator.PostIncrement] then begin
    Operation:=TGUSLBinaryOperator.Add;
   end else begin
    Operation:=TGUSLBinaryOperator.Subtract;
   end;
   result:=Binary(aNode,Operation,Left,Right);
   WriteLocal(LocalIndex,fCurrent,result);
   if Unary.Operator_ in [TGUSLUnaryOperator.PostIncrement,TGUSLUnaryOperator.PostDecrement] then begin
    result:=Left;
   end;
  end else if (Unary.Operator_=TGUSLUnaryOperator.Negate) and NumericValueType(aNode.ExpressionType) then begin
   Right:=Expression(Unary.Operand);
   result:=fIR.Append(fCurrent,TGUSLIROp.Negate,aNode.ExpressionType,[Right]);
  end else begin
   Unsupported(aNode,'this unary operator');
  end;
 end else if (aNode is TGUSLConvert) or (aNode is TGUSLCall) then begin
  if aNode is TGUSLConvert then begin
   Source:=TGUSLConvert(aNode).Value;
  end else begin
   Call:=TGUSLCall(aNode);
   if (Call.Kind<>TGUSLCallKind.Construct) or (length(Call.Arguments)<>1) then begin
    Unsupported(aNode,'call to "'+string(Call.Name)+'"');
   end;
   Source:=Call.Arguments[0];
  end;
  Left:=Expression(Source);
  if Source.ExpressionType.Equals(aNode.ExpressionType) then begin
   result:=Left;
  end else if aNode.ExpressionType.IsVector and Source.ExpressionType.Equals(aNode.ExpressionType.ScalarType) then begin
   result:=fIR.Append(fCurrent,TGUSLIROp.Splat,aNode.ExpressionType,[Left]);
  end else begin
   Unsupported(aNode,'this conversion');
  end;
 end else begin
  Unsupported(aNode,aNode.ClassName);
 end;

end;

procedure TGUSLIRBuilder.Selection(const aNode:TGUSLIf);
var Condition,ThenBlock,ElseBlock,Merge:TGUSLInt32;
begin
 Condition:=Expression(aNode.Condition);
 ThenBlock:=NewBlock;
 ElseBlock:=NewBlock;
 Merge:=NewBlock;
 fIR.Block(fCurrent)^.Merge:=Merge;
 Branch(Condition,ThenBlock,ElseBlock);

 Seal(ThenBlock);
 Enter(ThenBlock);
 Statement(aNode.ThenPart);
 Jump(Merge);
 Seal(ElseBlock);
 Enter(ElseBlock);
 Statement(aNode.ElsePart);
 Jump(Merge);

 Seal(Merge);
 Enter(Merge);
end;

procedure TGUSLIRBuilder.Loop(const aCondition:TGUSLExpression;const aBody:TGUSLStatement;const aStep:TGUSLExpression);
var Header,Body,ContinueTarget,Merge,Condition:TGUSLInt32;
begin

 Header:=NewBlock;
 Body:=NewBlock;
 ContinueTarget:=NewBlock;
 Merge:=NewBlock;
 Jump(Header);
 Enter(Header);
 fIR.Block(Header)^.Merge:=Merge;
 fIR.Block(Header)^.ContinueTarget:=ContinueTarget;
 if assigned(aCondition) then begin
  Condition:=Expression(aCondition);
 end else begin
  Condition:=Literal(TGUSLType.BoolType,1);
 end;
 Branch(Condition,Body,Merge);

 Seal(Body);
 Enter(Body);
 Statement(aBody);
 Jump(ContinueTarget);
 Seal(ContinueTarget);
 Enter(ContinueTarget);
 if assigned(aStep) then begin
  Expression(aStep);
 end;
 Jump(Header);

 // The final predecessor may define values used by the condition or by later iterations.
 Seal(Header);
 Seal(Merge);
 Enter(Merge);

end;

procedure TGUSLIRBuilder.Statement(const aNode:TGUSLStatement);
var Child:TGUSLStatement;
    Declaration:TGUSLDeclaration;
    Variable:TGUSLVariable;
    Index,Value:TGUSLInt32;
begin
 if not assigned(aNode) then begin
  exit;
 end;
 if aNode is TGUSLBlock then begin
  for Child in TGUSLBlock(aNode).Statements do begin
   Statement(Child);
  end;
 end else if aNode is TGUSLDeclaration then begin
  Declaration:=TGUSLDeclaration(aNode);
  for Index:=0 to length(Declaration.Variables)-1 do begin
   Variable:=Declaration.Variables[Index];
   if not assigned(Declaration.Initializers[Index]) then begin
    Unsupported(Variable,'uninitialized local declarations');
   end;
   Value:=Expression(Declaration.Initializers[Index]);
   WriteLocal(fLocals.Add(Variable),fCurrent,Value);
  end;
 end else if aNode is TGUSLExpressionStatement then begin
  Expression(TGUSLExpressionStatement(aNode).Expression);
 end else if aNode is TGUSLIf then begin
  Selection(TGUSLIf(aNode));
 end else if aNode is TGUSLFor then begin
  if assigned(TGUSLFor(aNode).ConditionDeclaration) then begin
   Unsupported(aNode,'a declaration in the loop condition');
  end;
  Statement(TGUSLFor(aNode).Init);
  Loop(TGUSLFor(aNode).Condition,TGUSLFor(aNode).Body,TGUSLFor(aNode).Step);
 end else if (aNode is TGUSLWhile) and not TGUSLWhile(aNode).TestAfterBody then begin
  Loop(TGUSLWhile(aNode).Condition,TGUSLWhile(aNode).Body,nil);
 end else begin
  Unsupported(aNode,aNode.ClassName);
 end;
end;

procedure TGUSLIRBuilder.Build(const aProgram:TGUSLProgram);
var Variable:TGUSLVariable;
begin

 if aProgram.EntryPoint.Stage<>TGUSLStage.Compute then begin
  Unsupported(aProgram.EntryPoint,'this shader stage');
 end;
 if (length(aProgram.Functions)<>1) or (length(aProgram.Constants)<>0) then begin
  Unsupported(aProgram.EntryPoint,'additional functions or module variables');
 end;

 // The first shared profile exposes ordinary std430 arrays to all three writers.
 for Variable in aProgram.Buffers do begin
  if ((not Variable.IsArray) or Variable.DirectBlock) or (Variable.DescriptorLength<>0) then begin
   Unsupported(Variable,'this storage buffer declaration');
  end;
  if (Variable.BlockLayout<>TGUSLBlockLayout.STD430) or Variable.VariableType.RowMajorStorage then begin
   Unsupported(Variable,'this storage buffer layout');
  end;
  if not NumericValueType(Variable.VariableType) then begin
   Unsupported(Variable,'storage buffer elements of type '+string(Variable.VariableType.Name));
  end;
 end;

 for Variable in aProgram.PushConstants do begin
  if not (NumericValueType(Variable.VariableType) or Variable.VariableType.Equals(TGUSLType.BoolType)) then begin
   Unsupported(Variable,'this push constant layout');
  end;
 end;
 fIR.SetPushLayout(aProgram.PushConstants);
 Enter(NewBlock);
 Seal(fCurrent);
 Statement(aProgram.EntryPoint.Body);
 fIR.Block(fCurrent)^.Terminator:=TGUSLIRTerminator.Return_;
 fIR.SimplifyPhis;

end;

function GUSLBuildIR(const aProgram:TGUSLProgram):TGUSLIRFunction;
var Builder:TGUSLIRBuilder;
begin
 result:=TGUSLIRFunction.Create(aProgram.Buffers);
 try
  Builder:=TGUSLIRBuilder.Create(result);
  try
   Builder.Build(aProgram);
  finally
   FreeAndNil(Builder);
  end;
 except
  FreeAndNil(result);
  raise;
 end;
end;

function GUSLBuildNumericKernel(const aProgram:TGUSLProgram):TGUSLIRFunction;
begin
 if ((aProgram.EntryPoint.Stage<>TGUSLStage.Compute) or (length(aProgram.Functions)<>1)) or
    ((aProgram.Precise or (length(aProgram.Constants)<>0)) or (length(aProgram.UniformValues)<>0)) then begin
  result:=nil;
  exit;
 end;
 try
  result:=GUSLBuildIR(aProgram);
 except
  on EGUSLIRUnsupported do begin
   result:=nil;
  end;
 end;
end;

end.
