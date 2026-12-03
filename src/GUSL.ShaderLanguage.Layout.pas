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

unit GUSL.ShaderLanguage.Layout;
{$i GUSL.inc}

// How the shading language lays out what a kernel shares with the host, by the std430 rules of Vulkan for storage
// buffers and push constants:
//  - a scalar of one, two or four bytes at a multiple of its size;
//  - a vector of two at twice the size of its scalar, a vector of three or four at four times, a vector of three
//    taking three scalars;
//  - a matrix as an array of its columns, each a vector at a multiple of the alignment of the column,
//    or an array of rows for an explicit row_major block member;
//  - a struct at the largest alignment of its members, each member at the next multiple of its own alignment, its
//    size rounded up to its alignment;
//  - an element of a buffer at its size rounded up to its alignment;
//  - the push constants as the members of one struct in the order of their declarations.
// Shared arrays have no layout the host sees, and Vulkan allows none there. Also the names the outputs give the
// functions, and how a float is written.

interface

uses SysUtils,
     Classes,
     Math,
     GUSL.Types,
     GUSL.ShaderLanguage.Types,
     GUSL.ShaderLanguage.Syntax,
     GUSL.ShaderLanguage.Lexer,
     GUSL.ShaderLanguage.Checker;

type { TGUSLPushLayout }

     // The same layout measures candidate push data and places the fields written by the backends.
     TGUSLPushLayout=record
      private
       fEnd:TGUSLInt64;
      public
       function Add(const aType:TGUSLType):TGUSLInt64;
       function Size:TGUSLInt64;
     end;

// The alignment and the size of a type by std430, and the stride of an array of it
function GUSLAlignment(const aType:TGUSLType):TGUSLInt32;
function GUSLSize(const aType:TGUSLType):TGUSLInt32;
function GUSLArrayStride(const aType:TGUSLType):TGUSLInt32;

// The stride of the columns of a matrix
function GUSLMatrixStride(const aType:TGUSLType):TGUSLInt32;

// Size and array stride of uniform data in std140 layout.
function GUSLUniformSize(const aType:TGUSLType):TGUSLInt32;
function GUSLUniformStride(const aType:TGUSLType):TGUSLInt32;

// Physical byte layout of a uniform or storage block.
function GUSLBlockSize(const aType:TGUSLType;const aLayout:TGUSLBlockLayout):TGUSLInt32;
function GUSLBlockOffset(const aStruct:TGUSLStructType;const aMember:TGUSLInt32;const aLayout:TGUSLBlockLayout):TGUSLInt32; overload;
function GUSLBlockOffset(const aType:TGUSLType;const aMember:TGUSLInt32;const aLayout:TGUSLBlockLayout):TGUSLInt32; overload;
function GUSLBlockStride(const aType:TGUSLType;const aLayout:TGUSLBlockLayout):TGUSLInt32;

// The offsets of the members of a struct, its size and its alignment; the structs it holds laid out before
procedure GUSLLayoutStruct(const aStruct:TGUSLStructType);

// Every struct of aProgram laid out, and the offsets of its push constants and their size
procedure GUSLLayoutProgram(const aProgram:TGUSLProgram;const aTarget:TGUSLTarget=TGUSLTarget.SPIRV);

// A float as GLSL and MSL write it, always with a point
function GUSLFloatText(const aValue:TGUSLDouble):TGUSLUTF8String;

// Every function of aProgram given the name the outputs write it under, and every variable its number taken away,
// which each output gives anew
procedure GUSLNameFunctions(const aProgram:TGUSLProgram;const aResetBodies:boolean=true);

implementation

uses PasDblStrUtils;

{ TGUSLPushLayout }

// Each field starts at its natural alignment. A following scalar can use the fourth lane of a vec3.
function TGUSLPushLayout.Add(const aType:TGUSLType):TGUSLInt64;
var Mask:TGUSLInt64;
begin
 Mask:=GUSLAlignment(aType)-1;
 result:=(fEnd+Mask) and not Mask;
 fEnd:=result+GUSLSize(aType);
end;

// Push ranges occupy whole words. Keep the candidate size wide until the storage decision.
function TGUSLPushLayout.Size:TGUSLInt64;
begin
 result:=(fEnd+3) and not TGUSLInt64(3);
end;

function LayoutSize(const aValue:TGUSLInt64):TGUSLInt32;
begin
 if aValue>high(TGUSLInt32) then begin
  raise EGUSLError.Create('Shader layout exceeds the supported 32-bit size');
 end;
 result:=TGUSLInt32(aValue);
end;

function RoundUp(const aValue,aAlignment:TGUSLInt32):TGUSLInt32;
begin
 result:=LayoutSize((((TGUSLInt64(aValue)+aAlignment)-1) div aAlignment)*aAlignment);
end;

function GUSLAlignment(const aType:TGUSLType):TGUSLInt32;
begin
 if aType.IsStruct then begin
  result:=aType.Struct.Alignment;
 end else if aType.Matrix then begin
  result:=GUSLAlignment(aType.ColumnType);
 end else if aType.Size=1 then begin
  result:=aType.ScalarBytes;
 end else if aType.Size=2 then begin
  result:=aType.ScalarBytes*2;
 end else begin
  result:=aType.ScalarBytes*4;
 end;
end;

function GUSLSize(const aType:TGUSLType):TGUSLInt32;
begin
 if aType.ArrayLength>0 then begin
  result:=LayoutSize(TGUSLInt64(GUSLArrayStride(aType.ElementType))*aType.ArrayLength);
 end else if aType.IsStruct then begin
  result:=aType.Struct.Size;
 end else if aType.Matrix then begin
  result:=GUSLMatrixStride(aType)*aType.Size;
 end else begin
  result:=aType.ScalarBytes*aType.Size;
 end;
end;

function GUSLArrayStride(const aType:TGUSLType):TGUSLInt32;
begin
 result:=RoundUp(GUSLSize(aType),GUSLAlignment(aType));
end;

function GUSLMatrixStride(const aType:TGUSLType):TGUSLInt32;
begin
 result:=GUSLArrayStride(aType.ColumnType);
end;

function GUSLUniformSize(const aType:TGUSLType):TGUSLInt32;
begin
 if aType.ArrayLength>0 then begin
  result:=LayoutSize(TGUSLInt64(GUSLUniformStride(aType.ElementType))*aType.ArrayLength);
 end else if aType.IsStruct then begin
  result:=aType.Struct.UniformSize;
 end else if aType.Matrix then begin
  result:=GUSLUniformStride(aType.ColumnType)*aType.Size;
 end else begin
  result:=GUSLSize(aType);
 end;
end;

function GUSLUniformStride(const aType:TGUSLType):TGUSLInt32;
begin
 result:=RoundUp(GUSLUniformSize(aType),Max(16,GUSLAlignment(aType)));
end;

function BlockAlignment(const aType:TGUSLType;const aLayout:TGUSLBlockLayout):TGUSLInt32; forward;

// Each storage order has its own offsets even when the source struct is shared between blocks.
function RowMajorStructLayout(const aType:TGUSLType;const aLayout:TGUSLBlockLayout):PGUSLStructStorageLayout;
var Index,Offset,MemberAlignment,Alignment:TGUSLInt32;
    Member:TGUSLType;
begin

 result:=aType.Struct.RowMajorLayout(aLayout);
 if result^.Alignment<>0 then begin
  exit;
 end;

 Offset:=0;
 Alignment:=1;
 if aLayout=TGUSLBlockLayout.STD140 then begin
  Alignment:=16;
 end;
 SetLength(result^.Offsets,aType.Struct.Count);
 for Index:=0 to aType.Struct.Count-1 do begin
  Member:=aType.StorageMemberType(Index);
  MemberAlignment:=BlockAlignment(Member,aLayout);
  Alignment:=max(Alignment,MemberAlignment);
  Offset:=RoundUp(Offset,MemberAlignment);
  result^.Offsets[Index]:=Offset;
  Offset:=LayoutSize(TGUSLInt64(Offset)+GUSLBlockSize(Member,aLayout));
 end;

 result^.Size:=RoundUp(Offset,Alignment);
 result^.Alignment:=Alignment;

end;

function GUSLBlockSize(const aType:TGUSLType;const aLayout:TGUSLBlockLayout):TGUSLInt32;
begin
 if aType.ArrayLength<0 then begin
  result:=0;
 end else if aType.ArrayLength>0 then begin
  result:=LayoutSize(TGUSLInt64(aType.ArrayLength)*GUSLBlockStride(aType.ElementType,aLayout));
 end else if aType.IsStruct and aType.Struct.InterfaceBlock then begin
  result:=aType.Struct.BlockSize;
 end else if aType.IsStruct and aType.RowMajorStorage then begin
  result:=RowMajorStructLayout(aType,aLayout)^.Size;
 end else if aType.Matrix and aType.RowMajorStorage then begin
  result:=LayoutSize(TGUSLInt64(aType.Rows)*GUSLBlockStride(aType.StorageVector,aLayout));
 end else if aLayout=TGUSLBlockLayout.STD140 then begin
  result:=GUSLUniformSize(aType);
 end else if aLayout<>TGUSLBlockLayout.Scalar then begin
  result:=GUSLSize(aType);
 end else if aType.IsStruct then begin
  result:=aType.Struct.ScalarSize;
 end else begin
  result:=aType.Components*aType.ScalarBytes;
 end;
end;

function GUSLBlockOffset(const aStruct:TGUSLStructType;const aMember:TGUSLInt32;const aLayout:TGUSLBlockLayout):TGUSLInt32;
begin
 if aStruct.InterfaceBlock then begin
  result:=aStruct[aMember]^.BlockOffset;
 end else if aLayout=TGUSLBlockLayout.STD140 then begin
  result:=aStruct[aMember]^.UniformOffset;
 end else if aLayout=TGUSLBlockLayout.Scalar then begin
  if aMember=aStruct.Count then begin
   result:=aStruct.ScalarSize;
  end else begin
   result:=aStruct[aMember]^.ScalarOffset;
  end;
 end else begin
  result:=aStruct[aMember]^.Offset;
 end;
end;

// The physical offset inside this use of a struct includes inherited matrix order.
function GUSLBlockOffset(const aType:TGUSLType;const aMember:TGUSLInt32;const aLayout:TGUSLBlockLayout):TGUSLInt32;
begin
 if aType.RowMajorStorage then begin
  result:=RowMajorStructLayout(aType,aLayout)^.Offsets[aMember];
 end else begin
  result:=GUSLBlockOffset(aType.Struct,aMember,aLayout);
 end;
end;

// The base alignment of a block member excludes explicit align qualifiers.
function BlockAlignment(const aType:TGUSLType;const aLayout:TGUSLBlockLayout):TGUSLInt32;
begin
 if aType.IsStruct and aType.Struct.InterfaceBlock then begin
  result:=aType.Struct.BlockAlignment;
 end else if aType.IsStruct and aType.RowMajorStorage then begin
  result:=RowMajorStructLayout(aType,aLayout)^.Alignment;
 end else if aLayout=TGUSLBlockLayout.Scalar then begin
  result:=aType.ScalarAlignment;
 end else if aType.Matrix then begin
  result:=GUSLAlignment(aType.StorageVector);
 end else begin
  result:=GUSLAlignment(aType);
 end;
 if (aLayout=TGUSLBlockLayout.STD140) and (((aType.ArrayLength<>0) or aType.IsStruct) or aType.Matrix) then begin
  result:=max(16,result);
 end;
end;

function GUSLBlockStride(const aType:TGUSLType;const aLayout:TGUSLBlockLayout):TGUSLInt32;
var Alignment:TGUSLInt32;
begin
 Alignment:=BlockAlignment(aType,aLayout);
 if aLayout=TGUSLBlockLayout.STD140 then begin
  Alignment:=max(16,Alignment);
 end;
 result:=RoundUp(GUSLBlockSize(aType,aLayout),Alignment);
end;

// Each block layout has its own member offsets and final padding.
procedure GUSLLayoutStruct(const aStruct:TGUSLStructType);
var Index,Offset,Alignment,MemberAlignment,UniformEnd,ScalarEnd,ScalarAlignment:TGUSLInt32;
    Member:PGUSLStructMember;
begin

 Offset:=0;
 UniformEnd:=0;
 Alignment:=1;
 ScalarEnd:=0;
 ScalarAlignment:=1;

 for Index:=0 to aStruct.Count-1 do begin

  Member:=aStruct[Index];
  MemberAlignment:=GUSLAlignment(Member^.MemberType);

  if Alignment<MemberAlignment then begin
   Alignment:=MemberAlignment;
  end;

  Offset:=RoundUp(Offset,MemberAlignment);
  Member^.Offset:=Offset;
  Offset:=LayoutSize(TGUSLInt64(Offset)+GUSLSize(Member^.MemberType));

  if Member^.MemberType.IsStruct or Member^.MemberType.Matrix or (Member^.MemberType.ArrayLength>0) then begin
   MemberAlignment:=Max(16,MemberAlignment);
  end;
  Member^.UniformOffset:=RoundUp(UniformEnd,MemberAlignment);
  UniformEnd:=LayoutSize(TGUSLInt64(Member^.UniformOffset)+GUSLUniformSize(Member^.MemberType));

  // Scalar layout aligns a vector to its scalar and nested structs to their most aligned member.
  if Member^.MemberType.IsStruct then begin
   MemberAlignment:=Member^.MemberType.Struct.ScalarAlignment;
  end else begin
   MemberAlignment:=Member^.MemberType.ScalarBytes;
  end;
  ScalarAlignment:=Max(ScalarAlignment,MemberAlignment);
  Member^.ScalarOffset:=RoundUp(ScalarEnd,MemberAlignment);
  ScalarEnd:=LayoutSize(TGUSLInt64(Member^.ScalarOffset)+GUSLBlockSize(Member^.MemberType,TGUSLBlockLayout.Scalar));
 end;

 aStruct.Alignment:=Alignment;
 aStruct.Size:=RoundUp(Offset,Alignment);
 aStruct.UniformSize:=RoundUp(UniformEnd,Max(16,Alignment));
 aStruct.ScalarAlignment:=ScalarAlignment;
 aStruct.ScalarSize:=RoundUp(ScalarEnd,ScalarAlignment);

end;

// Explicit offsets and alignments apply to the starts of direct block members.
procedure LayoutInterfaceBlock(const aVariable:TGUSLVariable;const aTarget:TGUSLTarget);
var Struct:TGUSLStructType;
    Member:PGUSLStructMember;
    Index,Previous,Alignment,Offset,MemberEnd,NextOffset,BlockEnd:TGUSLInt32;
begin

 Struct:=aVariable.VariableType.Struct;
 Struct.BlockAlignment:=1;
 NextOffset:=0;
 BlockEnd:=0;

 for Index:=0 to Struct.Count-1 do begin
  Member:=Struct[Index];
  Alignment:=BlockAlignment(Member^.MemberType,aVariable.BlockLayout);
  Offset:=NextOffset;

  if Member^.Layout.Offset>=0 then begin
   Offset:=Member^.Layout.Offset;
   if (Offset mod Alignment)<>0 then begin
    raise EGUSLError.CreateAt(aVariable.Position,'Unaligned offset for block member '+string(Member^.Name),aVariable.Module);
   end;
  end;
  if ((Member^.Layout.Offset>=0) or (Member^.Layout.Alignment>0)) and
     (aVariable.BlockLayout in [TGUSLBlockLayout.Shared_,TGUSLBlockLayout.Packed_]) then begin
   raise EGUSLError.CreateAt(aVariable.Position,'A driver-defined layout has no explicit member offsets or alignment',aVariable.Module);
  end;

  // An explicit alignment can raise the starting offset without changing an array's stride.
  Alignment:=max(Alignment,Member^.Layout.Alignment);
  Offset:=RoundUp(Offset,Alignment);
  MemberEnd:=LayoutSize(TGUSLInt64(Offset)+GUSLBlockSize(Member^.MemberType,aVariable.BlockLayout));
  if (Member^.MemberType.ArrayLength<0) and (Offset<BlockEnd) then begin
   raise EGUSLError.CreateAt(aVariable.Position,'A runtime array overlaps a preceding block member',aVariable.Module);
  end else if (aTarget=TGUSLTarget.GLSL) and (Offset<NextOffset) then begin
   raise EGUSLError.CreateAt(aVariable.Position,'OpenGL block members require increasing offsets',aVariable.Module);
  end;
  for Previous:=0 to Index-1 do begin
   if (Offset<(Struct[Previous]^.BlockOffset+GUSLBlockSize(Struct[Previous]^.MemberType,aVariable.BlockLayout))) and
      (Struct[Previous]^.BlockOffset<MemberEnd) then begin
    raise EGUSLError.CreateAt(aVariable.Position,'Overlapping block member '+string(Member^.Name),aVariable.Module);
   end;
  end;

  Member^.BlockOffset:=Offset;
  Struct.BlockAlignment:=max(Struct.BlockAlignment,Alignment);
  BlockEnd:=max(BlockEnd,MemberEnd);
  NextOffset:=MemberEnd;
 end;

 if aVariable.BlockLayout=TGUSLBlockLayout.STD140 then begin
  Struct.BlockAlignment:=max(16,Struct.BlockAlignment);
 end;
 Struct.BlockSize:=RoundUp(BlockEnd,Struct.BlockAlignment);

end;

// Calculate member offsets, alignments and buffer layouts for the checked program.
procedure GUSLLayoutProgram(const aProgram:TGUSLProgram;const aTarget:TGUSLTarget);
var Index:TGUSLInt32;
    PushLayout:TGUSLPushLayout;
    PushOffsets:TGUSLInt32DynamicArray;
    Variable:TGUSLVariable;
begin

 // The structs in their order, each after those it holds
 for Index:=0 to length(aProgram.Structs)-1 do begin
  GUSLLayoutStruct(aProgram.Structs[Index]);
 end;

 for Variable in aProgram.Descriptors do begin
  if Variable.DirectBlock then begin
   LayoutInterfaceBlock(Variable,aTarget);
  end;
 end;

 // The push constants as the members of one struct, the size rounded up to whole words
 PushOffsets:=nil;
 SetLength(PushOffsets,length(aProgram.PushConstants));
 PushLayout:=default(TGUSLPushLayout);
 for Index:=0 to length(aProgram.PushConstants)-1 do begin
  PushOffsets[Index]:=LayoutSize(PushLayout.Add(aProgram.PushConstants[Index].VariableType));
 end;

 aProgram.PushOffsets:=PushOffsets;
 aProgram.PushSize:=LayoutSize(PushLayout.Size);

end;

// Format a floating-point shader literal independently of locale.
function GUSLFloatText(const aValue:TGUSLDouble):TGUSLUTF8String;
var Bits:TGUSLUInt64;
begin

 if IsNaN(aValue) or IsInfinite(aValue) then begin
  result:='0.0';
  exit;
 end;

 // Shader arithmetic distinguishes the two zeros, including in reciprocals.
 Move(aValue,Bits,SizeOf(Bits));
 if Bits=(TGUSLUInt64(1) shl 63) then begin
  result:='-0.0';
  exit;
 end;
 result:=TGUSLUTF8String(ConvertDoubleToString(aValue));
 if ((pos('.',result)=0) and (pos('E',result)=0)) and (pos('e',result)=0) then begin
  result:=result+'.0';
 end;

end;

// Assign distinct output names to checked functions and their specializations.
procedure GUSLNameFunctions(const aProgram:TGUSLProgram;const aResetBodies:boolean);
var Index,ParameterIndex,VariableIndex:TGUSLInt32;
 // Visit the declarations in the statement tree before assigning emitted names.
 procedure Reset(const aStatement:TGUSLStatement);
 var StatementIndex,DeclarationIndex:TGUSLInt32;
 begin

  if not assigned(aStatement) then begin
   exit;
  end;

  if aStatement is TGUSLBlock then begin
   for StatementIndex:=0 to length(TGUSLBlock(aStatement).Statements)-1 do begin
    Reset(TGUSLBlock(aStatement).Statements[StatementIndex]);
   end;
  end else if aStatement is TGUSLDeclaration then begin
   for DeclarationIndex:=0 to length(TGUSLDeclaration(aStatement).Variables)-1 do begin
    TGUSLDeclaration(aStatement).Variables[DeclarationIndex].Number:=-1;
   end;
  end else if aStatement is TGUSLIf then begin
   Reset(TGUSLIf(aStatement).ThenPart);
   Reset(TGUSLIf(aStatement).ElsePart);
  end else if aStatement is TGUSLFor then begin
   Reset(TGUSLFor(aStatement).Init);
   Reset(TGUSLFor(aStatement).Body);
  end else if aStatement is TGUSLWhile then begin
   Reset(TGUSLWhile(aStatement).Body);
  end else if aStatement is TGUSLSwitch then begin
   for StatementIndex:=0 to length(TGUSLSwitch(aStatement).Arms)-1 do begin
    Reset(TGUSLSwitch(aStatement).Arms[StatementIndex].Body);
   end;
  end;

 end;
begin

 for Index:=0 to length(aProgram.Functions)-1 do begin

  if aProgram.Functions[Index].SubroutineKind<>TGUSLSubroutineKind.None then begin
   aProgram.Functions[Index].EmitName:='gusl_sub_'+aProgram.Functions[Index].Name;
  end else begin
   aProgram.Functions[Index].EmitName:='pf'+TGUSLUTF8String(IntToStr(Index))+'_'+aProgram.Functions[Index].Name;
  end;

  for ParameterIndex:=0 to length(aProgram.Functions[Index].Parameters)-1 do begin
   if assigned(aProgram.Functions[Index].Parameters[ParameterIndex].Variable) then begin
    aProgram.Functions[Index].Parameters[ParameterIndex].Variable.Number:=-1;
   end;
  end;

  if aResetBodies then begin
   Reset(aProgram.Functions[Index].Body);
  end;

 end;

 // Reset the variable numbers of each constant block.
 for Index:=0 to length(aProgram.Constants)-1 do begin
  for VariableIndex:=0 to length(aProgram.Constants[Index].Variables)-1 do begin
   aProgram.Constants[Index].Variables[VariableIndex].Number:=-1;
  end;
 end;

end;

end.
