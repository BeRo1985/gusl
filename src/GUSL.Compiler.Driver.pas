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

unit GUSL.Compiler.Driver;
{$i GUSL.inc}

// Target options and output representation shared by the standalone compiler and the C interface.

interface

uses GUSL.Types,
     GUSL.ShaderLanguage.Types,
     GUSL.ShaderLanguage;

// Selects a SPIR-V version such as 13 or a desktop GLSL version such as 460.
function GUSLSetTargetVersion(const aCompiler:TGUSLCompiler;const aTarget:TGUSLTarget;const aVersion:TGUSLUInt32):boolean;

// Enables a device capability by its public compiler name.
function GUSLEnableCapability(const aCompiler:TGUSLCompiler;const aName:TGUSLUTF8String):boolean;

// Compiled SPIR-V as little-endian bytes or generated text as UTF-8 bytes.
function GUSLCompiledBytes(const aCompiler:TGUSLCompiler;const aTarget:TGUSLTarget):TGUSLUInt8DynamicArray;

implementation

uses SysUtils;

function GUSLSetTargetVersion(const aCompiler:TGUSLCompiler;const aTarget:TGUSLTarget;const aVersion:TGUSLUInt32):boolean;
var GLSLVersion:TGUSLGLSLVersion;
    SPIRVVersion:TGUSLSPIRVVersion;
begin
 result:=false;
 case aTarget of
  TGUSLTarget.SPIRV:begin
   for SPIRVVersion:=low(SPIRVVersion) to high(SPIRVVersion) do begin
    if TGUSLUInt32(GUSLSPIRVVersions[SPIRVVersion])=aVersion then begin
     aCompiler.Version:=SPIRVVersion;
     result:=true;
     exit;
    end;
   end;
  end;
  TGUSLTarget.GLSL:begin
   for GLSLVersion:=low(TGUSLGLSLVersion) to high(TGUSLGLSLVersion) do begin
    if TGUSLUInt32(GUSLGLSLVersions[GLSLVersion])=aVersion then begin
     aCompiler.GLSLVersion:=GLSLVersion;
     result:=true;
     exit;
    end;
   end;
  end;
  else begin
  end;
 end;
end;

function GUSLEnableCapability(const aCompiler:TGUSLCompiler;const aName:TGUSLUTF8String):boolean;
var Capability:TGUSLCapability;
begin
 result:=aCompiler.EnableSPIRVCapability(aName);
 for Capability:=low(TGUSLCapability) to high(TGUSLCapability) do begin
  if SameText(aName,GUSLCapabilityText(Capability)) then begin
   aCompiler.Capabilities:=aCompiler.Capabilities+[Capability];
   result:=true;
   exit;
  end;
 end;
end;

function GUSLCompiledBytes(const aCompiler:TGUSLCompiler;const aTarget:TGUSLTarget):TGUSLUInt8DynamicArray;
var SourceText:TGUSLUTF8String;
begin
 if aTarget=TGUSLTarget.SPIRV then begin
  result:=GUSLWordsToBytes(aCompiler.Words);
 end else begin
  if aTarget=TGUSLTarget.Metal then begin
   SourceText:=aCompiler.MSL;
  end else begin
   SourceText:=aCompiler.GLSL;
  end;
  result:=nil;
  SetLength(result,length(SourceText));
  if length(SourceText)>0 then begin
   Move(SourceText[1],result[0],length(SourceText));
  end;
 end;
end;

end.
