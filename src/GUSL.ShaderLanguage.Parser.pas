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

unit GUSL.ShaderLanguage.Parser;
{$i GUSL.inc}

// The parser of the shading language: a source into a TGUSLModule, by recursive descent. At the top of a
// source stand imports, structs, buffers, push constants, specialization constants, shared arrays, constants,
// functions and the kernel in any order:
//
//   import reduce;
//   struct Row { uint offset; float scale; };
//   buffer readonly uint8 weights[];
//   buffer writeonly float result[];
//   push uint rows;
//   spec uint groupSize = 64;
//   shared float partials[groupSize];
//   const float twopi = 6.2831853;
//   T bias<T>(T x, float b = 0.5) { return x / ((1 / b - 2) * (1 - x) + 1); }
//   kernel(groupSize, 1, 1) void main() { ... }
//
// A declaration inside a function begins with a type, auto or const, an expression with anything else; two names
// in a row begin a declaration, a name followed by a parenthesis is a call or a constructor. The operators bind as in
// GLSL: assignments, ?:, ||, &&, |, ^, &, == !=, < <= > >=, << >>, + -, * / %, the unary ones, then calls, members,
// indexes and ++ -- after. The first fault raises EGUSLError with where it stands.

interface

uses SysUtils,
     Classes,
     Math,
     GUSL.Types,
     GUSL.ShaderLanguage.Lexer,
     GUSL.ShaderLanguage.Types,
     GUSL.ShaderLanguage.Syntax;

// aSource of the module aModule ('' for the main source) into a module of aArena
function GUSLParse(const aSource,aModule:TGUSLUTF8String;const aArena:TGUSLArena;const aDiagnostics:TGUSLDiagnostics=nil):TGUSLModule;

// Each specialization parses the function at aFirstToken into its own syntax tree in aArena.
function GUSLParseFunction(const aModule:TGUSLModule;const aFirstToken:TGUSLInt32;const aArena:TGUSLArena):TGUSLFunction;

implementation

uses GUSL.SPIRV.Registry,
     GUSL.ShaderLanguage.Words;

type { TGUSLIntegerConstant }

     TGUSLIntegerConstant=record
      Name:TGUSLUTF8String;
      Base:TGUSLBase;
      Value:TGUSLInt64;
     end;

     TGUSLIntegerConstants=array of TGUSLIntegerConstant;

     // Packing and matrix order can be overridden independently.
     TGUSLMatrixOrder=(Unspecified,RowMajor,ColumnMajor);
     TGUSLBlockDefaults=record
      Packing:TGUSLBlockLayout;
      MatrixOrder:TGUSLMatrixOrder;
      procedure Apply(const aOverrides:TGUSLBlockDefaults);
     end;
     PGUSLBlockDefaults=^TGUSLBlockDefaults;

     { TGUSLParser }

     TGUSLParser=class
      private
       fTokens:TGUSLTokens;
       fIndex:TGUSLInt32;
       fArena:TGUSLArena;
       fStructCount:TGUSLInt32;
       fDiagnostics:TGUSLDiagnostics;
       fGlobalCount:TGUSLInt32;
       fDefaultFeedbackBuffer:TGUSLInt32;
       fUniformDefaults:TGUSLBlockDefaults;
       fStorageDefaults:TGUSLBlockDefaults;
       fParsedModule:TGUSLModule;
       fConstants:TGUSLIntegerConstants;
       fConstantCount:TGUSLInt32;
       fFunctionCount:TGUSLInt32;
       fModule:TGUSLUTF8String;
       function Current:TGUSLToken;
       function PeekKind(const aOffset:TGUSLInt32):TGUSLTokenKind;
       function Accept(const aKind:TGUSLTokenKind):boolean;
       function Expect(const aKind:TGUSLTokenKind;const aWhat:string):TGUSLToken;
       procedure Fail(const aMessage:string); overload;
       procedure Fail(const aPosition:TGUSLPosition;const aMessage:string); overload;
       function Node(const aNode:TGUSLNode;const aPosition:TGUSLPosition):TGUSLNode;
       function ParseModule:TGUSLModule;
       function PositiveLiteral:TGUSLInt32;
       function IntegerValue(const aExpression:TGUSLExpression;out aBase:TGUSLBase;out aValue:TGUSLInt64):boolean;
       procedure RememberConstant(const aName,aType:TGUSLUTF8String;const aValue:TGUSLExpression);
       function IntegerExpression:TGUSLInt64;
       function LayoutNumber(const aWhat:string='layout value'):TGUSLInt32;
       procedure ParseWorkgroupExtent(out aSize:TGUSLInt64;out aName:TGUSLUTF8String);
       procedure TypeQualifiers;
       function ParseInnerLengths(const aAllowInferred:boolean=false):TGUSLInt32DynamicArray;
       function ArrayConstructorAhead(const aName:TGUSLUTF8String):boolean;
       function ParseInterpolation(out aFlat:boolean):TGUSLInterpolations;
       function ParseStruct(const aModule:TGUSLModule;const aBlockVariable:TGUSLVariable=nil):TGUSLStructDeclaration;
       function ParseBufferReference:TGUSLBufferReferenceDeclaration;
       procedure ParseGlobal(const aModule:TGUSLModule;const aKind:TGUSLVariableKind;const aOverrides:PGUSLBlockDefaults=nil);
       procedure ParseParam(const aGlobal:TGUSLGlobalDeclaration);
       procedure ParseLayoutGlobal(const aModule:TGUSLModule);
       procedure ParseKernel(const aModule:TGUSLModule);
       function ParseDeclaration(const aTypeName:TGUSLUTF8String;const aIsConst:boolean;const aPosition:TGUSLPosition;
                                 const aLoopCondition:boolean=false):TGUSLDeclaration;
       function ParseFunction(const aReturnTypeName:TGUSLUTF8String;const aPosition:TGUSLPosition;const aPrototype:boolean=false):TGUSLFunction;
       function ParseSubroutine(const aModule:TGUSLModule):TGUSLFunction;
       function ParseInstruction:TGUSLFunction;
       function ParseSPIRVSpecifier(const aGroup:TGUSLUTF8String):TGUSLSPIRVSpecifier;
       procedure ParseSPIRVDeclaration(const aModule:TGUSLModule);
       function ParseBlock:TGUSLBlock;
       function ParseSwitch:TGUSLSwitch;
       function ParseStatement:TGUSLStatement;
       function ParseScopedStatement:TGUSLStatement;
       function ParseSimpleStatement:TGUSLStatement;
       function StartsLoopDeclaration:boolean;
       procedure ParseLoopCondition(const aLoop:TGUSLFor);
       function ParseInitializer:TGUSLExpression;
       function ParseExpression:TGUSLExpression;
       function ParseAssignment:TGUSLExpression;
       function ParseConditional:TGUSLExpression;
       function ParseBinary(const aLevel:TGUSLInt32):TGUSLExpression;
       function ParseUnary:TGUSLExpression;
       function ParsePostfix:TGUSLExpression;
       function ParsePrimary:TGUSLExpression;
       function ParseCall(const aName:TGUSLUTF8String;const aPosition:TGUSLPosition):TGUSLCall;
       // The function whose type stands at aFirstToken
       function ParseFunctionAt(const aFirstToken:TGUSLInt32):TGUSLFunction;
      public
       constructor Create(const aTokens:TGUSLTokens;const aArena:TGUSLArena;const aModule:TGUSLUTF8String); reintroduce;
       destructor Destroy; override;
       property Module:TGUSLUTF8String read fModule;
     end;

{ TGUSLParser }

constructor TGUSLParser.Create(const aTokens:TGUSLTokens;const aArena:TGUSLArena;const aModule:TGUSLUTF8String);
begin
 inherited Create;
 fTokens:=aTokens;
 fIndex:=0;
 fArena:=aArena;
 fModule:=aModule;
end;

destructor TGUSLParser.Destroy;
begin
 inherited Destroy;
end;

function TGUSLParser.Current:TGUSLToken;
begin
 result:=fTokens[Min(fIndex,length(fTokens)-1)];
end;

function TGUSLParser.PeekKind(const aOffset:TGUSLInt32):TGUSLTokenKind;
begin
 result:=fTokens[Min(fIndex+aOffset,length(fTokens)-1)].Kind;
end;

function TGUSLParser.Accept(const aKind:TGUSLTokenKind):boolean;
begin
 result:=Current.Kind=aKind;
 if result then begin
  inc(fIndex);
 end;
end;

// Consume the required token or report its original source position.
function TGUSLParser.Expect(const aKind:TGUSLTokenKind;const aWhat:string):TGUSLToken;
begin

 result:=Current;

 if result.Kind<>aKind then begin
  if length(aWhat)>0 then begin
   Fail(aWhat+' expected, '+String(GUSLTokenKindText(result.Kind))+' found');
  end else begin
   Fail(String(GUSLTokenKindText(aKind))+' expected, '+String(GUSLTokenKindText(result.Kind))+' found');
  end;
 end;

 inc(fIndex);

end;

procedure TGUSLParser.Fail(const aMessage:string);
begin
 raise EGUSLError.CreateAt(Current.Position,aMessage,fModule);
end;

procedure TGUSLParser.Fail(const aPosition:TGUSLPosition;const aMessage:string);
begin
 raise EGUSLError.CreateAt(aPosition,aMessage,fModule);
end;

function TGUSLParser.Node(const aNode:TGUSLNode;const aPosition:TGUSLPosition):TGUSLNode;
begin
 fArena.Own(aNode);
 aNode.Position:=aPosition;
 aNode.Module:=fModule;
 result:=aNode;
end;

// Collect the imports and top-level declarations of one shader module.
function TGUSLParser.ParseModule:TGUSLModule;
var Token:TGUSLToken;
    Position:TGUSLPosition;
    Declaration:TGUSLDeclaration;
    Function_:TGUSLFunction;
    ImportCount,ConstantCount,ReferenceCount,GlobalIndex:TGUSLInt32;
    TextureType:TGUSLTextureType;
    Family:TGUSLUTF8String;
    Stage:TGUSLStage;
    EarlyTests,PostDepthCoverage,OriginUpperLeft,PixelCenterInteger:boolean;
    Depth,DepthMode:TGUSLFragmentDepth;
    ClipCount,CullCount,MaskWords:TGUSLInt32;
    Interlock,Mode:TGUSLInterlock;
begin

 ImportCount:=0;
 ConstantCount:=0;
 ReferenceCount:=0;
 fStructCount:=0;
 fGlobalCount:=0;
 fFunctionCount:=0;

 result:=TGUSLModule(Node(TGUSLModule.Create,Current.Position));
 fParsedModule:=result;
 result.Name:=fModule;

 while Current.Kind<>TGUSLTokenKind.EndOfFile do begin

  Token:=Current;

  case Token.Kind of
   TGUSLTokenKind.KeywordImport:begin
    inc(fIndex);
    Token:=Expect(TGUSLTokenKind.Identifier,'The name of a module');

    if length(result.Imports)<=ImportCount then begin
     result.ResizeImports((ImportCount*2)+16);
    end;

    result.Imports[ImportCount]:=Token.Text;
    result.ImportPositions[ImportCount]:=Token.Position;
    inc(ImportCount);
    Expect(TGUSLTokenKind.Semicolon,'";" after the import');
   end;
   TGUSLTokenKind.KeywordStruct:begin
    ParseStruct(result);
   end;
   TGUSLTokenKind.KeywordBuffer:begin
    ParseGlobal(result,TGUSLVariableKind.Buffer);
   end;
   TGUSLTokenKind.KeywordPush:begin
    ParseGlobal(result,TGUSLVariableKind.Push);
   end;
   TGUSLTokenKind.KeywordSpec:begin
    ParseGlobal(result,TGUSLVariableKind.Spec);
   end;
   TGUSLTokenKind.KeywordShared:begin
    ParseGlobal(result,TGUSLVariableKind.Shared);
   end;
   TGUSLTokenKind.KeywordKernel:begin
    ParseKernel(result);
   end;
   TGUSLTokenKind.KeywordConst:begin
    Position:=Token.Position;
    inc(fIndex);
    TypeQualifiers;
    Token:=Expect(TGUSLTokenKind.Identifier,'A type');
    Declaration:=ParseDeclaration(Token.Text,true,Position);

    if length(result.Constants)<=ConstantCount then begin
     result.ResizeConstants((ConstantCount*2)+16);
    end;

    result.Constants[ConstantCount]:=Declaration;
    inc(ConstantCount);
   end;
   TGUSLTokenKind.Identifier:begin

    if Token.Text=WordParam then begin
     ParseGlobal(result,TGUSLVariableKind.HostParam);
     continue;
    end else if Token.Text=WordPrecision then begin
     inc(fIndex);
     if ((Current.Text<>WordLowp) and (Current.Text<>WordMediump)) and (Current.Text<>WordHighp) then begin
      Fail('Expected lowp, mediump or highp in a precision declaration');
     end;
     inc(fIndex);
     Token:=Expect(TGUSLTokenKind.Identifier,'A default precision type');
     if ((Token.Text<>'int') and (Token.Text<>'float')) and
        ((Token.Text<>WordAtomicUInt) and not TGUSLTextureType.Parse(Token.Text,Family,TextureType)) then begin
      Fail(Token.Position,'Invalid default precision type');
     end;
     Expect(TGUSLTokenKind.Semicolon,'";" after the precision declaration');
     continue;
    end else if Token.Text=WordInvariant then begin
     inc(fIndex);
     if Current.Text=WordOut then begin
      ParseGlobal(result,TGUSLVariableKind.Output);
      result.Globals[fGlobalCount-1].Variable.InvariantOutput:=true;
     end else begin
      Token:=Expect(TGUSLTokenKind.Identifier,'The name of an output');
      if Token.Text=WordGLPosition then begin
       result.InvariantPosition:=true;
      end else begin
       GlobalIndex:=0;
       while (GlobalIndex<fGlobalCount) and (result.Globals[GlobalIndex].Variable.Name<>Token.Text) do begin
        inc(GlobalIndex);
       end;
       if (GlobalIndex=fGlobalCount) or (result.Globals[GlobalIndex].Variable.Kind<>TGUSLVariableKind.Output) then begin
        Fail(Token.Position,'invariant requires a declared stage output');
       end;
       result.Globals[GlobalIndex].Variable.InvariantOutput:=true;
      end;
      Expect(TGUSLTokenKind.Semicolon,'";" after invariant output');
     end;
     continue;
    end;
    if Token.Text=WordLayout then begin
     ParseLayoutGlobal(result);
     continue;
    end;
    if Token.Text=WordBufferReference then begin
     if length(result.References)<=ReferenceCount then begin
      result.ResizeReferences((ReferenceCount*2)+8);
     end;
     result.References[ReferenceCount]:=ParseBufferReference;
     inc(ReferenceCount);
     continue;
    end;

    // Recognize stage qualifiers only in declarations, so ordinary identifiers remain available.
    if ((Token.Text=WordIn) or (Token.Text=WordOut)) and
       ((PeekKind(1)=TGUSLTokenKind.LeftParenthesis) or (PeekKind(2)=TGUSLTokenKind.Identifier)) then begin
     if Token.Text=WordIn then begin
      ParseGlobal(result,TGUSLVariableKind.Input);
     end else begin
      ParseGlobal(result,TGUSLVariableKind.Output);
     end;
     continue;
    end else if TGUSLTextureType.Parse(Token.Text,Family,TextureType) then begin
     if Family=WordSampler then begin
      ParseGlobal(result,TGUSLVariableKind.SampledImage);
     end else if (Family='texture') or (Family='subpassInput') then begin
      ParseGlobal(result,TGUSLVariableKind.Texture);
     end else begin
      ParseGlobal(result,TGUSLVariableKind.StorageImage);
     end;
     continue;
    end else if Token.Text=WordSampler then begin
     ParseGlobal(result,TGUSLVariableKind.Sampler);
     continue;
    end else if Token.Text=WordUniformValue then begin
     ParseGlobal(result,TGUSLVariableKind.UniformValue);
     continue;
    end else if Token.Text=WordUniform then begin
     ParseGlobal(result,TGUSLVariableKind.UniformBuffer);
     continue;
    end else if (Token.Text='accelerationStructure') and
                ((PeekKind(2)=TGUSLTokenKind.Semicolon) or (PeekKind(1)=TGUSLTokenKind.LeftParenthesis)) then begin
     ParseGlobal(result,TGUSLVariableKind.AccelerationStructure);
     continue;
    end else if ((Token.Text=WordRayPayload) or (Token.Text=WordCallableData)) and (PeekKind(2)=TGUSLTokenKind.Identifier) then begin
     inc(fIndex);
     if (Current.Text<>WordIn) and (Current.Text<>WordOut) then begin
      Fail('Expected in or out');
     end;
     if Token.Text=WordRayPayload then begin
      if Current.Text=WordIn then begin
       ParseGlobal(result,TGUSLVariableKind.RayPayloadIn);
      end else begin
       ParseGlobal(result,TGUSLVariableKind.RayPayloadOut);
      end;
     end else begin
      if Current.Text=WordIn then begin
       ParseGlobal(result,TGUSLVariableKind.CallableIn);
      end else begin
       ParseGlobal(result,TGUSLVariableKind.CallableOut);
      end;
     end;
     continue;
    end else if ((Token.Text=WordHitAttribute) or (Token.Text=WordShaderRecord)) and (PeekKind(2)=TGUSLTokenKind.Identifier) then begin
     if Token.Text=WordHitAttribute then begin
      ParseGlobal(result,TGUSLVariableKind.HitAttribute);
     end else begin
      ParseGlobal(result,TGUSLVariableKind.ShaderRecord);
     end;
     continue;
    end else if (Token.Text=WordPayload) and (PeekKind(2)=TGUSLTokenKind.Identifier) then begin
     ParseGlobal(result,TGUSLVariableKind.Payload);
     continue;
    end else if ((Token.Text='task') or (Token.Text='mesh')) and (PeekKind(1)=TGUSLTokenKind.LeftParenthesis) then begin
     ParseKernel(result);
     continue;
    end;
    if (Token.Text=WordSPIRVType) or (Token.Text=WordSPIRVExecutionMode) or
       (Token.Text=WordSPIRVDecorate) or (Token.Text=WordSPIRVStorageClass) then begin
     ParseSPIRVDeclaration(result);
     continue;
    end;
    if (Token.Text=WordSubroutine) or (Token.Text=WordSPIRVInstruction) then begin
     if Token.Text=WordSPIRVInstruction then begin
      Function_:=ParseInstruction;
     end else begin
      Function_:=ParseSubroutine(result);
     end;
     if length(result.Functions)<=fFunctionCount then begin
      result.ResizeFunctions((fFunctionCount*2)+16);
     end;
     result.Functions[fFunctionCount]:=Function_;
     inc(fFunctionCount);
     continue;
    end;
    TypeQualifiers;
    Token:=Current;
    if (PeekKind(1)=TGUSLTokenKind.Identifier) and
       (PeekKind(2) in [TGUSLTokenKind.Semicolon,TGUSLTokenKind.Comma,TGUSLTokenKind.Assign,TGUSLTokenKind.LeftBracket]) then begin
     inc(fIndex);
     Declaration:=ParseDeclaration(Token.Text,false,Token.Position);
     if length(result.Constants)<=ConstantCount then begin
      result.ResizeConstants((ConstantCount*2)+16);
     end;
     result.Constants[ConstantCount]:=Declaration;
     inc(ConstantCount);
     continue;
    end;
    Stage:=TGUSLStage.Vertex;
    while (Stage<TGUSLStage.Callable) and (Token.Text<>GUSLStageNames[Stage]) do begin
     inc(Stage);
    end;
    if (Token.Text=GUSLStageNames[Stage]) and (PeekKind(1)=TGUSLTokenKind.Identifier) then begin
     if Stage in [TGUSLStage.Mesh,TGUSLStage.Task] then begin
      Fail('Expected a workgroup size');
     end;
     inc(fIndex);
     EarlyTests:=false;
     PostDepthCoverage:=false;
     OriginUpperLeft:=false;
     PixelCenterInteger:=false;
     Depth:=TGUSLFragmentDepth.Default_;
     Interlock:=TGUSLInterlock.None;
     ClipCount:=0;
     CullCount:=0;
     MaskWords:=1;
     while true do begin
      if Stage=TGUSLStage.Fragment then begin
       if Current.Text=WordOriginUpperLeft then begin
        OriginUpperLeft:=true;
        inc(fIndex);
        continue;
       end else if Current.Text=WordPixelCenterInteger then begin
        PixelCenterInteger:=true;
        inc(fIndex);
        continue;
       end;
       for DepthMode:=TGUSLFragmentDepth.Any to high(DepthMode) do begin
        if Current.Text=GUSLFragmentDepthNames[DepthMode] then begin
         if Depth<>TGUSLFragmentDepth.Default_ then begin
          Fail('A fragment shader has one depth mode');
         end;
         Depth:=DepthMode;
         break;
        end;
       end;
       if (Depth<>TGUSLFragmentDepth.Default_) and (Current.Text=GUSLFragmentDepthNames[Depth]) then begin
        inc(fIndex);
        continue;
       end;
       for Mode:=TGUSLInterlock.PixelOrdered to high(Mode) do begin
        if Current.Text=GUSLInterlockNames[Mode] then begin
         if Interlock<>TGUSLInterlock.None then begin
          Fail('A fragment shader has one interlock mode');
         end;
         Interlock:=Mode;
         break;
        end;
       end;
       if (Interlock<>TGUSLInterlock.None) and (Current.Text=GUSLInterlockNames[Interlock]) then begin
        inc(fIndex);
        continue;
       end;
      end;
      if (Stage=TGUSLStage.Fragment) and (Current.Text=WordEarlyFragmentTests) then begin
       inc(fIndex);
       EarlyTests:=true;
      end else if (Stage=TGUSLStage.Fragment) and (Current.Text=WordPostDepthCoverage) then begin
       inc(fIndex);
       PostDepthCoverage:=true;
      end else if (Stage in [TGUSLStage.Vertex,TGUSLStage.Fragment]) and (Current.Text=WordClipDistances) then begin
       inc(fIndex);
       Expect(TGUSLTokenKind.LeftParenthesis,'"(" before the clip distance count');
       ClipCount:=PositiveLiteral;
       if ClipCount>8 then begin
        Fail('The clip distance count must be between one and eight');
       end;
       Expect(TGUSLTokenKind.RightParenthesis,'")" after the clip distance count');
      end else if (Stage in [TGUSLStage.Vertex,TGUSLStage.Fragment]) and (Current.Text=WordCullDistances) then begin
       inc(fIndex);
       Expect(TGUSLTokenKind.LeftParenthesis,'"(" before the cull distance count');
       CullCount:=PositiveLiteral;
       if CullCount>8 then begin
        Fail('The cull distance count must be between one and eight');
       end;
       Expect(TGUSLTokenKind.RightParenthesis,'")" after the cull distance count');
      end else if (Stage=TGUSLStage.Fragment) and (Current.Text=WordSampleMaskWords) then begin
       inc(fIndex);
       Expect(TGUSLTokenKind.LeftParenthesis,'"(" before the sample mask word count');
       MaskWords:=PositiveLiteral;
       if MaskWords>2 then begin
        Fail('A sample mask covers at most 64 samples');
       end;
       Expect(TGUSLTokenKind.RightParenthesis,'")" after the sample mask word count');
      end else begin
       break;
      end;
     end;
     Function_:=ParseFunctionAt(fIndex);
     Function_.EarlyFragmentTests:=EarlyTests or PostDepthCoverage;
     Function_.PostDepthCoverage:=PostDepthCoverage;
     Function_.OriginUpperLeft:=OriginUpperLeft;
     Function_.PixelCenterInteger:=PixelCenterInteger;
     Function_.FragmentDepth:=Depth;
     Function_.Interlock:=Interlock;
     Function_.ClipDistanceCount:=ClipCount;
     Function_.CullDistanceCount:=CullCount;
     Function_.SampleMaskWords:=MaskWords;
     Function_.Stage:=Stage;
    end else begin
     Function_:=ParseFunctionAt(fIndex);
    end;

    if length(result.Functions)<=fFunctionCount then begin
     result.ResizeFunctions((fFunctionCount*2)+16);
    end;

    result.Functions[fFunctionCount]:=Function_;
    inc(fFunctionCount);
   end;
   else begin
    Fail('An import, a struct, a buffer, a push constant, a spec constant, a shared array, a constant, a function or the kernel expected, '+
         String(GUSLTokenKindText(Token.Kind))+' found');
   end;
  end;

 end;

 // Publish the populated declarations and their corresponding source positions.
 result.ResizeImports(ImportCount);
 result.ResizeConstants(ConstantCount);
 result.ResizeStructs(fStructCount);
 result.ResizeReferences(ReferenceCount);
 result.ResizeGlobals(fGlobalCount);
 result.ResizeFunctions(fFunctionCount);

end;

// A global buffer_reference declaration introduces a type name in the module.
function TGUSLParser.ParseBufferReference:TGUSLBufferReferenceDeclaration;
var Token:TGUSLToken;
    Alignment:TGUSLInt32;
begin

 result:=TGUSLBufferReferenceDeclaration(Node(TGUSLBufferReferenceDeclaration.Create,Current.Position));
 inc(fIndex);
 Expect(TGUSLTokenKind.LeftParenthesis,'"(" after buffer_reference');
 if Current.Text<>'align' then begin
  Fail('Expected align in buffer_reference');
 end;
 inc(fIndex);
 Expect(TGUSLTokenKind.Assign,'"=" after align');
 Token:=Current;
 Alignment:=PositiveLiteral;
 if (Alignment and (Alignment-1))<>0 then begin
  Fail(Token.Position,'Buffer reference alignment must be a power of two');
 end;
 Expect(TGUSLTokenKind.RightParenthesis,'")" after alignment');

 result.Description^.Alignment:=Alignment;
 result.Description^.ReadOnly:=Accept(TGUSLTokenKind.KeywordReadOnly);
 result.ElementName:=Expect(TGUSLTokenKind.Identifier,'An element type').Text;
 Token:=Expect(TGUSLTokenKind.Identifier,'A buffer reference type name');
 result.Position:=Token.Position;
 result.Description^.Name:=Token.Text;
 Expect(TGUSLTokenKind.Semicolon,'";" after the buffer reference');

end;

// Subsequent array dimensions follow the outer bound in declaration order.
function TGUSLParser.ParseInnerLengths(const aAllowInferred:boolean):TGUSLInt32DynamicArray;
var Count:TGUSLInt32;
begin
 result:=nil;
 Count:=0;
 while Accept(TGUSLTokenKind.LeftBracket) do begin
  if Count=length(result) then begin
   SetLength(result,(Count*2)+4);
  end;
  if aAllowInferred and (Current.Kind=TGUSLTokenKind.RightBracket) then begin
   result[Count]:=-1;
  end else begin
   result[Count]:=PositiveLiteral;
  end;
  inc(Count);
  Expect(TGUSLTokenKind.RightBracket,'"]" after an array dimension');
 end;
 SetLength(result,Count);
end;

// Only a sequence of array dimensions followed by "(" starts a constructor.
function TGUSLParser.ArrayConstructorAhead(const aName:TGUSLUTF8String):boolean;
var Offset,Depth:TGUSLInt32;
    Declaration:TGUSLFunction;
begin

 // A subscripted subroutine uniform is called with the same token sequence as an array constructor.
 for Declaration in fParsedModule.Functions do begin
  if assigned(Declaration) and ((Declaration.SubroutineKind=TGUSLSubroutineKind.Uniform_) and (Declaration.Name=aName)) then begin
   result:=false;
   exit;
  end;
 end;

 // Bounds may themselves contain subscripts.
 Offset:=0;
 while PeekKind(Offset)=TGUSLTokenKind.LeftBracket do begin
  Depth:=1;
  inc(Offset);
  while Depth>0 do begin
   case PeekKind(Offset) of
    TGUSLTokenKind.LeftBracket:begin
     inc(Depth);
    end;
    TGUSLTokenKind.RightBracket:begin
     dec(Depth);
    end;
    TGUSLTokenKind.EndOfFile,TGUSLTokenKind.Semicolon:begin
     result:=false;
     exit;
    end;
    else begin
    end;
   end;
   inc(Offset);
  end;
 end;

 result:=(Offset>0) and (PeekKind(Offset)=TGUSLTokenKind.LeftParenthesis);

end;

// GUSL executes at the declared type's precision on all three desktop targets.
procedure TGUSLParser.TypeQualifiers;
var Precision,Precise:boolean;
begin

 Precision:=false;
 Precise:=false;

 while Current.Kind=TGUSLTokenKind.Identifier do begin
  if Current.Text=WordPrecise then begin
   if Precise then begin
    Fail('Repeated precise qualifier');
   end;
   Precise:=true;
   fParsedModule.Precise:=true;
  end else if ((Current.Text=WordLowp) or (Current.Text=WordMediump)) or (Current.Text=WordHighp) then begin
   if Precision then begin
    Fail('Repeated precision qualifier');
   end;
   Precision:=true;
  end else begin
   break;
  end;
  inc(fIndex);
 end;
end;

// Array dimensions and switch labels are needed before the checker builds the module types.
function TGUSLParser.IntegerValue(const aExpression:TGUSLExpression;out aBase:TGUSLBase;out aValue:TGUSLInt64):boolean;
var Index:TGUSLInt32;
    Left,Right:TGUSLInt64;
    RightBase:TGUSLBase;
    Binary:TGUSLBinary;
    Call:TGUSLCall;
begin

 result:=false;
 aBase:=TGUSLBase.Void;
 aValue:=0;

 // Literals and names supply the leaves of a constant expression.
 if aExpression is TGUSLLiteral then begin
  case TGUSLLiteral(aExpression).Kind of
   TGUSLLiteralKind.Int:begin
    aBase:=TGUSLBase.Int;
   end;
   TGUSLLiteralKind.UInt:begin
    aBase:=TGUSLBase.UInt;
   end;
   TGUSLLiteralKind.Bool:begin
    aBase:=TGUSLBase.Bool;
    aValue:=ord(TGUSLLiteral(aExpression).BoolValue);
    result:=true;
    exit;
   end;
   else begin
    exit;
   end;
  end;
  aValue:=TGUSLLiteral(aExpression).IntValue;
 end else if aExpression is TGUSLNameExpression then begin
  for Index:=fConstantCount-1 downto 0 do begin
   if fConstants[Index].Name=TGUSLNameExpression(aExpression).Name then begin
    aBase:=fConstants[Index].Base;
    aValue:=fConstants[Index].Value;
    result:=aBase<>TGUSLBase.Void;
    exit;
   end;
  end;
  exit;
 end else if aExpression is TGUSLUnary then begin
  if not IntegerValue(TGUSLUnary(aExpression).Operand,aBase,aValue) then begin
   exit;
  end;
  case TGUSLUnary(aExpression).Operator_ of
   TGUSLUnaryOperator.Negate:begin
    aValue:=-aValue;
   end;
   TGUSLUnaryOperator.BitNot:begin
    aValue:=not aValue;
   end;
   TGUSLUnaryOperator.Invert:begin
    if aBase<>TGUSLBase.Bool then begin
     exit;
    end;
    aValue:=ord(aValue=0);
   end;
   TGUSLUnaryOperator.Plus:begin
   end;
   else begin
    exit;
   end;
  end;
 end else if aExpression is TGUSLBinary then begin

  // Shifts retain the type of the left operand. Other integer pairs share a signedness.
  Binary:=TGUSLBinary(aExpression);
  if (not IntegerValue(Binary.Left,aBase,Left)) or not IntegerValue(Binary.Right,RightBase,Right) then begin
   exit;
  end;
  if ((aBase=TGUSLBase.Bool) or (RightBase=TGUSLBase.Bool)) and
     ((aBase<>RightBase) or not (Binary.Operator_ in [TGUSLBinaryOperator.Equal,TGUSLBinaryOperator.NotEqual,
                                                      TGUSLBinaryOperator.LogicalAnd..TGUSLBinaryOperator.LogicalXor])) then begin
   exit;
  end;
  if (RightBase=TGUSLBase.UInt) and not (Binary.Operator_ in [TGUSLBinaryOperator.ShiftLeft,TGUSLBinaryOperator.ShiftRight]) then begin
   aBase:=TGUSLBase.UInt;
  end;
  if aBase=TGUSLBase.UInt then begin
   Left:=TGUSLUInt32(Left);
   Right:=TGUSLUInt32(Right);
  end;

  case Binary.Operator_ of
   TGUSLBinaryOperator.Add:begin
    aValue:=Left+Right;
   end;
   TGUSLBinaryOperator.Subtract:begin
    aValue:=Left-Right;
   end;
   TGUSLBinaryOperator.Multiply:begin
    aValue:=TGUSLUInt32(TGUSLUInt64(TGUSLUInt32(Left))*TGUSLUInt32(Right));
   end;
   TGUSLBinaryOperator.Divide:begin
    if Right<>0 then begin
     aValue:=Left div Right;
    end;
   end;
   TGUSLBinaryOperator.Modulo:begin
    if Right<>0 then begin
     aValue:=Left mod Right;
    end;
   end;

   // Bit operations preserve the left operand's width.
   TGUSLBinaryOperator.BitAnd:begin
    aValue:=Left and Right;
   end;
   TGUSLBinaryOperator.BitOr:begin
    aValue:=Left or Right;
   end;
   TGUSLBinaryOperator.BitXor:begin
    aValue:=Left xor Right;
   end;
   TGUSLBinaryOperator.ShiftLeft:begin
    aValue:=TGUSLUInt32(Left) shl (Right and 31);
   end;
   TGUSLBinaryOperator.ShiftRight:begin
    if aBase=TGUSLBase.UInt then begin
     aValue:=TGUSLUInt32(Left) shr (Right and 31);
    end else begin
     aValue:=TGUSLInt32(TGUSLUInt32(Left) shr (Right and 31));
     if (Left<0) and ((Right and 31)<>0) then begin
      aValue:=aValue or (TGUSLInt64(-1) shl (32-(Right and 31)));
     end;
    end;
   end;

   // Comparisons and Boolean operators yield zero or one.
   TGUSLBinaryOperator.Equal:begin
    aValue:=ord(Left=Right);
   end;
   TGUSLBinaryOperator.NotEqual:begin
    aValue:=ord(Left<>Right);
   end;
   TGUSLBinaryOperator.Less:begin
    aValue:=ord(Left<Right);
   end;
   TGUSLBinaryOperator.LessEqual:begin
    aValue:=ord(Left<=Right);
   end;
   TGUSLBinaryOperator.Greater:begin
    aValue:=ord(Left>Right);
   end;
   TGUSLBinaryOperator.GreaterEqual:begin
    aValue:=ord(Left>=Right);
   end;
   TGUSLBinaryOperator.LogicalAnd:begin
    aValue:=ord((Left<>0) and (Right<>0));
   end;
   TGUSLBinaryOperator.LogicalOr:begin
    aValue:=ord((Left<>0) or (Right<>0));
   end;
   TGUSLBinaryOperator.LogicalXor:begin
    aValue:=ord((Left<>0) xor (Right<>0));
   end;
   else begin
    exit;
   end;
  end;
  if Binary.Operator_ in [TGUSLBinaryOperator.Equal..TGUSLBinaryOperator.LogicalXor] then begin
   aBase:=TGUSLBase.Bool;
  end;
 end else if aExpression is TGUSLConditional then begin
  if (not IntegerValue(TGUSLConditional(aExpression).Condition,RightBase,Left)) or (RightBase<>TGUSLBase.Bool) then begin
   exit;
  end;
  if Left<>0 then begin
   result:=IntegerValue(TGUSLConditional(aExpression).IfTrue,aBase,aValue);
  end else begin
   result:=IntegerValue(TGUSLConditional(aExpression).IfFalse,aBase,aValue);
  end;
  exit;
 end else if aExpression is TGUSLConvert then begin
  result:=IntegerValue(TGUSLConvert(aExpression).Value,aBase,aValue);
  exit;
 end else if aExpression is TGUSLCall then begin
  Call:=TGUSLCall(aExpression);
  if (length(Call.Arguments)<>1) or not IntegerValue(Call.Arguments[0],RightBase,aValue) then begin
   exit;
  end;
  if Call.Name='int' then begin
   aBase:=TGUSLBase.Int;
  end else if Call.Name='uint' then begin
   aBase:=TGUSLBase.UInt;
  end else if Call.Name='bool' then begin
   aBase:=TGUSLBase.Bool;
   aValue:=ord(aValue<>0);
  end else begin
   exit;
  end;
 end else begin
  exit;
 end;

 // Constant arithmetic wraps to the shader's integer width.
 if aBase=TGUSLBase.Int then begin
  aValue:=TGUSLInt32(aValue);
 end else if aBase=TGUSLBase.UInt then begin
  aValue:=TGUSLUInt32(aValue);
 end;
 result:=true;

end;

// Shadowing declarations follow the same lexical order in the parser and checker.
procedure TGUSLParser.RememberConstant(const aName,aType:TGUSLUTF8String;const aValue:TGUSLExpression);
var Binding:TGUSLIntegerConstant;
begin

 Binding.Name:=aName;
 Binding.Base:=TGUSLBase.Void;
 Binding.Value:=0;

 // A nonconstant declaration still hides a constant of the same name.
 if assigned(aValue) and (((aType='int') or (aType='uint')) or ((aType='bool') or (aType='auto'))) then begin
  if not IntegerValue(aValue,Binding.Base,Binding.Value) then begin
   Binding.Base:=TGUSLBase.Void;
  end else if aType='uint' then begin
   Binding.Base:=TGUSLBase.UInt;
   Binding.Value:=TGUSLUInt32(Binding.Value);
  end;
 end;

 if fConstantCount=length(fConstants) then begin
  SetLength(fConstants,(fConstantCount*2)+16);
 end;
 fConstants[fConstantCount]:=Binding;
 inc(fConstantCount);

end;

// An integer constant is evaluated before the containing declaration is built.
function TGUSLParser.IntegerExpression:TGUSLInt64;
var Value:TGUSLExpression;
    Base:TGUSLBase;
begin
 Value:=ParseConditional;
 if (not IntegerValue(Value,Base,result)) or not (Base in [TGUSLBase.Int,TGUSLBase.UInt]) then begin
  Fail(Value.Position,'An integer constant expression is required');
 end;
end;

// Layout indices and byte offsets share the nonnegative signed 32-bit range.
function TGUSLParser.LayoutNumber(const aWhat:string):TGUSLInt32;
var Position:TGUSLPosition;
    Value:TGUSLInt64;
begin
 Position:=Current.Position;
 Value:=IntegerExpression;
 if (Value<0) or (Value>high(TGUSLInt32)) then begin
  Fail(Position,'A nonnegative 32-bit '+aWhat+' is required');
 end;
 result:=TGUSLInt32(Value);
end;

function TGUSLParser.PositiveLiteral:TGUSLInt32;
var Value:TGUSLInt64;
    Position:TGUSLPosition;
begin
 Position:=Current.Position;
 Value:=IntegerExpression;
 if (Value<=0) or (Value>high(TGUSLInt32)) then begin
  Fail(Position,'A positive 32-bit integer constant is required');
 end;
 result:=TGUSLInt32(Value);
end;

// A workgroup dimension has either a fixed extent or a specialization name.
procedure TGUSLParser.ParseWorkgroupExtent(out aSize:TGUSLInt64;out aName:TGUSLUTF8String);
var Value:TGUSLExpression;
    Base:TGUSLBase;
    Size:TGUSLInt64;
begin
 Value:=ParseConditional;
 aName:='';
 aSize:=0;
 if (IntegerValue(Value,Base,Size) and (Base in [TGUSLBase.Int,TGUSLBase.UInt])) and
    ((Size>0) and (Size<=high(TGUSLInt32))) then begin
  aSize:=TGUSLInt32(Size);
 end else if Value is TGUSLNameExpression then begin
  aName:=TGUSLNameExpression(Value).Name;
 end else begin
  Fail(Value.Position,'A positive integer or a specialization constant is required');
 end;
end;

// A varying may select one interpolation mode and one sampling location.
function TGUSLParser.ParseInterpolation(out aFlat:boolean):TGUSLInterpolations;
var Mode,Sampling:boolean;
begin

 aFlat:=false;
 Mode:=false;
 Sampling:=false;
 result:=[];

 while (Current.Kind=TGUSLTokenKind.Identifier) and (PeekKind(2)=TGUSLTokenKind.Identifier) do begin
  if ((Current.Text=WordFlat) or (Current.Text=WordSmooth)) or (Current.Text=WordNoPerspective) then begin
   if Mode then begin
    Fail('Only one interpolation mode may be specified');
   end;
   Mode:=true;
   aFlat:=Current.Text=WordFlat;
   if Current.Text=WordNoPerspective then begin
    Include(result,TGUSLInterpolation.NoPerspective);
   end;
  end else if (Current.Text=WordSample) or (Current.Text=WordCentroid) then begin
   if Sampling then begin
    Fail('Only one interpolation sampling location may be specified');
   end;
   Sampling:=true;
   if Current.Text=WordSample then begin
    Include(result,TGUSLInterpolation.Sample);
   end else begin
    Include(result,TGUSLInterpolation.Centroid);
   end;
  end else begin
   break;
  end;
  inc(fIndex);
 end;

 if aFlat and Sampling then begin
  Fail('Flat interpolation has no sampling location');
 end;

end;

// struct Row { uint offset; float scale, bias; };  the semicolon after the brace may be left out
function TGUSLParser.ParseStruct(const aModule:TGUSLModule;const aBlockVariable:TGUSLVariable):TGUSLStructDeclaration;
var Token,TypeToken:TGUSLToken;
    Struct:TGUSLStructDeclaration;
    Count:TGUSLInt32;
    Flat:boolean;
    Interpolation:TGUSLInterpolations;
    Layout:TGUSLMemberLayout;

 // Member offsets are in bytes. An alignment changes the starting offset only.
 function ParseMemberLayout:TGUSLMemberLayout;
 var Key:TGUSLToken;
 begin

  result:=default(TGUSLMemberLayout);
  result.Offset:=-1;

  while Current.Text=WordLayout do begin
   if not assigned(aBlockVariable) then begin
    Fail('Member layout qualifiers require a uniform or storage block');
   end;
   inc(fIndex);
   Expect(TGUSLTokenKind.LeftParenthesis,'"(" after layout');

   repeat
    Key:=Expect(TGUSLTokenKind.Identifier,'A block member qualifier');
    if Key.Text='offset' then begin
     Expect(TGUSLTokenKind.Assign,'"=" after offset');
     result.Offset:=LayoutNumber('member offset');
    end else if Key.Text='align' then begin
     Expect(TGUSLTokenKind.Assign,'"=" after align');
     result.Alignment:=LayoutNumber('member alignment');
     if (result.Alignment=0) or ((result.Alignment and (result.Alignment-1))<>0) then begin
      Fail(Key.Position,'Member alignment must be a positive power of two');
     end;
    end else if (Key.Text=WordColumnMajor) or (Key.Text=WordRowMajor) then begin
     result.MatrixOrderSpecified:=true;
     result.ColumnMajor:=Key.Text=WordColumnMajor;
    end else begin
     Fail(Key.Position,'Unknown block member qualifier "'+string(Key.Text)+'"');
    end;
   until not Accept(TGUSLTokenKind.Comma);

   Expect(TGUSLTokenKind.RightParenthesis,'")" after the member qualifiers');
  end;

 end;

begin

 if assigned(aBlockVariable) then begin
  Token:=Current;
 end else begin
  Expect(TGUSLTokenKind.KeywordStruct,'"struct"');
  Token:=Expect(TGUSLTokenKind.Identifier,'The name of the struct');
 end;
 Struct:=TGUSLStructDeclaration(Node(TGUSLStructDeclaration.Create,Token.Position));
 Struct.BlockVariable:=aBlockVariable;
 Struct.InterfaceBlock:=assigned(aBlockVariable);
 if not Struct.InterfaceBlock then begin
  Struct.Name:=Token.Text;
 end;
 Struct.Struct:=nil;
 Expect(TGUSLTokenKind.LeftBrace,'"{" after the name of the struct');

 // The members: a type, then names apart by commas, and a semicolon
 Count:=0;

 while not Accept(TGUSLTokenKind.RightBrace) do begin

  Layout:=ParseMemberLayout;
  Interpolation:=ParseInterpolation(Flat);
  TypeQualifiers;
  TypeToken:=Expect(TGUSLTokenKind.Identifier,'The type of a member');

  repeat

   Token:=Expect(TGUSLTokenKind.Identifier,'The name of a member');

   if length(Struct.MemberNames)<=Count then begin
    Struct.ResizeMembers((Count*2)+8);
   end;

   Struct.MemberTypeNames[Count]:=TypeToken.Text;
   Struct.MemberNames[Count]:=Token.Text;
   Struct.MemberPositions[Count]:=Token.Position;
   Struct.MemberFlat[Count]:=Flat;
   Struct.MemberInterpolation[Count]:=Interpolation;
   Struct.MemberLayouts[Count]:=Layout;
   if Accept(TGUSLTokenKind.LeftBracket) then begin
    if Struct.InterfaceBlock and (Current.Kind=TGUSLTokenKind.RightBracket) then begin
     Struct.MemberLengths[Count]:=-1;
    end else begin
     Struct.MemberLengths[Count]:=PositiveLiteral;
    end;
    Expect(TGUSLTokenKind.RightBracket,'"]" after the array length');
    Struct.MemberInnerLengths[Count]:=ParseInnerLengths;
   end;
   inc(Count);

  until not Accept(TGUSLTokenKind.Comma);
  Expect(TGUSLTokenKind.Semicolon,'";" after a member');

 end;

 Struct.ResizeMembers(Count);
 if not Struct.InterfaceBlock then begin
  Accept(TGUSLTokenKind.Semicolon);
 end;

 if length(aModule.Structs)<=fStructCount then begin
  aModule.ResizeStructs((fStructCount*2)+16);
 end;

 aModule.Structs[fStructCount]:=Struct;
 inc(fStructCount);
 result:=Struct;

end;

procedure TGUSLBlockDefaults.Apply(const aOverrides:TGUSLBlockDefaults);
begin
 if aOverrides.Packing<>TGUSLBlockLayout.Default_ then begin
  Packing:=aOverrides.Packing;
 end;
 if aOverrides.MatrixOrder<>TGUSLMatrixOrder.Unspecified then begin
  MatrixOrder:=aOverrides.MatrixOrder;
 end;
end;

// Named layout qualifiers for resource blocks, stage interfaces, transform feedback and atomic counters.
procedure TGUSLParser.ParseLayoutGlobal(const aModule:TGUSLModule);
var Key,Token:TGUSLToken;
    Binding,Offset,Location,Component,LayoutIndex,FeedbackBuffer,FeedbackOffset,FeedbackStride:TGUSLInt32;
    ShaderFunction:TGUSLFunction;
    Variable:TGUSLVariable;
    Kind:TGUSLVariableKind;
    Overrides:TGUSLBlockDefaults;
    Packing:TGUSLBlockLayout;
    HasFeedback,HasBlockLayout:boolean;

 procedure Number(var aNumber:TGUSLInt32);
 begin
  if aNumber>=0 then begin
   Fail(Key.Position,'Duplicate layout qualifier "'+string(Key.Text)+'"');
  end;
  aNumber:=LayoutNumber;
 end;

 // Counter declarations and standalone defaults have no ordinary GUSL value type.
 function NewVariable(const aKind:TGUSLVariableKind):TGUSLVariable;
 var Declaration:TGUSLGlobalDeclaration;
 begin
  Declaration:=TGUSLGlobalDeclaration(Node(TGUSLGlobalDeclaration.Create,Current.Position));
  result:=TGUSLVariable(Node(TGUSLVariable.Create,Current.Position));
  result.Kind:=aKind;
  result.DescriptorBinding:=-1;
  Declaration.Variable:=result;
  if fGlobalCount=length(aModule.Globals) then begin
   aModule.ResizeGlobals((fGlobalCount*2)+16);
  end;
  aModule.Globals[fGlobalCount]:=Declaration;
  inc(fGlobalCount);
 end;

begin

 // Layout changes take effect after a complete declaration.
 Overrides:=default(TGUSLBlockDefaults);
 Binding:=-1;
 Offset:=-1;
 Location:=-1;
 Component:=-1;
 LayoutIndex:=-1;
 FeedbackBuffer:=-1;
 FeedbackOffset:=-1;
 FeedbackStride:=-1;
 repeat
  inc(fIndex);
  Expect(TGUSLTokenKind.LeftParenthesis,'"(" after layout');
  repeat
   Key:=Current;
   if not Accept(TGUSLTokenKind.KeywordShared) then begin
    Expect(TGUSLTokenKind.Identifier,'A layout qualifier');
   end;
   if Key.Text=WordRowMajor then begin
    Overrides.MatrixOrder:=TGUSLMatrixOrder.RowMajor;
   end else if Key.Text=WordColumnMajor then begin
    Overrides.MatrixOrder:=TGUSLMatrixOrder.ColumnMajor;
   end else if Accept(TGUSLTokenKind.Assign) then begin
    if Key.Text='binding' then begin
     Number(Binding);
    end else if Key.Text='offset' then begin
     Number(Offset);
    end else if Key.Text='location' then begin
     Number(Location);
    end else if Key.Text='index' then begin
     Number(LayoutIndex);
    end else if Key.Text='component' then begin
     Number(Component);
    end else if Key.Text='xfb_buffer' then begin
     Number(FeedbackBuffer);
    end else if Key.Text='xfb_offset' then begin
     Number(FeedbackOffset);
    end else if Key.Text='xfb_stride' then begin
     Number(FeedbackStride);
    end else begin
     Fail(Key.Position,'Unknown layout qualifier "'+string(Key.Text)+'"');
    end;
   end else begin
    Packing:=TGUSLBlockLayout.STD140;
    while (Packing<high(Packing)) and (Key.Text<>GUSLBlockLayoutNames[Packing]) do begin
     inc(Packing);
    end;
    if Key.Text<>GUSLBlockLayoutNames[Packing] then begin
     Fail(Key.Position,'Unknown block layout "'+string(Key.Text)+'"');
    end;
    Overrides.Packing:=Packing;
   end;
  until not Accept(TGUSLTokenKind.Comma);
  Expect(TGUSLTokenKind.RightParenthesis,'")" after layout qualifiers');
 until Current.Text<>WordLayout;

 HasFeedback:=((FeedbackBuffer>=0) or (FeedbackOffset>=0)) or (FeedbackStride>=0);
 HasBlockLayout:=(Overrides.MatrixOrder<>TGUSLMatrixOrder.Unspecified) or (Overrides.Packing<>TGUSLBlockLayout.Default_);
 if HasBlockLayout or (Current.Kind=TGUSLTokenKind.KeywordBuffer) or
    (((Current.Text=WordUniform) and (Binding>=0)) and (fTokens[fIndex+1].Text<>WordAtomicUInt)) then begin
  if Current.Kind=TGUSLTokenKind.KeywordBuffer then begin
   Kind:=TGUSLVariableKind.Buffer;
  end else begin
   if Current.Text<>WordUniform then begin
    Fail('Block layouts apply to uniform or buffer declarations');
   end;
   Kind:=TGUSLVariableKind.UniformBuffer;
  end;
  if (((Location>=0) or (Offset>=0)) or ((Component>=0) or (LayoutIndex>=0))) or HasFeedback then begin
   Fail('Invalid layout qualifier on a resource block');
  end;
  if PeekKind(1)=TGUSLTokenKind.Semicolon then begin
   if Binding>=0 then begin
    Fail('A default block layout cannot specify a binding');
   end;
   if Kind=TGUSLVariableKind.Buffer then begin
    fStorageDefaults.Apply(Overrides);
   end else begin
    fUniformDefaults.Apply(Overrides);
   end;
   inc(fIndex,2);
  end else begin
   ParseGlobal(aModule,Kind,@Overrides);
   Variable:=aModule.Globals[fGlobalCount-1].Variable;
   if Binding>=0 then begin
    if Variable.DescriptorBinding>=0 then begin
     Fail(Variable.Position,'Duplicate descriptor binding');
    end;
    Variable.DescriptorBinding:=Binding;
   end;
  end;
  exit;
 end;
 if Current.Text=WordSubroutine then begin
  ShaderFunction:=ParseSubroutine(aModule);
  if ((Binding>=0) or (Offset>=0)) or ((Component>=0) or HasFeedback) then begin
   Fail(Key.Position,'Invalid subroutine layout');
  end;
  if (ShaderFunction.SubroutineKind=TGUSLSubroutineKind.Uniform_) and ((Location>=0) and (LayoutIndex<0)) then begin
   ShaderFunction.SubroutineLocation:=Location;
  end else if (ShaderFunction.SubroutineKind=TGUSLSubroutineKind.Implementation_) and ((LayoutIndex>=0) and (Location<0)) then begin
   ShaderFunction.SubroutineLocation:=LayoutIndex;
  end else begin
   Fail(Key.Position,'Subroutine uniforms take location and implementations take index');
  end;
  if length(aModule.Functions)<=fFunctionCount then begin
   aModule.ResizeFunctions((fFunctionCount*2)+16);
  end;
  aModule.Functions[fFunctionCount]:=ShaderFunction;
  inc(fFunctionCount);
  exit;
 end;

 // Each counter in a comma-separated declaration advances the binding's byte offset.
 if Current.Text=WordUniform then begin
  if (Component>=0) or (LayoutIndex>=0) then begin
   Fail(Key.Position,'Component and index cannot qualify a default-block uniform');
  end;
  if Location>=0 then begin
  if ((Binding>=0) or (Offset>=0)) or HasFeedback then begin
    Fail('A default-block uniform takes a location');
   end;
   ParseGlobal(aModule,TGUSLVariableKind.UniformValue);
   aModule.Globals[fGlobalCount-1].Variable.Location:=Location;
   exit;
  end;
  inc(fIndex);
  Token:=Expect(TGUSLTokenKind.Identifier,WordAtomicUInt);
  if ((Token.Text<>WordAtomicUInt) or (Binding<0)) or ((Location>=0) or HasFeedback) then begin
   Fail(Token.Position,'An atomic_uint requires a binding and an optional offset');
  end;
  repeat
   Variable:=NewVariable(TGUSLVariableKind.AtomicCounter);
   Variable.BufferIndex:=Binding;
   Variable.CounterOffset:=Offset;
   if Current.Kind<>TGUSLTokenKind.Semicolon then begin
    Token:=Expect(TGUSLTokenKind.Identifier,'An atomic counter name');
    Variable.Name:=Token.Text;
    if Accept(TGUSLTokenKind.LeftBracket) then begin
     Variable.DescriptorLength:=PositiveLiteral;
     Expect(TGUSLTokenKind.RightBracket,'"]" after the atomic counter array length');
    end;
   end;
   Offset:=-1;
   if not Accept(TGUSLTokenKind.Comma) then begin
    break;
   end;
   if Current.Kind<>TGUSLTokenKind.Identifier then begin
    Fail('An atomic counter name must follow ","');
   end;
  until false;
  Expect(TGUSLTokenKind.Semicolon,'";" after an atomic counter declaration');
  exit;
 end;

 // Standalone output declarations change the default buffer for subsequent captures.
 if ((Binding>=0) or (Offset>=0)) or ((Current.Text<>WordIn) and (Current.Text<>WordOut)) then begin
  Fail('Interface layouts apply to in or out declarations');
 end;
 if Current.Text=WordIn then begin
  Kind:=TGUSLVariableKind.Input;
 end else begin
  Kind:=TGUSLVariableKind.Output;
 end;
 if HasFeedback and (Kind<>TGUSLVariableKind.Output) then begin
  Fail('Transform feedback qualifiers require an output');
 end;
 if PeekKind(1)=TGUSLTokenKind.Semicolon then begin
  if (((not HasFeedback) or (Location>=0)) or (FeedbackOffset>=0)) or ((Component>=0) or (LayoutIndex>=0)) then begin
   Fail('A standalone output layout accepts xfb_buffer and xfb_stride');
  end;
  Variable:=NewVariable(Kind);
  if FeedbackBuffer>=0 then begin
   fDefaultFeedbackBuffer:=FeedbackBuffer;
  end;
  inc(fIndex,2);
 end else begin
  ParseGlobal(aModule,Kind);
  Variable:=aModule.Globals[fGlobalCount-1].Variable;
  Variable.LocationComponent:=Component;
  Variable.ColorIndex:=LayoutIndex;
  if Location>=0 then begin
   if Variable.Location>=0 then begin
    Fail(Variable.Position,'Duplicate interface location');
   end;
   Variable.Location:=Location;
  end;
 end;
 if HasFeedback then begin
  if FeedbackBuffer<0 then begin
   FeedbackBuffer:=fDefaultFeedbackBuffer;
  end;
  Variable.FeedbackBuffer:=FeedbackBuffer;
  Variable.FeedbackOffset:=FeedbackOffset;
  Variable.FeedbackStride:=FeedbackStride;
 end;

end;

// Defaults are shader expressions. Range endpoints are signed numeric literals.
procedure TGUSLParser.ParseParam(const aGlobal:TGUSLGlobalDeclaration);
var Info:TGUSLParamInfo;

 function Bound:TGUSLDouble;
 var Token:TGUSLToken;
     Negative:boolean;
 begin
  Negative:=Accept(TGUSLTokenKind.Minus);
  if not Negative then begin
   Accept(TGUSLTokenKind.Plus);
  end;
  Token:=Current;
  if not (Token.Kind in [TGUSLTokenKind.IntLiteral,TGUSLTokenKind.UIntLiteral,TGUSLTokenKind.FloatLiteral,TGUSLTokenKind.DoubleLiteral]) then begin
   Fail(Token.Position,'Expected a numeric parameter range endpoint');
  end;
  inc(fIndex);
  result:=Token.FloatValue;
  if Negative then begin
   result:=-result;
  end;
 end;

begin
 Info:=aGlobal.ParamInfo;
 Info.Minimum:=0.0;
 Info.Maximum:=1.0;
 Info.HasDefault:=Accept(TGUSLTokenKind.Assign);
 if Info.HasDefault then begin
  aGlobal.Default:=ParseConditional;
 end;
 Info.HasRange:=Current.Text=WordIn;
 if Info.HasRange then begin
  inc(fIndex);
  Info.Minimum:=Bound;
  Expect(TGUSLTokenKind.DotDot,'".." between the parameter range endpoints');
  Info.Maximum:=Bound;
 end;
 aGlobal.ParamInfo:=Info;
end;

// Read a storage or interface declaration following its leading qualifier.
procedure TGUSLParser.ParseGlobal(const aModule:TGUSLModule;const aKind:TGUSLVariableKind;const aOverrides:PGUSLBlockDefaults);
var Token,TypeToken:TGUSLToken;
    Block:TGUSLStructDeclaration;
    Defaults:TGUSLBlockDefaults;
    Extent:TGUSLKernelSize;
    Global:TGUSLGlobalDeclaration;
    Dimension,Count:TGUSLInt32;
    Variable:TGUSLVariable;
    ImageFormat:TGUSLImageFormat;
    Flat:boolean;
    TextureType:TGUSLTextureType;
    Family:TGUSLUTF8String;
    Layout:TGUSLBlockLayout;
    ExplicitBlock:boolean;
    ValueType:TGUSLType;
    Qualifier:TGUSLMemoryQualifier;
    ParamInfo:TGUSLParamInfo;

begin

 Token:=Current;
 inc(fIndex);
 Global:=TGUSLGlobalDeclaration(Node(TGUSLGlobalDeclaration.Create,Token.Position));
 if (aKind=TGUSLVariableKind.HostParam) and (Current.Text=WordColor) then begin
  inc(fIndex);
  ParamInfo:=Global.ParamInfo;
  ParamInfo.Color:=true;
  Global.ParamInfo:=ParamInfo;
 end;
 Global.Default:=nil;
 Global.LengthValue:=0;
 Global.LengthName:='';
 Global.LengthPosition:=Token.Position;

 // A variable of its kind; a buffer may be read only or written only
 Variable:=TGUSLVariable(Node(TGUSLVariable.Create,Token.Position));
 Variable.Kind:=aKind;
 if aKind in [TGUSLVariableKind.SampledImage,TGUSLVariableKind.Texture,TGUSLVariableKind.StorageImage] then begin
  TGUSLTextureType.Parse(Token.Text,Family,TextureType);
  Variable.TextureType:=TextureType;
 end;
 Variable.ReadOnly:=aKind in [TGUSLVariableKind.Push,TGUSLVariableKind.Spec,TGUSLVariableKind.Input,TGUSLVariableKind.HostParam];
 Variable.WriteOnly:=false;
 Variable.IsArray:=aKind in [TGUSLVariableKind.Buffer,TGUSLVariableKind.Shared];
 Variable.ArrayLength:=0;
 Variable.ArraySpec:=nil;
 Variable.Number:=-1;
 Variable.Slot:=-1;
 Variable.SpecInt:=0;
 Variable.SpecFloat:=0.0;
 Variable.DescriptorSet:=0;
 Variable.DescriptorBinding:=-1;
 ExplicitBlock:=assigned(aOverrides);

 // A descriptor may specify its logical set and binding before the rest of the declaration.
 if (aKind in [TGUSLVariableKind.Buffer,TGUSLVariableKind.AccelerationStructure,TGUSLVariableKind.SampledImage,
               TGUSLVariableKind.Texture,TGUSLVariableKind.Sampler,TGUSLVariableKind.StorageImage,TGUSLVariableKind.UniformBuffer]) and
    Accept(TGUSLTokenKind.LeftParenthesis) then begin
  ExplicitBlock:=true;
  Variable.DescriptorSet:=LayoutNumber('descriptor number');
  Expect(TGUSLTokenKind.Comma,'"," between the descriptor set and binding');
  Variable.DescriptorBinding:=LayoutNumber('descriptor number');
  if Variable.TextureType.IsAttachment and Accept(TGUSLTokenKind.Comma) then begin
   Variable.InputAttachmentIndex:=LayoutNumber('input attachment index');
  end;
  Expect(TGUSLTokenKind.RightParenthesis,'")" after the descriptor binding');
 end;

 if aKind in [TGUSLVariableKind.Buffer,TGUSLVariableKind.StorageImage] then begin
  while true do begin
   if Accept(TGUSLTokenKind.KeywordReadOnly) then begin
    if Variable.ReadOnly or Variable.WriteOnly then begin
     Fail('Conflicting or repeated resource access qualifier');
    end;
    Variable.ReadOnly:=true;
   end else if Accept(TGUSLTokenKind.KeywordWriteOnly) then begin
    if Variable.ReadOnly or Variable.WriteOnly then begin
     Fail('Conflicting or repeated resource access qualifier');
    end;
    Variable.WriteOnly:=true;
   end else begin
    for Qualifier:=low(Qualifier) to high(Qualifier) do begin
     if Current.Text=GUSLMemoryQualifierNames[Qualifier] then begin
      break;
     end;
    end;
    if Current.Text<>GUSLMemoryQualifierNames[Qualifier] then begin
     break;
    end;
    if Qualifier in Variable.MemoryQualifiers then begin
     Fail('Repeated resource memory qualifier');
    end;
    Variable.MemoryQualifiers:=Variable.MemoryQualifiers+[Qualifier];
    inc(fIndex);
   end;
  end;
 end;

 if aKind in [TGUSLVariableKind.Input,TGUSLVariableKind.Output] then begin
  Variable.Location:=-1;
  if Accept(TGUSLTokenKind.LeftParenthesis) then begin
   Variable.Location:=LayoutNumber('interface location');
   Expect(TGUSLTokenKind.RightParenthesis,'")" after the interface location');
  end;
  if Current.Text=WordPerPrimitive then begin
   Variable.PerPrimitive:=true;
   inc(fIndex);
  end;
  if Current.Text=WordInvariant then begin
   Variable.InvariantOutput:=true;
   inc(fIndex);
  end;
  Variable.Interpolation:=ParseInterpolation(Flat);
  Variable.Flat:=Flat;
 end;

 Global.Variable:=Variable;

 // An inline block may take its name from either side of the member list.
 Block:=nil;
 TypeToken:=default(TGUSLToken);
 if aKind=TGUSLVariableKind.StorageImage then begin
  Variable.ImageFormat:=TGUSLImageFormat.Unknown;
  for ImageFormat:=low(ImageFormat) to pred(TGUSLImageFormat.Unknown) do begin
   if Current.Text=GUSLImageFormatNames[ImageFormat] then begin
    Variable.ImageFormat:=ImageFormat;
    inc(fIndex);
    break;
   end;
  end;
  Global.TypeName:=Token.Text;
 end else if aKind in [TGUSLVariableKind.AccelerationStructure,TGUSLVariableKind.SampledImage,TGUSLVariableKind.Texture,TGUSLVariableKind.Sampler] then begin
  Global.TypeName:=Token.Text;
 end else begin
  if aKind in [TGUSLVariableKind.Buffer,TGUSLVariableKind.UniformBuffer] then begin
   if aKind=TGUSLVariableKind.Buffer then begin
    Defaults:=fStorageDefaults;
   end else begin
    Defaults:=fUniformDefaults;
   end;
   if assigned(aOverrides) then begin
    Defaults.Apply(aOverrides^);
   end;
   Variable.BlockLayout:=Defaults.Packing;
   Variable.BlockRowMajor:=Defaults.MatrixOrder=TGUSLMatrixOrder.RowMajor;
   for Layout:=TGUSLBlockLayout.STD140 to high(Layout) do begin
    if Current.Text=GUSLBlockLayoutNames[Layout] then begin
     Variable.BlockLayout:=Layout;
     ExplicitBlock:=true;
     inc(fIndex);
     break;
    end;
   end;
  end;
  TypeQualifiers;
  if (aKind in [TGUSLVariableKind.Buffer,TGUSLVariableKind.UniformBuffer]) and (Current.Kind=TGUSLTokenKind.LeftBrace) then begin
   Variable.BlockNames:=TGUSLBlockNames.InstanceOnly;
  end else begin
   TypeToken:=Expect(TGUSLTokenKind.Identifier,'A type');
   Global.TypeName:=TypeToken.Text;
  end;
  if (aKind in [TGUSLVariableKind.Buffer,TGUSLVariableKind.UniformBuffer]) and (Current.Kind=TGUSLTokenKind.LeftBrace) then begin
   Block:=ParseStruct(aModule,Variable);
   Variable.DirectBlock:=true;
   Variable.IsArray:=false;
  end else if ((aKind=TGUSLVariableKind.UniformBuffer) and not ExplicitBlock) and
              TGUSLType.Parse(Global.TypeName,ValueType) then begin
   Variable.Kind:=TGUSLVariableKind.UniformValue;
  end;
 end;
 if (assigned(Block) and (Variable.BlockNames<>TGUSLBlockNames.InstanceOnly)) and (Current.Kind=TGUSLTokenKind.Semicolon) then begin
  Variable.BlockNames:=TGUSLBlockNames.TypeOnly;
  Token:=TypeToken;
 end else begin
  Token:=Expect(TGUSLTokenKind.Identifier,'A name');
 end;
 Variable.Name:=Token.Text;
 Variable.Position:=Token.Position;
 if assigned(Block) then begin
  if Variable.BlockNames=TGUSLBlockNames.InstanceOnly then begin
   TypeToken:=Token;
   Global.TypeName:=Token.Text;
  end;
  Block.Name:=TypeToken.Text;
  Block.Position:=TypeToken.Position;
 end;

 // What follows the name: [] after a buffer, [length] after a shared array, = and the value after a spec constant
 case Variable.Kind of
  TGUSLVariableKind.HostParam:begin
   ParseParam(Global);
  end;
  TGUSLVariableKind.UniformValue:begin
   Variable.Location:=-1;
   Variable.ReadOnly:=true;
   if Accept(TGUSLTokenKind.LeftBracket) then begin
    Variable.ArrayLength:=PositiveLiteral;
    Expect(TGUSLTokenKind.RightBracket,'"]" after the uniform array length');
    Variable.InnerLengths:=ParseInnerLengths;
   end;
   if Accept(TGUSLTokenKind.Assign) then begin
    Global.Default:=ParseInitializer;
   end;
  end;
  TGUSLVariableKind.Input,TGUSLVariableKind.Output:begin
   if ((aKind=TGUSLVariableKind.Output) and (Current.Kind=TGUSLTokenKind.LeftBracket)) and
      (PeekKind(1)=TGUSLTokenKind.RightBracket) then begin
    Variable.IsArray:=true;
    inc(fIndex);
    Expect(TGUSLTokenKind.RightBracket,'"]" after a mesh output');
   end;
   if Accept(TGUSLTokenKind.LeftBracket) then begin
    Variable.ArrayLength:=PositiveLiteral;
    Expect(TGUSLTokenKind.RightBracket,'"]" after the stage interface array length');
    Variable.InnerLengths:=ParseInnerLengths;
   end;
  end;
  TGUSLVariableKind.Buffer:begin
   if not Variable.DirectBlock then begin
    Expect(TGUSLTokenKind.LeftBracket,'"[]" after the name of a buffer');
    Expect(TGUSLTokenKind.RightBracket,'"]" after "[": a buffer has no length of its own');
   end;
  end;
  TGUSLVariableKind.Shared:begin
   Variable.IsArray:=Accept(TGUSLTokenKind.LeftBracket);
   if Variable.IsArray then begin
    Token:=Current;
    Global.LengthPosition:=Token.Position;
    ParseWorkgroupExtent(Extent.Value,Extent.Name);
    Global.LengthValue:=Extent.Value;
    Global.LengthName:=Extent.Name;
    Expect(TGUSLTokenKind.RightBracket,'"]" after the length');
    Variable.InnerLengths:=ParseInnerLengths;
   end else begin
    Global.LengthValue:=1;
   end;
  end;
  TGUSLVariableKind.Spec:begin
   Expect(TGUSLTokenKind.Assign,'"=" and the value by default of a spec constant');
   Global.Default:=ParseConditional;
  end;
  else begin
  end;
 end;

 // On resource declarations brackets describe the descriptor table, independently of any block contents.
 if (Variable.DirectBlock and (aKind=TGUSLVariableKind.Buffer)) and (Current.Kind=TGUSLTokenKind.LeftBracket) then begin
  Variable.DescriptorDimensions:=ParseInnerLengths(true);
  Count:=1;
  for Dimension:=0 to length(Variable.DescriptorDimensions)-1 do begin
   if Variable.DescriptorDimensions[Dimension]<0 then begin
    if Dimension<>0 then begin
     Fail(Token.Position,'Only the outer storage block array dimension may be unsized');
    end;
   end else begin
    if Count>(high(Count) div Variable.DescriptorDimensions[Dimension]) then begin
     Fail(Token.Position,'Storage block descriptor count exceeds the supported range');
    end;
    Count:=Count*Variable.DescriptorDimensions[Dimension];
   end;
  end;
  if Variable.DescriptorDimensions[0]<0 then begin
   Variable.DescriptorLength:=-1;
  end else begin
   Variable.DescriptorLength:=Count;
  end;
 end else if (Variable.Kind in [TGUSLVariableKind.SampledImage,TGUSLVariableKind.Texture,TGUSLVariableKind.Sampler,
                               TGUSLVariableKind.StorageImage,TGUSLVariableKind.UniformBuffer]) and
    Accept(TGUSLTokenKind.LeftBracket) then begin
  if Current.Kind=TGUSLTokenKind.RightBracket then begin
   Variable.DescriptorLength:=-1;
  end else begin
   Variable.DescriptorLength:=PositiveLiteral;
  end;
  Expect(TGUSLTokenKind.RightBracket,'"]" after the descriptor count');
 end;
 Expect(TGUSLTokenKind.Semicolon,'";" after the declaration');

 if length(aModule.Globals)<=fGlobalCount then begin
  aModule.ResizeGlobals((fGlobalCount*2)+16);
 end;

 aModule.Globals[fGlobalCount]:=Global;
 inc(fGlobalCount);

end;

// kernel(64, 1, 1) void main() { ... }: one to three sizes of the workgroup, each a number or a spec constant, the
// sizes left out one
procedure TGUSLParser.ParseKernel(const aModule:TGUSLModule);
var Token:TGUSLToken;
    Sizes:TGUSLKernelSizes;
    Stage:TGUSLStage;
    Topology:TGUSLTopology;
    MaxVertices,MaxPrimitives,ClipCount,CullCount,DistanceCount:TGUSLInt32;
    Clip:boolean;
    Index,Count:TGUSLInt32;
    Function_:TGUSLFunction;
 function Limit(const aName:TGUSLUTF8String):TGUSLInt32;
 begin
  if Current.Text<>aName then begin
   Fail('Expected '+String(aName));
  end;
  inc(fIndex);
  Expect(TGUSLTokenKind.Assign,'"=" before the mesh output limit');
  result:=PositiveLiteral;
 end;
begin

 Token:=Current;
 inc(fIndex);
 MaxVertices:=0;
 MaxPrimitives:=0;
 ClipCount:=0;
 CullCount:=0;
 Topology:=TGUSLTopology.Points;
 Stage:=TGUSLStage.Compute;
 if Token.Text='mesh' then begin
  Stage:=TGUSLStage.Mesh;
 end;
 if Token.Text='task' then begin
  Stage:=TGUSLStage.Task;
 end;
 Expect(TGUSLTokenKind.LeftParenthesis,'"(" and the size of the workgroup after kernel');

 for Index:=0 to 2 do begin
  Sizes[Index].Value:=1;
  Sizes[Index].Name:='';
  Sizes[Index].Position:=Token.Position;
  Sizes[Index].Spec:=nil;
 end;

 Count:=0;

 repeat

  Token:=Current;

  if Count>=3 then begin
   Fail('A workgroup has three sizes at most');
  end;

  Sizes[Count].Position:=Token.Position;

  ParseWorkgroupExtent(Sizes[Count].Value,Sizes[Count].Name);
  inc(Count);

 until not Accept(TGUSLTokenKind.Comma);
 Expect(TGUSLTokenKind.RightParenthesis,'")" after the sizes of the workgroup');

 if Stage=TGUSLStage.Mesh then begin
  if Current.Text='points' then begin
   Topology:=TGUSLTopology.Points;
  end else if Current.Text='lines' then begin
   Topology:=TGUSLTopology.Lines;
  end else if Current.Text='triangles' then begin
   Topology:=TGUSLTopology.Triangles;
  end else begin
   Fail('Expected points, lines or triangles');
  end;
  inc(fIndex);
  Expect(TGUSLTokenKind.LeftParenthesis,'"(" before the mesh limits');
  MaxVertices:=Limit(WordMaxVertices);
  Expect(TGUSLTokenKind.Comma,'"," between the mesh limits');
  MaxPrimitives:=Limit(WordMaxPrimitives);
  Expect(TGUSLTokenKind.RightParenthesis,'")" after the mesh limits');
  while (Current.Text=WordClipDistances) or (Current.Text=WordCullDistances) do begin
   Clip:=Current.Text=WordClipDistances;
   inc(fIndex);
   Expect(TGUSLTokenKind.LeftParenthesis,'"(" before the distance count');
   DistanceCount:=PositiveLiteral;
   Expect(TGUSLTokenKind.RightParenthesis,'")" after the distance count');
   if Clip then begin
    if ClipCount<>0 then begin
     Fail('Duplicate clip distance count');
    end;
    ClipCount:=DistanceCount;
   end else begin
    if CullCount<>0 then begin
     Fail('Duplicate cull distance count');
    end;
    CullCount:=DistanceCount;
   end;
   if (ClipCount>8) or (CullCount>8) then begin
    Fail('A distance count must be between one and eight');
   end;
  end;
 end;

 // The function itself
 Function_:=ParseFunctionAt(fIndex);
 Function_.IsKernel:=Stage=TGUSLStage.Compute;
 Function_.Stage:=Stage;
 if Stage=TGUSLStage.Mesh then begin
  Function_.Topology:=Topology;
  Function_.MaxVertices:=MaxVertices;
  Function_.MaxPrimitives:=MaxPrimitives;
  Function_.ClipDistanceCount:=ClipCount;
  Function_.CullDistanceCount:=CullCount;
 end;
 Function_.KernelSizes:=Sizes;

 if length(aModule.Functions)<=fFunctionCount then begin
  aModule.ResizeFunctions((fFunctionCount*2)+16);
 end;

 aModule.Functions[fFunctionCount]:=Function_;
 inc(fFunctionCount);

end;

// After the type: names, each perhaps with = and its value, apart by commas, and the semicolon
function TGUSLParser.ParseDeclaration(const aTypeName:TGUSLUTF8String;const aIsConst:boolean;const aPosition:TGUSLPosition;
                                      const aLoopCondition:boolean):TGUSLDeclaration;
var Token:TGUSLToken;
    Variable:TGUSLVariable;
    Count:TGUSLInt32;
begin

 result:=TGUSLDeclaration(Node(TGUSLDeclaration.Create,aPosition));
 result.TypeName:=aTypeName;
 result.IsConst:=aIsConst;
 Count:=0;

 repeat

  Token:=Expect(TGUSLTokenKind.Identifier,'A name');
  Variable:=TGUSLVariable(Node(TGUSLVariable.Create,Token.Position));
  Variable.Name:=Token.Text;

  if Accept(TGUSLTokenKind.LeftBracket) then begin
   if Current.Kind=TGUSLTokenKind.RightBracket then begin
    Variable.ArrayLength:=-1;
   end else begin
    Variable.ArrayLength:=PositiveLiteral;
   end;
   Expect(TGUSLTokenKind.RightBracket,'"]" after the array length');
   Variable.InnerLengths:=ParseInnerLengths(true);
  end;

  if aIsConst then begin
   Variable.Kind:=TGUSLVariableKind.Constant;
  end else begin
   Variable.Kind:=TGUSLVariableKind.Local;
  end;

  Variable.ReadOnly:=aIsConst;
  Variable.Number:=-1;
  Variable.Slot:=-1;
  result.ResizeVariables(Count+1);
  result.Variables[Count]:=Variable;
  result.Initializers[Count]:=nil;

  // Its value after =, which a constant and auto cannot do without
  if Accept(TGUSLTokenKind.Assign) then begin
   result.Initializers[Count]:=ParseInitializer;
  end else if (aIsConst or aLoopCondition) or (aTypeName='auto') then begin
   Fail(Token.Position,'"'+String(Token.Text)+'" needs a value');
  end;

  if aIsConst then begin
   RememberConstant(Variable.Name,aTypeName,result.Initializers[Count]);
  end else begin
   RememberConstant(Variable.Name,'',nil);
  end;
  inc(Count);

 until aLoopCondition or not Accept(TGUSLTokenKind.Comma);
 if not aLoopCondition then begin
  Expect(TGUSLTokenKind.Semicolon,'";" after the declaration');
 end;

end;

// Read a function signature, its optional defaults and its body.
function TGUSLParser.ParseSubroutine(const aModule:TGUSLModule):TGUSLFunction;
var Token:TGUSLToken;
    Signatures:TGUSLFunctions;
    Signature:TGUSLFunction;
    Index,SignatureCount:TGUSLInt32;
    Parameter,Original:TGUSLParameter;

 // Subroutine types are visible after their signature declarations.
 function ReadSignature:TGUSLFunction;
 var Name:TGUSLToken;
     FunctionIndex:TGUSLInt32;
 begin
  Name:=Expect(TGUSLTokenKind.Identifier,'A declared subroutine type');
  for FunctionIndex:=0 to fFunctionCount-1 do begin
   result:=aModule.Functions[FunctionIndex];
   if (result.SubroutineKind=TGUSLSubroutineKind.Signature) and (result.Name=Name.Text) then begin
    exit;
   end;
  end;
  Fail(Name.Position,'Unknown subroutine type "'+string(Name.Text)+'"');
  result:=nil;
 end;

begin

 inc(fIndex);
 Signatures:=nil;

 if Current.Text=WordUniform then begin
  inc(fIndex);
  Signature:=ReadSignature;
  Token:=Expect(TGUSLTokenKind.Identifier,'A subroutine uniform name');
  result:=TGUSLFunction(Node(TGUSLFunction.Create,Token.Position));
  result.Name:=Token.Text;
  result.SubroutineKind:=TGUSLSubroutineKind.Uniform_;
  SetLength(Signatures,1);
  Signatures[0]:=Signature;
  result.SubroutineTypes:=Signatures;
  result.ReturnTypeName:=Signature.ReturnTypeName;
  result.ReturnDimensions:=Signature.ReturnDimensions;

  // A callable uniform has the value parameters of its declared subroutine type.
  result.ResizeParameters(length(Signature.Parameters));
  for Index:=0 to length(Signature.Parameters)-1 do begin
   Original:=Signature.Parameters[Index];
   Parameter:=TGUSLParameter(Node(TGUSLParameter.Create,Token.Position));
   Parameter.Name:=Original.Name;
   Parameter.TypeName:=Original.TypeName;
   Parameter.Mode:=Original.Mode;
   Parameter.ReadOnly:=Original.ReadOnly;
   Parameter.Dimensions:=Original.Dimensions;
   result.Parameters[Index]:=Parameter;
  end;

  if Accept(TGUSLTokenKind.LeftBracket) then begin
   result.SubroutineCount:=PositiveLiteral;
   Expect(TGUSLTokenKind.RightBracket,'"]" after the subroutine array length');
  end;
  Expect(TGUSLTokenKind.Semicolon,'";" after a subroutine uniform');
 end else if Accept(TGUSLTokenKind.LeftParenthesis) then begin

  // An implementation can satisfy several distinct subroutine signatures.
  SignatureCount:=0;
  repeat
   Signature:=ReadSignature;
   for Index:=0 to SignatureCount-1 do begin
    if Signatures[Index]=Signature then begin
     Fail('Repeated subroutine type');
    end;
   end;
   if SignatureCount=length(Signatures) then begin
    SetLength(Signatures,(SignatureCount*2)+8);
   end;
   Signatures[SignatureCount]:=Signature;
   inc(SignatureCount);
  until not Accept(TGUSLTokenKind.Comma);
  SetLength(Signatures,SignatureCount);

  Expect(TGUSLTokenKind.RightParenthesis,'")" after subroutine types');
  result:=ParseFunctionAt(fIndex);
  result.SubroutineKind:=TGUSLSubroutineKind.Implementation_;
  result.SubroutineTypes:=Signatures;
 end else begin
  Token:=Expect(TGUSLTokenKind.Identifier,'The subroutine return type');
  result:=ParseFunction(Token.Text,Token.Position,true);
  result.SubroutineKind:=TGUSLSubroutineKind.Signature;
 end;

 if result.Generic then begin
  Fail(result.Position,'An OpenGL subroutine requires a concrete value signature');
 end;
 result.SubroutineLocation:=-1;

end;

// Definitions and prototypes share the same parameter and return-type grammar.
function TGUSLParser.ParseFunction(const aReturnTypeName:TGUSLUTF8String;const aPosition:TGUSLPosition;
                                   const aPrototype:boolean):TGUSLFunction;
var Token:TGUSLToken;
    Parameter:TGUSLParameter;
    Count,NameCount,Index,ScopeStart:TGUSLInt32;
    Names:TGUSLUTF8StringDynamicArray;
    BuiltinType:TGUSLType;
    Family:TGUSLUTF8String;
    TextureType:TGUSLTextureType;
    ParameterConst:boolean;
begin

 Count:=0;
 result:=TGUSLFunction(Node(TGUSLFunction.Create,aPosition));
 result.ReturnTypeName:=aReturnTypeName;
 result.ReturnDimensions:=ParseInnerLengths;
 ScopeStart:=fConstantCount;
 result.Number:=-1;
 Token:=Expect(TGUSLTokenKind.Identifier,'The name of the function');
 result.Name:=Token.Text;
 result.Position:=Token.Position;
 result.Generic:=false;

 // Each name between angle brackets introduces an independently inferred type.
 if Accept(TGUSLTokenKind.Less) then begin
  Names:=nil;
  NameCount:=0;
  repeat
   Token:=Expect(TGUSLTokenKind.Identifier,'A type parameter name');
   if TGUSLType.Parse(Token.Text,BuiltinType) and (Token.Text<>'T') then begin
    Fail(Token.Position,'A type parameter cannot shadow a built-in type');
   end;
   for Index:=0 to NameCount-1 do begin
    if Names[Index]=Token.Text then begin
     Fail(Token.Position,'Duplicate type parameter');
    end;
   end;
   if NameCount=length(Names) then begin
    SetLength(Names,(NameCount*2)+4);
   end;
   Names[NameCount]:=Token.Text;
   inc(NameCount);
  until not Accept(TGUSLTokenKind.Comma);
  SetLength(Names,NameCount);
  result.GenericNames:=Names;
  Expect(TGUSLTokenKind.Greater,'">" after the type parameters');
  result.Generic:=true;

 end;

 // The parameters in parentheses, each its type, its name and perhaps = and its default; the checker knows the types
 Expect(TGUSLTokenKind.LeftParenthesis,'"(" after the name of the function');
 if (Current.Text='void') and (PeekKind(1)=TGUSLTokenKind.RightParenthesis) then begin
  inc(fIndex);
 end;

 if Current.Kind<>TGUSLTokenKind.RightParenthesis then begin
  repeat

   ParameterConst:=Accept(TGUSLTokenKind.KeywordConst);
   TypeQualifiers;
   Token:=Expect(TGUSLTokenKind.Identifier,'The type of a parameter');
   Parameter:=TGUSLParameter(Node(TGUSLParameter.Create,Token.Position));
   if (Token.Text=WordSPIRVByReference) or (Token.Text=WordSPIRVLiteral) then begin
    Parameter.SPIRVByReference:=Token.Text=WordSPIRVByReference;
    Parameter.SPIRVLiteral:=Token.Text=WordSPIRVLiteral;
    Token:=Expect(TGUSLTokenKind.Identifier,'The SPIR-V operand type');
   end;
   if ((Token.Text=WordIn) or (Token.Text=WordOut)) or (Token.Text=WordInOut) then begin
    if Token.Text=WordOut then begin
     Parameter.Mode:=TGUSLParameterMode.Output;
    end else if Token.Text=WordInOut then begin
     Parameter.Mode:=TGUSLParameterMode.InputOutput;
    end;
    ParameterConst:=Accept(TGUSLTokenKind.KeywordConst) or ParameterConst;
    TypeQualifiers;
    Token:=Expect(TGUSLTokenKind.Identifier,'The type after the parameter qualifier');
   end;
   Parameter.TypeName:=Token.Text;
   Parameter.ReadOnly:=ParameterConst;
   if ParameterConst and (Parameter.Mode<>TGUSLParameterMode.Input) then begin
    Fail(Parameter.Position,'Only an input parameter can be const');
   end;
   Parameter.ResourceParameter:=((Token.Text=WordSampler) or (Token.Text=WordAtomicUInt)) or
                                TGUSLTextureType.Parse(Token.Text,Family,TextureType);
   if Parameter.ResourceParameter then begin
    if Parameter.Mode<>TGUSLParameterMode.Input then begin
     Fail(Token.Position,'A descriptor can only be an input parameter');
    end;
    result.Generic:=true;
   end;
   if Current.Kind<>TGUSLTokenKind.Identifier then begin
    Parameter.Name:='';
   end else begin
    Token:=Expect(TGUSLTokenKind.Identifier,'The name of a parameter');
    Parameter.Name:=Token.Text;
   end;
   Parameter.Dimensions:=ParseInnerLengths;
   if Parameter.Name<>'' then begin
    RememberConstant(Parameter.Name,'',nil);
   end;
   if Parameter.ResourceParameter and (length(Parameter.Dimensions)>0) then begin
    Fail(Parameter.Position,'Pass a single descriptor to a resource parameter');
   end;
   Parameter.Default:=nil;

   if Accept(TGUSLTokenKind.Assign) then begin
    if Parameter.ResourceParameter or (Parameter.Mode<>TGUSLParameterMode.Input) then begin
     Fail(Parameter.Position,'An output argument requires a writable destination at the call site');
    end;
    Parameter.Default:=ParseConditional;
   end;

   if length(result.Parameters)<=Count then begin
    result.ResizeParameters((Count*2)+16);
   end;

   result.Parameters[Count]:=Parameter;
   inc(Count);

  until not Accept(TGUSLTokenKind.Comma);
 end;

 result.ResizeParameters(Count);
 Expect(TGUSLTokenKind.RightParenthesis,'")" after the parameters');
 if aPrototype then begin
  Expect(TGUSLTokenKind.Semicolon,'";" after a subroutine type');
 end else if Accept(TGUSLTokenKind.Semicolon) then begin
  result.Prototype:=true;
 end else begin
  result.Body:=ParseBlock;
 end;
 fConstantCount:=ScopeStart;

end;

// Resolve the opcode before registering the declaration as a callable overload.
function TGUSLParser.ParseSPIRVSpecifier(const aGroup:TGUSLUTF8String):TGUSLSPIRVSpecifier;
var Token:TGUSLToken;
    Name,Operands,Kind,EnumGroup:TGUSLUTF8String;
    Code:TGUSLInt64;
    Index,Count:TGUSLInt32;
    ExplicitID:boolean;
    Argument:TGUSLSPIRVArgument;
begin

 inc(fIndex);
 Expect(TGUSLTokenKind.LeftParenthesis,'"(" before the SPIR-V operand');
 Token:=Current;
 Code:=-1;
 Name:='';
 if Token.Kind in [TGUSLTokenKind.IntLiteral,TGUSLTokenKind.UIntLiteral] then begin
  Code:=Token.IntValue;
  inc(fIndex);
 end else begin
  Name:=Expect(TGUSLTokenKind.Identifier,'A SPIR-V name or number').Text;
 end;

 if aGroup='Type' then begin
  Index:=GUSLRegistryOpcode(Name,Code);
  if (Index<0) or (TGUSLUTF8String(GUSLRegistryOps[Index].Group)<>'Type-Declaration') then begin
   Fail(Token.Position,'Expected a registered SPIR-V type declaration');
  end;
  result.Name:=GUSLRegistryOps[Index].Name;
  Operands:=GUSLRegistryOps[Index].Operands;
  if GUSLRegistryNext(Operands)<>'IdResult' then begin
   Fail(Token.Position,'A type declaration must define a result ID');
  end;
 end else begin
  Index:=GUSLRegistryOperand(aGroup,Name,Code);
  if Index<0 then begin
   Fail(Token.Position,'Unknown SPIR-V '+string(aGroup)+' "'+string(Token.Text)+'"');
  end;
  result.Name:=GUSLRegistryEnums[Index].Name;
  Operands:=GUSLRegistryEnums[Index].Operands;
 end;
 result.RegistryIndex:=Index;
 result.Arguments:=nil;

 // The grammar distinguishes inline words from IDs. A named type supplies a type ID,
 // while integer constants, scopes and matrix roles supply constant IDs.
 while Accept(TGUSLTokenKind.Comma) do begin
  Count:=length(result.Arguments);
  Kind:=GUSLRegistryTakeOperand(Operands);
  if Kind='' then begin
   Fail('Too many operands for '+string(result.Name));
  end;
  Token:=Current;
  ExplicitID:=Token.Text=WordSPIRVID;
  if ExplicitID then begin
   inc(fIndex);
   Expect(TGUSLTokenKind.LeftParenthesis,'"(" after spirv_id');
   Token:=Current;
  end;
  Argument:=default(TGUSLSPIRVArgument);
  Argument.EnumIndex:=-1;
  EnumGroup:=Kind;
  if copy(Kind,1,2)='Id' then begin
   Argument.Kind:=TGUSLSPIRVArgumentKind.ConstantID;
   if Kind='IdScope' then begin
    EnumGroup:='Scope';
   end else if (result.Name='OpTypeCooperativeMatrixKHR') and (Count=4) then begin
    EnumGroup:='CooperativeMatrixUse';
   end else begin
    EnumGroup:='';
   end;
  end else if ExplicitID then begin
   Fail(Token.Position,'This operand requires a literal word');
  end;

  if Kind='LiteralString' then begin
   Token:=Expect(TGUSLTokenKind.StringLiteral,'A quoted SPIR-V string');
   Argument.Kind:=TGUSLSPIRVArgumentKind.StringLiteral;
   Argument.StringValue:=copy(Token.Text,2,length(Token.Text)-2);
  end else if (Token.Kind=TGUSLTokenKind.StringLiteral) and (EnumGroup<>'') then begin
   // Some registered names start with a digit, for example the image dimension "2D".
   inc(fIndex);
   Name:=copy(Token.Text,2,length(Token.Text)-2);
   Argument.EnumIndex:=GUSLRegistryOperand(EnumGroup,Name);
   if Argument.EnumIndex<0 then begin
    Fail(Token.Position,'Unknown '+string(EnumGroup)+' operand "'+string(Name)+'"');
   end;
   Argument.WordValue:=GUSLRegistryEnums[Argument.EnumIndex].Code;
  end else if Kind='IdType' then begin
   Argument.Kind:=TGUSLSPIRVArgumentKind.TypeID;
   Argument.TypeName:=Expect(TGUSLTokenKind.Identifier,'A type name for the SPIR-V type ID').Text;
  end else if (Token.Kind in [TGUSLTokenKind.KeywordTrue,TGUSLTokenKind.KeywordFalse]) and
              (Argument.Kind=TGUSLSPIRVArgumentKind.ConstantID) then begin
   inc(fIndex);
   Argument.ValueType:=TGUSLType.BoolType;
   Argument.WordValue:=ord(Token.Kind=TGUSLTokenKind.KeywordTrue);
  end else if (Token.Kind=TGUSLTokenKind.Identifier) and
              ((EnumGroup<>'') or (GUSLRegistryOperand('',Token.Text)>=0)) then begin
   inc(fIndex);
   Argument.EnumIndex:=GUSLRegistryOperand(EnumGroup,Token.Text);
   if Argument.EnumIndex>=0 then begin
    Argument.WordValue:=GUSLRegistryEnums[Argument.EnumIndex].Code;
   end else begin
    Fail(Token.Position,'Unknown '+string(Kind)+' operand "'+string(Token.Text)+'"');
   end;
  end else begin
   Code:=IntegerExpression;
   if (Code<low(TGUSLInt32)) or (Code>high(TGUSLUInt32)) then begin
    Fail(Token.Position,'SPIR-V operand exceeds one word');
   end;
   Argument.WordValue:=TGUSLUInt32(Code);
   if (EnumGroup<>'') and (Kind<>'LiteralInteger') then begin
    Argument.EnumIndex:=GUSLRegistryOperand(EnumGroup,'',Argument.WordValue);
    if Argument.EnumIndex<0 then begin
     Fail(Token.Position,'Unknown numeric '+string(EnumGroup)+' operand');
    end;
   end;
  end;
  if ExplicitID then begin
   Expect(TGUSLTokenKind.RightParenthesis,'")" after spirv_id');
  end;
  SetLength(result.Arguments,Count+1);
  result.Arguments[Count]:=Argument;
 end;
 if GUSLRegistryNeedsOperand(Operands) then begin
  Fail('Missing operand for '+string(result.Name));
 end;
 Expect(TGUSLTokenKind.RightParenthesis,'")" after the SPIR-V operands');

end;

procedure TGUSLParser.ParseSPIRVDeclaration(const aModule:TGUSLModule);
var First,Token:TGUSLToken;
    Struct:TGUSLStructDeclaration;
    Global:TGUSLGlobalDeclaration;
    Variable:TGUSLVariable;
    Storage:TGUSLSPIRVSpecifier;
    Specifiers:TGUSLSPIRVSpecifiers;
    Count:TGUSLInt32;
begin

 First:=Current;
 if First.Text=WordSPIRVType then begin
  Struct:=TGUSLStructDeclaration(Node(TGUSLStructDeclaration.Create,First.Position));
  Struct.SPIRVType:=ParseSPIRVSpecifier('Type');
  Token:=Expect(TGUSLTokenKind.Identifier,'The name of the SPIR-V type');
  Struct.Name:=Token.Text;
  Struct.Position:=Token.Position;
  if fStructCount=length(aModule.Structs) then begin
   aModule.ResizeStructs((fStructCount*2)+16);
  end;
  aModule.Structs[fStructCount]:=Struct;
  inc(fStructCount);
 end else if First.Text=WordSPIRVExecutionMode then begin
  Specifiers:=aModule.SPIRVModes;
  Count:=length(Specifiers);
  SetLength(Specifiers,Count+1);
  Specifiers[Count]:=ParseSPIRVSpecifier('ExecutionMode');
  aModule.SPIRVModes:=Specifiers;
 end else begin
  Specifiers:=nil;
  Storage:=default(TGUSLSPIRVSpecifier);
  while (Current.Text=WordSPIRVStorageClass) or (Current.Text=WordSPIRVDecorate) do begin
   if Current.Text=WordSPIRVStorageClass then begin
    if Storage.Name<>'' then begin
     Fail('A variable has only one storage class');
    end;
    Storage:=ParseSPIRVSpecifier('StorageClass');
   end else begin
    Count:=length(Specifiers);
    SetLength(Specifiers,Count+1);
    Specifiers[Count]:=ParseSPIRVSpecifier('Decoration');
   end;
  end;
  if Storage.Name='' then begin
   Token:=Expect(TGUSLTokenKind.Identifier,'in, out or spirv_storage_class');
   if Token.Text=WordIn then begin
    Storage.Name:='Input';
   end else if Token.Text=WordOut then begin
    Storage.Name:='Output';
   end else begin
    Fail(Token.Position,'A decorated variable needs in, out or spirv_storage_class');
   end;
   Storage.RegistryIndex:=GUSLRegistryOperand('StorageClass',Storage.Name);
  end;
  Global:=TGUSLGlobalDeclaration(Node(TGUSLGlobalDeclaration.Create,First.Position));
  Global.TypeName:=Expect(TGUSLTokenKind.Identifier,'The SPIR-V variable type').Text;
  Variable:=TGUSLVariable(Node(TGUSLVariable.Create,First.Position));
  Variable.Kind:=TGUSLVariableKind.SPIRVGlobal;
  Variable.DescriptorBinding:=-1;
  Variable.DescriptorSet:=-1;
  Token:=Expect(TGUSLTokenKind.Identifier,'The SPIR-V variable name');
  Variable.Name:=Token.Text;
  Variable.Position:=Token.Position;
  Variable.InnerLengths:=ParseInnerLengths;
  Variable.SPIRVStorage:=Storage;
  Variable.SPIRVDecorations:=Specifiers;
  for Storage in Specifiers do begin
   if (Storage.Name='DescriptorSet') or (Storage.Name='Binding') then begin
    if Storage.Arguments[0].WordValue>high(TGUSLInt32) then begin
     Fail(Token.Position,'Descriptor number exceeds the supported range');
    end;
    if Storage.Name='DescriptorSet' then begin
     if Variable.DescriptorSet>=0 then begin
      Fail(Token.Position,'Repeated descriptor set');
     end;
     Variable.DescriptorSet:=Storage.Arguments[0].WordValue;
    end else begin
     if Variable.DescriptorBinding>=0 then begin
      Fail(Token.Position,'Repeated descriptor binding');
     end;
     Variable.DescriptorBinding:=Storage.Arguments[0].WordValue;
    end;
   end;
  end;
  if (Variable.DescriptorBinding>=0)<>(Variable.DescriptorSet>=0) then begin
   Fail(Token.Position,'A SPIR-V descriptor requires both DescriptorSet and Binding');
  end;
  Global.Variable:=Variable;
  if fGlobalCount=length(aModule.Globals) then begin
   aModule.ResizeGlobals((fGlobalCount*2)+16);
  end;
  aModule.Globals[fGlobalCount]:=Global;
  inc(fGlobalCount);
 end;
 Expect(TGUSLTokenKind.Semicolon,'";" after the SPIR-V declaration');

end;

function TGUSLParser.ParseInstruction:TGUSLFunction;
var Token,First:TGUSLToken;
    Instruction,Opcode,Capability,Index:TGUSLInt32;
    Extension,CapabilityName,Allowed,Name,Extensions:TGUSLUTF8String;
begin

 inc(fIndex);
 Expect(TGUSLTokenKind.LeftParenthesis,'"(" after spirv_instruction');
 First:=Current;
 Extension:='';
 CapabilityName:='';

 if PeekKind(1)=TGUSLTokenKind.Assign then begin
  Opcode:=-1;
  Capability:=-1;
  repeat
   Token:=Expect(TGUSLTokenKind.Identifier,'An instruction attribute');
   Expect(TGUSLTokenKind.Assign,'"=" after the instruction attribute');
   if (Token.Text='opcode') and (Opcode<0) then begin
    Opcode:=LayoutNumber('opcode');
   end else if (Token.Text='capability') and (Capability<0) then begin
    Capability:=LayoutNumber('capability');
   end else if (Token.Text='extension') and (Extension='') then begin
    Token:=Expect(TGUSLTokenKind.StringLiteral,'A quoted SPIR-V extension name');
    Extension:=copy(Token.Text,2,length(Token.Text)-2);
    if Extension='' then begin
     Fail(Token.Position,'An extension name cannot be empty');
    end;
   end else begin
    Fail(Token.Position,'Unknown or repeated instruction attribute "'+string(Token.Text)+'"');
   end;
  until not Accept(TGUSLTokenKind.Comma);

  Instruction:=GUSLFindInstruction('',Opcode);
  if Instruction<0 then begin
   Fail(First.Position,'Expected a registered SPIR-V value opcode');
  end;
  if Instruction>=length(GUSLInstructions) then begin
   Index:=Instruction-length(GUSLInstructions);
   Allowed:=GUSLRegistryOps[Index].Capabilities;
   Extensions:=GUSLRegistryOps[Index].Extensions;
   while Allowed<>'' do begin
    Name:=GUSLRegistryNext(Allowed);
    Index:=GUSLRegistryOperand('Capability',Name);
    if Index>=0 then begin
     if (Capability<0) or (Capability=GUSLRegistryEnums[Index].Code) then begin
      Extensions:=Extensions+','+TGUSLUTF8String(GUSLRegistryEnums[Index].Extensions);
      if Capability>=0 then begin
       CapabilityName:=Name;
      end;
     end;
    end;
   end;
   if (Capability>=0) and (CapabilityName='') then begin
    Fail(First.Position,'The capability does not match the SPIR-V instruction');
   end;
   if (Extension<>'') and (pos(','+Extension+',',','+Extensions+',')=0) then begin
    Fail(First.Position,'The extension does not match the SPIR-V instruction');
   end;
  end;
  if ((Capability>=0) and (Instruction<length(GUSLInstructions))) and (TGUSLUInt32(Capability)<>GUSLInstruction(Instruction).Capability) then begin
   Fail(First.Position,'The capability does not match the SPIR-V instruction');
  end;
  if (((Extension<>'') and (Instruction<length(GUSLInstructions))) and (Extension<>GUSLInstruction(Instruction).Extension)) and
     not ((Opcode=5296) and (Extension='SPV_EXT_shader_subgroup_partitioned')) then begin
   Fail(First.Position,'The extension does not match the SPIR-V instruction');
  end;
 end else begin
  Token:=Expect(TGUSLTokenKind.Identifier,'A symbolic SPIR-V opcode');
  Instruction:=GUSLFindInstruction(Token.Text);
  if Instruction<0 then begin
   Fail(Token.Position,'Unknown SPIR-V value instruction "'+string(Token.Text)+'"');
  end;
 end;
 Expect(TGUSLTokenKind.RightParenthesis,'")" after the instruction');

 result:=ParseFunctionAt(fIndex);
 if (not result.Prototype) or result.Generic then begin
  Fail(result.Position,'An instruction requires a concrete function signature ending in ";"');
 end;
 result.Prototype:=false;
 result.Instruction:=Instruction;
 result.InstructionCapability:=CapabilityName;
 result.InstructionExtension:=Extension;

end;

function TGUSLParser.ParseFunctionAt(const aFirstToken:TGUSLInt32):TGUSLFunction;
var Token:TGUSLToken;
begin
 fIndex:=aFirstToken;
 TypeQualifiers;
 Token:=Expect(TGUSLTokenKind.Identifier,'The type of the function');
 result:=ParseFunction(Token.Text,Token.Position);
 result.FirstToken:=aFirstToken;
end;

// Read statements up to the matching closing brace.
function TGUSLParser.ParseBlock:TGUSLBlock;
var Token:TGUSLToken;
    Count,Start,Depth,ScopeStart,StatementScope:TGUSLInt32;
begin

 Count:=0;
 Token:=Expect(TGUSLTokenKind.LeftBrace,'"{"');
 result:=TGUSLBlock(Node(TGUSLBlock.Create,Token.Position));
 ScopeStart:=fConstantCount;

 while not Accept(TGUSLTokenKind.RightBrace) do begin

  if Current.Kind=TGUSLTokenKind.EndOfFile then begin
   Fail(Token.Position,'The block is never closed');
  end;

  if length(result.Statements)<=Count then begin
   result.ResizeStatements((Count*2)+16);
  end;

  Start:=fIndex;
  StatementScope:=fConstantCount;
  try
   result.Statements[Count]:=ParseStatement;
   inc(Count);
  except
   on Error:EGUSLError do begin
    if not assigned(fDiagnostics) then begin
     raise;
    end;
    fDiagnostics.Add(Error);
    fConstantCount:=StatementScope;

    // Discard the malformed statement up to its semicolon or its enclosing brace.
    fIndex:=Start;
    Depth:=0;
    while Current.Kind<>TGUSLTokenKind.EndOfFile do begin
     if Current.Kind=TGUSLTokenKind.RightBrace then begin
      if Depth=0 then begin
       break;
      end;
      dec(Depth);
      inc(fIndex);
      if Depth=0 then begin
       break;
      end;
     end else if (Depth=0) and Accept(TGUSLTokenKind.Semicolon) then begin
      break;
     end else begin
      if Current.Kind=TGUSLTokenKind.LeftBrace then begin
       inc(Depth);
      end;
      inc(fIndex);
     end;
    end;
   end;
  end;

 end;

 result.ResizeStatements(Count);
 fConstantCount:=ScopeStart;

end;

// A declaration or an expression, without what follows it in a for
function TGUSLParser.ParseSimpleStatement:TGUSLStatement;
var Token:TGUSLToken;
    ExpressionStatement:TGUSLExpressionStatement;
begin

 TypeQualifiers;
 Token:=Current;

 if Token.Kind=TGUSLTokenKind.KeywordConst then begin
  inc(fIndex);
  TypeQualifiers;
  Token:=Expect(TGUSLTokenKind.Identifier,'A type');
  result:=ParseDeclaration(Token.Text,true,Token.Position);
 end else if Token.Kind=TGUSLTokenKind.KeywordAuto then begin
  inc(fIndex);
  result:=ParseDeclaration('auto',false,Token.Position);
 end else if (Token.Kind=TGUSLTokenKind.Identifier) and (PeekKind(1)=TGUSLTokenKind.Identifier) then begin
  inc(fIndex);
  result:=ParseDeclaration(Token.Text,false,Token.Position);
 end else begin
  ExpressionStatement:=TGUSLExpressionStatement(Node(TGUSLExpressionStatement.Create,Token.Position));
  ExpressionStatement.Expression:=ParseExpression;
  Expect(TGUSLTokenKind.Semicolon,'";"');
  result:=ExpressionStatement;
 end;

end;

function TGUSLParser.StartsLoopDeclaration:boolean;
begin
 result:=(Current.Kind=TGUSLTokenKind.KeywordConst) or
         ((Current.Kind=TGUSLTokenKind.Identifier) and (PeekKind(1)=TGUSLTokenKind.Identifier));
end;

// The initializer runs on each test. The named value is also visible in the body and step.
procedure TGUSLParser.ParseLoopCondition(const aLoop:TGUSLFor);
var TypeToken:TGUSLToken;
    Variable:TGUSLVariable;
    Name:TGUSLNameExpression;
    ReadOnly:boolean;
begin

 if not StartsLoopDeclaration then begin
  aLoop.Condition:=ParseExpression;
  exit;
 end;

 ReadOnly:=Accept(TGUSLTokenKind.KeywordConst);
 TypeQualifiers;
 TypeToken:=Expect(TGUSLTokenKind.Identifier,'The type of the loop condition');
 aLoop.ConditionDeclaration:=ParseDeclaration(TypeToken.Text,ReadOnly,TypeToken.Position,true);

 Variable:=aLoop.ConditionDeclaration.Variables[0];
 Name:=TGUSLNameExpression(Node(TGUSLNameExpression.Create,Variable.Position));
 Name.Name:=Variable.Name;
 aLoop.Condition:=Name;

end;

// Consecutive labels form empty arms and fall through to the next arm.
function TGUSLParser.ParseSwitch:TGUSLSwitch;
var Arms:TGUSLSwitchArms;
    Count,StatementCount,ScopeStart:TGUSLInt32;
    Token:TGUSLToken;
    Body:TGUSLBlock;
begin

 result:=TGUSLSwitch(Node(TGUSLSwitch.Create,Current.Position));
 inc(fIndex);
 Expect(TGUSLTokenKind.LeftParenthesis,'"(" after switch');
 result.Selector:=ParseExpression;
 Expect(TGUSLTokenKind.RightParenthesis,'")" after the selector');
 Expect(TGUSLTokenKind.LeftBrace,'"{" before the cases');

 Count:=0;
 Arms:=nil;
 ScopeStart:=fConstantCount;
 while not Accept(TGUSLTokenKind.RightBrace) do begin
  Token:=Current;
  if Count=length(Arms) then begin
   SetLength(Arms,(Count*2)+8);
  end;
  Body:=TGUSLBlock(Node(TGUSLBlock.Create,Token.Position));
  Arms[Count].Body:=Body;
  Arms[Count].IsDefault:=Accept(TGUSLTokenKind.KeywordDefault);
  if not Arms[Count].IsDefault then begin
   Expect(TGUSLTokenKind.KeywordCase,'case or default');
   Arms[Count].Value:=IntegerExpression;
  end;
  Expect(TGUSLTokenKind.Colon,'":" after the label');
  StatementCount:=0;
  while not (Current.Kind in [TGUSLTokenKind.KeywordCase,TGUSLTokenKind.KeywordDefault,TGUSLTokenKind.RightBrace]) do begin
   if StatementCount=length(Body.Statements) then begin
    Body.ResizeStatements((StatementCount*2)+8);
   end;
   Body.Statements[StatementCount]:=ParseStatement;
   inc(StatementCount);
  end;
  Body.ResizeStatements(StatementCount);
  fConstantCount:=ScopeStart;
  Arms[Count].EndPosition:=Current.Position;
  inc(Count);
 end;
 SetLength(Arms,Count);
 result.Arms:=Arms;

end;

// Constants declared in a controlled statement leave scope at its end.
function TGUSLParser.ParseScopedStatement:TGUSLStatement;
var ScopeStart:TGUSLInt32;
begin
 ScopeStart:=fConstantCount;
 try
  result:=ParseStatement;
 finally
  fConstantCount:=ScopeStart;
 end;
end;

// Parse one statement from its leading token and consume its body.
function TGUSLParser.ParseStatement:TGUSLStatement;
var Token:TGUSLToken;
    If_:TGUSLIf;
    For_:TGUSLFor;
    While_:TGUSLWhile;
    Return_:TGUSLReturn;
    Call:TGUSLCall;
    ScopeStart:TGUSLInt32;
begin

 Token:=Current;

 if (Token.Text=WordDemote) and (PeekKind(1)=TGUSLTokenKind.Semicolon) then begin
  inc(fIndex,2);
  Call:=TGUSLCall(Node(TGUSLCall.Create,Token.Position));
  Call.Name:=WordDemote;
  result:=TGUSLExpressionStatement(Node(TGUSLExpressionStatement.Create,Token.Position));
  TGUSLExpressionStatement(result).Expression:=Call;
  exit;
 end;
 case Token.Kind of

  // A braced block and an empty statement both produce block nodes.
  TGUSLTokenKind.LeftBrace:begin
   result:=ParseBlock;
  end;
  TGUSLTokenKind.Semicolon:begin
   inc(fIndex);
   result:=TGUSLBlock(Node(TGUSLBlock.Create,Token.Position));
  end;

  // Bind an optional else to the immediately preceding if.
  TGUSLTokenKind.KeywordIf:begin
   inc(fIndex);
   If_:=TGUSLIf(Node(TGUSLIf.Create,Token.Position));
   Expect(TGUSLTokenKind.LeftParenthesis,'"(" after if');
   If_.Condition:=ParseExpression;
   Expect(TGUSLTokenKind.RightParenthesis,'")" after the condition');
   If_.ThenPart:=ParseScopedStatement;
   If_.ElsePart:=nil;

   if Accept(TGUSLTokenKind.KeywordElse) then begin
    If_.ElsePart:=ParseScopedStatement;
   end;

   result:=If_;
  end;

  // Parse the optional loop clauses before reading the body.
  TGUSLTokenKind.KeywordFor:begin
   inc(fIndex);
   For_:=TGUSLFor(Node(TGUSLFor.Create,Token.Position));
   ScopeStart:=fConstantCount;
   Expect(TGUSLTokenKind.LeftParenthesis,'"(" after for');

   if Accept(TGUSLTokenKind.Semicolon) then begin
    For_.Init:=nil;
   end else begin
    For_.Init:=ParseSimpleStatement;
   end;

   For_.Condition:=nil;

   if Current.Kind<>TGUSLTokenKind.Semicolon then begin
    ParseLoopCondition(For_);
   end;

   Expect(TGUSLTokenKind.Semicolon,'";" after the condition');
   For_.Step:=nil;

   if Current.Kind<>TGUSLTokenKind.RightParenthesis then begin
    For_.Step:=ParseExpression;
   end;

   Expect(TGUSLTokenKind.RightParenthesis,'")" after the step');
   For_.Body:=ParseScopedStatement;
   fConstantCount:=ScopeStart;
   result:=For_;
  end;

  // Read the while condition and its statement.
  TGUSLTokenKind.KeywordSwitch:begin
   result:=ParseSwitch;
  end;
  TGUSLTokenKind.KeywordDo:begin
   inc(fIndex);
   While_:=TGUSLWhile(Node(TGUSLWhile.Create,Token.Position));
   While_.TestAfterBody:=true;
   While_.Body:=ParseScopedStatement;
   Expect(TGUSLTokenKind.KeywordWhile,'"while" after the loop body');
   Expect(TGUSLTokenKind.LeftParenthesis,'"(" after while');
   While_.Condition:=ParseExpression;
   Expect(TGUSLTokenKind.RightParenthesis,'")" after the condition');
   Expect(TGUSLTokenKind.Semicolon,'";" after do/while');
   result:=While_;
  end;
  TGUSLTokenKind.KeywordWhile:begin
   inc(fIndex);
   Expect(TGUSLTokenKind.LeftParenthesis,'"(" after while');
   if StartsLoopDeclaration then begin
    ScopeStart:=fConstantCount;
    For_:=TGUSLFor(Node(TGUSLFor.Create,Token.Position));
    ParseLoopCondition(For_);
    Expect(TGUSLTokenKind.RightParenthesis,'")" after the condition');
    For_.Body:=ParseScopedStatement;
    fConstantCount:=ScopeStart;
    result:=For_;
   end else begin
    While_:=TGUSLWhile(Node(TGUSLWhile.Create,Token.Position));
    While_.Condition:=ParseExpression;
    Expect(TGUSLTokenKind.RightParenthesis,'")" after the condition');
    While_.Body:=ParseScopedStatement;
    result:=While_;
   end;
  end;

  // A return may omit its value.
  TGUSLTokenKind.KeywordReturn:begin
   inc(fIndex);
   Return_:=TGUSLReturn(Node(TGUSLReturn.Create,Token.Position));
   Return_.Value:=nil;

   if Current.Kind<>TGUSLTokenKind.Semicolon then begin
    Return_.Value:=ParseExpression;
   end;

   Expect(TGUSLTokenKind.Semicolon,'";" after return');
   result:=Return_;
  end;
  TGUSLTokenKind.KeywordBreak:begin
   inc(fIndex);
   result:=TGUSLBreak(Node(TGUSLBreak.Create,Token.Position));
   Expect(TGUSLTokenKind.Semicolon,'";" after break');
  end;
  TGUSLTokenKind.KeywordDiscard:begin
   inc(fIndex);
   result:=TGUSLDiscard(Node(TGUSLDiscard.Create,Token.Position));
   Expect(TGUSLTokenKind.Semicolon,'";" after discard');
  end;
  TGUSLTokenKind.KeywordContinue:begin
   inc(fIndex);
   result:=TGUSLContinue(Node(TGUSLContinue.Create,Token.Position));
   Expect(TGUSLTokenKind.Semicolon,'";" after continue');
  end;
  else begin
   result:=ParseSimpleStatement;
  end;
 end;

end;

// A brace list gets its element types from the declaration in the checker.
function TGUSLParser.ParseInitializer:TGUSLExpression;
var List:TGUSLCall;
    Count:TGUSLInt32;
begin
 if Current.Kind<>TGUSLTokenKind.LeftBrace then begin
  result:=ParseAssignment;
  exit;
 end;

 List:=TGUSLCall(Node(TGUSLCall.Create,Current.Position));
 inc(fIndex);
 Count:=0;
 repeat
  List.ResizeArguments(Count+1);
  List.Arguments[Count]:=ParseInitializer;
  inc(Count);
 until (not Accept(TGUSLTokenKind.Comma)) or (Current.Kind=TGUSLTokenKind.RightBrace);
 Expect(TGUSLTokenKind.RightBrace,'"}" after the initializer list');
 result:=List;
end;

function TGUSLParser.ParseExpression:TGUSLExpression;
var Sequence:TGUSLBinary;
begin
 result:=ParseAssignment;
 while Current.Kind=TGUSLTokenKind.Comma do begin
  Sequence:=TGUSLBinary(Node(TGUSLBinary.Create,Current.Position));
  inc(fIndex);
  Sequence.Operator_:=TGUSLBinaryOperator.Sequence;
  Sequence.Left:=result;
  Sequence.Right:=ParseAssignment;
  result:=Sequence;
 end;
end;

// Parse an assignment or return the unassigned expression.
function TGUSLParser.ParseAssignment:TGUSLExpression;
var Token:TGUSLToken;
    Assignment:TGUSLAssignment;
    Target:TGUSLExpression;
begin

 // Parse the target before checking for a simple or compound assignment.
 Target:=ParseConditional;
 Token:=Current;

 if Token.Kind in [TGUSLTokenKind.Assign,TGUSLTokenKind.PlusAssign,TGUSLTokenKind.MinusAssign,TGUSLTokenKind.StarAssign,
                   TGUSLTokenKind.SlashAssign,TGUSLTokenKind.PercentAssign,TGUSLTokenKind.AmpersandAssign,
                   TGUSLTokenKind.PipeAssign,TGUSLTokenKind.CaretAssign,TGUSLTokenKind.ShiftLeftAssign,
                   TGUSLTokenKind.ShiftRightAssign] then begin
  inc(fIndex);
  Assignment:=TGUSLAssignment(Node(TGUSLAssignment.Create,Token.Position));

  case Token.Kind of
   TGUSLTokenKind.PlusAssign:begin
    Assignment.Operator_:=TGUSLAssignmentOperator.Add;
   end;
   TGUSLTokenKind.MinusAssign:begin
    Assignment.Operator_:=TGUSLAssignmentOperator.Subtract;
   end;
   TGUSLTokenKind.StarAssign:begin
    Assignment.Operator_:=TGUSLAssignmentOperator.Multiply;
   end;
   TGUSLTokenKind.SlashAssign:begin
    Assignment.Operator_:=TGUSLAssignmentOperator.Divide;
   end;
   TGUSLTokenKind.PercentAssign:begin
    Assignment.Operator_:=TGUSLAssignmentOperator.Modulo;
   end;
   TGUSLTokenKind.AmpersandAssign:begin
    Assignment.Operator_:=TGUSLAssignmentOperator.BitAnd;
   end;
   TGUSLTokenKind.PipeAssign:begin
    Assignment.Operator_:=TGUSLAssignmentOperator.BitOr;
   end;
   TGUSLTokenKind.CaretAssign:begin
    Assignment.Operator_:=TGUSLAssignmentOperator.BitXor;
   end;
   TGUSLTokenKind.ShiftLeftAssign:begin
    Assignment.Operator_:=TGUSLAssignmentOperator.ShiftLeft;
   end;
   TGUSLTokenKind.ShiftRightAssign:begin
    Assignment.Operator_:=TGUSLAssignmentOperator.ShiftRight;
   end;
   else begin
    Assignment.Operator_:=TGUSLAssignmentOperator.Assign;
   end;
  end;

  Assignment.Target:=Target;

  // Parse the right-hand side recursively so assignments associate to the right.
  Assignment.Value:=ParseAssignment;
  result:=Assignment;
 end else begin
  result:=Target;
 end;

end;

// Parse the conditional expression and its two alternatives.
function TGUSLParser.ParseConditional:TGUSLExpression;
var Token:TGUSLToken;
    Conditional:TGUSLConditional;
    Condition:TGUSLExpression;
begin

 Condition:=ParseBinary(-1);
 Token:=Current;

 if Accept(TGUSLTokenKind.Question) then begin
  Conditional:=TGUSLConditional(Node(TGUSLConditional.Create,Token.Position));
  Conditional.Condition:=Condition;
  Conditional.IfTrue:=ParseExpression;
  Expect(TGUSLTokenKind.Colon,'":" of "?:"');
  Conditional.IfFalse:=ParseConditional;
  result:=Conditional;
 end else begin
  result:=Condition;
 end;

end;

// The levels from the loosest: || && | ^ & (== !=) (< <= > >=) (<< >>) (+ -) (* / %)
function TGUSLParser.ParseBinary(const aLevel:TGUSLInt32):TGUSLExpression;
var Token:TGUSLToken;
    Binary:TGUSLBinary;
    Left:TGUSLExpression;
    Operator_:TGUSLBinaryOperator;
    Found:boolean;
begin

 if aLevel>9 then begin
  result:=ParseUnary;
  exit;
 end;

 // Parse the left operand at the next tighter precedence level.
 Left:=ParseBinary(aLevel+1);

 repeat

  Token:=Current;
  Found:=true;
  Operator_:=TGUSLBinaryOperator.Add;

  case aLevel of
   -1:begin
    if Token.Kind=TGUSLTokenKind.OrOr then begin
     Operator_:=TGUSLBinaryOperator.LogicalOr;
    end else begin
     Found:=false;
    end;
   end;
   0:begin
    if Token.Kind=TGUSLTokenKind.XorXor then begin
     Operator_:=TGUSLBinaryOperator.LogicalXor;
    end else begin
     Found:=false;
    end;
   end;
   1:begin
    if Token.Kind=TGUSLTokenKind.AndAnd then begin
     Operator_:=TGUSLBinaryOperator.LogicalAnd;
    end else begin
     Found:=false;
    end;
   end;
   2:begin
    if Token.Kind=TGUSLTokenKind.Pipe then begin
     Operator_:=TGUSLBinaryOperator.BitOr;
    end else begin
     Found:=false;
    end;
   end;
   3:begin
    if Token.Kind=TGUSLTokenKind.Caret then begin
     Operator_:=TGUSLBinaryOperator.BitXor;
    end else begin
     Found:=false;
    end;
   end;
   4:begin
    if Token.Kind=TGUSLTokenKind.Ampersand then begin
     Operator_:=TGUSLBinaryOperator.BitAnd;
    end else begin
     Found:=false;
    end;
   end;
   5:begin
    if Token.Kind=TGUSLTokenKind.Equal then begin
     Operator_:=TGUSLBinaryOperator.Equal;
    end else if Token.Kind=TGUSLTokenKind.NotEqual then begin
     Operator_:=TGUSLBinaryOperator.NotEqual;
    end else begin
     Found:=false;
    end;
   end;
   6:begin
    if Token.Kind=TGUSLTokenKind.Less then begin
     Operator_:=TGUSLBinaryOperator.Less;
    end else if Token.Kind=TGUSLTokenKind.LessEqual then begin
     Operator_:=TGUSLBinaryOperator.LessEqual;
    end else if Token.Kind=TGUSLTokenKind.Greater then begin
     Operator_:=TGUSLBinaryOperator.Greater;
    end else if Token.Kind=TGUSLTokenKind.GreaterEqual then begin
     Operator_:=TGUSLBinaryOperator.GreaterEqual;
    end else begin
     Found:=false;
    end;
   end;
   7:begin
    if Token.Kind=TGUSLTokenKind.ShiftLeft then begin
     Operator_:=TGUSLBinaryOperator.ShiftLeft;
    end else if Token.Kind=TGUSLTokenKind.ShiftRight then begin
     Operator_:=TGUSLBinaryOperator.ShiftRight;
    end else begin
     Found:=false;
    end;
   end;
   8:begin
    if Token.Kind=TGUSLTokenKind.Plus then begin
     Operator_:=TGUSLBinaryOperator.Add;
    end else if Token.Kind=TGUSLTokenKind.Minus then begin
     Operator_:=TGUSLBinaryOperator.Subtract;
    end else begin
     Found:=false;
    end;
   end;
   else begin
    if Token.Kind=TGUSLTokenKind.Star then begin
     Operator_:=TGUSLBinaryOperator.Multiply;
    end else if Token.Kind=TGUSLTokenKind.Slash then begin
     Operator_:=TGUSLBinaryOperator.Divide;
    end else if Token.Kind=TGUSLTokenKind.Percent then begin
     Operator_:=TGUSLBinaryOperator.Modulo;
    end else begin
     Found:=false;
    end;
   end;
  end;

  // An operator of this level takes what came so far as its left side, so that they bind from the left
  if Found then begin
   inc(fIndex);
   Binary:=TGUSLBinary(Node(TGUSLBinary.Create,Token.Position));
   Binary.Operator_:=Operator_;
   Binary.Left:=Left;
   Binary.Right:=ParseBinary(aLevel+1);
   Binary.MatrixProduct:=false;
   Left:=Binary;
  end;

 until not Found;
 result:=Left;

end;

// Parse a prefix operator and its operand.
function TGUSLParser.ParseUnary:TGUSLExpression;
var Token:TGUSLToken;
    Unary:TGUSLUnary;
begin

 Token:=Current;

 if Token.Kind in [TGUSLTokenKind.Minus,TGUSLTokenKind.Plus,TGUSLTokenKind.Bang,TGUSLTokenKind.Tilde,TGUSLTokenKind.Increment,
                   TGUSLTokenKind.Decrement] then begin
  inc(fIndex);
  Unary:=TGUSLUnary(Node(TGUSLUnary.Create,Token.Position));

  case Token.Kind of
   TGUSLTokenKind.Minus:begin
    Unary.Operator_:=TGUSLUnaryOperator.Negate;
   end;
   TGUSLTokenKind.Plus:begin
    Unary.Operator_:=TGUSLUnaryOperator.Plus;
   end;
   TGUSLTokenKind.Bang:begin
    Unary.Operator_:=TGUSLUnaryOperator.Invert;
   end;
   TGUSLTokenKind.Tilde:begin
    Unary.Operator_:=TGUSLUnaryOperator.BitNot;
   end;
   TGUSLTokenKind.Increment:begin
    Unary.Operator_:=TGUSLUnaryOperator.PreIncrement;
   end;
   else begin
    Unary.Operator_:=TGUSLUnaryOperator.PreDecrement;
   end;
  end;

  Unary.Operand:=ParseUnary;
  result:=Unary;
 end else begin
  result:=ParsePostfix;
 end;

end;

// Attach member access, indexing and postfix operators to the primary expression.
function TGUSLParser.ParsePostfix:TGUSLExpression;
var Token:TGUSLToken;
    Member:TGUSLMember;
    Call:TGUSLCall;
    Index_:TGUSLIndex;
    Unary:TGUSLUnary;
begin

 // Attach successive postfix operators to the preceding expression.
 result:=ParsePrimary;

 repeat

  Token:=Current;

  case Token.Kind of
   TGUSLTokenKind.Dot:begin
    inc(fIndex);
    if (Current.Text='length') and (PeekKind(1)=TGUSLTokenKind.LeftParenthesis) then begin
     inc(fIndex,2);
     Expect(TGUSLTokenKind.RightParenthesis,'length() takes no arguments');
     Call:=TGUSLCall(Node(TGUSLCall.Create,Token.Position));
     Call.Kind:=TGUSLCallKind.ArrayLength;
     Call.Name:='length';
     Call.ResizeArguments(1);
     Call.Arguments[0]:=result;
     result:=Call;
     continue;
    end;
    Member:=TGUSLMember(Node(TGUSLMember.Create,Token.Position));
    Member.Target:=result;
    Member.Name:=Expect(TGUSLTokenKind.Identifier,'A member after "."').Text;
    Member.Count:=0;
    Member.MemberIndex:=-1;
    result:=Member;
   end;
   TGUSLTokenKind.LeftBracket:begin
    inc(fIndex);
    Index_:=TGUSLIndex(Node(TGUSLIndex.Create,Token.Position));
    Index_.Target:=result;
    Index_.Index:=ParseExpression;
    Expect(TGUSLTokenKind.RightBracket,'"]"');
    if (Current.Kind=TGUSLTokenKind.LeftParenthesis) and (Index_.Target is TGUSLNameExpression) then begin
     Call:=ParseCall(TGUSLNameExpression(Index_.Target).Name,Token.Position);
     Call.Selector:=Index_.Index;
     result:=Call;
    end else begin
     result:=Index_;
    end;
   end;
   TGUSLTokenKind.Increment,TGUSLTokenKind.Decrement:begin
    inc(fIndex);
    Unary:=TGUSLUnary(Node(TGUSLUnary.Create,Token.Position));

    if Token.Kind=TGUSLTokenKind.Increment then begin
     Unary.Operator_:=TGUSLUnaryOperator.PostIncrement;
    end else begin
     Unary.Operator_:=TGUSLUnaryOperator.PostDecrement;
    end;

    Unary.Operand:=result;
    result:=Unary;
   end;
   else begin
    break;
   end;
  end;

 until false;

end;

// The arguments of a call, each perhaps with its name before a colon
function TGUSLParser.ParseCall(const aName:TGUSLUTF8String;const aPosition:TGUSLPosition):TGUSLCall;
var Count:TGUSLInt32;
begin

 result:=TGUSLCall(Node(TGUSLCall.Create,aPosition));
 result.Name:=aName;
 result.Kind:=TGUSLCallKind.Unresolved;
 result.Callee:=nil;
 result.Builtin:=-1;
 Expect(TGUSLTokenKind.LeftParenthesis,'"("');
 Count:=0;

 if Current.Kind<>TGUSLTokenKind.RightParenthesis then begin
  repeat

   result.ResizeArguments(Count+1);
   result.ArgumentNames[Count]:='';

   if (Current.Kind=TGUSLTokenKind.Identifier) and (PeekKind(1)=TGUSLTokenKind.Colon) then begin
    result.ArgumentNames[Count]:=Current.Text;
    inc(fIndex,2);
   end else if (Count>0) and (length(result.ArgumentNames[Count-1])>0) then begin
    Fail('An argument without its name after one with a name');
   end;

   result.Arguments[Count]:=ParseAssignment;
   inc(Count);

  until not Accept(TGUSLTokenKind.Comma);
 end;

 Expect(TGUSLTokenKind.RightParenthesis,'")" after the arguments');

end;

// Parse a literal, name, call or parenthesized expression.
function TGUSLParser.ParsePrimary:TGUSLExpression;
var Token:TGUSLToken;
    Literal:TGUSLLiteral;
    Name:TGUSLNameExpression;
    TypeArgument:TGUSLUTF8String;
    ArrayLength:TGUSLInt32;
    InnerLengths:TGUSLInt32DynamicArray;
    Call:TGUSLCall;
begin

 Token:=Current;

 case Token.Kind of
  TGUSLTokenKind.IntLiteral:begin
   inc(fIndex);
   Literal:=TGUSLLiteral(Node(TGUSLLiteral.Create,Token.Position));
   Literal.Kind:=TGUSLLiteralKind.Int;
   Literal.IntValue:=Token.IntValue;
   Literal.FloatValue:=Token.IntValue;
   result:=Literal;
  end;
  TGUSLTokenKind.UIntLiteral:begin
   inc(fIndex);
   Literal:=TGUSLLiteral(Node(TGUSLLiteral.Create,Token.Position));
   Literal.Kind:=TGUSLLiteralKind.UInt;
   Literal.IntValue:=Token.IntValue;
   Literal.FloatValue:=Token.IntValue;
   result:=Literal;
  end;
  TGUSLTokenKind.Int64Literal,TGUSLTokenKind.UInt64Literal:begin
   inc(fIndex);
   Literal:=TGUSLLiteral(Node(TGUSLLiteral.Create,Token.Position));
   if Token.Kind=TGUSLTokenKind.Int64Literal then begin
    Literal.Kind:=TGUSLLiteralKind.Int64_;
   end else begin
    Literal.Kind:=TGUSLLiteralKind.UInt64_;
   end;
   Literal.IntValue:=Token.IntValue;
   result:=Literal;
  end;
  TGUSLTokenKind.FloatLiteral,TGUSLTokenKind.DoubleLiteral:begin
   inc(fIndex);
   Literal:=TGUSLLiteral(Node(TGUSLLiteral.Create,Token.Position));
   if Token.Kind=TGUSLTokenKind.DoubleLiteral then begin
    Literal.Kind:=TGUSLLiteralKind.Double_;
   end else begin
    Literal.Kind:=TGUSLLiteralKind.Float;
   end;
   Literal.FloatValue:=Token.FloatValue;
   result:=Literal;
  end;
  TGUSLTokenKind.KeywordTrue,TGUSLTokenKind.KeywordFalse:begin
   inc(fIndex);
   Literal:=TGUSLLiteral(Node(TGUSLLiteral.Create,Token.Position));
   Literal.Kind:=TGUSLLiteralKind.Bool;
   Literal.BoolValue:=Token.Kind=TGUSLTokenKind.KeywordTrue;
   result:=Literal;
  end;
  TGUSLTokenKind.LeftParenthesis:begin
   inc(fIndex);
   result:=ParseExpression;
   Expect(TGUSLTokenKind.RightParenthesis,'")"');
  end;

  // An identifier followed by parentheses starts a call.
  TGUSLTokenKind.Identifier:begin
   inc(fIndex);

   if ((Token.Text='load') or (Token.Text='store')) and
      (((Current.Kind=TGUSLTokenKind.Less) and (PeekKind(1)=TGUSLTokenKind.Identifier)) and
       ((PeekKind(2)=TGUSLTokenKind.Greater) and (PeekKind(3)=TGUSLTokenKind.LeftParenthesis))) then begin
    inc(fIndex);
    TypeArgument:=Current.Text;
    inc(fIndex,2);
    Call:=ParseCall(Token.Text,Token.Position);
    Call.TypeArgument:=TypeArgument;
    result:=Call;
   end else if (Current.Kind=TGUSLTokenKind.LeftBracket) and ArrayConstructorAhead(Token.Text) then begin
    inc(fIndex);
    if Current.Kind=TGUSLTokenKind.RightBracket then begin
     ArrayLength:=-1;
    end else begin
     ArrayLength:=PositiveLiteral;
    end;
    inc(fIndex);
    InnerLengths:=ParseInnerLengths(true);
    Call:=ParseCall(Token.Text,Token.Position);
    Call.ArrayLength:=ArrayLength;
    Call.InnerLengths:=InnerLengths;
    result:=Call;
   end else if Current.Kind=TGUSLTokenKind.LeftParenthesis then begin
    result:=ParseCall(Token.Text,Token.Position);
   end else begin
    Name:=TGUSLNameExpression(Node(TGUSLNameExpression.Create,Token.Position));
    Name.Name:=Token.Text;
    Name.Variable:=nil;
    result:=Name;
   end;
  end;
  else begin
   Fail('An expression expected, '+String(GUSLTokenKindText(Token.Kind))+' found');
   result:=nil;
  end;
 end;

end;

function GUSLParse(const aSource,aModule:TGUSLUTF8String;const aArena:TGUSLArena;const aDiagnostics:TGUSLDiagnostics):TGUSLModule;
var Parser:TGUSLParser;
    Tokens:TGUSLTokens;
begin
 Tokens:=GUSLTokenize(aSource,aModule);
 Parser:=TGUSLParser.Create(Tokens,aArena,aModule);
 try
  Parser.fDiagnostics:=aDiagnostics;
  result:=Parser.ParseModule;
  result.Tokens:=Tokens;
 finally
  FreeAndNil(Parser);
 end;
end;

function GUSLParseFunction(const aModule:TGUSLModule;const aFirstToken:TGUSLInt32;const aArena:TGUSLArena):TGUSLFunction;
var Parser:TGUSLParser;
    Declaration:TGUSLDeclaration;
    Variable:TGUSLVariable;
    Index:TGUSLInt32;
    First:TGUSLPosition;
begin
 Parser:=TGUSLParser.Create(aModule.Tokens,aArena,aModule.Name);
 try
  Parser.fParsedModule:=aModule;
  First:=aModule.Tokens[aFirstToken].Position;
  for Declaration in aModule.Constants do begin
   if (Declaration.Position.Line>First.Line) or ((Declaration.Position.Line=First.Line) and (Declaration.Position.Column>=First.Column)) then begin
    break;
   end;
   for Index:=0 to length(Declaration.Variables)-1 do begin
    Variable:=Declaration.Variables[Index];
    if Declaration.IsConst then begin
     Parser.RememberConstant(Variable.Name,Declaration.TypeName,Declaration.Initializers[Index]);
    end else begin
     Parser.RememberConstant(Variable.Name,'',nil);
    end;
   end;
  end;
  result:=Parser.ParseFunctionAt(aFirstToken);
 finally
  FreeAndNil(Parser);
 end;
end;

end.
