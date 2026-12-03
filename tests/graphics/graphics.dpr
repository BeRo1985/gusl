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

program graphics;
{$i GUSL.inc}

uses SysUtils,Classes,GUSL.Types,GUSL.ShaderLanguage.Types,GUSL.ShaderLanguage.SPIRV,
     GUSL.ShaderLanguage.SPIRVValidator,GUSL.ShaderLanguage.Lexer,GUSL.ShaderLanguage.Layout,GUSL.ShaderLanguage;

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

procedure Compile(const aCompiler:TGUSLCompiler;const aSource:UTF8String;const aTarget:TGUSLTarget;const aSuitePath:boolean=true);
var Previous:TGUSLCodegenPath;
begin
 aCompiler.OptimizeAST:=GetEnvironmentVariable('GUSL_TEST_OPTIMIZE_AST')='1';
 aCompiler.OptimizeSPIRV:=GetEnvironmentVariable('GUSL_TEST_OPTIMIZE_SPIRV')='1';
 aCompiler.OptimizeSPIRVSSA:=GetEnvironmentVariable('GUSL_TEST_OPTIMIZE_SPIRV_SSA')='1';
 Previous:=aCompiler.CodegenPath;
 try
  if aSuitePath and (GetEnvironmentVariable('GUSL_TEST_CODEGEN')='ssa') then begin
   aCompiler.CodegenPath:=TGUSLCodegenPath.SSA;
  end;
  if not aCompiler.Compile(aSource,aTarget) then begin
   raise Exception.CreateFmt('%d:%d %s',[aCompiler.ErrorLine,aCompiler.ErrorColumn,String(aCompiler.ErrorMessage)]);
  end;
 finally
  aCompiler.CodegenPath:=Previous;
 end;
end;

procedure Reject(const aCompiler:TGUSLCompiler;const aSource:UTF8String;const aReason:string);
begin
 Check(not aCompiler.Compile(aSource),'Accepted invalid source: '+String(aSource));
 Check(Pos(aReason,String(aCompiler.ErrorMessage))>0,String(aCompiler.ErrorMessage));
 Check(aCompiler.Reflection.Stage=TGUSLStage.None,'Failed compile retained its reflected stage');
end;

// The validator should reject a graphics module that pairs its stage with the wrong rasterization mode.
procedure CheckFragmentMode(const aWords:TGUSLWords);
var Words:TGUSLWords;
    Index:TGUSLInt32;
    Message_:string;
begin
 Words:=Copy(aWords,0,length(aWords));
 Index:=5;
 while Index<length(Words) do begin
  if (Words[Index] and $ffff)=SpvOpExecutionMode then begin
   Words[Index+2]:=SpvExecutionModeLocalSize;
   Check(not GUSLValidateSPIRV(Words,Message_),'Fragment accepted LocalSize');
   exit;
  end;
  inc(Index,Words[Index] shr 16);
 end;
 raise Exception.Create('Fragment has no execution mode');
end;

// A fragment instruction constrains an entry point only when its call graph reaches the instruction.
procedure TestFragmentCallGraph;
var Compiler:TGUSLCompiler;
    Words:TGUSLWords;
    Word,FunctionID,BarrierFunction,CallWord:TGUSLInt32;
    Message_:string;
begin

 Compiler:=TGUSLCompiler.Create;
 try
  Compile(Compiler,'void stop(){barrier();} void callStop(){stop();} kernel(1) void main(){callStop();}',TGUSLTarget.SPIRV);
  Words:=copy(Compiler.Words,0,length(Compiler.Words));
 finally
  FreeAndNil(Compiler);
 end;

 // Replace the helper's return with a fragment terminator and keep the original two calls.
 FunctionID:=0;
 BarrierFunction:=0;
 Word:=5;
 while Word<length(Words) do begin
  case Words[Word] and $ffff of
   SpvOpFunction:begin
    FunctionID:=Words[Word+2];
   end;
   SpvOpControlBarrier:begin
    BarrierFunction:=FunctionID;
   end;
   SpvOpReturn:begin
    if FunctionID=BarrierFunction then begin
     Words[Word]:=(1 shl 16) or SpvOpKill;
    end;
   end;
   else begin
   end;
  end;
  inc(Word,Words[Word] shr 16);
 end;
 Check(BarrierFunction<>0,'Missing barrier helper');
 Check(not GUSLValidateSPIRV(Words,Message_),'Compute accepted a reachable fragment terminator');
 Check(pos('fragment entry point',Message_)>0,Message_);

 CallWord:=5;
 while CallWord<length(Words) do begin
  if ((Words[CallWord] and $ffff)=SpvOpFunctionCall) and (Words[CallWord+3]=TGUSLUInt32(BarrierFunction)) then begin
   break;
  end;
  inc(CallWord,Words[CallWord] shr 16);
 end;
 Check(CallWord<length(Words),'Missing call to the barrier helper');
 Delete(Words,CallWord,Words[CallWord] shr 16);
 Check(GUSLValidateSPIRV(Words,Message_),Message_);

end;

procedure Test;
var Vertex,Fragment:TGUSLCompiler;
    Version:TGUSLSPIRVVersion;
    VertexSource,FragmentSource:UTF8String;
    Message_,Suffix:string;

 procedure Match(const aExpected:boolean;const aReason:string);
 var Matched:boolean;
 begin
  Matched:=GUSLCheckGraphicsInterface(Vertex.Reflection,Fragment.Reflection,Message_);
  Check(Matched=aExpected,'Interface check: '+Message_);
  Check((aReason='') or (Pos(aReason,Message_)>0),Message_);
 end;

begin
 Vertex:=TGUSLCompiler.Create;
 Fragment:=TGUSLCompiler.Create;
 try
  VertexSource:=LoadSource('triangle.vert.gusl');
  FragmentSource:=LoadSource('triangle.frag.gusl');
  for Version:=low(TGUSLSPIRVVersion) to high(TGUSLSPIRVVersion) do begin
   Vertex.Version:=Version;
   Fragment.Version:=Version;
   Compile(Vertex,VertexSource,TGUSLTarget.SPIRV);
   Compile(Fragment,FragmentSource,TGUSLTarget.SPIRV);
   Match(true,'');
   CheckFragmentMode(Fragment.Words);
   Check(Vertex.Reflection.Stage=TGUSLStage.Vertex,'Vertex stage');
   Check(Fragment.Reflection.Stage=TGUSLStage.Fragment,'Fragment stage');
   Check((length(Vertex.Reflection.Inputs)=2) and (length(Fragment.Reflection.Outputs)=1),'Stage reflection');
   Check(Vertex.Reflection.Outputs[1].Flat and (Vertex.Reflection.Outputs[1].Location=1),'Flat varying reflection');
   Suffix:=IntToStr(Ord(Version));
   SaveModule('vertex'+Suffix+'.spv',Vertex);
   SaveModule('fragment'+Suffix+'.spv',Fragment);
  end;

  Compile(Vertex,VertexSource,TGUSLTarget.Metal);
  Compile(Fragment,FragmentSource,TGUSLTarget.Metal);
  Match(true,'');
  Check(Pos('[[attribute(0)]]',Vertex.MSL)>0,'Metal vertex attribute');
  Check(Pos('[[position]]',Vertex.MSL)>0,'Metal clip position');
  Check(Pos('[[user(locn1)]]',Vertex.MSL)>0,'Metal vertex varying');
  Check(Pos('[[user(locn1), flat]]',Fragment.MSL)>0,'Metal fragment varying');
  Check(Pos('[[color(0)]]',Fragment.MSL)>0,'Metal fragment attachment');
  SaveMetal('vertex.metal',Vertex.MSL);
  SaveMetal('fragment.metal',Fragment.MSL);

  Compile(Fragment,'in(0) vec2 uv; fragment void main() {}',TGUSLTarget.SPIRV);
  Match(false,'vec2');
  Compile(Fragment,'in(0) flat vec3 tint; fragment void main() {}',TGUSLTarget.Metal);
  Match(false,'interpolation');
  Compile(Fragment,'in(3) float missing; fragment void main() {}',TGUSLTarget.SPIRV);
  Match(false,'Location 3');
  Compile(Fragment,'fragment void main() {}',TGUSLTarget.SPIRV);
  Match(true,'');
  Reject(Fragment,'in(0) vec2 a; in(0) vec2 b; fragment void main() {}','Duplicate');
  Reject(Fragment,'in(0) uint id; fragment void main() {}','flat');
  Reject(Fragment,'in(0) vec2 uv; fragment void main() {uv.x = 1;}','assigned');
  Reject(Vertex,'vertex vec4 main() {barrier(); return vec4(0);}','compute');
  Reject(Vertex,'vertex vec4 main() {return vec4(float(globalID.x));}','unknown name');
  Reject(Vertex,'vertex vec4 main() {return vec4(fragCoord.x);}','unknown name');
  Reject(Vertex,'vertex void main() {}','clip position');
  Reject(Vertex,'shared int v[4]; vertex vec4 main() {return vec4(0);}','compute');
  Reject(Vertex,'out(0) vec4 x; kernel(1) void main() {}','graphics');
  Reject(Vertex,'vertex vec4 main() {}','without returning');
  Reject(Fragment,'fragment void main() {uint x = vertexIndex;}','unknown name');
  Reject(Fragment,'fragment void first() {} vertex vec4 second() {return vec4(0);}','one entry point');

  // Reusing the compiler replaces all interface fields and stage-specific state.
  Compile(Vertex,'kernel(8) void main() {}',TGUSLTarget.Metal);
  Check((Vertex.Reflection.Stage=TGUSLStage.Compute) and (length(Vertex.Reflection.Inputs)=0) and
        (length(Vertex.Reflection.Outputs)=0) and (Vertex.Reflection.WorkgroupSize[0].Value=8),'Stale reflection');
  Compile(Fragment,'fragment void main() {}',TGUSLTarget.Metal);
  Match(false,'Expected a compiled vertex');
 finally
  Fragment.Free;
  Vertex.Free;
 end;
end;

procedure TestTopologies(const aMesh,aFragment:TGUSLCompiler;const aTarget:TGUSLTarget;const aSuffix:string);
const MeshHeader='spec uint groupSize=4; out(2) perPrimitive flat uint material[]; mesh(groupSize) ';
      MeshBody='(maxVertices=2,maxPrimitives=1) void main(){setMeshOutputs(2,1); material[0]=groupID.x; primitiveIndices[0]=';
var Message_:string;
begin
 Message_:='';
 Compile(aMesh,MeshHeader+'lines'+MeshBody+'uvec2(0,1);}',aTarget);
 aFragment.Capabilities:=[TGUSLCapability.MeshShader];
 aFragment.Version:=aMesh.Version;
 Compile(aFragment,'in(2) perPrimitive flat uint material; fragment void main() {}',aTarget);
 Check(aMesh.Reflection.Outputs[0].PerPrimitive and (aMesh.Reflection.Topology=TGUSLTopology.Lines),'Per-primitive line output');
 Check(aMesh.Reflection.WorkgroupSize[0].SpecID=0,'Specialized mesh workgroup');
 Check(GUSLCheckGraphicsInterface(aMesh.Reflection,aFragment.Reflection,Message_),Message_);
 if aTarget=TGUSLTarget.SPIRV then begin
  SaveModule('lines'+aSuffix+'.spv',aMesh);
  SaveModule('primitivefrag'+aSuffix+'.spv',aFragment);
 end else begin
  Check(Pos('output.set_primitive(i, primitive)',aMesh.MSL)>0,'Metal primitive attributes');
  SaveMetal('lines.metal',aMesh.MSL);
  SaveMetal('primitivefrag.metal',aFragment.MSL);
 end;
 Compile(aFragment,'in(2) flat uint material; fragment void main() {}',aTarget);
 Check(not GUSLCheckGraphicsInterface(aMesh.Reflection,aFragment.Reflection,Message_),'Per-primitive mismatch');
 Compile(aMesh,MeshHeader+'points'+MeshBody+'0u;}',aTarget);
 Check(aMesh.Reflection.Topology=TGUSLTopology.Points,'Point topology');
 if aTarget=TGUSLTarget.SPIRV then begin
  SaveModule('points'+aSuffix+'.spv',aMesh);
 end else begin
  SaveMetal('points.metal',aMesh.MSL);
 end;
end;

procedure TestMesh;
var Task,Mesh,Fragment:TGUSLCompiler;
    Library_:TGUSLLibrary;
    Target:TGUSLTarget;
    Version:TGUSLSPIRVVersion;
    Message_,Suffix:string;
    MeshSource,DirectSource:UTF8String;
begin
 Task:=TGUSLCompiler.Create;
 Mesh:=TGUSLCompiler.Create;
 Fragment:=TGUSLCompiler.Create;
 Library_:=TGUSLLibrary.Create;
 try
  Library_.Add('surface',LoadSource('surface.gusl'));
  Task.ModuleSource:=Library_.Resolve;
  Mesh.ModuleSource:=Library_.Resolve;
  Fragment.ModuleSource:=Library_.Resolve;
  Task.Capabilities:=[TGUSLCapability.TaskShader];
  Mesh.Capabilities:=[TGUSLCapability.MeshShader];
  MeshSource:=LoadSource('triangle.mesh.gusl');
  DirectSource:=StringReplace(StringReplace(MeshSource,'payload DrawPayload draw;','',[]),'draw.ids[i]','0u',[]);
  for Target:=TGUSLTarget.SPIRV to TGUSLTarget.Metal do begin
   for Version:=TGUSLSPIRVVersion.SPIRV14 to high(Version) do begin
    if (Target=TGUSLTarget.Metal) and (Version<>high(Version)) then begin
     continue;
    end;
    Mesh.Version:=Version;
    Task.Version:=Version;
    Suffix:=IntToStr(ord(Version));
    Compile(Task,LoadSource('triangle.task.gusl'),Target);
    Compile(Mesh,MeshSource,Target);
    Compile(Fragment,LoadSource('triangle.frag.gusl'),Target);
    Check(GUSLCheckTaskMeshInterface(Task.Reflection,Mesh.Reflection,Message_),Message_);
    Check(GUSLCheckGraphicsInterface(Mesh.Reflection,Fragment.Reflection,Message_),Message_);
    Check((Mesh.Reflection.MaxVertices=3) and (Mesh.Reflection.MaxPrimitives=1) and
          (Task.Reflection.PayloadSize=12) and (Mesh.Reflection.PayloadType='DrawPayload'),'Mesh metadata');
    if Target=TGUSLTarget.SPIRV then begin
     SaveModule('mesh'+Suffix+'.spv',Mesh);
     SaveModule('task'+Suffix+'.spv',Task);
    end else begin
     SaveMetal('mesh.metal',Mesh.MSL);
     Check(Pos('[[object]]',Task.MSL)>0,'Metal object entry');
     Check(Pos('[[mesh]]',Mesh.MSL)>0,'Metal mesh entry');
     SaveMetal('task.metal',Task.MSL);
    end;
    Compile(Mesh,DirectSource,Target);
    Check(not GUSLCheckTaskMeshInterface(Task.Reflection,Mesh.Reflection,Message_),'Payload mismatch');
    Check(GUSLCheckGraphicsInterface(Mesh.Reflection,Fragment.Reflection,Message_),Message_);
    if Target=TGUSLTarget.SPIRV then begin
     SaveModule('direct'+Suffix+'.spv',Mesh);
    end else begin
     SaveMetal('direct.metal',Mesh.MSL);
    end;
    Compile(Mesh,'import surface; struct Attributes {vec2 point; vec3 tint;}; in(4) Attributes a; out Surface b; '+
                 'vertex vec4 main(){b.color=a.tint; b.objectID=0u; return vec4(a.point,0,1);}',Target);
    Check((Mesh.Reflection.Inputs[1].Name='a.tint') and (Mesh.Reflection.Inputs[1].Location=5),'Vertex input block');
    Check(GUSLCheckGraphicsInterface(Mesh.Reflection,Fragment.Reflection,Message_),Message_);
    Compile(Fragment,'import surface; struct MRT {vec4 color; uint id;}; in Surface f; out MRT target; '+
                     'fragment void main(){Surface v=f; target.color=vec4(v.color,1); target.id=v.objectID;}',Target);
    Check(GUSLCheckGraphicsInterface(Mesh.Reflection,Fragment.Reflection,Message_),Message_);
    if Target=TGUSLTarget.SPIRV then begin
     SaveModule('blockvert'+Suffix+'.spv',Mesh);
     SaveModule('blockfrag'+Suffix+'.spv',Fragment);
    end else begin
     SaveMetal('blockvert.metal',Mesh.MSL);
     SaveMetal('blockfrag.metal',Fragment.MSL);
    end;
    TestTopologies(Mesh,Fragment,Target,Suffix);
   end;
  end;
  Task.Version:=TGUSLSPIRVVersion.SPIRV13;
  Reject(Task,LoadSource('triangle.task.gusl'),'SPIR-V 1.4');
  Mesh.Capabilities:=[];
  Reject(Mesh,MeshSource,'MeshShader');
  Mesh.Capabilities:=[TGUSLCapability.MeshShader];
  Reject(Mesh,'import surface; out Surface b[]; out(1) float duplicate[]; mesh(1) points(maxVertices=1,maxPrimitives=1) void m() {}','Duplicate');
  Reject(Mesh,StringReplace(MeshSource,'draw.ids[i];','draw.ids[i]; draw.ids[i]=1u;',[]),'assigned');
  Reject(Mesh,StringReplace(MeshSource,'draw.ids[i];','draw.ids;',[]),'indexed');
  Reject(Mesh,StringReplace(MeshSource,'setMeshOutputs(3u, 1u)','setMeshOutputs(4u, 1u)',[]),'maxVertices');
  Reject(Mesh,StringReplace(MeshSource,'setMeshOutputs(3u, 1u);','',[]),'precede');
  Reject(Mesh,StringReplace(MeshSource,'setMeshOutputs(3u, 1u);','setMeshOutputs(3,1); setMeshOutputs(3,1);',[]),'more than once');
  Reject(Mesh,StringReplace(MeshSource,'setMeshOutputs(3u, 1u);','if(groupID.x==0u){setMeshOutputs(3,1);}',[]),'precede');
  Compile(Mesh,'void counts(){setMeshOutputs(3,1);} mesh(3) triangles(maxVertices=3,maxPrimitives=1) void main()'+
               '{if(groupID.x==0u){return;} counts(); for(uint i=0u;i<3u;++i){meshPosition[i]=vec4(0);} }',TGUSLTarget.SPIRV);
  Reject(Mesh,StringReplace(MeshSource,'vec4(p, 0, 1)','meshPosition[0]',[]),'write-only');
  Reject(Mesh,'fragment void main(){setMeshOutputs(0,0);}','mesh entry');
  Reject(Task,'kernel(1) void main(){emitMeshTasks(1,1,1);}','task entry');
  Reject(Fragment,'struct B{vec3 v;}; in B a; in B b; fragment void main(){}','Duplicate');
  Reject(Fragment,'struct B{vec3 v;}; in B a; fragment void main(){a.v=vec3(1);}','assigned');
  Task.Version:=TGUSLSPIRVVersion.SPIRV15;
  Compile(Task,'struct P{float ids[3];}; payload P p; task(1) void m(){emitMeshTasks(1,1,1);}',TGUSLTarget.SPIRV);
  Compile(Mesh,MeshSource,TGUSLTarget.SPIRV);
  Check(not GUSLCheckTaskMeshInterface(Task.Reflection,Mesh.Reflection,Message_),'Payload field type mismatch at equal size');
 finally
  Library_.Free;
  Fragment.Free;
  Mesh.Free;
  Task.Free;
 end;
end;

// The same logical descriptors have stage-local Metal slots and OpenGL sampler uniforms.
procedure TestResources;
var Compiler:TGUSLCompiler;
    Version:TGUSLSPIRVVersion;
    Layout:TGUSLReflection;
    FragmentSource,ComputeSource:TGUSLUTF8String;
    Target:TGUSLTarget;
begin

 Compiler:=TGUSLCompiler.Create;
 try
  FragmentSource:=LoadSource('textured.frag.gusl');
  ComputeSource:=LoadSource('textured.comp.gusl');
  Layout:=Compiler.Reflection;
  for Version:=low(Version) to high(Version) do begin
   Compiler.Version:=Version;
   Compile(Compiler,FragmentSource,TGUSLTarget.SPIRV);
   SaveModule('samplefrag'+IntToStr(ord(Version))+'.spv',Compiler);
   Compile(Compiler,ComputeSource,TGUSLTarget.SPIRV);
   SaveModule('samplecomp'+IntToStr(ord(Version))+'.spv',Compiler);
   Compile(Compiler,LoadSource('control.frag.gusl'),TGUSLTarget.SPIRV);
   SaveModule('control'+IntToStr(ord(Version))+'.spv',Compiler);
   Compile(Compiler,LoadSource('textures.frag.gusl'),TGUSLTarget.SPIRV);
   SaveModule('textures'+IntToStr(ord(Version))+'.spv',Compiler);
  end;

  Compiler.GLSLVersion:=TGUSLGLSLVersion.GLSL430;
  for Target:=low(Target) to high(Target) do begin
   Compile(Compiler,LoadSource('control.frag.gusl'),Target);
   if Target=TGUSLTarget.Metal then begin
    SaveMetal('control.metal',Compiler.MSL);
   end else if Target=TGUSLTarget.GLSL then begin
    SaveMetal('control.frag',Compiler.GLSL);
   end;
   Compile(Compiler,LoadSource('textures.frag.gusl'),Target);
   Check((Layout.Bindings[4].TextureType.Shape=TGUSLTextureShape.TextureCubeArray) and
         Layout.Bindings[4].TextureType.Shadow,'Cube array comparison sampler');
   Check((Layout.Bindings[5].TextureType.Base=TGUSLBase.UInt) and
         (Layout.Bindings[6].TextureType.Base=TGUSLBase.Int),'Integer sampled and storage textures');
   Check(Layout.SamplingPairs[4].Sampler=-1,'Samplerless texture query');
   if Target=TGUSLTarget.Metal then begin
    SaveMetal('textures.metal',Compiler.MSL);
   end else if Target=TGUSLTarget.GLSL then begin
    SaveMetal('textures.frag',Compiler.GLSL);
   end;
   Compile(Compiler,FragmentSource,Target);
   Check((length(Layout.Bindings)=4) and (length(Layout.SamplingPairs)=3),'Resource and pair counts');
   Check((Layout.Bindings[0].Kind=TGUSLBindingKind.CombinedImageSampler) and
         (Layout.Bindings[0].DescriptorSet=3) and (Layout.Bindings[0].Binding=19),'Combined image binding');
   Check((Layout.Bindings[0].SamplerIndex=0) and (Layout.Bindings[0].TextureIndex=0),'Combined Metal slots');
   Check((Layout.Bindings[1].TextureIndex=1) and (Layout.Bindings[1].SamplerIndex=-1),'Separate texture slot');
   Check((Layout.Bindings[3].SamplerIndex=2) and (Layout.Bindings[3].TextureIndex=-1),'Separate sampler slot');
   if Target=TGUSLTarget.Metal then begin
    Check(pos('[[texture(1)]]',Compiler.MSL)>0,'Metal texture argument');
    Check(pos('[[sampler(2)]]',Compiler.MSL)>0,'Metal sampler argument');
    SaveMetal('samplefrag.metal',Compiler.MSL);
   end;
   Compile(Compiler,ComputeSource,Target);
   Check((Layout.Bindings[0].DescriptorSet=0) and (Layout.Bindings[0].Binding=1),'Automatic binding skips later explicit slot');
   Check((Layout.Bindings[0].BufferIndex=0) and (Layout.MSLPushBufferIndex=1),'Dense buffer and push slots');
   if Target=TGUSLTarget.Metal then begin
    SaveMetal('samplecomp.metal',Compiler.MSL);
   end;
  end;

  Reject(Compiler,'buffer(2,7) float a[]; sampler2D(2,7) b; fragment void main(){}','Duplicate descriptor');
  Reject(Compiler,'sampler2D t; kernel(1) void main(){sample(t,vec2(0));}','Implicit LOD');
  Reject(Compiler,'texture2D t; sampler s; fragment void main(){sample(t,t,vec2(0));}','Expected a sampler');
  Reject(Compiler,'sampler s; fragment void main(){auto value=s;}','sampling operation');
  Reject(Compiler,'sampler(0,4294967295u) s; fragment void main(){}','descriptor number');
  Reject(Compiler,'kernel(1) void main(){discard;}','fragment');
  Reject(Compiler,'kernel(1) void main(){auto dx=dFdx(1.0);}','fragment');
  Reject(Compiler,'kernel(1) void main(){switch(1){case 0: continue;}}','continue');
  Reject(Compiler,'kernel(1) void main(){switch(1u){case -1: break;}}','uint range');
  Reject(Compiler,'kernel(1) void main(){switch(1){default: break; default: break;}}','Duplicate switch');
  Reject(Compiler,'samplerCube t; fragment void main(){texelFetch(t,ivec3(0),0);}','texelFetch');
  Reject(Compiler,'sampler2DArray t; fragment void main(){sampleGrad(t,vec3(0),vec3(1),vec3(1));}','sampleGrad');
  Reject(Compiler,'T f<T,T>(T a){return a;} kernel(1) void main(){}','Duplicate type parameter');
  Compiler.CollectDiagnostics:=true;
  Reject(Compiler,'kernel(1) void main(){firstMissing();secondMissing();}','firstMissing');
  Check((Compiler.Diagnostics.Count=2) and (pos('secondMissing',Compiler.Diagnostics[1].MessageText)>0),'Semantic recovery');
  Reject(Compiler,'kernel(1) void main(){float a=; float b=;}','expression');
  Check(Compiler.Diagnostics.Count=2,'Syntax recovery');
  Compile(Compiler,'kernel(1) void main(){}',TGUSLTarget.SPIRV);
  Check(Compiler.Diagnostics.Count=0,'A successful compile clears old diagnostics');
 finally
  FreeAndNil(Compiler);
 end;

end;

procedure TestResourceLayouts;
var Compiler:TGUSLCompiler;
    Source,Tables,Variant:TGUSLUTF8String;
    Layout:TGUSLBlockLayout;
    Binding:TGUSLBindingInfo;
    Member:TGUSLBlockMemberInfo;
    Target:TGUSLTarget;
    Version:TGUSLSPIRVVersion;
    ExpectedStride:TGUSLInt32;
begin

 Compiler:=TGUSLCompiler.Create;
 try
  Source:=LoadSource('resources.comp.gusl');
  Tables:=LoadSource('tables.comp.gusl');
  Compiler.GLSLVersion:=TGUSLGLSLVersion.GLSL430;
  for Layout:=TGUSLBlockLayout.STD140 to TGUSLBlockLayout.Scalar do begin
   Compiler.Capabilities:=[];
   if Layout=TGUSLBlockLayout.STD430 then begin
    Compiler.Capabilities:=[TGUSLCapability.UniformBufferStandardLayout];
   end else if Layout=TGUSLBlockLayout.Scalar then begin
    Compiler.Capabilities:=[TGUSLCapability.ScalarBlockLayout];
   end;
   Variant:=Source;
   if Layout=TGUSLBlockLayout.Scalar then begin
    Variant:=StringReplace(Source,'Params scene','scalar Params scene',[]);
   end;
   for Target:=low(Target) to high(Target) do begin
    if (Target=TGUSLTarget.GLSL) and (Layout=TGUSLBlockLayout.Scalar) then begin
     Check(not Compiler.Compile(Variant,Target),'Scalar UBO accepted for desktop GLSL');
     continue;
    end;
    Compile(Compiler,Variant,Target);
    Binding:=Compiler.Reflection.Bindings[0];
    Check((Binding.Kind=TGUSLBindingKind.UniformBuffer) and (Binding.BlockLayout=Layout),'Uniform layout');
    ExpectedStride:=4;
    if Layout=TGUSLBlockLayout.STD140 then begin
     ExpectedStride:=16;
    end;
    Check(Binding.Block.Members[0].ArrayStride=ExpectedStride,'Host array stride');
    Check(Binding.Block.Members[1].Offset=ExpectedStride*2,'Matrix offset');
    Check((Compiler.Reflection.Bindings[2].Kind=TGUSLBindingKind.StorageImage) and
          (Compiler.Reflection.Bindings[2].Access=TGUSLAccess.WriteOnly),'Image access');
    if Target=TGUSLTarget.SPIRV then begin
     SaveModule(GUSLBlockLayoutNames[Layout]+'.spv',Compiler);
    end else if Target=TGUSLTarget.Metal then begin
     SaveMetal(GUSLBlockLayoutNames[Layout]+'.metal',Compiler.MSL);
    end else begin
     SaveMetal(GUSLBlockLayoutNames[Layout]+'.comp',Compiler.GLSL);
    end;
   end;
  end;
  Compiler.Capabilities:=[];
  Variant:=LoadSource('block-layout.comp.gusl');
  for Target:=low(Target) to high(Target) do begin
   Compile(Compiler,Variant,Target);

   // Array stride and matrix order describe the bytes the host supplies.
   Binding:=Compiler.Reflection.Bindings[0];
   Member:=Binding.Block.Members[0];
   Check(((Member.Offset=32) and (Member.ArrayStride=32)) and
         ((Member.MatrixStride=16) and not Member.RowMajor),'Column-major uniform matrix array');
   Member:=Binding.Block.Members[1];
   Check(((Member.Offset=96) and (Member.MatrixStride=16)) and Member.RowMajor,'Row-major uniform matrix');
   Binding:=Compiler.Reflection.Bindings[1];
   Check(((Binding.ElementStride=0) and (Binding.Block.Members[0].Offset=32)) and
         (Binding.Block.Members[1].Offset=80),'Explicit storage block offsets');
   Member:=Binding.Block.Members[2];
   Check(((Member.Offset=96) and (Member.ArrayLength=-1)) and
         ((Member.ArrayStride=8) and (Member.ArrayStrides[1]=4)),'Unsized array of pairs');

   case Target of
    TGUSLTarget.SPIRV:begin
     SaveModule('block-layout.comp.spv',Compiler);
    end;
    TGUSLTarget.Metal:begin
     SaveMetal('block-layout.comp.metal',Compiler.MSL);
    end;
    TGUSLTarget.GLSL:begin
     SaveMetal('block-layout.comp',Compiler.GLSL);
    end;
    else begin
    end;
   end;
  end;
  Reject(Compiler,StringReplace(Variant,'align=32','align=24',[]),'power of two');
  Reject(Compiler,StringReplace(Variant,'offset=16','offset=3',[]),'Unaligned');
  Reject(Compiler,StringReplace(Variant,'offset=80','offset=32',[]),'Overlapping');
  Reject(Compiler,StringReplace(Variant,'uint count;','uint count[];',[]),'last member');
  Reject(Compiler,StringReplace(Variant,'mat2x3 rows;','mat2x3 rows[];',[]),'storage block');
  Compile(Compiler,StringReplace(Variant,'offset=80','offset=0120u',[]),TGUSLTarget.SPIRV);
  Check(Compiler.Reflection.Bindings[1].Block.Members[1].Offset=80,'Octal block offset');
  Reject(Compiler,StringReplace(Variant,'offset=80','offset=080',[]),'Invalid octal digit');

  Variant:=LoadSource('nested-order.comp.gusl');
  for Target:=low(Target) to high(Target) do begin
   Compile(Compiler,'uniform std140 SceneBlock { mat3 basis; } Scene; '+
           'kernel(1) void main(){mat3 m=Scene.basis;}',Target);
   Check(Compiler.Reflection.Bindings[0].Name='Scene','Named block and named instance');
   Compile(Compiler,'uniform std140 { mat3 basis; } Scene; buffer std430 Values {float tail[];}; '+
           'kernel(1) void main(){if(tail.length()>0) tail[0]=Scene.basis[0].x;}',Target);
   Check((length(Compiler.Reflection.Bindings)=2) and
         ((Compiler.Reflection.Bindings[0].Name='Scene') and (Compiler.Reflection.Bindings[1].Name='Values')),
         'Block reflection uses the instance name or the block name');
   Compile(Compiler,Variant,Target);
   Binding:=Compiler.Reflection.Bindings[0];
   Member:=Binding.Block.Members[0].Members[0];
   Check(((Member.ArrayStride=48) and (Member.Members[1].Offset=32)) and
         not Member.Members[0].RowMajor,'Column-major struct array in STD140');
   Member:=Binding.Block.Members[1].Members[0];
   Check(((Member.ArrayStride=64) and (Member.Members[1].Offset=48)) and
         Member.Members[0].RowMajor,'Row-major struct array in STD140');
   Binding:=Compiler.Reflection.Bindings[1];
   Member:=Binding.Block.Members[2].Members[0];
   Check(((Member.ArrayStride=32) and (Member.Members[1].Offset=24)) and
         (Binding.Block.Members[2].Offset=112),'Row-major struct array in STD430');
   case Target of
    TGUSLTarget.SPIRV:begin
     SaveModule('nested-order.comp.spv',Compiler);
    end;
    TGUSLTarget.Metal:begin
     SaveMetal('nested-order.comp.metal',Compiler.MSL);
    end;
    TGUSLTarget.GLSL:begin
     SaveMetal('nested-order.comp',Compiler.GLSL);
    end;
    else begin
    end;
   end;
  end;
  Variant:='uniform(0,0) std140 Params { float gain; } params; fragment void main(){fragDepth=params.gain;}';
  for Target:=low(Target) to high(Target) do begin
   Compile(Compiler,Variant,Target);
   Binding:=Compiler.Reflection.Bindings[0];
   Check(((Binding.Kind=TGUSLBindingKind.UniformBuffer) and (Binding.DescriptorSet=0)) and
         ((Binding.Binding=0) and (Binding.Block.Members[0].Name='gain')),'Explicit uniform block binding');
  end;
  Reject(Compiler,'uniform std140 {mat3 basis;}; kernel(1) void main(){}','name');
  Reject(Compiler,'layout(std140,binding=1) buffer; kernel(1) void main(){}','cannot specify a binding');
  Reject(Compiler,'layout(column_major) out(0) vec4 color; fragment void main(){}','uniform or buffer');
  Variant:='layout(column_major) buffer; buffer mat2x3 first[]; layout(row_major) buffer; '+
           'buffer mat2x3 second[]; layout(column_major) uniform; uniform(0,2) mat2x3 basis; '+
           'kernel(1) void main(){first[0]=basis; second[0]=first[0];}';
  for Target:=low(Target) to high(Target) do begin
   Compile(Compiler,Variant,Target);
   Check((Compiler.Reflection.Bindings[0].ElementStride=32) and (Compiler.Reflection.Bindings[1].ElementStride=24),
         'Following storage buffers inherit column-major and row-major defaults in declaration order');
   Check(not Compiler.Reflection.Bindings[2].Block.RowMajor,'Shorthand uniform matrix storage order');
   case Target of
    TGUSLTarget.SPIRV:begin
     SaveModule('layout-defaults.comp.spv',Compiler);
    end;
    TGUSLTarget.Metal:begin
     SaveMetal('layout-defaults.comp.metal',Compiler.MSL);
    end;
    TGUSLTarget.GLSL:begin
     SaveMetal('layout-defaults.comp',Compiler.GLSL);
    end;
    else begin
    end;
   end;
  end;
  Reject(Compiler,'uniform Block {uint a;}; kernel(1) void main(){uint b=Block.a;}','unknown name');
  Reject(Compiler,'uniform Block {uint a;}; kernel(1) void main(){a=3u;}','cannot be assigned');
  Reject(Compiler,'buffer Block {uint a;}; buffer Other {uint a;}; kernel(1) void main(){}','Duplicate block member');
  Compile(Compiler,'buffer Block {uint a;}; kernel(1) void main(){a=1u; {uint a=2u; a++;} a++;}',TGUSLTarget.SPIRV);

  Compile(Compiler,'struct Row {mat2 m[2];}; struct Block {Row rows[3];}; uniform Block block; '+
          'buffer float output[]; kernel(1) void main(){output[0]=block.rows[globalID.x].m[1][0].x;}',TGUSLTarget.SPIRV);
  Binding:=Compiler.Reflection.Bindings[0];
  Check((Binding.Block.Members[0].ArrayStride=64) and (Binding.Block.Members[0].Members[0].ArrayStride=32) and
        (Binding.Block.Members[0].Members[0].MatrixStride=16) and
        not Binding.Block.Members[0].Members[0].RowMajor,'Column-major nested matrix arrays');
  SaveModule('nested.spv',Compiler);
  Compiler.Capabilities:=[TGUSLCapability.CooperativeMatrix,TGUSLCapability.Int8,TGUSLCapability.VulkanMemoryModelDeviceScope];
  Variant:='buffer volatile uint words[]; uimage2D coherent r32ui image; shared uint leftTile[64]; shared uint rightTile[64]; '+
           'shared int product[256]; kernel(32) void main(){coopMatMulI8(leftTile[0],rightTile[0],product[0],16u,16u,16u); '+
           'words[0]=words[1]+imageLoad(image,ivec2(0)).x; imageStore(image,ivec2(0),uvec4(atomicAdd(words[1],1u)));}';
  Compile(Compiler,Variant,TGUSLTarget.SPIRV);
  SaveModule('coherent-matrix.spv',Compiler);

  // The same element is copied, updated by member, passed by reference and accessed atomically.
  for Layout:=TGUSLBlockLayout.STD140 to TGUSLBlockLayout.Packed_ do begin
   Compiler.Capabilities:=[TGUSLCapability.ScalarBlockLayout];
   Variant:='struct Tile { float weights[2]; vec3 color; uint count; }; '+
            'buffer '+GUSLBlockLayoutNames[Layout]+' Tile tiles[]; '+
            'void swap(inout vec2 value){value=value.yx;} '+
            'kernel(1) void main(){uint i=globalID.x; Tile tile=tiles[i]; tiles[i+1u]=tile; '+
            'tiles[i].weights[1]+=1.0; swap(tiles[i].color.zx); atomicAdd(tiles[i].count,1u);}';

   for Target:=low(Target) to high(Target) do begin
    if (Layout in [TGUSLBlockLayout.Shared_,TGUSLBlockLayout.Packed_]) and (Target<>TGUSLTarget.GLSL) then begin
     Check(not Compiler.Compile(Variant,Target),'Driver-defined layout accepted outside desktop GLSL');
     continue;
    end else if (Layout=TGUSLBlockLayout.Scalar) and (Target=TGUSLTarget.GLSL) then begin
     Check(not Compiler.Compile(Variant,Target),'Scalar storage layout accepted for desktop GLSL');
     continue;
    end;

    Compile(Compiler,Variant,Target);
    Binding:=Compiler.Reflection.Bindings[0];
    Check(Binding.BlockLayout=Layout,'Reflected storage block layout');
    case Layout of
     TGUSLBlockLayout.STD140:begin
      Check((Binding.ElementStride=48) and (Binding.Block.Members[1].Offset=32),'STD140 storage struct');
     end;
     TGUSLBlockLayout.STD430:begin
      Check((Binding.ElementStride=32) and (Binding.Block.Members[1].Offset=16),'STD430 storage struct');
     end;
     TGUSLBlockLayout.Scalar:begin
      Check((Binding.ElementStride=24) and (Binding.Block.Members[1].Offset=8),'Scalar storage struct');
     end;
     else begin
      Check((Binding.ElementStride=-1) and (Binding.Block.Members[0].ArrayStride=-1) and
            (Binding.Block.Members[1].Offset=-1),'OpenGL linked-program reflection required');
     end;
    end;

    case Target of
     TGUSLTarget.SPIRV:begin
      SaveModule('storage-'+GUSLBlockLayoutNames[Layout]+'.spv',Compiler);
     end;
     TGUSLTarget.Metal:begin
      SaveMetal('storage-'+GUSLBlockLayoutNames[Layout]+'.metal',Compiler.MSL);
     end;
     TGUSLTarget.GLSL:begin
      SaveMetal('storage-'+GUSLBlockLayoutNames[Layout]+'.comp',Compiler.GLSL);
     end;
     else begin
     end;
    end;
   end;
  end;

  for Layout:=TGUSLBlockLayout.STD140 to TGUSLBlockLayout.STD430 do begin
   Variant:='struct Grid {float rows[2][3];}; uniform '+GUSLBlockLayoutNames[Layout]+' Grid grid; '+
            'buffer float output[]; kernel(1) void main(){output[0]=grid.rows[1][globalID.x];}';
   Compiler.Capabilities:=[TGUSLCapability.UniformBufferStandardLayout];
   if Layout=TGUSLBlockLayout.STD140 then begin
    ExpectedStride:=16;
   end else begin
    ExpectedStride:=4;
   end;
   for Target:=low(Target) to high(Target) do begin
    Compile(Compiler,Variant,Target);
    Binding:=Compiler.Reflection.Bindings[0];
    Member:=Binding.Block.Members[0];
    Check(((length(Member.ArrayDimensions)=2) and (Member.ArrayDimensions[0]=2)) and
          (Member.ArrayDimensions[1]=3),'Uniform grid dimensions');
    Check(((length(Member.ArrayStrides)=2) and (Member.ArrayStrides[0]=(3*ExpectedStride))) and
          (Member.ArrayStrides[1]=ExpectedStride),'Uniform grid strides');

    case Target of
     TGUSLTarget.SPIRV:begin
      SaveModule('grid-'+GUSLBlockLayoutNames[Layout]+'.spv',Compiler);
     end;
     TGUSLTarget.Metal:begin
      SaveMetal('grid-'+GUSLBlockLayoutNames[Layout]+'.metal',Compiler.MSL);
     end;
     TGUSLTarget.GLSL:begin
      SaveMetal('grid-'+GUSLBlockLayoutNames[Layout]+'.comp',Compiler.GLSL);
     end;
     else begin
     end;
    end;
   end;
  end;
  Compiler.Capabilities:=[];
  Reject(Compiler,'image2D writeonly r32ui target; kernel(1) void main(){auto value=imageLoad(target,ivec2(0));}','writeonly');
  Reject(Compiler,'image2D readonly rgba8 target; kernel(1) void main(){imageStore(target,ivec2(0),vec4(0));}','readonly');
  Reject(Compiler,StringReplace(Source,'Params scene','std430 Params scene',[]),'std430');
  Reject(Compiler,Tables,'Descriptor');
  Compiler.MSLArgumentBuffers:=true;
  Compile(Compiler,Source,TGUSLTarget.Metal);
  Check((Compiler.Reflection.Bindings[0].ArgumentID=14) and (Compiler.Reflection.Bindings[1].ArgumentBufferIndex=1),'Metal argument mapping');
  SaveMetal('arguments.metal',Compiler.MSL);
  Compiler.MSLArgumentBuffers:=false;

  // The number of descriptors and the number of tail elements in each bound range are independent.
  Source:=LoadSource('storage-instances.comp.gusl');
  Compiler.Capabilities:=[];
  Reject(Compiler,Source,'DescriptorIndexing');
  Compiler.Capabilities:=[TGUSLCapability.DescriptorIndexing];
  Variant:=StringReplace(Source,'items[2]','items[]',[]);
  Variant:=StringReplace(Variant,'items.length()','2',[]);
  Variant:=StringReplace(Variant,'banks[2][2]','banks[][2]',[]);
  Variant:=StringReplace(Variant,'banks.length()','2',[]);
  for Version:=low(Version) to high(Version) do begin
   Compiler.Version:=Version;
   Compile(Compiler,Source,TGUSLTarget.SPIRV);
   SaveModule('storage-instances'+IntToStr(ord(Version))+'.spv',Compiler);
   Compile(Compiler,Variant,TGUSLTarget.SPIRV);
   SaveModule('storage-runtime'+IntToStr(ord(Version))+'.spv',Compiler);
   Compile(Compiler,LoadSource('storage-lanes.comp.gusl'),TGUSLTarget.SPIRV);
   SaveModule('storage-lanes'+IntToStr(ord(Version))+'.spv',Compiler);
  end;
  Compile(Compiler,Source,TGUSLTarget.Metal);
  Binding:=Compiler.Reflection.Bindings[0];
  Check((Binding.DescriptorSet=2) and (Binding.Binding=7) and (Binding.DescriptorLength=2),'Storage descriptor coordinates');
  Check((Binding.MSLElementLengthID=1) and (Compiler.Reflection.MSLBufferLengthsIndex=-1),'Per-instance Metal tail length');
  Binding:=Compiler.Reflection.Bindings[2];
  Check((Binding.DescriptorLength=4) and (length(Binding.DescriptorDimensions)=2) and
        ((Binding.DescriptorDimensions[0]=2) and (Binding.DescriptorDimensions[1]=2)),'Block array shape');
  Check(Binding.MSLElementLengthID=-1,'Fixed-size block acquired a Metal length field');
  SaveMetal('storage-instances.comp.metal',Compiler.MSL);
  Compile(Compiler,Variant,TGUSLTarget.Metal);
  Check(Compiler.Reflection.Bindings[0].DescriptorLength=-1,'Runtime storage descriptor array');
  SaveMetal('storage-runtime.comp.metal',Compiler.MSL);
  Compile(Compiler,LoadSource('storage-lanes.comp.gusl'),TGUSLTarget.Metal);
  SaveMetal('storage-lanes.comp.metal',Compiler.MSL);

  Compile(Compiler,Source,TGUSLTarget.GLSL);
  Check((Compiler.Reflection.Bindings[0].BufferIndex=0) and (Compiler.Reflection.Bindings[1].BufferIndex=2),'Consecutive SSBO ranges');
  SaveMetal('storage-instances.comp',Compiler.GLSL);
  Check(not Compiler.Compile(Variant,TGUSLTarget.GLSL),'Desktop GLSL accepted an unsized storage block array');
  Check(pos('fixed descriptor count',Compiler.ErrorMessage)>0,Compiler.ErrorMessage);
  Reject(Compiler,StringReplace(Source,'banks[0].length()','banks[index++].length()',[]),'side effects');
  Reject(Compiler,StringReplace(Source,'banks[index - 1u][0].tag','banks[index].tag',[]),'one index per');
  Reject(Compiler,StringReplace(Source,'banks[index - 1u][0].tag','banks[2][0].tag',[]),'outside');
  Reject(Compiler,StringReplace(Source,'banks[index - 1u][0].tag','banks[0][-1].tag',[]),'outside');
  Reject(Compiler,StringReplace(Source,'banks[2][2]','banks[2][]',[]),'outer');
  Reject(Compiler,StringReplace(Source,'items[2]','items[]',[]),'length()');
  Reject(Compiler,StringReplace(Source,'items[0].head','items.head',[]),'requires an index');
  Reject(Compiler,'buffer readonly B {uint v;} b[2]; kernel(1) void main(){b[0].v=1u;}','readonly');
  Reject(Compiler,'buffer writeonly B {uint v;} b[2]; kernel(1) void main(){uint v=b[0].v;}','writeonly');
  Compile(Compiler,'buffer writeonly B {uint v[];} b[2]; kernel(1) void main(){b[0].v[0]=uint(b[1].v.length());}',TGUSLTarget.SPIRV);

  for Version:=low(Version) to high(Version) do begin
   Compiler.Version:=Version;
   Compile(Compiler,Tables,TGUSLTarget.SPIRV);
   SaveModule('tables'+IntToStr(ord(Version))+'.spv',Compiler);
  end;
  Compile(Compiler,Tables,TGUSLTarget.Metal);
  Check((Compiler.Reflection.Bindings[1].DescriptorLength=-1) and (Compiler.Reflection.MSLPushBufferIndex=3),'Runtime image table');
  SaveMetal('tables.metal',Compiler.MSL);
  Compile(Compiler,Tables,TGUSLTarget.GLSL);
  SaveMetal('tables.comp',Compiler.GLSL);
 finally
  FreeAndNil(Compiler);
 end;

end;

// Exercise wide constants, signed and unsigned conversion, specialization and atomic capabilities.
procedure TestWideIntegers;
const MixedLayout='struct Inner { uint64 wide; uint tail; }; struct Params { uint tag; Inner entries[2]; uint footer; }; '+
                  'struct Transform { mat3 basis[2]; }; uniform scalar Params params; buffer readonly Transform transforms[]; '+
                  'buffer uint64 outputWords[]; kernel(1) void main(){outputWords[0]=params.entries[1].wide+uint64(transforms[0].basis[0][0].x);}';
var Compiler:TGUSLCompiler;
    Version:TGUSLSPIRVVersion;
    Target:TGUSLTarget;
    Block:TGUSLBlockMemberInfo;
    Source,Atomics:TGUSLUTF8String;
begin

 Compiler:=TGUSLCompiler.Create;
 try
  Source:=LoadSource('wide.comp.gusl');
  Atomics:=LoadSource('atomics64.comp.gusl');
  Reject(Compiler,Source,'Int64');
  Compiler.Capabilities:=[TGUSLCapability.Int64];
  Reject(Compiler,'kernel(1) void main(){auto x=18446744073709551616ul;}','too large');
  Reject(Compiler,'kernel(1) void main(){auto x=0x10000000000000000ul;}','too large');
  Reject(Compiler,Atomics,'SharedInt64Atomics');
  Compiler.Capabilities:=[TGUSLCapability.Int64,TGUSLCapability.SharedInt64Atomics];
  Reject(Compiler,Atomics,'StorageBufferInt64Atomics');
  Compiler.Capabilities:=[TGUSLCapability.Int64,TGUSLCapability.SharedInt64Atomics,TGUSLCapability.StorageBufferInt64Atomics];
  Compiler.GLSLVersion:=TGUSLGLSLVersion.GLSL450;
  for Version:=low(Version) to high(Version) do begin
   Compiler.Version:=Version;
   Compile(Compiler,Source,TGUSLTarget.SPIRV);
   SaveModule('wide'+IntToStr(ord(Version))+'.spv',Compiler);
   Compile(Compiler,Atomics,TGUSLTarget.SPIRV);
   SaveModule('atomics64'+IntToStr(ord(Version))+'.spv',Compiler);
  end;
  for Target:=TGUSLTarget.Metal to TGUSLTarget.GLSL do begin
   Compile(Compiler,Source,Target);
   Check((Compiler.Reflection.Bindings[0].Block.Members[1].Offset=32) and
         (Compiler.Reflection.Bindings[0].Block.Members[1].ArrayStride=32),'64-bit UBO array layout');
   if Target=TGUSLTarget.GLSL then begin
    SaveMetal('wide.comp',Compiler.GLSL);
    Compile(Compiler,Atomics,Target);
    SaveMetal('atomics64.comp',Compiler.GLSL);
   end else begin
    SaveMetal('wide.metal',Compiler.MSL);
    Check(not Compiler.Compile(Atomics,Target),'Invalid Metal wide atomic');
    Compile(Compiler,'buffer uint64 x[]; kernel(1) void main(){atomicMax(x[0],10ul);}',Target);
    SaveMetal('atomics64.metal',Compiler.MSL);
   end;
  end;

  // A 32-bit field before a nested array of 64-bit structs requires both leading and trailing padding.
  Compiler.Capabilities:=[TGUSLCapability.Int64,TGUSLCapability.ScalarBlockLayout];
  for Target:=TGUSLTarget.SPIRV to TGUSLTarget.Metal do begin
   Compile(Compiler,MixedLayout,Target);
   Block:=Compiler.Reflection.Bindings[0].Block;
   Check((Block.Size=48) and (Block.Members[1].Offset=8),'Scalar nested struct alignment');
   Check((Block.Members[1].ArrayStride=16) and (Block.Members[2].Offset=40),'Scalar nested struct tail padding');
   Block:=Compiler.Reflection.Bindings[1].Block;
   Check((not Block.Members[0].RowMajor) and (Block.Members[0].MatrixStride=16),'Storage matrix column stride');
   Check((Block.Members[0].ArrayStride=48) and (Compiler.Reflection.Bindings[1].ElementStride=96),'Storage matrix array stride');
   if Target=TGUSLTarget.SPIRV then begin
    SaveModule('wide-scalar.spv',Compiler);
   end else begin
    SaveMetal('wide-scalar.metal',Compiler.MSL);
   end;
  end;
 finally
  FreeAndNil(Compiler);
 end;

end;

// Physical loads carry the minimum proven byte alignment of their address.
procedure CheckDeviceAddressAlignment(const aWords:TGUSLWords);
var Words:TGUSLWords;
    Word:TGUSLInt32;
    Message_:string;
begin
 Words:=copy(aWords,0,length(aWords));
 Word:=5;
 while Word<length(Words) do begin
  if ((Words[Word] and $ffff)=SpvOpLoad) and ((Words[Word] shr 16)=6) and
     (Words[Word+4]=SpvMemoryAccessAligned) then begin
   Words[Word+5]:=3;
   Check(not GUSLValidateSPIRV(Words,Message_),'A physical load accepted non-power-of-two alignment');
   Check(pos('alignment',Message_)>0,Message_);
   exit;
  end;
  inc(Word,Words[Word] shr 16);
 end;
 raise Exception.Create('Missing aligned physical load');
end;

// Both compilation paths use the same dispatch and host buffer layout.
procedure TestSharedIR;
var Compiler:TGUSLCompiler;
    Path:TGUSLCodegenPath;
    Source,Name:TGUSLUTF8String;
begin
 Compiler:=TGUSLCompiler.Create;
 try
  Source:=LoadSource('../ir/swap.comp.gusl');
  Compiler.Version:=TGUSLSPIRVVersion.SPIRV10;
  for Path:=low(TGUSLCodegenPath) to high(TGUSLCodegenPath) do begin
   Compiler.CodegenPath:=Path;
   if Path=TGUSLCodegenPath.SSA then begin
    Name:='swap-ssa';
   end else begin
    Name:='swap-direct';
   end;
   Compile(Compiler,Source,TGUSLTarget.Metal,false);
   SaveMetal(Name+'.metal',Compiler.MSL);
   Compile(Compiler,Source,TGUSLTarget.SPIRV,false);
   SaveModule(Name+'.spv',Compiler);
   Compile(Compiler,LoadSource('../ir/module-swap.comp.gusl'),TGUSLTarget.Metal,false);
   SaveMetal('module-'+Name+'.metal',Compiler.MSL);
   Compile(Compiler,LoadSource('../ir/module-swap.comp.gusl'),TGUSLTarget.SPIRV,false);
   SaveModule('module-'+Name+'.spv',Compiler);
  end;

  Compiler.CodegenPath:=TGUSLCodegenPath.SSA;
  Source:=LoadSource('../ir/signed.comp.gusl');
  Compile(Compiler,Source,TGUSLTarget.Metal);
  SaveMetal('signed32-ssa.metal',Compiler.MSL);
  Compile(Compiler,Source,TGUSLTarget.SPIRV);
  SaveModule('signed32-ssa.spv',Compiler);
 finally
  FreeAndNil(Compiler);
 end;
end;

procedure TestSignedArithmetic;
var Compiler:TGUSLCompiler;
    Library_:TGUSLLibrary;
    Source,Name:TGUSLUTF8String;
    Wide:boolean;
begin

 Compiler:=TGUSLCompiler.Create;
 Library_:=TGUSLLibrary.Create;
 try
  Compiler.ModuleSource:=Library_.Resolve;
  Compiler.Version:=TGUSLSPIRVVersion.SPIRV10;
  Source:=LoadSource('signed-arithmetic.comp.gusl');

  for Wide:=false to true do begin
   if Wide then begin
    Compiler.Capabilities:=[TGUSLCapability.Int64];
    Library_.Add('signed_operands','buffer i64vec2 values[];');
    Name:='signed64';
   end else begin
    Compiler.Capabilities:=[];
    Library_.Add('signed_operands',LoadSource('signed_operands.gusl'));
    Name:='signed32';
   end;

   Compile(Compiler,Source,TGUSLTarget.Metal);
   SaveMetal(Name+'.metal',Compiler.MSL);
   Compile(Compiler,Source,TGUSLTarget.SPIRV);
   SaveModule(Name+'.spv',Compiler);
   Compiler.Capabilities:=Compiler.Capabilities+[TGUSLCapability.Maintenance8];
   Compile(Compiler,Source,TGUSLTarget.SPIRV);
   SaveModule(Name+'-maintenance8.spv',Compiler);
  end;
 finally
  FreeAndNil(Library_);
  FreeAndNil(Compiler);
 end;

end;

// Device addresses have no descriptor bindings and can be passed as two words on a 32-bit integer profile.
procedure TestDeviceAddress;
const WideSource='buffer_reference(align=4) uint Words; push uint64 address; kernel(1) void main(){'+
                 'Words words=Words(address); uint v=load<uint>(address); store<uint>(uint64(words),v+words[0]);}';
      NodeSource='buffer_reference(align=8) readonly Node Nodes; buffer_reference(align=4) uint Words; '+
                 'struct Node { Nodes next; Words counters; }; push Nodes head; '+
                 'kernel(1) void main(){Nodes next=head[0].next; next[0].counters[2]+=1u;}';
      MatrixSource='buffer_reference(align=4) mat3 Matrices; push Matrices matrices; kernel(1) void main(){'+
                   'mat3 m=load<mat3>(uvec2(matrices)); matrices[1]=m; store<mat3>(uvec2(matrices),m);}';
      NarrowSource='buffer_reference(align=1) uint8 Bytes; push Bytes bytes; kernel(1) void main(){'+
                   'bytes[1]=load<uint8>(uvec2(bytes)); store<uint8>(uvec2(bytes),bytes[1]);}';
      ShortSource='push uvec2 addr; kernel(1) void main(){store<int16>(addr,load<int16>(addr));'+
                  'store<half>(addr,load<half>(addr));}';
      MeshSource='import positions; push Positions vertices; mesh(1) points(maxVertices=1,maxPrimitives=1) void main(){'+
                 'setMeshOutputs(1u,1u); meshPosition[0]=readPosition(vertices,0u); primitiveIndices[0]=0u;}';
      HitSource='import positions; struct RecordData { Positions vertices; }; shaderRecord RecordData recordData; '+
                'rayPayload in vec4 color; closestHit void main(){color=readPosition(recordData.vertices,uint(primitiveID));}';
var Compiler:TGUSLCompiler;
    Library_:TGUSLLibrary;
    Source:TGUSLUTF8String;
    Version:TGUSLSPIRVVersion;
    Target:TGUSLTarget;
begin

 Compiler:=TGUSLCompiler.Create;
 Library_:=TGUSLLibrary.Create;
 try
  Library_.Add('positions','buffer_reference(align=16) readonly vec4 Positions; '+
                           'vec4 readPosition(Positions vertices,uint index){return vertices[index];}');
  Compiler.ModuleSource:=Library_.Resolve;
  Source:=LoadSource('bda.comp.gusl');
  Reject(Compiler,Source,'BufferDeviceAddress');
  Compiler.Capabilities:=[TGUSLCapability.BufferDeviceAddress];
  Compiler.Version:=TGUSLSPIRVVersion.SPIRV10;
  Reject(Compiler,Source,'SPIR-V 1.3');
  for Version:=TGUSLSPIRVVersion.SPIRV13 to high(Version) do begin
   Compiler.Version:=Version;
   Compiler.Capabilities:=[TGUSLCapability.BufferDeviceAddress];
   Compile(Compiler,Source,TGUSLTarget.SPIRV);
   Check(length(Compiler.Reflection.Bindings)=0,'A buffer reference consumed a descriptor');
   Check(Compiler.Reflection.PushConstantSize=24,'Device address push constant layout');
   Check(length(Compiler.Reflection.BufferReferences)=3,'Buffer reference declaration count');
   Check((Compiler.Reflection.BufferReferences[0].Element.TypeName='Vertex') and
         (Compiler.Reflection.BufferReferences[0].Element.Members[1].Offset=12),'Physical vertex layout');
   Check(((Compiler.Reflection.BufferReferences[0].Alignment=16) and Compiler.Reflection.BufferReferences[0].ReadOnly) and
         (Compiler.Reflection.BufferReferences[0].ElementStride=16),'Physical vertex array stride and alignment');
   SaveModule('bda'+IntToStr(ord(Version))+'.spv',Compiler);
   CheckDeviceAddressAlignment(Compiler.Words);
   Compile(Compiler,NodeSource,TGUSLTarget.SPIRV);
   SaveModule('bdanodes'+IntToStr(ord(Version))+'.spv',Compiler);
   Compile(Compiler,MatrixSource,TGUSLTarget.SPIRV);
   SaveModule('bdamatrix'+IntToStr(ord(Version))+'.spv',Compiler);
   Compile(Compiler,'push uvec2 addr; vertex vec4 main(){return load<vec4>(addr);}',TGUSLTarget.SPIRV);
   SaveModule('bdavertex'+IntToStr(ord(Version))+'.spv',Compiler);
   if Version>=TGUSLSPIRVVersion.SPIRV14 then begin
    Compiler.Capabilities:=[TGUSLCapability.BufferDeviceAddress,TGUSLCapability.MeshShader];
    Compile(Compiler,MeshSource,TGUSLTarget.SPIRV);
    Check((length(Compiler.Reflection.BufferReferences)=1) and
          (Compiler.Reflection.BufferReferences[0].Name='Positions'),'Imported buffer reference reflection');
    SaveModule('bdamesh'+IntToStr(ord(Version))+'.spv',Compiler);
    Compiler.Capabilities:=[TGUSLCapability.BufferDeviceAddress,TGUSLCapability.RayTracingPipeline];
    Compile(Compiler,HitSource,TGUSLTarget.SPIRV);
    SaveModule('bdahit'+IntToStr(ord(Version))+'.spv',Compiler);
   end;
   Compiler.Capabilities:=[TGUSLCapability.BufferDeviceAddress,TGUSLCapability.StorageBuffer8Bit];
   Reject(Compiler,NarrowSource,'Int8');
   Compiler.Capabilities:=Compiler.Capabilities+[TGUSLCapability.Int8];
   Compile(Compiler,NarrowSource,TGUSLTarget.SPIRV);
   SaveModule('bdanarrow'+IntToStr(ord(Version))+'.spv',Compiler);
   Reject(Compiler,WideSource,'Int64');
   Compiler.Capabilities:=[TGUSLCapability.BufferDeviceAddress,TGUSLCapability.Int64,TGUSLCapability.StorageBuffer8Bit];
   Compile(Compiler,NarrowSource,TGUSLTarget.SPIRV);
   SaveModule('bdanarrowwide'+IntToStr(ord(Version))+'.spv',Compiler);
   Compiler.Capabilities:=[TGUSLCapability.BufferDeviceAddress,TGUSLCapability.StorageBuffer16Bit,
                           TGUSLCapability.Int16,TGUSLCapability.Float16];
   Compile(Compiler,ShortSource,TGUSLTarget.SPIRV);
   SaveModule('bdashort'+IntToStr(ord(Version))+'.spv',Compiler);
   Compiler.Capabilities:=[TGUSLCapability.BufferDeviceAddress,TGUSLCapability.StorageBuffer16Bit,TGUSLCapability.Int64];
   Compile(Compiler,ShortSource,TGUSLTarget.SPIRV);
   SaveModule('bdashortwide'+IntToStr(ord(Version))+'.spv',Compiler);
   Compiler.Capabilities:=[TGUSLCapability.BufferDeviceAddress,TGUSLCapability.Int64];
   Compile(Compiler,WideSource,TGUSLTarget.SPIRV);
   SaveModule('bdawide'+IntToStr(ord(Version))+'.spv',Compiler);
   Compiler.Capabilities:=Compiler.Capabilities+[TGUSLCapability.StorageBufferInt64Atomics];
   Compile(Compiler,'buffer_reference(align=8) uint64 Counts; push Counts counts; '+
                    'kernel(1) void main(){atomicAdd(counts[0],1ul);}',TGUSLTarget.SPIRV);
   SaveModule('bdaatomic64'+IntToStr(ord(Version))+'.spv',Compiler);
  end;
  for Target:=TGUSLTarget.Metal to TGUSLTarget.GLSL do begin
   Check(not Compiler.Compile(Source,Target),'Unexpected device address target');
   Check(pos('Vulkan SPIR-V',Compiler.ErrorMessage)>0,string(Compiler.ErrorMessage));
  end;
  Reject(Compiler,'buffer_reference(align=3) uint R; kernel(1) void main(){}','power of two');
  Reject(Compiler,'buffer_reference(align=4) uint64 R; kernel(1) void main(){}','largest scalar');
  Reject(Compiler,'buffer_reference(align=4) bool R; kernel(1) void main(){}','host-visible');
  Reject(Compiler,'buffer_reference(align=4) readonly uint R; push R p; kernel(1) void main(){p[1]=0u;}','readonly');
  Reject(Compiler,'buffer_reference(align=4) uint R; kernel(1) void main(){auto ref=R(5u);}','uint64 or uvec2');
  Reject(Compiler,'kernel(1) void main(){store<uint>(uvec2(0));}','2 positional arguments');
  Reject(Compiler,'buffer_reference(align=4) uint A; buffer_reference(align=4) uint B; push A p; '+
                  'kernel(1) void main(){B other=p;}','A');
  Reject(Compiler,'buffer_reference(align=4) uint R; buffer writeonly uvec2 addr[]; '+
                  'kernel(1) void main(){R(addr[0])[0]=1u;}','writeonly');
 finally
  FreeAndNil(Compiler);
  FreeAndNil(Library_);
 end;

end;

procedure TestDecimalRoundTrip;
const Patterns:array[0..6] of TGUSLUInt64=
       (
        $0000000000000001,$000fffffffffffff,$0010000000000000,$3fb999999999999a,
        $3ff0000000000000,$3ff0000000000001,$7fefffffffffffff
       );
var Bits,Parsed:TGUSLUInt64;
    Value:TGUSLDouble;
    Tokens:TGUSLTokens;
    Decimal:char;
begin
 Decimal:=DefaultFormatSettings.DecimalSeparator;
 try
  DefaultFormatSettings.DecimalSeparator:=',';
  for Bits in Patterns do begin
   Move(Bits,Value,SizeOf(Value));
   Tokens:=GUSLTokenize(GUSLFloatText(Value)+'LF');
   Check(Tokens[0].Kind=TGUSLTokenKind.DoubleLiteral,'Expected a binary64 literal');
   Move(Tokens[0].FloatValue,Parsed,SizeOf(Parsed));
   Check(Parsed=Bits,'Decimal round trip changed '+IntToHex(Bits,16));
  end;
  Bits:=TGUSLUInt64(1) shl 63;
  Move(Bits,Value,SizeOf(Value));
  Check(GUSLFloatText(Value)='-0.0','Signed zero in shader source');
 finally
  DefaultFormatSettings.DecimalSeparator:=Decimal;
 end;
end;

// Exercise the parser, descriptor reflection and emitted image type for every storage format.
procedure TestImageFormats;
var Compiler:TGUSLCompiler;
    Format:TGUSLImageFormat;
    Target:TGUSLTarget;
    Declarations,Statements,Source,ImageName,Prefix,FileName:TGUSLUTF8String;
    BindingIndex,FirstFormat:TGUSLInt32;
begin
 Compiler:=TGUSLCompiler.Create;
 try
  Compiler.Version:=TGUSLSPIRVVersion.SPIRV15;
  Compiler.GLSLVersion:=TGUSLGLSLVersion.GLSL460;
  Declarations:='';
  Statements:='';
  BindingIndex:=0;
  FirstFormat:=0;
  for Format:=low(Format) to TGUSLImageFormat.R8UI do begin
   case GUSLImageFormatBase(Format) of
    TGUSLBase.Int:begin
     Prefix:='i';
    end;
    TGUSLBase.UInt:begin
     Prefix:='u';
    end;
    else begin
     Prefix:='';
    end;
   end;
   ImageName:='target'+IntToStr(BindingIndex);
   Declarations:=Declarations+Prefix+'image2D writeonly '+GUSLImageFormatNames[Format]+' '+ImageName+';';
   Statements:=Statements+'imageStore('+ImageName+',ivec2(0),'+Prefix+'vec4(1));';
   inc(BindingIndex);
   if (BindingIndex=8) or (Format=TGUSLImageFormat.R8UI) then begin
    FileName:='formats-'+IntToStr(FirstFormat)+'.comp';
    Source:=Declarations+'kernel(1) void main(){'+Statements+'}';
    for Target:=low(Target) to high(Target) do begin
     Compile(Compiler,Source,Target);
     for BindingIndex:=0 to length(Compiler.Reflection.Bindings)-1 do begin
      Check(ord(Compiler.Reflection.Bindings[BindingIndex].ImageFormat)=(FirstFormat+BindingIndex),'Storage image format reflection');
     end;
     case Target of
      TGUSLTarget.SPIRV:begin
       SaveModule(FileName+'.spv',Compiler);
      end;
      TGUSLTarget.GLSL:begin
       SaveMetal(FileName,Compiler.GLSL);
      end;
      TGUSLTarget.Metal:begin
       SaveMetal(FileName+'.metal',Compiler.MSL);
      end;
      else begin
      end;
     end;
    end;
    Declarations:='';
    Statements:='';
    BindingIndex:=0;
    FirstFormat:=ord(Format)+1;
   end;
  end;
 finally
  Compiler.Free;
 end;
end;

procedure TestShaderOperations;
const OldIDNames:array[0..3] of string=('globalId','localId','groupId','subgroupId');
      Sources:array[0..18] of string=
       (
        'functions.frag','multisample.frag','image-atomics.comp','gather.frag','raster.frag',
        'clip.vert','interlock.frag','scans.comp','dimensions.frag','projected.frag','decompose.comp',
        'cube-images.comp','relational.comp','stage-arrays.vert','stage-arrays.frag','memory.comp','dual-source.frag',
        'draw.vert','draw.frag'
       );
var Compiler:TGUSLCompiler;
    Source:string;
    Target:TGUSLTarget;
begin
 Compiler:=TGUSLCompiler.Create;
 try
  Compiler.Capabilities:=[TGUSLCapability.SampleRateShading,TGUSLCapability.Multiview,TGUSLCapability.DescriptorIndexing,
                          TGUSLCapability.FragmentBarycentric,TGUSLCapability.ClipDistance,TGUSLCapability.FragmentSampleInterlock,
                          TGUSLCapability.SubgroupBasic,TGUSLCapability.SubgroupArithmetic,TGUSLCapability.SubgroupBallot,
                          TGUSLCapability.Float64,TGUSLCapability.DemoteToHelperInvocation,TGUSLCapability.StorageImageMultisample,
                          TGUSLCapability.DrawParameters,TGUSLCapability.ShaderOutputLayer,TGUSLCapability.ShaderOutputViewportIndex,
                          TGUSLCapability.Geometry,TGUSLCapability.CullDistance];
  Compiler.Version:=TGUSLSPIRVVersion.SPIRV15;
  Compiler.GLSLVersion:=TGUSLGLSLVersion.GLSL460;
  for Source in Sources do begin
   for Target:=low(Target) to high(Target) do begin
    Compile(Compiler,LoadSource(Source+'.gusl'),Target);
    case Target of
     TGUSLTarget.SPIRV:begin
      SaveModule(Source+'.spv',Compiler);
     end;
     TGUSLTarget.GLSL:begin
      SaveMetal(Source,Compiler.GLSL);
     end;
     TGUSLTarget.Metal:begin
      SaveMetal(Source+'.metal',Compiler.MSL);
     end;
     else begin
     end;
    end;
   end;
  end;
  Reject(Compiler,'out(0) mat2x3 basis; out(1) float x; vertex vec4 main(){return vec4(0);}','location');
  Reject(Compiler,'kernel(1) void main(){int value={1};}','initializer list');
  Compile(Compiler,'buffer uint output[]; kernel(1) void main(){output[globalID.x]=localID.x+groupID.x+subgroupID;}',TGUSLTarget.SPIRV);
  for Source in OldIDNames do begin
   Reject(Compiler,'kernel(1) void main(){auto value='+Source+';}','unknown name');
  end;
  Reject(Compiler,'int f(uint); float f(uint x){return 1.;} kernel(1) void main(){}','return type');
  Reject(Compiler,'uint f(const uint x){x=1u;return x;} kernel(1) void main(){}','assigned');
  Reject(Compiler,'int f(out int); int f(int x){return x;} kernel(1) void main(){}','qualifier');
  Reject(Compiler,'const int size=2; void f(int size){uint words[size];} kernel(1) void main(){}','constant expression');
  Reject(Compiler,'kernel(1) void main(){{const int size=2;} uint words[size];}','constant expression');
  Reject(Compiler,'kernel(1) void main(){mat2 value={1,2};}','matrix column');
  Reject(Compiler,'kernel(1) void main(){uint value[][]={{1u},{2u,3u}};}','initializer list');
  Reject(Compiler,'uint count; vec2 increment(){++count;return vec2(0);} vec2 indirect(){return increment();} '+
         'kernel(1) void main(){int size=indirect().length();}','side effects');
  Reject(Compiler,'in(1) flat dvec4 value; in(2) vec2 uv; fragment void main(){}','location');
  Source:='out(0) flat dvec4 wideValue; out(2) flat dmat2 basis; vertex vec4 main(){wideValue=dvec4(0);basis=dmat2(1);return vec4(0);}';
  Compile(Compiler,Source,TGUSLTarget.SPIRV);
  SaveModule('stage-double.vert.spv',Compiler);
  Compile(Compiler,Source,TGUSLTarget.GLSL);
  SaveMetal('stage-double.vert',Compiler.GLSL);
  Source:='vertex cull_distances(2) vec4 main(){cullDistance[1]=float(drawID);return vec4(0);}';
  Compile(Compiler,Source,TGUSLTarget.SPIRV);
  SaveModule('cull.vert.spv',Compiler);
  Compile(Compiler,Source,TGUSLTarget.GLSL);
  SaveMetal('cull.vert',Compiler.GLSL);
  Source:='out(0) uint samples; fragment void main(){samples=numSamples+uint(noise4(gl_DepthRange.diff).x)+uint(gl_MaxSamples);}';
  Compile(Compiler,Source,TGUSLTarget.GLSL);
  SaveMetal('sample-count.frag',Compiler.GLSL);
  Source:='out(0) vec4 pixel; fragment depth_less pixel_center_integer origin_upper_left void main(){'+
          'pixel=vec4(fragCoord.x,fragCoord.yzw);fragDepth=fragCoord.z*0.5;}';
  Compile(Compiler,Source,TGUSLTarget.SPIRV);
  SaveModule('coordinates.frag.spv',Compiler);
  Compile(Compiler,Source,TGUSLTarget.GLSL);
  SaveMetal('coordinates.frag',Compiler.GLSL);
  Compile(Compiler,Source,TGUSLTarget.Metal);
  Check(Pos('[[depth(less)]]',Compiler.MSL)>0,'Conservative depth mode');
  SaveMetal('coordinates.frag.metal',Compiler.MSL);
  // A fragment input struct is also needed when barycentrics are the only input.
  Compile(Compiler,'fragment void main(){fragDepth=baryCoordNoPersp.z;}',TGUSLTarget.Metal);
  Check(Pos('[[depth(any)]]',Compiler.MSL)>0,'A late fragment depth write lost its output');
  SaveMetal('bary-depth.frag.metal',Compiler.MSL);
  Compile(Compiler,'fragment early_fragment_tests void main(){fragDepth=baryCoord.z;}',TGUSLTarget.Metal);
  Check(Pos('[[depth(any)]]',Compiler.MSL)=0,'An early fragment depth write reached the output');
  SaveMetal('bary-early.frag.metal',Compiler.MSL);
  Source:='out(0) vec4 pixel; fragment void main(){pixel=vec4(baryCoord+baryCoordNoPersp,1.0);}';
  Compile(Compiler,Source,TGUSLTarget.SPIRV);
  SaveModule('bary-both.frag.spv',Compiler);
  Compile(Compiler,Source,TGUSLTarget.GLSL);
  SaveMetal('bary-both.frag',Compiler.GLSL);
  Check(not Compiler.Compile(Source,TGUSLTarget.Metal),'Metal accepted two barycentric inputs');
  Check(Pos('one barycentric input',Compiler.ErrorMessage)>0,string(Compiler.ErrorMessage));
  Compile(Compiler,LoadSource('subpass.frag.gusl'),TGUSLTarget.SPIRV);
  SaveModule('subpass.frag.spv',Compiler);
  Check((Compiler.Reflection.Bindings[0].Kind=TGUSLBindingKind.InputAttachment) and
        (Compiler.Reflection.Bindings[0].InputAttachmentIndex=3),'Vulkan input attachment reflection');
  Source:=LoadSource('ms-storage.comp.gusl');
  Compile(Compiler,Source,TGUSLTarget.SPIRV);
  SaveModule('ms-storage.comp.spv',Compiler);
  Compile(Compiler,Source,TGUSLTarget.GLSL);
  SaveMetal('ms-storage.comp',Compiler.GLSL);
  Check(not Compiler.Compile(Source,TGUSLTarget.Metal),'Metal accepted a writable multisample image');
  Compile(Compiler,'vertex vec4 main(){pointSize=1.0; return vec4(float(viewIndex));}',TGUSLTarget.SPIRV);
  SaveModule('view.vert.spv',Compiler);
  Source:=LoadSource('../glsl/feedback.vert.gusl');
  Check(not Compiler.Compile(Source,TGUSLTarget.SPIRV),'Transform feedback requires a Vulkan feature');
  Compiler.Capabilities:=Compiler.Capabilities+[TGUSLCapability.TransformFeedback];
  Compile(Compiler,Source,TGUSLTarget.SPIRV);
  SaveModule('feedback.vert.spv',Compiler);
  Check((Compiler.Reflection.Outputs[0].FeedbackBuffer=1) and (Compiler.Reflection.Outputs[1].FeedbackOffset=12) and
        (Compiler.Reflection.Outputs[2].FeedbackStride=4),'Vulkan transform feedback reflection');
  Check(not Compiler.Compile(Source,TGUSLTarget.Metal),'Metal accepted transform feedback');
  Source:=LoadSource('../glsl/counters.comp.gusl');
  Check(not Compiler.Compile(Source,TGUSLTarget.SPIRV),'Vulkan accepted an OpenGL atomic counter buffer');
  Check(not Compiler.Compile(Source,TGUSLTarget.Metal),'Metal accepted an OpenGL atomic counter buffer');
  Compile(Compiler,LoadSource('fp64.comp.gusl'),TGUSLTarget.SPIRV);
  Check((Compiler.Reflection.SpecConstants[0].Size=8) and
        (Compiler.Reflection.SpecConstants[0].DefaultBits64=TGUSLUInt64($bff0000000000001)),'FP64 specialization bits');
  Check(Compiler.Reflection.SpecConstants[1].DefaultBits64=TGUSLUInt64($bff0000000000000),
        'A widened float literal must retain its binary32 value');
  SaveModule('fp64.comp.spv',Compiler);
  Compile(Compiler,LoadSource('fp64.comp.gusl'),TGUSLTarget.GLSL);
  Check(pos('1.0000000000000002lf',Compiler.GLSL)>0,'GLSL binary64 literal lost precision');
  SaveMetal('fp64.comp',Compiler.GLSL);
  Check(not Compiler.Compile(LoadSource('fp64.comp.gusl'),TGUSLTarget.Metal),'Metal accepted a native double');
  Source:='out(0) vec4 pixel; fragment void main(){if(fragCoord.x<2){demote;} if(!isHelperInvocation()){pixel=vec4(1);}}';
  Compile(Compiler,Source,TGUSLTarget.SPIRV);
  SaveModule('demote.frag.spv',Compiler);
  Compile(Compiler,Source,TGUSLTarget.GLSL);
  SaveMetal('demote.frag',Compiler.GLSL);
  Reject(Compiler,'void f(out float x){x=1;} kernel(1) void main(){f(3.0);}','no such arguments');
  Reject(Compiler,'image2D readonly r32ui counts; kernel(1) void main(){imageAtomicAdd(counts,ivec2(0),1u);}','read-write');
 finally
  Compiler.Free;
 end;
end;

// Exercise the Vulkan-only shader operations and their feature diagnostics.
procedure TestParams;
const Offsets:array[0..7] of TGUSLInt32=(0,16,32,48,64,72,80,88);
var Compiler:TGUSLCompiler;
    Target:TGUSLTarget;
    Reflection:TGUSLReflection;
    Index:TGUSLInt32;
    Source:TGUSLUTF8String;
begin

 Compiler:=TGUSLCompiler.Create;
 try
  Reflection:=Compiler.Reflection;
  Source:=LoadSource('params.frag.gusl');
  for Target:=low(Target) to high(Target) do begin
   Compile(Compiler,Source,Target);
   Check(length(Reflection.Params)=8,'Missing parameter declarations');
   Check((length(Reflection.Bindings)=1) and (Reflection.Bindings[0].Block.Size=96),'Parameter block layout');
   for Index:=0 to high(Offsets) do begin
    Check(Reflection.Params[Index].Offset=Offsets[Index],'Parameter offset '+IntToStr(Index));
    Check(Reflection.Params[Index].BindingIndex=0,'Parameter binding');
    Check(Reflection.Params[Index].Color=(Index in [2,3]),'RGB and RGBA require an explicit color modifier');
   end;
   Check((Reflection.IndexOfParam('tint')=2) and (Reflection.IndexOfParam('unknown')=-1),'Parameter lookup');
   Check((Reflection.Params[0].Defaults[0]=1.0) and (Reflection.Params[0].Maximum=4.0),'Scalar default and range');
   Check((Reflection.Params[1].Defaults[0]=-1.0) and not Reflection.Params[1].HasRange,'Signed vector default');
   Check((Reflection.Params[3].Defaults[2]=0.75) and (Reflection.Params[3].Defaults[3]=0.5),'Nested RGBA default');
   Check((Reflection.Params[4].Defaults[0]=1.0) and (Reflection.Params[5].Defaults[1]=1.0),'Boolean defaults');
   Check((Reflection.Params[6].Minimum=-4.0) and (Reflection.Params[6].Defaults[0]=-2.0),'Integer range and default');
   Check(((not Reflection.Params[7].HasDefault) and Reflection.Params[7].HasRange) and
         ((Reflection.Params[7].Defaults[0]=-0.5) and (Reflection.Params[7].Defaults[1]=0.0)),'Implicit initial values');
   case Target of
    TGUSLTarget.SPIRV:begin
     SaveModule('params.frag.spv',Compiler);
    end;
    TGUSLTarget.Metal:begin
     SaveMetal('params.frag.metal',Compiler.MSL);
    end;
    TGUSLTarget.GLSL:begin
     SaveMetal('params.frag',Compiler.GLSL);
    end;
    else begin
    end;
   end;
  end;

  Compiler.MSLArgumentBuffers:=true;
  Compile(Compiler,Source,TGUSLTarget.Metal);
  Check((Reflection.Bindings[0].ArgumentBufferIndex=0) and (Reflection.Bindings[0].ArgumentID=0),'Parameter argument buffer');
  SaveMetal('params-arguments.frag.metal',Compiler.MSL);
  Compiler.MSLArgumentBuffers:=false;

  // Several colors and enough controls to exceed a typical push constant block.
  Source:='buffer(0,0) uint outputData[];';
  for Index:=1 to 128 do begin
   Source:=Source+'param color vec4 p'+IntToStr(Index)+';';
  end;
  Compile(Compiler,Source+'kernel(1) void main(){outputData[0]=uint(p128.a);}',TGUSLTarget.SPIRV);
  Check((length(Reflection.Params)=128) and (Reflection.Params[127].Offset=2032),'Large parameter block');
  Check((Reflection.Bindings[1].Binding=1) and (Reflection.PushConstantSize=0),'Explicit resource and parameter binding');

  Compile(Compiler,'const float gain=0.25; param vec3 color=vec3(gain); kernel(1) void main(){}',TGUSLTarget.SPIRV);
  Check((Reflection.Params[0].Defaults[2]=0.25) and not Reflection.Params[0].Color,'Ordinary parameter named color');
  Compile(Compiler,'param uint mask=uint(-1) in +0..4294967295u; param int bits=int(0xffffffffu); kernel(1) void main(){}',TGUSLTarget.SPIRV);
  Check((Reflection.Params[0].Defaults[0]=4294967295.0) and (Reflection.Params[1].Defaults[0]=-1.0),'Integer constructor defaults');
  Reject(Compiler,'param color vec2 tint; kernel(1) void main(){}','vec3 (RGB) or vec4 (RGBA)');
  Reject(Compiler,'param color ivec3 tint; kernel(1) void main(){}','vec3 (RGB) or vec4 (RGBA)');
  Reject(Compiler,'param mat3 basis; kernel(1) void main(){}','scalar or vector');
  Reject(Compiler,'param float one; param float two=one; kernel(1) void main(){}','constant');
  Reject(Compiler,'param float one; param float one; kernel(1) void main(){}','Duplicate');
  Reject(Compiler,'param float one in 0..; kernel(1) void main(){}','endpoint');
  Reject(Compiler,'param vec3 axis; kernel(1) void main(){axis.x=1;}','cannot be assigned');
  Check(length(Reflection.Params)=0,'Failed compile retained parameters');
 finally
  FreeAndNil(Compiler);
 end;

end;

// Two imports share controls. The entry and its helpers see one linked shader interface.
procedure TestModuleGlobals;
const Source='import visualizer; fragment void main(){pixel=shade(uv);}';
var Compiler:TGUSLCompiler;
    Library_:TGUSLLibrary;
    Reflection:TGUSLReflection;
    Target:TGUSLTarget;
    PushStorage:boolean;
    Name:string;
begin

 Compiler:=TGUSLCompiler.Create;
 Library_:=TGUSLLibrary.Create;
 try
  Library_.Add('controls','const float initial=1.5; push float time; param float speed=initial in 0..4; '+
                          'param color vec3 tint=vec3(1); param bvec2 channels=bvec2(true,false); spec uint passes=2u;');
  Library_.Add('inputs','import controls; in(0) vec2 uv; sampler2D previous;');
  Library_.Add('outputs','import controls; const float initialMix=initial; out(0) vec4 pixel; '+
                         'uniform(0,0) std140 Scene {float gain;} scene;');
  Library_.Add('visualizer','import inputs; import outputs; push uint beat; '+
                            'vec4 shade(vec2 p){return channels.x ? sample(previous,p)*vec4(tint,1)*scene.gain '+
                            '+vec4(speed*time+float(beat+passes)) : vec4(initialMix);}');
  Compiler.ModuleSource:=Library_.Resolve;
  Reflection:=Compiler.Reflection;

  for PushStorage:=false to true do begin
   Compiler.ParamsAsPushConstants:=PushStorage;
   if PushStorage then begin
    Name:='import-push.frag';
   end else begin
    Name:='import-uniform.frag';
   end;
   for Target:=low(Target) to high(Target) do begin
    Compile(Compiler,Source,Target);
    Check((length(Reflection.Inputs)=1) and (length(Reflection.Outputs)=1),'Imported fragment interface');
    Check((length(Reflection.SpecConstants)=1) and (length(Reflection.Params)=3),'Duplicate transitive import');
    Check((Reflection.Params[0].Defaults[0]=1.5) and Reflection.Params[1].Color,'Imported control metadata');
    Check((Reflection.PushConstants[0].Offset=0) and (Reflection.PushConstants[1].Offset=4),'Explicit push offsets');
    Check((Reflection.Bindings[0].Binding=1) and (Reflection.Bindings[1].Binding=0),'Explicit binding in sibling module');
    if PushStorage then begin
     Check((length(Reflection.Bindings)=2) and (length(Reflection.PushConstants)=5),'Push parameter storage');
     Check((Reflection.Params[0].BindingIndex=-1) and (Reflection.Params[0].PushConstantIndex=2),'Push parameter index');
     Check(((Reflection.Params[0].Offset=8) and (Reflection.Params[1].Offset=16)) and
           ((Reflection.Params[2].Offset=32) and (Reflection.PushConstantSize=40)),'Push parameter packing');
     Check(Reflection.PushConstants[4].TypeName='uvec2','Physical push type for boolean lanes');
    end else begin
     Check((length(Reflection.Bindings)=3) and (length(Reflection.PushConstants)=2),'Uniform parameter storage');
     Check((Reflection.Params[0].BindingIndex=2) and (Reflection.Params[0].PushConstantIndex=-1),'Uniform parameter index');
     Check((Reflection.Bindings[2].Binding=2) and (Reflection.Params[0].Offset=0),'Uniform parameter packing');
    end;
    case Target of
     TGUSLTarget.SPIRV:begin
      SaveModule(Name+'.spv',Compiler);
     end;
     TGUSLTarget.Metal:begin
      SaveMetal(Name+'.metal',Compiler.MSL);
     end;
     TGUSLTarget.GLSL:begin
      SaveMetal(Name,Compiler.GLSL);
     end;
    end;
   end;
  end;

  // The compute entry supplies the stage for imported workgroup and storage declarations.
  Library_.Add('work','spec uint count=4u; shared uint scratch[count]; buffer uint words[];');
  Compile(Compiler,'import work; kernel(count) void main(){scratch[localIndex]=count; words[localIndex]=scratch[localIndex];}',TGUSLTarget.SPIRV);
  SaveModule('import-work.comp.spv',Compiler);

  Library_.Add('work_mode','spirv_execution_mode(LocalSize, 4, 1, 1);');
  Compile(Compiler,'import work_mode; kernel(4) void main(){}',TGUSLTarget.SPIRV);
  SaveModule('import-mode.comp.spv',Compiler);
  Reject(Compiler,'import work_mode; kernel(2) void main(){}','must match');
  Check(Compiler.ErrorModule='work_mode','Diagnostic for an imported execution mode');

  Library_.Add('position','invariant gl_Position;');
  for Target:=low(Target) to high(Target) do begin
   Compile(Compiler,'import position; vertex vec4 main(){return vec4(1);}',Target);
   Check(Reflection.InvariantPosition,'Imported position invariant');
  end;

  // The Vulkan runner changes these controls between dispatches through the existing push range.
  Library_.Add('edit','buffer_reference(align=4) float Values; push Values results; '+
                      'param float gain; param bvec2 channels;');
  Compiler.ParamsAsPushConstants:=false;
  Compiler.AutoParamPushLimit:=24;
  Compiler.Capabilities:=[TGUSLCapability.BufferDeviceAddress];
  Compiler.Version:=TGUSLSPIRVVersion.SPIRV15;
  Compile(Compiler,'import edit; kernel(1) void main(){results[0]=channels.y ? gain : -gain;}',TGUSLTarget.SPIRV);
  Check((Reflection.Params[0].Offset=8) and (Reflection.Params[1].Offset=16),'Vulkan push readback offsets');
  SaveModule('import-edit.comp.spv',Compiler);

  Library_.Add('duplicate','import controls; param float speed;');
  Reject(Compiler,'import duplicate; kernel(1) void main(){}','Duplicate parameter');
  Check(Compiler.ErrorModule='duplicate','Diagnostic for an imported parameter');
  Library_.Add('collision','buffer(0,0) uint first[]; sampler2D(0,0) second;');
  Reject(Compiler,'import collision; fragment void main(){}','Duplicate descriptor');
  Check(Compiler.ErrorModule='collision','Diagnostic for an imported descriptor');
  Library_.Add('entry','vertex vec4 main(){return vec4(1);}');
  Reject(Compiler,'import entry; fragment void main(){}','entry point');
 finally
  FreeAndNil(Library_);
  FreeAndNil(Compiler);
 end;

end;

// Imported controls come after the complete explicit push layout, even when declared first.
procedure TestAutoParamPush;
const Source='import controls; struct View {mat2x3 basis; uint marker;}; '+
             'struct Frame {View view; float exposure;}; push Frame frame; push float level; '+
             'out(0) vec4 pixel; fragment void main(){pixel=vec4(tint,gain+frame.exposure+level);}';
var Compiler:TGUSLCompiler;
    Library_:TGUSLLibrary;
    Target:TGUSLTarget;
    Reflection:TGUSLReflection;

 // The target validators also check the emitted declarations and their layouts.
 procedure SaveOutput(const aName:string);
 begin
  case Target of
   TGUSLTarget.SPIRV:begin
    SaveModule(aName+'.spv',Compiler);
   end;
   TGUSLTarget.GLSL:begin
    SaveMetal(aName,Compiler.GLSL);
   end;
   TGUSLTarget.Metal:begin
    SaveMetal(aName+'.metal',Compiler.MSL);
   end;
   else begin
   end;
  end;
 end;

begin

 Compiler:=TGUSLCompiler.Create;
 Library_:=TGUSLLibrary.Create;
 try
  Library_.Add('controls','param color vec3 tint; param float gain;');
  Compiler.ModuleSource:=Library_.Resolve;
  Reflection:=Compiler.Reflection;

  for Target:=low(Target) to high(Target) do begin
   // The final scalar fits in the fourth lane after tint. A budget of 96 bytes is exact.
   Compiler.AutoParamPushLimit:=96;
   Compile(Compiler,Source,Target);
   Check((Reflection.PushConstantSize=96) and (length(Reflection.Bindings)=0),'Exact automatic push fit');
   Check((Reflection.Params[0].Offset=80) and (Reflection.Params[1].Offset=92),'Automatic push alignment');
   Check((Reflection.Params[0].PushConstantIndex=2) and (Reflection.Params[1].PushConstantIndex=3),'Automatic push indices');
   SaveOutput('auto-fit.frag');

   // One byte short moves both controls to the same UBO. The explicit fields still occupy 68 bytes.
   Compiler.AutoParamPushLimit:=95;
   Compile(Compiler,Source,Target);
   Check((Reflection.PushConstantSize=68) and (length(Reflection.Bindings)=1),'Automatic buffer fallback');
   Check((Reflection.Params[0].BindingIndex=0) and (Reflection.Params[1].BindingIndex=0),'Whole parameter block fallback');
   Check((Reflection.Params[0].PushConstantIndex=-1) and (Reflection.Params[1].PushConstantIndex=-1),'Fallback push indices');
   Check((Reflection.PushConstants[1].Offset=64) and Reflection.Params[0].Color,'Explicit layout and metadata after fallback');
   SaveOutput('auto-fallback.frag');

   // A budget smaller than the explicit fields still leaves their layout to the host.
   Compiler.AutoParamPushLimit:=1;
   Compile(Compiler,Source,Target);
   Check((Reflection.PushConstantSize=68) and (Reflection.Params[0].BindingIndex=0),'Explicit push fields exceed budget');
   Compiler.ParamsAsPushConstants:=true;
   Compile(Compiler,Source,Target);
   Check((Reflection.PushConstantSize=96) and (length(Reflection.Bindings)=0),'Forced push with a budget');
   Compiler.ParamsAsPushConstants:=false;
  end;
 finally
  FreeAndNil(Library_);
  FreeAndNil(Compiler);
 end;

end;

procedure TestVulkanFeatures;
var Compiler:TGUSLCompiler;
    Library_:TGUSLLibrary;
 procedure Module(const aName:string);
 begin
  Compile(Compiler,LoadSource(aName+'.gusl'),TGUSLTarget.SPIRV);
  SaveModule(aName+'.spv',Compiler);
 end;
begin

 Compiler:=TGUSLCompiler.Create;
 Library_:=TGUSLLibrary.Create;
 try
  Compiler.Version:=TGUSLSPIRVVersion.SPIRV15;
  Compiler.Capabilities:=[low(TGUSLCapability)..high(TGUSLCapability)];
  Module('vulkan-outputs.mesh');
  Module('vulkan-payload.task');
  Module('vulkan-atomics.comp');
  Module('vulkan-readback.comp');
  Module('vulkan-subgroups.comp');
  Module('vulkan-instructions.comp');
  Check(Compiler.EnableSPIRVCapability('StencilExportEXT'),'Missing stencil export capability');
  Module('spirv-stencil.frag');
  Module('spirv-matrix.comp');
  Module('spirv-query.comp');
  Module('spirv-attribute.rchit');
  Module('spirv-memory.comp');
  Compiler.Version:=TGUSLSPIRVVersion.SPIRV16;
  Check(Compiler.EnableSPIRVCapability('DenormPreserve'),'Missing denormal preservation capability');
  Module('spirv-modes.comp');
  Check(Compiler.EnableSPIRVCapability('TensorsARM'),'Missing tensor capability');
  Module('spirv-tensor.comp');
  Check((length(Compiler.Reflection.Bindings)=2) and (Compiler.Reflection.Bindings[0].Kind=TGUSLBindingKind.SPIRVResource),
        'The tensor descriptor is missing from reflection');
  Check((Compiler.Reflection.Bindings[0].DescriptorSet=1) and (Compiler.Reflection.Bindings[0].Binding=0),
        'The tensor descriptor has the wrong set or binding');
  Check((Compiler.Reflection.Bindings[0].DescriptorLength=2) and (Compiler.Reflection.Bindings[0].ElementTypeName='Tensor'),
        'The tensor array is missing its descriptor count or element type');
  Check(Compiler.EnableSPIRVCapability('TileImageColorReadAccessEXT'),'Missing tile image capability');
  Module('spirv-tile.frag');
  Compiler.Version:=TGUSLSPIRVVersion.SPIRV15;
  Module('vulkan-views.frag');

  // The host can look up all three shader names at a single physical binding.
  Check(length(Compiler.Reflection.Bindings)=5,'Image aliases disappeared from reflection');
  Check((Compiler.Reflection.Bindings[0].Binding=0) and (Compiler.Reflection.Bindings[2].Binding=0),'Image alias binding');
  Check(Compiler.Reflection.Bindings[3].ImageFormat=TGUSLImageFormat.Unknown,'Formatless image reflection');
  Reject(Compiler,'sampler2D(0,0) a[2]; samplerCube(0,0) b[3]; fragment void main(){}','Duplicate descriptor');
  Reject(Compiler,'kernel(4) void main(){subgroupClusteredAdd(1u,localIndex);}','power of two');
  Reject(Compiler,'buffer float x[]; kernel(1) void main(){atomicOr(x[0],1.0);}','integer storage');

  // An import contributes overloads. Its unused intrinsics require no device features.
  Library_.Add('clock_ops','spirv_instruction(OpReadClockKHR) uvec2 ticks(uint scope);');
  Compiler.ModuleSource:=Library_.Resolve;
  Compiler.Capabilities:=[];
  Compiler.SPIRVCapabilities:=nil;
  Reject(Compiler,LoadSource('spirv-stencil.frag.gusl'),'StencilExportEXT');
  Reject(Compiler,'spirv_execution_mode(UnknownModeEXT); fragment void main(){}','ExecutionMode');
  Reject(Compiler,'spirv_decorate(Binding,0) spirv_storage_class(UniformConstant) uint data; kernel(1) void main(){}','both DescriptorSet and Binding');
  Reject(Compiler,'spirv_execution_mode(LocalSize,2,1,1); kernel(1) void main(){}','match the entry point');
  Reject(Compiler,'spirv_type(OpIAdd) Bad; kernel(1) void main(){}','type declaration');
  Reject(Compiler,'spirv_decorate(BuiltIn, FakeEXT) out int x; fragment void main(){}','BuiltIn');
  Reject(Compiler,'spirv_storage_class(Function) uint x; kernel(1) void main(){}','local to a function');
  Reject(Compiler,'spirv_instruction(OpStore) uint wrong(uint value); kernel(1) void main(){}','returns void');
  Reject(Compiler,'spirv_instruction(OpLoad) float wrong(spirv_by_reference uint p); kernel(1) void main(){}','value type');
  Reject(Compiler,'spirv_instruction(OpRayQueryProceedKHR) uint wrong(uint p); kernel(1) void main(){}','query by reference');
  Reject(Compiler,'spirv_instruction(OpStore) void put(spirv_by_reference uint p,uint v); buffer readonly uint b[]; kernel(1) void main(){put(b[0],1u);}','read-only');
  Reject(Compiler,'spirv_instruction(OpLoad) uint get(spirv_by_reference uint p,spirv_literal uint mask); kernel(1) void main(){uint v=0u;get(v,2u);}','Missing operand');
  Reject(Compiler,'spirv_instruction(opcode=4477, capability=1) bool wrong(uint value); kernel(1) void main(){}','capability');
  Reject(Compiler,'spirv_instruction(opcode=4477, extension="SPV_fake") bool wrong(uint value); kernel(1) void main(){}','extension');
  Compile(Compiler,'import clock_ops; kernel(1) void main(){}',TGUSLTarget.Metal);
  Reject(Compiler,'import clock_ops; kernel(1) void main(){ticks(3u);}','ShaderSubgroupClock');
  Compiler.Capabilities:=[TGUSLCapability.ShaderSubgroupClock];
  Compile(Compiler,'import clock_ops; kernel(1) void main(){ticks(3u);}',TGUSLTarget.SPIRV);
  Reject(Compiler,'import clock_ops; kernel(1) void main(){ticks(1u);}','ShaderDeviceClock');
  Reject(Compiler,'import clock_ops; kernel(1) void main(){ticks(localIndex);}','constant');
  Reject(Compiler,'import clock_ops; kernel(1) void main(){ticks(2u);}','Subgroup (3)');
  Reject(Compiler,'spirv_instruction(OpReadClockKHR) uint bad(uint scope); kernel(1) void main(){}','result type');
  Reject(Compiler,'spirv_instruction(OpBitCount) uint bad(out uint x); kernel(1) void main(){}','input parameters');
  Reject(Compiler,'spirv_instruction(OpUnknown) uint bad(); kernel(1) void main(){}','Unknown SPIR-V');
  Reject(Compiler,'spirv_instruction(opcode=5296,capability=1) uvec4 bad(uint x); kernel(1) void main(){}','capability');
  Reject(Compiler,'spirv_instruction(OpBitCount) uint bad(uint x){return x;} kernel(1) void main(){}','ending in');
  Check(not Compiler.Compile('import clock_ops; kernel(1) void main(){ticks(3u);}',TGUSLTarget.Metal),'Metal accepted a SPIR-V instruction');
  Check(pos('Vulkan SPIR-V backend',Compiler.ErrorMessage)>0,string(Compiler.ErrorMessage));

  // The read and write capabilities are independent, including for a read-write declaration.
  Compiler.Capabilities:=[TGUSLCapability.StorageImageWriteWithoutFormat];
  Compile(Compiler,'uimage2D pixels; kernel(1) void main(){imageStore(pixels,ivec2(0),uvec4(1u));}',TGUSLTarget.SPIRV);
  Reject(Compiler,'uimage2D pixels; kernel(1) void main(){imageLoad(pixels,ivec2(0));}','StorageImageReadWithoutFormat');
  Reject(Compiler,'buffer float x[]; kernel(1) void main(){atomicAdd(x[0],1.0);}','ShaderBufferFloat32AtomicAdd');
 finally
  FreeAndNil(Library_);
  FreeAndNil(Compiler);
 end;

end;

begin
 TestSignedArithmetic;
 TestSharedIR;
 TestParams;
 TestModuleGlobals;
 TestAutoParamPush;
 TestVulkanFeatures;
 TestDecimalRoundTrip;
 TestImageFormats;
 TestShaderOperations;
 TestDeviceAddress;
 Test;
 TestFragmentCallGraph;
 TestWideIntegers;
 TestMesh;
 TestResources;
 TestResourceLayouts;
 writeln('graphics: passed');
end.
