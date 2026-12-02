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
     GUSL.ShaderLanguage.SPIRVSSA,
     GUSL.ShaderLanguage.SPIRVValidator,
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
             'uvec2 pair=uvec2(index,bias); if(odd){pair=uvec2(bias,index);}'+
             'value+=(pair+uvec2(1u)).x;'+
             'value+=odd ? ++step : (step+=3u); value+=step;'+
             'value+=true ? 0u : atomicAdd(data[index],1000u);'+
             'value+=false ? atomicAdd(data[index],2000u) : 0u;'+
             'uint left=1u; uint right=3u;'+
             'for(uint turn=0u;turn<index;turn++){'+
             'uint previous=left; left=right; right=previous+turn;'+
             'if(turn==2u){continue;} if(turn==5u){break;}'+
             'switch(turn&3u){case 0u: case 1u: left+=1u; break; default: right+=2u;}'+
             '} value+=left+right;'+
             'atomicAdd(data[index],value); barrier();'+
             'data[index]=data[index]+(4294967295u*4294967295u);'+
             '}';

const BaselineCount=4;
type TBaselineModules=array[0..BaselineCount-1] of TGUSLWords;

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

// Whether a phi in a loop header takes a value from its continue block.
function HasLoopPhi(const aWords:TGUSLWords):boolean;
var Offset,FirstPhi,PhiOffset,PairOffset:TGUSLInt32;
begin

 // The test loop has a continue block that branches directly back to the header.
 result:=false;
 Offset:=5;
 FirstPhi:=0;
 while Offset<length(aWords) do begin
  case aWords[Offset] and $ffff of
   SpvOpLabel:begin
    FirstPhi:=0;
   end;
   SpvOpPhi:begin
    if FirstPhi=0 then begin
     FirstPhi:=Offset;
    end;
   end;
   SpvOpLoopMerge:begin
    PhiOffset:=FirstPhi;
    while (PhiOffset<>0) and ((aWords[PhiOffset] and $ffff)=SpvOpPhi) do begin
     PairOffset:=PhiOffset+4;
     while PairOffset<(PhiOffset+(aWords[PhiOffset] shr 16)) do begin
      if aWords[PairOffset]=aWords[Offset+2] then begin
       result:=true;
       exit;
      end;
      inc(PairOffset,2);
     end;
     inc(PhiOffset,aWords[PhiOffset] shr 16);
    end;
   end;
   else begin
   end;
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

// Storage eligibility and phi edges in a module with known IDs and repeated switch targets.
procedure TestLocalStorage;
var Stream:TFileStream;
    Original,Promoted,Modified:TGUSLWords;
    Offset,PhiOffset,NextOffset,NextCount:TGUSLInt32;
    Message_:string;
begin

 // The assembly fixture includes a volatile access, an escaping pointer and a partial definition.
 Stream:=TFileStream.Create(IncludeTrailingPathDelimiter(ParamStr(1))+'storage.spv',fmOpenRead);
 try
  SetLength(Original,Stream.Size div SizeOf(TGUSLUInt32));
  Stream.ReadBuffer(Original[0],Stream.Size);
 finally
  FreeAndNil(Stream);
 end;
 Promoted:=GUSLPromoteSPIRVLocals(Original);
 Check(GUSLValidateSPIRV(Promoted,Message_),Message_);
 Check(CountOpcode(Promoted,SpvOpVariable)=3,'Unexpected number of retained locals');
 Check(CountOpcode(Promoted,SpvOpPhi)=1,'Expected one live join with differing inputs');
 SaveWords(IncludeTrailingPathDelimiter(ParamStr(1))+'storage-ssa.spv',Promoted);

 // The switch literals deliberately coincide with promoted IDs. The join has two distinct parents.
 PhiOffset:=0;
 Offset:=5;
 while Offset<length(Promoted) do begin
  case Promoted[Offset] and $ffff of
   SpvOpVariable:begin
    Check(Promoted[Offset+2] in [21,22,23],'Promoted a volatile, escaping or partially initialized local');
   end;
   SpvOpSwitch:begin
    Check((Promoted[Offset+3]=20) and (Promoted[Offset+5]=24),'Renamed a literal');
   end;
   SpvOpPhi:begin
    PhiOffset:=Offset;
    Check((Promoted[Offset] shr 16)=7,'Expected one incoming pair per distinct switch predecessor');
   end;
   else begin
   end;
  end;
  inc(Offset,Promoted[Offset] shr 16);
 end;

 // Corrupt each invariant independently, including a real label from outside the predecessor set.
 Modified:=Copy(Promoted);
 Modified[PhiOffset+4]:=Modified[PhiOffset+6];
 Check(not GUSLValidateSPIRV(Modified,Message_),'Validator accepted a repeated phi parent');
 Modified[PhiOffset+4]:=52;
 Check(not GUSLValidateSPIRV(Modified,Message_),'Validator accepted an unrelated phi parent');
 Modified:=Copy(Promoted);
 Modified[PhiOffset+3]:=9;
 Check(not GUSLValidateSPIRV(Modified,Message_),'Validator accepted a Boolean input to an integer phi');

 NextOffset:=PhiOffset+7;
 NextCount:=Promoted[NextOffset] shr 16;
 Move(Promoted[NextOffset],Modified[PhiOffset],NextCount*SizeOf(TGUSLUInt32));
 Move(Promoted[PhiOffset],Modified[PhiOffset+NextCount],7*SizeOf(TGUSLUInt32));
 Check(not GUSLValidateSPIRV(Modified,Message_),'Validator accepted a phi after a load');

end;

// The public compiler API carries the options across repeated compilations on all targets.
procedure Test;
var Compiler:TGUSLCompiler;
    Mode:TGUSLInt32;
    Target:TGUSLTarget;
    Prefix:string;
    SourceText:TGUSLUTF8String;
    Optimized:TGUSLWords;
    Baseline:TBaselineModules;
begin
 Compiler:=TGUSLCompiler.Create;
 try
  Check(((not Compiler.OptimizeAST) and not Compiler.OptimizeSPIRV) and not Compiler.OptimizeSPIRVSSA,
        'Optimization defaults');
  Compiler.GLSLVersion:=TGUSLGLSLVersion.GLSL430;
  for Mode:=0 to 7 do begin
   Compiler.OptimizeAST:=(Mode and 1)<>0;
   Compiler.OptimizeSPIRV:=(Mode and 2)<>0;
   Compiler.OptimizeSPIRVSSA:=(Mode and 4)<>0;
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
     if Compiler.OptimizeSPIRVSSA then begin
      Check(CountOpcode(Compiler.Words,SpvOpPhi)>0,'Missing SSA joins');
      Check(HasLoopPhi(Compiler.Words),'Missing a loop-carried phi value');
      Check(CountOpcode(Compiler.Words,SpvOpVariable)<CountOpcode(Baseline[Mode and 3],SpvOpVariable),'Local promotion');
      Check(CountOpcode(Compiler.Words,SpvOpLoad)<CountOpcode(Baseline[Mode and 3],SpvOpLoad),'Load elimination');
      Check(CountOpcode(Compiler.Words,SpvOpStore)<CountOpcode(Baseline[Mode and 3],SpvOpStore),'Store elimination');
     end else begin
      Check(CountOpcode(Compiler.Words,SpvOpPhi)=0,'Baseline emitted a phi');
      Baseline[Mode]:=Copy(Compiler.Words);
     end;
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

  // Switching SSA off on the same compiler restores the exact original module.
  Compiler.OptimizeAST:=false;
  Compiler.OptimizeSPIRV:=false;
  Compiler.OptimizeSPIRVSSA:=false;
  Check(Compiler.Compile(Source,TGUSLTarget.SPIRV),string(Compiler.ErrorMessage));
  Check((length(Compiler.Words)=length(Baseline[0])) and
        CompareMem(@Compiler.Words[0],@Baseline[0][0],length(Compiler.Words)*SizeOf(TGUSLUInt32)),'Baseline changed');

  // An unreachable branch still participates in type checking.
  Check(not Compiler.Compile('kernel(1) void main(){if(false){unknown=1;}}'),'Missing type diagnostic');
  Check(not Compiler.Compile('kernel(1) void main(){int x=0; ivec2 y=bvec2(true)?++x:0;}'),
        'Vector condition accepted a side effect');

 finally
  FreeAndNil(Compiler);
 end;
end;

begin
 TestLocalStorage;
 Test;
 writeln('optimizer: passed');
end.
