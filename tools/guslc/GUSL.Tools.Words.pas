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

unit GUSL.Tools.Words;
{$i GUSL.inc}

// The Pascal word lists for editors, drawn from the same vocabulary and symbol tables as a compilation.

interface

uses Classes;

// Writes the standalone Pascal unit as UTF-8 with LF line endings.
procedure GUSLWriteSyntaxHighlighting(const aStream:TStream);

implementation

uses SysUtils,
     GUSL.Types,
     GUSL.ShaderLanguage.Types,
     GUSL.ShaderLanguage.Syntax,
     GUSL.ShaderLanguage.Lexer,
     GUSL.ShaderLanguage.Checker,
     GUSL.ShaderLanguage.RayTracing,
     GUSL.ShaderLanguage.Words;

type TGUSLWordGroup=(Keyword,Type_,Function_,Variable_,Constant_);
     TGUSLWordLists=array[TGUSLWordGroup] of TStringList;

const GroupNames:array[TGUSLWordGroup] of shortstring=('Keyword','Type','Function','Variable','Constant');
      GroupDescriptions:array[TGUSLWordGroup] of shortstring=
       (
        'Reserved words, qualifiers, stages and execution modes.',
        'Built-in type names, grouped by family.',
        'Built-in functions, including profile-specific overloads.',
        'Stage variables and built-in GLSL state.',
        'Named ray flags, hit kinds and intersection types.'
       );

// Sorting by code unit gives the same order on every host and in every locale.
function CompareWords(aList:TStringList;aLeft,aRight:integer):integer;
var Left,Right:string;
    Index:TGUSLInt32;
begin
 Left:=aList[aLeft];
 Right:=aList[aRight];
 for Index:=1 to length(Left) do begin
  if Index>length(Right) then begin
   break;
  end;
  result:=ord(Left[Index])-ord(Right[Index]);
  if result<>0 then begin
   exit;
  end;
 end;
 result:=length(Left)-length(Right);
end;

procedure AddWords(const aList:TStrings;const aWords:array of shortstring);
var Index:TGUSLInt32;
begin
 for Index:=0 to length(aWords)-1 do begin
  if aWords[Index]<>'' then begin
   aList.Add(string(aWords[Index]));
  end;
 end;
end;

// Types stay grouped by family. Only resource spellings accepted by the parser are exported.
procedure CollectTypes(const aTypes:TStrings);
const Families:array[0..3] of shortstring=('sampler','texture','image','subpassInput');
      NamedBases=[low(TGUSLBase)..high(TGUSLBase)]-[TGUSLBase.Struct,TGUSLBase.Generic,TGUSLBase.BufferReference];
var Base:TGUSLBase;
    Size,Rows,Columns:TGUSLInt32;
    Shape:TGUSLTextureShape;
    Texture,Parsed:TGUSLTextureType;
    Shadow:boolean;
    Family:shortstring;
    ParsedFamily,Name:TGUSLUTF8String;

 procedure AddType(const aType:TGUSLType);
 var Spelling:TGUSLUTF8String;
     ParsedType:TGUSLType;
 begin
  Spelling:=aType.Name;
  if TGUSLType.Parse(Spelling,ParsedType) and aType.Equals(ParsedType) then begin
   aTypes.Add(string(Spelling));
   if aType.Matrix and (aType.Rows=aType.Size) then begin
    Spelling:=Spelling+'x'+IntToStr(aType.Rows);
    if TGUSLType.Parse(Spelling,ParsedType) and aType.Equals(ParsedType) then begin
     aTypes.Add(string(Spelling));
    end;
   end;
  end;
 end;

begin

 // A printed spelling must parse back to the same scalar, vector or matrix type.
 for Base in NamedBases do begin
  AddType(TGUSLType.Make(Base));
 end;
 for Base in NamedBases do begin
  for Size:=2 to 4 do begin
   AddType(TGUSLType.Make(Base,Size));
  end;
 end;
 for Base in NamedBases do begin
  for Columns:=2 to 4 do begin
   for Rows:=2 to 4 do begin
    AddType(TGUSLType.MakeMatrix(Base,Rows,Columns));
   end;
  end;
 end;

 // The resource parser checks depth comparisons, attachment shapes and integer texel types.
 aTypes.Add(WordRay);
 AddWords(aTypes,GUSLResourceTypeWords);
 for Family in Families do begin
  for Base in NamedBases do begin
   Texture.Base:=Base;
   for Shadow:=false to true do begin
    Texture.Shadow:=Shadow;
    for Shape:=low(TGUSLTextureShape) to high(TGUSLTextureShape) do begin
     Texture.Shape:=Shape;
     if Texture.IsAttachment<>(Family='subpassInput') then begin
      continue;
     end;
     Name:=Texture.TypeName(Family);
     if (TGUSLTextureType.Parse(Name,ParsedFamily,Parsed) and (ParsedFamily=Family)) and
        (((Parsed.Base=Base) and (Parsed.Shadow=Shadow)) and (Parsed.Shape=Shape)) then begin
      aTypes.Add(string(Name));
     end;
    end;
   end;
  end;
 end;

end;

// Overloads share one spelling. Storage images also expose the atomic operation family.
procedure CollectFunctions(const aFunctions:TStrings);
var Index:TGUSLInt32;
    Builtin:TGUSLBuiltin;
    Comparison:TGUSLBinaryOperator;
    RayOperation:TGUSLRayOperation;
    Sampler:TGUSLCompatibilitySampler;
    Suffix:TGUSLSamplingSuffix;
    Name:TGUSLUTF8String;
begin

 for Index:=0 to GUSLBuiltinCount-1 do begin
  Builtin:=GUSLBuiltinAt(Index);
  aFunctions.Add(string(Builtin.Name));
  if Builtin.Code in [TGUSLBuiltinCode.AtomicAdd..TGUSLBuiltinCode.AtomicCompareExchange,
                      TGUSLBuiltinCode.AtomicLoad,TGUSLBuiltinCode.AtomicStore] then begin
   aFunctions.Add('imageA'+copy(string(Builtin.Name),2,MaxInt));
  end;
 end;
 for Comparison:=low(GUSLComparisonNames) to high(GUSLComparisonNames) do begin
  aFunctions.Add(string(GUSLComparisonNames[Comparison]));
 end;
 for RayOperation:=low(TGUSLRayOperation) to high(TGUSLRayOperation) do begin
  aFunctions.Add(string(GUSLRayOperations[RayOperation].Name));
 end;

 // These calls have operand rules beyond an ordinary builtin signature.
 AddWords(aFunctions,GUSLSamplingNames);
 AddWords(aFunctions,GUSLImageNames);
 AddWords(aFunctions,GUSLInterpolationFunctions);
 AddWords(aFunctions,GUSLGroupVoteNames);
 AddWords(aFunctions,GUSLNoiseNames);
 for Index:=0 to length(GUSLCounterOperations)-1 do begin
  aFunctions.Add(string(GUSLCounterOperations[Index].Name));
 end;

 // The GLSL compatibility profile supplies these additional overloads.
 aFunctions.Add(WordFTransform);
 for Sampler in GUSLCompatibilitySamplers do begin
  for Suffix:=low(TGUSLSamplingSuffix) to high(TGUSLSamplingSuffix) do begin
   Name:=GUSLCompatibilityTextureName(Sampler,Suffix);
   if Name<>'' then begin
    aFunctions.Add(string(Name));
   end;
  end;
 end;

end;

procedure CollectWords(const aLists:TGUSLWordLists);
var Index:TGUSLInt32;
    Builtin:TGUSLBuiltinVariable;
    Keywords,Variables:TStringList;
begin

 Keywords:=aLists[TGUSLWordGroup.Keyword];
 for Index:=0 to length(GUSLKeywords)-1 do begin
  Keywords.Add(string(GUSLKeywords[Index].Text));
 end;
 AddWords(Keywords,GUSLContextKeywords);
 AddWords(Keywords,GUSLStageNames);
 AddWords(Keywords,GUSLBlockLayoutNames);
 AddWords(Keywords,GUSLMemoryQualifierNames);
 AddWords(Keywords,GUSLImageFormatNames);
 AddWords(Keywords,GUSLInterlockNames);
 AddWords(Keywords,GUSLFragmentDepthNames);

 CollectTypes(aLists[TGUSLWordGroup.Type_]);
 CollectFunctions(aLists[TGUSLWordGroup.Function_]);

 // The stage-independent editor vocabulary includes every stage and the desktop GLSL profile.
 Variables:=aLists[TGUSLWordGroup.Variable_];
 for Builtin:=low(TGUSLBuiltinVariable) to high(TGUSLBuiltinVariable) do begin
  Variables.Add(string(GUSLBuiltinVariableName(Builtin)));
 end;
 AddWords(Variables,GUSLStageVariableNames);
 Variables.Add(WordGLPosition);
 GUSLCollectGLSLStateNames(Variables,aLists[TGUSLWordGroup.Type_]);
 for Index:=0 to length(GUSLRayConstants)-1 do begin
  aLists[TGUSLWordGroup.Constant_].Add(string(GUSLRayConstants[Index].Name));
 end;

end;

// One category per word. Statement keywords precede calls (demote), resource types precede compatibility calls.
procedure RemoveDuplicates(const aLists:TGUSLWordLists);
var Seen,Words:TStringList;
    Group:TGUSLWordGroup;
    Index:TGUSLInt32;
begin
 Seen:=TStringList.Create;
 try
  Seen.CaseSensitive:=true;
  Seen.Sorted:=true;
  for Group:=low(TGUSLWordGroup) to high(TGUSLWordGroup) do begin
   Words:=aLists[Group];
   Index:=0;
   while Index<Words.Count do begin
    if Seen.IndexOf(Words[Index])>=0 then begin
     Words.Delete(Index);
    end else begin
     Seen.Add(Words[Index]);
     inc(Index);
    end;
   end;
   if Group<>TGUSLWordGroup.Type_ then begin
    Words.CustomSort(CompareWords);
   end;
  end;
 finally
  FreeAndNil(Seen);
 end;
end;

procedure GUSLWriteSyntaxHighlighting(const aStream:TStream);
const Header:TGUSLUTF8String=
       '(******************************************************************************'#10+
       ' *                                    GUSL                                    *'#10+
       ' ******************************************************************************'#10+
       ' *                         Version see GUSL.Version.inc                       *'#10+
       ' ******************************************************************************'#10+
       ' *                                zlib license                                *'#10+
       ' *============================================================================*'#10+
       ' *                                                                            *'#10+
       ' * Copyright (C) 2026-2026, Benjamin Rosseaux (benjamin@rosseaux.com)         *'#10+
       ' *                                                                            *'#10+
       ' * This software is provided ''as-is'', without any express or implied          *'#10+
       ' * warranty. In no event will the authors be held liable for any damages      *'#10+
       ' * arising from the use of this software.                                     *'#10+
       ' *                                                                            *'#10+
       ' * Permission is granted to anyone to use this software for any purpose,      *'#10+
       ' * including commercial applications, and to alter it and redistribute it     *'#10+
       ' * freely, subject to the following restrictions:                             *'#10+
       ' *                                                                            *'#10+
       ' * 1. The origin of this software must not be misrepresented; you must not    *'#10+
       ' *    claim that you wrote the original software. If you use this software    *'#10+
       ' *    in a product, an acknowledgement in the product documentation would be  *'#10+
       ' *    appreciated but is not required.                                        *'#10+
       ' * 2. Altered source versions must be plainly marked as such, and must not be *'#10+
       ' *    misrepresented as being the original software.                          *'#10+
       ' * 3. This notice may not be removed or altered from any source distribution. *'#10+
       ' *                                                                            *'#10+
       ' *****************************************************************************)'#10;
var Lists:TGUSLWordLists;
    Group:TGUSLWordGroup;
    Index:TGUSLInt32;
    Name,Entry:TGUSLUTF8String;

 procedure Line(const aText:TGUSLUTF8String);
 var Bytes:TGUSLUTF8String;
 begin
  Bytes:=aText+#10;
  aStream.WriteBuffer(Bytes[1],length(Bytes));
 end;

begin

 Lists:=default(TGUSLWordLists);
 try
  for Group:=low(TGUSLWordGroup) to high(TGUSLWordGroup) do begin
   Lists[Group]:=TStringList.Create;
  end;
  CollectWords(Lists);
  RemoveDuplicates(Lists);

  // The result compiles on its own with either Pascal compiler.
  Line(Header);
  Line('unit GUSL.SyntaxHighlighting;');
  Line('{$ifdef fpc}');
  Line(' {$mode delphi}');
  Line('{$endif}');
  Line('');
  Line('// Generated by guslc --dump-words=pascal. Identifiers are case-sensitive.');
  Line('');
  Line('interface');
  Line('');
  Line('type // One source spelling in UTF-8.');
  Line('     TGUSLSyntaxHighlightingWord=UTF8String;');
  Line('');
  for Group:=low(TGUSLWordGroup) to high(TGUSLWordGroup) do begin
   Name:='GUSLSyntaxHighlighting'+GroupNames[Group];
   Line('// '+TGUSLUTF8String(GroupDescriptions[Group]));
   Line('const '+Name+'Count='+IntToStr(Lists[Group].Count)+';');
   Line('      '+Name+'s:array[0..'+Name+'Count-1] of TGUSLSyntaxHighlightingWord=');
   Line('       (');
   for Index:=0 to Lists[Group].Count-1 do begin
    Entry:='        '+#39+TGUSLUTF8String(Lists[Group][Index])+#39;
    if Index<Lists[Group].Count-1 then begin
     Entry:=Entry+',';
    end;
    Line(Entry);
   end;
   Line('       );');
   Line('');
  end;
  Line('implementation');
  Line('');
  Line('end.');
 finally
  for Group:=low(TGUSLWordGroup) to high(TGUSLWordGroup) do begin
   FreeAndNil(Lists[Group]);
  end;
 end;

end;

end.
