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

program highlighting;
{$ifdef fpc}
 {$mode delphi}
{$endif}

uses SysUtils,
     Classes,
     GUSL.SyntaxHighlighting;

var Seen:TStringList;

procedure CheckGroup(const aWords:array of TGUSLSyntaxHighlightingWord;const aCount:integer;
                     const aExpected:array of TGUSLSyntaxHighlightingWord);
var Name:TGUSLSyntaxHighlightingWord;
    Member:TGUSLSyntaxHighlightingWord;
    Found:boolean;
begin

 if length(aWords)<>aCount then begin
  raise Exception.Create('Invalid word count');
 end;
 for Name in aWords do begin
  if (Name='') or (Seen.IndexOf(string(Name))>=0) then begin
   raise Exception.Create('Empty or repeated word: '+string(Name));
  end;
  Seen.Add(string(Name));
 end;

 // An editor assigns exactly one token class to each of these spellings.
 for Name in aExpected do begin
  Found:=false;
  for Member in aWords do begin
   if Member=Name then begin
    Found:=true;
    break;
   end;
  end;
  if not Found then begin
   raise Exception.Create('Missing from its word group: '+string(Name));
  end;
 end;

end;

procedure CheckOmitted(const aWords:array of TGUSLSyntaxHighlightingWord);
var Name:TGUSLSyntaxHighlightingWord;
begin
 for Name in aWords do begin
  if Seen.IndexOf(string(Name))>=0 then begin
   raise Exception.Create('Unexpected highlighted word: '+string(Name));
  end;
 end;
end;

begin
 Seen:=TStringList.Create;
 try
  Seen.CaseSensitive:=true;
  Seen.Sorted:=true;
  CheckGroup(GUSLSyntaxHighlightingKeywords,GUSLSyntaxHighlightingKeywordCount,
             ['true','false','anyHit','maxPrimitives','demote','spirv_instruction','rgba32ui','row_major']);
  CheckGroup(GUSLSyntaxHighlightingTypes,GUSLSyntaxHighlightingTypeCount,
             ['dmat4x2','mat2x2','texture2DMSArray','sampler2DShadow','atomic_uint','ray','rayQuery','gl_MaterialParameters']);
  CheckGroup(GUSLSyntaxHighlightingFunctions,GUSLSyntaxHighlightingFunctionCount,
             ['sample','rayQueryFlags','emitMeshTasks','imageAtomicCompSwap','shadow2DProjLod','atomicCounterIncrement']);
  CheckGroup(GUSLSyntaxHighlightingVariables,GUSLSyntaxHighlightingVariableCount,
             ['layer','globalID','meshClipDistance','objectRayDirection','gl_ModelViewMatrixInverse','gl_FragColor']);
  CheckGroup(GUSLSyntaxHighlightingConstants,GUSLSyntaxHighlightingConstantCount,
             ['rayFlagsNone','hitGenerated','hitKindBackFacingTriangle']);
  CheckOmitted(['align','binding','component','index','location','offset','points','lines','triangles','load','store',
                'xfb_buffer','xfb_offset','xfb_stride','T','globalId','samplER','samplerShadow','textureCubeProj','uimage2DShadow']);
 finally
  FreeAndNil(Seen);
 end;
 writeln('Syntax highlighting: standalone word lists passed');
end.
