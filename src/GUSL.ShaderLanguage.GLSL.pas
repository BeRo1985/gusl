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

unit GUSL.ShaderLanguage.GLSL;
{$i GUSL.inc}

// OpenGL GLSL source and the names used to bind shader interfaces.

interface

uses SysUtils,Classes,GUSL.Types,GUSL.ShaderLanguage.Lexer,GUSL.ShaderLanguage.Types,GUSL.ShaderLanguage.Syntax,
     GUSL.ShaderLanguage.Checker,GUSL.ShaderLanguage.Layout,GUSL.ShaderLanguage.IR,GUSL.ShaderLanguage.IR.Module;

// The GLSL source and required extensions for the selected OpenGL target.
function GUSLWriteGLSL(const aProgram:TGUSLProgram;out aExtensions:TGUSLUTF8StringDynamicArray):TGUSLUTF8String; overload;

// A verified SSA body of the same program can supply the entry function.
function GUSLWriteGLSL(const aProgram:TGUSLProgram;out aExtensions:TGUSLUTF8StringDynamicArray;
                       const aIR:TGUSLIRFunction;const aModule:TGUSLIRModule=nil):TGUSLUTF8String; overload;

// The GLSL name shared by a stage interface location and its reflection entry.
function GUSLGLSLInterfaceName(const aStage:TGUSLStage;const aVariable:TGUSLVariable):TGUSLUTF8String;

// The stage-specific uniform name of a push constant.
function GUSLGLSLPushName(const aStage:TGUSLStage;const aVariable:TGUSLVariable):TGUSLUTF8String;

// The preprocessor name of a specialization constant.
function GUSLGLSLSpecName(const aVariable:TGUSLVariable):TGUSLUTF8String;

// The uniform identifying one texture and sampler pair in the linked OpenGL program.
function GUSLGLSLSamplerName(const aStage:TGUSLStage;const aIndex:TGUSLInt32):TGUSLUTF8String;

// The storage block name used by the host to assign a program-wide OpenGL binding.
function GUSLGLSLBlockName(const aStage:TGUSLStage;const aVariable:TGUSLVariable):TGUSLUTF8String;

implementation

uses GUSL.ShaderLanguage.IR.Text;

const AssignmentSymbols:array[TGUSLAssignmentOperator] of shortstring=(
       '=','+=','-=','*=','/=','%=','&=','|=','^=','<<=','>>='
      );

type { TGUSLGLSLWriter }

     TGUSLGLSLWriter=class
      private
       fProgram:TGUSLProgram;
       fIR:TGUSLIRFunction;
       fIRModule:TGUSLIRModule;
       fStage:TGUSLStage;
       fVersion:TGUSLInt32;
       fNumber:TGUSLInt32;
       fIndent:TGUSLInt32;
       fOutput:TStringList;
       fHelpers:TStringList;
       fExtensions:TStringList;
       fBaseInstance:boolean;
       fDrawCount:boolean;
       fLegacyTexCoord:boolean;
       fUniformInitializer:boolean;
       fPayloadNames:TStringList;
       fPayloadLayouts:TStringList;
       fRowStructs:TList;
       fRowConversions:TStringList;
       fWrapperStart:TGUSLInt32;
       function RegisterRowStruct(const aType:TGUSLType):boolean;
       function RowStorage(const aExpression:TGUSLOperand):boolean;
       function StorageType(const aType:TGUSLType;const aRows:boolean):TGUSLUTF8String;
       function RowConversion(const aType:TGUSLType;const aLoad:boolean):TGUSLUTF8String;
       function RowCall(const aCall:TGUSLOperand;const aArguments:TGUSLUTF8String):TGUSLUTF8String;
       procedure RegisterPayload(const aStruct:TGUSLStructType);
       function MemberName(const aStruct:TGUSLStructType;const aIndex:TGUSLInt32):TGUSLUTF8String;
       function StageValue(const aVariable:TGUSLVariable;const aIndex:TGUSLUTF8String):TGUSLUTF8String;
       procedure WriteStruct(const aStruct:TGUSLStructType);
       procedure Line(const aText:TGUSLUTF8String);
       procedure Fail(const aNode:TGUSLIRSource;const aMessage:string);
       procedure NeedVersion(const aNode:TGUSLIRSource;const aVersion:TGUSLInt32;const aFeature:string);
       procedure CheckValueType(const aNode:TGUSLIRSource;const aType:TGUSLType);
       procedure Extension(const aName:string);
       function NameOf(const aVariable:TGUSLVariable):TGUSLUTF8String;
       function TypeName(const aType:TGUSLType):TGUSLUTF8String;
       function Field(const aType:TGUSLType;const aName:TGUSLUTF8String;const aRows:boolean=false):TGUSLUTF8String;
       procedure Helper(const aSource:TGUSLUTF8String);
       function SelectFunction(const aType:TGUSLType):TGUSLUTF8String;
       function Arithmetic(const aOperation:TGUSLBinaryOperator;const aType:TGUSLType;
                           const aAssign:boolean;const aLeft:TGUSLUTF8String='a';const aRight:TGUSLUTF8String='b'):TGUSLUTF8String;
       function Binary(const aBinary:TGUSLOperand):TGUSLUTF8String;
       function IRDivision(const aOperator:TGUSLBinaryOperator;const aType:TGUSLType;
                           const aLeft,aRight:TGUSLUTF8String):TGUSLUTF8String;
       function Broadcast(const aCall:TGUSLOperand):TGUSLUTF8String;
       function Call(const aCall:TGUSLOperand):TGUSLUTF8String;
       function NarrowStorage(const aExpression:TGUSLOperand;out aType:TGUSLType):boolean;
       function NarrowUpdate(const aTarget:TGUSLOperand;const aType:TGUSLType;const aOperator:TGUSLAssignmentOperator;
                             const aRightType:TGUSLType;const aValue:TGUSLUTF8String;const aPost:boolean):TGUSLUTF8String;
       function Expression(const aExpression:TGUSLOperand;const aTarget:boolean=false):TGUSLUTF8String;
       function RawExpression(const aExpression:TGUSLOperand;const aTarget:boolean=false):TGUSLUTF8String;
       procedure Statement(const aStatement:TGUSLStatement);
       procedure WriteIRStatement(const aRegion:TGUSLIRRegion);
       procedure WriteFunction(const aFunction:TGUSLFunction);
       procedure WriteResources;
       procedure WriteInterfaces;
       procedure WriteEntry;
      public
       constructor Create(const aProgram:TGUSLProgram); reintroduce;
       destructor Destroy; override;
       function Write(out aExtensions:TGUSLUTF8StringDynamicArray):TGUSLUTF8String;
     end;

function GUSLGLSLInterfaceName(const aStage:TGUSLStage;const aVariable:TGUSLVariable):TGUSLUTF8String;
begin
 if (aStage=TGUSLStage.Vertex) and (aVariable.Kind=TGUSLVariableKind.Input) then begin
  result:='gusl_attr';
 end else if (aStage=TGUSLStage.Fragment) and (aVariable.Kind=TGUSLVariableKind.Output) then begin
  result:='gusl_color';
 end else begin
  result:='gusl_vary';
 end;
 result:=result+IntToStr(aVariable.Location);
 if aVariable.LocationComponent>0 then begin
  result:=result+'_c'+IntToStr(aVariable.LocationComponent);
 end;
 if aVariable.ColorIndex>0 then begin
  result:=result+'_i'+IntToStr(aVariable.ColorIndex);
 end;
end;

function GUSLGLSLPushName(const aStage:TGUSLStage;const aVariable:TGUSLVariable):TGUSLUTF8String;
begin
 result:='gusl_'+GUSLStageNames[aStage]+'_push_'+aVariable.Name;
end;

function GUSLGLSLSpecName(const aVariable:TGUSLVariable):TGUSLUTF8String;
begin
 result:='GUSL_SPEC_'+IntToStr(aVariable.Slot);
end;

function GUSLGLSLSamplerName(const aStage:TGUSLStage;const aIndex:TGUSLInt32):TGUSLUTF8String;
begin
 result:='gusl_'+GUSLStageNames[aStage]+'_sampler'+IntToStr(aIndex);
end;

function GUSLGLSLBlockName(const aStage:TGUSLStage;const aVariable:TGUSLVariable):TGUSLUTF8String;
begin
 result:='gusl_'+GUSLStageNames[aStage]+'_block'+IntToStr(aVariable.Binding);
end;

{ TGUSLGLSLWriter }

constructor TGUSLGLSLWriter.Create(const aProgram:TGUSLProgram);
begin
 inherited Create;
 fProgram:=aProgram;
 fStage:=aProgram.EntryPoint.Stage;
 fVersion:=GUSLGLSLVersions[aProgram.Options.GLSLVersion];
 fPayloadNames:=TStringList.Create;
 fPayloadNames.CaseSensitive:=true;
 fPayloadLayouts:=TStringList.Create;
 fRowStructs:=TList.Create;
 fRowConversions:=TStringList.Create;
 fOutput:=TStringList.Create;
 fHelpers:=TStringList.Create;
 fExtensions:=TStringList.Create;
end;

destructor TGUSLGLSLWriter.Destroy;
begin
 FreeAndNil(fRowStructs);
 FreeAndNil(fRowConversions);
 fPayloadNames.Free;
 fPayloadLayouts.Free;
 fOutput.Free;
 fHelpers.Free;
 fExtensions.Free;
 inherited Destroy;
end;

procedure TGUSLGLSLWriter.Line(const aText:TGUSLUTF8String);
begin
 fOutput.Add(StringOfChar(' ',fIndent)+String(aText));
end;

procedure TGUSLGLSLWriter.Fail(const aNode:TGUSLIRSource;const aMessage:string);
begin
 raise EGUSLError.CreateAt(aNode.Position,aMessage,aNode.Module);
end;

procedure TGUSLGLSLWriter.NeedVersion(const aNode:TGUSLIRSource;const aVersion:TGUSLInt32;const aFeature:string);
begin
 if fVersion<aVersion then begin
  Fail(aNode,aFeature+' requires OpenGL GLSL '+IntToStr(aVersion));
 end;
end;

procedure TGUSLGLSLWriter.CheckValueType(const aNode:TGUSLIRSource;const aType:TGUSLType);
begin
 // Buffer loads, stores and conversions can use half storage without half arithmetic.
 if (not (TGUSLCapability.Float16 in fProgram.Options.Capabilities)) and aType.ContainsHalf then begin
  Fail(aNode,'Computing with half values requires the capability Float16');
 end;
end;

procedure TGUSLGLSLWriter.Extension(const aName:string);
begin
 if fExtensions.IndexOf(aName)<0 then begin
  fExtensions.Add(aName);
 end;
end;

function TGUSLGLSLWriter.NameOf(const aVariable:TGUSLVariable):TGUSLUTF8String;
const Builtins:array[TGUSLBuiltinVariable] of shortstring=(
       'gl_GlobalInvocationID','gl_LocalInvocationID','gl_WorkGroupID','gl_NumWorkGroups','gl_LocalInvocationIndex',
       'gl_SubgroupSize','gl_SubgroupInvocationID','gl_SubgroupID','gl_NumSubgroups',
       'uint(gl_VertexID)','uint(gl_InstanceID)','gl_FragCoord','gl_FrontFacing',
       'gl_SampleID','gl_SamplePosition','gl_HelperInvocation','','gl_FragDepth','gl_PointSize',
       'gl_SampleMaskIn','gl_SampleMask','gl_ClipDistance','gl_BaryCoordNV','gl_BaryCoordNoPerspNV',
       'gl_BaseVertex','gl_BaseInstance','gl_DrawID','gl_PointCoord','uint(gl_PrimitiveID)','gl_Layer','gl_ViewportIndex',
       'uint(gl_NumSamples)','gl_WorkGroupSize','gl_CullDistance'
      );
var Builtin:TGUSLBuiltinVariable;
begin
 case aVariable.Kind of
  TGUSLVariableKind.GLSLBuiltin:begin
   result:=aVariable.Name;
   if result='gl_TexCoord' then begin
    fLegacyTexCoord:=true;
   end;
  end;
  TGUSLVariableKind.AtomicCounter:begin
   result:='gusl_counter_'+aVariable.Name;
  end;
  TGUSLVariableKind.UniformValue:begin
   result:='gusl_uniform_'+aVariable.Name;
  end;
  TGUSLVariableKind.Builtin:begin
   Builtin:=TGUSLBuiltinVariable(aVariable.Slot);
   result:=Builtins[Builtin];
   case Builtin of
    TGUSLBuiltinVariable.BaseVertex..TGUSLBuiltinVariable.DrawID:begin
     if fVersion<460 then begin
      Extension('GL_ARB_shader_draw_parameters');
      result:=result+'ARB';
     end;
     if Builtin<>TGUSLBuiltinVariable.BaseVertex then begin
      result:='uint('+result+')';
     end;
    end;
    TGUSLBuiltinVariable.Layer,TGUSLBuiltinVariable.ViewportIndex:begin
     if fStage=TGUSLStage.Vertex then begin
      Extension('GL_ARB_shader_viewport_layer_array');
     end else begin
      NeedVersion(aVariable,430,'Fragment layer and viewport index');
     end;
    end;
    TGUSLBuiltinVariable.NumSamples:begin
     NeedVersion(aVariable,400,'The framebuffer sample count');
    end;
    TGUSLBuiltinVariable.PrimitiveID:begin
     NeedVersion(aVariable,150,'Fragment primitive ID');
    end;
    else begin
    end;
   end;
   if Builtin in [TGUSLBuiltinVariable.BaryCoord,TGUSLBuiltinVariable.BaryCoordNoPersp] then begin
    NeedVersion(aVariable,450,'Fragment barycentrics');
    Extension('GL_NV_fragment_shader_barycentric');
   end else if Builtin in [TGUSLBuiltinVariable.SampleID,TGUSLBuiltinVariable.SamplePosition,TGUSLBuiltinVariable.SampleMaskIn,TGUSLBuiltinVariable.SampleMask] then begin
    NeedVersion(aVariable,400,'Per-sample fragment inputs');
   end else if Builtin=TGUSLBuiltinVariable.HelperInvocation then begin
    NeedVersion(aVariable,450,'Helper invocation input');
   end;
   if Builtin in [TGUSLBuiltinVariable.SubgroupSize..TGUSLBuiltinVariable.SubgroupCount] then begin
    Extension('GL_KHR_shader_subgroup_basic');
   end;

   // Before GLSL 4.60 the host supplies the base instance as a uniform.
   if Builtin=TGUSLBuiltinVariable.InstanceIndex then begin
    if fVersion>=460 then begin
     result:='(uint(gl_InstanceID)+uint(gl_BaseInstance))';
    end else begin
     fBaseInstance:=true;
     result:='(uint(gl_InstanceID)+gusl_baseInstance)';
    end;
   end;

   // Mesh workgroups recover their three-dimensional IDs from the task payload.
   if (fStage=TGUSLStage.Mesh) and (Builtin in [TGUSLBuiltinVariable.GroupID,TGUSLBuiltinVariable.GlobalID]) then begin
    result:='gusl_meshGroupID()';
    if Builtin=TGUSLBuiltinVariable.GlobalID then begin
     result:='('+result+'*gl_WorkGroupSize+gl_LocalInvocationID)';
    end;
   end;
   if (fStage in [TGUSLStage.Task,TGUSLStage.Mesh]) and (Builtin=TGUSLBuiltinVariable.GroupCount) then begin
    fDrawCount:=true;
    if fStage=TGUSLStage.Mesh then begin
     result:='gusl_meshGroupCount()';
    end else begin
     result:='gusl_drawGroupCount';
    end;
   end;
  end;
  TGUSLVariableKind.Spec:begin
   result:=TypeName(aVariable.VariableType)+'('+GUSLGLSLSpecName(aVariable)+')';
  end;
  TGUSLVariableKind.Push:begin
   result:=GUSLGLSLPushName(fStage,aVariable);
  end;
  TGUSLVariableKind.UniformBuffer,TGUSLVariableKind.StorageImage:begin
   result:=GUSLGLSLBlockName(fStage,aVariable)+'_value';
  end;
  TGUSLVariableKind.Payload:begin
   result:='gusl_taskData.payload';
  end;
  TGUSLVariableKind.Buffer:begin
   result:='gusl_buf'+IntToStr(aVariable.Binding);
   if not aVariable.DirectBlock then begin
    result:=result+'.data';
   end;
  end;
  else begin
   if aVariable.Number<0 then begin
    aVariable.Number:=fNumber;
    inc(fNumber);
   end;
   result:='gusl_v'+IntToStr(aVariable.Number)+'_'+aVariable.Name;
  end;
 end;
end;

function TGUSLGLSLWriter.TypeName(const aType:TGUSLType):TGUSLUTF8String;
begin

 if aType.ArrayLength>0 then begin
  if length(aType.InnerLengths)>0 then begin
   NeedVersion(fProgram.EntryPoint,430,'Arrays of arrays');
  end;
  result:=TypeName(aType.WithoutArrays)+aType.ArraySuffix;
  exit;
 end;
 if aType.Base in [TGUSLBase.AccelerationStructure,TGUSLBase.RayQuery] then begin
  Fail(fProgram.EntryPoint,'OpenGL GLSL has no KHR ray tracing or inline ray query API');
 end;

 // Half and narrow storage types have extension-specific spellings.
 if aType.Base=TGUSLBase.Double_ then begin
  NeedVersion(fProgram.EntryPoint,400,'64-bit floating point');
 end;
 if aType.Base in [TGUSLBase.Int64_,TGUSLBase.UInt64_] then begin
  NeedVersion(fProgram.EntryPoint,400,'GL_ARB_gpu_shader_int64');
  Extension('GL_ARB_gpu_shader_int64');
  result:=aType.Name;
  if aType.Size=1 then begin
   result:=result+'_t';
  end;
  exit;
 end;
 if aType.IsStorageOnly or (aType.Base=TGUSLBase.Half) then begin
  NeedVersion(fProgram.EntryPoint,150,'GL_NV_gpu_shader5');
  Extension('GL_NV_gpu_shader5');
  if aType.IsStorageOnly then begin
   result:=aType.Name+'_t';
   exit;
  end;
  if aType.Size=1 then begin
   result:='float16_t';
   exit;
  end else begin
   result:='f16vec'+IntToStr(aType.Size);
   exit;
  end;
 end;

 // Payload structs can have a name shared by independently compiled stages.
 if aType.IsStruct then begin
  if aType.Struct.GLSLBuiltin then begin
   result:=aType.Struct.Name;
   exit;
  end;
  result:=TGUSLUTF8String(fPayloadNames.Values[string(aType.Struct.Name)]);
  if result='' then begin
   result:='gusl_s_'+aType.Struct.Name;
  end;
 end else begin
  result:=aType.Name;
 end;

end;

// Block members with opposite matrix orders need distinct native struct types on OpenGL.
function TGUSLGLSLWriter.StorageType(const aType:TGUSLType;const aRows:boolean):TGUSLUTF8String;
begin
 if (aRows and aType.IsStruct) and (fRowStructs.IndexOf(aType.Struct)>=0) then begin
  result:='gusl_row_'+TypeName(aType.WithoutArrays)+aType.ArraySuffix;
 end else begin
  result:=TypeName(aType);
 end;
end;

function TGUSLGLSLWriter.Field(const aType:TGUSLType;const aName:TGUSLUTF8String;const aRows:boolean):TGUSLUTF8String;
begin
 if aType.ArrayLength<>0 then begin
  if length(aType.InnerLengths)>0 then begin
   NeedVersion(fProgram.EntryPoint,430,'Arrays of arrays');
  end;
  result:=StorageType(aType.WithoutArrays,aRows)+' '+aName+aType.ArraySuffix;
 end else begin
  result:=StorageType(aType,aRows)+' '+aName;
 end;
end;

// Emit nested physical types before the blocks that refer to them.
function TGUSLGLSLWriter.RegisterRowStruct(const aType:TGUSLType):boolean;
var Index:TGUSLInt32;
begin

 if not aType.IsStruct then begin
  result:=aType.Matrix;
  exit;
 end;
 result:=fRowStructs.IndexOf(aType.Struct)>=0;
 if result then begin
  exit;
 end;

 for Index:=0 to aType.Struct.Count-1 do begin
  if RegisterRowStruct(aType.Struct[Index]^.MemberType) then begin
   result:=true;
  end;
 end;
 if result then begin
  fRowStructs.Add(aType.Struct);
  Line('struct '+StorageType(aType.WithoutArrays,true)+' {');
  for Index:=0 to aType.Struct.Count-1 do begin
   Line(' '+Field(aType.Struct[Index]^.MemberType,MemberName(aType.Struct,Index),true)+';');
  end;
  Line('};');
 end;

end;

// Only an address inside a row-major buffer has a physical struct type.
function TGUSLGLSLWriter.RowStorage(const aExpression:TGUSLOperand):boolean;
var Target:TGUSLOperand;
    Member:TGUSLOperand;
    Variable:TGUSLVariable;
    DirectRows:boolean;
begin

 result:=false;
 if (not aExpression.ExpressionType.IsStruct) or (fRowStructs.IndexOf(aExpression.ExpressionType.Struct)<0) then begin
  exit;
 end;
 Target:=aExpression;
 DirectRows:=false;
 while (Target.Op=TGUSLIRValueOp.Member) or (Target.Op=TGUSLIRValueOp.Index) do begin
  if Target.Op=TGUSLIRValueOp.Member then begin
   Member:=Target;
   Target:=Member.Input(0);
   if Target.ExpressionType.IsStruct and Target.ExpressionType.Struct.InterfaceBlock then begin
    DirectRows:=Target.ExpressionType.Struct[Member.Data.MemberIndex]^.MemberType.RowMajorStorage;
   end;
  end else begin
   Target:=Target.Input(0);
  end;
 end;

 if Target.Op=TGUSLIRValueOp.Symbol then begin
  Variable:=Target.Variable;
  if assigned(Variable) and (Variable.Kind in [TGUSLVariableKind.Buffer,TGUSLVariableKind.UniformBuffer]) then begin
   if Variable.DirectBlock then begin
    result:=DirectRows;
   end else begin
    result:=Variable.BlockRowMajor;
   end;
  end;
 end;

end;

// Convert a whole value once at the buffer boundary. Indexed field accesses stay native.
function TGUSLGLSLWriter.RowConversion(const aType:TGUSLType;const aLoad:boolean):TGUSLUTF8String;
var Element:TGUSLType;
    Name,Body,Source,Member:TGUSLUTF8String;
    Index:TGUSLInt32;
begin

 if aLoad then begin
  Name:='gusl_unpack_';
 end else begin
  Name:='gusl_pack_';
 end;
 Name:=Name+IntToStr(fRowStructs.IndexOf(aType.Struct));
 Element:=aType;
 while Element.ArrayLength>0 do begin
  Name:=Name+'_'+IntToStr(Element.ArrayLength);
  Element:=Element.ElementType;
 end;
 result:=Name;
 if fRowConversions.IndexOf(string(Name))>=0 then begin
  exit;
 end;
 fRowConversions.Add(string(Name));
 Body:=StorageType(aType,not aLoad)+' '+Name+'('+Field(aType,'v',aLoad)+') {'+#10+
       ' '+Field(aType,'r',not aLoad)+';'+#10;

 if aType.ArrayLength>0 then begin
  Body:=Body+' for(int i=0;i<'+IntToStr(aType.ArrayLength)+';++i) r[i]='+RowConversion(aType.ElementType,aLoad)+'(v[i]);'+#10;
 end else begin
  for Index:=0 to aType.Struct.Count-1 do begin
   Member:=MemberName(aType.Struct,Index);
   Source:='v.'+Member;
   Element:=aType.Struct[Index]^.MemberType;
   if Element.IsStruct and (fRowStructs.IndexOf(Element.Struct)>=0) then begin
    Source:=RowConversion(Element,aLoad)+'('+Source+')';
   end;
   Body:=Body+' r.'+Member+'='+Source+';'+#10;
  end;
 end;
 Helper(Body+' return r;'+#10+'}');
 if not aLoad then begin
  Helper(TypeName(aType)+' '+Name+'_store(out '+Field(aType,'target',true)+','+Field(aType,'value')+
         ') { target='+Name+'(value); return value; }');
 end;

end;

procedure TGUSLGLSLWriter.Helper(const aSource:TGUSLUTF8String);
begin
 if fHelpers.IndexOf(string(aSource))<0 then begin
  fHelpers.Add(string(aSource));
 end;
end;

function TGUSLGLSLWriter.SelectFunction(const aType:TGUSLType):TGUSLUTF8String;
var Index:TGUSLInt32;
    Body,ValueTypeName:TGUSLUTF8String;
begin
 ValueTypeName:=TypeName(aType);
 result:='gusl_select_'+ValueTypeName;
 Body:='';
 for Index:=0 to aType.Size-1 do begin
  if Index<>0 then begin
   Body:=Body+',';
  end;
  Body:=Body+'c['+IntToStr(Index)+'] ? a['+IntToStr(Index)+'] : b['+IntToStr(Index)+']';
 end;
 Helper(ValueTypeName+' '+result+'(bvec'+IntToStr(aType.Size)+' c, '+ValueTypeName+' a, '+ValueTypeName+' b) { return '+
        ValueTypeName+'('+Body+'); }');
end;

// An inout parameter evaluates an indexed assignment target exactly once.
function TGUSLGLSLWriter.Arithmetic(const aOperation:TGUSLBinaryOperator;const aType:TGUSLType;
                                    const aAssign:boolean;const aLeft,aRight:TGUSLUTF8String):TGUSLUTF8String;
var Index:TGUSLInt32;
    ValueTypeName,Body,Component,Term,Symbol,Left,Right,Zero,Minimum:TGUSLUTF8String;
begin

 ValueTypeName:=TypeName(aType);
 case aOperation of
  TGUSLBinaryOperator.Divide:begin
   result:='gusl_div_';
   Symbol:='/';
  end;
  else begin
   result:='gusl_mod_';
   Symbol:='%';
  end;
 end;
 if aAssign then begin
  result:=result+'assign_';
 end;
 result:=result+ValueTypeName;

 // Each integer component has its own divisor and zero check.
 if aType.Base in [TGUSLBase.Float,TGUSLBase.Half,TGUSLBase.Double_] then begin
  Body:='mod(a,b)';
 end else begin
  Body:='';
  for Index:=0 to aType.Size-1 do begin
   if Index<>0 then begin
    Body:=Body+',';
   end;
   if aType.Size=1 then begin
    Component:='';
   end else begin
    Component:='['+IntToStr(Index)+']';
   end;
   Left:=aLeft+Component;
   Right:=aRight+Component;
   if aType.Base in [TGUSLBase.Int64_,TGUSLBase.UInt64_] then begin
    Zero:=TypeName(aType.ScalarType)+'(0)';
   end else if aType.Base=TGUSLBase.UInt then begin
    Zero:='0u';
   end else begin
    Zero:='0';
   end;
   if aType.Base in [TGUSLBase.Int,TGUSLBase.Int64_] then begin
    if aOperation=TGUSLBinaryOperator.Modulo then begin
     Term:=Right+' == -1 ? '+Zero+' : '+Left+'-('+Left+'/'+Right+')*'+Right;
    end else begin
     if aType.Base=TGUSLBase.Int64_ then begin
      Minimum:='(-9223372036854775807l-1l)';
     end else begin
      Minimum:='(-2147483647-1)';
     end;
     Term:='('+Left+' == '+Minimum+' && '+Right+' == -1) ? '+Left+' : '+Left+'/'+Right;
    end;
   end else begin
    Term:=Left+Symbol+Right;
   end;
   Term:=Right+' == '+Zero+' ? '+Zero+' : '+Term;
   Body:=Body+Term;
  end;
  if aType.Size>1 then begin
   Body:=ValueTypeName+'('+Body+')';
  end;
 end;

 if fUniformInitializer then begin
  result:='('+Body+')';
 end else if aAssign then begin
  Helper(ValueTypeName+' '+result+'(inout '+ValueTypeName+' a, '+ValueTypeName+' b) { a = '+Body+'; return a; }');
 end else begin
  Helper(ValueTypeName+' '+result+'('+ValueTypeName+' a, '+ValueTypeName+' b) { return '+Body+'; }');
 end;

end;

function TGUSLGLSLWriter.Binary(const aBinary:TGUSLOperand):TGUSLUTF8String;
var Left,Right:TGUSLUTF8String;
    Vector:boolean;
const Symbols:array[TGUSLBinaryOperator] of TGUSLUTF8String=(
       '+','-','*','/','%','&','|','^','<<','>>','==','!=','<','<=','>','>=','&&','||','^^',','
      );
begin

 CheckValueType(aBinary,aBinary.Input(0).ExpressionType);
 CheckValueType(aBinary,aBinary.Input(1).ExpressionType);
 Left:=Expression(aBinary.Input(0));
 Right:=Expression(aBinary.Input(1));
 Vector:=aBinary.Input(0).ExpressionType.IsVector;
 if (fUniformInitializer and aBinary.ExpressionType.IsInteger) and
    (aBinary.Data.BinaryOperator in [TGUSLBinaryOperator.Divide,TGUSLBinaryOperator.Modulo]) then begin
  result:=Arithmetic(aBinary.Data.BinaryOperator,aBinary.ExpressionType,false,'('+Left+')','('+Right+')');
  exit;
 end;

 case aBinary.Data.BinaryOperator of
  TGUSLBinaryOperator.Modulo:begin
   if aBinary.ExpressionType.Base in [TGUSLBase.Float,TGUSLBase.Half,TGUSLBase.Double_] then begin
    result:='mod('+Left+','+Right+')';
   end else begin
    result:=Arithmetic(aBinary.Data.BinaryOperator,aBinary.ExpressionType,false)+'('+Left+','+Right+')';
   end;
  end;
  TGUSLBinaryOperator.Divide:begin
   if aBinary.ExpressionType.IsInteger then begin
    result:=Arithmetic(aBinary.Data.BinaryOperator,aBinary.ExpressionType,false)+'('+Left+','+Right+')';
   end else begin
    result:='('+Left+'/'+Right+')';
   end;
  end;
  TGUSLBinaryOperator.Equal,TGUSLBinaryOperator.NotEqual,TGUSLBinaryOperator.Less,TGUSLBinaryOperator.LessEqual,
  TGUSLBinaryOperator.Greater,TGUSLBinaryOperator.GreaterEqual:begin
   if Vector and aBinary.ExpressionType.IsVector then begin
    result:=GUSLComparisonNames[aBinary.Data.BinaryOperator]+'('+Left+','+Right+')';
   end else begin
    result:='('+Left+Symbols[aBinary.Data.BinaryOperator]+Right+')';
   end;
  end;
  else begin
   result:='('+Left+Symbols[aBinary.Data.BinaryOperator]+Right+')';
  end;
 end;

end;

function TGUSLGLSLWriter.Broadcast(const aCall:TGUSLOperand):TGUSLUTF8String;
const MaxSubgroupSize=128;
var Lane:TGUSLOperand;
    Index:TGUSLInt32;
    ValueTypeName,Source:TGUSLUTF8String;
begin

 Lane:=aCall.Arguments[1];
 if (Lane.Op=TGUSLIRValueOp.Literal) or
    ((Lane.Op=TGUSLIRValueOp.Symbol) and (Lane.Variable.Kind=TGUSLVariableKind.Spec)) then begin
  Extension('GL_KHR_shader_subgroup_ballot');
  result:='subgroupBroadcast';
  exit;
 end;

 // A shuffle can read the selected lane directly when the device supports it.
 if TGUSLCapability.SubgroupShuffle in fProgram.Options.Capabilities then begin
  Extension('GL_KHR_shader_subgroup_shuffle');
  result:='subgroupShuffle';
  exit;
 end;

 // Some desktop compilers require a literal broadcast lane. The lane is dynamically uniform,
 // so all invocations take the same case. KHR subgroups contain at most 128 invocations.
 Extension('GL_KHR_shader_subgroup_ballot');
 ValueTypeName:=TypeName(aCall.ExpressionType);
 result:='gusl_broadcast_'+ValueTypeName;
 Source:=ValueTypeName+' '+result+'('+ValueTypeName+' value, uint lane) {'+#10+' switch(lane) {'+#10;
 for Index:=0 to MaxSubgroupSize-1 do begin
  Source:=Source+' case '+IntToStr(Index)+'u: return subgroupBroadcast(value,'+IntToStr(Index)+'u);'+#10;
 end;
 Helper(Source+' }'+#10+' return value;'+#10+'}');

end;

// GLSL copies out and inout arguments back to the original lvalue after the call.
// The wrapper accepts that lvalue directly, including any index expression with side effects.
function TGUSLGLSLWriter.RowCall(const aCall:TGUSLOperand;const aArguments:TGUSLUTF8String):TGUSLUTF8String;
var Callee:TGUSLFunction;
    Parameter:TGUSLParameter;
    Index:TGUSLInt32;
    Adapt,Rows:boolean;
    Name,Parameters,Arguments,Body,WriteBack,Invoke,Value,Local,Qualifier:TGUSLUTF8String;
begin

 Callee:=aCall.Info.Callee;
 Name:='gusl_rows_'+IntToStr(Callee.Number);
 Adapt:=false;
 for Index:=0 to aCall.ArgumentCount-1 do begin
  if (Callee.Parameters[Index].Mode<>TGUSLParameterMode.Input) and RowStorage(aCall.Arguments[Index]) then begin
   Name:=Name+'_'+IntToStr(Index);
   Adapt:=true;
  end;
 end;
 Invoke:=Callee.EmitName;
 if not Adapt then begin
  if aCall.Input(0).Valid then begin
   Invoke:=Invoke+'['+Expression(aCall.Input(0))+']';
  end;
  result:=Invoke+'('+aArguments+')';
  exit;
 end;

 Parameters:='';
 Arguments:='';
 Body:='';
 WriteBack:='';
 for Index:=0 to aCall.ArgumentCount-1 do begin
  Parameter:=Callee.Parameters[Index];
  if Index>0 then begin
   Parameters:=Parameters+',';
   Arguments:=Arguments+',';
  end;
  case Parameter.Mode of
   TGUSLParameterMode.Output:begin
    Qualifier:='out ';
   end;
   TGUSLParameterMode.InputOutput:begin
    Qualifier:='inout ';
   end;
   else begin
    Qualifier:='';
   end;
  end;
  Value:='p'+IntToStr(Index);
  Rows:=(Qualifier<>'') and RowStorage(aCall.Arguments[Index]);
  Parameters:=Parameters+Qualifier+Field(Parameter.ParameterType,Value,Rows);
  if Rows then begin
   Local:='v'+IntToStr(Index);
   Body:=Body+' '+Field(Parameter.ParameterType,Local);
   if Parameter.Mode=TGUSLParameterMode.InputOutput then begin
    Body:=Body+'='+RowConversion(Parameter.ParameterType,true)+'('+Value+')';
   end;
   Body:=Body+';'+#10;
   WriteBack:=WriteBack+' '+Value+'='+RowConversion(Parameter.ParameterType,false)+'('+Local+');'+#10;
   Value:=Local;
  end;
  Arguments:=Arguments+Value;
 end;

 // Subroutine arrays retain their dynamic selector at the original call site.
 result:=Name+'('+aArguments;
 if aCall.Input(0).Valid then begin
  Parameters:=Parameters+',int selector';
  Invoke:=Invoke+'[selector]';
  result:=result+',int('+Expression(aCall.Input(0))+')';
 end;
 result:=result+')';
 Invoke:=Invoke+'('+Arguments+');'+#10;
 if not Callee.ReturnType.IsVoid then begin
  Invoke:=Field(Callee.ReturnType,'value')+'='+Invoke;
  WriteBack:=WriteBack+' return value;'+#10;
 end;
 Body:=TypeName(Callee.ReturnType)+' '+Name+'('+Parameters+') {'+#10+Body+' '+Invoke+WriteBack+'}';
 if fOutput.IndexOf(string(Body))<0 then begin
  fOutput.Insert(fWrapperStart,string(Body));
  inc(fWrapperStart);
 end;

end;

function TGUSLGLSLWriter.Call(const aCall:TGUSLOperand):TGUSLUTF8String;
var Index,OffsetIndex:TGUSLInt32;
    Arguments,Name,Selection,Component,ValueType:TGUSLUTF8String;
    Info:TGUSLBuiltin;
    Pair:TGUSLSamplingPair;

 // Interpolation must address the stage input itself, including any index evaluated at this call.
 function Interpolant(const aExpression:TGUSLOperand):TGUSLUTF8String;
 var Member:TGUSLOperand;
     Subscript:TGUSLOperand;
 begin
  if aExpression=aCall.InterpolantBase then begin
   result:=GUSLGLSLInterfaceName(fStage,aCall.Info.Interpolant);
  end else if aExpression.Op=TGUSLIRValueOp.Index then begin
   Subscript:=aExpression;
   result:=Interpolant(Subscript.Input(0))+'['+Expression(Subscript.Input(1))+']';
  end else begin
   Member:=aExpression;
   if Member.Data.MemberIndex<0 then begin
    result:=Interpolant(Member.Input(0))+'.'+Member.Data.Name;
   end else begin
    result:=Interpolant(Member.Input(0))+'.'+MemberName(Member.Input(0).ExpressionType.Struct,Member.Data.MemberIndex);
   end;
  end;
 end;

begin
 if aCall.Info.Kind=TGUSLCallKind.ArrayLength then begin
  result:=RawExpression(aCall.Arguments[0])+'.length()';
  exit;
 end else if aCall.Info.Kind=TGUSLCallKind.AtomicCounter then begin
  NeedVersion(aCall,420,'Atomic counter operations');
  Name:=aCall.Info.Name;
  if (aCall.ArgumentCount>1) and (fVersion<460) then begin
   Extension('GL_ARB_shader_atomic_counter_ops');
   Name:=Name+'ARB';
  end;
  Arguments:='';
  for Index:=0 to aCall.ArgumentCount-1 do begin
   if Index>0 then begin
    Arguments:=Arguments+',';
   end;
   Arguments:=Arguments+Expression(aCall.Arguments[Index]);
  end;
  result:=Name+'('+Arguments+')';
  exit;
 end;
 if aCall.Info.Kind=TGUSLCallKind.Interpolate then begin
  NeedVersion(aCall,400,string(aCall.Info.Name));
  result:=aCall.Info.Name+'('+Interpolant(aCall.Arguments[0]);
  if aCall.ArgumentCount>1 then begin
   result:=result+','+Expression(aCall.Arguments[1]);
  end;
  result:=result+')';
  exit;
 end;
 if aCall.Info.Kind=TGUSLCallKind.GLSLCompatibility then begin
  if aCall.ArgumentCount>0 then begin
   result:=aCall.Info.Name+'('+Expression(aCall.Arguments[0])+')';
  end else begin
   result:=aCall.Info.Name+'()';
  end;
  exit;
 end;
 if (aCall.Info.Kind in [TGUSLCallKind.Sample..TGUSLCallKind.TextureSize]) or (aCall.Info.Kind=TGUSLCallKind.GLSLCompatibilitySample) then begin
  Name:=GUSLGLSLSamplerName(fStage,aCall.Info.SamplingPair);
  Pair:=fProgram.SamplingPairs[aCall.Info.SamplingPair];
  Index:=1+ord(Pair.Texture<>Pair.Sampler);
  if (Pair.Texture<>Pair.Sampler) and (Pair.Texture.DescriptorLength<>0) and (Pair.Sampler.DescriptorLength<>0) then begin
   Arguments:='uint('+Expression(aCall.Arguments[0].Input(1))+')*'+Name+'_stride+uint('+Expression(aCall.Arguments[1].Input(1))+')';
   Name:=Name+'['+Arguments+']';
  end else if Pair.Texture.DescriptorLength<>0 then begin
   Name:=Name+'['+Expression(aCall.Arguments[0].Input(1))+']';
  end else if Pair.Sampler.DescriptorLength<>0 then begin
   Name:=Name+'['+Expression(aCall.Arguments[1].Input(1))+']';
  end;
  Arguments:=Name;
  if (Pair.Texture.TextureType.Shadow and not aCall.Info.Projected) and
     (aCall.Info.Kind in [TGUSLCallKind.Sample..TGUSLCallKind.SampleBias]) then begin
   if ((aCall.Info.Kind=TGUSLCallKind.SampleLod) and not (Pair.Texture.TextureType.Shape in [TGUSLTextureShape.Texture1D,
                                                                                       TGUSLTextureShape.Texture1DArray,TGUSLTextureShape.Texture2D])) or
      (((aCall.Info.Kind=TGUSLCallKind.SampleBias) and (Pair.Texture.TextureType.Shape in [TGUSLTextureShape.Texture2DArray,
                                                                                     TGUSLTextureShape.TextureCubeArray])) or
       ((aCall.Info.Kind=TGUSLCallKind.SampleGrad) and (Pair.Texture.TextureType.Shape=TGUSLTextureShape.TextureCubeArray))) then begin
    Fail(aCall,'Desktop GLSL has no matching shadow sampler overload for '+string(aCall.Info.Name));
   end;
   if Pair.Texture.TextureType.Shape=TGUSLTextureShape.Texture1D then begin
    Arguments:=Arguments+',vec3('+Expression(aCall.Arguments[Index])+',0.0,'+Expression(aCall.Arguments[Index+1])+')';
    inc(Index,2);
   end else if Pair.Texture.TextureType.Shape<>TGUSLTextureShape.TextureCubeArray then begin
    Arguments:=Arguments+',vec'+IntToStr(Pair.Texture.TextureType.CoordinateSize+1)+'('+Expression(aCall.Arguments[Index])+','+
               Expression(aCall.Arguments[Index+1])+')';
    inc(Index,2);
   end;
  end;
  while Index<aCall.ArgumentCount do begin
   if Index=aCall.Info.OffsetArgument then begin
    if aCall.Info.Name='textureGatherOffset' then begin
     Arguments:=Arguments+','+Expression(aCall.Arguments[Index]);
    end else if aCall.Info.Name='textureGatherOffsets' then begin
     Arguments:=Arguments+',ivec2[4](';
     for OffsetIndex:=0 to 3 do begin
      if OffsetIndex>0 then begin
       Arguments:=Arguments+',';
      end;
      Arguments:=Arguments+aCall.TextureOffsetText('ivec',OffsetIndex);
     end;
     Arguments:=Arguments+')';
    end else begin
     Arguments:=Arguments+','+aCall.TextureOffsetText('ivec',0);
    end;
   end else if ((aCall.Info.Kind=TGUSLCallKind.Gather) and not Pair.Texture.TextureType.Shadow) and
               (Index>(1+ord(Pair.Texture<>Pair.Sampler))) then begin
    Arguments:=Arguments+','+IntToStr(aCall.Info.GatherComponent);
   end else begin
    Arguments:=Arguments+','+Expression(aCall.Arguments[Index]);
   end;
   inc(Index);
  end;
  case aCall.Info.Kind of
   TGUSLCallKind.SampleGrad:begin
    Name:='textureGrad';
   end;
   TGUSLCallKind.SampleLod:begin
    Name:='textureLod';
   end;
   TGUSLCallKind.TexelFetch,TGUSLCallKind.TextureSize:begin
    Name:=aCall.Info.Name;
   end;
   TGUSLCallKind.TextureQueryLod,TGUSLCallKind.TextureQueryLevels,TGUSLCallKind.TextureSamples:begin
    Name:=aCall.Info.Name;
    case aCall.Info.Kind of
     TGUSLCallKind.TextureQueryLod:begin
      NeedVersion(aCall,400,string(Name));
     end;
     TGUSLCallKind.TextureSamples:begin
      NeedVersion(aCall,450,string(Name));
     end;
     else begin
      NeedVersion(aCall,430,string(Name));
     end;
    end;
   end;
   else begin
    Name:='texture';
   end;
  end;
  if aCall.Info.Projected or (aCall.Info.Kind=TGUSLCallKind.GLSLCompatibilitySample) then begin
   Name:=aCall.Info.Name;
  end else if aCall.Info.Kind=TGUSLCallKind.Gather then begin
   NeedVersion(aCall,400,'Texture gathering');
   Name:=aCall.Info.Name;
  end else if aCall.Info.OffsetArgument>=0 then begin
   Name:=aCall.Info.Name;
  end;
  result:=Name+'('+Arguments+')';
  exit;
 end;
 Arguments:='';
 for Index:=0 to aCall.ArgumentCount-1 do begin
  if Index<>0 then begin
   Arguments:=Arguments+',';
  end;
   Arguments:=Arguments+Expression(aCall.Arguments[Index],aCall.ArgumentMode(Index)<>TGUSLParameterMode.Input);
 end;
 case aCall.Info.Kind of
  TGUSLCallKind.GLSLGroupVote:begin
   NeedVersion(aCall,460,string(aCall.Info.Name));
   Name:=aCall.Info.Name;
  end;
  TGUSLCallKind.ImageSamples:begin
   NeedVersion(aCall,450,'imageSamples');
   Name:=aCall.Info.Name;
  end;
  TGUSLCallKind.ImageSize:begin
   NeedVersion(aCall,430,'imageSize');
   Name:=aCall.Info.Name;
  end;
  TGUSLCallKind.ImageAtomic:begin
   Name:=aCall.Info.Name;
   if GUSLBuiltinAt(aCall.Info.Builtin).Code=TGUSLBuiltinCode.AtomicCompareExchange then begin
    Name:='imageAtomicCompSwap';
   end;
  end;
  TGUSLCallKind.ImageLoad,TGUSLCallKind.ImageStore:begin
   Name:=aCall.Info.Name;
  end;
  TGUSLCallKind.Function_:begin
   result:=RowCall(aCall,Arguments);
   exit;
  end;
  TGUSLCallKind.Construct:begin
   Name:=TypeName(aCall.ExpressionType);
  end;
  TGUSLCallKind.Builtin:begin
   for Index:=0 to aCall.ArgumentCount-1 do begin
    CheckValueType(aCall,aCall.Arguments[Index].ExpressionType);
   end;
   Info:=GUSLBuiltinAt(aCall.Info.Builtin);
   Name:=Info.Name;
   if Info.Code in [TGUSLBuiltinCode.Demote,TGUSLBuiltinCode.IsHelperInvocation] then begin
    NeedVersion(aCall,450,'Demote to helper invocation');
    Extension('GL_EXT_demote_to_helper_invocation');
    if Info.Code=TGUSLBuiltinCode.Demote then begin
     result:='demote';
    end else begin
     result:='helperInvocationEXT()';
    end;
    exit;
   end;
   if (Info.Code in [TGUSLBuiltinCode.AtomicAdd..TGUSLBuiltinCode.AtomicCompareExchange]) and
      (aCall.ExpressionType.ScalarBytes=8) then begin
    Extension('GL_NV_shader_atomic_int64');
   end;
   case Info.Code of
    TGUSLBuiltinCode.BooleanMix:begin
     if (fVersion<450) and (aCall.ExpressionType.IsInteger or (aCall.ExpressionType.Base=TGUSLBase.Bool)) then begin
      ValueType:=TypeName(aCall.ExpressionType);
      Name:='gusl_mix_'+ValueType;
      Selection:='';
      for Index:=0 to aCall.ExpressionType.Size-1 do begin
       if Index>0 then begin
        Selection:=Selection+',';
       end;
       Component:='';
       if aCall.ExpressionType.IsVector then begin
        Component:='['+IntToStr(Index)+']';
       end;
       Selection:=Selection+'m'+Component+' ? b'+Component+' : a'+Component;
      end;
      Helper(ValueType+' '+Name+'('+ValueType+' a,'+ValueType+' b,'+TypeName(aCall.Arguments[2].ExpressionType)+
             ' m) { return '+ValueType+'('+Selection+'); }');
     end;
    end;
    TGUSLBuiltinCode.Round:begin
     result:='floor('+Arguments+'+0.5)';
     exit;
    end;
    TGUSLBuiltinCode.FMA,TGUSLBuiltinCode.BitCount..TGUSLBuiltinCode.BitInsert,TGUSLBuiltinCode.PackDouble2x32..TGUSLBuiltinCode.Ldexp,
    TGUSLBuiltinCode.Frexp..TGUSLBuiltinCode.IMulExtended:begin
     NeedVersion(aCall,400,string(Name));
    end;
    TGUSLBuiltinCode.DFDXFine..TGUSLBuiltinCode.FWidthCoarse:begin
     NeedVersion(aCall,450,string(Name));
    end;
    TGUSLBuiltinCode.PackSnorm4x8..TGUSLBuiltinCode.UnpackUnorm2x16:begin
     NeedVersion(aCall,420,string(Name));
    end;
    TGUSLBuiltinCode.MemoryBarrierBuffer..TGUSLBuiltinCode.GroupMemoryBarrier:begin
     if Info.Code=TGUSLBuiltinCode.MemoryBarrierImage then begin
      NeedVersion(aCall,420,string(Name));
     end else begin
      NeedVersion(aCall,430,string(Name));
     end;
    end;
    TGUSLBuiltinCode.AtomicCompareExchange:begin
     Name:='atomicCompSwap';
    end;
    TGUSLBuiltinCode.FloatBitsToUInt,TGUSLBuiltinCode.FloatBitsToInt,TGUSLBuiltinCode.UIntBitsToFloat,TGUSLBuiltinCode.IntBitsToFloat:begin
     NeedVersion(aCall,330,string(Name));
    end;
    TGUSLBuiltinCode.PackHalf2x16,TGUSLBuiltinCode.UnpackHalf2x16:begin
     NeedVersion(aCall,420,string(Name));
    end;
    TGUSLBuiltinCode.Barrier:begin
     // Order SSBO and shared memory for the workgroup before all invocations rendezvous.
     Helper('void gusl_barrier() { groupMemoryBarrier(); barrier(); }');
     Name:='gusl_barrier';
    end;
    TGUSLBuiltinCode.SubgroupAdd..TGUSLBuiltinCode.SubgroupBroadcastFirst,TGUSLBuiltinCode.SubgroupElect..TGUSLBuiltinCode.SubgroupExclusiveMul,
    TGUSLBuiltinCode.SubgroupInclusiveMin..TGUSLBuiltinCode.SubgroupExclusiveXor:begin
     NeedVersion(aCall,430,string(Name));
     case Info.Code of
      TGUSLBuiltinCode.SubgroupElect:begin
       Extension('GL_KHR_shader_subgroup_basic');
      end;
      TGUSLBuiltinCode.SubgroupAdd..TGUSLBuiltinCode.SubgroupMin,TGUSLBuiltinCode.SubgroupInclusiveAdd..TGUSLBuiltinCode.SubgroupExclusiveMul,
      TGUSLBuiltinCode.SubgroupInclusiveMin..TGUSLBuiltinCode.SubgroupExclusiveXor:begin
       Extension('GL_KHR_shader_subgroup_arithmetic');
      end;
      TGUSLBuiltinCode.SubgroupShuffle,TGUSLBuiltinCode.SubgroupShuffleXor:begin
       Extension('GL_KHR_shader_subgroup_shuffle');
      end;
      TGUSLBuiltinCode.SubgroupBroadcast:begin
       Name:=Broadcast(aCall);
      end;
      else begin
       Extension('GL_KHR_shader_subgroup_ballot');
      end;
     end;
    end;
    TGUSLBuiltinCode.Dot4I8Packed:begin
     Helper('int gusl_dot_i8(uint a, uint b) {'+#10+
            ' int r=0;'+#10+
            ' for(int i=0;i<32;i+=8) {'+#10+
            '  r+=(int(((a>>i)&255u)^128u)-128)*(int(((b>>i)&255u)^128u)-128);'+#10+
            ' }'+#10+
            ' return r;'+#10+
            '}');
     Name:='gusl_dot_i8';
    end;
    TGUSLBuiltinCode.Dot4U8Packed:begin
     Helper('uint gusl_dot_u8(uint a, uint b) {'+#10+
            ' uint r=0u;'+#10+
            ' for(int i=0;i<32;i+=8) r+=((a>>i)&255u)*((b>>i)&255u);'+#10+
            ' return r;'+#10+
            '}');
     Name:='gusl_dot_u8';
    end;
    TGUSLBuiltinCode.CoopMatMulI8,TGUSLBuiltinCode.SIMDMatMulHalf8x8:begin
     Fail(aCall,'OpenGL GLSL does not implement '+string(Name));
    end;
    TGUSLBuiltinCode.SetMeshOutputs:begin
     Name:='gusl_setMeshOutputs';
    end;
    TGUSLBuiltinCode.EmitMeshTasks:begin
     Name:='gusl_emitMeshTasks';
    end;
    else begin
    end;
   end;
  end;
  else begin
   Fail(aCall,'OpenGL GLSL has no ray tracing shader API');
   result:='';
   exit;
  end;
 end;
 result:=Name+'('+Arguments+')';
end;

// Only indexed storage elements have a narrower physical type than their GUSL value.
function TGUSLGLSLWriter.NarrowStorage(const aExpression:TGUSLOperand;out aType:TGUSLType):boolean;
var Indexed:TGUSLOperand;
begin
 result:=false;
 if not (aExpression.Op=TGUSLIRValueOp.Index) then begin
  exit;
 end;
 Indexed:=aExpression;
 if not (Indexed.Input(0).Op=TGUSLIRValueOp.Symbol) then begin
  exit;
 end;
 aType:=Indexed.Input(0).Variable.VariableType;
 result:=aType.IsStorageOnly;
end;

function TGUSLGLSLWriter.NarrowUpdate(const aTarget:TGUSLOperand;const aType:TGUSLType;const aOperator:TGUSLAssignmentOperator;
                                      const aRightType:TGUSLType;const aValue:TGUSLUTF8String;const aPost:boolean):TGUSLUTF8String;
var Name,Wide,Native,Right,Qualifier,Compute,Body,OperatorSymbol:TGUSLUTF8String;
begin

 Wide:=TypeName(aType.LoadedType);
 Native:=TypeName(aType);
 Right:=TypeName(aRightType);
 Name:='gusl_store_'+Native+'_'+IntToStr(ord(aOperator))+'_'+Right;
 if aPost then begin
  Name:=Name+'_post';
 end;

 // A compound assignment reads the previous value at arithmetic width.
 if aOperator=TGUSLAssignmentOperator.Assign then begin
  Qualifier:='out';
  Body:='';
  Compute:='b';
 end else begin
  Qualifier:='inout';
  Body:=Wide+' old='+Wide+'(a); ';
  OperatorSymbol:=AssignmentSymbols[aOperator];
  if (aOperator=TGUSLAssignmentOperator.Modulo) and (Wide='int') then begin
   Compute:='old-(old/b)*b';
  end else begin
   Compute:='old'+Copy(OperatorSymbol,1,length(OperatorSymbol)-1)+'b';
  end;
  if aOperator in [TGUSLAssignmentOperator.Divide,TGUSLAssignmentOperator.Modulo] then begin
   Compute:='b=='+Right+'(0) ? '+Wide+'(0) : '+Compute;
  end;
 end;

 // The stored value is narrowed even when the expression returns the old value.
 Body:=Body+Wide+' value='+Compute+'; a='+Native+'(value); ';
 if aPost then begin
  Body:=Body+'return old;';
 end else begin
  Body:=Body+'return value;';
 end;
 Helper(Wide+' '+Name+'('+Qualifier+' '+Native+' a, '+Right+' b) { '+Body+' }');
 result:=Name+'('+Expression(aTarget,true)+','+aValue+')';

end;

// Convert a physical aggregate when its value is consumed.
function TGUSLGLSLWriter.Expression(const aExpression:TGUSLOperand;const aTarget:boolean):TGUSLUTF8String;
begin
 result:=RawExpression(aExpression,aTarget);
 if (not aTarget) and RowStorage(aExpression) then begin
  result:=RowConversion(aExpression.ExpressionType,true)+'('+result+')';
 end;
end;

function TGUSLGLSLWriter.RawExpression(const aExpression:TGUSLOperand;const aTarget:boolean):TGUSLUTF8String;
var Literal:TGUSLOperand;
    Variable:TGUSLVariable;
    Assignment:TGUSLOperand;
    BinaryOperator:TGUSLBinaryOperator;
    Native:TGUSLType;
    Unary:TGUSLOperand;
    Update:TGUSLAssignmentOperator;
    Member:TGUSLOperand;
    Index:TGUSLInt32;
    Swizzle:TGUSLUTF8String;
begin
 if aExpression.Op=TGUSLIRValueOp.Literal then begin
  Literal:=aExpression;
  case Literal.Data.LiteralKind of
   TGUSLLiteralKind.Int:begin
    result:=TGUSLUTF8String(IntToStr(Literal.Data.IntegerValue));
    if Literal.Data.IntegerValue<0 then begin
     result:='('+result+')';
    end;
   end;
   TGUSLLiteralKind.UInt:begin
    result:=UIntToStr(TGUSLUInt32(Literal.Data.IntegerValue))+'u';
   end;
   TGUSLLiteralKind.Int64_:begin
    Extension('GL_ARB_gpu_shader_int64');
    result:=IntToStr(Literal.Data.IntegerValue)+'l';
   end;
   TGUSLLiteralKind.UInt64_:begin
    Extension('GL_ARB_gpu_shader_int64');
    result:=UIntToStr(TGUSLUInt64(Literal.Data.IntegerValue))+'ul';
   end;
   TGUSLLiteralKind.Double_:begin
    NeedVersion(Literal,400,'64-bit floating-point literal');
    result:=GUSLFloatText(Literal.Data.FloatValue)+'lf';
   end;
   TGUSLLiteralKind.Float:begin
    result:=GUSLFloatText(Literal.Data.FloatValue);
    if Literal.ExpressionType.Base=TGUSLBase.Half then begin
     result:=TypeName(Literal.ExpressionType)+'('+result+')';
    end;
   end;
   else begin
    if Literal.Data.BoolValue then begin
     result:='true';
    end else begin
     result:='false';
    end;
   end;
  end;
 end else if aExpression.Op=TGUSLIRValueOp.Symbol then begin
  Variable:=aExpression.Variable;
  if fUniformInitializer and Variable.ModuleConstant then begin
   result:=Expression(GUSLConstantOperand(fIRModule,Variable));
   exit;
  end;
  result:=NameOf(Variable);
 end else if aExpression.Op=TGUSLIRValueOp.Unary then begin
  Unary:=aExpression;
  CheckValueType(Unary,Unary.Input(0).ExpressionType);

  // The arithmetic for a narrow buffer element takes place at its loaded width.
  if (Unary.Data.UnaryOperator in [TGUSLUnaryOperator.PreIncrement..TGUSLUnaryOperator.PostDecrement]) and
     NarrowStorage(Unary.Input(0),Native) then begin
   if Unary.Data.UnaryOperator in [TGUSLUnaryOperator.PreIncrement,TGUSLUnaryOperator.PostIncrement] then begin
    Update:=TGUSLAssignmentOperator.Add;
   end else begin
    Update:=TGUSLAssignmentOperator.Subtract;
   end;
   result:=NarrowUpdate(Unary.Input(0),Native,Update,Native.LoadedType,TypeName(Native.LoadedType)+'(1)',
                        Unary.Data.UnaryOperator in [TGUSLUnaryOperator.PostIncrement,TGUSLUnaryOperator.PostDecrement]);
   exit;
  end;

  case Unary.Data.UnaryOperator of
   TGUSLUnaryOperator.Negate:begin
    result:='(-'+Expression(aExpression.Input(0))+')';
   end;
   TGUSLUnaryOperator.Plus:begin
    result:='(+'+Expression(aExpression.Input(0))+')';
   end;
   TGUSLUnaryOperator.Invert:begin
    result:='(!'+Expression(aExpression.Input(0))+')';
   end;
   TGUSLUnaryOperator.BitNot:begin
    result:='(~'+Expression(aExpression.Input(0))+')';
   end;
   TGUSLUnaryOperator.PreIncrement:begin
    result:='(++'+Expression(aExpression.Input(0))+')';
   end;
   TGUSLUnaryOperator.PreDecrement:begin
    result:='(--'+Expression(aExpression.Input(0))+')';
   end;
   TGUSLUnaryOperator.PostIncrement:begin
    result:='('+Expression(aExpression.Input(0))+'++)';
   end;
   else begin
    result:='('+Expression(aExpression.Input(0))+'--)';
   end;
  end;
 end else if aExpression.Op=TGUSLIRValueOp.Binary then begin
  result:=Binary(aExpression);
 end else if aExpression.Op in [TGUSLIRValueOp.Select,TGUSLIRValueOp.Phi] then begin
  CheckValueType(aExpression,aExpression.ExpressionType);
  if aExpression.Input(0).ExpressionType.Size>1 then begin
   result:=SelectFunction(aExpression.ExpressionType)+'('+Expression(aExpression.Input(0))+','+
           Expression(aExpression.Input(1))+','+Expression(aExpression.Input(2))+')';
  end else begin
   result:='('+Expression(aExpression.Input(0))+'?'+Expression(aExpression.Input(1))+':'+
           Expression(aExpression.Input(2))+')';
  end;
 end else if aExpression.Op=TGUSLIRValueOp.Store then begin
  Assignment:=aExpression;
  if RowStorage(Assignment.Input(0)) then begin
   result:=RowConversion(Assignment.Input(0).ExpressionType,false)+'_store('+Expression(Assignment.Input(0),true)+','+
           Expression(Assignment.Input(1))+')';
   exit;
  end;
  if Assignment.Data.StoreOperator<>TGUSLAssignmentOperator.Assign then begin
   CheckValueType(Assignment,Assignment.Input(0).ExpressionType);
  end;
  if NarrowStorage(Assignment.Input(0),Native) then begin
   result:=NarrowUpdate(Assignment.Input(0),Native,Assignment.Data.StoreOperator,Assignment.Input(1).ExpressionType,
                        Expression(Assignment.Input(1)),false);
   exit;
  end;

  // These compound operators share the arithmetic rules of their binary counterparts.
  case Assignment.Data.StoreOperator of
   TGUSLAssignmentOperator.Modulo:begin
    BinaryOperator:=TGUSLBinaryOperator.Modulo;
   end;
   TGUSLAssignmentOperator.Divide:begin
    BinaryOperator:=TGUSLBinaryOperator.Divide;
   end;
   TGUSLAssignmentOperator.Multiply:begin
    BinaryOperator:=TGUSLBinaryOperator.Multiply;
   end;
   else begin
    BinaryOperator:=TGUSLBinaryOperator.Add;
   end;
  end;
  if (BinaryOperator=TGUSLBinaryOperator.Modulo) or
     ((BinaryOperator=TGUSLBinaryOperator.Divide) and aExpression.ExpressionType.IsInteger) then begin
   result:=Arithmetic(BinaryOperator,aExpression.ExpressionType,true)+'('+Expression(Assignment.Input(0))+','+Expression(Assignment.Input(1))+')';
  end else begin
   result:='('+Expression(Assignment.Input(0))+AssignmentSymbols[Assignment.Data.StoreOperator]+Expression(Assignment.Input(1))+')';
  end;
 end else if aExpression.Op=TGUSLIRValueOp.Member then begin
  Member:=aExpression;
  if Member.Data.MemberIndex>=0 then begin
   result:=RawExpression(Member.Input(0))+'.'+MemberName(Member.Input(0).ExpressionType.Struct,Member.Data.MemberIndex);
   exit;
  end;
  Swizzle:='';
  for Index:=0 to Member.Data.ComponentCount-1 do begin
   Swizzle:=Swizzle+TGUSLUTF8String(Copy('xyzw',Member.Data.Swizzle[Index]+1,1));
  end;
  if Member.Input(0).ExpressionType.IsScalar then begin
   if Member.Data.ComponentCount=1 then begin
    result:=Expression(Member.Input(0));
    exit;
   end;
   result:=TypeName(Member.ExpressionType)+'('+Expression(Member.Input(0))+')';
  end else begin
   result:=Expression(Member.Input(0))+'.'+Swizzle;
  end;
 end else if aExpression.Op=TGUSLIRValueOp.Index then begin
  result:=RawExpression(aExpression.Input(0))+'['+Expression(aExpression.Input(1))+']';
  Variable:=aExpression.ResourceVariable;
  if (assigned(Variable) and (Variable.Kind=TGUSLVariableKind.UniformBuffer)) and
     ((Variable.DescriptorLength<>0) and not Variable.DirectBlock) then begin
   result:=result+'.data';
  end;
  if (not aTarget) and NarrowStorage(aExpression,Native) then begin
   result:=TypeName(Native.LoadedType)+'('+result+')';
  end;
 end else if aExpression.Op=TGUSLIRValueOp.Call then begin
  result:=Call(aExpression);
 end else if aExpression.Op=TGUSLIRValueOp.Convert then begin
  result:=TypeName(aExpression.ExpressionType)+'('+Expression(aExpression.Input(0))+')';
 end else begin
  Fail(aExpression,'Unsupported expression in OpenGL GLSL');
  result:='';
 end;
end;

// Leaf instructions reached through the structured module control flow.
procedure TGUSLGLSLWriter.WriteIRStatement(const aRegion:TGUSLIRRegion);
var Index:TGUSLInt32;
    Variable:TGUSLVariable;
    Value:TGUSLOperand;
    Text:TGUSLUTF8String;
begin
 case aRegion.Op of
  TGUSLIRRegionOp.Declare:begin
   for Index:=0 to length(aRegion.Variables)-1 do begin
    Variable:=aRegion.Variables[Index];
    Value:=fIRModule.ValueRef(aRegion.Inputs[Index]);
    CheckValueType(Variable,Variable.VariableType);
    Text:=Field(Variable.VariableType,NameOf(Variable));
    if fProgram.Precise and (Variable.VariableType.Base in [TGUSLBase.Float,TGUSLBase.Half,TGUSLBase.Double_]) then begin
     Text:='precise '+Text;
    end;
    if Value.Valid then begin
     Text:=Text+'='+Expression(Value);
    end;
    Line(Text+';');
   end;
  end;
  TGUSLIRRegionOp.Discard:begin
   Line('discard;');
  end;
  else begin
  end;
 end;
end;

procedure TGUSLGLSLWriter.Statement(const aStatement:TGUSLStatement);
var Index:TGUSLInt32;
    Arm:TGUSLSwitchArm;
    Selection:TGUSLSwitch;
    Declaration:TGUSLDeclaration;
    ForStatement:TGUSLFor;
    Variable:TGUSLVariable;
    Init,Declarator:TGUSLUTF8String;
 procedure Body(const aBody:TGUSLStatement);
 begin
  if aBody is TGUSLBlock then begin
   Statement(aBody);
  end else begin
   Line('{');
   inc(fIndent);
   Statement(aBody);
   dec(fIndent);
   Line('}');
  end;
 end;
begin
 if not assigned(aStatement) then begin
  exit;
 end;
 if aStatement is TGUSLBlock then begin
  Line('{');
  inc(fIndent);
  for Index:=0 to length(TGUSLBlock(aStatement).Statements)-1 do begin
   Statement(TGUSLBlock(aStatement).Statements[Index]);
  end;
  dec(fIndent);
  Line('}');
 end else if aStatement is TGUSLDeclaration then begin
  Declaration:=TGUSLDeclaration(aStatement);
  for Index:=0 to length(Declaration.Variables)-1 do begin
   Variable:=Declaration.Variables[Index];
   CheckValueType(Variable,Variable.VariableType);
   Declarator:=Field(Variable.VariableType,NameOf(Variable));
   if fProgram.Precise and (Variable.VariableType.Base in [TGUSLBase.Float,TGUSLBase.Half,TGUSLBase.Double_]) then begin
    Declarator:='precise '+Declarator;
   end;
   if assigned(Declaration.Initializers[Index]) then begin
    Declarator:=Declarator+'='+Expression(Declaration.Initializers[Index]);
   end;
   Line(Declarator+';');
  end;
 end else if aStatement is TGUSLIf then begin
  Line('if('+Expression(TGUSLIf(aStatement).Condition)+')');
  Body(TGUSLIf(aStatement).ThenPart);
  if assigned(TGUSLIf(aStatement).ElsePart) then begin
   Line('else');
   Body(TGUSLIf(aStatement).ElsePart);
  end;
 end else if aStatement is TGUSLFor then begin
  ForStatement:=TGUSLFor(aStatement);

  // The beginning in a block of its own around the loop, so that what it declares stays in it
  Line('{');
  inc(fIndent);
  Statement(ForStatement.Init);
  Init:='';
  if assigned(ForStatement.ConditionDeclaration) then begin
   Declaration:=ForStatement.ConditionDeclaration;
   Declarator:=NameOf(Declaration.Variables[0]);
   Line('bool '+Declarator+';');
   Init:='('+Declarator+'='+Expression(Declaration.Initializers[0])+')';
  end else if assigned(ForStatement.Condition) then begin
   Init:=Expression(ForStatement.Condition);
  end else begin
   Init:='true';
  end;
  if assigned(ForStatement.Step) then begin
   Line('for(;'+Init+';'+Expression(ForStatement.Step)+')');
  end else begin
   Line('for(;'+Init+';)');
  end;
  Body(ForStatement.Body);
  dec(fIndent);
  Line('}');
 end else if aStatement is TGUSLWhile then begin
  if TGUSLWhile(aStatement).TestAfterBody then begin
   Line('do');
   Body(TGUSLWhile(aStatement).Body);
   Line('while('+Expression(TGUSLWhile(aStatement).Condition)+');');
  end else begin
   Line('while('+Expression(TGUSLWhile(aStatement).Condition)+')');
   Body(TGUSLWhile(aStatement).Body);
  end;
 end else if aStatement is TGUSLSwitch then begin
  Selection:=TGUSLSwitch(aStatement);
  Line('switch('+Expression(Selection.Selector)+') {');
  inc(fIndent);
  for Arm in Selection.Arms do begin
   if Arm.IsDefault then begin
    Line('default:');
   end else if Selection.Selector.ExpressionType.Base=TGUSLBase.UInt then begin
    Line('case '+IntToStr(Arm.Value)+'u:');
   end else begin
    Line('case '+IntToStr(Arm.Value)+':');
   end;
   Body(Arm.Body);
  end;
  dec(fIndent);
  Line('}');
 end else if aStatement is TGUSLDiscard then begin
  Line('discard;');
 end else if aStatement is TGUSLReturn then begin
  if assigned(TGUSLReturn(aStatement).Value) then begin
   Line('return '+Expression(TGUSLReturn(aStatement).Value)+';');
  end else begin
   Line('return;');
  end;
 end else if aStatement is TGUSLBreak then begin
  Line('break;');
 end else if aStatement is TGUSLContinue then begin
  Line('continue;');
 end else if aStatement is TGUSLExpressionStatement then begin
  Line(Expression(TGUSLExpressionStatement(aStatement).Expression)+';');
  if (TGUSLExpressionStatement(aStatement).Expression is TGUSLCall) and
     (TGUSLCall(TGUSLExpressionStatement(aStatement).Expression).Kind=TGUSLCallKind.Builtin) and
     (GUSLBuiltinAt(TGUSLCall(TGUSLExpressionStatement(aStatement).Expression).Builtin).Code=TGUSLBuiltinCode.EmitMeshTasks) then begin
   Line('return;');
  end;
 end else begin
  Fail(aStatement,'Unsupported statement in OpenGL GLSL');
 end;
end;

function TGUSLGLSLWriter.IRDivision(const aOperator:TGUSLBinaryOperator;const aType:TGUSLType;
                                    const aLeft,aRight:TGUSLUTF8String):TGUSLUTF8String;
begin
 result:=Arithmetic(aOperator,aType,false)+'('+aLeft+','+aRight+')';
end;

procedure TGUSLGLSLWriter.WriteFunction(const aFunction:TGUSLFunction);
var Index:TGUSLInt32;
    Head,Types:TGUSLUTF8String;
begin
 CheckValueType(aFunction,aFunction.ReturnType);
 Head:=TypeName(aFunction.ReturnType)+' '+aFunction.EmitName+'(';
 if fProgram.Precise and (aFunction.ReturnType.Base in [TGUSLBase.Float,TGUSLBase.Half,TGUSLBase.Double_]) then begin
  Head:='precise '+Head;
 end;
 if aFunction.SubroutineKind<>TGUSLSubroutineKind.None then begin
  NeedVersion(aFunction,400,'Shader subroutines');
  case aFunction.SubroutineKind of
   TGUSLSubroutineKind.Signature:begin
    Head:='subroutine '+Head;
   end;
   TGUSLSubroutineKind.Uniform_:begin
    Head:='subroutine uniform '+aFunction.SubroutineTypes[0].EmitName+' '+aFunction.EmitName;
    if aFunction.SubroutineCount>0 then begin
     Head:=Head+'['+IntToStr(aFunction.SubroutineCount)+']';
    end;
    if aFunction.SubroutineLocation>=0 then begin
     NeedVersion(aFunction,430,'Explicit subroutine uniform locations');
     Head:='layout(location='+IntToStr(aFunction.SubroutineLocation)+') '+Head;
    end;
    Line(Head+';');
    exit;
   end;
   TGUSLSubroutineKind.Implementation_:begin
    Types:='';
    for Index:=0 to length(aFunction.SubroutineTypes)-1 do begin
     if Index>0 then begin
      Types:=Types+',';
     end;
     Types:=Types+aFunction.SubroutineTypes[Index].EmitName;
    end;
    Head:='subroutine('+Types+') '+Head;
    if aFunction.SubroutineLocation>=0 then begin
     NeedVersion(aFunction,430,'Explicit subroutine indices');
     Head:='layout(index='+IntToStr(aFunction.SubroutineLocation)+') '+Head;
    end;
   end;
   else begin
   end;
  end;
 end;
 for Index:=0 to length(aFunction.Parameters)-1 do begin
  if Index>0 then begin
   Head:=Head+',';
  end;
  CheckValueType(aFunction,aFunction.Parameters[Index].ParameterType);
  if aFunction.Parameters[Index].Mode=TGUSLParameterMode.Output then begin
   Head:=Head+'out ';
  end else if aFunction.Parameters[Index].Mode=TGUSLParameterMode.InputOutput then begin
   Head:=Head+'inout ';
  end;
  Head:=Head+TypeName(aFunction.Parameters[Index].ParameterType)+' '+NameOf(aFunction.Parameters[Index].Variable);
 end;
 if aFunction.SubroutineKind=TGUSLSubroutineKind.Signature then begin
  Line(Head+');');
 end else begin
  Line(Head+')');
  if assigned(fIR) then begin
   GUSLWriteIRBody(fIR,fProgram,Line,TypeName,NameOf,IRDivision);
  end else if assigned(fIRModule) then begin
   GUSLWriteIRRegions(fIRModule,aFunction.Number,fIndent,Line,Expression,WriteIRStatement,NameOf,TypeName);
  end else begin
   Statement(aFunction.Body);
  end;
 end;
end;

// Task payloads link by block layout on OpenGL. Give equivalent nested structs and fields
// the same GLSL names even when the two GUSL stages name their types and members differently.
procedure TGUSLGLSLWriter.RegisterPayload(const aStruct:TGUSLStructType);
var Index,Layout:TGUSLInt32;
    Key:TGUSLUTF8String;
    MemberType:TGUSLType;
begin
 if fPayloadNames.Values[string(aStruct.Name)]<>'' then begin
  exit;
 end;
 Key:='';
 for Index:=0 to aStruct.Count-1 do begin
  MemberType:=aStruct[Index]^.MemberType;
  if MemberType.IsStruct then begin
   RegisterPayload(MemberType.Struct);
  end;
  Key:=Key+Field(MemberType,'m')+';';
 end;
 Layout:=fPayloadLayouts.IndexOf(string(Key));
 if Layout<0 then begin
  Layout:=fPayloadLayouts.AddObject(string(Key),aStruct);
 end;
 fPayloadNames.Values[string(aStruct.Name)]:='gusl_P'+IntToStr(Layout);
end;

function TGUSLGLSLWriter.MemberName(const aStruct:TGUSLStructType;const aIndex:TGUSLInt32):TGUSLUTF8String;
begin
 if aStruct.GLSLBuiltin then begin
  result:=aStruct[aIndex]^.Name;
 end else if fPayloadNames.Values[string(aStruct.Name)]<>'' then begin
  result:='m'+IntToStr(aIndex);
 end else begin
  result:='m_'+aStruct[aIndex]^.Name;
 end;
end;

procedure TGUSLGLSLWriter.WriteStruct(const aStruct:TGUSLStructType);
var Index:TGUSLInt32;
begin
 if aStruct.GLSLBuiltin then begin
  exit;
 end;
 Line('struct '+TypeName(TGUSLType.MakeStruct(aStruct))+' {');
 for Index:=0 to aStruct.Count-1 do begin
  Line(' '+Field(aStruct[Index]^.MemberType,MemberName(aStruct,Index))+';');
 end;
 Line('};');
end;

function TGUSLGLSLWriter.StageValue(const aVariable:TGUSLVariable;const aIndex:TGUSLUTF8String):TGUSLUTF8String;
var Path,Part:TGUSLUTF8String;
    FieldIndex,Dot:TGUSLInt32;
    ParentType:TGUSLType;
begin
 result:=NameOf(aVariable.Root)+aIndex;
 ParentType:=aVariable.Root.VariableType;
 Path:=Copy(aVariable.Name,length(aVariable.Root.Name)+2,MaxInt);
 while Path<>'' do begin
  Dot:=Pos('.',Path);
  if Dot=0 then begin
   Dot:=length(Path)+1;
  end;
  Part:=Copy(Path,1,Dot-1);
  Delete(Path,1,Dot);
  FieldIndex:=ParentType.Struct.IndexOf(Part);
  result:=result+'.'+MemberName(ParentType.Struct,FieldIndex);
  ParentType:=ParentType.Struct[FieldIndex]^.MemberType;
 end;
end;

procedure TGUSLGLSLWriter.WriteResources;
var LayoutIndex:TGUSLInt32;
    StructType:TGUSLStructType;
    Variable:TGUSLVariable;
    Declaration:TGUSLDeclaration;
    Initializer:TGUSLOperand;
    Value,Access,Size,Name:TGUSLUTF8String;
    Pair:TGUSLSamplingPair;

 // The outer block sets the default order for members without a qualifier.
 function BlockLayoutText(const aVariable:TGUSLVariable):TGUSLUTF8String;
 begin
  result:=GUSLBlockLayoutNames[aVariable.BlockLayout];
  if aVariable.BlockRowMajor then begin
   result:=result+', row_major';
  end;
 end;

 // Direct block members can specify their offsets and matrix storage order in GLSL.
 procedure BlockFields(const aVariable:TGUSLVariable);
 var Index,PreviousEnd,Gap,PaddingSize:TGUSLInt32;
     Member:PGUSLStructMember;
     PaddingType:TGUSLType;
     Qualifiers:TGUSLUTF8String;

  procedure Append(const aText:TGUSLUTF8String);
  begin
   if Qualifiers<>'' then begin
    Qualifiers:=Qualifiers+', ';
   end;
   Qualifiers:=Qualifiers+aText;
  end;

 begin

  PreviousEnd:=0;
  for Index:=0 to aVariable.VariableType.Struct.Count-1 do begin
   Member:=aVariable.VariableType.Struct[Index];
   Qualifiers:='';

   if (Member^.Layout.Offset>=0) or (Member^.Layout.Alignment>0) then begin
    if fVersion<440 then begin
     Extension('GL_ARB_enhanced_layouts');
    end;
    if Member^.MemberType.ArrayLength<0 then begin
     // Some drivers reject offset on an unsized array. End the padding at its first byte.
     Gap:=Member^.BlockOffset-PreviousEnd;
     if Gap>0 then begin
      if (Gap>=4) and ((Member^.BlockOffset mod 4)=0) then begin
       PaddingType:=TGUSLType.UIntType;
      end else if (Gap>=2) and ((Member^.BlockOffset mod 2)=0) then begin
       PaddingType:=TGUSLType.Make(TGUSLBase.UInt16);
      end else begin
       PaddingType:=TGUSLType.Make(TGUSLBase.UInt8);
      end;
      PaddingSize:=PaddingType.ScalarBytes;
      Line(' layout(offset='+IntToStr(Member^.BlockOffset-PaddingSize)+') '+TypeName(PaddingType)+' gusl_padding;');
     end;
    end else begin
     if Member^.Layout.Offset>=0 then begin
      Append('offset='+IntToStr(Member^.Layout.Offset));
     end;
     if Member^.Layout.Alignment>0 then begin
      Append('align='+IntToStr(Member^.Layout.Alignment));
     end;
    end;
   end;

   // An explicit member qualifier takes precedence over the block default.
   if Member^.Layout.MatrixOrderSpecified and (Member^.MemberType.Matrix or Member^.MemberType.IsStruct) then begin
    if Member^.Layout.ColumnMajor then begin
     Append('column_major');
    end else begin
     Append('row_major');
    end;
   end;
   if Qualifiers<>'' then begin
    Qualifiers:='layout('+Qualifiers+') ';
   end;
   Line(' '+Qualifiers+Field(Member^.MemberType,MemberName(aVariable.VariableType.Struct,Index),Member^.MemberType.RowMajorStorage)+';');
   PreviousEnd:=Member^.BlockOffset+GUSLBlockSize(Member^.MemberType,aVariable.BlockLayout);
  end;

 end;

 procedure RegisterBlock(const aVariable:TGUSLVariable);
 var Index:TGUSLInt32;
     Member:PGUSLStructMember;
 begin
  if aVariable.DirectBlock then begin
   for Index:=0 to aVariable.VariableType.Struct.Count-1 do begin
    Member:=aVariable.VariableType.Struct[Index];
    if Member^.MemberType.RowMajorStorage then begin
     RegisterRowStruct(Member^.MemberType);
    end;
   end;
  end else if aVariable.BlockRowMajor then begin
   RegisterRowStruct(aVariable.VariableType);
  end;
 end;

 function MemoryAccess(const aVariable:TGUSLVariable):TGUSLUTF8String;
 var Qualifier:TGUSLMemoryQualifier;
     Qualifiers:TGUSLMemoryQualifiers;
 begin
  Qualifiers:=aVariable.MemoryQualifiers;
  if aVariable.Kind=TGUSLVariableKind.Buffer then begin
   Include(Qualifiers,TGUSLMemoryQualifier.Coherent);
   // A later ordinary load can alias an atomic update through another block index.
   if (aVariable.DescriptorLength>0) and aVariable.AtomicAccess then begin
    Include(Qualifiers,TGUSLMemoryQualifier.Volatile_);
   end;
  end;

  result:='';
  for Qualifier:=low(Qualifier) to high(Qualifier) do begin
   if Qualifier in Qualifiers then begin
    result:=result+GUSLMemoryQualifierNames[Qualifier]+' ';
   end;
  end;
 end;
begin

 // Counter buffers use their own OpenGL binding namespace.
 for Variable in fProgram.AtomicCounters do begin
  Size:='';
  if Variable.DescriptorLength>0 then begin
   Size:='['+IntToStr(Variable.DescriptorLength)+']';
  end;
  Line('layout(binding='+IntToStr(Variable.BufferIndex)+',offset='+IntToStr(Variable.CounterOffset)+') uniform atomic_uint '+
       NameOf(Variable)+Size+';');
 end;

 for LayoutIndex:=0 to length(fProgram.SamplingPairs)-1 do begin
  Pair:=fProgram.SamplingPairs[LayoutIndex];
  Name:=GUSLGLSLSamplerName(fStage,LayoutIndex);
  Value:=Pair.Texture.TextureType.TypeName('sampler');
  if Pair.Texture.TextureType.Multisampled then begin
   NeedVersion(Pair.Texture,150,'Multisample textures');
  end;
  if Pair.Texture.TextureType.Shape=TGUSLTextureShape.TextureCubeArray then begin
   NeedVersion(Pair.Texture,400,'Cube array textures');
  end;
  if (Pair.Texture.DescriptorLength<>0) or (Pair.Sampler.DescriptorLength<>0) then begin
   NeedVersion(Pair.Texture,430,'Bindless texture tables');
   Extension('GL_ARB_bindless_texture');
   Extension('GL_NV_gpu_shader5');
   Line('layout(std430) readonly buffer '+Name+'_table { '+Value+' '+Name+'[]; };');
   if (Pair.Texture<>Pair.Sampler) and (Pair.Texture.DescriptorLength<>0) and (Pair.Sampler.DescriptorLength<>0) then begin
    Line('uniform uint '+Name+'_stride;');
   end;
  end else begin
   Line('uniform '+Value+' '+Name+';');
  end;
 end;

 // The payload structs precede the declarations that use them.
 if assigned(fProgram.Payload) then begin
  RegisterPayload(fProgram.Payload.VariableType.Struct);
 end;
 for LayoutIndex:=0 to fPayloadLayouts.Count-1 do begin
  WriteStruct(TGUSLStructType(fPayloadLayouts.Objects[LayoutIndex]));
 end;
 for StructType in fProgram.Structs do begin
  if (not StructType.InterfaceBlock) and (fPayloadNames.Values[string(StructType.Name)]='') then begin
   WriteStruct(StructType);
  end;
 end;
 for Variable in fProgram.Descriptors do begin
  if Variable.Kind=TGUSLVariableKind.UniformBuffer then begin
   RegisterBlock(Variable);
  end;
 end;
 for Variable in fProgram.Buffers do begin
  RegisterBlock(Variable);
 end;

 for Variable in fProgram.UniformValues do begin
  Value:='';
  if Variable.Location>=0 then begin
   if fVersion<430 then begin
    Extension('GL_ARB_explicit_uniform_location');
   end;
   Value:='layout(location='+IntToStr(Variable.Location)+') ';
  end;
  Value:=Value+'uniform '+Field(Variable.VariableType,NameOf(Variable));
  Initializer:=GUSLConstantOperand(fIRModule,Variable);
  if Initializer.Valid then begin
   fUniformInitializer:=true;
   try
    Value:=Value+' = '+Expression(Initializer);
   finally
    fUniformInitializer:=false;
   end;
  end;
  Line(Value+';');
 end;

 // A specialization constant supplies a default that the caller can override before compilation.
 for Variable in fProgram.Specs do begin
  case Variable.VariableType.Base of
   TGUSLBase.Bool:begin
    if Variable.SpecInt<>0 then begin
     Value:='true';
    end else begin
     Value:='false';
    end;
   end;
   TGUSLBase.Float:begin
    Value:=GUSLFloatText(Variable.SpecFloat);
   end;
   TGUSLBase.Double_:begin
    Value:=GUSLFloatText(Variable.SpecFloat)+'lf';
   end;
   TGUSLBase.UInt:begin
    Value:=IntToStr(Variable.SpecInt)+'u';
   end;
   else begin
    Value:=IntToStr(Variable.SpecInt);
   end;
  end;
  Line('#ifndef '+GUSLGLSLSpecName(Variable));
  Line('#define '+GUSLGLSLSpecName(Variable)+' '+Value);
  Line('#endif');
 end;

 for Variable in fProgram.PushConstants do begin
  Line('uniform '+Field(Variable.VariableType,NameOf(Variable))+';');
 end;
 for Variable in fProgram.Descriptors do begin
  if not (Variable.Kind in [TGUSLVariableKind.StorageImage,TGUSLVariableKind.UniformBuffer]) then begin
   continue;
  end;
  Name:=NameOf(Variable);
  Size:='';
  if Variable.DescriptorLength<0 then begin
   Fail(Variable,'OpenGL requires a fixed descriptor count for image uniforms and uniform blocks');
  end else if Variable.DescriptorLength>0 then begin
   NeedVersion(Variable,430,'Indexed image and uniform block arrays');
   Extension('GL_NV_gpu_shader5');
   Size:='['+IntToStr(Variable.DescriptorLength)+']';
  end;
  if Variable.Kind=TGUSLVariableKind.UniformBuffer then begin
   if Variable.BlockLayout=TGUSLBlockLayout.STD430 then begin
    Extension('GL_NV_uniform_buffer_std430_layout');
   end else if Variable.BlockLayout=TGUSLBlockLayout.Scalar then begin
    Fail(Variable,'Scalar uniform layout is unavailable in desktop OpenGL');
   end;
   Value:='layout('+BlockLayoutText(Variable)+') uniform '+GUSLGLSLBlockName(fStage,Variable)+' { ';
   if Variable.DirectBlock then begin
    Line(Value);
    BlockFields(Variable);
    Line('} '+Name+Size+';');
   end else if Size='' then begin
    Line(Value+Field(Variable.VariableType,Name,Variable.BlockRowMajor)+'; };');
   end else begin
    Line(Value+Field(Variable.VariableType,'data',Variable.BlockRowMajor)+'; } '+Name+Size+';');
   end;
  end else begin
   NeedVersion(Variable,420,'Storage images');
   Access:='';
   if Variable.ReadOnly then begin
    Access:='readonly ';
   end else if Variable.WriteOnly then begin
    Access:='writeonly ';
   end;
   Value:=Variable.TextureType.TypeName('image');
   if (Variable.TextureType.Base=TGUSLBase.Float) and (Variable.VariableType.Base=TGUSLBase.Int) then begin
    Value:='i'+Value;
   end else if (Variable.TextureType.Base=TGUSLBase.Float) and (Variable.VariableType.Base=TGUSLBase.UInt) then begin
    Value:='u'+Value;
   end;
   Line('layout('+GUSLImageFormatNames[Variable.ImageFormat]+') uniform '+MemoryAccess(Variable)+Access+Value+' '+Name+Size+';');
  end;
 end;
 for Variable in fProgram.Buffers do begin
  NeedVersion(Variable,430,'Shader storage buffers');
  Size:='';
  if Variable.DescriptorLength<0 then begin
   Fail(Variable,'OpenGL requires a fixed descriptor count for storage block arrays');
  end else if Variable.DescriptorLength>0 then begin
   Size:='['+IntToStr(Variable.DescriptorLength)+']';
  end;
  Access:=MemoryAccess(Variable);
  if Variable.ReadOnly then begin
   Access:=Access+'readonly ';
  end else if Variable.WriteOnly then begin
   Access:=Access+'writeonly ';
  end;
  Line('layout('+BlockLayoutText(Variable)+', binding='+IntToStr(Variable.BufferIndex)+') '+Access+'buffer '+GUSLGLSLBlockName(fStage,Variable)+' {');
  if Variable.DirectBlock then begin
   BlockFields(Variable);
  end else begin
   Line(' '+StorageType(Variable.VariableType,Variable.BlockRowMajor)+' data[];');
  end;
  Line('} gusl_buf'+IntToStr(Variable.Binding)+Size+';');
 end;

 for Variable in fProgram.Shareds do begin
  if assigned(Variable.ArraySpec) then begin
   Size:=GUSLGLSLSpecName(Variable.ArraySpec);
  end else begin
   Size:=IntToStr(Variable.ArrayLength);
  end;
  if Variable.IsArray then begin
   Size:='['+Size+']';
  end else begin
   Size:='';
  end;
  Line('shared '+Field(Variable.VariableType,NameOf(Variable)+Size)+';');
 end;
 for Declaration in fProgram.Constants do begin
  for Variable in Declaration.Variables do begin
   CheckValueType(Variable,Variable.VariableType);
   Line(Field(Variable.VariableType,NameOf(Variable))+';');
  end;
 end;
end;

procedure TGUSLGLSLWriter.WriteInterfaces;
const Dimensions:array[0..2] of char=('x','y','z');
      Topologies:array[TGUSLTopology] of shortstring=('points','lines','triangles');
var Variable:TGUSLVariable;
    EntryPoint:TGUSLFunction;
    Stream:TGUSLFeedbackBuffer;
    Dimension,Limit:TGUSLInt32;
    Prefix,Size,Suffix,LocalSize:TGUSLUTF8String;
begin
 EntryPoint:=fProgram.EntryPoint;
 if fStage in [TGUSLStage.Compute,TGUSLStage.Task,TGUSLStage.Mesh] then begin
  LocalSize:='';
  for Dimension:=0 to 2 do begin
   if assigned(EntryPoint.KernelSizes[Dimension].Spec) then begin
    Size:=GUSLGLSLSpecName(EntryPoint.KernelSizes[Dimension].Spec);
   end else begin
    Size:=IntToStr(EntryPoint.KernelSizes[Dimension].Value);
   end;
   if Dimension>0 then begin
    LocalSize:=LocalSize+', ';
   end;
   LocalSize:=LocalSize+'local_size_'+Dimensions[Dimension]+'='+Size;
  end;
  Line('layout('+LocalSize+') in;');
 end;
 if fStage in [TGUSLStage.Task,TGUSLStage.Mesh] then begin
  if fStage=TGUSLStage.Mesh then begin
   Line('layout('+Topologies[EntryPoint.Topology]+', max_vertices='+IntToStr(EntryPoint.MaxVertices)+
        ', max_primitives='+IntToStr(EntryPoint.MaxPrimitives)+') out;');
   if assigned(fProgram.Payload) then begin
    Line('#define GUSL_TASK_INPUT 1');
   end else begin
    Line('#ifndef GUSL_TASK_INPUT');
    Line('#define GUSL_TASK_INPUT 0');
    Line('#endif');
   end;
   Line('#if GUSL_TASK_INPUT');
   Prefix:='in';
  end else begin
   Prefix:='out';
  end;
  Line('taskNV '+Prefix+' gusl_TaskBlock {');
  Line(' uvec3 dimensions;');
  if assigned(fProgram.Payload) then begin
   Line(' '+TypeName(fProgram.Payload.VariableType)+' payload;');
  end;
  Line('} gusl_taskData;');
  if fStage=TGUSLStage.Mesh then begin
   Line('#endif');
   Line('uvec3 gusl_meshGroupID() {');
   Line('#if GUSL_TASK_INPUT');
   Line(' uvec3 n=gusl_taskData.dimensions; uint i=gl_WorkGroupID.x;');
   Line(' return uvec3(i%n.x,(i/n.x)%n.y,(i/n.x)/n.y);');
   Line('#else');
   Line(' return gl_WorkGroupID;');
   Line('#endif');
   Line('}');
   Line('shared uvec2 gusl_counts;');
   Line('void gusl_setMeshOutputs(uint vertices, uint primitives) {');
   Line(' if(gl_LocalInvocationIndex==0u) gusl_counts=uvec2(vertices,primitives);');
   Line('}');
  end else begin
   Line('void gusl_emitMeshTasks(uint x, uint y, uint z) {');
   Line(' if(gl_LocalInvocationIndex==0u) { gusl_taskData.dimensions=uvec3(x,y,z); gl_TaskCountNV=x*y*z; }');
   Line('}');
  end;
 end;

 // Legacy GLSL links varyings by name. Both stages derive that name from the GUSL location.
 for Stream in fProgram.FeedbackBuffers do begin
  NeedVersion(EntryPoint,440,'Transform feedback layouts');
  Line('layout(xfb_buffer='+IntToStr(Stream.Binding)+',xfb_stride='+IntToStr(Stream.Stride)+') out;');
 end;
 for Variable in fProgram.StageVariables do begin
  if Variable.MeshBuiltin then begin
   continue;
  end;
  Prefix:='';
  if (fVersion>=410) or
     ((fVersion>=330) and (((fStage=TGUSLStage.Vertex) and (Variable.Kind=TGUSLVariableKind.Input)) or
                           ((fStage=TGUSLStage.Fragment) and (Variable.Kind=TGUSLVariableKind.Output)))) then begin
   Prefix:='layout(location='+IntToStr(Variable.Location)+') ';
  end;
  if Variable.FeedbackOffset>=0 then begin
   Prefix:=Prefix+'layout(xfb_buffer='+IntToStr(Variable.FeedbackBuffer)+',xfb_offset='+IntToStr(Variable.FeedbackOffset)+') ';
  end;
  if Variable.LocationComponent>=0 then begin
   NeedVersion(Variable,440,'Component layout');
   Prefix:=Prefix+'layout(component='+IntToStr(Variable.LocationComponent)+') ';
  end;
  if Variable.ColorIndex>=0 then begin
   NeedVersion(Variable,330,'Dual-source color outputs');
   Prefix:=Prefix+'layout(index='+IntToStr(Variable.ColorIndex)+') ';
  end;
  if Variable.PerPrimitive then begin
   NeedVersion(Variable,450,'Per-primitive varyings');
   Extension('GL_NV_mesh_shader');
   Prefix:=Prefix+'perprimitiveNV ';
  end;
  if Variable.Flat then begin
   Prefix:=Prefix+'flat ';
  end;
  if Variable.InvariantOutput then begin
   Prefix:=Prefix+'invariant ';
  end;
  if (fProgram.Precise and (Variable.Kind=TGUSLVariableKind.Output)) and
     (Variable.VariableType.Base in [TGUSLBase.Float,TGUSLBase.Half,TGUSLBase.Double_]) then begin
   Prefix:=Prefix+'precise ';
  end;
  if TGUSLInterpolation.NoPerspective in Variable.Interpolation then begin
   Prefix:=Prefix+'noperspective ';
  end;
  if TGUSLInterpolation.Centroid in Variable.Interpolation then begin
   Prefix:=Prefix+'centroid ';
  end else if TGUSLInterpolation.Sample in Variable.Interpolation then begin
   NeedVersion(Variable,400,'Sample interpolation');
   Prefix:=Prefix+'sample ';
  end;
  if Variable.Kind=TGUSLVariableKind.Input then begin
   Prefix:=Prefix+'in ';
  end else begin
   Prefix:=Prefix+'out ';
  end;
  if Variable.IsArray then begin
   Suffix:='[]';
  end else begin
   Suffix:='';
  end;
  Line(Prefix+Field(Variable.VariableType,GUSLGLSLInterfaceName(fStage,Variable)+Suffix)+';');
 end;
 for Variable in fProgram.StageRoots do begin
  if Variable.IsArray then begin
   if Variable.PerPrimitive then begin
    Limit:=EntryPoint.MaxPrimitives;
   end else begin
    Limit:=EntryPoint.MaxVertices;
   end;
   Line('shared '+TypeName(Variable.VariableType)+' '+NameOf(Variable)+'['+IntToStr(Limit)+'];');
  end else begin
   Line(Field(Variable.VariableType,NameOf(Variable))+';');
  end;
 end;
end;

procedure TGUSLGLSLWriter.WriteEntry;
var Index,Components,Global:TGUSLInt32;
    Initializer:TGUSLOperand;
    EntryPoint:TGUSLFunction;
    Variable:TGUSLVariable;
    Declaration:TGUSLDeclaration;
    Value:TGUSLUTF8String;
 procedure MeshLoop(const aPerPrimitive:boolean);
 var Output:TGUSLVariable;
     CountComponent:char;
     Component:TGUSLInt32;
 begin
  if aPerPrimitive then begin
   CountComponent:='y';
  end else begin
   CountComponent:='x';
  end;
  Line('for(uint i=gl_LocalInvocationIndex;i<gusl_counts.'+CountComponent+
       ';i+=gl_WorkGroupSize.x*gl_WorkGroupSize.y*gl_WorkGroupSize.z) {');
  inc(fIndent);
  for Output in fProgram.StageVariables do begin
   if Output.PerPrimitive<>aPerPrimitive then begin
    continue;
   end;
   Value:=StageValue(Output,'[i]');
   if not Output.MeshBuiltin then begin
    Line(GUSLGLSLInterfaceName(fStage,Output)+'[i] = '+Value+';');
   end else if not Output.PerPrimitive then begin
    Line('gl_MeshVerticesNV[i].gl_Position = '+Value+';');
   end else if Components=1 then begin
    Line('gl_PrimitiveIndicesNV[i] = '+Value+';');
   end else begin
    for Component:=0 to Components-1 do begin
     Line('gl_PrimitiveIndicesNV[i*'+IntToStr(Components)+'u+'+IntToStr(Component)+'u] = '+Value+'['+IntToStr(Component)+'];');
    end;
   end;
  end;
  dec(fIndent);
  Line('}');
 end;
begin
 EntryPoint:=fProgram.EntryPoint;
 Line('void main() {');
 inc(fIndent);
 for Variable in fProgram.StageVariables do begin
  if Variable.Kind=TGUSLVariableKind.Input then begin
   Line(StageValue(Variable,'')+' = '+GUSLGLSLInterfaceName(fStage,Variable)+';');
  end;
 end;
 for Global:=0 to length(fProgram.Constants)-1 do begin
  Declaration:=fProgram.Constants[Global];
  for Index:=0 to length(Declaration.Variables)-1 do begin
   Initializer:=GUSLInitializer(fProgram,fIRModule,Global,Index);
   if Initializer.Valid then begin
    Line(NameOf(Declaration.Variables[Index])+' = '+Expression(Initializer)+';');
   end;
  end;
 end;

 if fStage=TGUSLStage.Task then begin
  Line('if(gl_LocalInvocationIndex==0u) gl_TaskCountNV=0u;');
 end;
 if fStage=TGUSLStage.Mesh then begin
  Line('if(gl_LocalInvocationIndex==0u) gusl_counts=uvec2(0);');
 end;
 if fStage=TGUSLStage.Vertex then begin
  Line('gl_Position = '+EntryPoint.EmitName+'();');
 end else begin
  if EntryPoint.Interlock<>TGUSLInterlock.None then begin
   Line('beginInvocationInterlockARB();');
  end;
  Line(EntryPoint.EmitName+'();');
  if EntryPoint.Interlock<>TGUSLInterlock.None then begin
   Line('endInvocationInterlockARB();');
  end;
 end;

 // An invocation can write a mesh vertex or primitive that another invocation will copy.
 if fStage=TGUSLStage.Mesh then begin
  Components:=ord(EntryPoint.Topology)+1;
  Line('barrier();');
  Line('if(gl_LocalInvocationIndex==0u) gl_PrimitiveCountNV=gusl_counts.y;');
  MeshLoop(false);
  MeshLoop(true);
 end else begin
  for Variable in fProgram.StageVariables do begin
   if Variable.Kind=TGUSLVariableKind.Output then begin
    Line(GUSLGLSLInterfaceName(fStage,Variable)+' = '+StageValue(Variable,'')+';');
   end;
  end;
 end;
 dec(fIndent);
 Line('}');
end;

function TGUSLGLSLWriter.Write(out aExtensions:TGUSLUTF8StringDynamicArray):TGUSLUTF8String;
var Index,InsertAt:TGUSLInt32;
    ShaderFunction:TGUSLFunction;
    Coordinates:TGUSLUTF8String;
begin

 if assigned(fIRModule) then begin
  fIRModule.NameFunctions;
 end else begin
  GUSLNameFunctions(fProgram,not assigned(fIR));
 end;

 GUSLLayoutProgram(fProgram,TGUSLTarget.GLSL);

 if ((fStage in GUSLRayStages) or fProgram.UsesRayQuery) or (length(fProgram.RayGlobals)>0) then begin
  Fail(fProgram.EntryPoint,'OpenGL GLSL has no KHR ray tracing pipeline or inline ray query API');
 end;

 if fStage=TGUSLStage.Compute then begin
  NeedVersion(fProgram.EntryPoint,430,'Compute shaders');
 end;

 if fStage in [TGUSLStage.Task,TGUSLStage.Mesh] then begin
  NeedVersion(fProgram.EntryPoint,450,'GL_NV_mesh_shader');
  Extension('GL_NV_mesh_shader');
 end;

 WriteResources;
 if fProgram.Precise then begin
  NeedVersion(fProgram.EntryPoint,400,'Precise arithmetic');
 end;
 if fProgram.InvariantPosition then begin
  Line('invariant gl_Position;');
 end;
 if fProgram.EntryPoint.Interlock<>TGUSLInterlock.None then begin
  NeedVersion(fProgram.EntryPoint,450,'Fragment interlock');
  Extension('GL_ARB_fragment_shader_interlock');
  Line('layout('+GUSLInterlockNames[fProgram.EntryPoint.Interlock]+') in;');
 end;
 if fProgram.EntryPoint.EarlyFragmentTests then begin
  NeedVersion(fProgram.EntryPoint,420,'Early fragment tests');
  Line('layout(early_fragment_tests) in;');
 end;
 if fProgram.EntryPoint.PostDepthCoverage then begin
  Extension('GL_ARB_post_depth_coverage');
  Line('layout(post_depth_coverage) in;');
 end;
 if fProgram.EntryPoint.OriginUpperLeft or fProgram.EntryPoint.PixelCenterInteger then begin
  if fVersion<150 then begin
   Extension('GL_ARB_fragment_coord_conventions');
  end;
  Coordinates:='';
  if fProgram.EntryPoint.OriginUpperLeft then begin
   Coordinates:='origin_upper_left';
  end;
  if fProgram.EntryPoint.PixelCenterInteger then begin
   if Coordinates<>'' then begin
    Coordinates:=Coordinates+',';
   end;
   Coordinates:=Coordinates+'pixel_center_integer';
  end;
  Line('layout('+Coordinates+') in vec4 gl_FragCoord;');
 end;
 if fProgram.EntryPoint.FragmentDepth<>TGUSLFragmentDepth.Default_ then begin
  if fVersion<420 then begin
   Extension('GL_ARB_conservative_depth');
  end;
  Line('layout('+GUSLFragmentDepthNames[fProgram.EntryPoint.FragmentDepth]+') out float gl_FragDepth;');
 end;
 if fProgram.EntryPoint.ClipDistanceCount>0 then begin
  if fStage=TGUSLStage.Vertex then begin
   Line('out float gl_ClipDistance['+IntToStr(fProgram.EntryPoint.ClipDistanceCount)+'];');
  end else begin
   Line('in float gl_ClipDistance['+IntToStr(fProgram.EntryPoint.ClipDistanceCount)+'];');
  end;
 end;

 if fProgram.EntryPoint.CullDistanceCount>0 then begin
  if fVersion<450 then begin
   Extension('GL_ARB_cull_distance');
  end;
  if fStage=TGUSLStage.Vertex then begin
   Line('out float gl_CullDistance['+IntToStr(fProgram.EntryPoint.CullDistanceCount)+'];');
  end else begin
   Line('in float gl_CullDistance['+IntToStr(fProgram.EntryPoint.CullDistanceCount)+'];');
  end;
 end;
 WriteInterfaces;

 InsertAt:=fOutput.Count;

 for ShaderFunction in fProgram.Functions do begin
  fWrapperStart:=fOutput.Count;
  WriteFunction(ShaderFunction);
 end;

 fWrapperStart:=fOutput.Count;
 WriteEntry;

 // The function bodies determine which uniforms, helpers and extension directives precede them.
 if fDrawCount then begin
  fOutput.Insert(InsertAt,'uniform uvec3 gusl_drawGroupCount;');
  inc(InsertAt);
  if fStage=TGUSLStage.Mesh then begin
   Helper('uvec3 gusl_meshGroupCount() {'+#10+'#if GUSL_TASK_INPUT'+#10+
          ' return gusl_taskData.dimensions;'+#10+'#else'+#10+' return gusl_drawGroupCount;'+#10+'#endif'+#10+'}');
  end;
 end;

 if fBaseInstance then begin
  fOutput.Insert(InsertAt,'uniform uint gusl_baseInstance;');
  inc(InsertAt);
 end;

 for Index:=0 to fHelpers.Count-1 do begin
  fOutput.Insert(InsertAt+Index,fHelpers[Index]);
 end;

 SetLength(aExtensions,fExtensions.Count);

 if fLegacyTexCoord then begin
  if fStage=TGUSLStage.Vertex then begin
   fOutput.Insert(0,'out vec4 gl_TexCoord[gl_MaxTextureCoords];');
  end else begin
   fOutput.Insert(0,'in vec4 gl_TexCoord[gl_MaxTextureCoords];');
  end;
 end;
 for Index:=0 to fExtensions.Count-1 do begin
  aExtensions[Index]:=TGUSLUTF8String(fExtensions[Index]);
  fOutput.Insert(Index,'#extension '+fExtensions[Index]+' : require');
 end;

 if fProgram.Options.GLSLCompatibility and (fVersion>=150) then begin
  fOutput.Insert(0,'#version '+IntToStr(fVersion)+' compatibility');
 end else begin
  // GLSL 1.40 exposes fixed-function built-ins through the OpenGL 3.1 extension.
  if fProgram.Options.GLSLCompatibility then begin
   fOutput.Insert(0,'#ifdef GL_ARB_compatibility'+#10+'#extension GL_ARB_compatibility : enable'+#10+'#endif');
  end;
  fOutput.Insert(0,'#version '+IntToStr(fVersion));
 end;

 result:=TGUSLUTF8String(fOutput.Text);

end;

function GUSLWriteGLSL(const aProgram:TGUSLProgram;out aExtensions:TGUSLUTF8StringDynamicArray):TGUSLUTF8String;
begin
 result:=GUSLWriteGLSL(aProgram,aExtensions,nil);
end;

function GUSLWriteGLSL(const aProgram:TGUSLProgram;out aExtensions:TGUSLUTF8StringDynamicArray;
                       const aIR:TGUSLIRFunction;const aModule:TGUSLIRModule):TGUSLUTF8String;
var Writer:TGUSLGLSLWriter;
begin
 Writer:=TGUSLGLSLWriter.Create(aProgram);
 try
  Writer.fIR:=aIR;
  Writer.fIRModule:=aModule;
  result:=Writer.Write(aExtensions);
 finally
  Writer.Free;
 end;
end;

end.
