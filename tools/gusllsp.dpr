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

program gusllsp;
{$i GUSL.inc}

// The GUSL language server reads and writes LSP messages on standard input and output.

uses {$ifdef unix}cwstring,{$endif}
     Classes,SysUtils,URIParser,fpjson,jsonparser,GUSL.Editor.Document,GUSL.Editor.Workspace;

{$i GUSL.Version.inc}

type { TGUSLLanguageServer }

     TGUSLLanguageServer=class
      private
       fInput,fOutput:THandleStream;
       fWorkspace:TGUSLEditorWorkspace;
       fPublished:TStringList;
       fShutdown,fInitialized,fExit:boolean;
       function ReadMessage(out aBody:UTF8String):boolean;
       procedure Send(const aMessage:TJSONObject);
       procedure Publish;
       function Handle(const aMethod:string;const aParams:TJSONObject):TJSONData;
      public
       constructor Create;
       destructor Destroy; override;
       function Run:integer;
     end;

{ TGUSLLanguageServer }

constructor TGUSLLanguageServer.Create;
begin
 inherited Create;
 fInput:=THandleStream.Create(StdInputHandle);
 fOutput:=THandleStream.Create(StdOutputHandle);
 fWorkspace:=TGUSLEditorWorkspace.Create;
 fPublished:=TStringList.Create;
 fPublished.CaseSensitive:=true;
end;

destructor TGUSLLanguageServer.Destroy;
begin
 FreeAndNil(fPublished);
 FreeAndNil(fWorkspace);
 FreeAndNil(fOutput);
 FreeAndNil(fInput);
 inherited Destroy;
end;

function TGUSLLanguageServer.ReadMessage(out aBody:UTF8String):boolean;
var Line:string;
    Character:AnsiChar;
    Size,Separator:integer;
begin
 result:=false;
 Size:=-1;
 repeat
  Line:='';
  repeat
   if fInput.Read(Character,1)<>1 then begin
    exit;
   end;
   if (Character<>#13) and (Character<>#10) then begin
    Line:=Line+Character;
   end;
   if length(Line)>8192 then begin
    raise EReadError.Create('Invalid LSP header');
   end;
  until Character=#10;
  Separator:=pos(':',Line);
  if SameText(copy(Line,1,Separator-1),'Content-Length') then begin
   Size:=StrToInt(Trim(copy(Line,Separator+1,MaxInt)));
  end;
 until Line='';
 if Size<0 then begin
  raise EReadError.Create('Missing Content-Length');
 end;
 SetLength(aBody,Size);
 if Size>0 then begin
  fInput.ReadBuffer(aBody[1],Size);
 end;
 result:=true;
end;

procedure TGUSLLanguageServer.Send(const aMessage:TJSONObject);
var Body,Header:UTF8String;
begin
 try
  aMessage.Add('jsonrpc','2.0');
  Body:=aMessage.AsJSON;
  Header:='Content-Length: '+IntToStr(length(Body))+#13#10#13#10;
  fOutput.WriteBuffer(Header[1],length(Header));
  fOutput.WriteBuffer(Body[1],length(Body));
 finally
  aMessage.Free;
 end;
end;

procedure TGUSLLanguageServer.Publish;
var Diagnostics:TJSONObject;
    Params:TJSONObject;
    Document:TGUSLEditorDocument;
    Index:integer;
    URI:string;
begin
 Diagnostics:=fWorkspace.Diagnostics;
 try
  // Also clear diagnostics for closed imports once the last importing shader closes.
  for URI in fPublished do begin
   if not assigned(Diagnostics.Find(URI)) then begin
    Send(TJSONObject.Create(['method','textDocument/publishDiagnostics',
                             'params',TJSONObject.Create(['uri',URI,'diagnostics',TJSONArray.Create])]));
   end;
  end;
  fPublished.Clear;
  for Index:=0 to Diagnostics.Count-1 do begin
   URI:=Diagnostics.Names[Index];
   Params:=TJSONObject.Create(['uri',URI,'diagnostics',Diagnostics.Items[Index].Clone]);
   Document:=fWorkspace.Document(URI,false);
   if assigned(Document) and Document.Open then begin
    Params.Add('version',Document.Version);
   end;
   Send(TJSONObject.Create(['method','textDocument/publishDiagnostics','params',Params]));
   fPublished.Add(URI);
  end;
 finally
  Diagnostics.Free;
 end;
end;

function TGUSLLanguageServer.Handle(const aMethod:string;const aParams:TJSONObject):TJSONData;
var Params,Settings,TextDocument,Position,Change,Range:TJSONObject;
    Changes,Folders:TJSONArray;
    Index,First,Last:integer;
    Document:TGUSLEditorDocument;
    URI,Path,Source:string;
begin

 result:=nil;
 if aMethod='exit' then begin
  fExit:=true;
  exit;
 end;
 if aMethod='initialize' then begin
  fInitialized:=true;
  Folders:=aParams.Get('workspaceFolders',TJSONArray(nil));
  if assigned(Folders) then begin
   for Index:=0 to Folders.Count-1 do begin
    if URIToFilename(Folders.Objects[Index].Get('uri',''),Path) then begin
     fWorkspace.Roots.Add(Path);
    end;
   end;
  end;
  if (fWorkspace.Roots.Count=0) and URIToFilename(aParams.Get('rootUri',''),Path) then begin
   fWorkspace.Roots.Add(Path);
  end;
  fWorkspace.Configure(aParams.Get('initializationOptions',TJSONObject(nil)));
  result:=TJSONObject.Create(['serverInfo',TJSONObject.Create(['name','gusllsp','version',GUSLVersion]),
          'capabilities',TJSONObject.Create(['positionEncoding','utf-16','textDocumentSync',
          TJSONObject.Create(['openClose',true,'change',1,'save',true]),'hoverProvider',true,'definitionProvider',true,
          'documentSymbolProvider',true,'completionProvider',TJSONObject.Create(['triggerCharacters',TJSONArray.Create(['.'])])])]);
  exit;
 end;
 if aMethod='shutdown' then begin
  fShutdown:=true;
  result:=TJSONNull.Create;
  exit;
 end;
 if not assigned(aParams) then begin
  exit;
 end;

 if aMethod='workspace/didChangeConfiguration' then begin
  Params:=aParams.Get('settings',TJSONObject(nil));
  if assigned(Params) then begin
   Settings:=Params.Get('gusl',Params);
   fWorkspace.Configure(Settings);
   Publish;
  end;
  exit;
 end;
 if aMethod='workspace/didChangeWatchedFiles' then begin
  Publish;
  exit;
 end;

 TextDocument:=aParams.Get('textDocument',TJSONObject(nil));
 if not assigned(TextDocument) then begin
  exit;
 end;
 URI:=TextDocument.Get('uri','');
 Document:=fWorkspace.Document(URI,aMethod='textDocument/didOpen');
 if aMethod='textDocument/didOpen' then begin
  Document.Open:=true;
  Document.Version:=TextDocument.Get('version',0);
  Document.Update(TextDocument.Get('text',''));
  Publish;
 end else if aMethod='textDocument/didChange' then begin
  if assigned(Document) and Document.Open and (TextDocument.Get('version',Document.Version+1)>Document.Version) then begin
   Changes:=aParams.Get('contentChanges',TJSONArray(nil));
   if assigned(Changes) then begin
    for Index:=0 to Changes.Count-1 do begin
     Change:=Changes.Objects[Index];
     Range:=Change.Get('range',TJSONObject(nil));
     if assigned(Range) then begin
      Position:=Range.Objects['start'];
      First:=Document.Offset(Position.Integers['line'],Position.Integers['character']);
      Position:=Range.Objects['end'];
      Last:=Document.Offset(Position.Integers['line'],Position.Integers['character']);
      Source:=Document.Source;
      Delete(Source,First,Last-First);
      Insert(Change.Strings['text'],Source,First);
      Document.Update(Source);
     end else begin
      Document.Update(Change.Strings['text']);
     end;
    end;
   end;
   Document.Version:=TextDocument.Get('version',Document.Version+1);
   Publish;
  end;
 end else if aMethod='textDocument/didClose' then begin
  if assigned(Document) then begin
   Document.Open:=false;
   Publish;
  end;
 end else if aMethod='textDocument/didSave' then begin
  Publish;
 end else if (aMethod='textDocument/documentSymbol') or (aMethod='textDocument/definition') or
             (aMethod='textDocument/hover') or (aMethod='textDocument/completion') then begin
  result:=fWorkspace.Query(aMethod,Document,aParams.Get('position',TJSONObject(nil)));
 end;

end;

function TGUSLLanguageServer.Run:integer;
var Body:UTF8String;
    Packet,Value,ID:TJSONData;
    Request:TJSONObject;
    Method:string;

 procedure RespondError(const aCode:integer;const aMessage:string);
 var Response:TJSONObject;
 begin
  Response:=TJSONObject.Create(['error',TJSONObject.Create(['code',aCode,'message',aMessage])]);
  if assigned(ID) then begin
   Response.Add('id',ID.Clone);
  end else begin
   Response.Add('id',TJSONNull.Create);
  end;
  Send(Response);
 end;

begin

 while (not fExit) and ReadMessage(Body) do begin
  Packet:=nil;
  ID:=nil;
  try
   try
    Packet:=GetJSON(Body,true);
    if not (Packet is TJSONObject) then begin
     RespondError(-32600,'Expected a JSON-RPC object');
     continue;
    end;
    Request:=TJSONObject(Packet);
    ID:=Request.Find('id');
    Method:=Request.Get('method','');
    if assigned(ID) and (not fInitialized) and (Method<>'initialize') then begin
     RespondError(-32002,'Server has not been initialized');
    end else if fShutdown and (Method<>'exit') then begin
     if assigned(ID) then begin
      RespondError(-32600,'Server has shut down');
     end;
    end else begin
     Value:=Handle(Method,Request.Get('params',TJSONObject(nil)));
     if assigned(ID) then begin
      if assigned(Value) then begin
       Send(TJSONObject.Create(['id',ID.Clone,'result',Value]));
      end else begin
       RespondError(-32601,'Unknown request '+Method);
      end;
     end else begin
      Value.Free;
     end;
    end;
   except
    on Error:Exception do begin
     if not assigned(Packet) then begin
      RespondError(-32700,Error.Message);
     end else if assigned(ID) then begin
      RespondError(-32603,Error.Message);
     end else begin
      WriteLn(StdErr,Error.Message);
     end;
    end;
   end;
  finally
   Packet.Free;
  end;
 end;
 result:=ord(not fShutdown);

end;

var Server:TGUSLLanguageServer;
begin
 SetMultiByteConversionCodePage(CP_UTF8);
 Server:=TGUSLLanguageServer.Create;
 try
  ExitCode:=Server.Run;
 finally
  Server.Free;
 end;
end.
