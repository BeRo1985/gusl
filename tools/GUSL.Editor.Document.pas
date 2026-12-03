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

unit GUSL.Editor.Document;
{$i GUSL.inc}

// Source declarations, import names and UTF-16 positions for an open shader or library module.

interface

uses Classes,SysUtils,fpjson,GUSL.Types,
     GUSL.ShaderLanguage.Lexer,GUSL.ShaderLanguage.Syntax,GUSL.ShaderLanguage.Types;

type // A source declaration and the end of its lexical scope, if local.
     TGUSLEditorSymbol=record
      Name:TGUSLUTF8String;
      TypeName:TGUSLUTF8String;
      Owner:TGUSLUTF8String;
      UnqualifiedMember:boolean;
      Detail:TGUSLUTF8String;
      Kind:TGUSLInt32;
      Position:TGUSLPosition;
      ScopeEnd:TGUSLPosition;
      ArrayRank:TGUSLInt32;
     end;

     TGUSLEditorSymbols=array of TGUSLEditorSymbol;

     { TGUSLEditorDocument }

     TGUSLEditorDocument=class
      private
       fURI,fFileName,fSource,fParseError:string;
       fOpen,fEntry:boolean;
       fVersion:integer;
       fErrorPosition:TGUSLPosition;
       fParseDiagnostics:TGUSLDiagnostics;
       fLines:TGUSLInt32DynamicArray;
       fTokens:TGUSLTokens;
       fSymbols:TGUSLEditorSymbols;
       fImports:TStringList;
       function LineOffset(const aLine:integer):integer;
      public
       constructor Create(const aURI,aFileName:string);
       destructor Destroy; override;
       // Copies declarations while the parser or checker's arena is still alive.
       procedure IndexModule(const aModule:TGUSLModule);
       // Replaces the editor buffer and rebuilds its token and declaration indexes.
       procedure Update(const aSource:string);
       // The one-based byte offset at a zero-based LSP position.
       function Offset(const aLine,aCharacter:integer):integer;
       // The LSP position or range of a compiler location.
       function PositionJSON(const aPosition:TGUSLPosition):TJSONObject;
       function RangeJSON(const aPosition:TGUSLPosition;const aWidth:integer):TJSONObject;
       // The last token starting strictly before a byte offset, or -1.
       function TokenBefore(const aOffset:integer):integer;
       function TokenOffset(const aIndex:integer):integer;
       property URI:string read fURI;
       property FileName:string read fFileName;
       property Source:string read fSource;
       property Open:boolean read fOpen write fOpen;
       property Version:integer read fVersion write fVersion;
       property HasEntry:boolean read fEntry;
       property ParseError:string read fParseError;
       property ParseDiagnostics:TGUSLDiagnostics read fParseDiagnostics;
       property ErrorPosition:TGUSLPosition read fErrorPosition;
       property Tokens:TGUSLTokens read fTokens;
       property Symbols:TGUSLEditorSymbols read fSymbols;
       property Imports:TStringList read fImports;
     end;

// Orders two one-based compiler locations.
function GUSLPositionCompare(const aLeft,aRight:TGUSLPosition):integer;

implementation

uses GUSL.ShaderLanguage.Parser;

function GUSLPositionCompare(const aLeft,aRight:TGUSLPosition):integer;
begin
 result:=aLeft.Line-aRight.Line;
 if result=0 then begin
  result:=aLeft.Column-aRight.Column;
 end;
end;

{ TGUSLEditorDocument }

constructor TGUSLEditorDocument.Create(const aURI,aFileName:string);
begin
 inherited Create;
 fURI:=aURI;
 fFileName:=aFileName;
 fImports:=TStringList.Create;
 fParseDiagnostics:=TGUSLDiagnostics.Create;
end;

destructor TGUSLEditorDocument.Destroy;
begin
 FreeAndNil(fParseDiagnostics);
 FreeAndNil(fImports);
 inherited Destroy;
end;

function TGUSLEditorDocument.LineOffset(const aLine:integer):integer;
begin
 if aLine<1 then begin
  result:=1;
 end else if aLine>length(fLines) then begin
  result:=length(fSource)+1;
 end else begin
  result:=fLines[aLine-1];
 end;
end;

// The compiler counts UTF-8 bytes from one. Editors count UTF-16 code units from zero.
function TGUSLEditorDocument.Offset(const aLine,aCharacter:integer):integer;
var Character:integer;
    Leading:byte;
begin
 result:=LineOffset(aLine+1);
 Character:=0;
 while (result<=length(fSource)) and (Character<aCharacter) and (not (fSource[result] in [#10,#13])) do begin
  Leading:=ord(fSource[result]);
  inc(result);
  inc(Character);
  if Leading>=$f0 then begin
   inc(Character);
  end;
  while (result<=length(fSource)) and ((ord(fSource[result]) and $c0)=$80) do begin
   inc(result);
  end;
 end;
end;

function TGUSLEditorDocument.PositionJSON(const aPosition:TGUSLPosition):TJSONObject;
var Index,Column,Limit:integer;
    Leading:byte;
begin
 Index:=LineOffset(aPosition.Line);
 Limit:=Index+aPosition.Column-1;
 Column:=0;
 while (Index<Limit) and (Index<=length(fSource)) and (not (fSource[Index] in [#10,#13])) do begin
  Leading:=ord(fSource[Index]);
  if (Leading and $c0)<>$80 then begin
   inc(Column);
   if Leading>=$f0 then begin
    inc(Column);
   end;
  end;
  inc(Index);
 end;
 result:=TJSONObject.Create(['line',aPosition.Line-1,'character',Column]);
end;

function TGUSLEditorDocument.RangeJSON(const aPosition:TGUSLPosition;const aWidth:integer):TJSONObject;
var Last:TGUSLPosition;
begin
 Last:=aPosition;
 inc(Last.Column,aWidth);
 result:=TJSONObject.Create(['start',PositionJSON(aPosition),'end',PositionJSON(Last)]);
end;

function TGUSLEditorDocument.TokenOffset(const aIndex:integer):integer;
begin
 result:=LineOffset(fTokens[aIndex].Position.Line)+fTokens[aIndex].Position.Column-1;
end;

function TGUSLEditorDocument.TokenBefore(const aOffset:integer):integer;
var First,Last,Middle:integer;
begin
 First:=0;
 Last:=length(fTokens);
 while First<Last do begin
  Middle:=First+((Last-First) div 2);
  if TokenOffset(Middle)<aOffset then begin
   First:=Middle+1;
  end else begin
   Last:=Middle;
  end;
 end;
 result:=First-1;
end;

procedure TGUSLEditorDocument.IndexModule(const aModule:TGUSLModule);
var Struct:TGUSLStructDeclaration;
    Reference:TGUSLBufferReferenceDeclaration;
    Global:TGUSLGlobalDeclaration;
    Routine:TGUSLFunction;
    Parameter:TGUSLParameter;
    Declaration:TGUSLDeclaration;
    MemberIndex,ParameterIndex,SymbolCount:TGUSLInt32;
    Unscoped,RoutineEnd:TGUSLPosition;
    Signature:string;
    ImportName:string;
    Variable:TGUSLVariable;
    NamePosition:TGUSLPosition;
    NameToken:TGUSLInt32;

 procedure Add(const aName,aType,aOwner,aDetail:string;const aKind:integer;const aPosition,aEnd:TGUSLPosition);
 begin
  if SymbolCount=length(fSymbols) then begin
   SetLength(fSymbols,(SymbolCount*2)+16);
  end;
  fSymbols[SymbolCount].Name:=aName;
  fSymbols[SymbolCount].TypeName:=aType;
  fSymbols[SymbolCount].Owner:=aOwner;
  fSymbols[SymbolCount].UnqualifiedMember:=false;
  fSymbols[SymbolCount].Detail:=aDetail;
  fSymbols[SymbolCount].Kind:=aKind;
  fSymbols[SymbolCount].Position:=aPosition;
  fSymbols[SymbolCount].ScopeEnd:=aEnd;
  fSymbols[SymbolCount].ArrayRank:=0;
  inc(SymbolCount);
 end;

 function BlockEnd(const aPosition:TGUSLPosition):TGUSLPosition;
 var TokenIndex,Depth:integer;
 begin
  result:=aPosition;
  Depth:=0;
  TokenIndex:=TokenBefore(LineOffset(aPosition.Line)+aPosition.Column-1)+1;
  while TokenIndex<length(fTokens) do begin
   case fTokens[TokenIndex].Kind of
    TGUSLTokenKind.LeftBrace:begin
     inc(Depth);
    end;
    TGUSLTokenKind.RightBrace:begin
     dec(Depth);
     if Depth=0 then begin
      result:=fTokens[TokenIndex].Position;
      break;
     end;
    end;
    else begin
    end;
   end;
   inc(TokenIndex);
  end;
 end;

 procedure Visit(const aStatement:TGUSLStatement;const aEnd:TGUSLPosition);
 var Child:TGUSLStatement;
     Arm:TGUSLSwitchArm;
     Variable:TGUSLVariable;
     Local:TGUSLDeclaration;
     Last:TGUSLPosition;
     LocalType:string;
 begin
  if aStatement is TGUSLBlock then begin
   Last:=BlockEnd(aStatement.Position);
   for Child in TGUSLBlock(aStatement).Statements do begin
    Visit(Child,Last);
   end;
  end else if aStatement is TGUSLDeclaration then begin
   Local:=TGUSLDeclaration(aStatement);
   for Variable in Local.Variables do begin
    LocalType:=Local.TypeName;
    if (LocalType='auto') and (Variable.VariableType.Base<>TGUSLBase.Void) then begin
     LocalType:=Variable.VariableType.Name;
    end;
    Add(Variable.Name,LocalType,'',LocalType+' '+Variable.Name,13,Variable.Position,aEnd);
    if Variable.ArrayLength<>0 then begin
     fSymbols[SymbolCount-1].ArrayRank:=length(Variable.InnerLengths)+1;
    end else if Variable.VariableType.ArrayLength<>0 then begin
     fSymbols[SymbolCount-1].ArrayRank:=length(Variable.VariableType.InnerLengths)+1;
    end;
   end;
  end else if aStatement is TGUSLIf then begin
   Visit(TGUSLIf(aStatement).ThenPart,aEnd);
   Visit(TGUSLIf(aStatement).ElsePart,aEnd);
  end else if aStatement is TGUSLFor then begin
   Last:=aEnd;
   if TGUSLFor(aStatement).Body is TGUSLBlock then begin
    Last:=BlockEnd(TGUSLFor(aStatement).Body.Position);
   end;
   Visit(TGUSLFor(aStatement).Init,Last);
   Visit(TGUSLFor(aStatement).ConditionDeclaration,Last);
   Visit(TGUSLFor(aStatement).Body,Last);
  end else if aStatement is TGUSLWhile then begin
   Visit(TGUSLWhile(aStatement).Body,aEnd);
  end else if aStatement is TGUSLSwitch then begin
   for Arm in TGUSLSwitch(aStatement).Arms do begin
    for Child in Arm.Body.Statements do begin
     Visit(Child,Arm.EndPosition);
    end;
   end;
  end;
 end;

begin

 SymbolCount:=0;
 fImports.Clear;
 fEntry:=false;
 Unscoped:=TGUSLPosition.Create(0,0);
 for ImportName in aModule.Imports do begin
  fImports.Add(ImportName);
 end;

 for Struct in aModule.Structs do begin
  if Struct.SPIRVType.Name<>'' then begin
   Signature:='spirv_type('+Struct.SPIRVType.Name+') '+Struct.Name;
  end else if Struct.InterfaceBlock then begin
   Signature:='interface block '+Struct.Name;
  end else begin
   Signature:='struct '+Struct.Name;
  end;
  if (not assigned(Struct.BlockVariable)) or (Struct.BlockVariable.BlockNames<>TGUSLBlockNames.InstanceOnly) then begin
   Add(Struct.Name,Struct.Name,'',Signature,23,Struct.Position,Unscoped);
  end;
  for MemberIndex:=0 to length(Struct.MemberNames)-1 do begin
   Add(Struct.MemberNames[MemberIndex],Struct.MemberTypeNames[MemberIndex],Struct.Name,
       Struct.MemberTypeNames[MemberIndex]+' '+Struct.Name+'.'+Struct.MemberNames[MemberIndex],
       8,Struct.MemberPositions[MemberIndex],Unscoped);
   fSymbols[SymbolCount-1].UnqualifiedMember:=assigned(Struct.BlockVariable) and
                                             (Struct.BlockVariable.BlockNames=TGUSLBlockNames.TypeOnly);
   if Struct.MemberLengths[MemberIndex]<>0 then begin
    fSymbols[SymbolCount-1].ArrayRank:=length(Struct.MemberInnerLengths[MemberIndex])+1;
   end;
  end;
 end;
 for Reference in aModule.References do begin
  Signature:='buffer_reference(align='+IntToStr(Reference.Description^.Alignment)+') ';
  if Reference.Description^.ReadOnly then begin
   Signature:=Signature+'readonly ';
  end;
  Add(Reference.Description^.Name,Reference.ElementName,'',Signature+Reference.ElementName+' '+Reference.Description^.Name,
      5,Reference.Position,Unscoped);
 end;
 for Global in aModule.Globals do begin
  Variable:=Global.Variable;
  if (Variable.Name='') or (Variable.BlockNames=TGUSLBlockNames.TypeOnly) then begin
   continue;
  end;
  if Variable.BlockNames=TGUSLBlockNames.InstanceOnly then begin
   Signature:='interface block '+Variable.Name;
  end else begin
   Signature:=Global.TypeName+' '+Variable.Name;
   if Variable.Kind=TGUSLVariableKind.HostParam then begin
    if Global.ParamInfo.Color then begin
     Signature:='color '+Signature;
    end;
    Signature:='param '+Signature;
   end;
  end;
  Add(Variable.Name,Global.TypeName,'',Signature,13,Variable.Position,Unscoped);
  if Variable.ArrayLength<>0 then begin
   fSymbols[SymbolCount-1].ArrayRank:=length(Variable.InnerLengths)+1;
  end;
  if length(Variable.DescriptorDimensions)>0 then begin
   inc(fSymbols[SymbolCount-1].ArrayRank,length(Variable.DescriptorDimensions));
  end else if (Variable.IsArray and (Variable.ArrayLength=0)) or (Variable.DescriptorLength<>0) then begin
   inc(fSymbols[SymbolCount-1].ArrayRank);
  end;
 end;
 for Declaration in aModule.Constants do begin
  for Variable in Declaration.Variables do begin
   Signature:=Declaration.TypeName+' '+Variable.Name;
   if Variable.ReadOnly then begin
    Add(Variable.Name,Declaration.TypeName,'','const '+Signature,14,Variable.Position,Unscoped);
   end else begin
    Add(Variable.Name,Declaration.TypeName,'',Signature,13,Variable.Position,Unscoped);
   end;
   if Variable.ArrayLength<>0 then begin
    fSymbols[SymbolCount-1].ArrayRank:=length(Variable.InnerLengths)+1;
   end;
  end;
 end;

 for Routine in aModule.Functions do begin
  fEntry:=fEntry or (Routine.Stage<>TGUSLStage.None);
  if assigned(Routine.Body) then begin
   RoutineEnd:=BlockEnd(Routine.Body.Position);
  end else begin
   RoutineEnd:=Routine.Position;
  end;
  Signature:=Routine.ReturnTypeName+' '+Routine.Name;
  if Routine.Instruction>=0 then begin
   Signature:='spirv_instruction('+string(GUSLInstruction(Routine.Instruction).Name)+') '+Signature;
  end;
  if Routine.Generic then begin
   Signature:=Signature+'<';
   for ParameterIndex:=0 to length(Routine.GenericNames)-1 do begin
    if ParameterIndex>0 then begin
     Signature:=Signature+', ';
    end;
    Signature:=Signature+Routine.GenericNames[ParameterIndex];
   end;
   Signature:=Signature+'>';
  end;
  Signature:=Signature+'(';
  for ParameterIndex:=0 to length(Routine.Parameters)-1 do begin
   Parameter:=Routine.Parameters[ParameterIndex];
   if ParameterIndex>0 then begin
    Signature:=Signature+', ';
   end;
   if Parameter.ReadOnly then begin
    Signature:=Signature+'const ';
   end;
   if Parameter.SPIRVByReference then begin
    Signature:=Signature+'spirv_by_reference ';
   end else if Parameter.SPIRVLiteral then begin
    Signature:=Signature+'spirv_literal ';
   end;
   case Parameter.Mode of
    TGUSLParameterMode.Output:begin
     Signature:=Signature+'out ';
    end;
    TGUSLParameterMode.InputOutput:begin
     Signature:=Signature+'inout ';
    end;
    else begin
    end;
   end;
   Signature:=Signature+Parameter.TypeName;
   if Parameter.Name='' then begin
    continue;
   end;
   Signature:=Signature+' '+Parameter.Name;
   if not assigned(Routine.Body) then begin
    continue;
   end;

   // Qualified parameters can have several tokens before their names.
   NameToken:=TokenBefore(LineOffset(Parameter.Position.Line)+Parameter.Position.Column)+1;
   NamePosition:=Parameter.Position;
   while (NameToken<length(fTokens)) and (fTokens[NameToken].Kind=TGUSLTokenKind.Identifier) do begin
    if fTokens[NameToken].Text=Parameter.Name then begin
     NamePosition:=fTokens[NameToken].Position;
     break;
    end;
    inc(NameToken);
   end;
   Add(Parameter.Name,Parameter.TypeName,'',Parameter.TypeName+' '+Parameter.Name,13,NamePosition,RoutineEnd);
   fSymbols[SymbolCount-1].ArrayRank:=length(Parameter.Dimensions);
  end;
  Add(Routine.Name,Routine.ReturnTypeName,'',Signature+')',12,Routine.Position,Unscoped);
  fSymbols[SymbolCount-1].ArrayRank:=length(Routine.ReturnDimensions);
  Visit(Routine.Body,RoutineEnd);
 end;
 SetLength(fSymbols,SymbolCount);

end;

procedure TGUSLEditorDocument.Update(const aSource:string);
var Arena:TGUSLArena;
    Parsed:TGUSLModule;
    Recovery:string;
    Index,LineCount:integer;
begin

 fSource:=aSource;
 fParseError:='';
 fParseDiagnostics.Clear;
 LineCount:=1;
 for Index:=1 to length(fSource) do begin
  if fSource[Index]=#10 then begin
   inc(LineCount);
  end;
 end;
 SetLength(fLines,LineCount);
 fLines[0]:=1;
 LineCount:=1;
 for Index:=1 to length(fSource) do begin
  if fSource[Index]=#10 then begin
   fLines[LineCount]:=Index+1;
   inc(LineCount);
  end;
 end;

 Arena:=TGUSLArena.Create;
 try
  fTokens:=nil;
  try
   fTokens:=GUSLTokenize(fSource);
   Parsed:=GUSLParse(fSource,'',Arena,fParseDiagnostics);
   IndexModule(Parsed);
   if fParseDiagnostics.Count>0 then begin
    fParseError:=fParseDiagnostics[0].MessageText;
    fErrorPosition:=fParseDiagnostics[0].Position;
   end;
  except
   on Error:EGUSLError do begin
    fParseError:=Error.Message;
    fParseDiagnostics.Add(Error);
    fErrorPosition:=Error.Position;
   end;
  end;

  // An unfinished member access is common on the first opening of a buffer.
  // Keep the live tokens for lookup and the original diagnostic for the editor.
  if fParseError<>'' then begin
   Recovery:=fSource;
   for Index:=0 to length(fTokens)-2 do begin
    if (fTokens[Index].Kind=TGUSLTokenKind.Dot) and (fTokens[Index+1].Kind<>TGUSLTokenKind.Identifier) then begin
     Recovery[TokenOffset(Index)]:=' ';
    end;
   end;
   if Recovery<>fSource then begin
    try
     Parsed:=GUSLParse(Recovery,'',Arena);
     IndexModule(Parsed);
    except
     on EGUSLError do begin
      // Retain declarations from the last successful parse during other incomplete edits.
     end;
    end;
   end;
  end;
 finally
  FreeAndNil(Arena);
 end;

end;

end.
