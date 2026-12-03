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

unit GUSL.ShaderLanguage.ASTOptimizer;
{$i GUSL.inc}

// Simplification of typed expressions and constant branches before shader code generation.

interface

uses GUSL.Types,
     GUSL.ShaderLanguage.Types,
     GUSL.ShaderLanguage.Syntax,
     GUSL.ShaderLanguage.Checker;

// Folds scalar integer and Boolean expressions in the checked program.
procedure GUSLOptimizeAST(const aProgram:TGUSLProgram);

implementation

// A scalar value with the type and source location of the expression it replaces.
function NewLiteral(const aArena:TGUSLArena;const aExpression:TGUSLExpression;const aValue:TGUSLInt64):TGUSLExpression;
var Literal:TGUSLLiteral;
begin

 // Out-of-range signed arithmetic stays with the backend. The magnitude of INT_MIN also needs
 // special spelling to be a signed literal in every text backend.
 if (aExpression.ExpressionType.Base=TGUSLBase.Int) and
    ((aValue<=low(TGUSLInt32)) or (aValue>high(TGUSLInt32))) then begin
  result:=aExpression;
  exit;
 end;

 Literal:=TGUSLLiteral(aArena.Own(TGUSLLiteral.Create));
 Literal.Module:=aExpression.Module;
 Literal.Position:=aExpression.Position;
 Literal.ExpressionType:=aExpression.ExpressionType;
 Literal.IntValue:=aValue;
 case Literal.ExpressionType.Base of
  TGUSLBase.Bool:begin
   Literal.Kind:=TGUSLLiteralKind.Bool;
   Literal.BoolValue:=aValue<>0;
  end;
  TGUSLBase.UInt:begin
   Literal.Kind:=TGUSLLiteralKind.UInt;
   Literal.IntValue:=TGUSLUInt32(aValue);
  end;
  else begin
   Literal.Kind:=TGUSLLiteralKind.Int;
  end;
 end;
 Literal.FloatValue:=Literal.IntValue;
 result:=Literal;

end;

// The exact scalar value that is safe to evaluate with integer arithmetic.
function ScalarValue(const aExpression:TGUSLExpression;out aValue:TGUSLInt64):boolean;
var Literal:TGUSLLiteral;
begin
 result:=false;
 if aExpression is TGUSLLiteral then begin
  Literal:=TGUSLLiteral(aExpression);
  aValue:=Literal.IntValue;
  case Literal.Kind of
   TGUSLLiteralKind.Bool:begin
    aValue:=ord(Literal.BoolValue);
    result:=true;
   end;
   TGUSLLiteralKind.Int:begin
    result:=(aValue>=low(TGUSLInt32)) and (aValue<=high(TGUSLInt32));
   end;
   TGUSLLiteralKind.UInt:begin
    result:=(aValue>=0) and (aValue<=high(TGUSLUInt32));
   end;
   else begin
   end;
  end;
 end;
end;

// Only a constant left operand can discard the unevaluated side of && or ||.
function FoldBinary(const aArena:TGUSLArena;const aBinary:TGUSLBinary):TGUSLExpression;
var Left,Right,Value:TGUSLInt64;
begin

 result:=aBinary;
 if not ScalarValue(aBinary.Left,Left) then begin
  exit;
 end;

 if aBinary.Operator_ in [TGUSLBinaryOperator.LogicalAnd,TGUSLBinaryOperator.LogicalOr] then begin
  if ((aBinary.Operator_=TGUSLBinaryOperator.LogicalAnd) and (Left=0)) or
     ((aBinary.Operator_=TGUSLBinaryOperator.LogicalOr) and (Left<>0)) then begin
   result:=aBinary.Left;
  end else begin
   result:=aBinary.Right;
  end;
  exit;
 end;

 if not ScalarValue(aBinary.Right,Right) then begin
  exit;
 end;

 // Unsigned multiplication takes its low 32 bits. Signed arithmetic uses a wider intermediate.
 case aBinary.Operator_ of
  TGUSLBinaryOperator.Add:begin
   Value:=Left+Right;
  end;
  TGUSLBinaryOperator.Subtract:begin
   Value:=Left-Right;
  end;
  TGUSLBinaryOperator.Multiply:begin
   if aBinary.ExpressionType.Base=TGUSLBase.UInt then begin
    Value:=TGUSLUInt32(TGUSLUInt32(Left)*TGUSLUInt32(Right));
   end else begin
    Value:=Left*Right;
   end;
  end;
  TGUSLBinaryOperator.Divide,TGUSLBinaryOperator.Modulo:begin
   if Right=0 then begin
    Value:=0;
   end else if (Left=low(TGUSLInt32)) and (Right=-1) then begin
    if aBinary.Operator_=TGUSLBinaryOperator.Divide then begin
     result:=aBinary.Left;
     exit;
    end;
    Value:=0;
   end else if aBinary.Operator_=TGUSLBinaryOperator.Divide then begin
    Value:=Left div Right;
   end else begin
    Value:=Left mod Right;
   end;
  end;
  TGUSLBinaryOperator.BitAnd:begin
   Value:=Left and Right;
  end;
  TGUSLBinaryOperator.BitOr:begin
   Value:=Left or Right;
  end;
  TGUSLBinaryOperator.BitXor:begin
   Value:=Left xor Right;
  end;
  TGUSLBinaryOperator.ShiftLeft,TGUSLBinaryOperator.ShiftRight:begin
   if ((Right<0) or (Right>=32)) or (Left<0) then begin
    exit;
   end;
   if aBinary.Operator_=TGUSLBinaryOperator.ShiftLeft then begin
    Value:=Left shl Right;
   end else begin
    Value:=Left shr Right;
   end;
  end;
  TGUSLBinaryOperator.Equal:begin
   Value:=ord(Left=Right);
  end;
  TGUSLBinaryOperator.NotEqual:begin
   Value:=ord(Left<>Right);
  end;
  TGUSLBinaryOperator.Less:begin
   Value:=ord(Left<Right);
  end;
  TGUSLBinaryOperator.LessEqual:begin
   Value:=ord(Left<=Right);
  end;
  TGUSLBinaryOperator.Greater:begin
   Value:=ord(Left>Right);
  end;
  TGUSLBinaryOperator.GreaterEqual:begin
   Value:=ord(Left>=Right);
  end;
  else begin
   exit;
  end;
 end;
 result:=NewLiteral(aArena,aBinary,Value);

end;

// Children are simplified first so their parents can use the resulting literals.
function FoldExpression(const aArena:TGUSLArena;const aExpression:TGUSLExpression):TGUSLExpression;
var Binary:TGUSLBinary;
    Unary:TGUSLUnary;
    Conditional:TGUSLConditional;
    Assignment:TGUSLAssignment;
    Call:TGUSLCall;
    Subscript:TGUSLIndex;
    Index:TGUSLInt32;
    Value:TGUSLInt64;
begin

 result:=aExpression;
 if aExpression is TGUSLBinary then begin
  Binary:=TGUSLBinary(aExpression);
  Binary.Left:=FoldExpression(aArena,Binary.Left);
  Binary.Right:=FoldExpression(aArena,Binary.Right);
  result:=FoldBinary(aArena,Binary);
 end else if aExpression is TGUSLUnary then begin
  Unary:=TGUSLUnary(aExpression);
  Unary.Operand:=FoldExpression(aArena,Unary.Operand);
  if ScalarValue(Unary.Operand,Value) then begin
   case Unary.Operator_ of
    TGUSLUnaryOperator.Plus:begin
     result:=Unary.Operand;
    end;
    TGUSLUnaryOperator.Negate:begin
     result:=NewLiteral(aArena,Unary,-Value);
    end;
    TGUSLUnaryOperator.BitNot:begin
     result:=NewLiteral(aArena,Unary,not Value);
    end;
    TGUSLUnaryOperator.Invert:begin
     result:=NewLiteral(aArena,Unary,ord(Value=0));
    end;
    else begin
    end;
   end;
  end;
 end else if aExpression is TGUSLConditional then begin
  Conditional:=TGUSLConditional(aExpression);
  Conditional.Condition:=FoldExpression(aArena,Conditional.Condition);

  // Only the selected arm can contribute a value or a side effect for a known scalar condition.
  if ScalarValue(Conditional.Condition,Value) then begin
   if Value<>0 then begin
    result:=FoldExpression(aArena,Conditional.IfTrue);
   end else begin
    result:=FoldExpression(aArena,Conditional.IfFalse);
   end;
  end else begin
   Conditional.IfTrue:=FoldExpression(aArena,Conditional.IfTrue);
   Conditional.IfFalse:=FoldExpression(aArena,Conditional.IfFalse);
  end;
 end else if aExpression is TGUSLAssignment then begin
  Assignment:=TGUSLAssignment(aExpression);
  Assignment.Target:=FoldExpression(aArena,Assignment.Target);
  Assignment.Value:=FoldExpression(aArena,Assignment.Value);
 end else if aExpression is TGUSLCall then begin
  Call:=TGUSLCall(aExpression);
  for Index:=0 to length(Call.Arguments)-1 do begin
   Call.Arguments[Index]:=FoldExpression(aArena,Call.Arguments[Index]);
  end;
 end else if aExpression is TGUSLIndex then begin
  Subscript:=TGUSLIndex(aExpression);
  Subscript.Target:=FoldExpression(aArena,Subscript.Target);
  Subscript.Index:=FoldExpression(aArena,Subscript.Index);
 end else if aExpression is TGUSLMember then begin
  TGUSLMember(aExpression).Target:=FoldExpression(aArena,TGUSLMember(aExpression).Target);
 end else if aExpression is TGUSLConvert then begin
  TGUSLConvert(aExpression).Value:=FoldExpression(aArena,TGUSLConvert(aExpression).Value);
 end;

end;

// The braces of a selected branch preserve declaration scope and the binding of an enclosing else.
function BranchBlock(const aArena:TGUSLArena;const aBranch:TGUSLStatement;const aIf:TGUSLIf):TGUSLBlock;
begin
 if aBranch is TGUSLBlock then begin
  result:=TGUSLBlock(aBranch);
 end else begin
  result:=TGUSLBlock(aArena.Own(TGUSLBlock.Create));
  result.Module:=aIf.Module;
  result.Position:=aIf.Position;
  if assigned(aBranch) then begin
   result.ResizeStatements(1);
   result.Statements[0]:=aBranch;
  end;
 end;
end;

// Traversal of executable statements and the expressions evaluated by them.
function FoldStatement(const aArena:TGUSLArena;const aStatement:TGUSLStatement):TGUSLStatement;
var Block:TGUSLBlock;
    Declaration:TGUSLDeclaration;
    Branch:TGUSLIf;
    ForLoop:TGUSLFor;
    WhileLoop:TGUSLWhile;
    Selection:TGUSLSwitch;
    Index:TGUSLInt32;
    Condition:TGUSLInt64;
begin

 result:=aStatement;
 if aStatement is TGUSLBlock then begin
  Block:=TGUSLBlock(aStatement);
  for Index:=0 to length(Block.Statements)-1 do begin
   Block.Statements[Index]:=FoldStatement(aArena,Block.Statements[Index]);
  end;
 end else if aStatement is TGUSLDeclaration then begin
  Declaration:=TGUSLDeclaration(aStatement);
  for Index:=0 to length(Declaration.Initializers)-1 do begin
   Declaration.Initializers[Index]:=FoldExpression(aArena,Declaration.Initializers[Index]);
  end;
 end else if aStatement is TGUSLIf then begin
  Branch:=TGUSLIf(aStatement);
  Branch.Condition:=FoldExpression(aArena,Branch.Condition);
  if ScalarValue(Branch.Condition,Condition) then begin
   if Condition<>0 then begin
    result:=BranchBlock(aArena,FoldStatement(aArena,Branch.ThenPart),Branch);
   end else begin
    result:=BranchBlock(aArena,FoldStatement(aArena,Branch.ElsePart),Branch);
   end;
  end else begin
   Branch.ThenPart:=FoldStatement(aArena,Branch.ThenPart);
   Branch.ElsePart:=FoldStatement(aArena,Branch.ElsePart);
  end;
 end else if aStatement is TGUSLFor then begin
  ForLoop:=TGUSLFor(aStatement);
  ForLoop.Init:=FoldStatement(aArena,ForLoop.Init);
  FoldStatement(aArena,ForLoop.ConditionDeclaration);
  ForLoop.Condition:=FoldExpression(aArena,ForLoop.Condition);
  ForLoop.Step:=FoldExpression(aArena,ForLoop.Step);
  ForLoop.Body:=FoldStatement(aArena,ForLoop.Body);
 end else if aStatement is TGUSLSwitch then begin
  Selection:=TGUSLSwitch(aStatement);
  Selection.Selector:=FoldExpression(aArena,Selection.Selector);
  for Index:=0 to length(Selection.Arms)-1 do begin
   FoldStatement(aArena,Selection.Arms[Index].Body);
  end;
 end else if aStatement is TGUSLWhile then begin
  WhileLoop:=TGUSLWhile(aStatement);
  WhileLoop.Condition:=FoldExpression(aArena,WhileLoop.Condition);
  WhileLoop.Body:=FoldStatement(aArena,WhileLoop.Body);
 end else if aStatement is TGUSLReturn then begin
  TGUSLReturn(aStatement).Value:=FoldExpression(aArena,TGUSLReturn(aStatement).Value);
 end else if aStatement is TGUSLExpressionStatement then begin
  TGUSLExpressionStatement(aStatement).Expression:=FoldExpression(aArena,TGUSLExpressionStatement(aStatement).Expression);
 end;

end;

procedure GUSLOptimizeAST(const aProgram:TGUSLProgram);
var Index:TGUSLInt32;
begin
 for Index:=0 to length(aProgram.Constants)-1 do begin
  FoldStatement(aProgram.Arena,aProgram.Constants[Index]);
 end;
 for Index:=0 to length(aProgram.Functions)-1 do begin
  FoldStatement(aProgram.Arena,aProgram.Functions[Index].Body);
 end;
end;

end.
