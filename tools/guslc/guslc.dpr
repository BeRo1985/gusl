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

program guslc;
{$i GUSL.inc}
{$ifdef mswindows}
 {$apptype console}
{$endif}

uses SysUtils,
     Classes,
     GUSL.Types,
     GUSL.ShaderLanguage.Types,
     GUSL.ShaderLanguage.Lexer,
     GUSL.ShaderLanguage,
     GUSL.Compiler.Driver,
     GUSL.Tools.Words;

type { TGUSLFileModules }

     TGUSLFileModules=class
      private
       fPaths:TStringList;
      public
       constructor Create;
       destructor Destroy; override;
       function FindFile(const aName:TGUSLUTF8String):string;
       function Resolve(const aName:TGUSLUTF8String;out aSource:TGUSLUTF8String):boolean;
     end;

// A dash selects standard input. Handle streams leave the standard handles open.
function ReadSource(const aFileName:string):TGUSLUTF8String;
const BufferSize=16384;
var Stream:TStream;
    Contents:TMemoryStream;
    Buffer:array[0..BufferSize-1] of TGUSLUInt8;
    Count:TGUSLInt32;
begin

 if aFileName='-' then begin
  Stream:=THandleStream.Create(TTextRec(Input).Handle);
 end else begin
  Stream:=TFileStream.Create(aFileName,fmOpenRead or fmShareDenyWrite);
 end;
 try
  Contents:=TMemoryStream.Create;
  try
   repeat
    Count:=Stream.Read(Buffer,SizeOf(Buffer));
    if Count<0 then begin
     raise EReadError.Create('Cannot read '+aFileName);
    end;
    if (Contents.Size+Count)>=high(TGUSLInt32) then begin
     raise EReadError.Create('Source too large: '+aFileName);
    end;
    Contents.WriteBuffer(Buffer,Count);
   until Count=0;
   SetString(result,PAnsiChar(Contents.Memory),Contents.Size);
  finally
   FreeAndNil(Contents);
  end;
 finally
  FreeAndNil(Stream);
 end;

 if pos(#0,result)>0 then begin
  raise EReadError.Create('Unexpected NUL byte in '+aFileName);
 end;

end;

{ TGUSLFileModules }

constructor TGUSLFileModules.Create;
begin
 inherited Create;
 fPaths:=TStringList.Create;
end;

destructor TGUSLFileModules.Destroy;
begin
 FreeAndNil(fPaths);
 inherited Destroy;
end;

function TGUSLFileModules.FindFile(const aName:TGUSLUTF8String):string;
var Index:TGUSLInt32;
begin
 for Index:=0 to fPaths.Count-1 do begin
  result:=IncludeTrailingPathDelimiter(fPaths[Index])+string(aName)+'.gusl';
  if FileExists(result) then begin
   exit;
  end;
 end;
 result:='';
end;

function TGUSLFileModules.Resolve(const aName:TGUSLUTF8String;out aSource:TGUSLUTF8String):boolean;
var FileName:string;
begin
 FileName:=FindFile(aName);
 result:=FileName<>'';
 if result then begin
  aSource:=ReadSource(FileName);
 end;
end;

// Writes the same byte representation to a file or a binary stdout pipe.
procedure WriteOutput(const aFileName:string;const aBytes:TGUSLUInt8DynamicArray);
var Stream:TStream;
begin
 if aFileName='-' then begin
  Stream:=THandleStream.Create(TTextRec(Output).Handle);
 end else begin
  Stream:=TFileStream.Create(aFileName,fmCreate);
 end;
 try
  if length(aBytes)>0 then begin
   Stream.WriteBuffer(aBytes[0],length(aBytes));
  end;
 finally
  FreeAndNil(Stream);
 end;
end;

procedure ShowHelp;
begin
 writeln('Usage: guslc [options] <input.gusl | ->');
 writeln('       guslc --dump-words=pascal    Write the standalone syntax-highlighting unit to stdout');
 writeln('  -target <spirv|metal|glsl>    Output format (default: SPIR-V, or inferred from -o)');
 writeln('  -V                           Generate Vulkan SPIR-V');
 writeln('  -o <file | ->                Output file; - writes raw bytes to stdout');
 writeln('  -I<dir>, -I <dir>            Search for imported <module>.gusl files');
 writeln('  -S <stage>, -stage <stage>   Check the stage declared by the source');
 writeln('  --target-env <environment>   vulkan1.0/1.1/1.2/1.3/1.4 or spirv1.0/1.3/1.4/1.5/1.6');
 writeln('  --glsl-version <version>     Desktop GLSL version, e.g. 140 or 460');
 writeln('  --glsl-compatibility         Enable the desktop GLSL compatibility profile');
 writeln('  --msl-argument-buffers       Use Metal argument buffers');
 writeln('  --params-as-push-constants   Append runtime parameters to the shader push constants');
 writeln('  --auto-param-push <bytes>    Use push storage if all push data fits in this budget');
 writeln('  -capability <name>           Enable a device capability (repeatable)');
 writeln('  -O                           Enable AST and SPIR-V dead-code optimization');
 writeln('  --ssa                        Enable SPIR-V SSA promotion');
 writeln('  --codegen direct|ssa         Select direct code generation (default) or the experimental shared SSA IR');
 writeln('  -Od, -O0                     Disable all optimizations');
 writeln('  --stdin                      Read source from stdin (same as input -)');
 writeln('  -v, --version                Print the GUSL version');
 writeln('  -h, --help                   Show this help');
end;

// GUSL stages can also be spelled with the familiar glslang stage abbreviations.
function ParseStage(const aName:string):TGUSLStage;
const Aliases:array[TGUSLStage] of shortstring=(
       '','comp','vert','frag','task','mesh','rgen','rint','rahit','rchit','rmiss','rcall'
      );
var Stage:TGUSLStage;
begin
 if SameText(aName,'compute') then begin
  result:=TGUSLStage.Compute;
  exit;
 end;
 for Stage:=TGUSLStage.Compute to high(TGUSLStage) do begin
  if SameText(aName,GUSLStageNames[Stage]) or SameText(aName,Aliases[Stage]) then begin
   result:=Stage;
   exit;
  end;
 end;
 raise EConvertError.Create('Unknown shader stage: '+aName);
end;

// Vulkan environments select the SPIR-V version normally associated with that environment.
function ParseEnvironment(const aName:string):TGUSLUInt32;
begin
 if (aName='vulkan1.0') or (aName='spirv1.0') then begin
  result:=10;
 end else if (aName='vulkan1.1') or (aName='spirv1.3') then begin
  result:=13;
 end else if aName='spirv1.4' then begin
  result:=14;
 end else if (aName='vulkan1.2') or (aName='spirv1.5') then begin
  result:=15;
 end else if ((aName='vulkan1.3') or (aName='vulkan1.4')) or (aName='spirv1.6') then begin
  result:=16;
 end else begin
  raise EConvertError.Create('Unsupported target environment: '+aName);
 end;
end;

function Run:TGUSLInt32;
const Suffixes:array[TGUSLTarget] of shortstring=('.spv','.metal','.glsl');
var Compiler:TGUSLCompiler;
    Modules:TGUSLFileModules;
    Target:TGUSLTarget;
    Stage:TGUSLStage;
    Argument,Value,InputName,OutputName,FileName:string;
    Index,IssueIndex,Version:TGUSLInt32;
    PushLimit:TGUSLInt64;
    Issue:TGUSLDiagnostic;
    Source:TGUSLUTF8String;
    ExplicitTarget,Positional:boolean;
    WordOutput:THandleStream;

 function NextValue:string;
 begin
  inc(Index);
  if Index>ParamCount then begin
   raise EConvertError.Create('Missing argument for '+Argument);
  end;
  result:=ParamStr(Index);
  if result='' then begin
   raise EConvertError.Create('Empty argument for '+Argument);
  end;
 end;

begin

 if (ParamCount=1) and (ParamStr(1)='--dump-words=pascal') then begin
  WordOutput:=THandleStream.Create(TTextRec(Output).Handle);
  try
   GUSLWriteSyntaxHighlighting(WordOutput);
  finally
   FreeAndNil(WordOutput);
  end;
  result:=0;
  exit;
 end;

 Compiler:=TGUSLCompiler.Create;
 try
  Modules:=TGUSLFileModules.Create;
  try

   // Options use the embedded compiler defaults unless the command line overrides them.
   Target:=TGUSLTarget.SPIRV;
   Stage:=TGUSLStage.None;
   ExplicitTarget:=false;
   Positional:=false;
   InputName:='';
   OutputName:='';
   Compiler.CollectDiagnostics:=true;
   Index:=1;
   while Index<=ParamCount do begin
    Argument:=ParamStr(Index);
    if (Argument='--stdin') and not Positional then begin
     Argument:='-';
    end;
    if (Positional or (Argument='-')) or (Copy(Argument,1,1)<>'-') then begin
     if InputName<>'' then begin
      raise EConvertError.Create('Expected one input file');
     end;
     if Argument='' then begin
      raise EConvertError.Create('Empty input filename');
     end;
     InputName:=Argument;
    end else if Argument='--' then begin
     Positional:=true;
    end else if ((Argument='-h') or (Argument='-help')) or (Argument='--help') then begin
     ShowHelp;
     result:=0;
     exit;
    end else if ((Argument='-v') or (Argument='-version')) or (Argument='--version') then begin
     writeln('guslc ',GUSLVersion);
     result:=0;
     exit;
    end else if Argument='-o' then begin
     OutputName:=NextValue;
    end else if Copy(Argument,1,2)='-I' then begin
     Value:=Copy(Argument,3,MaxInt);
     if Value='' then begin
      Value:=NextValue;
     end;
     Modules.fPaths.Add(ExpandFileName(Value));
    end else if (Argument='-S') or (Argument='-stage') then begin
     Stage:=ParseStage(NextValue);
    end else if (Argument='-target') or (Argument='--target') then begin
     Value:=NextValue;
     if Value='spirv' then begin
      Target:=TGUSLTarget.SPIRV;
     end else if (Value='metal') or (Value='msl') then begin
      Target:=TGUSLTarget.Metal;
     end else if Value='glsl' then begin
      Target:=TGUSLTarget.GLSL;
     end else begin
      raise EConvertError.Create('Unknown target: '+Value);
     end;
     ExplicitTarget:=true;
    end else if (Argument='-V') or (Argument='--target-env') then begin
     Target:=TGUSLTarget.SPIRV;
     ExplicitTarget:=true;
     if Argument='--target-env' then begin
      GUSLSetTargetVersion(Compiler,Target,ParseEnvironment(NextValue));
     end;
    end else if Argument='--glsl-version' then begin
     Value:=NextValue;
     if (not TryStrToInt(Value,Version)) or not GUSLSetTargetVersion(Compiler,TGUSLTarget.GLSL,Version) then begin
      raise EConvertError.Create('Unsupported GLSL version: '+Value);
     end;
    end else if Argument='--glsl-compatibility' then begin
     Compiler.GLSLCompatibility:=true;
    end else if Argument='--msl-argument-buffers' then begin
     Compiler.MSLArgumentBuffers:=true;
    end else if Argument='--params-as-push-constants' then begin
     Compiler.ParamsAsPushConstants:=true;
    end else if Argument='--auto-param-push' then begin
     Value:=NextValue;
     if ((not TryStrToInt64(Value,PushLimit)) or (PushLimit<0)) or (PushLimit>high(TGUSLUInt32)) then begin
      raise EConvertError.Create('Expected a push budget from 0 to 4294967295 bytes for '+Argument);
     end;
     Compiler.AutoParamPushLimit:=TGUSLUInt32(PushLimit);
    end else if Argument='-capability' then begin
     Value:=NextValue;
     if not GUSLEnableCapability(Compiler,TGUSLUTF8String(Value)) then begin
      raise EConvertError.Create('Unknown capability: '+Value);
     end;
    end else if Argument='-O' then begin
     Compiler.OptimizeAST:=true;
     Compiler.OptimizeSPIRV:=true;
    end else if Argument='--codegen' then begin
     Value:=NextValue;
     if Value='direct' then begin
      Compiler.CodegenPath:=TGUSLCodegenPath.Direct;
     end else if Value='ssa' then begin
      Compiler.CodegenPath:=TGUSLCodegenPath.SSA;
     end else begin
      raise EConvertError.Create('Expected direct or ssa for '+Argument);
     end;
    end else if Argument='--ssa' then begin
     Compiler.OptimizeSPIRVSSA:=true;
    end else if (Argument='-Od') or (Argument='-O0') then begin
     Compiler.OptimizeAST:=false;
     Compiler.OptimizeSPIRV:=false;
     Compiler.OptimizeSPIRVSSA:=false;
    end else begin
     raise EConvertError.Create('Unknown option: '+Argument);
    end;
    inc(Index);
   end;

   // Relative module names are resolved beside the input before the -I directories.
   if InputName='' then begin
    raise EConvertError.Create('Missing input file (try guslc --help)');
   end;
   if InputName='-' then begin
    Modules.fPaths.Insert(0,GetCurrentDir);
   end else begin
    Modules.fPaths.Insert(0,ExtractFileDir(ExpandFileName(InputName)));
   end;
   Compiler.ModuleSource:=Modules.Resolve;
   if not ExplicitTarget then begin
    Value:=LowerCase(ExtractFileExt(OutputName));
    if Value='.metal' then begin
     Target:=TGUSLTarget.Metal;
    end else if Value='.glsl' then begin
     Target:=TGUSLTarget.GLSL;
    end;
   end;
   if OutputName='' then begin
    if InputName='-' then begin
     OutputName:='-';
    end else begin
     OutputName:=ChangeFileExt(InputName,Suffixes[Target]);
    end;
   end;
   if ((InputName<>'-') and (OutputName<>'-')) and SameFileName(ExpandFileName(InputName),ExpandFileName(OutputName)) then begin
    raise EConvertError.Create('Input and output are the same file');
   end;

   // No artifact is opened until compilation and the optional stage check succeed.
   result:=1;
   Source:=ReadSource(InputName);
   if not Compiler.Compile(Source,Target) then begin
    for IssueIndex:=0 to Compiler.Diagnostics.Count-1 do begin
     Issue:=Compiler.Diagnostics[IssueIndex];
     FileName:=InputName;
     if Issue.Module<>'' then begin
      FileName:=Modules.FindFile(Issue.Module);
      if FileName='' then begin
       FileName:=string(Issue.Module);
      end;
     end;
     writeln(ErrOutput,FileName,':',Issue.Position.Line,':',Issue.Position.Column,': ',Issue.MessageText);
    end;
    exit;
   end;
   if (Stage<>TGUSLStage.None) and (Stage<>Compiler.Reflection.Stage) then begin
    writeln(ErrOutput,InputName,': expected ',GUSLStageNames[Stage],', found ',GUSLStageNames[Compiler.Reflection.Stage]);
    exit;
   end;
   WriteOutput(OutputName,GUSLCompiledBytes(Compiler,Target));
   result:=0;

  finally
   FreeAndNil(Modules);
  end;
 finally
  FreeAndNil(Compiler);
 end;

end;

begin
 try
  ExitCode:=Run;
 except
  on Error:Exception do begin
   writeln(ErrOutput,'guslc: ',Error.Message);
   ExitCode:=2;
  end;
 end;
end.
