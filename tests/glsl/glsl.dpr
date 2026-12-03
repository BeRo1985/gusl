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

program glsl;
{$i GUSL.inc}

uses SysUtils,Classes,GUSL.Types,GUSL.ShaderLanguage.Types,GUSL.ShaderLanguage;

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

procedure Test;
var Compiler:TGUSLCompiler;
    Library_:TGUSLLibrary;
    Version:TGUSLGLSLVersion;
    Prefix,Source:UTF8String;
    Mapping:TStringList;
    Push:TGUSLPushConstantInfo;
    Pair:TGUSLSamplingPairInfo;
    Block:TGUSLBlockMemberInfo;
    Subroutine:TGUSLSubroutineInfo;
    FoundUniform:boolean;
 procedure Compile(const aName,aSource:UTF8String);
 var File_:TFileStream;
     Directive:string;
 begin
  if not Compiler.Compile(aSource,TGUSLTarget.GLSL) then begin
   raise Exception.CreateFmt('%s %d:%d %s',[aName,Compiler.ErrorLine,Compiler.ErrorColumn,Compiler.ErrorMessage]);
  end;
  Directive:='#version '+IntToStr(GUSLGLSLVersions[Version]);
  if Compiler.GLSLCompatibility and (Version>=TGUSLGLSLVersion.GLSL150) then begin
   Directive:=Directive+' compatibility';
  end;
  Check(pos(Directive+#10,StringReplace(Compiler.GLSL,#13,'',[rfReplaceAll]))=1,'GLSL version and profile');
  File_:=TFileStream.Create(IncludeTrailingPathDelimiter(ParamStr(2))+Prefix+aName,fmCreate);
  try
   File_.WriteBuffer(Compiler.GLSL[1],length(Compiler.GLSL));
  finally
   File_.Free;
  end;
 end;
 procedure Reject(const aSource,aReason:UTF8String);
 begin
  Check(not Compiler.Compile(aSource,TGUSLTarget.GLSL),'Accepted '+aSource);
  Check(Pos(aReason,Compiler.ErrorMessage)>0,Compiler.ErrorMessage);
  Check((Compiler.GLSL='') and (Compiler.Reflection.Stage=TGUSLStage.None),'Stale output after failure');
 end;
begin
 Compiler:=TGUSLCompiler.Create;
 Library_:=TGUSLLibrary.Create;
 Mapping:=TStringList.Create;
 try
  Compiler.OptimizeAST:=GetEnvironmentVariable('GUSL_TEST_OPTIMIZE_AST')='1';
  if GetEnvironmentVariable('GUSL_TEST_CODEGEN')='ssa' then begin
   Compiler.CodegenPath:=TGUSLCodegenPath.SSA;
  end;
  Compiler.ModuleSource:=Library_.Resolve;
  Library_.Add('surface',LoadSource('../graphics/surface.gusl'));
  Compiler.Capabilities:=[TGUSLCapability.TaskShader,TGUSLCapability.MeshShader,TGUSLCapability.RayQuery,TGUSLCapability.RayTracingPipeline];
  Compiler.Capabilities:=Compiler.Capabilities+[TGUSLCapability.StorageBuffer8Bit,TGUSLCapability.Int8,TGUSLCapability.Float16,
                                                 TGUSLCapability.StorageBuffer16Bit,TGUSLCapability.SubgroupBasic,TGUSLCapability.SubgroupArithmetic,
                                                 TGUSLCapability.SubgroupBallot,TGUSLCapability.SubgroupShuffle,TGUSLCapability.DescriptorIndexing];
  for Version:=low(Version) to high(Version) do begin
   Compiler.GLSLVersion:=Version;
   Prefix:=IntToStr(GUSLGLSLVersions[Version])+'-';
   Reject('vertex vec4 main(){return gl_Vertex;}','unknown name');
   Compiler.GLSLCompatibility:=true;
   Compile('compatibility.vert',LoadSource('compatibility.vert.gusl'));
   Check(length(Compiler.Reflection.Bindings)=0,'Compatibility state consumes no descriptor bindings');
   Compile('compatibility.frag',LoadSource('compatibility.frag.gusl'));
   Compile('legacy-sampling.frag',LoadSource('legacy-sampling.frag.gusl'));
   Reject('fragment void main(){gl_FragColor=gl_Vertex;}','unknown name');
   Reject('vertex vec4 main(){gl_FrontMaterial.diffuse=gl_Color; return gl_Vertex;}','cannot be assigned');
   Check(not Compiler.Compile('vertex vec4 main(){return gl_Vertex;}',TGUSLTarget.SPIRV),'Compatibility state leaked into Vulkan');
   Check(not Compiler.Compile('vertex vec4 main(){return gl_Vertex;}',TGUSLTarget.Metal),'Compatibility state leaked into Metal');
   Compiler.GLSLCompatibility:=false;
   if Version=TGUSLGLSLVersion.GLSL460 then begin
    Compile('group-vote.comp',LoadSource('group-vote.comp.gusl'));
    Compile('group-vote.frag',LoadSource('group-vote.frag.gusl'));
    Reject('fragment void main(){anyInvocation(bvec2(true));}','bvec2');
    Reject('fragment void main(){allInvocationsEqual();}','positional bool');
    Reject('image2D r32f img; fragment void main(){imageAtomicAdd(img,ivec2(0),1.0);}','r32i');
    Reject('image2D readonly r32f img; fragment void main(){imageAtomicExchange(img,ivec2(0),1.0);}','read-write');
   end else begin
    Reject('fragment void main(){bool activeVote=allInvocations(true);}','460');
   end;
   if Version>=TGUSLGLSLVersion.GLSL420 then begin
    Compile('counter.vert','layout(binding=0) uniform atomic_uint tally; vertex vec4 main(){return vec4(float(atomicCounterIncrement(tally)));}');
   end else begin
    Reject('layout(binding=0) uniform atomic_uint tally; vertex vec4 main(){return vec4(0);}','420');
   end;
   if Version>=TGUSLGLSLVersion.GLSL430 then begin
    Compile('default-uniforms.comp',LoadSource('default-uniforms.comp.gusl'));
    Check((length(Compiler.Reflection.UniformValues)=2) and (Compiler.Reflection.UniformValues[0].Location=4) and
          (Compiler.Reflection.UniformValues[1].GLSLName='gusl_uniform_scale'),'Default-block uniform reflection');
    Compile('subroutines.comp',LoadSource('subroutines.comp.gusl'));
    FoundUniform:=false;
    for Subroutine in Compiler.Reflection.Subroutines do begin
     if Subroutine.Name='transform' then begin
    FoundUniform:=((Subroutine.Count=2) and (length(Subroutine.Types)=1)) and (Subroutine.Types[0]='MapValue');
     end;
    end;
    Check((length(Compiler.Reflection.Subroutines)=4) and FoundUniform,'Subroutine type and uniform array reflection');
    Reject('subroutine uint Map(uint); subroutine(Map) float bad(uint x){return 1.0;} fragment void main(){}','does not match');
    Reject('subroutine uint Map(uint); subroutine uniform Map f; subroutine(Map) uint cycle(uint x){return f(x);} fragment void main(){}','calls itself');
    Reject('subroutine uint Map(uint); layout(location=1) subroutine uniform Map first[2]; '+
           'layout(location=2) subroutine uniform Map second; fragment void main(){}','Overlapping');
    Reject('subroutine uint Map(uint); layout(index=2) subroutine(Map) uint a(uint v){return v;} '+
           'layout(index=2) subroutine(Map) uint b(uint v){return v;} fragment void main(){}','Overlapping');
    Reject('layout(location=1) uniform vec4 x[3]; layout(location=3) uniform float y; fragment void main(){}','Overlapping');
    Compile('relational.comp',LoadSource('../graphics/relational.comp.gusl'));
    Compile('block-layout.comp',LoadSource('../graphics/block-layout.comp.gusl'));
    Compile('nested-order.comp',LoadSource('../graphics/nested-order.comp.gusl'));
    Compile('nested-arguments.comp',LoadSource('nested-arguments.comp.gusl'));
    Compile('storage-instances.comp',LoadSource('../graphics/storage-instances.comp.gusl'));
    Compile('counters.comp',LoadSource('counters.comp.gusl'));
    Check((length(Compiler.Reflection.AtomicCounters)=2) and (Compiler.Reflection.AtomicCounters[0].Offset=4) and
          (Compiler.Reflection.AtomicCounters[1].Offset=8) and (Compiler.Reflection.AtomicCounters[1].Count=2),'Atomic counter byte layout');
    Reject('layout(binding=1) uniform atomic_uint a[2]; layout(binding=1,offset=4) uniform atomic_uint b; kernel(1) void main(){}','Overlapping');
    Reject('layout(binding=1,offset=2) uniform atomic_uint a; kernel(1) void main(){}','aligned');
    Reject('layout(binding=1) uniform atomic_uint a; kernel(1) void main(){uint value=a;}','operation');
   end;
   if Version>=TGUSLGLSLVersion.GLSL440 then begin
    Compile('feedback.vert',LoadSource('feedback.vert.gusl'));
    Check((length(Compiler.Reflection.FeedbackBuffers)=2) and (length(Compiler.Reflection.Outputs)=3) and
          (Compiler.Reflection.Outputs[1].FeedbackOffset=12) and (Compiler.Reflection.Outputs[1].FeedbackStride=24) and
          (Compiler.Reflection.Outputs[2].FeedbackStride=4),'Transform feedback stream layout');
    Reject('layout(xfb_offset=0) out(0) vec2 a; layout(xfb_offset=4) out(1) float b; vertex vec4 main(){return vec4(1);}','Overlapping');
    Reject('layout(xfb_stride=4,xfb_offset=0) out(0) vec2 a; vertex vec4 main(){return vec4(1);}','exceeds');
    Reject('layout(xfb_stride=4) out; layout(xfb_stride=8) out; vertex vec4 main(){return vec4(1);}','Conflicting');
   end else begin
    Reject(LoadSource('feedback.vert.gusl'),'440');
   end;
   Compile('rectangle.frag','sampler2DRect tex; out(0) vec4 color; fragment void main(){'+
           'color=sample(tex,fragCoord.xy)+texelFetch(tex,ivec2(0))+vec4(float(textureSize(tex).x));}');
   Compile('triangle.vert',LoadSource('../graphics/triangle.vert.gusl'));
   Check(Compiler.Reflection.Inputs[1].GLSLName='gusl_attr1','Legacy attribute binding');
   Check(Compiler.Reflection.PushConstants[0].GLSLName='gusl_vertex_push_offset','Push uniform');
   Compile('triangle.frag',LoadSource('../graphics/triangle.frag.gusl'));
   Check(Compiler.Reflection.Outputs[0].GLSLName='gusl_color0','Legacy fragment output');
   Compile('control.vert','in(0) vec2 p; out(0) vec2 uv; vertex vec4 main(){uv=p; return vec4(p,0,1);}');
   Compile('control.frag',LoadSource('../graphics/control.frag.gusl'));
   Compile('textured.vert','in(0) vec2 p; vertex vec4 main(){return vec4(p,0,1);}');
   Compiler.AutoParamPushLimit:=1;
   Compile('params.frag',LoadSource('../graphics/params.frag.gusl'));
   Mapping.Clear;
   Mapping.Add(Compiler.Reflection.Bindings[0].GLSLBlockName);
   Mapping.Add(IntToStr(Compiler.Reflection.Bindings[0].Block.Size));
   Mapping.Add(IntToStr(Compiler.Reflection.Params[Compiler.Reflection.IndexOfParam('overlay')].Offset));
   Mapping.Add(IntToStr(Compiler.Reflection.Params[Compiler.Reflection.IndexOfParam('tint')].Offset));
   Mapping.Add(IntToStr(Compiler.Reflection.Params[Compiler.Reflection.IndexOfParam('enabled')].Offset));
   Mapping.Add(IntToStr(Compiler.Reflection.Params[Compiler.Reflection.IndexOfParam('channels')].Offset));
   Mapping.Add(IntToStr(Compiler.Reflection.Params[Compiler.Reflection.IndexOfParam('steps')].Offset));
   Mapping.SaveToFile(IncludeTrailingPathDelimiter(ParamStr(2))+Prefix+'params.txt');
   Compiler.AutoParamPushLimit:=128;
   Compile('push-params.frag',LoadSource('../graphics/params.frag.gusl'));
   Mapping.Clear;
   for Push in Compiler.Reflection.PushConstants do begin
    Mapping.Add(Push.Name+' '+Push.GLSLName);
   end;
   Mapping.SaveToFile(IncludeTrailingPathDelimiter(ParamStr(2))+Prefix+'push-params.txt');
   Compiler.AutoParamPushLimit:=0;
   Compile('textured.frag',LoadSource('../graphics/textured.frag.gusl'));
   Check(length(Compiler.Reflection.SamplingPairs)=3,'Combined sampler uniforms');
   Mapping.Clear;
   for Pair in Compiler.Reflection.SamplingPairs do begin
    Mapping.Add(Pair.GLSLName+' '+IntToStr(Compiler.Reflection.Bindings[Pair.Texture].TextureIndex)+' '+
                IntToStr(Compiler.Reflection.Bindings[Pair.Sampler].SamplerIndex));
   end;
   Mapping.SaveToFile(IncludeTrailingPathDelimiter(ParamStr(2))+Prefix+'sampling.txt');
   Compile('blocks.vert','import surface; struct Attrib {vec2 p; Surface s;}; in(2) Attrib inputData; out(1) Surface left; '+
           'vertex vec4 main(){left=inputData.s; return vec4(inputData.p,0,1);}');
   Compile('blocks.frag','import surface; in(1) Surface right; out(0) vec4 pixel; '+
           'fragment void main(){pixel=vec4(right.color,float(right.objectID));}');
   if Version<TGUSLGLSLVersion.GLSL430 then begin
    Reject(LoadSource('workgroup.comp.gusl'),'430');
    Reject('buffer uint data[]; fragment void main() {data[0]=1u;}','430');
   end else begin
    Compiler.Capabilities:=Compiler.Capabilities+[TGUSLCapability.Int64];
    Library_.Add('signed_operands',LoadSource('../graphics/signed_operands.gusl'));
    Compile('signed32.comp',LoadSource('../graphics/signed-arithmetic.comp.gusl'));
    Compiler.CodegenPath:=TGUSLCodegenPath.Direct;
    Compile('swap-direct.comp',LoadSource('../ir/swap.comp.gusl'));
    Compile('module-swap-direct.comp',LoadSource('../ir/module-swap.comp.gusl'));
    Compiler.CodegenPath:=TGUSLCodegenPath.SSA;
    Compile('signed32-ssa.comp',LoadSource('../ir/signed.comp.gusl'));
    Compile('swap-ssa.comp',LoadSource('../ir/swap.comp.gusl'));
    Compile('module-swap-ssa.comp',LoadSource('../ir/module-swap.comp.gusl'));
    if GetEnvironmentVariable('GUSL_TEST_CODEGEN')<>'ssa' then begin
     Compiler.CodegenPath:=TGUSLCodegenPath.Direct;
    end;
    Library_.Add('signed_operands','buffer i64vec2 values[];');
    Compile('signed64.comp',LoadSource('../graphics/signed-arithmetic.comp.gusl'));
    Compile('wide.comp',LoadSource('../graphics/wide.comp.gusl'));
    Compile('decompose.comp',LoadSource('../graphics/decompose.comp.gusl'));
    Compile('resources.comp',LoadSource('../graphics/resources.comp.gusl'));
    Block:=Compiler.Reflection.Bindings[0].Block;
    Mapping.Clear;
    Mapping.Add(Compiler.Reflection.Bindings[0].GLSLBlockName+' '+Compiler.Reflection.Bindings[1].GLSLName+' '+
                Compiler.Reflection.Bindings[2].GLSLName);
    Mapping.Add(IntToStr(Block.Size)+' '+IntToStr(Block.Members[0].Offset+Block.Members[0].ArrayStride)+' '+
                IntToStr(Block.Members[1].Offset+Block.Members[1].MatrixStride+4)+' '+IntToStr(Block.Members[2].Offset)+' '+
                IntToStr(Block.Members[3].Offset));
    Mapping.SaveToFile(IncludeTrailingPathDelimiter(ParamStr(2))+Prefix+'resources.txt');
    Compile('workgroup.comp',LoadSource('workgroup.comp.gusl'));
    Check(Compiler.Reflection.SpecConstants[0].GLSLName='GUSL_SPEC_0','Workgroup size macro');
    Check(Compiler.Reflection.Bindings[0].ElementStride=16,'SSBO element stride');
    Compile('narrow.comp','buffer int8 x[]; buffer writeonly half y[]; kernel(1) void main() {'+
            'uint i=globalID.x; int a=x[i]++; x[i]%=3; int b=(x[i]=a+300); y[i]=half(b);}');
    Check(Compiler.Reflection.Bindings[0].ElementStride=1,'Native int8 stride');
    Compile('subgroup.comp','buffer uint data[]; push uint lane; kernel(8) void main() {'+
            'data[globalID.x]=subgroupBroadcast(subgroupAdd(subgroupSize),lane);}');
    Compiler.Capabilities:=Compiler.Capabilities-[TGUSLCapability.SubgroupShuffle];
    Compile('ballot.comp','buffer uint data[]; push uint lane; kernel(8) void main() {'+
            'data[globalID.x]=subgroupBroadcast(localIndex,lane);}');
    Compiler.Capabilities:=Compiler.Capabilities+[TGUSLCapability.SubgroupShuffle];

    // A storage conversion remains available on devices without half arithmetic.
    Compiler.Capabilities:=Compiler.Capabilities-[TGUSLCapability.Float16];
    Compile('half-storage.comp','buffer readonly half source[]; buffer writeonly half target[]; '+
            'kernel(1) void main(){target[0]=half(float(source[0])+1.0);}');
    Reject('kernel(1) void main(){half value=half(1.0);}','Float16');
    Compiler.Capabilities:=Compiler.Capabilities+[TGUSLCapability.Float16];
   end;
   if Version<TGUSLGLSLVersion.GLSL450 then begin
    Reject(LoadSource('../graphics/triangle.mesh.gusl'),'450');
   end else begin
    Compile('mesh.task',LoadSource('../graphics/triangle.task.gusl'));
    Compile('mesh.mesh',LoadSource('../graphics/triangle.mesh.gusl'));
    Check((length(Compiler.Reflection.Extensions)=1) and (Compiler.Reflection.Extensions[0]='GL_NV_mesh_shader'),'Mesh extension');
    Compile('mesh.frag',LoadSource('../graphics/triangle.frag.gusl'));
    Compile('primitive.mesh','out(0) perPrimitive flat uint m[]; mesh(1) points(maxVertices=1,maxPrimitives=1) void main() {'+
            'setMeshOutputs(1u,1u); meshPosition[0]=vec4(groupID,1); primitiveIndices[0]=0u; m[0]=groupCount.x;}');
    Compile('primitive.frag','in(0) perPrimitive flat uint m; out(0) uint color; fragment void main(){color=m;}');
    // Equivalent task payloads link by structure even when each stage uses its own names.
    Compile('payload.task','struct A {uint x;}; struct Data {A child;}; payload Data outputData; '+
            'task(1) void main(){outputData.child.x=groupCount.x; emitMeshTasks(2u,3u,1u);}');
    Compile('payload.mesh','struct B {uint y;}; struct Input {B item;}; payload Input data; '+
            'mesh(1) points(maxVertices=1,maxPrimitives=1) void main(){setMeshOutputs(1u,1u); '+
            'meshPosition[0]=vec4(groupID.xy,data.item.y,1); primitiveIndices[0]=0u;}');

    Compile('empty.task','task(1) void main(){emitMeshTasks(2u,3u,1u);}');
   end;
  end;
  Reject('rayGen void main() {}','ray tracing');
  Reject('kernel(1) void main(){rayQuery q;}','ray query');
  Source:='fragment void main() {}';
  Check(Compiler.Compile(Source,TGUSLTarget.Metal),Compiler.ErrorMessage);
  Check(Compiler.GLSL='','Stale GLSL after target change');
 finally
  Mapping.Free;
  Library_.Free;
  Compiler.Free;
 end;
end;

begin
 Test;
end.
