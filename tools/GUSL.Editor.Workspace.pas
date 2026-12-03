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

unit GUSL.Editor.Workspace;
{$i GUSL.inc}

// Import resolution, compiler diagnostics and source navigation across live editor buffers.

interface

uses Classes,SysUtils,Contnrs,fpjson,GUSL.Types,GUSL.Editor.Document,
     GUSL.ShaderLanguage.Types,GUSL.ShaderLanguage.Lexer;

type { TGUSLEditorWorkspace }

     TGUSLEditorWorkspace=class
      private
       fDocuments:TObjectList;
       fContext:TList;
       fUsedDocuments:TList;
       fModules,fPaths,fRoots:TStringList;
       fSettings:TJSONObject;
       fOptions:TGUSLOptions;
       fTarget:TGUSLTarget;
       fCheckBackend:boolean;
       fDiagnostics:TGUSLDiagnostics;
       procedure Prepare(const aDocument:TGUSLEditorDocument);
       function ModuleSource(const aName:TGUSLUTF8String;out aSource:TGUSLUTF8String):boolean;
       function LoadFile(const aFileName:string):TGUSLEditorDocument;
       function SymbolAt(const aDocument:TGUSLEditorDocument;const aIndex:integer;
                         out aSymbol:TGUSLEditorSymbol;out aOrigin:TGUSLEditorDocument):boolean;
       function ReceiverType(const aDocument:TGUSLEditorDocument;const aDot:integer):string;
      public
       constructor Create;
       destructor Destroy; override;
       // Looks up a document by URI, including a file already loaded through an import.
       function Document(const aURI:string;const aCreate:boolean):TGUSLEditorDocument;
       // Copies compiler and search-path settings from the client.
       procedure Configure(const aSettings:TJSONObject);
       // Checks all open entry points against the current versions of their imports.
       function Diagnostics:TJSONObject;
       // Returns the source information requested by one editor feature.
       function Query(const aMethod:string;const aDocument:TGUSLEditorDocument;const aPosition:TJSONObject):TJSONData;
       property Roots:TStringList read fRoots;
     end;

implementation

uses URIParser,GUSL.SPIRV.Registry,GUSL.ShaderLanguage,GUSL.ShaderLanguage.Checker,GUSL.ShaderLanguage.Syntax,
     GUSL.ShaderLanguage.RayTracing;

function Matches(const aPattern,aText:string):boolean;
var PatternIndex,TextIndex,Star,Resume:integer;
begin
 PatternIndex:=1;
 TextIndex:=1;
 Star:=0;
 Resume:=0;
 while TextIndex<=length(aText) do begin
  if (PatternIndex<=length(aPattern)) and (aPattern[PatternIndex]='*') then begin
   Star:=PatternIndex;
   inc(PatternIndex);
   Resume:=TextIndex;
  end else if (PatternIndex<=length(aPattern)) and
              ((aPattern[PatternIndex]='?') or (aPattern[PatternIndex]=aText[TextIndex])) then begin
   inc(PatternIndex);
   inc(TextIndex);
  end else if Star>0 then begin
   PatternIndex:=Star+1;
   inc(Resume);
   TextIndex:=Resume;
  end else begin
   result:=false;
   exit;
  end;
 end;
 while (PatternIndex<=length(aPattern)) and (aPattern[PatternIndex]='*') do begin
  inc(PatternIndex);
 end;
 result:=PatternIndex>length(aPattern);
end;

{ TGUSLEditorWorkspace }

constructor TGUSLEditorWorkspace.Create;
begin
 inherited Create;
 fDocuments:=TObjectList.Create(true);
 fContext:=TList.Create;
 fUsedDocuments:=TList.Create;
 fModules:=TStringList.Create;
 fModules.CaseSensitive:=true;
 fRoots:=TStringList.Create;
 fPaths:=TStringList.Create;
 fSettings:=TJSONObject.Create;
 fDiagnostics:=TGUSLDiagnostics.Create;
end;

destructor TGUSLEditorWorkspace.Destroy;
begin
 FreeAndNil(fDiagnostics);
 FreeAndNil(fSettings);
 FreeAndNil(fPaths);
 FreeAndNil(fRoots);
 FreeAndNil(fModules);
 FreeAndNil(fUsedDocuments);
 FreeAndNil(fContext);
 FreeAndNil(fDocuments);
 inherited Destroy;
end;

procedure TGUSLEditorWorkspace.Configure(const aSettings:TJSONObject);
begin
 FreeAndNil(fSettings);
 if assigned(aSettings) then begin
  fSettings:=TJSONObject(aSettings.Clone);
 end else begin
  fSettings:=TJSONObject.Create;
 end;
end;

function TGUSLEditorWorkspace.Document(const aURI:string;const aCreate:boolean):TGUSLEditorDocument;
var Index:integer;
    FileName:string;
begin
 if not URIToFilename(aURI,FileName) then begin
  FileName:='';
 end;
 for Index:=0 to fDocuments.Count-1 do begin
  result:=TGUSLEditorDocument(fDocuments[Index]);
  if (result.URI=aURI) or ((FileName<>'') and SameFileName(result.FileName,FileName)) then begin
   exit;
  end;
 end;
 result:=nil;
 if aCreate then begin
  result:=TGUSLEditorDocument.Create(aURI,FileName);
  fDocuments.Add(result);
 end;
end;

function TGUSLEditorWorkspace.LoadFile(const aFileName:string):TGUSLEditorDocument;
var Stream:TFileStream;
    Source,URI:string;
begin
 URI:=FilenameToURI(ExpandFileName(aFileName));
 result:=Document(URI,false);
 if assigned(result) and result.Open then begin
  exit;
 end;
 result:=nil;
 if FileExists(aFileName) then begin
  try
   Stream:=TFileStream.Create(aFileName,fmOpenRead or fmShareDenyNone);
   try
    SetLength(Source,Stream.Size);
    if length(Source)>0 then begin
     Stream.ReadBuffer(Source[1],length(Source));
    end;
   finally
    FreeAndNil(Stream);
   end;
   result:=Document(URI,true);
   if (result.Source<>Source) or (length(result.Tokens)=0) then begin
    result.Update(Source);
   end;
  except
   on EStreamError do begin
    result:=nil;
   end;
  end;
 end;
end;

procedure TGUSLEditorWorkspace.Prepare(const aDocument:TGUSLEditorDocument);
var Root,Pattern,RelativeName,SearchPath,ModuleName:string;
    Profiles,ModulePaths:TJSONArray;
    Profile:TJSONObject;
    RootIndex,RootLength,Index,PathIndex,DocumentIndex:TGUSLInt32;
    Parent,Imported:TGUSLEditorDocument;

 procedure Apply(const aSettings:TJSONObject);
 var Target,Version:string;
     PushLimit:TGUSLInt64;
     Capability:TGUSLCapability;
     GLSLVersion:TGUSLGLSLVersion;
     SPIRVVersion:TGUSLSPIRVVersion;
     Caps:TJSONArray;
     CapIndex:integer;
 begin
  Target:=LowerCase(aSettings.Get('target',''));
  if Target<>'' then begin
   fCheckBackend:=Target<>'auto';
   if Target='metal' then begin
    fTarget:=TGUSLTarget.Metal;
   end else if Target='glsl' then begin
    fTarget:=TGUSLTarget.GLSL;
   end else begin
    fTarget:=TGUSLTarget.SPIRV;
   end;
  end;
  Version:=aSettings.Get('spirvVersion','');
  for SPIRVVersion:=low(SPIRVVersion) to high(SPIRVVersion) do begin
   if Version=('1.'+IntToStr(GUSLSPIRVVersions[SPIRVVersion] mod 10)) then begin
    fOptions.Version:=SPIRVVersion;
    break;
   end;
  end;
  for GLSLVersion:=low(GLSLVersion) to high(GLSLVersion) do begin
   if aSettings.Get('glslVersion',0)=GUSLGLSLVersions[GLSLVersion] then begin
    fOptions.GLSLVersion:=GLSLVersion;
   end;
  end;
  fOptions.GLSLCompatibility:=aSettings.Get('glslCompatibility',fOptions.GLSLCompatibility);
  fOptions.ParamsAsPushConstants:=aSettings.Get('paramsAsPushConstants',fOptions.ParamsAsPushConstants);
  PushLimit:=aSettings.Get('autoParamPushLimit',TGUSLInt64(fOptions.AutoParamPushLimit));
  if (PushLimit>=0) and (PushLimit<=high(TGUSLUInt32)) then begin
   fOptions.AutoParamPushLimit:=TGUSLUInt32(PushLimit);
  end;
  Caps:=aSettings.Get('capabilities',TJSONArray(nil));
  if assigned(Caps) then begin
   fOptions.Capabilities:=[];
   fOptions.SPIRVCapabilities:=nil;
   for CapIndex:=0 to Caps.Count-1 do begin
    GUSLEnableSPIRVCapability(fOptions,Caps.Strings[CapIndex]);
    for Capability:=low(Capability) to high(Capability) do begin
     if SameText(Caps.Strings[CapIndex],GUSLCapabilityText(Capability)) then begin
      Include(fOptions.Capabilities,Capability);
     end;
    end;
   end;
  end;
  if aSettings.Find('modulePaths') is TJSONArray then begin
   ModulePaths:=aSettings.Arrays['modulePaths'];
  end;
 end;

begin

 fContext.Clear;
 fModules.Clear;
 fPaths.Clear;
 fOptions:=TGUSLOptions.Default;
 fOptions.Version:=TGUSLSPIRVVersion.SPIRV16;
 fOptions.GLSLVersion:=TGUSLGLSLVersion.GLSL460;
 fOptions.Capabilities:=[low(TGUSLCapability)..high(TGUSLCapability)];
 for Index:=0 to high(GUSLRegistryEnums) do begin
  if TGUSLUTF8String(GUSLRegistryEnums[Index].Group)='Capability' then begin
   PathIndex:=length(fOptions.SPIRVCapabilities);
   SetLength(fOptions.SPIRVCapabilities,PathIndex+1);
   fOptions.SPIRVCapabilities[PathIndex]:=GUSLRegistryEnums[Index].Code;
  end;
 end;
 fOptions.ModuleSource:=ModuleSource;
 fTarget:=TGUSLTarget.SPIRV;
 fCheckBackend:=false;
 ModulePaths:=nil;

 // In a multi-root workspace relative module paths belong to the shader's own root.
 Root:=ExtractFileDir(aDocument.FileName);
 RelativeName:=ExtractFileName(aDocument.FileName);
 RootLength:=0;
 for RootIndex:=0 to fRoots.Count-1 do begin
  SearchPath:=IncludeTrailingPathDelimiter(fRoots[RootIndex]);
  if (length(SearchPath)>RootLength) and SameFileName(copy(aDocument.FileName,1,length(SearchPath)),SearchPath) then begin
   RootLength:=length(SearchPath);
   Root:=fRoots[RootIndex];
   RelativeName:=StringReplace(copy(aDocument.FileName,length(SearchPath)+1,MaxInt),PathDelim,'/',[rfReplaceAll]);
  end;
 end;
 Apply(fSettings);
 Profiles:=fSettings.Get('profiles',TJSONArray(nil));
 if assigned(Profiles) then begin
  for Index:=0 to Profiles.Count-1 do begin
   if Profiles.Items[Index] is TJSONObject then begin
    Profile:=Profiles.Objects[Index];
    Pattern:=Profile.Get('pattern','');
    if Matches(Pattern,RelativeName) or Matches(Pattern,ExtractFileName(aDocument.FileName)) then begin
     Apply(Profile);
    end;
   end;
  end;
 end;
 if assigned(ModulePaths) then begin
  for Index:=0 to ModulePaths.Count-1 do begin
   SearchPath:=ModulePaths.Strings[Index];
   if (ExtractFileDrive(SearchPath)='') and (copy(SearchPath,1,1)<>PathDelim) then begin
    SearchPath:=IncludeTrailingPathDelimiter(Root)+SearchPath;
   end;
   fPaths.Add(SearchPath);
  end;
 end;
 fPaths.Add(Root);

 // Resolve by import name exactly as the checker does. Open buffers win over disk at the same path.
 fContext.Add(aDocument);
 DocumentIndex:=0;
 while DocumentIndex<fContext.Count do begin
  Parent:=TGUSLEditorDocument(fContext[DocumentIndex]);
  inc(DocumentIndex);
  for ModuleName in Parent.Imports do begin
   if fModules.IndexOf(ModuleName)>=0 then begin
    continue;
   end;
   Imported:=nil;
   for PathIndex:=-1 to fPaths.Count-1 do begin
    if PathIndex<0 then begin
     SearchPath:=ExtractFileDir(Parent.FileName);
    end else begin
     SearchPath:=fPaths[PathIndex];
    end;
    if SearchPath<>'' then begin
     Imported:=LoadFile(IncludeTrailingPathDelimiter(SearchPath)+ModuleName+'.gusl');
     if assigned(Imported) then begin
      break;
     end;
    end;
   end;
   if assigned(Imported) then begin
    fModules.AddObject(ModuleName,Imported);
    if fContext.IndexOf(Imported)<0 then begin
     fContext.Add(Imported);
    end;
   end;
  end;
 end;

end;

function TGUSLEditorWorkspace.ModuleSource(const aName:TGUSLUTF8String;out aSource:TGUSLUTF8String):boolean;
var Index:integer;
begin
 Index:=fModules.IndexOf(aName);
 result:=Index>=0;
 if result then begin
  aSource:=TGUSLEditorDocument(fModules.Objects[Index]).Source;
 end;
end;

function TGUSLEditorWorkspace.Diagnostics:TJSONObject;
var Index,ModuleIndex,DiagnosticIndex:integer;
    Shader,Origin:TGUSLEditorDocument;
    Compiler:TGUSLCompiler;
    Checked:TGUSLProgram;
    MessageText,ModuleName:string;
    Position:TGUSLPosition;
    Items:TJSONArray;
    Item:TJSONObject;
    ContextIndex,IssueIndex:TGUSLInt32;
    Issues:TGUSLDiagnostics;
begin

 result:=TJSONObject.Create;
 fUsedDocuments.Clear;
 for Index:=0 to fDocuments.Count-1 do begin
  Shader:=TGUSLEditorDocument(fDocuments[Index]);
  if not Shader.Open then begin
   continue;
  end;
  if not assigned(result.Find(Shader.URI)) then begin
   result.Add(Shader.URI,TJSONArray.Create);
  end;

  Origin:=Shader;
  Position:=Shader.ErrorPosition;
  MessageText:=Shader.ParseError;
  ModuleName:='';
  fDiagnostics.Clear;
  Issues:=Shader.ParseDiagnostics;
  if (MessageText='') and Shader.HasEntry then begin
   Issues:=fDiagnostics;
   Prepare(Shader);
   for ContextIndex:=0 to fContext.Count-1 do begin
    if fUsedDocuments.IndexOf(fContext[ContextIndex])<0 then begin
     fUsedDocuments.Add(fContext[ContextIndex]);
    end;
   end;
   try
    Checked:=GUSLCheck(Shader.Source,fOptions,fTarget,fDiagnostics);
    try
     Shader.IndexModule(Checked.Modules[0]);
    finally
     Checked.Free;
    end;
   except
    on Error:EGUSLError do begin
     fDiagnostics.Add(Error);
    end;
   end;
   if fCheckBackend and (fDiagnostics.Count=0) then begin
    Compiler:=TGUSLCompiler.Create;
    try
     Compiler.Version:=fOptions.Version;
     Compiler.GLSLVersion:=fOptions.GLSLVersion;
     Compiler.GLSLCompatibility:=fOptions.GLSLCompatibility;
     Compiler.ParamsAsPushConstants:=fOptions.ParamsAsPushConstants;
     Compiler.AutoParamPushLimit:=fOptions.AutoParamPushLimit;
     Compiler.Capabilities:=fOptions.Capabilities;
     Compiler.SPIRVCapabilities:=fOptions.SPIRVCapabilities;
     Compiler.ModuleSource:=ModuleSource;
     if not Compiler.Compile(Shader.Source,fTarget) then begin
      MessageText:=Compiler.ErrorMessage;
      ModuleName:=Compiler.ErrorModule;
      Position:=TGUSLPosition.Create(Compiler.ErrorLine,Compiler.ErrorColumn);
     end;
    finally
     Compiler.Free;
    end;
   end;
  end;

  for IssueIndex:=0 to Issues.Count do begin
   if IssueIndex<Issues.Count then begin
    Position:=Issues[IssueIndex].Position;
    ModuleName:=Issues[IssueIndex].Module;
    MessageText:=Issues[IssueIndex].MessageText;
   end else if (Issues.Count>0) or (MessageText='') then begin
    break;
   end;
   Origin:=Shader;
   ModuleIndex:=fModules.IndexOf(ModuleName);
   if (ModuleName<>'') and (ModuleIndex>=0) then begin
    Origin:=TGUSLEditorDocument(fModules.Objects[ModuleIndex]);
   end;
   if Position.Line<1 then begin
    Position:=TGUSLPosition.Create(1,1);
   end;
   Items:=result.Get(Origin.URI,TJSONArray(nil));
   if not assigned(Items) then begin
    Items:=TJSONArray.Create;
    result.Add(Origin.URI,Items);
   end;
   Item:=TJSONObject.Create(['range',Origin.RangeJSON(Position,1),'message',MessageText,'severity',1,'source','gusl']);
   // Several open shaders can reach the same invalid import.
   DiagnosticIndex:=0;
   while (DiagnosticIndex<Items.Count) and (Items.Items[DiagnosticIndex].AsJSON<>Item.AsJSON) do begin
    inc(DiagnosticIndex);
   end;
   if DiagnosticIndex=Items.Count then begin
    Items.Add(Item);
   end else begin
    Item.Free;
   end;
  end;
 end;

 // A closed buffer may still be needed by another open shader through an import.
 fModules.Clear;
 fContext.Clear;
 for Index:=fDocuments.Count-1 downto 0 do begin
  Shader:=TGUSLEditorDocument(fDocuments[Index]);
  if (not Shader.Open) and (fUsedDocuments.IndexOf(Shader)<0) then begin
   fDocuments.Delete(Index);
  end;
 end;
 fUsedDocuments.Clear;

end;

function TGUSLEditorWorkspace.ReceiverType(const aDocument:TGUSLEditorDocument;const aDot:integer):string;
var Index,Depth,Indices,DocumentIndex:integer;
    Closing,Opening:TGUSLTokenKind;
    Symbol,Declaration:TGUSLEditorSymbol;
    Origin:TGUSLEditorDocument;
    Element:string;
begin
 result:='';
 Index:=aDot-1;
 Indices:=0;
 while (Index>=0) and (aDocument.Tokens[Index].Kind in [TGUSLTokenKind.RightBracket,TGUSLTokenKind.RightParenthesis]) do begin
  Closing:=aDocument.Tokens[Index].Kind;
  if Closing=TGUSLTokenKind.RightBracket then begin
   inc(Indices);
   Opening:=TGUSLTokenKind.LeftBracket;
  end else begin
   Opening:=TGUSLTokenKind.LeftParenthesis;
  end;
  Depth:=1;
  dec(Index);
  while (Index>=0) and (Depth>0) do begin
   if aDocument.Tokens[Index].Kind=Opening then begin
    dec(Depth);
   end else if aDocument.Tokens[Index].Kind=Closing then begin
    inc(Depth);
   end;
   dec(Index);
  end;
 end;
 if (Index>=3) and (((aDocument.Tokens[Index].Kind=TGUSLTokenKind.Greater) and
    (aDocument.Tokens[Index-2].Kind=TGUSLTokenKind.Less)) and (aDocument.Tokens[Index-3].Text='load')) then begin
  result:=aDocument.Tokens[Index-1].Text;
 end else if SymbolAt(aDocument,Index,Symbol,Origin) then begin
  if Symbol.Kind=5 then begin
   result:=Symbol.Name;
  end else begin
   result:=Symbol.TypeName;
  end;
  if Indices<Symbol.ArrayRank then begin
   result:='';
   exit;
  end;
  dec(Indices,Symbol.ArrayRank);
 end;

 // Each remaining subscript through a named buffer reference yields its declared element type.
 while (Indices>0) and (result<>'') do begin
  Element:='';
  for DocumentIndex:=0 to fContext.Count-1 do begin
   for Declaration in TGUSLEditorDocument(fContext[DocumentIndex]).Symbols do begin
    if (Declaration.Kind=5) and (Declaration.Name=result) then begin
     Element:=Declaration.TypeName;
     break;
    end;
   end;
   if Element<>'' then begin
    break;
   end;
  end;
  if Element='' then begin
   break;
  end;
  result:=Element;
  dec(Indices);
 end;
end;

function TGUSLEditorWorkspace.SymbolAt(const aDocument:TGUSLEditorDocument;const aIndex:integer;
                                       out aSymbol:TGUSLEditorSymbol;out aOrigin:TGUSLEditorDocument):boolean;
var DocumentIndex,SymbolIndex:integer;
    Name,Owner:string;
    Token:TGUSLToken;
    Candidate:TGUSLEditorSymbol;
    HasLocal:boolean;
begin

 result:=false;
 if (aIndex<0) or (aIndex>=length(aDocument.Tokens)) then begin
  exit;
 end;
 Token:=aDocument.Tokens[aIndex];
 Name:=Token.Text;
 Owner:='';
 if (aIndex>0) and (aDocument.Tokens[aIndex-1].Kind=TGUSLTokenKind.Dot) then begin
  Owner:=ReceiverType(aDocument,aIndex-1);
  if Owner='' then begin
   exit;
  end;
 end;

 HasLocal:=false;
 for DocumentIndex:=0 to fContext.Count-1 do begin
  for SymbolIndex:=0 to length(TGUSLEditorDocument(fContext[DocumentIndex]).Symbols)-1 do begin
   Candidate:=TGUSLEditorDocument(fContext[DocumentIndex]).Symbols[SymbolIndex];
   if Candidate.Name<>Name then begin
    continue;
   end;
   if (DocumentIndex=0) and (GUSLPositionCompare(Candidate.Position,Token.Position)=0) then begin
    aSymbol:=Candidate;
    aOrigin:=aDocument;
    result:=true;
    exit;
   end;
   if (Candidate.Owner<>Owner) and not (Candidate.UnqualifiedMember and (Owner='')) then begin
    continue;
   end;
   if Candidate.ScopeEnd.Line>0 then begin
    if (DocumentIndex<>0) or (GUSLPositionCompare(Token.Position,Candidate.Position)<0) or
       (GUSLPositionCompare(Token.Position,Candidate.ScopeEnd)>0) then begin
     continue;
    end;
    if HasLocal and (GUSLPositionCompare(aSymbol.Position,Candidate.Position)>0) then begin
     continue;
    end;
    HasLocal:=true;
   end else if result then begin
    continue;
   end;
   aSymbol:=Candidate;
   aOrigin:=TGUSLEditorDocument(fContext[DocumentIndex]);
   result:=true;
  end;
 end;

end;

function TGUSLEditorWorkspace.Query(const aMethod:string;const aDocument:TGUSLEditorDocument;const aPosition:TJSONObject):TJSONData;
var Index,Offset,TokenIndex,Dot,DocumentIndex,BuiltinIndex:integer;
    Origin:TGUSLEditorDocument;
    Token:TGUSLToken;
    Symbol:TGUSLEditorSymbol;
    Labels:TStringList;
    Items:TJSONArray;
    Owner,Name,OperandGroup:string;
    Builtin:TGUSLBuiltinVariable;
    RayOperation:TGUSLRayOperation;
    RayConstant:TGUSLRayConstantInfo;
    Comparison:TGUSLBinaryOperator;
    Stage:TGUSLStage;
    Keyword:TGUSLTokenKind;
    ImageFormat:TGUSLImageFormat;
    Texture:TGUSLTextureType;
    Shape:TGUSLTextureShape;
    Layout:TGUSLBlockLayout;
    Base:TGUSLBase;
    Size,Columns:integer;

 procedure Complete(const aName,aDetail:string;const aKind:integer);
 begin
  if (aName<>'') and (Labels.IndexOf(aName)<0) then begin
   Labels.Add(aName);
   Items.Add(TJSONObject.Create(['label',aName,'detail',aDetail,'kind',aKind]));
  end;
 end;

begin

 result:=TJSONNull.Create;
 if not assigned(aDocument) then begin
  exit;
 end;
 if aMethod='textDocument/documentSymbol' then begin
  Items:=TJSONArray.Create;
  result.Free;
  result:=Items;
  for Symbol in aDocument.Symbols do begin
   if Symbol.ScopeEnd.Line=0 then begin
    Items.Add(TJSONObject.Create(['name',Symbol.Name,'kind',Symbol.Kind,'containerName',Symbol.Owner,
              'location',TJSONObject.Create(['uri',aDocument.URI,'range',aDocument.RangeJSON(Symbol.Position,length(Symbol.Name))])]));
   end;
  end;
  exit;
 end;

 if not assigned(aPosition) then begin
  exit;
 end;
 Prepare(aDocument);
 Offset:=aDocument.Offset(aPosition.Get('line',0),aPosition.Get('character',0));
 TokenIndex:=aDocument.TokenBefore(Offset+1);
 if aMethod='textDocument/completion' then begin
  Items:=TJSONArray.Create;
  result.Free;
  result:=Items;
  Index:=aDocument.TokenBefore(Offset);
  Dot:=-1;
  if (Index>=0) and (aDocument.Tokens[Index].Kind=TGUSLTokenKind.Dot) then begin
   Dot:=Index;
  end else if (Index>0) and (aDocument.Tokens[Index].Kind=TGUSLTokenKind.Identifier) and
              (aDocument.Tokens[Index-1].Kind=TGUSLTokenKind.Dot) and
              (Offset<=aDocument.TokenOffset(Index)+length(aDocument.Tokens[Index].Text)) then begin
   Dot:=Index-1;
  end;
  Owner:='';
  if Dot>=0 then begin
   Owner:=ReceiverType(aDocument,Dot);
   if Owner='' then begin
    exit;
   end;
  end;
  Labels:=TStringList.Create;
  try
   Labels.Sorted:=true;
   Labels.CaseSensitive:=true;
   for DocumentIndex:=0 to fContext.Count-1 do begin
    Origin:=TGUSLEditorDocument(fContext[DocumentIndex]);
    for Symbol in Origin.Symbols do begin
     if ((Symbol.Owner<>Owner) and not (Symbol.UnqualifiedMember and (Owner=''))) or ((Symbol.ScopeEnd.Line>0) and
        ((Origin<>aDocument) or (Offset<Origin.Offset(Symbol.Position.Line-1,0)+Symbol.Position.Column-1) or
         (Offset>Origin.Offset(Symbol.ScopeEnd.Line-1,0)+Symbol.ScopeEnd.Column-1))) then begin
      continue;
     end;
     case Symbol.Kind of
      8:begin
       Complete(Symbol.Name,Symbol.Detail,5);
      end;
      12:begin
       Complete(Symbol.Name,Symbol.Detail,3);
      end;
      23:begin
       Complete(Symbol.Name,Symbol.Detail,22);
      end;
      else begin
       Complete(Symbol.Name,Symbol.Detail,6);
      end;
     end;
    end;
   end;
   if Dot<0 then begin
    Complete('spirv_instruction','Declare a typed Vulkan SPIR-V instruction',14);
    Complete('spirv_type','Name a SPIR-V type',14);
    Complete('spirv_storage_class','Declare a SPIR-V global variable',14);
    Complete('spirv_decorate','Decorate a SPIR-V global variable',14);
    Complete('spirv_execution_mode','Set a SPIR-V entry point execution mode',14);
    Complete('spirv_by_reference','Pass the address of the original shader variable',14);
    Complete('spirv_literal','Pass a compile-time literal word',14);
    Complete('spirv_id','Use the ID of an integer constant',14);
    // Restrict registry names to the argument list where the shader uses them.
    while (Index>=0) and (aDocument.Tokens[Index].Kind=TGUSLTokenKind.Identifier) do begin
     dec(Index);
    end;
    if (Index>0) and (aDocument.Tokens[Index].Kind=TGUSLTokenKind.LeftParenthesis) then begin
     Name:=aDocument.Tokens[Index-1].Text;
     OperandGroup:='';
     if Name='spirv_execution_mode' then begin
      OperandGroup:='ExecutionMode';
     end else if Name='spirv_decorate' then begin
      OperandGroup:='Decoration';
     end else if Name='spirv_storage_class' then begin
      OperandGroup:='StorageClass';
     end;
     if OperandGroup<>'' then begin
      for BuiltinIndex:=0 to high(GUSLRegistryEnums) do begin
       if string(GUSLRegistryEnums[BuiltinIndex].Group)=OperandGroup then begin
        Complete(string(GUSLRegistryEnums[BuiltinIndex].Name),OperandGroup,21);
       end;
      end;
     end else if (Name='spirv_instruction') or (Name='spirv_type') then begin
      for BuiltinIndex:=0 to high(GUSLRegistryOps) do begin
       if ((Name='spirv_instruction') and GUSLRegistryCallable(BuiltinIndex)) or
          ((Name='spirv_type') and (string(GUSLRegistryOps[BuiltinIndex].Group)='Type-Declaration')) then begin
        Complete(string(GUSLRegistryOps[BuiltinIndex].Name),'SPIR-V opcode',21);
       end;
      end;
     end;
    end;
    for BuiltinIndex:=low(GUSLInstructions) to high(GUSLInstructions) do begin
     Complete(GUSLInstructions[BuiltinIndex].Name,'SPIR-V value instruction',21);
    end;
    for BuiltinIndex:=0 to GUSLBuiltinCount-1 do begin
     Name:=GUSLBuiltinAt(BuiltinIndex).Name;
     Complete(Name,'Built-in function',3);
    end;
    for Comparison:=low(GUSLComparisonNames) to high(GUSLComparisonNames) do begin
     Complete(GUSLComparisonNames[Comparison],'Component-wise comparison returning a Boolean vector',3);
    end;
    for Builtin:=low(Builtin) to high(Builtin) do begin
     Complete(GUSLBuiltinVariableName(Builtin),'Built-in variable',6);
    end;
    for RayOperation:=low(RayOperation) to high(RayOperation) do begin
     Complete(GUSLRayOperations[RayOperation].Name,'Ray tracing function',3);
    end;
    for RayConstant in GUSLRayConstants do begin
     Complete(RayConstant.Name,'Ray tracing constant',21);
    end;
    Complete('meshPosition','Mesh vertex position output',6);
    Complete('meshPointSize','Mesh vertex point size',6);
    Complete('meshClipDistance','Clip distances indexed by vertex and plane',6);
    Complete('meshCullDistance','Cull distances indexed by vertex and plane',6);
    Complete('primitiveLayer','Framebuffer layer per mesh primitive',6);
    Complete('primitiveViewportIndex','Viewport index per mesh primitive',6);
    Complete('primitiveCull','Cull flag per mesh primitive',6);
    Complete('primitiveIndices','Mesh primitive vertex indices',6);
    Complete('launchID','Ray launch coordinates',6);
    Complete('launchSize','Ray launch dimensions',6);
    Complete('worldRayOrigin','Ray origin in world coordinates',6);
    Complete('worldRayDirection','Ray direction in world coordinates',6);
    Complete('objectRayOrigin','Ray origin in object coordinates',6);
    Complete('objectRayDirection','Ray direction in object coordinates',6);
    Complete('rayTMin','Minimum ray parameter',6);
    Complete('rayTMax','Maximum ray parameter',6);
    Complete('incomingRayFlags','Traversal flags of the incoming ray',6);
    Complete('instanceID','Intersected instance index',6);
    Complete('instanceCustomIndex','Application-defined instance index',6);
    Complete('geometryIndex','Intersected geometry index',6);
    Complete('objectToWorld','Object-to-world transformation',6);
    Complete('worldToObject','World-to-object transformation',6);
    Complete('hitKind','Intersection hit kind',6);
    for Stage:=TGUSLStage.Compute to high(Stage) do begin
     Complete(GUSLStageNames[Stage],'Shader stage',14);
    end;
    for Keyword:=TGUSLTokenKind.KeywordImport to TGUSLTokenKind.KeywordConst do begin
     Name:=GUSLTokenKindText(Keyword);
     Complete(copy(Name,2,length(Name)-2),'Keyword',14);
    end;
    Complete('sampler','Separate sampler',14);
    for Shape:=low(Shape) to high(Shape) do begin
     Texture.Shape:=Shape;
     Texture.Shadow:=false;
     Texture.Base:=TGUSLBase.Float;
     if Texture.IsAttachment then begin
      for Base:=TGUSLBase.Int to TGUSLBase.Float do begin
       Texture.Base:=Base;
       Complete(Texture.TypeName('subpassInput'),'Vulkan input attachment',14);
      end;
      continue;
     end;
     for Base:=TGUSLBase.Int to TGUSLBase.Float do begin
      Texture.Base:=Base;
      Complete(Texture.TypeName('image'),'Storage image',14);
      Complete(Texture.TypeName('texture'),'Separate sampled texture',14);
      Complete(Texture.TypeName('sampler'),'Combined texture and sampler',14);
     end;
     if Shape<>TGUSLTextureShape.TextureRect then begin
      Texture.Base:=TGUSLBase.Int64_;
      Complete(Texture.TypeName('image'),'Vulkan signed 64-bit storage image',14);
      Texture.Base:=TGUSLBase.UInt64_;
      Complete(Texture.TypeName('image'),'Vulkan unsigned 64-bit storage image',14);
      Texture.Base:=TGUSLBase.Float;
     end;
     if (Texture.HasMipLevels or (Shape=TGUSLTextureShape.TextureRect)) and (Shape<>TGUSLTextureShape.Texture3D) then begin
      Texture.Shadow:=true;
      Complete(Texture.TypeName('texture'),'Separate depth texture',14);
      Complete(Texture.TypeName('sampler'),'Comparison sampler',14);
     end;
    end;
    Complete('uniform','OpenGL value for built-in types; portable buffer for named structs or explicit blocks',14);
    Complete('layout','Interface and resource layout qualifiers',14);
    Complete('offset','Byte offset of a block member or an atomic counter',14);
    Complete('align','Byte alignment of a block member or buffer reference',14);
    Complete('binding','OpenGL resource binding',14);
    Complete('location','Interface or uniform location',14);
    Complete('uniform_value','OpenGL default-block uniform',14);
    Complete('param','Host-editable runtime parameter with an optional default and range',14);
    Complete('color','RGB or RGBA picker for a vec3 or vec4 param',14);
    Complete('subroutine','OpenGL host-selected shader function',14);
    Complete('component','First component of an interface location',14);
    Complete('index','Fragment color source or OpenGL subroutine index',14);
    Complete('invariant','Preserve stage output invariance',14);
    Complete('precise','Preserve floating-point operation ordering',14);
    Complete('precision','Declare default precision',14);
    Complete('highp','High precision',14);
    Complete('mediump','Medium precision',14);
    Complete('lowp','Low precision',14);
    Complete('cull_distances','Declare the number of user cull distances',14);
    Complete('coherent','Make synchronized resource writes visible across invocations',14);
    Complete('volatile','Perform each resource access explicitly',14);
    Complete('restrict','Promise exclusive access through this resource',14);
    Complete('xfb_buffer','Transform feedback binding point',14);
    Complete('xfb_offset','Captured field byte offset',14);
    Complete('xfb_stride','Bytes per captured vertex',14);
    Complete('atomic_uint','OpenGL atomic counter handle',14);
    Complete('atomicCounter','Read an atomic counter',3);
    Complete('atomicCounterIncrement','Increment and return the previous value',3);
    Complete('atomicCounterDecrement','Decrement and return the new value',3);
    Complete('atomicCounterAdd','Add to an atomic counter',3);
    Complete('atomicCounterSubtract','Subtract from an atomic counter',3);
    Complete('atomicCounterMin','Atomic counter minimum',3);
    Complete('atomicCounterMax','Atomic counter maximum',3);
    Complete('atomicCounterAnd','Bitwise atomic counter AND',3);
    Complete('atomicCounterOr','Bitwise atomic counter OR',3);
    Complete('atomicCounterXor','Bitwise atomic counter XOR',3);
    Complete('atomicCounterExchange','Replace an atomic counter',3);
    Complete('atomicCounterCompSwap','Compare and exchange an atomic counter',3);
    Complete('memoryBarrierAtomicCounter','Order atomic counter accesses',3);
    Complete('anyInvocation','GLSL 4.60: true if any active invocation votes true',3);
    Complete('allInvocations','GLSL 4.60: true if all active invocations vote true',3);
    Complete('allInvocationsEqual','GLSL 4.60: true if the active invocations agree',3);
    Complete('buffer_reference','Typed Vulkan buffer device address',14);
    Complete('load','load<T>(address)',3);
    Complete('store','store<T>(address, value)',3);
    Complete('sample','Sample with implicit LOD',3);
    Complete('sampleLod','Sample with explicit LOD',3);
    Complete('sampleGrad','Sample with explicit coordinate gradients',3);
    Complete('sampleBias','Sample with an implicit LOD bias',3);
    Complete('texelFetch','Read a sampled texel by integer coordinates',3);
    Complete('textureSize','Dimensions at a mip level',3);
    Complete('textureSamples','Multisample texture sample count',3);
    Complete('textureQueryLevels','Number of texture mip levels',3);
    Complete('textureQueryLod','Fragment texture LOD',3);
    Complete('textureGather','Gather four neighboring texels',3);
    Complete('textureGatherOffset','Gather with a texel offset',3);
    Complete('textureGatherOffsets','Gather with four texel offsets',3);
    Complete('textureOffset','Sample with a texel offset',3);
    Complete('textureGradOffset','Sample with gradients and a texel offset',3);
    Complete('textureLodOffset','Sample with a mip level and texel offset',3);
    Complete('texelFetchOffset','Read a texel with an offset',3);
    Complete('textureProj','Sample with homogeneous coordinates',3);
    Complete('textureProjOffset','Project and sample with a texel offset',3);
    Complete('textureProjLod','Project and sample an explicit mip level',3);
    Complete('textureProjLodOffset','Project and sample a mip level with a texel offset',3);
    Complete('textureProjGrad','Project and sample with explicit gradients',3);
    Complete('textureProjGradOffset','Project and sample with explicit gradients and a texel offset',3);
    Complete('subpassLoad','Read a Vulkan input attachment',3);
    Complete('interpolateAtCentroid','Evaluate a varying at its centroid',3);
    Complete('interpolateAtSample','Evaluate a varying at a sample',3);
    Complete('interpolateAtOffset','Evaluate a varying relative to the pixel center',3);
    Complete('imageSize','Storage image dimensions',3);
    Complete('imageSamples','Sample count of a multisample storage image',3);
    Complete('imageLoad','Read a storage image texel',3);
    Complete('imageStore','Write a storage image texel',3);
    Complete('imageAtomicAdd','Add and return the previous texel',3);
    Complete('imageAtomicMin','Take the minimum and return the previous texel',3);
    Complete('imageAtomicMax','Take the maximum and return the previous texel',3);
    Complete('imageAtomicLoad','Atomically read a storage image texel',3);
    Complete('imageAtomicStore','Atomically write a storage image texel',3);
    Complete('imageAtomicAnd','Bitwise AND and return the previous integer texel',3);
    Complete('imageAtomicOr','Bitwise OR and return the previous integer texel',3);
    Complete('imageAtomicXor','Bitwise XOR and return the previous integer texel',3);
    Complete('imageAtomicExchange','Replace and return the previous texel',3);
    Complete('imageAtomicCompSwap','Compare and replace an integer texel, returning its previous value',3);
    Complete('early_fragment_tests','Request early depth and stencil tests',14);
    Complete('post_depth_coverage','Read the sample mask after early depth and stencil tests',14);
    Complete('origin_upper_left','Report fragment coordinates from the upper left',14);
    Complete('row_major','Store the rows of a block matrix contiguously',14);
    Complete('column_major','Store the columns of a block matrix contiguously',14);
    Complete('pixel_center_integer','Report integer pixel centers',14);
    Complete('depth_any','Allow unrestricted fragment depth writes',14);
    Complete('depth_greater','Promise fragment depth at least as large as rasterized depth',14);
    Complete('depth_less','Promise fragment depth at most as large as rasterized depth',14);
    Complete('depth_unchanged','Preserve rasterized fragment depth',14);
    Complete('clip_distances','Declare the number of clip planes',14);
    Complete('sample_mask_words','Declare the number of sample-mask words',14);
    Complete('pixel_interlock_ordered','Run overlapping pixel invocations in primitive order',14);
    Complete('pixel_interlock_unordered','Serialize overlapping pixel invocations',14);
    Complete('sample_interlock_ordered','Run overlapping sample invocations in primitive order',14);
    Complete('sample_interlock_unordered','Serialize overlapping sample invocations',14);
    for ImageFormat:=low(ImageFormat) to pred(TGUSLImageFormat.Unknown) do begin
     Complete(GUSLImageFormatNames[ImageFormat],'Storage image format',14);
    end;
    for Layout:=TGUSLBlockLayout.STD140 to high(Layout) do begin
     Complete(GUSLBlockLayoutNames[Layout],'Uniform or storage block layout',14);
    end;
    for Base:=low(Base) to high(Base) do begin
     if not (Base in [TGUSLBase.Struct,TGUSLBase.BufferReference]) then begin
      Complete(TGUSLType.Make(Base).Name,'Built-in type',25);
     end;
     if TGUSLType.Make(Base).IsScalar then begin
      for Size:=2 to 4 do begin
       Complete(TGUSLType.Make(Base,Size).Name,'Vector type',25);
      end;
     end;
    end;
    for Size:=2 to 4 do begin
     for Columns:=2 to 4 do begin
      Name:=IntToStr(Columns)+' columns of '+IntToStr(Size)+' components';
      Complete(TGUSLType.MakeMatrix(TGUSLBase.Float,Size,Columns).Name,'Float matrix, '+Name,25);
      Complete(TGUSLType.MakeMatrix(TGUSLBase.Double_,Size,Columns).Name,'Double matrix, '+Name,25);
     end;
    end;
   end;
  finally
   Labels.Free;
  end;
  exit;
 end;

 if (TokenIndex<0) or (TokenIndex>=length(aDocument.Tokens)) then begin
  exit;
 end;
 Token:=aDocument.Tokens[TokenIndex];
 if Offset>=aDocument.TokenOffset(TokenIndex)+length(Token.Text) then begin
  exit;
 end;
 if (TokenIndex>0) and (aDocument.Tokens[TokenIndex-1].Kind=TGUSLTokenKind.KeywordImport) then begin
  Index:=fModules.IndexOf(Token.Text);
  if (Index>=0) and (aMethod='textDocument/definition') then begin
   Origin:=TGUSLEditorDocument(fModules.Objects[Index]);
   result.Free;
   result:=TJSONObject.Create(['uri',Origin.URI,'range',Origin.RangeJSON(TGUSLPosition.Create(1,1),0)]);
  end;
 end else if SymbolAt(aDocument,TokenIndex,Symbol,Origin) then begin
  result.Free;
  if aMethod='textDocument/definition' then begin
   result:=TJSONObject.Create(['uri',Origin.URI,'range',Origin.RangeJSON(Symbol.Position,length(Symbol.Name))]);
  end else begin
   result:=TJSONObject.Create(['contents',TJSONObject.Create(['kind','plaintext','value',Symbol.Detail]),
                               'range',aDocument.RangeJSON(Token.Position,length(Token.Text))]);
  end;
 end;

end;

end.
