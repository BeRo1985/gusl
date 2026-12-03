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

unit GUSL.ShaderLanguage.MSL;
{$i GUSL.inc}

// Emits Metal stage functions and their resource bindings from a checked program.

interface

uses SysUtils,
     Classes,
     Math,
     GUSL.Types,
     GUSL.ShaderLanguage.Types,
     GUSL.ShaderLanguage.Lexer,
     GUSL.ShaderLanguage.Syntax,
     GUSL.ShaderLanguage.RayTracing,
     GUSL.ShaderLanguage.Checker,
     GUSL.ShaderLanguage.Layout,
     GUSL.ShaderLanguage.IR,
     GUSL.ShaderLanguage.IR.Module;

function GUSLWriteMSL(const aProgram:TGUSLProgram):TGUSLUTF8String; overload;

// A verified SSA body of the same program can supply the entry function.
function GUSLWriteMSL(const aProgram:TGUSLProgram;const aIR:TGUSLIRFunction;const aModule:TGUSLIRModule=nil):TGUSLUTF8String; overload;

implementation

uses GUSL.ShaderLanguage.IR.Text;

// Emits Metal source from a checked shader program.
type { TGUSLMSLStorageAccess }

     TGUSLMSLStorageAccess=record
      Variable:TGUSLVariable;
      ValueType:TGUSLType;
      ComponentStride:TGUSLInt32;
      Address:TGUSLUTF8String;
      Components:TGUSLUTF8String;
     end;

     { TGUSLMSLWriter }

     TGUSLMSLWriter=class
      private
       fProgram:TGUSLProgram;
       fIR:TGUSLIRFunction;
       fIRModule:TGUSLIRModule;
       fOutput:TStringList;
       fTextureHelpers:TStringList;
       fCallTemporaries:TStringList;
       fIndent:TGUSLInt32;
       fNumber:TGUSLInt32;
       fReturnType:TGUSLType;
       fUsesBallot:boolean;
       fHasStageInputs:boolean;
       fRequiredVersion:TGUSLInt32;
       procedure Line(const aText:TGUSLUTF8String);
       function NameOf(const aVariable:TGUSLVariable):TGUSLUTF8String;
       function ResourceType(const aVariable:TGUSLVariable):TGUSLUTF8String;
       function TextureCall(const aCall:TGUSLOperand):TGUSLUTF8String;
       function ResourcePrefix(const aOperand:TGUSLOperand):TGUSLUTF8String;
       procedure WriteDescriptorTypes;
       procedure WriteUniformReader(const aVariable:TGUSLVariable);
       procedure WriteStorageHelpers(const aVariable:TGUSLVariable);
       function StorageHelper(const aVariable:TGUSLVariable;const aType:TGUSLType;const aOperation:TGUSLUTF8String):TGUSLUTF8String;
       function StorageAccess(const aExpression:TGUSLOperand;out aAccess:TGUSLMSLStorageAccess):boolean;
       function CaptureStorage(var aAccess:TGUSLMSLStorageAccess):TGUSLUTF8String;
       function StorageValue(const aAccess:TGUSLMSLStorageAccess;const aType:TGUSLType;const aValue:TGUSLUTF8String=''):TGUSLUTF8String;
       function TypeName(const aType:TGUSLType):TGUSLUTF8String;
       function Field(const aType:TGUSLType;const aName:TGUSLUTF8String):TGUSLUTF8String;
       function ElementType(const aVariable:TGUSLVariable):TGUSLUTF8String;
       function AddressSpace(const aVariable:TGUSLVariable):TGUSLUTF8String;
       function Expression(const aExpression:TGUSLOperand;const aTarget:Boolean=false):TGUSLUTF8String;
       function Binary(const aBinary:TGUSLOperand):TGUSLUTF8String;
       function Call(const aCall:TGUSLOperand):TGUSLUTF8String;
       function CallTemporary(const aType:TGUSLType):TGUSLUTF8String;
       function CaptureDestination(const aExpression:TGUSLOperand;var aSetup:TGUSLUTF8String):TGUSLUTF8String;
       procedure Statement(const aStatement:TGUSLStatement);
       procedure WriteIRStatement(const aRegion:TGUSLIRRegion);
       procedure WriteTypes;
       procedure WriteRayQueryHelper;
       function RayCall(const aCall:TGUSLOperand):TGUSLUTF8String;
       procedure WriteFunction(const aFunction:TGUSLFunction);
       function IRDivision(const aOperator:TGUSLBinaryOperator;const aType:TGUSLType;
                           const aLeft,aRight:TGUSLUTF8String):TGUSLUTF8String;
       function ExportsBuiltin(const aVariable:TGUSLVariable):boolean;
       function WriteStageStruct(const aKind:TGUSLVariableKind):boolean;
       function StageField(const aVariable:TGUSLVariable):TGUSLUTF8String;
       function StageValue(const aVariable:TGUSLVariable;const aIndex:TGUSLUTF8String=''):TGUSLUTF8String;
       procedure StageElements(const aVariable:TGUSLVariable;const aObject:TGUSLUTF8String='';const aIndex:TGUSLUTF8String='');
       procedure MeshTypes;
       procedure FlushMesh;
       procedure WriteEntry;
      public
       constructor Create(const aProgram:TGUSLProgram); reintroduce;
       destructor Destroy; override;
       function Write:TGUSLUTF8String;
     end;

// Metal attributes corresponding to shader built-in variables.
const Attributes:array[TGUSLBuiltinVariable] of TGUSLUTF8String=
       (
        'thread_position_in_grid',
        'thread_position_in_threadgroup',
        'threadgroup_position_in_grid',
        'threadgroups_per_grid',
        'thread_index_in_threadgroup',
        'threads_per_simdgroup',
        'thread_index_in_simdgroup',
        'simdgroup_index_in_threadgroup',
        'simdgroups_per_threadgroup',
        'vertex_id',
        'instance_id',
        'position',
        'front_facing',
        'sample_id','','','','depth(any)','point_size',
        'sample_mask','sample_mask','clip_distance','barycentric_coord,center_perspective','barycentric_coord,center_no_perspective',
        'base_vertex','base_instance','','point_coord','primitive_id','render_target_array_index','viewport_array_index','','',''
       );

{ TGUSLMSLWriter }

constructor TGUSLMSLWriter.Create(const aProgram:TGUSLProgram);
begin
 inherited Create;
 fProgram:=aProgram;
 fOutput:=TStringList.Create;
 fTextureHelpers:=TStringList.Create;
 fCallTemporaries:=TStringList.Create;
 fIndent:=0;
 fNumber:=0;
end;

destructor TGUSLMSLWriter.Destroy;
begin
 FreeAndNil(fOutput);
 FreeAndNil(fTextureHelpers);
 FreeAndNil(fCallTemporaries);
 inherited Destroy;
end;

procedure TGUSLMSLWriter.Line(const aText:TGUSLUTF8String);
begin
 fOutput.Add(StringOfChar(' ',fIndent)+String(aText));
end;

// Metal's native array element layout matches ordinary column-major STD430 storage.
function NativeStorageElements(const aVariable:TGUSLVariable):boolean;
begin
 result:=(aVariable.BlockLayout=TGUSLBlockLayout.STD430) and not (aVariable.DirectBlock or aVariable.VariableType.RowMajorStorage);
end;

function TGUSLMSLWriter.ResourceType(const aVariable:TGUSLVariable):TGUSLUTF8String;
const Shapes:array[TGUSLTextureShape] of shortstring=('2d','3d','cube','2d_array','cube_array','2d_ms','2d_ms_array','_buffer','','','1d','1d_array','');
var Access,Shape:TGUSLUTF8String;
begin
 Shape:=Shapes[aVariable.TextureType.Shape];
 case aVariable.Kind of
  TGUSLVariableKind.StorageImage:begin
   if aVariable.ReadOnly then begin
    Access:='read';
   end else if aVariable.WriteOnly then begin
    Access:='write';
   end else begin
    Access:='read_write';
   end;
   if TGUSLMemoryQualifier.Volatile_ in aVariable.MemoryQualifiers then begin
    raise EGUSLError.CreateAt(aVariable.Position,'Metal has no volatile texture access qualifier');
   end;
   if TGUSLMemoryQualifier.Coherent in aVariable.MemoryQualifiers then begin
    fRequiredVersion:=max(fRequiredVersion,320);
    Access:=Access+',memory_coherence_device';
   end;
   result:='texture'+Shape+'<'+TypeName(aVariable.VariableType.ScalarType)+',access::'+Access+'>';
  end;
  TGUSLVariableKind.UniformBuffer:begin
   result:='constant uint *';
  end;
  TGUSLVariableKind.Buffer:begin
   if NativeStorageElements(aVariable) then begin
    result:=AddressSpace(aVariable)+ElementType(aVariable)+' *';
   end else begin
    result:=AddressSpace(aVariable)+'uchar *';
   end;
  end;
  TGUSLVariableKind.AccelerationStructure:begin
   result:=TypeName(aVariable.VariableType);
  end;
  TGUSLVariableKind.Sampler:begin
   result:='sampler';
  end;
  else begin
   if aVariable.TextureType.Shadow then begin
    result:='depth'+Shape+'<float>';
   end else begin
    result:='texture'+Shape+'<'+TypeName(TGUSLType.Make(aVariable.TextureType.Base))+'>';
   end;
  end;
 end;
end;

function TGUSLMSLWriter.ResourcePrefix(const aOperand:TGUSLOperand):TGUSLUTF8String;
var Variable:TGUSLVariable;
begin
 Variable:=aOperand.ResourceVariable;
 if fProgram.UsesArgumentBuffers then begin
  result:='ctx.set'+IntToStr(Variable.ArgumentBuffer)+'->';
  if aOperand.Op=TGUSLIRValueOp.Index then begin
   result:=result+'table'+IntToStr(Variable.Binding)+'['+Expression(aOperand.Input(1))+'].';
  end;
 end else begin
  result:='ctx.';
 end;
end;

// Return the Metal spelling of a shader variable in its address space.
function TGUSLMSLWriter.NameOf(const aVariable:TGUSLVariable):TGUSLUTF8String;
begin

 case aVariable.Kind of
  TGUSLVariableKind.AccelerationStructure,TGUSLVariableKind.Buffer,TGUSLVariableKind.Shared,TGUSLVariableKind.Builtin,
  TGUSLVariableKind.Input,TGUSLVariableKind.Output:begin
   result:='ctx.v_'+aVariable.Name;
  end;
  TGUSLVariableKind.Payload:begin
   result:='(*ctx.payload)';
  end;
  TGUSLVariableKind.Push:begin
   result:='ctx.push->v_'+aVariable.Name;
  end;
  TGUSLVariableKind.Spec:begin
   result:='gusl_spec_'+aVariable.Name;
  end;
  else begin
   if aVariable.Number<0 then begin
    aVariable.Number:=fNumber;
    inc(fNumber);
   end;

   result:='v'+TGUSLUTF8String(IntToStr(aVariable.Number))+'_'+aVariable.Name;

   if aVariable.ModuleVariable then begin
    result:='ctx.'+result;
   end;
  end;
 end;

end;

// Return the target-language spelling of the shader type.
function TGUSLMSLWriter.TypeName(const aType:TGUSLType):TGUSLUTF8String;
// Target names in enumeration order.
const Names:array[TGUSLBase] of TGUSLUTF8String=
       (
        'void',
        'bool',
        'int',
        'uint',
        'float',
        'half',
        'char',
        'uchar',
        'short',
        'ushort',
        '',
        '',
        'raytracing::acceleration_structure<raytracing::instancing>',
        'raytracing::intersection_query<raytracing::instancing,raytracing::triangle_data>',
        'long',
        'ulong',
        '',
        ''
       );
var Index:TGUSLInt32;
begin

 if aType.ArrayLength>0 then begin
  result:='array<'+TypeName(aType.ElementType)+','+IntToStr(aType.ArrayLength)+'>';
  exit;
 end;
 if aType.Base=TGUSLBase.Double_ then begin
  raise EGUSLError.CreateAt(fProgram.EntryPoint.Position,'Metal has no native 64-bit floating-point type',fProgram.EntryPoint.Module);
 end;
 if aType.IsStruct then begin
  for Index:=0 to length(fProgram.Structs)-1 do begin
   if fProgram.Structs[Index]=aType.Struct then begin
    result:='GUSLStruct'+TGUSLUTF8String(IntToStr(Index));
    exit;
   end;
  end;

  raise EGUSLError.CreateAt(fProgram.EntryPoint.Position,'Missing checked struct',fProgram.EntryPoint.Module);
 end;

 result:=Names[aType.Base];

 if aType.Size>1 then begin
  result:=result+TGUSLUTF8String(IntToStr(aType.Size));

  if aType.Matrix then begin
   result:=result+'x'+TGUSLUTF8String(IntToStr(aType.Rows));
  end;
 end;

end;

// A three-vector occupies three scalars in a struct but starts on a four-scalar boundary.
function TGUSLMSLWriter.Field(const aType:TGUSLType;const aName:TGUSLUTF8String):TGUSLUTF8String;
begin
 if aType.ArrayLength>0 then begin
  result:=TypeName(aType)+' '+aName+';';
  exit;
 end;
 result:=TypeName(aType)+' '+aName+';';
 if (aType.Size=3) and not aType.Matrix then begin
  result:='alignas('+TGUSLUTF8String(IntToStr(GUSLAlignment(aType)))+') packed_'+result;
 end;
end;

// Return the Metal spelling of the buffer's element type.
function TGUSLMSLWriter.ElementType(const aVariable:TGUSLVariable):TGUSLUTF8String;
begin
 result:=TypeName(aVariable.VariableType);
 if (aVariable.AtomicAccess and aVariable.VariableType.IsScalar) and aVariable.VariableType.IsInteger then begin
  result:='atomic_'+result;
 end;
end;

function TGUSLMSLWriter.AddressSpace(const aVariable:TGUSLVariable):TGUSLUTF8String;
begin
 if aVariable.Kind=TGUSLVariableKind.Shared then begin
  result:='threadgroup ';
 end else if aVariable.ReadOnly then begin
  result:='const device ';
 end else begin
  result:='device ';
 end;
 if TGUSLMemoryQualifier.Coherent in aVariable.MemoryQualifiers then begin
  fRequiredVersion:=max(fRequiredVersion,320);
  result:='coherent(device) '+result;
 end;
 if TGUSLMemoryQualifier.Volatile_ in aVariable.MemoryQualifiers then begin
  result:='volatile '+result;
 end;
end;

// Emit the binary operation with the target language's arithmetic semantics.
function TGUSLMSLWriter.Binary(const aBinary:TGUSLOperand):TGUSLUTF8String;
var Left,Right:TGUSLUTF8String;
// Metal operator spellings in syntax-tree order.
const Symbols:array[TGUSLBinaryOperator] of TGUSLUTF8String=
       (
        '+',
        '-',
        '*',
        '/',
        '%',
        '&',
        '|',
        '^',
        '<<',
        '>>',
        '==',
        '!=',
        '<',
        '<=',
        '>',
        '>=',
        '&&',
        '||',
        '!=',
        ','
       );
 procedure Equality(const aType:TGUSLType);
 var Index:TGUSLInt32;
     Body,Name,Source:TGUSLUTF8String;
 begin
  Name:=TypeName(aType);
  if aType.ArrayLength>0 then begin
   Equality(aType.ElementType);
   Body:='for (uint i=0; i<'+IntToStr(aType.ArrayLength)+'u; ++i) { if (!gusl_equal(a[i],b[i])) return false; } return true;';
  end else if aType.IsStruct then begin
   Body:='return true';
   for Index:=0 to aType.Struct.Count-1 do begin
    Equality(aType.Struct[Index]^.MemberType);
    Body:=Body+' && gusl_equal(a.m_'+aType.Struct[Index]^.Name+',b.m_'+aType.Struct[Index]^.Name+')';
   end;
   Body:=Body+';';
  end else if aType.Matrix then begin
   Body:='for (uint i=0; i<'+IntToStr(aType.Size)+'u; ++i) { if (!all(a[i]==b[i])) return false; } return true;';
  end else if aType.IsVector then begin
   Body:='return all(a==b);';
  end else begin
   Body:='return a==b;';
  end;
  Source:='inline bool gusl_equal('+Name+' a,'+Name+' b) { '+Body+' }';
  if fTextureHelpers.IndexOf(Source)<0 then begin
   fTextureHelpers.Add(Source);
  end;
 end;
begin

 Left:=Expression(aBinary.Input(0));
 Right:=Expression(aBinary.Input(1));
 if (aBinary.Data.BinaryOperator in [TGUSLBinaryOperator.Equal,TGUSLBinaryOperator.NotEqual]) and
    (aBinary.ExpressionType.IsScalar and not aBinary.Input(0).ExpressionType.IsScalar) then begin
  Equality(aBinary.Input(0).ExpressionType);
  result:='gusl_equal('+Left+','+Right+')';
  if aBinary.Data.BinaryOperator=TGUSLBinaryOperator.NotEqual then begin
   result:='(!'+result+')';
  end;
  exit;
 end;

 // Choose the Metal expression for the binary operator.
 case aBinary.Data.BinaryOperator of
  TGUSLBinaryOperator.Modulo:begin
   if aBinary.ExpressionType.IsFloatLike then begin
    result:='gusl_mod('+Left+','+Right+')';
   end else begin
    result:='gusl_imod('+Left+','+Right+')';
   end;
  end;
  TGUSLBinaryOperator.Divide:begin
   if aBinary.ExpressionType.IsInteger then begin
    result:='gusl_idiv<'+TypeName(aBinary.ExpressionType.ScalarType)+'>('+Left+','+Right+')';
   end else begin
    result:='('+Left+'/'+Right+')';
   end;
  end;
  else begin
   result:='('+Left+Symbols[aBinary.Data.BinaryOperator]+Right+')';
  end;
 end;

end;

// Lower the shader call to a function, constructor or target built-in.
function TGUSLMSLWriter.RayCall(const aCall:TGUSLOperand):TGUSLUTF8String;
var Op:TGUSLRayOperation;
    Info:TGUSLRayOperationInfo;
    Args:TGUSLUTF8String;
    Index:TGUSLInt32;
begin
 Op:=TGUSLRayOperation(aCall.Info.Builtin);
 Info:=GUSLRayOperations[Op];
 Args:='';
 if Op=TGUSLRayOperation.Init then begin
  for Index:=0 to aCall.ArgumentCount-1 do begin
   if Index<>0 then begin
    Args:=Args+',';
   end;
   Args:=Args+Expression(aCall.Arguments[Index]);
   if Index=0 then begin
    Args:=Args+',gusl_flags_'+Expression(aCall.Arguments[0]);
   end;
  end;
  result:='gusl_query_init('+Args+')';
 end else begin
  if Op=TGUSLRayOperation.Generate then begin
   Args:=Expression(aCall.Arguments[1]);
  end;
  if Op=TGUSLRayOperation.Flags then begin
   result:='gusl_flags_'+Expression(aCall.Arguments[0]);
   exit;
  end;
  result:=Expression(aCall.Arguments[0])+'.'+Info.MetalMethod+'('+Args+')';
  if aCall.ExpressionType.Matrix then begin
   result:='gusl_query_transform('+result+')';
  end;
  if Info.Base=TGUSLBase.UInt then begin
   result:='uint('+result+')';
  end;
 end;
end;

procedure TGUSLMSLWriter.WriteRayQueryHelper;
begin
 Line('inline float4x4 gusl_query_transform(float4x3 m) {');
 Line(' return float4x4(float4(m[0],0),float4(m[1],0),float4(m[2],0),float4(m[3],1));');
 Line('}');
 Line('inline void gusl_query_init(thread '+TypeName(TGUSLType.Make(TGUSLBase.RayQuery))+
      '& q, thread uint& savedFlags, '+TypeName(TGUSLType.Make(TGUSLBase.AccelerationStructure))+' scene, '+TypeName(fProgram.RayType)+' r, uint flags, uint mask) {');
 Line(' using namespace metal::raytracing;');
 Line(' intersection_params params;');
 Line(' if (flags & 1u) params.force_opacity(forced_opacity::opaque);');
 Line(' if (flags & 2u) params.force_opacity(forced_opacity::non_opaque);');
 Line(' if (flags & 4u) params.accept_any_intersection(true);');
 Line(' if (flags & 16u) params.set_triangle_cull_mode(triangle_cull_mode::back);');
 Line(' if (flags & 32u) params.set_triangle_cull_mode(triangle_cull_mode::front);');
 Line(' if (flags & 64u) params.set_opacity_cull_mode(opacity_cull_mode::opaque);');
 Line(' if (flags & 128u) params.set_opacity_cull_mode(opacity_cull_mode::non_opaque);');
 Line(' if (flags & 256u) params.set_geometry_cull_mode(geometry_cull_mode::triangle);');
 Line(' if (flags & 512u) params.set_geometry_cull_mode(geometry_cull_mode::bounding_box);');
 Line(' savedFlags = flags;');
 Line(' q.reset(ray(float3(r.m_origin),float3(r.m_direction),r.m_tMin,r.m_tMax),scene,mask & 255u,params);');
 Line('}');
end;

// Texture helpers evaluate each source argument once. Metal takes an array slice separately from the coordinates.
function TGUSLMSLWriter.TextureCall(const aCall:TGUSLOperand):TGUSLUTF8String;
const Gradients:array[TGUSLTextureShape] of shortstring=('gradient2d','gradient3d','gradientcube','gradient2d','gradientcube','','','','','','','','');
var Variable,Sampler:TGUSLVariable;
    Index,First,Argument:TGUSLInt32;
    Name,Parameters,Arguments,Invocation,Texture,Filter,Coord,Options,Source,Level,Gather:TGUSLUTF8String;
    Sampling,OneDimensional,CubeImage:boolean;
begin

 Variable:=aCall.Arguments[0].ResourceVariable;
 CubeImage:=(Variable.Kind=TGUSLVariableKind.StorageImage) and
            (Variable.TextureType.Shape in [TGUSLTextureShape.TextureCube,TGUSLTextureShape.TextureCubeArray]);
 OneDimensional:=Variable.TextureType.Shape in [TGUSLTextureShape.Texture1D,TGUSLTextureShape.Texture1DArray];
 Sampling:=aCall.Info.Kind in [TGUSLCallKind.Sample..TGUSLCallKind.Gather,TGUSLCallKind.TextureQueryLod];
 Sampler:=Variable;
 First:=1;
 if Sampling and (Variable.Kind=TGUSLVariableKind.Texture) then begin
  Sampler:=aCall.Arguments[1].ResourceVariable;
  First:=2;
 end;
 Name:='gusl_'+aCall.Info.Name+IntToStr(Variable.Binding);
 if aCall.Info.Kind=TGUSLCallKind.Gather then begin
  Name:=Name+'_c'+IntToStr(aCall.Info.GatherComponent);
 end;
 for Index:=0 to length(aCall.Info.OffsetValues)-1 do begin
  Name:=Name+'_'+StringReplace(IntToStr(aCall.Info.OffsetValues[Index]),'-','m',[]);
 end;
 Texture:='tex';
 Filter:='smp';
 if Sampling and (Variable=Sampler) and (Variable.DescriptorLength<>0) then begin
  Parameters:='constant GUSLElement'+IntToStr(Variable.Binding)+' &element';
  Arguments:=ResourcePrefix(aCall.Arguments[0]);
  delete(Arguments,length(Arguments),1);
  Texture:='element.gusl_tex'+IntToStr(Variable.TextureIndex);
  Filter:='element.gusl_smp'+IntToStr(Variable.SamplerIndex);
 end else begin
  Parameters:=ResourceType(Variable)+' tex';
  Arguments:=ResourcePrefix(aCall.Arguments[0])+'gusl_tex'+IntToStr(Variable.TextureIndex);
  if Sampling then begin
   Parameters:=Parameters+',sampler smp';
   Arguments:=Arguments+','+ResourcePrefix(aCall.Arguments[First-1])+'gusl_smp'+IntToStr(Sampler.SamplerIndex);
  end;
 end;
 for Index:=First to aCall.ArgumentCount-1 do begin
  if (Index=aCall.Info.OffsetArgument) or ((aCall.Info.Kind=TGUSLCallKind.Gather) and (Index>(First+ord(Variable.TextureType.Shadow)))) then begin
   continue;
  end;
  Parameters:=Parameters+','+TypeName(aCall.Arguments[Index].ExpressionType)+' p'+IntToStr(Index-First);
  Arguments:=Arguments+','+Expression(aCall.Arguments[Index]);
 end;

 if aCall.Info.Kind in [TGUSLCallKind.TextureSamples,TGUSLCallKind.ImageSamples] then begin
  Invocation:='int('+Texture+'.get_num_samples())';
 end else if aCall.Info.Kind=TGUSLCallKind.TextureQueryLevels then begin
  if OneDimensional then begin
   Invocation:='1';
  end else begin
   Invocation:='int('+Texture+'.get_num_mip_levels())';
  end;
 end else if aCall.Info.Kind=TGUSLCallKind.TextureQueryLod then begin
  Invocation:='float2('+Texture+'.calculate_clamped_lod('+Filter+',p0),'+Texture+'.calculate_unclamped_lod('+Filter+',p0))';
 end else if aCall.Info.Kind in [TGUSLCallKind.TextureSize,TGUSLCallKind.ImageSize] then begin
  Level:='';
  if (aCall.Info.Kind=TGUSLCallKind.TextureSize) and (Variable.TextureType.HasMipLevels and not OneDimensional) then begin
   Level:='uint(p0)';
  end;
  Invocation:=TypeName(aCall.ExpressionType)+'('+Texture+'.get_width('+Level+')';
  if (not OneDimensional) and (Variable.TextureType.Shape<>TGUSLTextureShape.TextureBuffer) then begin
   Invocation:=Invocation+','+Texture+'.get_height('+Level+')';
  end;
  if Variable.TextureType.Arrayed then begin
   Invocation:=Invocation+','+Texture+'.get_array_size()';
  end else if Variable.TextureType.Shape=TGUSLTextureShape.Texture3D then begin
   Invocation:=Invocation+','+Texture+'.get_depth('+Level+')';
  end;
  Invocation:=Invocation+')';
 end else begin
  Coord:='p0';
  if aCall.Info.Projected then begin
   Coord:='(p0.'+copy('xyz',1,Variable.TextureType.CoordinateSize)+'/p0['+IntToStr(aCall.Arguments[First].ExpressionType.Size-1)+'])';
  end else if Variable.TextureType.Shape=TGUSLTextureShape.Texture1DArray then begin
   Coord:='p0.x';
  end else if Variable.TextureType.Shape in [TGUSLTextureShape.Texture2DArray,TGUSLTextureShape.Texture2DMSArray] then begin
   Coord:='p0.xy';
  end else if Variable.TextureType.Shape=TGUSLTextureShape.TextureCubeArray then begin
   Coord:='p0.xyz';
  end;
  if CubeImage then begin
   Coord:='uint2(p0.xy),uint(p0.z)';
   if Variable.TextureType.Arrayed then begin
    Coord:=Coord+'%6u,uint(p0.z)/6u';
   end;
  end else if not Sampling then begin
   if aCall.Info.OffsetArgument>=0 then begin
    Coord:='('+Coord+'+'+aCall.TextureOffsetText('int',0)+')';
   end;
   if OneDimensional or (Variable.TextureType.Shape=TGUSLTextureShape.TextureBuffer) then begin
    Coord:='uint('+Coord+')';
   end else begin
    Coord:='uint'+IntToStr(Variable.TextureType.CoordinateSize-ord(Variable.TextureType.Arrayed))+'('+Coord+')';
   end;
  end;
  if (Sampling and OneDimensional) and (aCall.Info.OffsetArgument>=0) then begin
   Coord:='('+Coord+'+float('+aCall.TextureOffsetText('int',0)+')/float('+Texture+'.get_width()))';
  end;
  if Variable.TextureType.Arrayed and not CubeImage then begin
   if Sampling then begin
    Coord:=Coord+',uint(clamp(floor(p0['+IntToStr(Variable.TextureType.CoordinateSize-1)+']+0.5f),0.0f,float('+
           Texture+'.get_array_size()-1u)))';
   end else begin
    Coord:=Coord+',uint(p0['+IntToStr(Variable.TextureType.CoordinateSize-1)+'])';
   end;
  end;
  if aCall.Info.Kind=TGUSLCallKind.Gather then begin
   if Variable.TextureType.Shadow then begin
    Gather:=Texture+'.gather_compare('+Filter+','+Coord+',p1';
   end else begin
    Gather:=Texture+'.gather('+Filter+','+Coord;
   end;
   Invocation:='';
   for Index:=0 to 3 do begin
    Options:='';
    if aCall.Info.OffsetArgument>=0 then begin
     Options:=','+aCall.TextureOffsetText('int',Index);
    end else if (not Variable.TextureType.Shadow) and (Variable.TextureType.Shape in [TGUSLTextureShape.Texture2D,TGUSLTextureShape.Texture2DArray]) then begin
     Options:=',int2(0)';
    end;
    if not Variable.TextureType.Shadow then begin
     Options:=Options+',component::'+copy('xyzw',aCall.Info.GatherComponent+1,1);
    end;
    if aCall.Info.Name<>'textureGatherOffsets' then begin
     Invocation:=Gather+Options+')';
     break;
    end;
    if Index=0 then begin
     Invocation:=TypeName(aCall.ExpressionType)+'(';
    end else begin
     Invocation:=Invocation+',';
    end;
    Invocation:=Invocation+Gather+Options+').w';
    if Index=3 then begin
     Invocation:=Invocation+')';
    end;
   end;
  end else if Sampling and OneDimensional then begin
   // Native Metal 1D textures have a single mip level.
   Invocation:=Texture+'.sample('+Filter+','+Coord+')';
  end else if Sampling then begin
   Argument:=1;
   if Variable.TextureType.Shadow then begin
    if aCall.Info.Projected then begin
     Invocation:=Texture+'.sample_compare('+Filter+','+Coord+',p0.z/p0.w';
    end else begin
     Invocation:=Texture+'.sample_compare('+Filter+','+Coord+',p1';
     inc(Argument);
    end;
   end else begin
    Invocation:=Texture+'.sample('+Filter+','+Coord;
   end;
   Options:='p'+IntToStr(Argument);
   if aCall.Info.BiasArgument>=0 then begin
    Options:='p'+IntToStr(aCall.Info.BiasArgument-First);
   end;
   if aCall.Info.ZeroLod then begin
    Invocation:=Invocation+',level(0.0f)';
   end;
   case aCall.Info.Kind of
    TGUSLCallKind.SampleLod:begin
     Invocation:=Invocation+',level('+Options+')';
    end;
    TGUSLCallKind.SampleBias:begin
     Invocation:=Invocation+',bias('+Options+')';
    end;
    TGUSLCallKind.SampleGrad:begin
     Invocation:=Invocation+','+Gradients[Variable.TextureType.Shape]+'('+Options+',p'+IntToStr(Argument+1)+')';
    end;
    else begin
    end;
   end;
   if aCall.Info.OffsetArgument>=0 then begin
    Invocation:=Invocation+','+aCall.TextureOffsetText('int',0);
   end;
   Invocation:=Invocation+')';
  end else if aCall.Info.Kind=TGUSLCallKind.ImageAtomic then begin
   if CubeImage then begin
    fRequiredVersion:=max(fRequiredVersion,400);
   end;
   Options:=TypeName(Variable.VariableType);
   if GUSLBuiltinAt(aCall.Info.Builtin).Code=TGUSLBuiltinCode.AtomicCompareExchange then begin
    Invocation:=Options+' expected='+Options+'(p1); while (!'+Texture+'.atomic_compare_exchange_weak('+Coord+',&expected,'+
                Options+'(p2)) && expected.x==p1) {} return expected.x';
   end else begin
    if GUSLBuiltinAt(aCall.Info.Builtin).Code=TGUSLBuiltinCode.AtomicExchange then begin
     Invocation:='atomic_exchange';
    end else begin
     Invocation:='atomic_fetch_'+LowerCase(copy(aCall.Info.Name,12,MaxInt));
    end;
    Invocation:='return '+Texture+'.'+Invocation+'('+Coord+','+Options+'(p1)).x';
   end;
  end else if aCall.Info.Kind=TGUSLCallKind.ImageStore then begin
   Invocation:=Texture+'.write(p1,'+Coord+')';
  end else if (((aCall.Info.Kind=TGUSLCallKind.TexelFetch) and not OneDimensional) and
               (Variable.TextureType.Shape<>TGUSLTextureShape.TextureBuffer)) or
              ((aCall.Info.Kind=TGUSLCallKind.ImageLoad) and Variable.TextureType.Multisampled) then begin
   Invocation:=Texture+'.read('+Coord+',uint(p1))';
  end else begin
   Invocation:=Texture+'.read('+Coord+')';
  end;
 end;
 if (not aCall.ExpressionType.IsVoid) and (aCall.Info.Kind<>TGUSLCallKind.ImageAtomic) then begin
  Invocation:='return '+Invocation;
 end;
 Source:='inline '+TypeName(aCall.ExpressionType)+' '+Name+'('+Parameters+') { '+Invocation+'; }';
 if fTextureHelpers.IndexOf(string(Source))<0 then begin
  fTextureHelpers.Add(string(Source));
 end;
 result:=Name+'('+Arguments+')';

end;

// Call temporaries live in the enclosing function and are assigned at the call site.
function TGUSLMSLWriter.CallTemporary(const aType:TGUSLType):TGUSLUTF8String;
begin
 result:='gusl_arg'+IntToStr(fCallTemporaries.Count);
 fCallTemporaries.Add(' '+TypeName(aType)+' '+result+';');
end;

// Each storage helper identifies the buffer, operation and full array shape.
function TGUSLMSLWriter.StorageHelper(const aVariable:TGUSLVariable;const aType:TGUSLType;
                                      const aOperation:TGUSLUTF8String):TGUSLUTF8String;
var Element:TGUSLType;
begin
 Element:=aType;
 result:='gusl_'+aOperation+IntToStr(aVariable.Binding)+'_';
 while Element.ArrayLength>0 do begin
  result:=result+'a'+IntToStr(Element.ArrayLength)+'_';
  Element:=Element.ElementType;
 end;
 result:=result+TypeName(Element);
 if Element.RowMajorStorage then begin
  result:=result+'_row_major';
 end;
end;

// The address of a subobject includes each enclosing array or matrix stride in bytes.
function TGUSLMSLWriter.StorageAccess(const aExpression:TGUSLOperand;out aAccess:TGUSLMSLStorageAccess):boolean;
var Subscript:TGUSLOperand;
    Member:TGUSLOperand;
    Variable:TGUSLVariable;
    TargetType:TGUSLType;
    Index,Stride:TGUSLInt32;
    StridedColumn:boolean;
    Offset,Components:TGUSLUTF8String;
begin

 result:=false;

 if aExpression.Op=TGUSLIRValueOp.Symbol then begin
  Variable:=aExpression.Variable;
  if (Variable.Kind<>TGUSLVariableKind.Buffer) or not Variable.DirectBlock then begin
   exit;
  end;
  aAccess.Variable:=Variable;
  aAccess.ValueType:=Variable.VariableType;
  aAccess.Address:=NameOf(Variable);
  aAccess.Components:='';
  aAccess.ComponentStride:=0;
 end else if aExpression.Op=TGUSLIRValueOp.Index then begin
  Subscript:=aExpression;
  StridedColumn:=false;

  // The outermost index selects a buffer element. Inner indices select its columns or components.
  if Subscript.Input(0).Op=TGUSLIRValueOp.Symbol then begin
   Variable:=Subscript.Input(0).Variable;
   if (Variable.Kind=TGUSLVariableKind.Buffer) and (Variable.DescriptorLength<>0) then begin
    aAccess.Variable:=Variable;
    aAccess.ValueType:=Variable.VariableType;
    aAccess.Address:=ResourcePrefix(Subscript)+'v_'+Variable.Name;
    aAccess.Components:='';
    aAccess.ComponentStride:=0;
    result:=true;
    exit;
   end;
   if (Variable.Kind<>TGUSLVariableKind.Buffer) or NativeStorageElements(Variable) then begin
    exit;
   end;

   aAccess.Variable:=Variable;
   aAccess.ValueType:=Variable.VariableType;
   aAccess.ComponentStride:=Variable.VariableType.ScalarBytes;
   aAccess.Address:=NameOf(Variable);
   aAccess.Components:='';
   Stride:=GUSLBlockStride(Variable.VariableType,Variable.BlockLayout);
  end else begin
   if not StorageAccess(Subscript.Input(0),aAccess) then begin
    exit;
   end;

   TargetType:=aAccess.ValueType;
   if TargetType.ArrayLength<>0 then begin
    aAccess.ValueType:=TargetType.ElementType;
    aAccess.ComponentStride:=aAccess.ValueType.ScalarBytes;
    Stride:=GUSLBlockStride(aAccess.ValueType,aAccess.Variable.BlockLayout);
   end else if TargetType.Matrix then begin
    aAccess.ValueType:=TargetType.ColumnType;
    StridedColumn:=TargetType.RowMajorStorage;
    if StridedColumn then begin
     Stride:=TargetType.ScalarBytes;
     aAccess.ComponentStride:=GUSLBlockStride(TargetType.StorageVector,aAccess.Variable.BlockLayout);
    end else begin
     Stride:=GUSLBlockStride(aAccess.ValueType,aAccess.Variable.BlockLayout);
     aAccess.ComponentStride:=TargetType.ScalarBytes;
    end;
   end else begin
    aAccess.ValueType:=TargetType.ScalarType;
    Stride:=aAccess.ComponentStride;
   end;
  end;

  // A dynamic index into a swizzle must select the original component.
  Offset:=Expression(Subscript.Input(1));
  if aAccess.Components<>'' then begin
   Components:='';
   for Index:=1 to length(aAccess.Components) do begin
    if Index>1 then begin
     Components:=Components+',';
    end;
    Components:=Components+IntToStr(pos(aAccess.Components[Index],'xyzw')-1);
   end;
   Offset:='uint'+IntToStr(length(aAccess.Components))+'('+Components+')['+Offset+']';
   aAccess.Components:='';
  end;

  aAccess.Address:='('+aAccess.Address+'+ulong('+Offset+')*'+IntToStr(Stride)+'u)';
  if StridedColumn then begin
   aAccess.Components:=copy('xyzw',1,aAccess.ValueType.Size);
  end;
 end else if aExpression.Op=TGUSLIRValueOp.Member then begin
  Member:=aExpression;
  if not StorageAccess(Member.Input(0),aAccess) then begin
   exit;
  end;

  if Member.Data.MemberIndex>=0 then begin
   Offset:=IntToStr(GUSLBlockOffset(Member.Input(0).ExpressionType,Member.Data.MemberIndex,aAccess.Variable.BlockLayout));
   aAccess.Address:='('+aAccess.Address+'+'+Offset+'u)';
   aAccess.ValueType:=Member.Input(0).ExpressionType.StorageMemberType(Member.Data.MemberIndex);
   aAccess.ComponentStride:=aAccess.ValueType.ScalarBytes;
  end else begin
   Components:=aAccess.Components;
   if Components='' then begin
    Components:='xyzw';
    if Member.Input(0).ExpressionType.IsScalar then begin
     Components:='xxxx';
    end;
   end;

   aAccess.Components:='';
   for Index:=0 to Member.Data.ComponentCount-1 do begin
    aAccess.Components:=aAccess.Components+Components[Member.Data.Swizzle[Index]+1];
   end;

   if Member.Data.ComponentCount=1 then begin
    Offset:=IntToStr((pos(aAccess.Components,'xyzw')-1)*aAccess.ComponentStride);
    aAccess.Address:='('+aAccess.Address+'+'+Offset+'u)';
    aAccess.Components:='';
   end;
   aAccess.ValueType:=TGUSLType.Make(aAccess.ValueType.Base,Member.Data.ComponentCount);
  end;
 end else begin
  exit;
 end;

 result:=true;

end;

// A compound operation evaluates a storage address once, before accessing its value.
function TGUSLMSLWriter.CaptureStorage(var aAccess:TGUSLMSLStorageAccess):TGUSLUTF8String;
var PointerName:TGUSLUTF8String;
begin
 PointerName:='gusl_ptr'+IntToStr(fCallTemporaries.Count);
 fCallTemporaries.Add(' '+AddressSpace(aAccess.Variable)+'uchar *'+PointerName+';');
 result:=PointerName+'='+aAccess.Address+',';
 aAccess.Address:=PointerName;
end;

// Swizzle writes touch only the selected components, even when the buffer is write-only.
function TGUSLMSLWriter.StorageValue(const aAccess:TGUSLMSLStorageAccess;const aType:TGUSLType;
                                     const aValue:TGUSLUTF8String):TGUSLUTF8String;
var Index,Offset:TGUSLInt32;
    Operation,Component,Value:TGUSLUTF8String;
begin

 if aValue='' then begin
  Operation:='read';
 end else begin
  Operation:='write';
 end;

 if aAccess.Components='' then begin
  result:=StorageHelper(aAccess.Variable,aAccess.ValueType,Operation)+'('+aAccess.Address;
  if aValue<>'' then begin
   Value:=aValue;
   if aType.Base<>aAccess.ValueType.Base then begin
    Value:=TypeName(aAccess.ValueType)+'('+Value+')';
   end;
   result:=result+','+Value;
  end;
  result:=result+')';
  if (aValue='') and (aType.Base<>aAccess.ValueType.Base) then begin
   result:=TypeName(aType)+'('+result+')';
  end;
 end else begin
  result:='(';
  if aValue='' then begin
   result:=TypeName(aType)+result;
  end;

  for Index:=1 to length(aAccess.Components) do begin
   if Index>1 then begin
    result:=result+',';
   end;

   Offset:=(pos(aAccess.Components[Index],'xyzw')-1)*aAccess.ComponentStride;
   Component:=StorageHelper(aAccess.Variable,aAccess.ValueType.ScalarType,Operation)+'('+aAccess.Address+'+'+IntToStr(Offset)+'u';
   if aValue<>'' then begin
    Component:=Component+','+aValue+'['+IntToStr(Index-1)+']';
   end;
   result:=result+Component+')';
  end;

  result:=result+')';
 end;

end;

// Keep subscript side effects inside the original expression and evaluate them once.
function TGUSLMSLWriter.CaptureDestination(const aExpression:TGUSLOperand;var aSetup:TGUSLUTF8String):TGUSLUTF8String;
var Subscript:TGUSLOperand;
    Member:TGUSLOperand;
    Component:TGUSLInt32;
    Temporary:TGUSLUTF8String;
begin
 if aExpression.Op=TGUSLIRValueOp.Index then begin
  Subscript:=aExpression;
  result:=CaptureDestination(Subscript.Input(0),aSetup);
  Temporary:=CallTemporary(Subscript.Input(1).ExpressionType);
  aSetup:=aSetup+Temporary+'='+Expression(Subscript.Input(1))+',';
  result:=result+'['+Temporary+']';
 end else if aExpression.Op=TGUSLIRValueOp.Member then begin
  Member:=aExpression;
  result:=CaptureDestination(Member.Input(0),aSetup);
  if Member.Data.MemberIndex>=0 then begin
   result:=result+'.m_'+Member.Data.Name;
  end else if Member.Input(0).ExpressionType.IsVector then begin
   result:=result+'.';
   for Component:=0 to Member.Data.ComponentCount-1 do begin
    result:=result+Copy('xyzw',Member.Data.Swizzle[Component]+1,1);
   end;
  end;
 end else begin
  result:=Expression(aExpression,true);
 end;
end;

function TGUSLMSLWriter.Call(const aCall:TGUSLOperand):TGUSLUTF8String;
// Target names in enumeration order.
const Names:array[TGUSLBuiltinCode.Sin..TGUSLBuiltinCode.BooleanMix] of TGUSLUTF8String=
       (
        'sin',
        'cos',
        'tan',
        'tanh',
        'asin',
        'acos',
        'atan',
        'atan2',
        'pow',
        'exp',
        'log',
        'exp2',
        'log2',
        'sqrt',
        'rsqrt',
        'abs',
        'sign',
        'floor',
        'ceil',
        'fract',
        'gusl_round',
        'rint',
        'trunc',
        'gusl_mod',
        'min',
        'max',
        'clamp',
        'mix',
        'step',
        'smoothstep',
        'length',
        'distance',
        'dot',
        'cross',
        'normalize',
        'reflect',
        'refract',
        'gusl_radians',
        'gusl_degrees',
        'abs',
        'min',
        'max',
        'clamp',
        'min',
        'max',
        'clamp',
        'any',
        'all',
        '',
        'transpose',
        'threadgroup_barrier',
        'threadgroup_barrier',
        'atomic_fetch_add_explicit',
        'atomic_fetch_and_explicit',
        'atomic_fetch_or_explicit',
        'atomic_fetch_xor_explicit',
        'atomic_fetch_max_explicit',
        'atomic_fetch_min_explicit',
        'atomic_exchange_explicit',
        'gusl_compare_exchange',
        'simd_sum',
        'simd_max',
        'simd_min',
        'simd_shuffle',
        'simd_shuffle_xor',
        'simd_broadcast',
        'simd_broadcast_first',
        'as_type',
        'as_type',
        'as_type',
        'as_type',
        'gusl_pack_half',
        'gusl_unpack_half',
        'gusl_dot_signed',
        'gusl_dot_unsigned',
        '',
        'gusl_simd_matmul_half',
        '',
        '',
        'dfdx',
        'dfdy',
        'fwidth',
        '','','','','','',
        'fma','isnan','isinf','gusl_inverse','determinant','popcount','ctz','clz',
        'reverse_bits','extract_bits','insert_bits',
        'pack_float_to_snorm4x8','pack_float_to_unorm4x8','pack_float_to_snorm2x16','pack_float_to_unorm2x16',
        'unpack_snorm4x8_to_float','unpack_unorm4x8_to_float','unpack_snorm2x16_to_float','unpack_unorm2x16_to_float',
        '','','','',
        'simd_is_first','gusl_ballot','simd_prefix_inclusive_sum','simd_prefix_exclusive_sum','simd_product',
        'simd_prefix_inclusive_product','simd_prefix_exclusive_product','','simd_is_helper_thread',
        'sinh','cosh','asinh','acosh','atanh','faceforward','gusl_sign','gusl_matrix_comp_mult','gusl_outer_product','','','ldexp',
        '','','','','simd_and','','','simd_or','','','simd_xor','','',
        'modf','frexp','gusl_add_carry','gusl_sub_borrow','gusl_mul_extended','gusl_mul_extended','select'
       );
var Index:TGUSLInt32;
    Arguments,Argument,Name,SourceType:TGUSLUTF8String;
    Identity,Combine,Comparison,HelperBody:TGUSLUTF8String;
    Setup,CopyBack,Destination,ReturnValue:TGUSLUTF8String;
    Access:TGUSLMSLStorageAccess;
    Code:TGUSLBuiltinCode;
    Target:TGUSLOperand;
    Variable:TGUSLVariable;
    Atomic:Boolean;
begin

 if (((aCall.Info.Kind=TGUSLCallKind.Construct) and aCall.ExpressionType.Matrix) and (aCall.ExpressionType.ArrayLength=0)) and
    ((aCall.ArgumentCount=1) and aCall.Arguments[0].ExpressionType.Matrix) then begin
  Argument:=Expression(aCall.Arguments[0]);
  Name:=TypeName(aCall.ExpressionType);
  SourceType:=TypeName(aCall.Arguments[0].ExpressionType);
  if SourceType=Name then begin
   result:=Argument;
  end else begin
   HelperBody:='inline '+Name+' gusl_resize_'+Name+'('+SourceType+' value) { '+Name+' result='+Name+'(1.0f); '+
               'for (uint col=0; col<'+IntToStr(Min(aCall.ExpressionType.Size,aCall.Arguments[0].ExpressionType.Size))+'u; ++col) '+
               'for (uint row=0; row<'+IntToStr(Min(aCall.ExpressionType.Rows,aCall.Arguments[0].ExpressionType.Rows))+
               'u; ++row) result[col][row]=value[col][row]; return result; }';
   if fTextureHelpers.IndexOf(HelperBody)<0 then begin
    fTextureHelpers.Add(HelperBody);
   end;
   result:='gusl_resize_'+Name+'('+Argument+')';
  end;
  exit;
 end;
 if aCall.Info.Kind=TGUSLCallKind.ArrayLength then begin
  Variable:=aCall.Info.LengthBuffer;
  if Variable.DescriptorLength<>0 then begin
   result:='int('+ResourcePrefix(aCall.Arguments[0].Input(0))+'gusl_length)';
  end else begin
   result:='int(ctx.gusl_bufferLengths['+IntToStr(Variable.Binding)+'])';
  end;
  exit;
 end else if aCall.Info.Kind=TGUSLCallKind.Interpolate then begin
  result:='ctx.inputs->'+StageField(aCall.Info.Interpolant);
  if aCall.Info.Name='interpolateAtCentroid' then begin
   result:=result+'.interpolate_at_centroid()';
  end else if aCall.Info.Name='interpolateAtSample' then begin
   result:=result+'.interpolate_at_sample(uint('+Expression(aCall.Arguments[1])+'))';
  end else begin
   result:=result+'.interpolate_at_offset('+Expression(aCall.Arguments[1])+'+float2(0.5f))';
  end;
  exit;
 end else if aCall.Info.Kind in [TGUSLCallKind.Sample..TGUSLCallKind.ImageAtomic] then begin
  result:=TextureCall(aCall);
  exit;
 end else if aCall.Info.Kind=TGUSLCallKind.RayOperation then begin
  result:=RayCall(aCall);
  exit;
 end;
 Arguments:='';
 Setup:='';
 CopyBack:='';
 Atomic:=false;
 Code:=TGUSLBuiltinCode.Sin;

 case aCall.Info.Kind of
  TGUSLCallKind.Function_:begin
   Name:=aCall.Info.Callee.EmitName;
   Arguments:='ctx';
  end;
  TGUSLCallKind.Builtin:begin
   Code:=GUSLBuiltinAt(aCall.Info.Builtin).Code;
   Name:=Names[Code];
   Atomic:=Code in [TGUSLBuiltinCode.AtomicAdd..TGUSLBuiltinCode.AtomicCompareExchange];

   case Code of
    TGUSLBuiltinCode.FloatBitsToUInt..TGUSLBuiltinCode.IntBitsToFloat:begin
     Name:=Name+'<'+TypeName(aCall.ExpressionType)+'>';
    end;
    TGUSLBuiltinCode.UMulExtended,TGUSLBuiltinCode.IMulExtended:begin
     Name:=Name+'<'+TypeName(aCall.Arguments[0].ExpressionType)+','+TypeName(aCall.Arguments[0].ExpressionType.WithBase(TGUSLBase.UInt))+'>';
    end;
    TGUSLBuiltinCode.SubgroupBallot:begin
     fUsesBallot:=true;
     Arguments:='ctx.gusl_lane';
    end;
    TGUSLBuiltinCode.SubgroupInclusiveMin..TGUSLBuiltinCode.SubgroupExclusiveMax,
    TGUSLBuiltinCode.SubgroupInclusiveAnd,TGUSLBuiltinCode.SubgroupExclusiveAnd,
    TGUSLBuiltinCode.SubgroupInclusiveOr,TGUSLBuiltinCode.SubgroupExclusiveOr,
    TGUSLBuiltinCode.SubgroupInclusiveXor,TGUSLBuiltinCode.SubgroupExclusiveXor:begin
     fUsesBallot:=true;
     Arguments:='ctx.gusl_lane';
     SourceType:=TypeName(aCall.ExpressionType);
     Name:='gusl_'+aCall.Info.Name+'_'+SourceType;
     case Code of
      TGUSLBuiltinCode.SubgroupInclusiveMin,TGUSLBuiltinCode.SubgroupExclusiveMin:begin
       if aCall.ExpressionType.IsInteger then begin
        Identity:='metal::numeric_limits<'+TypeName(aCall.ExpressionType.ScalarType)+'>::max()';
       end else begin
        Identity:='INFINITY';
       end;
       Combine:='min(prefix,item)';
      end;
      TGUSLBuiltinCode.SubgroupInclusiveMax,TGUSLBuiltinCode.SubgroupExclusiveMax:begin
       if aCall.ExpressionType.IsInteger then begin
        Identity:='metal::numeric_limits<'+TypeName(aCall.ExpressionType.ScalarType)+'>::lowest()';
       end else begin
        Identity:='-INFINITY';
       end;
       Combine:='max(prefix,item)';
      end;
      TGUSLBuiltinCode.SubgroupInclusiveAnd,TGUSLBuiltinCode.SubgroupExclusiveAnd:begin
       Identity:='-1';
       Combine:='prefix & item';
      end;
      TGUSLBuiltinCode.SubgroupInclusiveOr,TGUSLBuiltinCode.SubgroupExclusiveOr:begin
       Identity:='0';
       Combine:='prefix | item';
      end;
      else begin
       Identity:='0';
       Combine:='prefix ^ item';
      end;
     end;
     if Code in [TGUSLBuiltinCode.SubgroupInclusiveMin,TGUSLBuiltinCode.SubgroupInclusiveMax,TGUSLBuiltinCode.SubgroupInclusiveAnd,
                 TGUSLBuiltinCode.SubgroupInclusiveOr,TGUSLBuiltinCode.SubgroupInclusiveXor] then begin
      Comparison:='<=';
     end else begin
      Comparison:='<';
     end;

     // Every active lane participates in the shuffles, even if its own prefix is already complete.
     HelperBody:='inline '+SourceType+' '+Name+'(uint lane, '+SourceType+' value) {'+#10+
                 '  '+SourceType+' prefix = '+SourceType+'('+Identity+');'+#10+
                 '  uint last = simd_max(lane);'+#10+
                 '  for (uint i = 0; i <= last; ++i) {'+#10+
                 '    if (simd_any(lane == i)) {'+#10+
                 '      '+SourceType+' item = simd_shuffle(value, ushort(i));'+#10+
                 '      if (i '+Comparison+' lane) prefix = '+Combine+';'+#10+
                 '    }'+#10+
                 '  }'+#10+
                 '  return prefix;'+#10+
                 '}';
     if fTextureHelpers.IndexOf(string(HelperBody))<0 then begin
      fTextureHelpers.Add(string(HelperBody));
     end;
    end;
    TGUSLBuiltinCode.Inverse:begin
     Name:='gusl_inverse<'+IntToStr(aCall.ExpressionType.Size)+'>';
    end;
    TGUSLBuiltinCode.OuterProduct,TGUSLBuiltinCode.MatrixCompMult:begin
     Name:=Name+'<'+IntToStr(aCall.ExpressionType.Size)+','+TypeName(aCall.ExpressionType)+'>';
    end;
    TGUSLBuiltinCode.EmitMeshTasks:begin
     result:='ctx.meshGrid = uint3('+Expression(aCall.Arguments[0])+','+Expression(aCall.Arguments[1])+','+Expression(aCall.Arguments[2])+')';
     exit;
    end;
    TGUSLBuiltinCode.SetMeshOutputs:begin
     result:='gusl_set_counts(ctx,'+Expression(aCall.Arguments[0])+','+Expression(aCall.Arguments[1])+')';
     exit;
    end;
    TGUSLBuiltinCode.Barrier:begin
     result:=Name+'(mem_flags::mem_device | mem_flags::mem_threadgroup)';
     exit;
    end;
    TGUSLBuiltinCode.MemoryBarrier,TGUSLBuiltinCode.MemoryBarrierBuffer..TGUSLBuiltinCode.GroupMemoryBarrier:begin
     case Code of
      TGUSLBuiltinCode.MemoryBarrierBuffer:begin
       Argument:='mem_flags::mem_device';
      end;
      TGUSLBuiltinCode.MemoryBarrierShared:begin
       Argument:='mem_flags::mem_threadgroup';
      end;
      TGUSLBuiltinCode.MemoryBarrierImage:begin
       Argument:='mem_flags::mem_texture';
      end;
      else begin
       Argument:='mem_flags::mem_device | mem_flags::mem_texture | mem_flags::mem_threadgroup';
      end;
     end;
     if Code in [TGUSLBuiltinCode.MemoryBarrierShared,TGUSLBuiltinCode.GroupMemoryBarrier] then begin
      SourceType:='thread_scope_threadgroup';
     end else begin
      SourceType:='thread_scope_device';
     end;
     // Metal 3.2 provides sequentially consistent fences; acquire-release is available from 4.1.
     fRequiredVersion:=max(fRequiredVersion,320);
     result:='atomic_thread_fence('+Argument+',memory_order_seq_cst,'+SourceType+')';
     exit;
    end;
    TGUSLBuiltinCode.DFDXFine..TGUSLBuiltinCode.FWidthCoarse:begin
     SourceType:=TypeName(aCall.ExpressionType);
     Name:='gusl_'+aCall.Info.Name;
     Argument:=SourceType+' dx=quad_shuffle_xor(v,1)-v; dx=quad_shuffle_xor(p.x,1)>p.x ? dx : -dx; ';
     Arguments:=SourceType+' dy=quad_shuffle_xor(v,2)-v; dy=quad_shuffle_xor(p.y,2)>p.y ? dy : -dy; ';
     if Code in [TGUSLBuiltinCode.DFDXFine,TGUSLBuiltinCode.DFDXCoarse] then begin
      Arguments:=Argument+'return ';
      Argument:='dx';
     end else if Code in [TGUSLBuiltinCode.DFDYFine,TGUSLBuiltinCode.DFDYCoarse] then begin
      Arguments:=Arguments+'return ';
      Argument:='dy';
     end else begin
      Arguments:=Argument+Arguments+'return ';
      Argument:='abs(dx)+abs(dy)';
     end;
     if Code>=TGUSLBuiltinCode.DFDXCoarse then begin
      Argument:='quad_broadcast('+Argument+',0)';
     end;
     Arguments:='inline '+SourceType+' '+Name+'('+SourceType+' v,float2 p) { '+Arguments+Argument+'; }';
     if fTextureHelpers.IndexOf(string(Arguments))<0 then begin
      fTextureHelpers.Add(string(Arguments));
     end;
     result:=Name+'('+Expression(aCall.Arguments[0])+',ctx.v_fragCoord.xy)';
     exit;
    end;
    TGUSLBuiltinCode.BitCount,TGUSLBuiltinCode.FindMSB,TGUSLBuiltinCode.FindLSB:begin
     Argument:=Expression(aCall.Arguments[0]);
     SourceType:=TypeName(aCall.ExpressionType);
     if Code=TGUSLBuiltinCode.FindLSB then begin
      Name:='gusl_lsb';
     end else if Code=TGUSLBuiltinCode.FindMSB then begin
      if aCall.Arguments[0].ExpressionType.Base=TGUSLBase.Int then begin
       Name:='gusl_signed_msb';
      end else begin
       Name:='gusl_unsigned_msb';
      end;
     end;
     result:=SourceType+'('+Name+'('+Argument+'))';
     exit;
    end;
    TGUSLBuiltinCode.Not_:begin
     result:='(!'+Expression(aCall.Arguments[0])+')';
     exit;
    end;
    TGUSLBuiltinCode.CoopMatMulI8:begin
     raise EGUSLError.CreateAt(TGUSLIRSource(aCall).Position,'Metal has no signed Int8 cooperative matrix instruction',TGUSLIRSource(aCall).Module);
    end;
    TGUSLBuiltinCode.SIMDMatMulHalf8x8:begin
     result:=Name+'(&'+Expression(aCall.Arguments[0],true)+',&'+Expression(aCall.Arguments[1],true)+',&'+Expression(aCall.Arguments[2],true)+','+
             Expression(aCall.Arguments[3])+')';
     exit;
    end;
    else begin
    end;
   end;
  end;
  else begin
   Name:=TypeName(aCall.ExpressionType);
  end;
 end;

 // Pass array addresses to the Metal atomic functions and retain ordinary GUSL value semantics elsewhere.
 for Index:=0 to aCall.ArgumentCount-1 do begin

  if aCall.ArgumentMode(Index)<>TGUSLParameterMode.Input then begin
   Argument:=CallTemporary(aCall.Arguments[Index].ExpressionType);

   if StorageAccess(aCall.Arguments[Index],Access) then begin
    Setup:=Setup+CaptureStorage(Access);
    if aCall.ArgumentMode(Index)=TGUSLParameterMode.InputOutput then begin
     Setup:=Setup+Argument+'='+StorageValue(Access,aCall.Arguments[Index].ExpressionType)+',';
    end;
    CopyBack:=CopyBack+','+StorageValue(Access,aCall.Arguments[Index].ExpressionType,Argument);
   end else begin
    Destination:=CaptureDestination(aCall.Arguments[Index],Setup);
    if aCall.ArgumentMode(Index)=TGUSLParameterMode.InputOutput then begin
     Setup:=Setup+Argument+'='+Destination+',';
    end;
    CopyBack:=CopyBack+','+Destination+'='+Argument;
   end;
  end else begin
   Argument:=Expression(aCall.Arguments[Index],Atomic and (Index=0));
  end;

  if Atomic and (Index=0) then begin

   Target:=aCall.Arguments[0];

   while (Target.Op=TGUSLIRValueOp.Member) or (Target.Op=TGUSLIRValueOp.Index) do begin
    if Target.Op=TGUSLIRValueOp.Member then begin
     Target:=Target.Input(0);
    end else begin
     Target:=Target.Input(0);
    end;
   end;

   Variable:=Target.Variable;
   SourceType:=AddressSpace(Variable)+'atomic_'+TypeName(aCall.Arguments[0].ExpressionType);
   if aCall.Arguments[0].ExpressionType.ScalarBytes=8 then begin
    if Code=TGUSLBuiltinCode.AtomicMin then begin
     Name:='atomic_min_explicit';
    end else begin
     Name:='atomic_max_explicit';
    end;
   end;
   Argument:='reinterpret_cast<'+SourceType+'*>(&'+Argument+')';

  end;

  if length(Arguments)>0 then begin
   Arguments:=Arguments+',';
  end;

  Arguments:=Arguments+Argument;
  if (aCall.Info.Kind=TGUSLCallKind.Function_) and (aCall.Arguments[Index].ExpressionType.Base=TGUSLBase.RayQuery) then begin
   Arguments:=Arguments+',gusl_flags_'+Argument;
  end;

 end;

 if Atomic and (Code<>TGUSLBuiltinCode.AtomicCompareExchange) then begin
  Arguments:=Arguments+',memory_order_relaxed';
 end;

 if (aCall.Info.Kind=TGUSLCallKind.Construct) and (aCall.ExpressionType.IsStruct or (aCall.Info.ArrayLength>0)) then begin
  result:=Name+'{'+Arguments+'}';
 end else begin
  result:=Name+'('+Arguments+')';
 end;
 if CopyBack<>'' then begin
  if aCall.ExpressionType.IsVoid then begin
   result:='('+Setup+result+CopyBack+',void())';
  end else begin
   ReturnValue:=CallTemporary(aCall.ExpressionType);
   result:='('+Setup+ReturnValue+'='+result+CopyBack+','+ReturnValue+')';
  end;
 end;

end;

// Translate a typed shader expression into the target representation.
function TGUSLMSLWriter.Expression(const aExpression:TGUSLOperand;const aTarget:Boolean):TGUSLUTF8String;
var Literal:TGUSLOperand;
    Variable:TGUSLVariable;
    Member:TGUSLOperand;
    Index:TGUSLInt32;
    Swizzle,Setup,PreviousValue,Value,Operand:TGUSLUTF8String;
    Access:TGUSLMSLStorageAccess;
    Assignment:TGUSLOperand;
    Unary:TGUSLOperand;
// Metal spellings of the assignment operators.
const Assignments:array[TGUSLAssignmentOperator] of TGUSLUTF8String=
       (
        '=',
        '+=',
        '-=',
        '*=',
        '/=',
        '%=',
        '&=',
        '|=',
        '^=',
        '<<=',
        '>>='
       );
begin

 // Buffer addresses with a non-native stride cannot be indexed using Metal's pointer stride.
 if StorageAccess(aExpression,Access) then begin
  if aTarget then begin
   result:='(*reinterpret_cast<'+AddressSpace(Access.Variable)+TypeName(aExpression.ExpressionType)+'*>('+Access.Address+'))';
  end else if Access.Components='' then begin
   result:=StorageValue(Access,aExpression.ExpressionType);
  end else begin
   Setup:=CaptureStorage(Access);
   result:='('+Setup+StorageValue(Access,aExpression.ExpressionType)+')';
  end;
  exit;
 end;

 Variable:=aExpression.ResourceVariable;
 if assigned(Variable) and (Variable.Kind=TGUSLVariableKind.UniformBuffer) and
    ((aExpression.Op=TGUSLIRValueOp.Symbol) or (Variable.DescriptorLength<>0)) then begin
  result:='gusl_uniform'+IntToStr(Variable.Binding)+'('+ResourcePrefix(aExpression)+'v_'+Variable.Name+')';
  exit;
 end;
 if aExpression.Op=TGUSLIRValueOp.Literal then begin

  Literal:=aExpression;

  // Preserve the GUSL literal type in the spelling of the Metal constant.
  case Literal.Data.LiteralKind of
   TGUSLLiteralKind.Int:begin
    result:=TGUSLUTF8String(IntToStr(Literal.Data.IntegerValue));
    if Literal.Data.IntegerValue<0 then begin
     result:='('+result+')';
    end;
   end;
   TGUSLLiteralKind.UInt:begin
    result:=TGUSLUTF8String(IntToStr(Literal.Data.IntegerValue))+'u';
   end;
   TGUSLLiteralKind.Int64_:begin
    result:=IntToStr(Literal.Data.IntegerValue)+'l';
   end;
   TGUSLLiteralKind.UInt64_:begin
    result:=UIntToStr(TGUSLUInt64(Literal.Data.IntegerValue))+'ul';
   end;
   TGUSLLiteralKind.Float:begin
    result:=GUSLFloatText(Literal.Data.FloatValue)+'f';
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
  result:=NameOf(Variable);
  if (Variable.Kind=TGUSLVariableKind.Shared) and not Variable.IsArray then begin
   result:=result+'[0]';
  end;
 end else if aExpression.Op=TGUSLIRValueOp.Unary then begin
  Unary:=aExpression;
  if (Unary.Data.UnaryOperator in [TGUSLUnaryOperator.PreIncrement..TGUSLUnaryOperator.PostDecrement]) and
     StorageAccess(Unary.Input(0),Access) then begin
   Setup:=CaptureStorage(Access);
   Value:=CallTemporary(aExpression.ExpressionType);
   Setup:=Setup+Value+'='+StorageValue(Access,aExpression.ExpressionType)+',';
   if Unary.Data.UnaryOperator in [TGUSLUnaryOperator.PostIncrement,TGUSLUnaryOperator.PostDecrement] then begin
    PreviousValue:=CallTemporary(aExpression.ExpressionType);
    Setup:=Setup+PreviousValue+'='+Value+',';
   end else begin
    PreviousValue:=Value;
   end;

   if Unary.Data.UnaryOperator in [TGUSLUnaryOperator.PreIncrement,TGUSLUnaryOperator.PostIncrement] then begin
    Setup:=Setup+'++'+Value+',';
   end else begin
    Setup:=Setup+'--'+Value+',';
   end;
   result:='('+Setup+StorageValue(Access,aExpression.ExpressionType,Value)+','+PreviousValue+')';
   exit;
  end;

  case aExpression.Data.UnaryOperator of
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

  // Metal uses select for vector conditions and the conditional operator for scalars.
  if aExpression.Input(0).ExpressionType.Size>1 then begin
   result:='select('+Expression(aExpression.Input(2))+','+Expression(aExpression.Input(1))+','+
           Expression(aExpression.Input(0))+')';
  end else begin
   result:='('+Expression(aExpression.Input(0))+'?'+Expression(aExpression.Input(1))+':'+
           Expression(aExpression.Input(2))+')';
  end;
 end else if aExpression.Op=TGUSLIRValueOp.Store then begin

  Assignment:=aExpression;
  if StorageAccess(Assignment.Input(0),Access) then begin
   Setup:=CaptureStorage(Access);
   Value:=CallTemporary(aExpression.ExpressionType);
   Operand:=Expression(Assignment.Input(1));
   if Assignment.Data.StoreOperator<>TGUSLAssignmentOperator.Assign then begin
    Setup:=Setup+Value+'='+StorageValue(Access,aExpression.ExpressionType)+',';
   end;

   // Integer division and matrix multiplication have GUSL-specific value semantics.
   if Assignment.Data.StoreOperator=TGUSLAssignmentOperator.Modulo then begin
    if aExpression.ExpressionType.IsFloatLike then begin
     Setup:=Setup+Value+'=gusl_mod('+Value+','+Operand+'),';
    end else begin
     Setup:=Setup+Value+'=gusl_imod('+Value+','+Operand+'),';
    end;
   end else if (Assignment.Data.StoreOperator=TGUSLAssignmentOperator.Divide) and aExpression.ExpressionType.IsInteger then begin
    Setup:=Setup+Value+'=gusl_idiv<'+TypeName(aExpression.ExpressionType.ScalarType)+'>('+Value+','+Operand+'),';
   end else if (Assignment.Data.StoreOperator=TGUSLAssignmentOperator.Multiply) and aExpression.ExpressionType.Matrix then begin
    Setup:=Setup+Value+'=('+Value+'*'+Operand+'),';
   end else begin
    Setup:=Setup+Value+Assignments[Assignment.Data.StoreOperator]+Operand+',';
   end;

   result:='('+Setup+StorageValue(Access,aExpression.ExpressionType,Value)+','+Value+')';
   exit;
  end;

  // Floating-point remainder assignments need the GUSL helper.
  if aExpression.Data.StoreOperator=TGUSLAssignmentOperator.Modulo then begin
   if aExpression.ExpressionType.IsFloatLike then begin
    result:='('+Expression(aExpression.Input(0),true)+'=gusl_mod('+Expression(aExpression.Input(0))+','+
            Expression(aExpression.Input(1))+'))';
   end else begin
    result:='('+Expression(aExpression.Input(0),true)+'=gusl_imod('+Expression(aExpression.Input(0))+','+
            Expression(aExpression.Input(1))+'))';
   end;
  end else if (aExpression.Data.StoreOperator=TGUSLAssignmentOperator.Divide) and (aExpression.ExpressionType.IsInteger) then begin
   result:='('+Expression(Assignment.Input(0),true)+'=gusl_idiv<'+TypeName(aExpression.ExpressionType.ScalarType)+'>('+
           Expression(Assignment.Input(0))+','+Expression(Assignment.Input(1))+'))';
  end else if (aExpression.Data.StoreOperator=TGUSLAssignmentOperator.Multiply) and aExpression.ExpressionType.Matrix then begin
   result:='gusl_matrix_mul_assign('+Expression(Assignment.Input(0),true)+','+Expression(Assignment.Input(1))+')';
  end else begin
   result:='('+Expression(aExpression.Input(0),true)+Assignments[aExpression.Data.StoreOperator]+
           Expression(aExpression.Input(1))+')';
  end;
 end else if aExpression.Op=TGUSLIRValueOp.Member then begin

  Member:=aExpression;

  if Member.Data.MemberIndex>=0 then begin

   result:=Expression(Member.Input(0),true)+'.m_'+Member.Data.Name;

   if ((not aTarget) and ((Member.ExpressionType.ArrayLength=0) and (Member.ExpressionType.Size=3))) and
      not Member.ExpressionType.Matrix then begin
    result:=TypeName(Member.ExpressionType)+'('+result+')';
   end;

   exit;

  end;

  Swizzle:='';

  for Index:=0 to Member.Data.ComponentCount-1 do begin
   Swizzle:=Swizzle+TGUSLUTF8String(Copy('xyzw',Member.Data.Swizzle[Index]+1,1));
  end;

  if Member.Input(0).ExpressionType.IsScalar then begin
   result:=TypeName(Member.ExpressionType)+'('+Expression(Member.Input(0))+')';
  end else begin
   result:=Expression(Member.Input(0),aTarget)+'.'+Swizzle;
  end;

 end else if aExpression.Op=TGUSLIRValueOp.Index then begin
  result:=Expression(aExpression.Input(0),aTarget)+'['+Expression(aExpression.Input(1))+']';

  if (not aTarget) and aExpression.Input(0).ExpressionType.IsStorageOnly then begin
   result:=TypeName(aExpression.ExpressionType)+'('+result+')';
  end;
 end else if aExpression.Op=TGUSLIRValueOp.Call then begin
  result:=Call(aExpression);
 end else if aExpression.Op=TGUSLIRValueOp.Convert then begin
  result:=TypeName(aExpression.ExpressionType)+'('+Expression(aExpression.Input(0))+')';
 end else begin
  result:='';
 end;

end;

// Emit the shader statement and its control flow.
// Leaf instructions reached through the structured module control flow.
procedure TGUSLMSLWriter.WriteIRStatement(const aRegion:TGUSLIRRegion);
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
    if Variable.VariableType.Base=TGUSLBase.RayQuery then begin
     Line('uint gusl_flags_'+NameOf(Variable)+'=0u;');
    end;
    Text:=TypeName(Variable.VariableType)+' '+NameOf(Variable);
    if Value.Valid then begin
     Text:=Text+'='+Expression(Value);
    end else begin
     Text:=Text+'{}';
    end;
    Line(Text+';');
   end;
  end;
  TGUSLIRRegionOp.Discard:begin
   Line('discard_fragment();');
   if fReturnType.IsVoid then begin
    Line('return;');
   end else begin
    Line('return {};');
   end;
  end;
  else begin
  end;
 end;
end;

procedure TGUSLMSLWriter.Statement(const aStatement:TGUSLStatement);
var Index:TGUSLInt32;
    Arm:TGUSLSwitchArm;
    Selection:TGUSLSwitch;
    Declaration:TGUSLDeclaration;
    For_:TGUSLFor;
    Condition:TGUSLUTF8String;
 procedure Body(const aBody:TGUSLStatement);
 begin
  // Declarations and fragment termination can expand to multiple Metal statements.
  if (aBody is TGUSLDeclaration) or (aBody is TGUSLDiscard) then begin
   Line('{');
   inc(fIndent);
   Statement(aBody);
   dec(fIndent);
   Line('}');
  end else begin
   Statement(aBody);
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
   // An MSL intersection_query must remain a local object. Keep its GUSL flags beside it.
   if Declaration.Variables[Index].VariableType.Base=TGUSLBase.RayQuery then begin
    Line('uint gusl_flags_'+NameOf(Declaration.Variables[Index])+'=0u;');
   end;
   if assigned(Declaration.Initializers[Index]) then begin
    Line(TypeName(Declaration.Variables[Index].VariableType)+' '+NameOf(Declaration.Variables[Index])+'='+Expression(Declaration.Initializers[Index])+';');
   end else begin
    Line(TypeName(Declaration.Variables[Index].VariableType)+' '+NameOf(Declaration.Variables[Index])+'{};');
   end;
  end;

 end else if aStatement is TGUSLIf then begin

  Condition:=Expression(TGUSLIf(aStatement).Condition);

  if not (TGUSLIf(aStatement).Condition is TGUSLBinary) then begin
   Condition:='('+Condition+')';
  end;

  Line('if'+Condition);
  Body(TGUSLIf(aStatement).ThenPart);

  if assigned(TGUSLIf(aStatement).ElsePart) then begin
   Line('else');
   Body(TGUSLIf(aStatement).ElsePart);
  end;

 end else if aStatement is TGUSLFor then begin

  For_:=TGUSLFor(aStatement);

  // The beginning in a block of its own around the loop, so that what it declares stays in it
  Line('{');
  inc(fIndent);
  Statement(For_.Init);

  if assigned(For_.ConditionDeclaration) then begin
   Declaration:=For_.ConditionDeclaration;
   Condition:='bool '+NameOf(Declaration.Variables[0])+'='+Expression(Declaration.Initializers[0]);
  end else if assigned(For_.Condition) then begin
   Condition:=Expression(For_.Condition);
  end else begin
   Condition:='true';
  end;

  if assigned(For_.Step) then begin
   Line('for(;'+Condition+';'+Expression(For_.Step)+')');
  end else begin
   Line('for(;'+Condition+';)');
  end;

  Body(For_.Body);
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
  Line('discard_fragment();');
  if fReturnType.IsVoid then begin
   Line('return;');
  end else begin
   Line('return {};');
  end;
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
  if (TGUSLExpressionStatement(aStatement).Expression is TGUSLCall) and
     (TGUSLCall(TGUSLExpressionStatement(aStatement).Expression).Kind=TGUSLCallKind.Builtin) and
     (GUSLBuiltinAt(TGUSLCall(TGUSLExpressionStatement(aStatement).Expression).Builtin).Code=TGUSLBuiltinCode.EmitMeshTasks) then begin
   Line('{ '+Expression(TGUSLExpressionStatement(aStatement).Expression)+'; return; }');
  end else begin
   Line(Expression(TGUSLExpressionStatement(aStatement).Expression)+';');
  end;
 end;

end;

// Uniform data is read from the reflected byte offsets for the selected layout.
procedure TGUSLMSLWriter.WriteUniformReader(const aVariable:TGUSLVariable);

 procedure ReadValue(const aType:TGUSLType;const aTarget,aOffset:TGUSLUTF8String;const aDepth:TGUSLInt32);
 var Index,Row,Stride:TGUSLInt32;
     Counter,Value:TGUSLUTF8String;
 begin
  if aType.ArrayLength>0 then begin
   Counter:='index'+IntToStr(aDepth);
   Line('for (uint '+Counter+'=0; '+Counter+'<'+IntToStr(aType.ArrayLength)+'u; ++'+Counter+') {');
   inc(fIndent);
   ReadValue(aType.ElementType,aTarget+'['+Counter+']',aOffset+'+'+Counter+'*'+IntToStr(GUSLBlockStride(aType.ElementType,aVariable.BlockLayout) div 4),aDepth+1);
   dec(fIndent);
   Line('}');
  end else if aType.IsStruct then begin
   for Index:=0 to aType.Struct.Count-1 do begin
    ReadValue(aType.StorageMemberType(Index),aTarget+'.m_'+aType.Struct[Index]^.Name,
              aOffset+'+'+IntToStr(GUSLBlockOffset(aType,Index,aVariable.BlockLayout) div 4),aDepth+1);
   end;
  end else if aType.Matrix and aType.RowMajorStorage then begin
   Stride:=GUSLBlockStride(aType.StorageVector,aVariable.BlockLayout);
   for Row:=0 to aType.Rows-1 do begin
    for Index:=0 to aType.Size-1 do begin
     ReadValue(aType.ScalarType,aTarget+'['+IntToStr(Index)+']['+IntToStr(Row)+']',
               aOffset+'+'+IntToStr(((Row*Stride)+(Index*aType.ScalarBytes)) div 4),aDepth+1);
    end;
   end;
  end else if aType.Matrix then begin
   for Index:=0 to aType.Size-1 do begin
    ReadValue(aType.ColumnType,aTarget+'['+IntToStr(Index)+']',aOffset+'+'+IntToStr(Index*(GUSLBlockStride(aType.ColumnType,aVariable.BlockLayout) div 4)),aDepth+1);
   end;
  end else begin
   Value:='';
   for Index:=0 to aType.Size-1 do begin
    if Index>0 then begin
     Value:=Value+',';
    end;
    if aType.ScalarBytes=8 then begin
     Value:=Value+'as_type<'+TypeName(aType.ScalarType)+'>(uint2(words['+aOffset+'+'+IntToStr(Index*2)+'],words['+
            aOffset+'+'+IntToStr((Index*2)+1)+']))';
    end else begin
     Value:=Value+'as_type<'+TypeName(aType.ScalarType)+'>(words['+aOffset+'+'+IntToStr(Index)+'])';
    end;
   end;
   Line(aTarget+' = '+TypeName(aType)+'('+Value+');');
  end;
 end;

begin
 Line('inline '+TypeName(aVariable.VariableType)+' gusl_uniform'+IntToStr(aVariable.Binding)+'(constant uint *words) {');
 inc(fIndent);
 Line(TypeName(aVariable.VariableType)+' value;');
 ReadValue(aVariable.VariableType,'value','0',0);
 Line('return value;');
 dec(fIndent);
 Line('}');
end;

// Individual scalar transfers follow the host padding for arrays, matrices and struct members.
procedure TGUSLMSLWriter.WriteStorageHelpers(const aVariable:TGUSLVariable);
var Emitted:TStringList;

 procedure EmitType(const aType:TGUSLType;const aWriting:boolean);
 var Index,Row,Stride:TGUSLInt32;
     Operation,Name,Head,ScalarPointer:TGUSLUTF8String;
     Child:TGUSLType;

  // Calls the previously emitted helper for a nested field.
  procedure Transfer(const aChild:TGUSLType;const aField,aOffset:TGUSLUTF8String);
  var Access:TGUSLUTF8String;
  begin
   Access:=StorageHelper(aVariable,aChild,Operation)+'(address+'+aOffset;
   if aWriting then begin
    Line(Access+','+aField+');');
   end else begin
    Line(aField+'='+Access+');');
   end;
  end;

 begin
  if aWriting then begin
   Operation:='write';
  end else begin
   Operation:='read';
  end;

  if aType.ArrayLength<0 then begin
   EmitType(aType.ElementType,aWriting);
   exit;
  end;
  Name:=StorageHelper(aVariable,aType,Operation);
  if Emitted.IndexOf(string(Name))>=0 then begin
   exit;
  end;
  Emitted.Add(string(Name));

  // Field helpers must precede callers in the generated Metal source.
  if aType.ArrayLength>0 then begin
   Child:=aType.ElementType;
   EmitType(Child,aWriting);
  end else if aType.IsStruct then begin
   for Index:=0 to aType.Struct.Count-1 do begin
    EmitType(aType.StorageMemberType(Index),aWriting);
   end;
   if aType.Struct.InterfaceBlock then begin
    exit;
   end;
  end else if aType.Matrix then begin
   Child:=aType.ColumnType;
   EmitType(Child,aWriting);
  end else if aType.IsVector then begin
   Child:=aType.ScalarType;
   EmitType(Child,aWriting);
  end;

  Head:=Name+'('+AddressSpace(aVariable)+'uchar *address';
  if aWriting then begin
   Line('inline void '+Head+','+TypeName(aType)+' value) {');
  end else begin
   Line('inline '+TypeName(aType)+' '+Head+') {');
  end;

  inc(fIndent);
  if not aWriting then begin
   Line(TypeName(aType)+' value;');
  end;

  if aType.ArrayLength>0 then begin
   Line('for (uint index=0; index<'+IntToStr(aType.ArrayLength)+'u; ++index) {');
   inc(fIndent);
   Transfer(Child,'value[index]','index*'+IntToStr(GUSLBlockStride(Child,aVariable.BlockLayout))+'u');
   dec(fIndent);
   Line('}');
  end else if aType.IsStruct then begin
   for Index:=0 to aType.Struct.Count-1 do begin
    Transfer(aType.StorageMemberType(Index),'value.m_'+aType.Struct[Index]^.Name,
             IntToStr(GUSLBlockOffset(aType,Index,aVariable.BlockLayout))+'u');
   end;
  end else if aType.Matrix and aType.RowMajorStorage then begin
   Stride:=GUSLBlockStride(aType.StorageVector,aVariable.BlockLayout);
   for Row:=0 to aType.Rows-1 do begin
    for Index:=0 to aType.Size-1 do begin
     Transfer(aType.ScalarType,'value['+IntToStr(Index)+']['+IntToStr(Row)+']',
              IntToStr((Row*Stride)+(Index*aType.ScalarBytes))+'u');
    end;
   end;
  end else if aType.Matrix or aType.IsVector then begin
   if aType.Matrix then begin
    Stride:=GUSLBlockStride(Child,aVariable.BlockLayout);
   end else begin
    Stride:=aType.ScalarBytes;
   end;

   for Index:=0 to aType.Size-1 do begin
    Transfer(Child,'value['+IntToStr(Index)+']',IntToStr(Index*Stride)+'u');
   end;
  end else begin
   ScalarPointer:='*reinterpret_cast<'+AddressSpace(aVariable)+TypeName(aType)+'*>(address)';
   if aWriting then begin
    Line(ScalarPointer+'=value;');
   end else begin
    Line('value='+ScalarPointer+';');
   end;
  end;

  if not aWriting then begin
   Line('return value;');
  end;
  dec(fIndent);
  Line('}');
 end;

begin
 Emitted:=TStringList.Create;
 try
  if not aVariable.WriteOnly then begin
   EmitType(aVariable.VariableType,false);
  end;
  if not aVariable.ReadOnly then begin
   EmitType(aVariable.VariableType,true);
  end;
 finally
  FreeAndNil(Emitted);
 end;
end;

procedure TGUSLMSLWriter.WriteDescriptorTypes;
var Variable:TGUSLVariable;
    Index:TGUSLInt32;
    Name,Element:TGUSLUTF8String;

 procedure Fields(const aVariable:TGUSLVariable;const aArgumentID:TGUSLInt32);
 var Attribute:TGUSLUTF8String;
 begin
  Attribute:=' [[id('+IntToStr(aArgumentID)+')';
  if (fProgram.EntryPoint.Interlock<>TGUSLInterlock.None) and (aVariable.Kind in [TGUSLVariableKind.Buffer,TGUSLVariableKind.StorageImage]) then begin
   Attribute:=Attribute+',raster_order_group(0)';
  end;
  Attribute:=Attribute+']];';
  if aVariable.TextureIndex>=0 then begin
   Line(' '+ResourceType(aVariable)+' gusl_tex'+IntToStr(aVariable.TextureIndex)+Attribute);
  end else if aVariable.BufferIndex>=0 then begin
   Line(' '+ResourceType(aVariable)+' v_'+aVariable.Name+Attribute);
  end;
  if aVariable.SamplerIndex>=0 then begin
   Line(' sampler gusl_smp'+IntToStr(aVariable.SamplerIndex)+' [[id('+IntToStr(aArgumentID+ord(aVariable.TextureIndex>=0))+')]];');
  end;
 end;

begin
 for Variable in fProgram.Descriptors do begin
  if Variable.Kind=TGUSLVariableKind.UniformBuffer then begin
   WriteUniformReader(Variable);
  end else if (Variable.Kind=TGUSLVariableKind.Buffer) and not NativeStorageElements(Variable) then begin
   WriteStorageHelpers(Variable);
  end;
  if Variable.DescriptorLength<>0 then begin
   Name:=IntToStr(Variable.Binding);
   Element:='GUSLElement'+Name;
   Line('struct '+Element+' {');
   Fields(Variable,0);
   if Variable.UsesElementLength then begin
    Line(' uint gusl_length [[id(1)]];');
   end;
   Line('};');
  end;
 end;
 for Index:=0 to fProgram.ArgumentBufferCount-1 do begin
  Line('struct GUSLSet'+IntToStr(Index)+' {');
  for Variable in fProgram.Descriptors do begin
   if Variable.ArgumentBuffer=Index then begin
    if Variable.DescriptorLength=0 then begin
     Fields(Variable,Variable.ArgumentID);
    end else begin
     Name:=IntToStr(Variable.Binding);
     Line(' constant GUSLElement'+Name+' *table'+Name+' [[id('+IntToStr(Variable.ArgumentID)+')]];');
    end;
   end;
  end;
  Line('};');
 end;
end;

// Write the user-defined types and resource declarations.
procedure TGUSLMSLWriter.WriteTypes;
var Index,MemberIndex:TGUSLInt32;
    Struct:TGUSLStructType;
    Variable:TGUSLVariable;
    Builtin:TGUSLBuiltinVariable;
    Name,Value,Spec:TGUSLUTF8String;
begin

 // Host-visible structs and specialization constants use the same layout and IDs as the reflection.
 for Index:=0 to length(fProgram.Structs)-1 do begin

  Struct:=fProgram.Structs[Index];
  if Struct.HasRuntimeArray then begin
   continue;
  end;
  Line('struct '+TypeName(TGUSLType.MakeStruct(Struct))+' {');

  for MemberIndex:=0 to Struct.Count-1 do begin
   Line(' '+Field(Struct[MemberIndex]^.MemberType,'m_'+Struct[MemberIndex]^.Name));
  end;

  Line('};');
  Name:=TypeName(TGUSLType.MakeStruct(Struct));
  Line('static_assert(sizeof('+Name+') == '+TGUSLUTF8String(IntToStr(Struct.Size))+', "GUSL struct size");');

  for MemberIndex:=0 to Struct.Count-1 do begin
   Line('static_assert(__builtin_offsetof('+Name+',m_'+Struct[MemberIndex]^.Name+') == '+
        TGUSLUTF8String(IntToStr(Struct[MemberIndex]^.Offset))+', "GUSL member offset");');
  end;

 end;

 if length(fProgram.PushConstants)>0 then begin

  Line('struct GUSLPush {');

  for Index:=0 to length(fProgram.PushConstants)-1 do begin
   Variable:=fProgram.PushConstants[Index];
   Line(' '+Field(Variable.VariableType,'v_'+Variable.Name));
  end;

  Line('};');

  for Index:=0 to length(fProgram.PushConstants)-1 do begin
   Line('static_assert(__builtin_offsetof(GUSLPush,v_'+fProgram.PushConstants[Index].Name+') == '+
        TGUSLUTF8String(IntToStr(fProgram.PushOffsets[Index]))+', "GUSL push offset");');
  end;

 end;

 // Emit Metal function constants for the specialization parameters.
 for Index:=0 to length(fProgram.Specs)-1 do begin

  Variable:=fProgram.Specs[Index];
  Spec:='gusl_constant_'+Variable.Name;
  Name:=TypeName(Variable.VariableType);
  Line('constant '+Name+' '+Spec+' [[function_constant('+TGUSLUTF8String(IntToStr(Variable.Slot))+')]];');

  if Variable.VariableType.Base=TGUSLBase.Float then begin
   Value:=GUSLFloatText(Variable.SpecFloat)+'f';
  end else begin
   Value:=Name+'('+TGUSLUTF8String(IntToStr(Variable.SpecInt))+')';
  end;

  Line('constant '+Name+' '+NameOf(Variable)+' = is_function_constant_defined('+Spec+') ? '+Spec+' : '+Value+';');

 end;

 // Helpers share the kernel invocation's buffers, built-in inputs, constants and threadgroup storage.
 WriteDescriptorTypes;
 if fProgram.EntryPoint.Stage in [TGUSLStage.Vertex,TGUSLStage.Fragment] then begin
  fHasStageInputs:=WriteStageStruct(TGUSLVariableKind.Input);
 end;
 Line('struct GUSLContext {');
 if fProgram.MSLBufferLengthsIndex>=0 then begin
  Line(' constant uint *gusl_bufferLengths;');
 end;
 if fHasStageInputs then begin
  Line(' thread const GUSLStageIn *inputs;');
 end;
 Line(' uint gusl_lane;');
 for Index:=0 to fProgram.ArgumentBufferCount-1 do begin
  Line(' constant GUSLSet'+IntToStr(Index)+' *set'+IntToStr(Index)+';');
 end;
 for Variable in fProgram.Descriptors do begin
  if fProgram.UsesArgumentBuffers then begin
   continue;
  end;
  if Variable.Kind=TGUSLVariableKind.UniformBuffer then begin
   Line(' constant uint *v_'+Variable.Name+';');
  end;
  if Variable.TextureIndex>=0 then begin
   Line(' '+ResourceType(Variable)+' gusl_tex'+IntToStr(Variable.TextureIndex)+';');
  end;
  if Variable.SamplerIndex>=0 then begin
   Line(' sampler gusl_smp'+IntToStr(Variable.SamplerIndex)+';');
  end;
 end;
 for Variable in fProgram.RayGlobals do begin
  if Variable.Kind=TGUSLVariableKind.AccelerationStructure then begin
   Line(' '+TypeName(Variable.VariableType)+' v_'+Variable.Name+';');
  end;
 end;

 for Index:=0 to length(fProgram.Buffers)-1 do begin
  Variable:=fProgram.Buffers[Index];
  if Variable.DescriptorLength<>0 then begin
   continue;
  end;
  if NativeStorageElements(Variable) then begin
   Line(' '+AddressSpace(Variable)+TypeName(Variable.VariableType)+' *v_'+Variable.Name+';');
  end else begin
   Line(' '+ResourceType(Variable)+'v_'+Variable.Name+';');
  end;
 end;

 if length(fProgram.PushConstants)>0 then begin
  Line(' constant GUSLPush *push;');
 end;

 // Declare threadgroup pointers in the kernel state.
 for Index:=0 to length(fProgram.Shareds)-1 do begin
  Variable:=fProgram.Shareds[Index];
  Line(' threadgroup '+TypeName(Variable.VariableType)+' *v_'+Variable.Name+';');
 end;

 // Add the builtin variables used by this program.
 for Builtin:=low(TGUSLBuiltinVariable) to high(TGUSLBuiltinVariable) do begin
  Variable:=fProgram.Builtins[Builtin];
  if assigned(Variable) then begin
   Line(' '+TypeName(Variable.VariableType)+' v_'+Variable.Name+';');
  end;
 end;

 if assigned(fProgram.Payload) then begin
  if fProgram.Payload.ReadOnly then begin
   Name:='const ';
  end else begin
   Name:='';
  end;
  Line(' object_data '+Name+TypeName(fProgram.Payload.VariableType)+' *payload;');
 end;
 if fProgram.EntryPoint.Stage=TGUSLStage.Task then begin
  Line(' uint3 meshGrid;');
 end;
 if fProgram.EntryPoint.Stage=TGUSLStage.Mesh then begin
  Line(' threadgroup uint2 *meshCounts;');
 end;
 for Variable in fProgram.StageRoots do begin
  if Variable.IsArray then begin
   Name:='threadgroup '+TypeName(Variable.VariableType)+' *';
  end else begin
   Name:=TypeName(Variable.VariableType)+' ';
  end;
  Line(' '+Name+'v_'+Variable.Name+';');
 end;

 // Declare the constant block members used by the shader.
 for Index:=0 to length(fProgram.Constants)-1 do begin
  for MemberIndex:=0 to length(fProgram.Constants[Index].Variables)-1 do begin
   Variable:=fProgram.Constants[Index].Variables[MemberIndex];
   Name:=NameOf(Variable);
   Line(' '+TypeName(Variable.VariableType)+' '+Copy(Name,5,length(Name)-4)+';');
  end;
 end;

 Line('};');

end;

// The same guarded integer arithmetic as in a direct Metal expression.
function TGUSLMSLWriter.IRDivision(const aOperator:TGUSLBinaryOperator;const aType:TGUSLType;
                                   const aLeft,aRight:TGUSLUTF8String):TGUSLUTF8String;
begin
 if aType.Base=TGUSLBase.Float then begin
  result:='gusl_mod('+aLeft+','+aRight+')';
 end else if aOperator=TGUSLBinaryOperator.Modulo then begin
  result:='gusl_imod('+aLeft+','+aRight+')';
 end else begin
  result:='gusl_idiv<'+TypeName(aType.ScalarType)+'>('+aLeft+','+aRight+')';
 end;
end;

// The function signature followed by its checked body.
procedure TGUSLMSLWriter.WriteFunction(const aFunction:TGUSLFunction);
var Index,BodyStart:TGUSLInt32;
    Head:TGUSLUTF8String;
begin
 Head:=TypeName(aFunction.ReturnType)+' '+aFunction.EmitName+'(thread GUSLContext& ctx';
 for Index:=0 to length(aFunction.Parameters)-1 do begin
  if aFunction.Parameters[Index].ParameterType.Base=TGUSLBase.RayQuery then begin
   Head:=Head+',thread '+TypeName(aFunction.Parameters[Index].ParameterType)+'& '+NameOf(aFunction.Parameters[Index].Variable)+
         ',thread uint& gusl_flags_'+NameOf(aFunction.Parameters[Index].Variable);
  end else if aFunction.Parameters[Index].Mode<>TGUSLParameterMode.Input then begin
   Head:=Head+',thread '+TypeName(aFunction.Parameters[Index].ParameterType)+'& '+NameOf(aFunction.Parameters[Index].Variable);
  end else begin
   Head:=Head+','+TypeName(aFunction.Parameters[Index].ParameterType)+' '+NameOf(aFunction.Parameters[Index].Variable);
  end;
 end;
 Line(Head+')');
 fReturnType:=aFunction.ReturnType;
 BodyStart:=fOutput.Count+1;
 fCallTemporaries.Clear;
 if assigned(fIR) then begin
  GUSLWriteIRBody(fIR,fProgram,Line,TypeName,NameOf,IRDivision);
 end else if assigned(fIRModule) then begin
  GUSLWriteIRRegions(fIRModule,aFunction.Number,fIndent,Line,Expression,WriteIRStatement,NameOf,TypeName);
 end else begin
  Statement(aFunction.Body);
 end;
 for Index:=fCallTemporaries.Count-1 downto 0 do begin
  fOutput.Insert(BodyStart,fCallTemporaries[Index]);
 end;
end;

// The Metal stage record connects user varyings by location even when both stages choose different names.
function TGUSLMSLWriter.StageField(const aVariable:TGUSLVariable):TGUSLUTF8String;
begin
 if aVariable.Root=aVariable then begin
  result:='v_'+aVariable.Name;
 end else begin
  result:='field'+IntToStr(aVariable.Slot);
 end;
end;

function TGUSLMSLWriter.StageValue(const aVariable:TGUSLVariable;const aIndex:TGUSLUTF8String):TGUSLUTF8String;
begin
 result:=NameOf(aVariable.Root)+aIndex+
         StringReplace(Copy(aVariable.Name,length(aVariable.Root.Name)+1,MaxInt),'.','.m_',[rfReplaceAll]);
end;

// Metal attaches a location to a scalar or vector member. Walk the same shape when
// declaring the stage struct and when copying its members to or from the shader.
procedure TGUSLMSLWriter.StageElements(const aVariable:TGUSLVariable;const aObject,aIndex:TGUSLUTF8String);
var Location:TGUSLInt32;

 procedure Element(const aType:TGUSLType;const aField,aPath:TGUSLUTF8String);
 const Components='xyzw';
 var Index:TGUSLInt32;
     Attribute,FieldType,FieldValue,Name,Swizzle,LocationName:TGUSLUTF8String;
     Other:TGUSLVariable;
     External,PackedLocation,DeclareField:boolean;
 begin
  if aType.ArrayLength>0 then begin
   for Index:=0 to aType.ArrayLength-1 do begin
    Element(aType.ElementType,aField+'_'+IntToStr(Index),aPath+'['+IntToStr(Index)+']');
   end;
  end else if aType.Matrix then begin
   for Index:=0 to aType.Size-1 do begin
    Element(aType.ColumnType,aField+'_'+IntToStr(Index),aPath+'['+IntToStr(Index)+']');
   end;
  end else if aType.IsStruct then begin
   for Index:=0 to aType.Struct.Count-1 do begin
    Element(aType.Struct[Index]^.MemberType,aField+'_'+IntToStr(Index),aPath+'.m_'+aType.Struct[Index]^.Name);
   end;
  end else begin
   Name:=aField;
   Swizzle:='';
   LocationName:=IntToStr(Location);
   DeclareField:=true;
   External:=((fProgram.EntryPoint.Stage=TGUSLStage.Vertex) and (aVariable.Kind=TGUSLVariableKind.Input)) or
             ((fProgram.EntryPoint.Stage=TGUSLStage.Fragment) and (aVariable.Kind=TGUSLVariableKind.Output));
   PackedLocation:=false;
   if External then begin
    // The vertex descriptor and each color attachment supply one vector per location.
    for Other in fProgram.StageVariables do begin
     if ((Other.Kind=aVariable.Kind) and (Location>=Other.Location)) and
        ((Location<(Other.Location+Other.VariableType.InterfaceLocations(false))) and
         (max(0,Other.ColorIndex)=max(0,aVariable.ColorIndex))) then begin
      PackedLocation:=PackedLocation or (Other.LocationComponent>=0);
      DeclareField:=DeclareField and (Other.Slot>=aVariable.Slot);
     end;
    end;
    if PackedLocation then begin
     Name:='gusl_packed'+LocationName+'_'+IntToStr(max(0,aVariable.ColorIndex));
     Swizzle:='.'+copy(Components,1+max(0,aVariable.LocationComponent),aType.Size);
    end;
   end else if aVariable.LocationComponent>0 then begin
    LocationName:=LocationName+'_c'+IntToStr(aVariable.LocationComponent);
   end;
   if aObject='' then begin
    FieldType:=TypeName(aType);
    if PackedLocation then begin
     FieldType:=TypeName(aType.WithSize(4));
    end;
    if (fProgram.EntryPoint.Stage=TGUSLStage.Vertex) and (aVariable.Kind=TGUSLVariableKind.Input) then begin
     Attribute:='attribute('+IntToStr(Location)+')';
    end else if (fProgram.EntryPoint.Stage=TGUSLStage.Fragment) and (aVariable.Kind=TGUSLVariableKind.Output) then begin
     Attribute:='color('+IntToStr(Location)+')';
     if aVariable.ColorIndex>=0 then begin
      Attribute:=Attribute+',index('+IntToStr(aVariable.ColorIndex)+')';
     end;
    end else begin
     Attribute:='user(locn'+LocationName+')';
     if aVariable.PullInterpolation then begin
      if TGUSLInterpolation.NoPerspective in aVariable.Interpolation then begin
       FieldType:='interpolant<'+FieldType+',interpolation::no_perspective>';
      end else begin
       FieldType:='interpolant<'+FieldType+',interpolation::perspective>';
      end;
     end else if (aVariable.Flat or aVariable.PerPrimitive) and (aVariable.Kind=TGUSLVariableKind.Input) then begin
      Attribute:=Attribute+', flat';
     end else if (aVariable.Interpolation<>[]) and (aVariable.Kind=TGUSLVariableKind.Input) then begin
      if TGUSLInterpolation.Sample in aVariable.Interpolation then begin
       Attribute:=Attribute+', sample_';
      end else if TGUSLInterpolation.Centroid in aVariable.Interpolation then begin
       Attribute:=Attribute+', centroid_';
      end else begin
       Attribute:=Attribute+', center_';
      end;
      if TGUSLInterpolation.NoPerspective in aVariable.Interpolation then begin
       Attribute:=Attribute+'no_perspective';
      end else begin
       Attribute:=Attribute+'perspective';
      end;
     end;
    end;
    if DeclareField then begin
     Line(' '+FieldType+' '+Name+' [['+Attribute+']];');
    end;
   end else if aVariable.Kind=TGUSLVariableKind.Input then begin
    FieldValue:=aObject+'.'+Name+Swizzle;
    if aVariable.PullInterpolation then begin
     if TGUSLInterpolation.Sample in aVariable.Interpolation then begin
      FieldValue:=FieldValue+'.interpolate_at_sample(gusl_sample_id)';
     end else if TGUSLInterpolation.Centroid in aVariable.Interpolation then begin
      FieldValue:=FieldValue+'.interpolate_at_centroid()';
     end else begin
      FieldValue:=FieldValue+'.interpolate_at_center()';
     end;
    end;
    Line(aPath+' = '+FieldValue+';');
   end else begin
    Line(aObject+'.'+Name+Swizzle+' = '+aPath+';');
   end;
   inc(Location,aType.InterfaceLocations(false));
  end;
 end;

begin
 Location:=aVariable.Location;
 Element(aVariable.VariableType,StageField(aVariable),StageValue(aVariable,aIndex));
end;

procedure TGUSLMSLWriter.MeshTypes;
const Topologies:array[TGUSLTopology] of string=('point','line','triangle');
var Variable:TGUSLVariable;
    Primitive:TGUSLUTF8String;
begin
 if (fProgram.EntryPoint.MaxVertices>256) or (fProgram.EntryPoint.MaxPrimitives>512) then begin
  raise EGUSLError.CreateAt(fProgram.EntryPoint.Position,'Metal mesh outputs allow up to 256 vertices and 512 primitives');
 end;
 Line('struct GUSLMeshVertex {');
 Line(' float4 position [[position]];');
 for Variable in fProgram.StageVariables do begin
  if not (Variable.MeshBuiltin or Variable.PerPrimitive) then begin
   StageElements(Variable);
  end;
 end;
 Line('};');
 Primitive:='void';
 for Variable in fProgram.StageVariables do begin
  if Variable.PerPrimitive and not Variable.MeshBuiltin then begin
   if Primitive='void' then begin
    Primitive:='GUSLMeshPrimitive';
    Line('struct '+Primitive+' {');
   end;
   StageElements(Variable);
  end;
 end;
 if Primitive<>'void' then begin
  Line('};');
 end;
 Line('using GUSLMesh = metal::mesh<GUSLMeshVertex,'+Primitive+','+IntToStr(fProgram.EntryPoint.MaxVertices)+','+
      IntToStr(fProgram.EntryPoint.MaxPrimitives)+',topology::'+Topologies[fProgram.EntryPoint.Topology]+'>;');
end;

procedure TGUSLMSLWriter.FlushMesh;
var Variable:TGUSLVariable;
    Width,Index:TGUSLInt32;
    HasPrimitive:boolean;
    Value:TGUSLUTF8String;
begin
 Line('threadgroup_barrier(mem_flags::mem_threadgroup);');
 Line('uint stride = groupSize.x * groupSize.y * groupSize.z;');
 Line('if (ctx.v_localIndex == 0) output.set_primitive_count(counts.y);');
 Line('for (uint i = ctx.v_localIndex; i < counts.x; i += stride) {');
 Line(' GUSLMeshVertex meshVertex;');
 Line(' meshVertex.position = ctx.v_meshPosition[i];');
 for Variable in fProgram.StageVariables do begin
  if not (Variable.MeshBuiltin or Variable.PerPrimitive) then begin
   StageElements(Variable,'meshVertex','[i]');
  end;
 end;
 Line(' output.set_vertex(i, meshVertex);');
 Line('}');
 Line('for (uint i = ctx.v_localIndex; i < counts.y; i += stride) {');
 Width:=ord(fProgram.EntryPoint.Topology)+1;
 for Index:=0 to Width-1 do begin
  Value:='ctx.v_primitiveIndices[i]';
  if Width>1 then begin
   Value:=Value+'['+IntToStr(Index)+']';
  end;
  Line(' output.set_index(i * '+IntToStr(Width)+' + '+IntToStr(Index)+', '+Value+');');
 end;
 HasPrimitive:=false;
 for Variable in fProgram.StageVariables do begin
  if Variable.PerPrimitive and not Variable.MeshBuiltin then begin
   if not HasPrimitive then begin
    Line(' GUSLMeshPrimitive primitive;');
   end;
   HasPrimitive:=true;
   StageElements(Variable,'primitive','[i]');
  end;
 end;
 if HasPrimitive then begin
  Line(' output.set_primitive(i, primitive);');
 end;
 Line('}');
end;

// Early depth testing uses rasterizer depth. The shader may still read its own fragDepth writes.
function TGUSLMSLWriter.ExportsBuiltin(const aVariable:TGUSLVariable):boolean;
begin
 result:=((assigned(aVariable) and aVariable.Referenced) and not aVariable.ReadOnly) and
         not ((TGUSLBuiltinVariable(aVariable.Slot)=TGUSLBuiltinVariable.FragDepth) and
              (fProgram.EntryPoint.EarlyFragmentTests or (fProgram.EntryPoint.FragmentDepth=TGUSLFragmentDepth.Unchanged)));
end;

function TGUSLMSLWriter.WriteStageStruct(const aKind:TGUSLVariableKind):boolean;
var Index:TGUSLInt32;
    Builtin:TGUSLBuiltinVariable;
    Variable:TGUSLVariable;
    Name:TGUSLUTF8String;
begin
 result:=false;
 if aKind=TGUSLVariableKind.Input then begin
  Name:='GUSLStageIn';
 end else begin
  Name:='GUSLStageOut';
 end;
 if (fProgram.EntryPoint.Stage=TGUSLStage.Vertex) and (aKind=TGUSLVariableKind.Output) then begin
  Line('struct '+Name+' {');
  if fProgram.InvariantPosition then begin
   Line(' float4 clipPosition [[position, invariant]];');
  end else begin
   Line(' float4 clipPosition [[position]];');
  end;
  result:=true;
 end;
 if aKind=TGUSLVariableKind.Output then begin
  for Variable in fProgram.Builtins do begin
   if ExportsBuiltin(Variable) then begin
    if not result then begin
     Line('struct '+Name+' {');
     result:=true;
    end;
    if TGUSLBuiltinVariable(Variable.Slot)=TGUSLBuiltinVariable.ClipDistance then begin
     Line(' float v_clipDistance [[clip_distance]] ['+IntToStr(Variable.VariableType.ArrayLength)+'];');
    end else if TGUSLBuiltinVariable(Variable.Slot) in [TGUSLBuiltinVariable.Layer,TGUSLBuiltinVariable.ViewportIndex] then begin
     Line(' uint v_'+Variable.Name+' [['+Attributes[TGUSLBuiltinVariable(Variable.Slot)]+']];');
    end else if TGUSLBuiltinVariable(Variable.Slot)=TGUSLBuiltinVariable.SampleMask then begin
     Line(' uint v_sampleMask [[sample_mask]];');
    end else if (TGUSLBuiltinVariable(Variable.Slot)=TGUSLBuiltinVariable.FragDepth) and
                (fProgram.EntryPoint.FragmentDepth in [TGUSLFragmentDepth.Less,TGUSLFragmentDepth.Greater]) then begin
     Line(' float v_fragDepth [[depth('+copy(GUSLFragmentDepthNames[fProgram.EntryPoint.FragmentDepth],7,MaxInt)+')]];');
    end else begin
     Line(' '+TypeName(Variable.VariableType)+' v_'+Variable.Name+' [['+Attributes[TGUSLBuiltinVariable(Variable.Slot)]+']];');
    end;
   end;
  end;
 end;
 // Metal interpolation attributes belong on members of the stage input.
 if (aKind=TGUSLVariableKind.Input) and (fProgram.EntryPoint.Stage=TGUSLStage.Fragment) then begin
  for Builtin:=TGUSLBuiltinVariable.BaryCoord to TGUSLBuiltinVariable.BaryCoordNoPersp do begin
   Variable:=fProgram.Builtins[Builtin];
   if Variable.Referenced then begin
    if not result then begin
     Line('struct '+Name+' {');
     result:=true;
    end;
    Line(' float3 v_'+Variable.Name+' [['+Attributes[Builtin]+']];');
   end;
  end;
 end;
 for Index:=0 to length(fProgram.StageVariables)-1 do begin
  Variable:=fProgram.StageVariables[Index];
  if Variable.Kind<>aKind then begin
   continue;
  end;
  if not result then begin
   Line('struct '+Name+' {');
   result:=true;
  end;
  StageElements(Variable);
 end;
 if result then begin
  Line('};');
 end;
end;

// Write the Metal entry point and bind its arguments.
procedure TGUSLMSLWriter.WriteEntry;
var Index,VariableIndex,SharedIndex:TGUSLInt32;
    Initializer:TGUSLOperand;
    Variable:TGUSLVariable;
    Builtin:TGUSLBuiltinVariable;
    Size,Name,Parameter,Qualifier,ReturnType:TGUSLUTF8String;
    Stage:TGUSLStage;
    LastBuiltin:TGUSLBuiltinVariable;
    HasInputs,HasOutputs:boolean;
begin

 Stage:=fProgram.EntryPoint.Stage;
 HasInputs:=false;
 HasOutputs:=false;
 Qualifier:='kernel';
 ReturnType:='void';
 LastBuiltin:=TGUSLBuiltinVariable.SubgroupCount;
 if Stage in [TGUSLStage.Task,TGUSLStage.Mesh] then begin
  if Stage=TGUSLStage.Task then begin
   Qualifier:='[[object]]';
  end else begin
   Qualifier:='[[mesh]]';
   MeshTypes;
  end;
 end else if Stage<>TGUSLStage.Compute then begin
  HasInputs:=fHasStageInputs;
  HasOutputs:=WriteStageStruct(TGUSLVariableKind.Output);
  if HasOutputs then begin
   ReturnType:='GUSLStageOut';
  end;
  if Stage=TGUSLStage.Vertex then begin
   Qualifier:='vertex';
   LastBuiltin:=TGUSLBuiltinVariable.InstanceIndex;
  end else begin
   Qualifier:='fragment';
   LastBuiltin:=TGUSLBuiltinVariable.FrontFacing;
  end;
 end;
 if fProgram.EntryPoint.EarlyFragmentTests then begin
  Qualifier:='[[early_fragment_tests]] '+Qualifier;
 end;
 Line('[[host_name("'+fProgram.EntryPoint.Name+'")]] '+Qualifier+' '+ReturnType+' gusl_entry(');
 if assigned(fProgram.Payload) then begin
  if fProgram.Payload.ReadOnly then begin
   Name:='const ';
  end else begin
   Name:='';
  end;
  Line(' object_data '+Name+TypeName(fProgram.Payload.VariableType)+' &payload [[payload]],');
 end;
 if Stage=TGUSLStage.Task then begin
  Line(' mesh_grid_properties grid,');
 end;
 if Stage=TGUSLStage.Mesh then begin
  Line(' GUSLMesh output,');
  Line(' uint3 groupSize [[threads_per_threadgroup]],');
 end;
 if HasInputs then begin
  Line(' GUSLStageIn stageIn [[stage_in]],');
 end;

 for Index:=0 to fProgram.ArgumentBufferCount-1 do begin
  Name:=IntToStr(Index);
  Line(' constant GUSLSet'+Name+' &set'+Name+' [[buffer('+Name+')]],');
 end;
 for Variable in fProgram.Descriptors do begin
  if fProgram.UsesArgumentBuffers then begin
   continue;
  end;
  if Variable.BufferIndex>=0 then begin
   Parameter:='buffer('+IntToStr(Variable.BufferIndex)+')';
   if (fProgram.EntryPoint.Interlock<>TGUSLInterlock.None) and (Variable.Kind=TGUSLVariableKind.Buffer) then begin
    Parameter:=Parameter+',raster_order_group(0)';
   end;
   Line(' '+ResourceType(Variable)+' v_'+Variable.Name+' [['+Parameter+']],');
  end;
  if Variable.TextureIndex>=0 then begin
   Parameter:='texture('+IntToStr(Variable.TextureIndex)+')';
   if (fProgram.EntryPoint.Interlock<>TGUSLInterlock.None) and (Variable.Kind=TGUSLVariableKind.StorageImage) then begin
    Parameter:=Parameter+',raster_order_group(0)';
   end;
   Line(' '+ResourceType(Variable)+' gusl_tex'+IntToStr(Variable.TextureIndex)+' [['+Parameter+']],');
  end;
  if Variable.SamplerIndex>=0 then begin
   Line(' sampler gusl_smp'+IntToStr(Variable.SamplerIndex)+' [[sampler('+IntToStr(Variable.SamplerIndex)+')]],');
  end;
 end;

 if length(fProgram.PushConstants)>0 then begin
  if fProgram.UsesArgumentBuffers then begin
   Index:=fProgram.ArgumentBufferCount;
  end else begin
   Index:=fProgram.BufferBindingCount;
  end;
  Line(' constant GUSLPush &push [[buffer('+IntToStr(Index)+')]],');
 end;
 if fProgram.MSLBufferLengthsIndex>=0 then begin
  Line(' constant uint *gusl_bufferLengths [[buffer('+IntToStr(fProgram.MSLBufferLengthsIndex)+')]],');
 end;

 // Assign threadgroup argument slots in declaration order.
 SharedIndex:=0;

 for Index:=0 to length(fProgram.Shareds)-1 do begin

  Variable:=fProgram.Shareds[Index];

  if assigned(Variable.ArraySpec) then begin
   Line(' threadgroup '+ElementType(Variable)+' *v_'+Variable.Name+' [[threadgroup('+TGUSLUTF8String(IntToStr(SharedIndex))+')]],');
   inc(SharedIndex);
  end;

 end;

 // Add the Metal attributes for the required builtin parameters.
 for Builtin:=low(TGUSLBuiltinVariable) to LastBuiltin do begin

  Variable:=fProgram.Builtins[Builtin];
  if not assigned(Variable) then begin
   continue;
  end;
  Parameter:=' '+TypeName(Variable.VariableType)+' v_'+Variable.Name+' [['+Attributes[Builtin]+']]';

  if Builtin<>LastBuiltin then begin
   Parameter:=Parameter+',';
  end;

  Line(Parameter);

 end;

 for Builtin:=TGUSLBuiltinVariable.BaseVertex to TGUSLBuiltinVariable.ViewportIndex do begin
  Variable:=fProgram.Builtins[Builtin];
  if assigned(Variable) and (Variable.ReadOnly and Variable.Referenced) then begin
   if Builtin=TGUSLBuiltinVariable.PointCoord then begin
    Parameter:='float2';
   end else begin
    Parameter:='uint';
   end;
   Line(' ,'+Parameter+' v_'+Variable.Name+' [['+Attributes[Builtin]+']]');
  end;
 end;
 if (Stage=TGUSLStage.Fragment) and (fProgram.Builtins[TGUSLBuiltinVariable.SampleID].Referenced or
                                     fProgram.Builtins[TGUSLBuiltinVariable.SamplePosition].Referenced) then begin
  Line(' ,uint gusl_sample_id [[sample_id]]');
 end;
 if fUsesBallot and not assigned(fProgram.Builtins[TGUSLBuiltinVariable.SubgroupInvocation]) then begin
  Line(' ,uint gusl_lane [[thread_index_in_simdgroup]]');
 end;
 if Stage=TGUSLStage.Fragment then begin
  if fProgram.Builtins[TGUSLBuiltinVariable.SampleMaskIn].Referenced then begin
   Line(' ,uint gusl_mask [[sample_mask]]');
  end;
 end;
 Line(') {');
 inc(fIndent);
 Line('GUSLContext ctx;');
 if fProgram.MSLBufferLengthsIndex>=0 then begin
  Line('ctx.gusl_bufferLengths=gusl_bufferLengths;');
 end;
 if fHasStageInputs then begin
  Line('ctx.inputs=&stageIn;');
 end;
 if fUsesBallot then begin
  if assigned(fProgram.Builtins[TGUSLBuiltinVariable.SubgroupInvocation]) then begin
   Line('ctx.gusl_lane=v_subgroupInvocation;');
  end else begin
   Line('ctx.gusl_lane=gusl_lane;');
  end;
 end;
 for Index:=0 to fProgram.ArgumentBufferCount-1 do begin
  Name:=IntToStr(Index);
  Line('ctx.set'+Name+' = &set'+Name+';');
 end;
 for Variable in fProgram.Descriptors do begin
  if fProgram.UsesArgumentBuffers then begin
   continue;
  end;
  if Variable.Kind=TGUSLVariableKind.UniformBuffer then begin
   Line('ctx.v_'+Variable.Name+' = v_'+Variable.Name+';');
  end;
  if Variable.TextureIndex>=0 then begin
   Line('ctx.gusl_tex'+IntToStr(Variable.TextureIndex)+' = gusl_tex'+IntToStr(Variable.TextureIndex)+';');
  end;
  if Variable.SamplerIndex>=0 then begin
   Line('ctx.gusl_smp'+IntToStr(Variable.SamplerIndex)+' = gusl_smp'+IntToStr(Variable.SamplerIndex)+';');
  end;
 end;
 for Variable in fProgram.RayGlobals do begin
  if Variable.Kind=TGUSLVariableKind.AccelerationStructure then begin
   Name:='v_'+Variable.Name;
   if fProgram.UsesArgumentBuffers then begin
    Name:='set'+IntToStr(Variable.ArgumentBuffer)+'.'+Name;
   end;
   Line(NameOf(Variable)+' = '+Name+';');
  end;
 end;
 if assigned(fProgram.Payload) then begin
  Line('ctx.payload = &payload;');
 end;
 if Stage=TGUSLStage.Task then begin
  Line('ctx.meshGrid = uint3(0);');
 end;
 if Stage=TGUSLStage.Mesh then begin
  Line('threadgroup uint2 counts;');
  Line('ctx.meshCounts = &counts;');
  Line('if (v_localIndex == 0) counts = uint2(0);');
  for Variable in fProgram.StageRoots do begin
   if Variable.PerPrimitive then begin
    Size:=IntToStr(fProgram.EntryPoint.MaxPrimitives);
   end else begin
    Size:=IntToStr(fProgram.EntryPoint.MaxVertices);
   end;
   Name:='v_'+Variable.Name;
   Line('threadgroup '+TypeName(Variable.VariableType)+' '+Name+'['+Size+'];');
   Line(NameOf(Variable)+' = '+Name+';');
  end;
 end;

 // Metal restricts the declaration of threadgroup arrays to the kernel entry.
 for Index:=0 to length(fProgram.Shareds)-1 do begin

  Variable:=fProgram.Shareds[Index];
  Name:='v_'+Variable.Name;

  if not assigned(Variable.ArraySpec) then begin
   Size:=TGUSLUTF8String(IntToStr(Variable.ArrayLength));
   Line('threadgroup '+ElementType(Variable)+' '+Name+'['+Size+'];');
  end;

  Line(NameOf(Variable)+' = reinterpret_cast<threadgroup '+TypeName(Variable.VariableType)+'*>('+Name+');');

 end;

 // Bind the incoming buffers to their shader variables.
 for Index:=0 to length(fProgram.Buffers)-1 do begin
  Variable:=fProgram.Buffers[Index];
  if Variable.DescriptorLength<>0 then begin
   continue;
  end;
  Name:='v_'+Variable.Name;
  if fProgram.UsesArgumentBuffers then begin
   Name:='set'+IntToStr(Variable.ArgumentBuffer)+'.'+Name;
  end;
  if NativeStorageElements(Variable) then begin
   Line(NameOf(Variable)+' = reinterpret_cast<'+AddressSpace(Variable)+TypeName(Variable.VariableType)+'*>('+Name+');');
  end else begin
   Line(NameOf(Variable)+' = '+Name+';');
  end;
 end;

 if length(fProgram.PushConstants)>0 then begin
  Line('ctx.push = &push;');
 end;

 // Copy builtin parameter values into the kernel state.
 for Builtin:=low(TGUSLBuiltinVariable) to LastBuiltin do begin
  Variable:=fProgram.Builtins[Builtin];
  if assigned(Variable) then begin
   Line(NameOf(Variable)+' = v_'+Variable.Name+';');
  end;
 end;
 if Stage=TGUSLStage.Fragment then begin
  if fProgram.EntryPoint.PixelCenterInteger then begin
   Line('ctx.v_fragCoord.xy -= float2(0.5f);');
  end;
  if fProgram.Builtins[TGUSLBuiltinVariable.SampleMaskIn].Referenced then begin
   Line('ctx.v_sampleMaskIn[0] = as_type<int>(gusl_mask);');
  end;
  for Builtin:=TGUSLBuiltinVariable.BaryCoord to TGUSLBuiltinVariable.BaryCoordNoPersp do begin
   Variable:=fProgram.Builtins[Builtin];
   if Variable.Referenced then begin
    Line(NameOf(Variable)+' = stageIn.v_'+Variable.Name+';');
   end;
  end;
  if fProgram.Builtins[TGUSLBuiltinVariable.SampleID].Referenced then begin
   Line('ctx.v_sampleID = int(gusl_sample_id);');
  end;
  if fProgram.Builtins[TGUSLBuiltinVariable.SamplePosition].Referenced then begin
   Line('ctx.v_samplePosition = get_sample_position(gusl_sample_id);');
  end;
  if fProgram.Builtins[TGUSLBuiltinVariable.HelperInvocation].Referenced then begin
   Line('ctx.v_helperInvocation = simd_is_helper_thread();');
  end;
 end;
 for Index:=0 to length(fProgram.StageVariables)-1 do begin
  Variable:=fProgram.StageVariables[Index];
  if Variable.Kind=TGUSLVariableKind.Input then begin
   StageElements(Variable,'stageIn');
  end;
 end;

 for Builtin:=TGUSLBuiltinVariable.BaseVertex to TGUSLBuiltinVariable.ViewportIndex do begin
  Variable:=fProgram.Builtins[Builtin];
  if assigned(Variable) and (Variable.ReadOnly and Variable.Referenced) then begin
   Line('ctx.v_'+Variable.Name+' = v_'+Variable.Name+';');
  end;
 end;

 // Initialize state members from the incoming constant blocks.
 for Index:=0 to length(fProgram.Constants)-1 do begin
  for VariableIndex:=0 to length(fProgram.Constants[Index].Variables)-1 do begin
   Variable:=fProgram.Constants[Index].Variables[VariableIndex];
   Initializer:=GUSLInitializer(fProgram,fIRModule,Index,VariableIndex);
   if Initializer.Valid then begin
    Line(NameOf(Variable)+' = '+Expression(Initializer)+';');
   end;
  end;
 end;

 if HasOutputs then begin
  Line('GUSLStageOut stageOut;');
 end;
 if Stage=TGUSLStage.Vertex then begin
  Line('stageOut.clipPosition = '+fProgram.EntryPoint.EmitName+'(ctx);');
 end else begin
  Line(fProgram.EntryPoint.EmitName+'(ctx);');
 end;
 if Stage=TGUSLStage.Task then begin
  Line('threadgroup_barrier(mem_flags::mem_threadgroup);');
  Line('if (ctx.v_localIndex == 0) grid.set_threadgroups_per_grid(ctx.meshGrid);');
 end;
 if Stage=TGUSLStage.Mesh then begin
  FlushMesh;
 end;
 if HasOutputs then begin
  for Index:=0 to length(fProgram.StageVariables)-1 do begin
   Variable:=fProgram.StageVariables[Index];
   if Variable.Kind=TGUSLVariableKind.Output then begin
    StageElements(Variable,'stageOut');
   end;
  end;
  for Variable in fProgram.Builtins do begin
   if ExportsBuiltin(Variable) then begin
    if TGUSLBuiltinVariable(Variable.Slot)=TGUSLBuiltinVariable.ClipDistance then begin
     for Index:=0 to Variable.VariableType.ArrayLength-1 do begin
      Line('stageOut.v_clipDistance['+IntToStr(Index)+'] = ctx.v_clipDistance['+IntToStr(Index)+'];');
     end;
    end else if TGUSLBuiltinVariable(Variable.Slot)=TGUSLBuiltinVariable.SampleMask then begin
     Line('stageOut.v_sampleMask = as_type<uint>(ctx.v_sampleMask[0]);');
    end else begin
     Line('stageOut.v_'+Variable.Name+' = '+NameOf(Variable)+';');
    end;
   end;
  end;
  Line('return stageOut;');
 end;
 dec(fIndent);
 Line('}');

end;

// Emit the Metal library helpers, shader functions and kernel entry point.
function TGUSLMSLWriter.Write:TGUSLUTF8String;
var Index,HelperPosition:TGUSLInt32;
begin

 // Assign emitted names and determine the host-visible layout.
 if assigned(fIRModule) then begin
  fIRModule.NameFunctions;
 end else begin
  GUSLNameFunctions(fProgram,not assigned(fIR));
 end;
 GUSLLayoutProgram(fProgram,TGUSLTarget.Metal);

 // Load the Metal declarations used by this shader.
 if fProgram.EntryPoint.Stage in GUSLRayStages then begin
  raise EGUSLError.CreateAt(fProgram.EntryPoint.Position,'The Metal backend supports inline ray queries; a linked ray tracing pipeline requires SPIR-V');
 end;
 Line('#include <metal_stdlib>');
 if fProgram.Precise then begin
  Line('#pragma METAL fp math_mode(safe)');
  Line('#pragma METAL fp contract(off)');
  Line('#pragma clang fp contract(off)');
 end;
 Line('#include <metal_interpolate>');
 if fProgram.UsesRayQuery or (length(fProgram.RayGlobals)>0) then begin
  Line('#include <metal_raytracing>');
 end;
 if fProgram.EntryPoint.Stage in [TGUSLStage.Task,TGUSLStage.Mesh] then begin
  Line('#include <metal_mesh>');
 end;

 if fProgram.UsesHalfMatrix then begin
  Line('#include <metal_simdgroup_matrix>');
 end;

 Line('using namespace metal;');

 if fProgram.UsesHalfMatrix then begin

  // Accumulate half precision matrix tiles in a float SIMD-group matrix.
  Line('void gusl_simd_matmul_half(threadgroup const half *left, threadgroup const half *right, threadgroup float *output, uint depth) {');
  Line('  simdgroup_float8x8 sum = make_filled_simdgroup_matrix<float, 8, 8>(0.0f);');
  Line('  for (uint k = 0; k < depth; k += 8) {');
  Line('    simdgroup_half8x8 a;');
  Line('    simdgroup_half8x8 b;');
  Line('    simdgroup_load(a, left + k, depth);');
  Line('    simdgroup_load(b, right + k, depth, ulong2(0), true);');
  Line('    simdgroup_multiply_accumulate(sum, a, b, sum);');
  Line('  }');
  Line('  simdgroup_store(sum, output);');
  Line('}');
 end;

 // Emit the scalar arithmetic and angle conversion helpers.
 Line('template<typename T> T gusl_mod(T x, T y) {');
 Line('  return x - y * floor(x / y);');
 Line('}');
 Line('template<typename T> T gusl_add_carry(T x, T y, thread T &carry) { T sum=x+y; carry=T(sum<x); return sum; }');
 Line('template<typename T> T gusl_sub_borrow(T x, T y, thread T &borrow) { borrow=T(x<y); return x-y; }');
 Line('template<typename T, typename U> void gusl_mul_extended(T x, T y, thread T &hi, thread T &lo) {');
 Line('  hi=mulhi(x,y); lo=as_type<T>(as_type<U>(x)*as_type<U>(y));');
 Line('}');
 Line('template<typename T> T gusl_round(T x) {');
 Line('  return floor(x + T(0.5));');
 Line('}');
 Line('template<typename T> T gusl_lsb(T x) { return select(T(ctz(x)),T(-1),x == T(0)); }');
 Line('template<typename T> T gusl_unsigned_msb(T x) { return T(31) - T(clz(x)); }');
 Line('template<typename T> T gusl_signed_msb(T x) { return T(31) - T(clz(select(x,~x,x < T(0)))); }');
 Line('template<typename T> T gusl_sign(T x) { return select(select(T(0),T(1),x>T(0)),T(-1),x<T(0)); }');
 Line('template<typename M, typename R> M gusl_matrix_mul_assign(thread M &a, R b) { return a = a*b; }');
 Line('template<typename M, typename R> M gusl_matrix_mul_assign(threadgroup M &a, R b) { return a = a*b; }');
 Line('template<typename M, typename R> M gusl_matrix_mul_assign(device M &a, R b) { return a = a*b; }');
 Line('template<uint n, typename M> M gusl_matrix_comp_mult(M a, M b) {');
 Line('  for (uint i = 0; i < n; ++i) a[i] *= b[i];');
 Line('  return a;');
 Line('}');
 Line('template<uint n, typename M, typename V, typename W> M gusl_outer_product(V a, W b) {');
 Line('  M result;');
 Line('  for (uint i = 0; i < n; ++i) result[i] = a * b[i];');
 Line('  return result;');
 Line('}');
 Line('template<uint n, typename M> M gusl_inverse(M a) {');
 Line('  M b(1.0f);');
 Line('  for (uint i = 0; i < n; ++i) {');
 Line('    uint p = i;');
 Line('    for (uint j = i + 1; j < n; ++j) if (abs(a[j][i]) > abs(a[p][i])) p = j;');
 Line('    auto tmp = a[p]; a[p] = a[i]; a[i] = tmp;');
 Line('    tmp = b[p]; b[p] = b[i]; b[i] = tmp;');
 Line('    float pivot = a[i][i]; a[i] /= pivot; b[i] /= pivot;');
 Line('    for (uint j = 0; j < n; ++j) if (j != i) {');
 Line('      float scale = a[j][i]; a[j] -= scale * a[i]; b[j] -= scale * b[i];');
 Line('    }');
 Line('  }');
 Line('  return b;');
 Line('}');
 Line('template<typename T> T gusl_radians(T x) {');
 Line('  return x * T(0.017453292519943295f);');
 Line('}');
 Line('template<typename T> T gusl_degrees(T x) {');
 Line('  return x * T(57.29577951308232f);');
 Line('}');
 Line('template<typename Scalar, typename T> T gusl_idiv(T a, T b) {');
 Line('  auto overflow = (a == T(metal::numeric_limits<Scalar>::lowest())) && (b == T(-1));');
 Line('  T divisor = select(b, T(1), (b == T(0)) || overflow);');
 Line('  return select(a / divisor, T(0), b == T(0));');
 Line('}');
 Line('template<typename T> T gusl_imod(T a, T b) {');
 // Truncating division defines the signed remainder on Metal. A divisor of zero or signed minus one gives zero.
 Line('  T divisor = select(b, T(1), (b == T(0)) || ((b < T(0)) && (b == T(-1))));');
 Line('  return a - (a / divisor) * divisor;');
 Line('}');

 // Pack half values and implement the four-lane packed dot products.
 Line('uint gusl_pack_half(float2 v) {');
 Line('  return as_type<uint>(half2(v));');
 Line('}');
 Line('float2 gusl_unpack_half(uint v) {');
 Line('  return float2(as_type<half2>(v));');
 Line('}');
 Line('int gusl_dot_signed(uint a, uint b) {');
 Line('  int4 product = int4(as_type<char4>(a)) * int4(as_type<char4>(b));');
 Line('  return (product.x + product.y) + (product.z + product.w);');
 Line('}');
 Line('uint gusl_dot_unsigned(uint a, uint b) {');
 Line('  uint4 product = uint4(as_type<uchar4>(a)) * uint4(as_type<uchar4>(b));');
 Line('  return (product.x + product.y) + (product.z + product.w);');
 Line('}');

 // Implement compare-exchange for device and threadgroup addresses.
 Line('template<typename A, typename T> T gusl_compare_exchange(device A *address, T expected, T desired) {');
 Line('  T observed = expected;');
 Line('  while (!atomic_compare_exchange_weak_explicit(address, &observed, desired, memory_order_relaxed, memory_order_relaxed)) {');
 Line('    if (observed != expected) {');
 Line('      break;');
 Line('    }');
 Line('  }');
 Line('  return observed;');
 Line('}');
 Line('template<typename A, typename T> T gusl_compare_exchange(threadgroup A *address, T expected, T desired) {');
 Line('  T observed = expected;');
 Line('  while (!atomic_compare_exchange_weak_explicit(address, &observed, desired, memory_order_relaxed, memory_order_relaxed)) {');
 Line('    if (observed != expected) {');
 Line('      break;');
 Line('    }');
 Line('  }');
 Line('  return observed;');
 Line('}');

 // Emit the declarations before the functions that use them.
 WriteTypes;
 HelperPosition:=fOutput.Count;
 if fProgram.UsesRayQuery then begin
  WriteRayQueryHelper;
 end;
 if fProgram.EntryPoint.Stage=TGUSLStage.Mesh then begin
  Line('inline void gusl_set_counts(thread GUSLContext &ctx, uint vertices, uint primitives) {');
  Line(' if (ctx.v_localIndex == 0) *ctx.meshCounts = uint2(vertices, primitives);');
  Line('}');
 end;

 for Index:=0 to length(fProgram.Functions)-1 do begin
  WriteFunction(fProgram.Functions[Index]);
 end;

 WriteEntry;
 if fUsesBallot then begin
  fOutput.Insert(HelperPosition,'inline uint4 gusl_ballot(uint lane,bool value) { uint bit=value ? (1u<<(lane&31u)) : 0u; return uint4(simd_or(uint2(lane<32u ? bit : 0u,lane>=32u ? bit : 0u)),0u,0u); }');
 end;
 for Index:=fTextureHelpers.Count-1 downto 0 do begin
  fOutput.Insert(HelperPosition,fTextureHelpers[Index]);
 end;
 if fRequiredVersion>0 then begin
  fOutput.Insert(0,'#endif');
  fOutput.Insert(0,'#error This shader requires Metal '+IntToStr(fRequiredVersion div 100)+'.'+IntToStr((fRequiredVersion mod 100) div 10));
  fOutput.Insert(0,'#if __METAL_VERSION__ < '+IntToStr(fRequiredVersion));
 end;
 result:=TGUSLUTF8String(fOutput.Text);

end;

function GUSLWriteMSL(const aProgram:TGUSLProgram):TGUSLUTF8String;
begin
 result:=GUSLWriteMSL(aProgram,nil);
end;

function GUSLWriteMSL(const aProgram:TGUSLProgram;const aIR:TGUSLIRFunction;const aModule:TGUSLIRModule):TGUSLUTF8String;
var Writer:TGUSLMSLWriter;
begin
 Writer:=TGUSLMSLWriter.Create(aProgram);
 try
  Writer.fIR:=aIR;
  Writer.fIRModule:=aModule;
  result:=Writer.Write;
 finally
  FreeAndNil(Writer);
 end;
end;

end.
