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

library libgusl;
{$i GUSL.inc}
{$libprefix ''}

uses {$if defined(fpc) and defined(unix)}cthreads,{$endif}
     SysUtils,
     GUSL.Types,
     GUSL.ShaderLanguage.Types,
     GUSL.ShaderLanguage,
     GUSL.Compiler.Driver;

const StatusOK=0;
      StatusCompileError=1;
      StatusInvalidArgument=2;
      StatusInternalError=3;
      FlagOptimizeAST=$01;
      FlagOptimizeSPIRV=$02;
      FlagOptimizeSSA=$04;
      FlagGLSLCompatibility=$08;
      FlagMSLArgumentBuffers=$10;
      FlagStripDebugNames=$20;
      FlagParamsAsPushConstants=$40;
      FlagCodegenSSA=$80;
      AllFlags=$ff;

type { TGUSLCCompiler }

     TGUSLCCompiler=class
      private
       fCompiler:TGUSLCompiler;
       fModules:TGUSLLibrary;
       fBytes:TGUSLUInt8DynamicArray;
       fMessage:TGUSLUTF8String;
       fModule:TGUSLUTF8String;
       fLine:TGUSLInt32;
       fColumn:TGUSLInt32;
      public
       constructor Create;
       destructor Destroy; override;
     end;

     PGUSLLength=^TGUSLPtrUInt;
     PGUSLLocation=^TGUSLInt32;
     PGUSLCString=^PAnsiChar;

     { TGUSLCParamInfo }

     TGUSLCParamInfo=record
      Defaults:TGUSLParamDefaults;
      Minimum:TGUSLDouble;
      Maximum:TGUSLDouble;
      Name:PAnsiChar;
      TypeName:PAnsiChar;
      GLSLBlockName:PAnsiChar;
      Components:TGUSLInt32;
      HasDefault:TGUSLInt32;
      HasRange:TGUSLInt32;
      Color:TGUSLInt32;
      DescriptorSet:TGUSLInt32;
      Binding:TGUSLInt32;
      BufferIndex:TGUSLInt32;
      ArgumentBufferIndex:TGUSLInt32;
      ArgumentID:TGUSLInt32;
      Offset:TGUSLInt32;
      BlockSize:TGUSLInt32;
     end;
     PGUSLCParamInfo=^TGUSLCParamInfo;

{ TGUSLCCompiler }

constructor TGUSLCCompiler.Create;
begin
 inherited Create;
 fCompiler:=TGUSLCompiler.Create;
 fModules:=TGUSLLibrary.Create;
 fCompiler.ModuleSource:=fModules.Resolve;
end;

destructor TGUSLCCompiler.Destroy;
begin
 FreeAndNil(fCompiler);
 FreeAndNil(fModules);
 inherited Destroy;
end;

// C target numbers are part of the ABI and independent of Pascal enumeration order.
function DecodeTarget(const aValue:TGUSLUInt32;out aTarget:TGUSLTarget):boolean;
begin
 result:=true;
 case aValue of
  0:begin
   aTarget:=TGUSLTarget.SPIRV;
  end;
  1:begin
   aTarget:=TGUSLTarget.Metal;
  end;
  2:begin
   aTarget:=TGUSLTarget.GLSL;
  end;
  else begin
   result:=false;
  end;
 end;
end;

// Source spans need no terminator. The lexer uses signed 32-bit offsets and NUL as EOF.
function ReadSpan(const aData:PAnsiChar;const aLength:TGUSLPtrUInt;out aText:TGUSLUTF8String):boolean;
begin
 result:=((aLength=0) or assigned(aData)) and (aLength<TGUSLPtrUInt(high(TGUSLInt32)));
 if result then begin
  SetString(aText,aData,aLength);
  result:=pos(#0,aText)=0;
 end;
end;

function GUSLCVersion:PAnsiChar; cdecl;
begin
 result:=PAnsiChar(GUSLVersion);
end;

function GUSLCCreate:TGUSLCCompiler; cdecl;
begin
 try
  result:=TGUSLCCompiler.Create;
 except
  result:=nil;
 end;
end;

procedure GUSLCDestroy(aContext:TGUSLCCompiler); cdecl;
begin
 aContext.Free;
end;

function GUSLCSetFlags(aContext:TGUSLCCompiler;aFlags:TGUSLUInt32):TGUSLInt32; cdecl;
begin
 result:=StatusInvalidArgument;
 if (not assigned(aContext)) or ((aFlags and not TGUSLUInt32(AllFlags))<>0) then begin
  exit;
 end;
 aContext.fCompiler.OptimizeAST:=(aFlags and FlagOptimizeAST)<>0;
 aContext.fCompiler.OptimizeSPIRV:=(aFlags and FlagOptimizeSPIRV)<>0;
 aContext.fCompiler.OptimizeSPIRVSSA:=(aFlags and FlagOptimizeSSA)<>0;
 if (aFlags and FlagCodegenSSA)<>0 then begin
  aContext.fCompiler.CodegenPath:=TGUSLCodegenPath.SSA;
 end else begin
  aContext.fCompiler.CodegenPath:=TGUSLCodegenPath.Direct;
 end;
 aContext.fCompiler.GLSLCompatibility:=(aFlags and FlagGLSLCompatibility)<>0;
 aContext.fCompiler.MSLArgumentBuffers:=(aFlags and FlagMSLArgumentBuffers)<>0;
 aContext.fCompiler.ParamsAsPushConstants:=(aFlags and FlagParamsAsPushConstants)<>0;
 aContext.fCompiler.DebugNames:=(aFlags and FlagStripDebugNames)=0;
 result:=StatusOK;
end;

// The budget applies to the combined explicit push fields and editable controls.
function GUSLCSetAutoParamPushLimit(aContext:TGUSLCCompiler;aBytes:TGUSLUInt32):TGUSLInt32; cdecl;
begin
 if assigned(aContext) then begin
  aContext.fCompiler.AutoParamPushLimit:=aBytes;
  result:=StatusOK;
 end else begin
  result:=StatusInvalidArgument;
 end;
end;

function GUSLCSetVersion(aContext:TGUSLCCompiler;aTarget,aVersion:TGUSLUInt32):TGUSLInt32; cdecl;
var Target:TGUSLTarget;
begin
 result:=StatusInvalidArgument;
 if assigned(aContext) and DecodeTarget(aTarget,Target) then begin
  if GUSLSetTargetVersion(aContext.fCompiler,Target,aVersion) then begin
   result:=StatusOK;
  end;
 end;
end;

function GUSLCEnableCapability(aContext:TGUSLCCompiler;aName:PAnsiChar):TGUSLInt32; cdecl;
begin
 result:=StatusInvalidArgument;
 if assigned(aContext) and assigned(aName) then begin
  try
   if GUSLEnableCapability(aContext.fCompiler,TGUSLUTF8String(aName)) then begin
    result:=StatusOK;
   end;
  except
   result:=StatusInternalError;
  end;
 end;
end;

function GUSLCAddModule(aContext:TGUSLCCompiler;aName,aData:PAnsiChar;aLength:TGUSLPtrUInt):TGUSLInt32; cdecl;
var Source:TGUSLUTF8String;
begin
 result:=StatusInvalidArgument;
 if ((not assigned(aContext)) or not assigned(aName)) or (aName^=#0) then begin
  exit;
 end;
 try
  if ReadSpan(aData,aLength,Source) then begin
   aContext.fModules.Add(TGUSLUTF8String(aName),Source);
   result:=StatusOK;
  end;
 except
  result:=StatusInternalError;
 end;
end;

function GUSLCCompile(aContext:TGUSLCCompiler;aTarget:TGUSLUInt32;aData:PAnsiChar;aLength:TGUSLPtrUInt):TGUSLInt32; cdecl;
var Source:TGUSLUTF8String;
    Target:TGUSLTarget;
begin

 result:=StatusInvalidArgument;
 if not assigned(aContext) then begin
  exit;
 end;

 // Every call starts a new result lifetime, including argument and compilation failures.
 aContext.fBytes:=nil;
 aContext.fMessage:='';
 aContext.fModule:='';
 aContext.fLine:=0;
 aContext.fColumn:=0;
 try
  if not DecodeTarget(aTarget,Target) then begin
   aContext.fMessage:='Unknown target';
   exit;
  end;
  if not ReadSpan(aData,aLength,Source) then begin
   aContext.fMessage:='Invalid source span';
   exit;
  end;

  // Copy the target bytes or the source diagnostic while the compiler owns its result.
  if aContext.fCompiler.Compile(Source,Target) then begin
   aContext.fBytes:=GUSLCompiledBytes(aContext.fCompiler,Target);
   result:=StatusOK;
  end else begin
   aContext.fMessage:=aContext.fCompiler.ErrorMessage;
   aContext.fModule:=aContext.fCompiler.ErrorModule;
   aContext.fLine:=aContext.fCompiler.ErrorLine;
   aContext.fColumn:=aContext.fCompiler.ErrorColumn;
   result:=StatusCompileError;
  end;
 except
  // The C caller receives a status even if allocating a diagnostic would also fail.
  result:=StatusInternalError;
 end;

end;

function GUSLCOutput(aContext:TGUSLCCompiler;aLength:PGUSLLength):pointer; cdecl;
begin
 result:=nil;
 if assigned(aLength) then begin
  aLength^:=0;
 end;
 if assigned(aContext) and (length(aContext.fBytes)>0) then begin
  result:=@aContext.fBytes[0];
  if assigned(aLength) then begin
   aLength^:=length(aContext.fBytes);
  end;
 end;
end;

function GUSLCParamCount(aContext:TGUSLCCompiler):TGUSLPtrUInt; cdecl;
begin
 result:=0;
 if assigned(aContext) and (length(aContext.fBytes)>0) then begin
  result:=length(aContext.fCompiler.Reflection.Params);
 end;
end;

function GUSLCGetParam(aContext:TGUSLCCompiler;aIndex:TGUSLPtrUInt;aInfo:PGUSLCParamInfo):TGUSLInt32; cdecl;
var Reflection:TGUSLReflection;
    Param:PGUSLParamInfo;
    Binding:PGUSLBindingInfo;
begin
 result:=StatusInvalidArgument;
 if not assigned(aInfo) then begin
  exit;
 end;
 FillChar(aInfo^,SizeOf(aInfo^),#0);
 if aIndex>=GUSLCParamCount(aContext) then begin
  exit;
 end;

 // The strings belong to the same result as the output bytes.
 Reflection:=aContext.fCompiler.Reflection;
 Param:=@Reflection.Params[aIndex];
 aInfo^.Defaults:=Param^.Defaults;
 aInfo^.Minimum:=Param^.Minimum;
 aInfo^.Maximum:=Param^.Maximum;
 aInfo^.Name:=PAnsiChar(Param^.Name);
 aInfo^.TypeName:=PAnsiChar(Param^.TypeName);
 aInfo^.Components:=Param^.Components;
 aInfo^.HasDefault:=ord(Param^.HasDefault);
 aInfo^.HasRange:=ord(Param^.HasRange);
 aInfo^.Color:=ord(Param^.Color);
 aInfo^.Offset:=Param^.Offset;
 if Param^.PushConstantIndex>=0 then begin
  aInfo^.DescriptorSet:=-1;
  aInfo^.Binding:=-1;
  aInfo^.BufferIndex:=Reflection.MSLPushBufferIndex;
  aInfo^.ArgumentBufferIndex:=-1;
  aInfo^.ArgumentID:=-1;
  aInfo^.BlockSize:=Reflection.PushConstantSize;
  aInfo^.GLSLBlockName:=PAnsiChar(Reflection.PushConstants[Param^.PushConstantIndex].GLSLName);
 end else begin
  Binding:=@Reflection.Bindings[Param^.BindingIndex];
  aInfo^.DescriptorSet:=Binding^.DescriptorSet;
  aInfo^.Binding:=Binding^.Binding;
  aInfo^.BufferIndex:=Binding^.BufferIndex;
  aInfo^.ArgumentBufferIndex:=Binding^.ArgumentBufferIndex;
  aInfo^.ArgumentID:=Binding^.ArgumentID;
  aInfo^.BlockSize:=Binding^.Block.Size;
  aInfo^.GLSLBlockName:=PAnsiChar(Binding^.GLSLBlockName);
 end;
 result:=StatusOK;
end;

function GUSLCError(aContext:TGUSLCCompiler;aModule:PGUSLCString;aLine,aColumn:PGUSLLocation):PAnsiChar; cdecl;
begin
 result:=nil;
 if assigned(aModule) then begin
  aModule^:=nil;
 end;
 if assigned(aLine) then begin
  aLine^:=0;
 end;
 if assigned(aColumn) then begin
  aColumn^:=0;
 end;
 if assigned(aContext) and (aContext.fMessage<>'') then begin
  result:=PAnsiChar(aContext.fMessage);
  if assigned(aModule) and (aContext.fModule<>'') then begin
   aModule^:=PAnsiChar(aContext.fModule);
  end;
  if assigned(aLine) then begin
   aLine^:=aContext.fLine;
  end;
  if assigned(aColumn) then begin
   aColumn^:=aContext.fColumn;
  end;
 end;
end;

exports
 GUSLCVersion name 'gusl_version',
 GUSLCCreate name 'gusl_compiler_create',
 GUSLCDestroy name 'gusl_compiler_destroy',
 GUSLCSetFlags name 'gusl_set_flags',
 GUSLCSetAutoParamPushLimit name 'gusl_set_auto_param_push_limit',
 GUSLCSetVersion name 'gusl_set_target_version',
 GUSLCEnableCapability name 'gusl_enable_capability',
 GUSLCAddModule name 'gusl_add_module',
 GUSLCCompile name 'gusl_compile',
 GUSLCOutput name 'gusl_output',
 GUSLCParamCount name 'gusl_param_count',
 GUSLCGetParam name 'gusl_get_param',
 GUSLCError name 'gusl_error';

begin
 IsMultiThread:=true;
end.
