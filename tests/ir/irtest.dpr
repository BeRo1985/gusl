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

program irtest;
{$i GUSL.inc}

uses Classes,
     SysUtils,
     GUSL.Types,
     GUSL.ShaderLanguage.Types,
     GUSL.ShaderLanguage.Lexer,
     GUSL.ShaderLanguage.Syntax,
     GUSL.ShaderLanguage.Checker,
     GUSL.ShaderLanguage.IR,
     GUSL.ShaderLanguage.IR.Builder,
     GUSL.ShaderLanguage.IR.Module,
     GUSL.ShaderLanguage.IR.Verify,
     GUSL.ShaderLanguage.IR.Text,
     GUSL.ShaderLanguage.IR.Interpreter,
     GUSL.ShaderLanguage.GLSL,
     GUSL.ShaderLanguage.MSL,
     GUSL.ShaderLanguage.SPIRV,
     GUSL.ShaderLanguage.SPIRVValidator,
     GUSL.ShaderLanguage;

procedure Check(const aCondition:boolean;const aMessage:string);
begin
 if not aCondition then begin
  raise Exception.Create(aMessage);
 end;
end;

function Build(const aSource:TGUSLUTF8String):TGUSLIRFunction;
var Program_:TGUSLProgram;
begin
 Program_:=GUSLCheck(aSource,TGUSLOptions.Default);
 try
  result:=GUSLBuildIR(Program_);
 finally
  FreeAndNil(Program_);
 end;
end;

procedure ExpectInvalid(const aIR:TGUSLIRFunction;const aMessage:string);
begin
 try
  GUSLVerifyIR(aIR);
 except
  on Error:EGUSLError do begin
   Check(pos(aMessage,Error.Message)>0,Error.Message);
   exit;
  end;
 end;
 raise Exception.Create('Invalid IR accepted: '+aMessage);
end;

procedure CheckSwap(const aSource:TGUSLUTF8String);
const LaneCount=8;
var IR:TGUSLIRFunction;
    Buffers:TGUSLIRBuffers;
    GlobalID:TGUSLIRGlobalID;
    Dump:TGUSLUTF8String;
    Lane,WordIndex,SourceWord,Expected,Index,ID,Operand,Incoming:TGUSLInt32;
    Instruction:PGUSLIRInstruction;
    FoundCycle:boolean;
begin

 IR:=Build(aSource);
 try
  GUSLVerifyIR(IR);
  Dump:=GUSLIRDump(IR);
  Check((pos(' = phi [@',Dump)>0) and (pos(' continue @',Dump)>0),'IR dump is missing the loop or its incoming edges');
  if ParamStr(2)='--dump' then begin
   write(Dump);
  end;

  // The host chooses the source component directly from the parity of the invocation ID.
  SetLength(Buffers,1);
  SetLength(Buffers[0],LaneCount*4);
  for Lane:=0 to LaneCount-1 do begin
   for WordIndex:=0 to 3 do begin
    Buffers[0][(Lane*4)+WordIndex]:=((100*Lane)+(10*WordIndex))+1;
   end;
  end;
  GlobalID:=Default(TGUSLIRGlobalID);
  for Lane:=0 to LaneCount-1 do begin
   GlobalID[0]:=Lane;
   GUSLRunIR(IR,GlobalID,Buffers);
   for WordIndex:=0 to 3 do begin
    SourceWord:=WordIndex;
    if odd(Lane) then begin
     SourceWord:=SourceWord xor 2;
    end;
    Expected:=((100*Lane)+(10*SourceWord))+1;
    if (Lane<2) and (WordIndex<2) then begin
     inc(Expected);
    end else if (Lane>=2) and (WordIndex>=2) then begin
     inc(Expected,3);
    end;
    Check(Buffers[0][(Lane*4)+WordIndex]=TGUSLUInt32(Expected),'Interpreter swap mismatch');
   end;
  end;

  // Require two distinct live phis that refer to one another on the loop backedge.
  FoundCycle:=false;
  for ID:=0 to IR.ValueCount-1 do begin
   Instruction:=IR.Value(ID);
   if (Instruction^.Opcode=TGUSLIROp.Phi) and (Instruction^.Alias<0) then begin
    for Incoming in Instruction^.Arguments do begin
     Operand:=IR.Resolve(Incoming);
     if (Operand<>ID) and (IR.Value(Operand)^.Opcode=TGUSLIROp.Phi) then begin
      for Index:=0 to length(IR.Value(Operand)^.Arguments)-1 do begin
       FoundCycle:=FoundCycle or (IR.Resolve(IR.Value(Operand)^.Arguments[Index])=ID);
      end;
     end;
    end;
   end;
   if FoundCycle then begin
    break;
   end;
  end;
  Check(FoundCycle,'Expected a pair of mutually dependent phis');

  Operand:=Instruction^.Arguments[0];
  Instruction^.Arguments[0]:=ID;
  ExpectInvalid(IR,'dominate');
  Instruction^.Arguments[0]:=Operand;
  SetLength(Instruction^.Arguments,1);
  ExpectInvalid(IR,'operand count');
 finally
  FreeAndNil(IR);
 end;

end;

procedure CheckIntegers;
const Source='buffer readonly ivec3 inputs[]; buffer writeonly ivec3 outputs[]; kernel(1) void main(){'+
             'ivec3 a=inputs[0]; ivec3 b=inputs[1]; uint i=0u; bool active=true; while(active){'+
             'if(i==1u){outputs[i]=a%b; active=false;}else{outputs[i]=a/b;} i++;}}';
var IR:TGUSLIRFunction;
    Buffers:TGUSLIRBuffers;
    GlobalID:TGUSLIRGlobalID;
    Limited:boolean;
begin

 IR:=Build(Source);
 try
  GUSLVerifyIR(IR);
  GlobalID:=Default(TGUSLIRGlobalID);
  SetLength(Buffers,2);
  SetLength(Buffers[0],8);
  SetLength(Buffers[1],8);
  Buffers[0][0]:=$80000000;
  Buffers[0][1]:=TGUSLUInt32(-7);
  Buffers[0][2]:=7;
  Buffers[0][4]:=$ffffffff;
  Buffers[0][5]:=3;
  Buffers[0][6]:=0;
  Buffers[1][3]:=$abcdef01;
  Buffers[1][7]:=$abcdef02;
  GUSLRunIR(IR,GlobalID,Buffers);

  // The fourth word in each std430 ivec3 is padding and retains its sentinel.
  Check(((Buffers[1][0]=$80000000) and (Buffers[1][1]=TGUSLUInt32(-2))) and (Buffers[1][2]=0),'Signed quotient');
  Check(((Buffers[1][4]=0) and (Buffers[1][5]=$ffffffff)) and (Buffers[1][6]=0),'Signed remainder');
  Check((Buffers[1][3]=$abcdef01) and (Buffers[1][7]=$abcdef02),'std430 vector padding');

  Limited:=false;
  try
   GUSLRunIR(IR,GlobalID,Buffers,1);
  except
   on Error:EGUSLError do begin
    Limited:=pos('budget',Error.Message)>0;
   end;
  end;
  Check(Limited,'Interpreter block budget');

  SetLength(Buffers[0],4);
  Limited:=false;
  try
   GUSLRunIR(IR,GlobalID,Buffers);
  except
   on Error:EGUSLError do begin
    Limited:=pos('bounds',Error.Message)>0;
   end;
  end;
  Check(Limited,'Interpreter storage bounds');
 finally
  FreeAndNil(IR);
 end;

end;

procedure CheckDispatch;
const Source='buffer float data[]; push uint offset; push uint count; push float bias; '+
             'kernel(4) void main(){for(uint i=groupID.x*4u+localID.x;i<count;i+=groupCount.x*4u){'+
             'data[offset+i]=-data[offset+i]+bias;}}';
var IR:TGUSLIRFunction;
    Invocation:TGUSLIRInvocation;
    Buffers:TGUSLIRBuffers;
    Index:TGUSLInt32;
    Expected:TGUSLUInt32;
begin
 IR:=Build(Source);
 try
  GUSLVerifyIR(IR);
  Invocation:=Default(TGUSLIRInvocation);
  Invocation.GroupSize[0]:=4;
  Invocation.GroupSize[1]:=1;
  Invocation.GroupSize[2]:=1;
  Invocation.GroupCount[0]:=2;
  Invocation.PushWords:=[2,19,$3fc00000];
  SetLength(Buffers,1);
  SetLength(Buffers[0],22);
  for Index:=0 to 21 do begin
   Buffers[0][Index]:=$3f000000;
  end;
  for Index:=0 to 7 do begin
   Invocation.GlobalID[0]:=Index;
   GUSLRunIR(IR,Invocation,Buffers);
  end;

  // Eight invocations cover nineteen values, with untouched words at both ends.
  for Index:=0 to 21 do begin
   if (Index>=2) and (Index<21) then begin
    Expected:=$3f800000;
   end else begin
    Expected:=$3f000000;
   end;
   Check(Buffers[0][Index]=Expected,'FP32 or dispatch geometry at '+IntToStr(Index));
  end;
 finally
  FreeAndNil(IR);
 end;
end;

procedure CheckModule(const aSource:TGUSLUTF8String);
var Target:TGUSLTarget;
    Options:TGUSLOptions;
    Module_:TGUSLIRModule;
    Program_:TGUSLProgram;
    Index:TGUSLInt32;
    Capabilities,Words:TGUSLUInt32DynamicArray;
    Extensions:TGUSLUTF8StringDynamicArray;
    Reason:string;
    Output:TGUSLUTF8String;
    Variable:TGUSLVariable;
begin
 Options:=TGUSLOptions.Default;
 Options.CodegenPath:=TGUSLCodegenPath.SSA;
 Options.GLSLVersion:=TGUSLGLSLVersion.GLSL430;
 for Target:=low(TGUSLTarget) to high(TGUSLTarget) do begin
  if Target=TGUSLTarget.GLSL then begin
   Program_:=GUSLCheck('const float gain = 0.75; uniform_value float exposure = gain;'+#10+aSource,Options,Target);
  end else begin
   Program_:=GUSLCheck(aSource,Options,Target);
  end;
  try
   Module_:=TGUSLIRModule.Create(Program_);
   try
    Check((Module_.PhiCount>0) and (Module_.LocalPhiCount>0),'Missing branch or loop phis');
    Module_.Verify;

    // Drop source expressions, including nested constant references in uniform defaults.
    for Index:=0 to length(Program_.Functions)-1 do begin
     Program_.Functions[Index].Body:=nil;
    end;
    for Index:=0 to length(Program_.Constants)-1 do begin
     Program_.Constants[Index].Initializers:=nil;
     for Variable in Program_.Constants[Index].Variables do begin
      Variable.ConstantValue:=nil;
     end;
    end;
    for Variable in Program_.UniformValues do begin
     Variable.ConstantValue:=nil;
    end;
    case Target of
     TGUSLTarget.SPIRV:begin
      Words:=GUSLWriteSPIRV(Program_,Capabilities,Extensions,nil,Module_);
      Check(GUSLValidateSPIRV(Words,Reason),Reason);
     end;
     TGUSLTarget.GLSL:begin
      Output:=GUSLWriteGLSL(Program_,Extensions,nil,Module_);
      Check((pos('switch(',Output)>0) and (pos('gusl_edge',Output)>0),'Missing GLSL switch or phi transfers');
      Check(pos('exposure = 0.75',Output)>0,'Missing GLSL uniform initializer');
     end;
     TGUSLTarget.Metal:begin
      Output:=GUSLWriteMSL(Program_,nil,Module_);
      Check((pos('switch(',Output)>0) and (pos('gusl_edge',Output)>0),'Missing Metal switch or phi transfers');
     end;
    end;
   finally
    FreeAndNil(Module_);
   end;
  finally
   FreeAndNil(Program_);
  end;
 end;
end;

procedure CheckSelection;
const Source='buffer float data[]; kernel(1) void main(){data[0]=1.0;}';
var Compiler:TGUSLCompiler;
begin
 Compiler:=TGUSLCompiler.Create;
 try
  Check(Compiler.CodegenPath=TGUSLCodegenPath.Direct,'Default codegen');
  Check(Compiler.Compile(Source),string(Compiler.ErrorMessage));
  Compiler.CodegenPath:=TGUSLCodegenPath.SSA;
  Check(Compiler.Compile(Source),string(Compiler.ErrorMessage));
  Check(not Compiler.Compile('kernel(1) void main(){unknown();}'),'Invalid source compiled');
  Check((Compiler.ErrorLine=1) and (length(Compiler.Words)=0),'SSA diagnostic');
  Compiler.CodegenPath:=TGUSLCodegenPath.Direct;
  Check(Compiler.Compile(Source),string(Compiler.ErrorMessage));
 finally
  FreeAndNil(Compiler);
 end;
end;

var Source:TStringList;
begin
 Source:=TStringList.Create;
 try
  Source.LoadFromFile(ParamStr(1));
  CheckSwap(TGUSLUTF8String(Source.Text));
  Source.LoadFromFile(ExtractFilePath(ParamStr(1))+'module-swap.comp.gusl');
  CheckModule(TGUSLUTF8String(Source.Text));
 finally
  FreeAndNil(Source);
 end;
 CheckIntegers;
 CheckDispatch;
 CheckSelection;
 writeln('ir: interpreter, phi cycles, module control flow and all three IR writers passed');
end.
