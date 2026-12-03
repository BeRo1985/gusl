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

unit GUSL.ShaderLanguage.IR.Module;
{$i GUSL.inc}

// Structured instructions retain lexical scopes, lazy operands and the address operands
// of GPU operations. Symbols and layout types belong to the checked program.

interface

uses Classes,
     SysUtils,
     GUSL.Types,
     GUSL.ShaderLanguage.Types,
     GUSL.ShaderLanguage.Lexer,
     GUSL.ShaderLanguage.Syntax,
     GUSL.ShaderLanguage.IR,
     GUSL.ShaderLanguage.Checker;

// Value instructions with ordered inputs. A scalar phi owns two lazy incoming values.
type TGUSLIRValueOp=(
      Literal,Symbol,Unary,Binary,Select,Phi,Store,Call,Member,Index,Convert
     );

     // Lexical regions used to emit structured source and construct the control-flow graph.
     TGUSLIRRegionOp=(
      Block,Declare,Evaluate,Selection,Loop,Switch,Return_,Break_,Continue_,Discard
     );

     // Checked overload, address and sampling information needed by the target selectors.
     TGUSLIRCallInfo=record
      Name:TGUSLUTF8String;
      ArrayLength:TGUSLInt32;
      AddressElement:TGUSLType;
      SPIRVOperandKinds:TGUSLUTF8String;
      SamplingPair:TGUSLInt32;
      OffsetArgument:TGUSLInt32;
      OffsetValues:TGUSLInt32DynamicArray;
      GatherComponent:TGUSLInt32;
      Projected:boolean;
      ZeroLod:boolean;
      BiasArgument:TGUSLInt32;
      Interpolant:TGUSLVariable;
      InterpolantDepth:TGUSLInt32;
      LengthBuffer:TGUSLVariable;
      Kind:TGUSLCallKind;
      Callee:TGUSLFunction;
      Builtin:TGUSLInt32;
     end;

     TGUSLIRCalls=array of TGUSLIRCallInfo;

     // Source span origin retained through lowering.
     TGUSLIRSource=record
      Position:TGUSLPosition;
      Module:TGUSLUTF8String;
      class operator Implicit(const aNode:TGUSLNode):TGUSLIRSource;
     end;

     // Each value has an ID, a type and the operands required by its opcode.
     TGUSLIRValue=record
      Op:TGUSLIRValueOp;
      Source:TGUSLIRSource;
      ValueType:TGUSLType;
      Inputs:TGUSLInt32DynamicArray;
      Name:TGUSLUTF8String;
      Variable:TGUSLVariable;
      LocalVersion:TGUSLInt32;
      Storage:TGUSLVariable;
      LiteralKind:TGUSLLiteralKind;
      IntegerValue:TGUSLInt64;
      FloatValue:TGUSLDouble;
      BoolValue:boolean;
      UnaryOperator:TGUSLUnaryOperator;
      BinaryOperator:TGUSLBinaryOperator;
      StoreOperator:TGUSLAssignmentOperator;
      MatrixProduct:boolean;
      Swizzle:TGUSLSwizzle;
      ComponentCount:TGUSLInt32;
      MemberIndex:TGUSLInt32;
      AddressReference:PGUSLBufferReferenceType;
      StorageBlockElement:boolean;
      CallIndex:TGUSLInt32;
     end;

     TGUSLIRValues=array of TGUSLIRValue;

     // One switch label. Its region remains in source order for fall-through.
     TGUSLIRCase=record
      Value:TGUSLInt64;
      IsDefault:boolean;
     end;

     TGUSLIRCases=array of TGUSLIRCase;

     // A structured statement with child regions and value operands.
     TGUSLIRRegion=record
      Op:TGUSLIRRegionOp;
      Source:TGUSLIRSource;
      Inputs:TGUSLInt32DynamicArray;
      Children:TGUSLInt32DynamicArray;
      Cases:TGUSLIRCases;
      Variables:TGUSLVariables;
      Definitions:TGUSLInt32DynamicArray;
      EntryBlock:TGUSLInt32;
      ExitBlock:TGUSLInt32;
      LoopHead:TGUSLInt32;
      TestAfterBody:boolean;
      ForLoop:boolean;
     end;

     TGUSLIRRegions=array of TGUSLIRRegion;

     // Basic block with ordered effects, incoming edges and structured branch targets.
     TGUSLIRFlowBlock=record
      Parents:TGUSLIRList;
      Phis:TGUSLIRList;
      Statements:TGUSLIRList;
      Step:TGUSLInt32;
      Target:TGUSLInt32;
      FalseTarget:TGUSLInt32;
      Condition:TGUSLInt32;
      Merge:TGUSLInt32;
      ContinueTarget:TGUSLInt32;
      SwitchRegion:TGUSLInt32;
      Cases:TGUSLIRList;
     end;

     TGUSLIRFlowBlocks=array of TGUSLIRFlowBlock;

     // A local definition and its incoming values. Trivial phis alias their sole value.
     TGUSLIRLocalVersion=record
      Local:TGUSLInt32;
      Variable:TGUSLVariable;
      Block:TGUSLInt32;
      Definition:TGUSLInt32;
      Previous:TGUSLInt32;
      Phi:boolean;
      Incoming:TGUSLInt32DynamicArray;
      Representative:TGUSLInt32;
      Storage:TGUSLVariable;
     end;

     TGUSLIRLocalVersions=array of TGUSLIRLocalVersion;

     // The order of emission, basic blocks and SSA versions of a function.
     TGUSLIRFlowGraph=record
      Blocks:TGUSLIRFlowBlocks;
      Order:TGUSLIRList;
      Versions:TGUSLIRLocalVersions;
     end;

     TGUSLIRFlowGraphs=array of TGUSLIRFlowGraph;

     TGUSLIRModule=class;

     // Read-only instruction selector input. A module operand is identified by its SSA value ID.
     TGUSLOperand=record
      private
       fSyntax:TGUSLExpression;
       fModule:TGUSLIRModule;
       fID:TGUSLInt32;
       function GetArgument(const aIndex:TGUSLInt32):TGUSLOperand;
      public
       class operator Implicit(const aSyntax:TGUSLExpression):TGUSLOperand;
       class operator Implicit(const aOperand:TGUSLOperand):TGUSLIRSource;
       class operator Equal(const aLeft,aRight:TGUSLOperand):boolean;
       class operator NotEqual(const aLeft,aRight:TGUSLOperand):boolean;
       function Valid:boolean;
       function Op:TGUSLIRValueOp;
       function Data:TGUSLIRValue;
       function Info:TGUSLIRCallInfo;
       function Input(const aIndex:TGUSLInt32):TGUSLOperand;
       function ExpressionType:TGUSLType;
       function Variable:TGUSLVariable;
       function LocalVersion:TGUSLInt32;
       function ArgumentCount:TGUSLInt32;
       function ArgumentMode(const aIndex:TGUSLInt32):TGUSLParameterMode;
       function InterpolantBase:TGUSLOperand;
       function PhysicalElement:TGUSLOperand;
       function ResourceVariable:TGUSLVariable;
       function TextureOffsetText(const aVectorName:TGUSLUTF8String;const aIndex:TGUSLInt32):TGUSLUTF8String;
       property Arguments[const aIndex:TGUSLInt32]:TGUSLOperand read GetArgument;
     end;

     TGUSLOperands=array of TGUSLOperand;

     { TGUSLIRModule }

     TGUSLIRModule=class
      private
       fProgram:TGUSLProgram;
       fValues:TGUSLIRValues;
       fCalls:TGUSLIRCalls;
       fRegions:TGUSLIRRegions;
       fFunctions:TGUSLInt32DynamicArray;
       fGraphs:TGUSLIRFlowGraphs;
       fInitializers:TGUSLInt32DynamicArray;
       fUniformDefaults:TGUSLInt32DynamicArray;
       fValueCount:TGUSLInt32;
       fRegionCount:TGUSLInt32;
       fCallCount:TGUSLInt32;
       fPhiCount:TGUSLInt32;
       fLocalPhiCount:TGUSLInt32;
       procedure BuildFunction(const aRoot:TGUSLInt32;out aGraph:TGUSLIRFlowGraph);
       function AddValue(const aValue:TGUSLIRValue):TGUSLInt32;
       function ReadValue(const aValue:TGUSLExpression):TGUSLInt32;
       function ReadRegion(const aStatement:TGUSLStatement):TGUSLInt32;
       procedure JoinAssignments(var aRegion:TGUSLIRRegion);
      public
       constructor Create(const aProgram:TGUSLProgram); reintroduce;
       destructor Destroy; override;
       procedure Verify;
       procedure NameFunctions;
       function RegionAt(const aID:TGUSLInt32):TGUSLIRRegion;
       function FunctionRoot(const aNumber:TGUSLInt32):TGUSLInt32;
       function Graph(const aNumber:TGUSLInt32):TGUSLIRFlowGraph;
       function ValueRef(const aID:TGUSLInt32):TGUSLOperand;
       property PhiCount:TGUSLInt32 read fPhiCount;
       property LocalPhiCount:TGUSLInt32 read fLocalPhiCount;
     end;

// Entry wrapper inputs and OpenGL default uniform values.
function GUSLInitializer(const aProgram:TGUSLProgram;const aModule:TGUSLIRModule;const aDeclaration,aIndex:TGUSLInt32):TGUSLOperand;
function GUSLConstantOperand(const aModule:TGUSLIRModule;const aVariable:TGUSLVariable):TGUSLOperand;

implementation

uses GUSL.ShaderLanguage.Layout,
     GUSL.ShaderLanguage.RayTracing;

type TGUSLIRDefinitionsByBlock=array of TGUSLInt32DynamicArray;

// Original source location for an instruction or control region.
function SourceOf(const aNode:TGUSLNode):TGUSLIRSource;
begin
 result.Position:=aNode.Position;
 result.Module:=aNode.Module;
end;

class operator TGUSLIRSource.Implicit(const aNode:TGUSLNode):TGUSLIRSource;
begin
 if assigned(aNode) then begin
  result:=SourceOf(aNode);
 end else begin
  result:=Default(TGUSLIRSource);
 end;
end;

// Checked overload and resource information used by both instruction selectors.
function DescribeCall(const aCall:TGUSLCall):TGUSLIRCallInfo;
begin
 result.Name:=aCall.Name;
 result.ArrayLength:=aCall.ArrayLength;
 result.AddressElement:=aCall.AddressElement;
 result.SPIRVOperandKinds:=aCall.SPIRVOperandKinds;
 result.SamplingPair:=aCall.SamplingPair;
 result.OffsetArgument:=aCall.OffsetArgument;
 result.OffsetValues:=aCall.OffsetValues;
 result.GatherComponent:=aCall.GatherComponent;
 result.Projected:=aCall.Projected;
 result.ZeroLod:=aCall.ZeroLod;
 result.BiasArgument:=aCall.BiasArgument;
 result.Interpolant:=aCall.Interpolant;
 result.InterpolantDepth:=-1;
 result.LengthBuffer:=aCall.LengthBuffer;
 result.Kind:=aCall.Kind;
 result.Callee:=aCall.Callee;
 result.Builtin:=aCall.Builtin;
end;

class operator TGUSLOperand.Implicit(const aSyntax:TGUSLExpression):TGUSLOperand;
begin
 result.fSyntax:=aSyntax;
 result.fModule:=nil;
 result.fID:=-1;
end;

class operator TGUSLOperand.Implicit(const aOperand:TGUSLOperand):TGUSLIRSource;
begin
 if assigned(aOperand.fModule) then begin
  result:=aOperand.fModule.fValues[aOperand.fID].Source;
 end else begin
  result:=aOperand.fSyntax;
 end;
end;

class operator TGUSLOperand.Equal(const aLeft,aRight:TGUSLOperand):boolean;
begin
 result:=(aLeft.fSyntax=aRight.fSyntax) and
         ((aLeft.fModule=aRight.fModule) and ((not assigned(aLeft.fModule)) or (aLeft.fID=aRight.fID)));
end;

class operator TGUSLOperand.NotEqual(const aLeft,aRight:TGUSLOperand):boolean;
begin
 result:=not (aLeft=aRight);
end;

function TGUSLOperand.Valid:boolean;
begin
 result:=assigned(fSyntax) or assigned(fModule);
end;

function TGUSLOperand.Op:TGUSLIRValueOp;
begin
 if assigned(fModule) then begin
  result:=fModule.fValues[fID].Op;
 end else if fSyntax is TGUSLLiteral then begin
  result:=TGUSLIRValueOp.Literal;
 end else if fSyntax is TGUSLNameExpression then begin
  result:=TGUSLIRValueOp.Symbol;
 end else if fSyntax is TGUSLUnary then begin
  result:=TGUSLIRValueOp.Unary;
 end else if fSyntax is TGUSLBinary then begin
  result:=TGUSLIRValueOp.Binary;
 end else if fSyntax is TGUSLConditional then begin
  result:=TGUSLIRValueOp.Select;
 end else if fSyntax is TGUSLAssignment then begin
  result:=TGUSLIRValueOp.Store;
 end else if fSyntax is TGUSLCall then begin
  result:=TGUSLIRValueOp.Call;
 end else if fSyntax is TGUSLIndex then begin
  result:=TGUSLIRValueOp.Index;
 end else if fSyntax is TGUSLMember then begin
  result:=TGUSLIRValueOp.Member;
 end else begin
  result:=TGUSLIRValueOp.Convert;
 end;
end;

// Immediate operands of the instruction. Child values are accessed independently by ID.
function TGUSLOperand.Data:TGUSLIRValue;
begin
 if assigned(fModule) then begin
  result:=fModule.fValues[fID];
  exit;
 end;
 result:=Default(TGUSLIRValue);
 result.Op:=Op;
 result.ValueType:=fSyntax.ExpressionType;
 case result.Op of
  TGUSLIRValueOp.Literal:begin
   result.LiteralKind:=TGUSLLiteral(fSyntax).Kind;
   result.IntegerValue:=TGUSLLiteral(fSyntax).IntValue;
   result.FloatValue:=TGUSLLiteral(fSyntax).FloatValue;
   result.BoolValue:=TGUSLLiteral(fSyntax).BoolValue;
  end;
  TGUSLIRValueOp.Unary:begin
   result.UnaryOperator:=TGUSLUnary(fSyntax).Operator_;
  end;
  TGUSLIRValueOp.Binary:begin
   result.BinaryOperator:=TGUSLBinary(fSyntax).Operator_;
   result.MatrixProduct:=TGUSLBinary(fSyntax).MatrixProduct;
  end;
  TGUSLIRValueOp.Store:begin
   result.StoreOperator:=TGUSLAssignment(fSyntax).Operator_;
  end;
  TGUSLIRValueOp.Member:begin
   result.Name:=TGUSLMember(fSyntax).Name;
   result.MemberIndex:=TGUSLMember(fSyntax).MemberIndex;
   result.Swizzle:=TGUSLMember(fSyntax).Swizzle;
   result.ComponentCount:=TGUSLMember(fSyntax).Count;
  end;
  TGUSLIRValueOp.Index:begin
   result.AddressReference:=TGUSLIndex(fSyntax).AddressReference;
   result.StorageBlockElement:=TGUSLIndex(fSyntax).StorageBlockElement;
  end;
  else begin
  end;
 end;
end;

function TGUSLOperand.Info:TGUSLIRCallInfo;
begin
 if assigned(fModule) then begin
  result:=fModule.fCalls[fModule.fValues[fID].CallIndex];
 end else begin
  result:=DescribeCall(TGUSLCall(fSyntax));
 end;
end;

function TGUSLOperand.Input(const aIndex:TGUSLInt32):TGUSLOperand;
begin
 if assigned(fModule) then begin
  result:=fModule.ValueRef(fModule.fValues[fID].Inputs[aIndex]);
 end else begin
  case Op of
   TGUSLIRValueOp.Unary:begin
    result:=TGUSLUnary(fSyntax).Operand;
   end;
   TGUSLIRValueOp.Binary:begin
    if aIndex=0 then begin
     result:=TGUSLBinary(fSyntax).Left;
    end else begin
     result:=TGUSLBinary(fSyntax).Right;
    end;
   end;
   TGUSLIRValueOp.Select:begin
    if aIndex=0 then begin
     result:=TGUSLConditional(fSyntax).Condition;
    end else if aIndex=1 then begin
     result:=TGUSLConditional(fSyntax).IfTrue;
    end else begin
     result:=TGUSLConditional(fSyntax).IfFalse;
    end;
   end;
   TGUSLIRValueOp.Store:begin
    if aIndex=0 then begin
     result:=TGUSLAssignment(fSyntax).Target;
    end else begin
     result:=TGUSLAssignment(fSyntax).Value;
    end;
   end;
   TGUSLIRValueOp.Call:begin
    if aIndex=0 then begin
     result:=TGUSLCall(fSyntax).Selector;
    end else begin
     result:=TGUSLCall(fSyntax).Arguments[aIndex-1];
    end;
   end;
   TGUSLIRValueOp.Member:begin
    result:=TGUSLMember(fSyntax).Target;
   end;
   TGUSLIRValueOp.Index:begin
    if aIndex=0 then begin
     result:=TGUSLIndex(fSyntax).Target;
    end else begin
     result:=TGUSLIndex(fSyntax).Index;
    end;
   end;
   else begin
    result:=TGUSLConvert(fSyntax).Value;
   end;
  end;
 end;
end;

function TGUSLOperand.ExpressionType:TGUSLType;
begin
 if assigned(fModule) then begin
  result:=fModule.fValues[fID].ValueType;
 end else begin
  result:=fSyntax.ExpressionType;
 end;
end;

function TGUSLOperand.Variable:TGUSLVariable;
begin
 if assigned(fModule) then begin
  result:=fModule.fValues[fID].Storage;
  if not assigned(result) then begin
   result:=fModule.fValues[fID].Variable;
  end;
 end else begin
  result:=TGUSLNameExpression(fSyntax).Variable;
 end;
end;

function TGUSLOperand.LocalVersion:TGUSLInt32;
begin
 if assigned(fModule) then begin
  result:=fModule.fValues[fID].LocalVersion;
 end else begin
  result:=0;
 end;
end;

function TGUSLOperand.ArgumentCount:TGUSLInt32;
begin
 if assigned(fModule) then begin
  result:=length(fModule.fValues[fID].Inputs)-1;
 end else begin
  result:=length(TGUSLCall(fSyntax).Arguments);
 end;
end;

function TGUSLOperand.GetArgument(const aIndex:TGUSLInt32):TGUSLOperand;
begin
 result:=Input(aIndex+1);
end;

function TGUSLOperand.ArgumentMode(const aIndex:TGUSLInt32):TGUSLParameterMode;
var Call:TGUSLIRCallInfo;
    First:TGUSLInt32;
begin
 Call:=Info;
 result:=TGUSLParameterMode.Input;
 if Call.Kind=TGUSLCallKind.Function_ then begin
  result:=Call.Callee.Parameters[aIndex].Mode;
 end else if Call.Kind=TGUSLCallKind.Builtin then begin
  First:=GUSLBuiltinAt(Call.Builtin).FirstOutput;
  if (First>=0) and (aIndex>=First) then begin
   result:=TGUSLParameterMode.Output;
  end;
 end;
end;

function TGUSLOperand.InterpolantBase:TGUSLOperand;
var Depth:TGUSLInt32;
begin
 if assigned(fModule) then begin
  Depth:=Info.InterpolantDepth;
  if Depth<0 then begin
   result:=Default(TGUSLOperand);
   exit;
  end;
  result:=Arguments[0];
  while Depth>0 do begin
   result:=result.Input(0);
   dec(Depth);
  end;
 end else begin
  result:=TGUSLCall(fSyntax).InterpolantBase;
 end;
end;

function TGUSLOperand.PhysicalElement:TGUSLOperand;
begin
 result:=self;
 while result.Valid do begin
  if (result.Op=TGUSLIRValueOp.Index) and assigned(result.Data.AddressReference) then begin
   exit;
  end;
  if not (result.Op in [TGUSLIRValueOp.Member,TGUSLIRValueOp.Index]) then begin
   break;
  end;
  result:=result.Input(0);
 end;
 result:=Default(TGUSLOperand);
end;

function TGUSLOperand.ResourceVariable:TGUSLVariable;
var Base:TGUSLOperand;
begin
 Base:=self;
 if Base.Op=TGUSLIRValueOp.Index then begin
  Base:=Base.Input(0);
 end;
 if Base.Op=TGUSLIRValueOp.Symbol then begin
  result:=Base.Variable;
 end else begin
  result:=nil;
 end;
end;

function TGUSLOperand.TextureOffsetText(const aVectorName:TGUSLUTF8String;const aIndex:TGUSLInt32):TGUSLUTF8String;
var Call:TGUSLIRCallInfo;
    Width,Index:TGUSLInt32;
begin
 Call:=Info;
 Width:=Arguments[Call.OffsetArgument].ExpressionType.Size;
 if Width=1 then begin
  result:=IntToStr(Call.OffsetValues[aIndex]);
 end else begin
  result:=aVectorName+IntToStr(Width)+'(';
  for Index:=0 to Width-1 do begin
   if Index>0 then begin
    result:=result+',';
   end;
   result:=result+IntToStr(Call.OffsetValues[(aIndex*Width)+Index]);
  end;
  result:=result+')';
 end;
end;

{ TGUSLIRModule }

function TGUSLIRModule.ValueRef(const aID:TGUSLInt32):TGUSLOperand;
begin
 result:=Default(TGUSLOperand);
 if aID>=0 then begin
  result.fModule:=self;
  result.fID:=aID;
 end;
end;

constructor TGUSLIRModule.Create(const aProgram:TGUSLProgram);
var Index:TGUSLInt32;
begin
 inherited Create;
 fProgram:=aProgram;
 SetLength(fInitializers,length(fProgram.Constants));
 for Index:=0 to length(fInitializers)-1 do begin
  fInitializers[Index]:=ReadRegion(fProgram.Constants[Index]);
 end;
 SetLength(fFunctions,length(fProgram.Functions));
 SetLength(fUniformDefaults,length(fProgram.UniformValues));
 for Index:=0 to length(fUniformDefaults)-1 do begin
  fUniformDefaults[Index]:=ReadValue(fProgram.UniformValues[Index].ConstantValue);
 end;
 SetLength(fGraphs,length(fFunctions));
 for Index:=0 to length(fFunctions)-1 do begin
  fFunctions[Index]:=ReadRegion(fProgram.Functions[Index].Body);
  BuildFunction(fFunctions[Index],fGraphs[Index]);
 end;
end;

destructor TGUSLIRModule.Destroy;
begin
 inherited Destroy;
end;

// Allocates a result ID after all input IDs have been assigned.
function TGUSLIRModule.AddValue(const aValue:TGUSLIRValue):TGUSLInt32;
begin
 result:=fValueCount;
 if result=length(fValues) then begin
  SetLength(fValues,(result*2)+16);
 end;
 fValues[result]:=aValue;
 inc(fValueCount);
 if aValue.Op=TGUSLIRValueOp.Phi then begin
  inc(fPhiCount);
 end;
end;

// Lowers a checked expression, preserving the operand that denotes an address.
function TGUSLIRModule.ReadValue(const aValue:TGUSLExpression):TGUSLInt32;
var Value,Shortcut:TGUSLIRValue;
    Call:TGUSLCall;
    Base:TGUSLExpression;
    Info:TGUSLIRCallInfo;
    Index,Condition,Right,ConstantID:TGUSLInt32;
begin

 if not assigned(aValue) then begin
  result:=-1;
  exit;
 end;
 Value:=Default(TGUSLIRValue);
 Value.Source:=SourceOf(aValue);
 Value.ValueType:=aValue.ExpressionType;

 if aValue is TGUSLLiteral then begin
  Value.Op:=TGUSLIRValueOp.Literal;
  Value.LiteralKind:=TGUSLLiteral(aValue).Kind;
  Value.IntegerValue:=TGUSLLiteral(aValue).IntValue;
  Value.FloatValue:=TGUSLLiteral(aValue).FloatValue;
  Value.BoolValue:=TGUSLLiteral(aValue).BoolValue;
 end else if aValue is TGUSLNameExpression then begin
  Value.Op:=TGUSLIRValueOp.Symbol;
  Value.Name:=TGUSLNameExpression(aValue).Name;
  Value.Variable:=TGUSLNameExpression(aValue).Variable;
 end else if aValue is TGUSLUnary then begin
  Value.Op:=TGUSLIRValueOp.Unary;
  Value.UnaryOperator:=TGUSLUnary(aValue).Operator_;
  Value.Inputs:=[ReadValue(TGUSLUnary(aValue).Operand)];
 end else if aValue is TGUSLBinary then begin
  Value.BinaryOperator:=TGUSLBinary(aValue).Operator_;
  Condition:=ReadValue(TGUSLBinary(aValue).Left);
  Right:=ReadValue(TGUSLBinary(aValue).Right);
  if Value.BinaryOperator in [TGUSLBinaryOperator.LogicalAnd,TGUSLBinaryOperator.LogicalOr] then begin

   // Only the selected incoming operand executes. A short circuit contributes a literal.
   Value.Op:=TGUSLIRValueOp.Phi;
   Shortcut:=Default(TGUSLIRValue);
   Shortcut.Op:=TGUSLIRValueOp.Literal;
   Shortcut.Source:=Value.Source;
   Shortcut.ValueType:=TGUSLType.BoolType;
   Shortcut.LiteralKind:=TGUSLLiteralKind.Bool;
   Shortcut.BoolValue:=Value.BinaryOperator=TGUSLBinaryOperator.LogicalOr;
   ConstantID:=AddValue(Shortcut);
   if Shortcut.BoolValue then begin
    Value.Inputs:=[Condition,ConstantID,Right];
   end else begin
    Value.Inputs:=[Condition,Right,ConstantID];
   end;

  end else begin
   Value.Op:=TGUSLIRValueOp.Binary;
   Value.MatrixProduct:=TGUSLBinary(aValue).MatrixProduct;
   Value.Inputs:=[Condition,Right];
  end;
 end else if aValue is TGUSLConditional then begin
  if TGUSLConditional(aValue).Condition.ExpressionType.IsScalar then begin
   Value.Op:=TGUSLIRValueOp.Phi;
  end else begin
   Value.Op:=TGUSLIRValueOp.Select;
  end;
  Value.Inputs:=[ReadValue(TGUSLConditional(aValue).Condition),ReadValue(TGUSLConditional(aValue).IfTrue),
                 ReadValue(TGUSLConditional(aValue).IfFalse)];
 end else if aValue is TGUSLAssignment then begin
  Value.Op:=TGUSLIRValueOp.Store;
  Value.StoreOperator:=TGUSLAssignment(aValue).Operator_;
  Value.Inputs:=[ReadValue(TGUSLAssignment(aValue).Target),ReadValue(TGUSLAssignment(aValue).Value)];
 end else if aValue is TGUSLMember then begin
  Value.Op:=TGUSLIRValueOp.Member;
  Value.Name:=TGUSLMember(aValue).Name;
  Value.Swizzle:=TGUSLMember(aValue).Swizzle;
  Value.ComponentCount:=TGUSLMember(aValue).Count;
  Value.MemberIndex:=TGUSLMember(aValue).MemberIndex;
  Value.Inputs:=[ReadValue(TGUSLMember(aValue).Target)];
 end else if aValue is TGUSLIndex then begin
  Value.Op:=TGUSLIRValueOp.Index;
  Value.AddressReference:=TGUSLIndex(aValue).AddressReference;
  Value.StorageBlockElement:=TGUSLIndex(aValue).StorageBlockElement;
  Value.Inputs:=[ReadValue(TGUSLIndex(aValue).Target),ReadValue(TGUSLIndex(aValue).Index)];
 end else if aValue is TGUSLConvert then begin
  Value.Op:=TGUSLIRValueOp.Convert;
  Value.Inputs:=[ReadValue(TGUSLConvert(aValue).Value)];
 end else if aValue is TGUSLCall then begin

  // Keep the checked overload, descriptor pairing and compile-time operands with the operation.
  Call:=TGUSLCall(aValue);
  Info:=DescribeCall(Call);
  if assigned(Call.InterpolantBase) then begin
   Info.InterpolantDepth:=0;
   Base:=Call.Arguments[0];
   while Base<>Call.InterpolantBase do begin
    if Base is TGUSLMember then begin
     Base:=TGUSLMember(Base).Target;
    end else if Base is TGUSLIndex then begin
     Base:=TGUSLIndex(Base).Target;
    end else begin
     raise EGUSLError.CreateAt(Call.Position,'Invalid interpolant address',Call.Module);
    end;
    inc(Info.InterpolantDepth);
   end;
  end;

  Value.Op:=TGUSLIRValueOp.Call;
  Value.CallIndex:=fCallCount;
  if fCallCount=length(fCalls) then begin
   SetLength(fCalls,(fCallCount*2)+8);
  end;
  fCalls[fCallCount]:=Info;
  inc(fCallCount);
  SetLength(Value.Inputs,length(Call.Arguments)+1);
  Value.Inputs[0]:=ReadValue(Call.Selector);
  for Index:=0 to length(Call.Arguments)-1 do begin
   Value.Inputs[Index+1]:=ReadValue(Call.Arguments[Index]);
  end;

 end else begin
  raise EGUSLError.CreateAt(aValue.Position,'Unknown IR value '+aValue.ClassName,aValue.Module);
 end;
 result:=AddValue(Value);

end;

// A single assignment in each arm can supply the two values of a scalar branch phi.
procedure TGUSLIRModule.JoinAssignments(var aRegion:TGUSLIRRegion);
var Left,Right,Target:TGUSLInt32;
    Join,Store:TGUSLIRValue;

 function ArmStore(aID:TGUSLInt32):TGUSLInt32;
 var Region:TGUSLIRRegion;
     Value:TGUSLIRValue;
 begin
  result:=-1;
  while aID>=0 do begin
   Region:=fRegions[aID];
   if (Region.Op=TGUSLIRRegionOp.Block) and (length(Region.Children)=1) then begin
    aID:=Region.Children[0];
    continue;
   end;
   if (Region.Op=TGUSLIRRegionOp.Evaluate) and (Region.Inputs[0]>=0) then begin
    Value:=fValues[Region.Inputs[0]];
    if (Value.Op=TGUSLIRValueOp.Store) and (Value.StoreOperator=TGUSLAssignmentOperator.Assign) then begin
     result:=Region.Inputs[0];
    end;
   end;
   break;
  end;
 end;

begin

 Left:=ArmStore(aRegion.Children[0]);
 Right:=ArmStore(aRegion.Children[1]);
 if (Left<0) or (Right<0) then begin
  exit;
 end;
 Store:=fValues[Left];
 Target:=Store.Inputs[0];

 // Move only a plain local destination out of the arms. An indexed destination may
 // have side effects or depend on a value changed by the condition.
 if (fValues[Target].Op<>TGUSLIRValueOp.Symbol) or (fValues[fValues[Right].Inputs[0]].Op<>TGUSLIRValueOp.Symbol) then begin
  exit;
 end;
 if ((not assigned(fValues[Target].Variable)) or (fValues[Target].Variable.Kind<>TGUSLVariableKind.Local)) or
    (fValues[Target].Variable<>fValues[fValues[Right].Inputs[0]].Variable) then begin
  exit;
 end;
 if not (Store.ValueType.IsScalar or Store.ValueType.IsVector) then begin
  exit;
 end;

 Join:=Default(TGUSLIRValue);
 Join.Op:=TGUSLIRValueOp.Phi;
 Join.Source:=aRegion.Source;
 Join.ValueType:=Store.ValueType;
 Join.Inputs:=[aRegion.Inputs[0],Store.Inputs[1],fValues[Right].Inputs[1]];
 Store.Inputs:=[Target,AddValue(Join)];
 aRegion.Op:=TGUSLIRRegionOp.Evaluate;
 aRegion.Inputs:=[AddValue(Store)];
 aRegion.Children:=nil;

end;

// Nested regions retain lexical scope and the evaluation point of loop conditions and steps.
function TGUSLIRModule.ReadRegion(const aStatement:TGUSLStatement):TGUSLInt32;
var Region:TGUSLIRRegion;
    Declaration:TGUSLDeclaration;
    Selection:TGUSLSwitch;
    Loop:TGUSLFor;
    Index:TGUSLInt32;
begin

 if not assigned(aStatement) then begin
  result:=-1;
  exit;
 end;
 Region:=Default(TGUSLIRRegion);
 Region.EntryBlock:=-1;
 Region.ExitBlock:=-1;
 Region.Source:=SourceOf(aStatement);
 if aStatement is TGUSLBlock then begin
  Region.Op:=TGUSLIRRegionOp.Block;
  SetLength(Region.Children,length(TGUSLBlock(aStatement).Statements));
  for Index:=0 to length(Region.Children)-1 do begin
   Region.Children[Index]:=ReadRegion(TGUSLBlock(aStatement).Statements[Index]);
  end;
 end else if aStatement is TGUSLDeclaration then begin
  Declaration:=TGUSLDeclaration(aStatement);
  Region.Op:=TGUSLIRRegionOp.Declare;
  Region.Variables:=Declaration.Variables;
  SetLength(Region.Inputs,length(Declaration.Initializers));
  for Index:=0 to length(Region.Inputs)-1 do begin
   Region.Inputs[Index]:=ReadValue(Declaration.Initializers[Index]);
  end;
 end else if aStatement is TGUSLExpressionStatement then begin
  Region.Op:=TGUSLIRRegionOp.Evaluate;
  Region.Inputs:=[ReadValue(TGUSLExpressionStatement(aStatement).Expression)];
 end else if aStatement is TGUSLIf then begin
  Region.Op:=TGUSLIRRegionOp.Selection;
  Region.Inputs:=[ReadValue(TGUSLIf(aStatement).Condition)];
  Region.Children:=[ReadRegion(TGUSLIf(aStatement).ThenPart),ReadRegion(TGUSLIf(aStatement).ElsePart)];
  JoinAssignments(Region);
 end else if aStatement is TGUSLFor then begin
  Loop:=TGUSLFor(aStatement);
  Region.Op:=TGUSLIRRegionOp.Loop;
  Region.ForLoop:=true;
  Region.Children:=[ReadRegion(Loop.Init),ReadRegion(Loop.ConditionDeclaration),ReadRegion(Loop.Body)];
  Region.Inputs:=[ReadValue(Loop.Condition),ReadValue(Loop.Step)];
 end else if aStatement is TGUSLWhile then begin
  Region.Op:=TGUSLIRRegionOp.Loop;
  Region.TestAfterBody:=TGUSLWhile(aStatement).TestAfterBody;
  Region.Children:=[ReadRegion(TGUSLWhile(aStatement).Body)];
  Region.Inputs:=[ReadValue(TGUSLWhile(aStatement).Condition)];
 end else if aStatement is TGUSLSwitch then begin
  Selection:=TGUSLSwitch(aStatement);
  Region.Op:=TGUSLIRRegionOp.Switch;
  Region.Inputs:=[ReadValue(Selection.Selector)];
  SetLength(Region.Children,length(Selection.Arms));
  SetLength(Region.Cases,length(Selection.Arms));
  for Index:=0 to length(Region.Children)-1 do begin
   Region.Cases[Index].Value:=Selection.Arms[Index].Value;
   Region.Cases[Index].IsDefault:=Selection.Arms[Index].IsDefault;
   Region.Children[Index]:=ReadRegion(Selection.Arms[Index].Body);
  end;
 end else if aStatement is TGUSLReturn then begin
  Region.Op:=TGUSLIRRegionOp.Return_;
  Region.Inputs:=[ReadValue(TGUSLReturn(aStatement).Value)];
 end else if aStatement is TGUSLDiscard then begin
  Region.Op:=TGUSLIRRegionOp.Discard;
 end else if aStatement is TGUSLBreak then begin
  Region.Op:=TGUSLIRRegionOp.Break_;
 end else if aStatement is TGUSLContinue then begin
  Region.Op:=TGUSLIRRegionOp.Continue_;
 end else begin
  raise EGUSLError.CreateAt(aStatement.Position,'Unknown IR statement '+aStatement.ClassName,aStatement.Module);
 end;

 result:=fRegionCount;
 if result=length(fRegions) then begin
  SetLength(fRegions,(result*2)+16);
 end;
 fRegions[result]:=Region;
 inc(fRegionCount);

end;

// Checks operand order, result types, region nesting and phi predecessors before emission.
procedure TGUSLIRModule.Verify;
var Index,Input,Count:TGUSLInt32;
    Value:TGUSLIRValue;
    Region:TGUSLIRRegion;

 procedure Invalid(const aSource:TGUSLIRSource;const aReason:string);
 begin
  raise EGUSLError.CreateAt(aSource.Position,'Invalid structured IR: '+aReason,aSource.Module);
 end;

 procedure CheckGraph(const aGraph:TGUSLIRFlowGraph;const aSource:TGUSLIRSource);
 var Seen:TGUSLUInt8DynamicArray;
     Order,BlockID,Edge,Incoming,Version:TGUSLInt32;
     Block:TGUSLIRFlowBlock;
     Local:TGUSLIRLocalVersion;

  procedure CheckEdge(const aTarget:TGUSLInt32);
  var Parent:TGUSLInt32;
  begin
   if (aTarget>=0) and (aTarget<length(aGraph.Blocks)) then begin
    for Parent:=0 to aGraph.Blocks[aTarget].Parents.Count-1 do begin
     if aGraph.Blocks[aTarget].Parents.Items[Parent]=BlockID then begin
      exit;
     end;
    end;
   end;
   Invalid(aSource,'branch predecessor');
  end;

 begin
  if (aGraph.Order.Count<>length(aGraph.Blocks)) or (aGraph.Order.Count=0) then begin
   Invalid(aSource,'function block order');
  end;
  SetLength(Seen,aGraph.Order.Count);
  for Order:=0 to aGraph.Order.Count-1 do begin
   BlockID:=aGraph.Order.Items[Order];
   if ((BlockID<0) or (BlockID>=length(Seen))) or (Seen[BlockID]<>0) then begin
    Invalid(aSource,'block identity');
   end;
   Seen[BlockID]:=1;
   Block:=aGraph.Blocks[BlockID];
   if Block.Target>=0 then begin
    CheckEdge(Block.Target);
   end;
   if Block.Condition>=0 then begin
    CheckEdge(Block.FalseTarget);
    if not fValues[Block.Condition].ValueType.Equals(TGUSLType.BoolType) then begin
     Invalid(aSource,'branch condition');
    end;
   end;
   for Edge:=0 to Block.Cases.Count-1 do begin
    CheckEdge(Block.Cases.Items[Edge]);
   end;
  end;

  for Version:=1 to length(aGraph.Versions)-1 do begin
   Local:=aGraph.Versions[Version];
   if (Local.Representative<=0) or (Local.Representative>=length(aGraph.Versions)) then begin
    Invalid(aSource,'local storage representative');
   end;
   if ((aGraph.Versions[Local.Representative].Representative<>Local.Representative) or
       (aGraph.Versions[Local.Representative].Variable<>Local.Variable)) or
      not assigned(aGraph.Versions[Local.Representative].Storage) then begin
    Invalid(aSource,'local SSA definition');
   end;
   if (Local.Block<0) or (Local.Block>=length(aGraph.Blocks)) then begin
    Invalid(aSource,'local definition block');
   end;
   if Local.Phi then begin
    if length(Local.Incoming)<>aGraph.Blocks[Local.Block].Parents.Count then begin
     Invalid(aSource,'local phi predecessor count');
    end;
    for Incoming in Local.Incoming do begin
     if ((Incoming<=0) or (Incoming>=length(aGraph.Versions))) or (aGraph.Versions[Incoming].Variable<>Local.Variable) then begin
      Invalid(aSource,'local phi incoming definition');
     end;
    end;
   end;
  end;
 end;

begin

 // Operands precede their user. Region edges describe lexical nesting, including a
 // separate continue region for the step of a for loop.
 for Index:=0 to fValueCount-1 do begin
  Value:=fValues[Index];
  case Value.Op of
   TGUSLIRValueOp.Literal,TGUSLIRValueOp.Symbol:begin
    Count:=0;
   end;
   TGUSLIRValueOp.Unary,TGUSLIRValueOp.Member,TGUSLIRValueOp.Convert:begin
    Count:=1;
   end;
   TGUSLIRValueOp.Binary,TGUSLIRValueOp.Index,TGUSLIRValueOp.Store:begin
    Count:=2;
   end;
   TGUSLIRValueOp.Call:begin
    if ((Value.CallIndex<0) or (Value.CallIndex>=fCallCount)) or (length(Value.Inputs)<1) then begin
     Invalid(Value.Source,'call descriptor');
    end;
    Count:=length(Value.Inputs);
   end;
   else begin
    Count:=3;
   end;
  end;
  if length(Value.Inputs)<>Count then begin
   Invalid(Value.Source,'operand count');
  end;
  for Input:=0 to Count-1 do begin
   if (Value.Op=TGUSLIRValueOp.Call) and ((Input=0) and (Value.Inputs[Input]=-1)) then begin
    continue;
   end;
   if (Value.Inputs[Input]<0) or (Value.Inputs[Input]>=Index) then begin
    Invalid(Value.Source,'operand definition');
   end;
  end;
  if Value.Op=TGUSLIRValueOp.Phi then begin
   if ((not fValues[Value.Inputs[0]].ValueType.Equals(TGUSLType.BoolType)) or
       not fValues[Value.Inputs[1]].ValueType.Equals(Value.ValueType)) or
      not fValues[Value.Inputs[2]].ValueType.Equals(Value.ValueType) then begin
    Invalid(Value.Source,'phi operand type');
   end;
  end;
 end;

 for Index:=0 to length(fFunctions)-1 do begin
  if fFunctions[Index]>=0 then begin
   CheckGraph(fGraphs[Index],fRegions[fFunctions[Index]].Source);
  end;
 end;
 for Index:=0 to fRegionCount-1 do begin
  Region:=fRegions[Index];
  for Input in Region.Inputs do begin
   if (Input<(-1)) or (Input>=fValueCount) then begin
    Invalid(Region.Source,'region operand');
   end;
  end;
  for Input in Region.Children do begin
   if (Input<(-1)) or (Input>=Index) then begin
    Invalid(Region.Source,'nested region');
   end;
  end;
 end;

end;


// Constructs the CFG and connects reads to definitions after all backedges are available.
procedure TGUSLIRModule.BuildFunction(const aRoot:TGUSLInt32;out aGraph:TGUSLIRFlowGraph);
var Locals,Escaped:TList;
    Blocks:TGUSLIRFlowBlocks;
    Versions:TGUSLIRLocalVersions;
    Definitions:TGUSLIRDefinitionsByBlock;
    InitialVersions:TGUSLInt32DynamicArray;
    Occurrences,UseVersions:TGUSLIRList;
    BlockCount,VersionCount,Current,Index,Local,Block,Parent,Incoming,Version,Root,Common:TGUSLInt32;
    Storage,Original:TGUSLVariable;
    Changed:boolean;

 procedure Address(aID:TGUSLInt32);
 begin
  if aID<0 then begin
   exit;
  end;
  while fValues[aID].Op in [TGUSLIRValueOp.Member,TGUSLIRValueOp.Index] do begin
   aID:=fValues[aID].Inputs[0];
  end;
  if (fValues[aID].Op=TGUSLIRValueOp.Symbol) and assigned(fValues[aID].Variable) then begin
   if (fValues[aID].Variable.Kind=TGUSLVariableKind.Local) and (Escaped.IndexOf(fValues[aID].Variable)<0) then begin
    Escaped.Add(fValues[aID].Variable);
   end;
  end;
 end;

 procedure ScanValue(const aID:TGUSLInt32;const aStatement:boolean);
 var Value:TGUSLIRValue;
     Info:TGUSLIRCallInfo;
     Operand,Argument:TGUSLInt32;
 begin
  if aID<0 then begin
   exit;
  end;
  Value:=fValues[aID];
  case Value.Op of
   TGUSLIRValueOp.Store:begin
    if (not aStatement) or (fValues[Value.Inputs[0]].Op<>TGUSLIRValueOp.Symbol) then begin
     Address(Value.Inputs[0]);
    end;
   end;
   TGUSLIRValueOp.Unary:begin
    if Value.UnaryOperator in [TGUSLUnaryOperator.PreIncrement..TGUSLUnaryOperator.PostDecrement] then begin
     if (not aStatement) or (fValues[Value.Inputs[0]].Op<>TGUSLIRValueOp.Symbol) then begin
      Address(Value.Inputs[0]);
     end;
    end;
   end;
   TGUSLIRValueOp.Call:begin
    Info:=fCalls[Value.CallIndex];
    for Argument:=1 to length(Value.Inputs)-1 do begin
     case Info.Kind of
      TGUSLCallKind.Function_:begin
       if Info.Callee.Parameters[Argument-1].Mode<>TGUSLParameterMode.Input then begin
        Address(Value.Inputs[Argument]);
       end;
      end;
      TGUSLCallKind.Builtin:begin
       if (GUSLBuiltinAt(Info.Builtin).FirstOutput>=0) and ((Argument-1)>=GUSLBuiltinAt(Info.Builtin).FirstOutput) then begin
        Address(Value.Inputs[Argument]);
       end;
      end;
      TGUSLCallKind.SPIRVInstruction,TGUSLCallKind.RayOperation:begin
       Address(Value.Inputs[Argument]);
      end;
      else begin
      end;
     end;
    end;
   end;
   else begin
   end;
  end;
  for Operand in Value.Inputs do begin
   ScanValue(Operand,false);
  end;
 end;

 procedure Scan(const aID:TGUSLInt32);
 var Region:TGUSLIRRegion;
     Variable:TGUSLVariable;
     Child:TGUSLInt32;
 begin
  if aID<0 then begin
   exit;
  end;
  Region:=fRegions[aID];
  if (Region.Op=TGUSLIRRegionOp.Loop) and Region.ForLoop then begin
   if Region.Children[1]>=0 then begin
    for Variable in fRegions[Region.Children[1]].Variables do begin
     Escaped.Add(Variable);
    end;
   end;
  end;
  for Variable in Region.Variables do begin
   if (Variable.Kind=TGUSLVariableKind.Local) and (Variable.VariableType.ArrayLength=0) and
      ((Variable.VariableType.IsScalar or Variable.VariableType.IsVector) or Variable.VariableType.Matrix) and
      (((not Variable.ReadOnly) and not Variable.IsArray) and not Variable.AtomicAccess) then begin
    Locals.Add(Variable);
   end;
  end;
  for Child:=0 to length(Region.Inputs)-1 do begin
   ScanValue(Region.Inputs[Child],(Region.Op=TGUSLIRRegionOp.Evaluate) or
             (((Region.Op=TGUSLIRRegionOp.Loop) and Region.ForLoop) and (Child=1)));
  end;
  for Child in Region.Children do begin
   Scan(Child);
  end;
 end;

 function NewBlock:TGUSLInt32;
 begin
  result:=BlockCount;
  if result=length(Blocks) then begin
   SetLength(Blocks,(result*2)+8);
   SetLength(Definitions,length(Blocks));
  end;
  inc(BlockCount);
  Blocks[result].Target:=-1;
  Blocks[result].FalseTarget:=-1;
  Blocks[result].Condition:=-1;
  Blocks[result].Step:=-1;
  Blocks[result].Merge:=-1;
  Blocks[result].ContinueTarget:=-1;
  Blocks[result].SwitchRegion:=-1;
 end;

 procedure Enter(const aBlock:TGUSLInt32);
 begin
  Current:=aBlock;
  aGraph.Order.Add(aBlock);
 end;

 procedure Edge(const aFrom,aTo:TGUSLInt32);
 begin
  if aFrom>=0 then begin
   Blocks[aTo].Parents.Add(aFrom);
  end;
 end;

 procedure Jump(const aTo:TGUSLInt32);
 begin
  if Current>=0 then begin
   Edge(Current,aTo);
   Blocks[Current].Target:=aTo;
  end;
 end;

 procedure Branch(const aCondition,aThen,aElse:TGUSLInt32);
 begin
  Edge(Current,aThen);
  Edge(Current,aElse);
  Blocks[Current].Condition:=aCondition;
  Blocks[Current].Target:=aThen;
  Blocks[Current].FalseTarget:=aElse;
 end;

 function NewVersion(const aLocal,aBlock,aDefinition:TGUSLInt32;const aPhi:boolean):TGUSLInt32;
 begin
  inc(VersionCount);
  result:=VersionCount;
  if result>=length(Versions) then begin
   SetLength(Versions,(result*2)+8);
  end;
  Versions[result].Local:=aLocal;
  Versions[result].Variable:=TGUSLVariable(Locals[aLocal]);
  Versions[result].Definition:=aDefinition;
  Versions[result].Block:=aBlock;
  Versions[result].Phi:=aPhi;
  if aPhi then begin
   Blocks[aBlock].Phis.Add(result);
  end;
  Versions[result].Representative:=result;
  if aLocal>=length(Definitions[aBlock]) then begin
   SetLength(Definitions[aBlock],(aLocal*2)+8);
  end;
  Definitions[aBlock][aLocal]:=result;
 end;

 function Reaching(const aLocal,aBlock:TGUSLInt32):TGUSLInt32;
 begin
  if aLocal<length(Definitions[aBlock]) then begin
   result:=Definitions[aBlock][aLocal];
   if result<>0 then begin
    exit;
   end;
  end;
  result:=NewVersion(aLocal,aBlock,-1,true);
 end;

 procedure Bind(const aID,aVersion:TGUSLInt32);
 begin
  Occurrences.Add(aID);
  UseVersions.Add(aVersion);
 end;

 procedure ReadOperands(const aID:TGUSLInt32);
 var Value:TGUSLIRValue;
     Operand,Slot:TGUSLInt32;
 begin
  if (aID<0) or (Current<0) then begin
   exit;
  end;
  Value:=fValues[aID];
  if Value.Op=TGUSLIRValueOp.Symbol then begin
   Slot:=Locals.IndexOf(Value.Variable);
   if (Slot>=0) and (Escaped.IndexOf(Value.Variable)<0) then begin
    Bind(aID,Reaching(Slot,Current));
   end;
  end;
  for Operand in Value.Inputs do begin
   ReadOperands(Operand);
  end;
 end;

 procedure Effect(const aID:TGUSLInt32);
 var Value:TGUSLIRValue;
     Target,Slot,Previous,Definition,Written:TGUSLInt32;
 begin
  if aID<0 then begin
   exit;
  end;
  Value:=fValues[aID];
  if (Value.Op=TGUSLIRValueOp.Store) or ((Value.Op=TGUSLIRValueOp.Unary) and
     (Value.UnaryOperator in [TGUSLUnaryOperator.PreIncrement..TGUSLUnaryOperator.PostDecrement])) then begin
   Target:=Value.Inputs[0];
   if fValues[Target].Op=TGUSLIRValueOp.Symbol then begin
    Slot:=Locals.IndexOf(fValues[Target].Variable);
    if (Slot>=0) and (Escaped.IndexOf(fValues[Target].Variable)<0) then begin
     Previous:=0;
     Definition:=aID;
     if Value.Op=TGUSLIRValueOp.Store then begin
      ReadOperands(Value.Inputs[1]);
      if Value.StoreOperator=TGUSLAssignmentOperator.Assign then begin
       Definition:=Value.Inputs[1];
      end;
     end;
     if Definition=aID then begin
      Previous:=Reaching(Slot,Current);
     end;
     Written:=NewVersion(Slot,Current,Definition,false);
     Versions[Written].Previous:=Previous;
     Bind(Target,Written);
     exit;
    end;
   end;
  end;
  ReadOperands(aID);
 end;

 procedure Walk(const aID,aBreak,aContinue:TGUSLInt32);
 var Region:TGUSLIRRegion;
     Operation:TGUSLIRValue;
     Call:TGUSLIRCallInfo;
     Slot,Child,Head,Test,Body,Step,Merge,FalseArm,Dispatch,Arm:TGUSLInt32;
 begin

  if (aID<0) or (Current<0) then begin
   exit;
  end;
  Region:=fRegions[aID];
  fRegions[aID].EntryBlock:=Current;
  case Region.Op of
   TGUSLIRRegionOp.Block:begin
    for Child in Region.Children do begin
     Walk(Child,aBreak,aContinue);
    end;
   end;
   TGUSLIRRegionOp.Declare:begin
    Blocks[Current].Statements.Add(aID);
    SetLength(fRegions[aID].Definitions,length(Region.Inputs));
    for Child:=0 to length(Region.Inputs)-1 do begin
     ReadOperands(Region.Inputs[Child]);
     Slot:=Locals.IndexOf(Region.Variables[Child]);
     if (Slot>=0) and (Escaped.IndexOf(Region.Variables[Child])<0) then begin
      InitialVersions[Slot]:=NewVersion(Slot,Current,Region.Inputs[Child],false);
      fRegions[aID].Definitions[Child]:=InitialVersions[Slot];
     end;
    end;
   end;
   TGUSLIRRegionOp.Evaluate:begin
    Blocks[Current].Statements.Add(aID);
    Effect(Region.Inputs[0]);
    if Region.Inputs[0]>=0 then begin
     Operation:=fValues[Region.Inputs[0]];
     if Operation.Op=TGUSLIRValueOp.Call then begin
      Call:=fCalls[Operation.CallIndex];
      if ((Call.Kind=TGUSLCallKind.Builtin) and (GUSLBuiltinAt(Call.Builtin).Code=TGUSLBuiltinCode.EmitMeshTasks)) or
         ((Call.Kind=TGUSLCallKind.RayOperation) and (TGUSLRayOperation(Call.Builtin) in [TGUSLRayOperation.Ignore,TGUSLRayOperation.TerminateRay])) then begin
       Current:=-1;
      end;
     end;
    end;
   end;
   TGUSLIRRegionOp.Selection:begin
    ReadOperands(Region.Inputs[0]);
    Body:=NewBlock;
    FalseArm:=NewBlock;
    Merge:=NewBlock;
    Blocks[Current].Merge:=Merge;
    Branch(Region.Inputs[0],Body,FalseArm);
    Enter(Body);
    Walk(Region.Children[0],aBreak,aContinue);
    Jump(Merge);
    Enter(FalseArm);
    Walk(Region.Children[1],aBreak,aContinue);
    Jump(Merge);
    Enter(Merge);
   end;
   TGUSLIRRegionOp.Loop:begin
    if Region.ForLoop then begin
     Walk(Region.Children[0],aBreak,aContinue);
    end;
    Head:=NewBlock;
    fRegions[aID].LoopHead:=Head;
    Test:=NewBlock;
    Body:=NewBlock;
    Step:=NewBlock;
    Merge:=NewBlock;
    Jump(Head);
    Enter(Head);
    Blocks[Head].Merge:=Merge;
    Blocks[Head].ContinueTarget:=Step;
    Jump(Test);
    Enter(Test);
    if not Region.TestAfterBody then begin
     if Region.ForLoop then begin
      Walk(Region.Children[1],aBreak,aContinue);
     end;
     ReadOperands(Region.Inputs[0]);
    end;
    if (not Region.TestAfterBody) and (Region.Inputs[0]>=0) then begin
     Branch(Region.Inputs[0],Body,Merge);
    end else begin
     Jump(Body);
    end;
    Enter(Body);
    Walk(Region.Children[length(Region.Children)-1],Merge,Step);
    Jump(Step);
    Enter(Step);
    if Region.ForLoop then begin
     Blocks[Step].Step:=Region.Inputs[1];
     Effect(Region.Inputs[1]);
    end;
    if Region.TestAfterBody then begin
     ReadOperands(Region.Inputs[0]);
     Branch(Region.Inputs[0],Head,Merge);
    end else begin
     Jump(Head);
    end;
    Enter(Merge);
   end;
   TGUSLIRRegionOp.Switch:begin
    ReadOperands(Region.Inputs[0]);
    Dispatch:=Current;
    Merge:=NewBlock;
    Blocks[Dispatch].SwitchRegion:=aID;
    Blocks[Dispatch].Merge:=Merge;
    Blocks[Dispatch].Target:=Merge;
    Current:=-1;
    FalseArm:=Merge;
    for Child:=0 to length(Region.Children)-1 do begin
     Arm:=NewBlock;
     Blocks[Dispatch].Cases.Add(Arm);
     Edge(Dispatch,Arm);
     Jump(Arm);
     Enter(Arm);
     Walk(Region.Children[Child],Merge,aContinue);
     if Region.Cases[Child].IsDefault then begin
      Blocks[Dispatch].Target:=Arm;
      FalseArm:=-1;
     end;
    end;
    Jump(Merge);
    if FalseArm>=0 then begin
     Edge(Dispatch,Merge);
    end;
    Enter(Merge);
   end;
   TGUSLIRRegionOp.Break_:begin
    Jump(aBreak);
    Current:=-1;
   end;
   TGUSLIRRegionOp.Continue_:begin
    Jump(aContinue);
    Current:=-1;
   end;
   else begin
    Blocks[Current].Statements.Add(aID);
    for Child in Region.Inputs do begin
     ReadOperands(Child);
    end;
    Current:=-1;
   end;
  end;
  fRegions[aID].ExitBlock:=Current;

 end;

 function Representative(aVersion:TGUSLInt32):TGUSLInt32;
 begin
  while Versions[aVersion].Representative<>aVersion do begin
   Versions[aVersion].Representative:=Versions[Versions[aVersion].Representative].Representative;
   aVersion:=Versions[aVersion].Representative;
  end;
  result:=aVersion;
 end;

begin

 if aRoot<0 then begin
  exit;
 end;
 Locals:=TList.Create;
 Escaped:=TList.Create;
 try
  Scan(aRoot);
  SetLength(InitialVersions,Locals.Count);
  UseVersions:=Default(TGUSLIRList);
  Occurrences:=Default(TGUSLIRList);
  BlockCount:=0;
  VersionCount:=0;
  Enter(NewBlock);
  Walk(aRoot,-1,-1);

  // Complete entry definitions after every backedge and switch fall-through is known.
  // Reaching installs a provisional phi before its predecessors are visited.
  Version:=1;
  while Version<=VersionCount do begin
   if Versions[Version].Phi then begin
    Local:=Versions[Version].Local;
    Block:=Versions[Version].Block;
    SetLength(Versions[Version].Incoming,Blocks[Block].Parents.Count);
    for Parent:=0 to Blocks[Block].Parents.Count-1 do begin
     Incoming:=Reaching(Local,Blocks[Block].Parents.Items[Parent]);
     Versions[Version].Incoming[Parent]:=Incoming;
    end;
   end;
   inc(Version);
  end;

  // A phi whose incoming values all resolve to the same definition is an alias.
  // Ignore a reference to the phi itself when comparing loop backedges.
  repeat
   Changed:=false;
   for Version:=1 to VersionCount do begin
    if Versions[Version].Phi and (Representative(Version)=Version) then begin
     Common:=0;
     for Incoming in Versions[Version].Incoming do begin
      Root:=Representative(Incoming);
      if Root<>Version then begin
       if Common=0 then begin
        Common:=Root;
       end else if Root<>Common then begin
        Common:=0;
        break;
       end;
      end;
     end;
     if Common<>0 then begin
      Versions[Version].Representative:=Common;
      Changed:=true;
     end;
    end;
   end;
  until not Changed;

  // Source targets need a name for each surviving definition. Retain the declared
  // name for the initializer and introduce separate names for subsequent versions.
  SetLength(Versions,VersionCount+1);
  for Version:=1 to VersionCount do begin
   Root:=Representative(Version);
   Versions[Version].Representative:=Root;
   if Root=Version then begin
    Original:=Versions[Version].Variable;
    if InitialVersions[Versions[Version].Local]=Version then begin
     Storage:=Original;
    end else begin
     Storage:=TGUSLVariable(fProgram.Arena.Own(TGUSLVariable.Create));
     Storage.Name:='ssa'+IntToStr(Version)+'_'+Original.Name;
     Storage.Number:=-1;
     Storage.Kind:=TGUSLVariableKind.Local;
     Storage.VariableType:=Original.VariableType;
     Storage.Position:=Original.Position;
     Storage.Module:=Original.Module;
    end;
    Versions[Version].Storage:=Storage;
    if Versions[Version].Phi and (length(Versions[Version].Incoming)>1) then begin
     inc(fLocalPhiCount);
    end;
   end;
  end;
  for Index:=0 to Occurrences.Count-1 do begin
   Version:=UseVersions.Items[Index];
   fValues[Occurrences.Items[Index]].Storage:=Versions[Versions[Version].Representative].Storage;
   fValues[Occurrences.Items[Index]].LocalVersion:=Version;
  end;
  aGraph.Versions:=Versions;
  SetLength(aGraph.Blocks,BlockCount);
  for Block:=0 to BlockCount-1 do begin
   aGraph.Blocks[Block]:=Blocks[Block];
  end;
 finally
  FreeAndNil(Escaped);
  FreeAndNil(Locals);
 end;

end;

// Structured statement used by both source writers.
function TGUSLIRModule.RegionAt(const aID:TGUSLInt32):TGUSLIRRegion;
begin
 result:=fRegions[aID];
end;

// Outermost lexical scope of a checked function.
function TGUSLIRModule.FunctionRoot(const aNumber:TGUSLInt32):TGUSLInt32;
begin
 result:=fFunctions[aNumber];
end;

// Basic blocks and local versions in emission order.
function TGUSLIRModule.Graph(const aNumber:TGUSLInt32):TGUSLIRFlowGraph;
begin
 result:=fGraphs[aNumber];
end;


// Each backend assigns fresh names, including the registers introduced at joins.
procedure TGUSLIRModule.NameFunctions;
var Index:TGUSLInt32;
    Variable:TGUSLVariable;
    Flow:TGUSLIRFlowGraph;
    Version:TGUSLIRLocalVersion;
begin
 GUSLNameFunctions(fProgram,false);
 for Index:=0 to fRegionCount-1 do begin
  for Variable in fRegions[Index].Variables do begin
   Variable.Number:=-1;
  end;
 end;
 for Flow in fGraphs do begin
  for Version in Flow.Versions do begin
   if assigned(Version.Storage) then begin
    Version.Storage.Number:=-1;
   end;
  end;
 end;
end;

function GUSLInitializer(const aProgram:TGUSLProgram;const aModule:TGUSLIRModule;const aDeclaration,aIndex:TGUSLInt32):TGUSLOperand;
begin
 if assigned(aModule) then begin
  result:=aModule.ValueRef(aModule.fRegions[aModule.fInitializers[aDeclaration]].Inputs[aIndex]);
 end else begin
  result:=aProgram.Constants[aDeclaration].Initializers[aIndex];
 end;
end;

function GUSLConstantOperand(const aModule:TGUSLIRModule;const aVariable:TGUSLVariable):TGUSLOperand;
var Index,Member:TGUSLInt32;
    Region:TGUSLIRRegion;
begin
 if not assigned(aModule) then begin
  result:=aVariable.ConstantValue;
  exit;
 end;
 for Index:=0 to length(aModule.fUniformDefaults)-1 do begin
  if aModule.fProgram.UniformValues[Index]=aVariable then begin
   result:=aModule.ValueRef(aModule.fUniformDefaults[Index]);
   exit;
  end;
 end;
 for Index in aModule.fInitializers do begin
  Region:=aModule.fRegions[Index];
  for Member:=0 to length(Region.Variables)-1 do begin
   if Region.Variables[Member]=aVariable then begin
    result:=aModule.ValueRef(Region.Inputs[Member]);
    exit;
   end;
  end;
 end;
 result:=Default(TGUSLOperand);
end;

end.
