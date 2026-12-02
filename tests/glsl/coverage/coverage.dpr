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

program coverage;
{$i GUSL.inc}

uses SysUtils,Classes,GUSL.Types,GUSL.ShaderLanguage.Types,GUSL.ShaderLanguage;

// The manifest contains one complete GUSL shader per line with its target and output filename.
procedure CompileCases(const aManifest,aDirectory:string);
var Compiler:TGUSLCompiler;
    Manifest:text;
    Line,Name,Profile:TGUSLUTF8String;
    Separator:TGUSLPtrInt;
    Target:TGUSLTarget;
    Stream:TFileStream;
begin

 Compiler:=TGUSLCompiler.Create;
 try
  Compiler.GLSLVersion:=TGUSLGLSLVersion.GLSL460;
  Compiler.Capabilities:=[low(TGUSLCapability)..high(TGUSLCapability)];

  AssignFile(Manifest,aManifest);
  reset(Manifest);
  try
   while not eof(Manifest) do begin
    readln(Manifest,Line);

    // Select the profile before checking the source of this stage.
    Separator:=pos(#9,Line);
    Profile:=copy(Line,1,Separator-1);
    delete(Line,1,Separator);
    Separator:=pos(#9,Line);
    Name:=copy(Line,1,Separator-1);
    delete(Line,1,Separator);
    Compiler.GLSLCompatibility:=Profile='compatibility';
    if Profile='vulkan' then begin
     Target:=TGUSLTarget.SPIRV;
    end else begin
     Target:=TGUSLTarget.GLSL;
    end;

    if not Compiler.Compile(Line,Target) then begin
     raise Exception.CreateFmt('%s:%d:%d %s%s%s',[Name,Compiler.ErrorLine,Compiler.ErrorColumn,
                                                   Compiler.ErrorMessage,LineEnding,Line]);
    end;

    // The runner passes each result to the corresponding external validator.
    Stream:=TFileStream.Create(IncludeTrailingPathDelimiter(aDirectory)+Name,fmCreate);
    try
     if Target=TGUSLTarget.SPIRV then begin
      Stream.WriteBuffer(Compiler.Words[0],length(Compiler.Words)*SizeOf(TGUSLUInt32));
     end else begin
      Stream.WriteBuffer(Compiler.GLSL[1],length(Compiler.GLSL));
     end;
    finally
     Stream.Free;
    end;
   end;
  finally
   CloseFile(Manifest);
  end;
 finally
  Compiler.Free;
 end;

end;

begin
 CompileCases(ParamStr(1),ParamStr(2));
end.
