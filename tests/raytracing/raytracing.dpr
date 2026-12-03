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

program raytracing;
{$i GUSL.inc}

uses SysUtils,Classes,GUSL.Types,GUSL.ShaderLanguage.Types,GUSL.ShaderLanguage.SPIRV,
     GUSL.ShaderLanguage.SPIRVValidator,GUSL.ShaderLanguage;

procedure Check(const aCondition:boolean;const aMessage:string);
begin
 if not aCondition then begin
  raise Exception.Create(aMessage);
 end;
end;

function LoadSource(const aName:string):UTF8String;
var Stream:TFileStream;
begin
 Stream:=TFileStream.Create(IncludeTrailingPathDelimiter(ParamStr(1))+aName,fmOpenRead);
 try
  SetLength(result,Stream.Size);
  if length(result)>0 then begin
   Stream.ReadBuffer(result[1],length(result));
  end;
 finally
  Stream.Free;
 end;
end;

procedure SaveModule(const aName:string;const aCompiler:TGUSLCompiler);
var Stream:TFileStream;
    Bytes:TGUSLUInt8DynamicArray;
begin
 Bytes:=GUSLWordsToBytes(aCompiler.Words);
 Stream:=TFileStream.Create(IncludeTrailingPathDelimiter(ParamStr(2))+aName,fmCreate);
 try
  Stream.WriteBuffer(Bytes[0],length(Bytes));
 finally
  Stream.Free;
 end;
end;

procedure SaveMetal(const aName:string;const aSource:UTF8String);
var Stream:TFileStream;
begin
 Stream:=TFileStream.Create(IncludeTrailingPathDelimiter(ParamStr(2))+aName,fmCreate);
 try
  Stream.WriteBuffer(aSource[1],length(aSource));
 finally
  Stream.Free;
 end;
end;

procedure Compile(const aCompiler:TGUSLCompiler;const aSource:UTF8String;const aTarget:TGUSLTarget);
begin
 if not aCompiler.Compile(aSource,aTarget) then begin
  raise Exception.CreateFmt('%d:%d %s',[aCompiler.ErrorLine,aCompiler.ErrorColumn,String(aCompiler.ErrorMessage)]);
 end;
end;

procedure Reject(const aCompiler:TGUSLCompiler;const aSource:UTF8String;const aReason:string);
begin
 Check(not aCompiler.Compile(aSource),'Accepted invalid source: '+String(aSource));
 Check(Pos(aReason,String(aCompiler.ErrorMessage))>0,String(aCompiler.ErrorMessage));
 Check(aCompiler.Reflection.Stage=TGUSLStage.None,'Failed compile retained its reflected stage');
end;

procedure Test;
const Names:array[0..9] of string=(
       'triangle.rgen','triangle.rchit','triangle.rmiss','procedural.rint','filter.rahit',
       'shade.rcall','call.rgen','triangle.comp','triangle.frag','triangle.vert'
      );
var Compiler:TGUSLCompiler;
    Library_:TGUSLLibrary;
    Index:TGUSLInt32;
    Source,PayloadLayout:UTF8String;
    Version:TGUSLSPIRVVersion;
begin
 Compiler:=TGUSLCompiler.Create;
 Library_:=TGUSLLibrary.Create;
 try
  Compiler.OptimizeAST:=GetEnvironmentVariable('GUSL_TEST_OPTIMIZE_AST')='1';
  Compiler.OptimizeSPIRV:=GetEnvironmentVariable('GUSL_TEST_OPTIMIZE_SPIRV')='1';
  Compiler.OptimizeSPIRVSSA:=GetEnvironmentVariable('GUSL_TEST_OPTIMIZE_SPIRV_SSA')='1';
  if GetEnvironmentVariable('GUSL_TEST_CODEGEN')='ssa' then begin
   Compiler.CodegenPath:=TGUSLCodegenPath.SSA;
  end;
  Compiler.Version:=high(TGUSLSPIRVVersion);
  Library_.Add('probe',LoadSource('probe.gusl'));
  Library_.Add('inlineQuery',LoadSource('inlineQuery.gusl'));
  Compiler.ModuleSource:=Library_.Resolve;
  PayloadLayout:='';
  for Index:=low(Names) to length(Names)-1 do begin
   if Index<7 then begin
    Compiler.Capabilities:=[TGUSLCapability.RayTracingPipeline];
   end else begin
    Compiler.Capabilities:=[TGUSLCapability.RayQuery];
   end;
   Source:=LoadSource(Names[Index]+'.gusl');
   WriteLn(Names[Index]);
   for Version:=low(TGUSLSPIRVVersion) to high(TGUSLSPIRVVersion) do begin
    Compiler.Version:=Version;
    if (Index<7) and (Version<TGUSLSPIRVVersion.SPIRV14) then begin
     Reject(Compiler,Source,'SPIR-V 1.4');
     continue;
    end;
    Compile(Compiler,Source,TGUSLTarget.SPIRV);
    if Version=high(Version) then begin
     SaveModule(Names[Index]+'.spv',Compiler);
    end else begin
     SaveModule(Names[Index]+'.'+IntToStr(ord(Version))+'.spv',Compiler);
    end;
   end;
   if Index=0 then begin
    Check(length(Compiler.Reflection.RayInterfaces)=1,'One outgoing payload');
    Check(Compiler.Reflection.RayInterfaces[0].Kind=TGUSLRayInterfaceKind.PayloadOut,'Payload direction');
    PayloadLayout:=Compiler.Reflection.RayInterfaces[0].LayoutSignature;
   end;
   if Index in [1,2] then begin
    Check(Compiler.Reflection.RayInterfaces[0].Kind=TGUSLRayInterfaceKind.PayloadIn,'Incoming payload');
    Check(Compiler.Reflection.RayInterfaces[0].LayoutSignature=PayloadLayout,'Payload layout');
   end;
   if Index=5 then begin
    Check(Compiler.Reflection.RayInterfaces[1].Kind=TGUSLRayInterfaceKind.ShaderRecord,'SBT record');
    Check(Compiler.Reflection.RayInterfaces[1].Size=4,'SBT record size');
   end;
   if Index in [0,7,8] then begin
    Check(length(Compiler.Reflection.Bindings)=2,'Descriptor count');
    Check(Compiler.Reflection.Bindings[0].Kind=TGUSLBindingKind.AccelerationStructure,'TLAS descriptor');
    Check(Compiler.Reflection.Bindings[1].Binding=1,'Storage buffer binding');
   end;
   if Index in [7,8] then begin
    Compile(Compiler,Source,TGUSLTarget.Metal);
    Check(Pos('thread raytracing::intersection_query<',Compiler.MSL)>0,'Metal query reference');
    Check(Pos('thread uint& gusl_flags_',Compiler.MSL)>0,'Metal query flags passed to helpers');
    SaveMetal(Names[Index]+'.metal',Compiler.MSL);
   end;
  end;
  Compiler.Capabilities:=[TGUSLCapability.RayTracingPipeline];
  Check(not Compiler.Compile(LoadSource('triangle.rgen.gusl'),TGUSLTarget.Metal),'Metal single-stage ray pipeline');
  Check(Pos('SPIR-V',Compiler.ErrorMessage)>0,'Metal pipeline diagnostic');
  Compile(Compiler,'callableData in uint data; callable void main() {executeCallable(1u, data);}',TGUSLTarget.SPIRV);
  SaveModule('forward-callable.spv',Compiler);
  Compile(Compiler,'rayPayload in uint p; accelerationStructure scene; closestHit void main() {'+
          'traceRay(scene,ray(worldRayOrigin,0.0,worldRayDirection,10.0),p,0u,255u,0u,0u,0u);}',TGUSLTarget.SPIRV);
  SaveModule('forward-payload.spv',Compiler);
  Compiler.Capabilities:=[];
  Reject(Compiler,'rayGen void main() {}','RayTracingPipeline');
  Reject(Compiler,'kernel(1) void main() {rayQuery q;}','RayQuery');
  Compiler.Capabilities:=[TGUSLCapability.RayQuery,TGUSLCapability.RayTracingPipeline];
  Reject(Compiler,'rayPayload in uint p; kernel(1) void main() {}','pipeline stage');
  Reject(Compiler,'rayPayload in int8 p; miss void main() {}','32-bit numeric');
  Reject(Compiler,'miss void main() {reportIntersection(1.0, 0u);}','intersection stage');
  Reject(Compiler,'hitAttribute vec2 b; closestHit void main() {b = vec2(0);}','assigned');
  Reject(Compiler,'kernel(1) void main() {rayQuery q; rayQuery copy=q;}','uninitialized');
  Reject(Compiler,'kernel(1) void main() {rayQuery q; uint v=uint(q);}','scalars');
  Reject(Compiler,'accelerationStructure scene; kernel(1) void main() {rayQuery q;'+
                  'rayQueryInit(q,scene,ray(vec3(0),0.0,vec3(1),5.0),mask:255u,mask:1u);}','Duplicate');
  Reject(Compiler,'rayPayload out uint p; rayGen void main() { executeCallable(0u,p); }','storage');
 finally
  Compiler.Free;
  Library_.Free;
 end;
end;

begin
 Test;
end.
