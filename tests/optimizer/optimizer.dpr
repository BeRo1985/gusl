(******************************************************************************
 *                                    GUSL                                    *
 ******************************************************************************
 *                         Version see GUSL.Version.inc                       *
 ******************************************************************************
 *                                zlib license                                *
 *============================================================================*
 *                                                                            *
 * Copyright (C) 2026-2026, Benjamin Rosseaux (benjamin@rosseaux.de)          *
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

program optimizer;
{$i GUSL.inc}

uses SysUtils,
     Classes,
     GUSL.Types,
     GUSL.ShaderLanguage.Types,
     GUSL.ShaderLanguage.SPIRV,
     GUSL.ShaderLanguage.SPIRVOptimizer,
     GUSL.ShaderLanguage;

// The same kernel contains live effects, a dead arithmetic chain and host-configurable inputs.
const Source='buffer uint data[]; push uint bias; spec uint lanes=2u; '+
             'kernel(lanes) void main(){'+
             'uint index=globalID.x; uint value=data[index];'+
             '(value*37u)^bias;'+
             'if(!(3u*7u==21u)){data[index]=77777u;}else{value+=2u*8u;}'+
             'if(lanes==2u){value+=bias;}'+
             'value+=uint(int(index)-(1-4))+(7u/0u)+((1u<<31u)>>31u);'+
             'bool taken=false && (atomicAdd(data[index],1u)>0u);'+
             'if((atomicAdd(data[index],1u)>0u) && false){value+=99u;}'+
             'if(taken){value+=1u;}'+
             'uint step=0u; bool odd=(index&1u)!=0u;'+
             'value+=odd ? ++step : (step+=3u); value+=step;'+
             'value+=true ? 0u : atomicAdd(data[index],1000u);'+
             'value+=false ? atomicAdd(data[index],2000u) : 0u;'+
             'atomicAdd(data[index],value); barrier();'+
             'data[index]=data[index]+(4294967295u*4294967295u);'+
             '}';

// A failed check identifies the transformation or interface that changed.
procedure Check(const aCondition:boolean;const aMessage:string);
begin
 if not aCondition then begin
  raise Exception.Create(aMessage);
 end;
end;

// Number of instructions of one opcode, excluding literals and embedded strings.
function CountOpcode(const aWords:TGUSLWords;const aOpcode:TGUSLUInt32):TGUSLInt32;
var Offset:TGUSLInt32;
begin
 result:=0;
 Offset:=5;
 while Offset<length(aWords) do begin
  if (aWords[Offset] and $ffff)=aOpcode then begin
   inc(result);
  end;
  inc(Offset,aWords[Offset] shr 16);
 end;
end;

// The generated modules can also be validated by the native toolchains.
procedure SaveText(const aFileName:string;const aText:TGUSLUTF8String);
var Stream:TFileStream;
begin
 Stream:=TFileStream.Create(aFileName,fmCreate);
 try
  Stream.WriteBuffer(aText[1],length(aText));
 finally
  FreeAndNil(Stream);
 end;
end;

// SPIR-V files contain the original little-endian word stream.
procedure SaveWords(const aFileName:string;const aWords:TGUSLWords);
var Stream:TFileStream;
    Bytes:TGUSLUInt8DynamicArray;
begin
 Bytes:=GUSLWordsToBytes(aWords);
 Stream:=TFileStream.Create(aFileName,fmCreate);
 try
  Stream.WriteBuffer(Bytes[0],length(Bytes));
 finally
  FreeAndNil(Stream);
 end;
end;

// The public compiler API carries the options across repeated compilations on all targets.
procedure Test;
var Compiler:TGUSLCompiler;
    Mode:TGUSLInt32;
    Target:TGUSLTarget;
    Prefix:string;
    SourceText:TGUSLUTF8String;
    Optimized:TGUSLWords;
begin
 Compiler:=TGUSLCompiler.Create;
 try
  Check((not Compiler.OptimizeAST) and (not Compiler.OptimizeSPIRV),'Optimization defaults');
  Compiler.GLSLVersion:=TGUSLGLSLVersion.GLSL430;
  for Mode:=0 to 3 do begin
   Compiler.OptimizeAST:=(Mode and 1)<>0;
   Compiler.OptimizeSPIRV:=(Mode and 2)<>0;
   Prefix:=IncludeTrailingPathDelimiter(ParamStr(1))+IntToStr(Mode);
   for Target:=low(TGUSLTarget) to high(TGUSLTarget) do begin
    if not Compiler.Compile(Source,Target) then begin
     raise Exception.Create(string(Compiler.ErrorMessage));
    end;

    Check(Compiler.Reflection.Bindings[0].Binding=0,'SSBO binding');
    Check(Compiler.Reflection.PushConstants[0].Offset=0,'Push offset');
    Check(Compiler.Reflection.SpecConstants[0].ID=0,'Specialization ID');
    Check(Compiler.Reflection.WorkgroupSize[0].SpecID=0,'Specialized workgroup size');

    if Target=TGUSLTarget.SPIRV then begin
     Check(CountOpcode(Compiler.Words,SpvOpControlBarrier)=1,'Workgroup barrier');
     Check(CountOpcode(Compiler.Words,SpvOpAtomicIAdd)=(5-(3*ord(Compiler.OptimizeAST))),'Unreachable atomic operations');
     Check(CountOpcode(Compiler.Words,SpvOpBitwiseXor)=ord(not Compiler.OptimizeSPIRV),'Dead SPIR-V result');
     Check(CountOpcode(Compiler.Words,SpvOpIMul)=(ord(not Compiler.OptimizeSPIRV)+(3*ord(not Compiler.OptimizeAST))),
           'Transitive multiplication dependencies');
     if Compiler.OptimizeSPIRV then begin
      Optimized:=GUSLOptimizeSPIRV(Compiler.Words);
      Check((length(Optimized)=length(Compiler.Words)) and
            CompareMem(@Optimized[0],@Compiler.Words[0],length(Optimized)*SizeOf(TGUSLUInt32)),'SPIR-V idempotence');
     end;
     SaveWords(Prefix+'.spv',Compiler.Words);
    end else begin
     if Target=TGUSLTarget.GLSL then begin
      SourceText:=Compiler.GLSL;
      SaveText(Prefix+'.comp',SourceText);
     end else begin
      SourceText:=Compiler.MSL;
      SaveText(Prefix+'.metal',SourceText);
     end;
     Check((pos('77777u',SourceText)=0)=Compiler.OptimizeAST,'Dead branch');
     Check((pos('16u',SourceText)>0)=Compiler.OptimizeAST,'Folded product');
    end;
   end;
  end;

  // An unreachable branch still participates in type checking.
  Check(not Compiler.Compile('kernel(1) void main(){if(false){unknown=1;}}'),'Missing type diagnostic');
  Check(not Compiler.Compile('kernel(1) void main(){int x=0; ivec2 y=bvec2(true)?++x:0;}'),
        'Vector condition accepted a side effect');

 finally
  FreeAndNil(Compiler);
 end;
end;

begin
 Test;
 writeln('optimizer: passed');
end.
