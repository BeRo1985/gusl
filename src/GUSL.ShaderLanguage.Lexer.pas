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

unit GUSL.ShaderLanguage.Lexer;
{$i GUSL.inc}

// The words of GUSL: names, numbers, the words of the language and the marks between
// them, each with the line and the column it begins at, from one. Comments run from // to the end of the line and
// from /* to */. A number with a point or an exponent is a float, else an integer; an integer is decimal or, after
// 0x, hexadecimal, and a u right after it makes it unsigned (255u, 0xffu).

interface

uses SysUtils,
     Classes,
     Math,
     GUSL.Types;

type // What a word is
     TGUSLTokenKind=
      (
       EndOfFile,
       Identifier,
       IntLiteral,
       UIntLiteral,
       Int64Literal,
       UInt64Literal,
       FloatLiteral,
       DoubleLiteral,
       StringLiteral,
       KeywordImport,
       KeywordStruct,
       KeywordBuffer,
       KeywordReadOnly,
       KeywordWriteOnly,
       KeywordPush,
       KeywordSpec,
       KeywordShared,
       KeywordKernel,
       KeywordIf,
       KeywordElse,
       KeywordFor,
       KeywordWhile,
       KeywordDo,
       KeywordDiscard,
       KeywordSwitch,
       KeywordCase,
       KeywordDefault,
       KeywordReturn,
       KeywordBreak,
       KeywordContinue,
       KeywordAuto,
       KeywordTrue,
       KeywordFalse,
       KeywordConst,
       LeftParenthesis,
       RightParenthesis,
       LeftBrace,
       RightBrace,
       LeftBracket,
       RightBracket,
       Comma,
       Semicolon,
       Colon,
       Question,
       Dot,
       DotDot,
       Plus,
       Minus,
       Star,
       Slash,
       Percent,
       Ampersand,
       Pipe,
       Caret,
       Tilde,
       ShiftLeft,
       ShiftRight,
       Assign,
       PlusAssign,
       MinusAssign,
       StarAssign,
       SlashAssign,
       PercentAssign,
       AmpersandAssign,
       PipeAssign,
       CaretAssign,
       ShiftLeftAssign,
       ShiftRightAssign,
       Increment,
       Decrement,
       Equal,
       NotEqual,
       Less,
       LessEqual,
       Greater,
       GreaterEqual,
       AndAnd,
       OrOr,
       XorXor,
       Bang
      );

     { TGUSLPosition }

     // Where something stands in the source, from one
     TGUSLPosition=record
      public
       Line:TGUSLInt32;
       Column:TGUSLInt32;
       class function Create(const aLine,aColumn:TGUSLInt32):TGUSLPosition; static;
     end;

     { TGUSLToken }

     TGUSLToken=record
      public
       Kind:TGUSLTokenKind;
       Text:TGUSLUTF8String;
       IntValue:TGUSLInt64;
       FloatValue:TGUSLDouble;
       Position:TGUSLPosition;
     end;

     TGUSLTokens=array of TGUSLToken;

     { EGUSLError }

     // A fault in a source: what and where
     EGUSLError=class(Exception)
      private
       fPosition:TGUSLPosition;
       fModule:TGUSLUTF8String;
      public
       constructor Create(const aMessage:string);
       constructor CreateAt(const aPosition:TGUSLPosition;const aMessage:string;const aModule:TGUSLUTF8String='');
       destructor Destroy; override;
       property Position:TGUSLPosition read fPosition;
       // The module it stands in, empty for the main source
       property Module:TGUSLUTF8String read fModule;
     end;

     { TGUSLDiagnostic }

     // One compiler diagnostic at its original source position.
     TGUSLDiagnostic=record
      Position:TGUSLPosition;
      Module:TGUSLUTF8String;
      MessageText:string;
     end;

     // Diagnostics in the order reported by the compiler.
     TGUSLDiagnosticItems=array of TGUSLDiagnostic;

     { TGUSLDiagnostics }

     // Independent diagnostics from one compilation or editor check.
     TGUSLDiagnostics=class
      private
       fItems:TGUSLDiagnosticItems;
       fCount:TGUSLInt32;
       function GetItem(const aIndex:TGUSLInt32):TGUSLDiagnostic;
      public
       constructor Create;
       destructor Destroy; override;
       procedure Clear;
       procedure Add(const aError:EGUSLError);
       procedure RaiseFirst;
       property Count:TGUSLInt32 read fCount;
       property Items[const aIndex:TGUSLInt32]:TGUSLDiagnostic read GetItem; default;
     end;

type // One reserved spelling and its token kind.
     TGUSLKeyword=record
      Text:TGUSLUTF8String;
      Kind:TGUSLTokenKind;
     end;

// Reserved words and their token kinds.
const GUSLKeywordCount=25;
      GUSLKeywords:array[0..GUSLKeywordCount-1] of TGUSLKeyword=
       (
        (Text:'import';Kind:TGUSLTokenKind.KeywordImport),
        (Text:'struct';Kind:TGUSLTokenKind.KeywordStruct),
        (Text:'buffer';Kind:TGUSLTokenKind.KeywordBuffer),
        (Text:'readonly';Kind:TGUSLTokenKind.KeywordReadOnly),
        (Text:'writeonly';Kind:TGUSLTokenKind.KeywordWriteOnly),
        (Text:'push';Kind:TGUSLTokenKind.KeywordPush),
        (Text:'spec';Kind:TGUSLTokenKind.KeywordSpec),
        (Text:'shared';Kind:TGUSLTokenKind.KeywordShared),
        (Text:'kernel';Kind:TGUSLTokenKind.KeywordKernel),
        (Text:'if';Kind:TGUSLTokenKind.KeywordIf),
        (Text:'else';Kind:TGUSLTokenKind.KeywordElse),
        (Text:'for';Kind:TGUSLTokenKind.KeywordFor),
        (Text:'while';Kind:TGUSLTokenKind.KeywordWhile),
        (Text:'do';Kind:TGUSLTokenKind.KeywordDo),
        (Text:'discard';Kind:TGUSLTokenKind.KeywordDiscard),
        (Text:'switch';Kind:TGUSLTokenKind.KeywordSwitch),
        (Text:'case';Kind:TGUSLTokenKind.KeywordCase),
        (Text:'default';Kind:TGUSLTokenKind.KeywordDefault),
        (Text:'return';Kind:TGUSLTokenKind.KeywordReturn),
        (Text:'break';Kind:TGUSLTokenKind.KeywordBreak),
        (Text:'continue';Kind:TGUSLTokenKind.KeywordContinue),
        (Text:'auto';Kind:TGUSLTokenKind.KeywordAuto),
        (Text:'true';Kind:TGUSLTokenKind.KeywordTrue),
        (Text:'false';Kind:TGUSLTokenKind.KeywordFalse),
        (Text:'const';Kind:TGUSLTokenKind.KeywordConst)
       );

// The words of aSource, the end of the file last; raises EGUSLError at the first that is none
function GUSLTokenize(const aSource:TGUSLUTF8String;const aModule:TGUSLUTF8String=''):TGUSLTokens;

// How a word is written, for a message
function GUSLTokenKindText(const aKind:TGUSLTokenKind):TGUSLUTF8String;

implementation

uses PasDblStrUtils;

{ TGUSLDiagnostics }

constructor TGUSLDiagnostics.Create;
begin
 inherited Create;
end;

destructor TGUSLDiagnostics.Destroy;
begin
 inherited Destroy;
end;

function TGUSLDiagnostics.GetItem(const aIndex:TGUSLInt32):TGUSLDiagnostic;
begin
 result:=fItems[aIndex];
end;

procedure TGUSLDiagnostics.Clear;
begin
 fItems:=nil;
 fCount:=0;
end;

procedure TGUSLDiagnostics.Add(const aError:EGUSLError);
var Index:TGUSLInt32;
begin
 for Index:=0 to fCount-1 do begin
  if ((fItems[Index].Module=aError.fModule) and (fItems[Index].Position.Line=aError.fPosition.Line)) and
     ((fItems[Index].Position.Column=aError.fPosition.Column) and (fItems[Index].MessageText=aError.Message)) then begin
   exit;
  end;
 end;
 if fCount=length(fItems) then begin
  SetLength(fItems,(fCount*2)+8);
 end;
 fItems[fCount].Position:=aError.fPosition;
 fItems[fCount].Module:=aError.fModule;
 fItems[fCount].MessageText:=aError.Message;
 inc(fCount);
end;

procedure TGUSLDiagnostics.RaiseFirst;
begin
 if fCount>0 then begin
  raise EGUSLError.CreateAt(fItems[0].Position,fItems[0].MessageText,fItems[0].Module);
 end;
end;


{ TGUSLPosition }

class function TGUSLPosition.Create(const aLine,aColumn:TGUSLInt32):TGUSLPosition;
begin
 result.Line:=aLine;
 result.Column:=aColumn;
end;

{ EGUSLError }

constructor EGUSLError.Create(const aMessage:string);
begin
 inherited Create(aMessage);
end;

constructor EGUSLError.CreateAt(const aPosition:TGUSLPosition;const aMessage:string;const aModule:TGUSLUTF8String);
begin
 inherited Create(aMessage);
 fPosition:=aPosition;
 fModule:=aModule;
end;

destructor EGUSLError.Destroy;
begin
 inherited Destroy;
end;

function GUSLTokenKindText(const aKind:TGUSLTokenKind):TGUSLUTF8String;
begin
 case aKind of
  TGUSLTokenKind.EndOfFile:begin
   result:='the end';
  end;
  TGUSLTokenKind.Identifier:begin
   result:='a name';
  end;
  TGUSLTokenKind.StringLiteral:begin
   result:='a quoted string';
  end;
  TGUSLTokenKind.IntLiteral,TGUSLTokenKind.UIntLiteral,TGUSLTokenKind.Int64Literal,TGUSLTokenKind.UInt64Literal,
  TGUSLTokenKind.FloatLiteral,TGUSLTokenKind.DoubleLiteral:begin
   result:='a number';
  end;
  TGUSLTokenKind.KeywordImport:begin
   result:='"import"';
  end;
  TGUSLTokenKind.KeywordStruct:begin
   result:='"struct"';
  end;
  TGUSLTokenKind.KeywordBuffer:begin
   result:='"buffer"';
  end;
  TGUSLTokenKind.KeywordReadOnly:begin
   result:='"readonly"';
  end;
  TGUSLTokenKind.KeywordWriteOnly:begin
   result:='"writeonly"';
  end;
  TGUSLTokenKind.KeywordPush:begin
   result:='"push"';
  end;
  TGUSLTokenKind.KeywordSpec:begin
   result:='"spec"';
  end;
  TGUSLTokenKind.KeywordShared:begin
   result:='"shared"';
  end;
  TGUSLTokenKind.KeywordKernel:begin
   result:='"kernel"';
  end;
  TGUSLTokenKind.KeywordIf:begin
   result:='"if"';
  end;
  TGUSLTokenKind.KeywordElse:begin
   result:='"else"';
  end;
  TGUSLTokenKind.KeywordFor:begin
   result:='"for"';
  end;
  TGUSLTokenKind.KeywordWhile:begin
   result:='"while"';
  end;
  TGUSLTokenKind.KeywordDo:begin
   result:='"do"';
  end;
  TGUSLTokenKind.KeywordDiscard:begin
   result:='"discard"';
  end;
  TGUSLTokenKind.KeywordSwitch:begin
   result:='"switch"';
  end;
  TGUSLTokenKind.KeywordCase:begin
   result:='"case"';
  end;
  TGUSLTokenKind.KeywordDefault:begin
   result:='"default"';
  end;
  TGUSLTokenKind.KeywordReturn:begin
   result:='"return"';
  end;
  TGUSLTokenKind.KeywordBreak:begin
   result:='"break"';
  end;
  TGUSLTokenKind.KeywordContinue:begin
   result:='"continue"';
  end;
  TGUSLTokenKind.KeywordAuto:begin
   result:='"auto"';
  end;
  TGUSLTokenKind.KeywordTrue:begin
   result:='"true"';
  end;
  TGUSLTokenKind.KeywordFalse:begin
   result:='"false"';
  end;
  TGUSLTokenKind.KeywordConst:begin
   result:='"const"';
  end;
  TGUSLTokenKind.LeftParenthesis:begin
   result:='"("';
  end;
  TGUSLTokenKind.RightParenthesis:begin
   result:='")"';
  end;
  TGUSLTokenKind.LeftBrace:begin
   result:='"{"';
  end;
  TGUSLTokenKind.RightBrace:begin
   result:='"}"';
  end;
  TGUSLTokenKind.LeftBracket:begin
   result:='"["';
  end;
  TGUSLTokenKind.RightBracket:begin
   result:='"]"';
  end;
  TGUSLTokenKind.Comma:begin
   result:='","';
  end;
  TGUSLTokenKind.Semicolon:begin
   result:='";"';
  end;
  TGUSLTokenKind.Colon:begin
   result:='":"';
  end;
  TGUSLTokenKind.Question:begin
   result:='"?"';
  end;
  TGUSLTokenKind.Dot:begin
   result:='"."';
  end;
  TGUSLTokenKind.DotDot:begin
   result:='".."';
  end;
  TGUSLTokenKind.Plus:begin
   result:='"+"';
  end;
  TGUSLTokenKind.Minus:begin
   result:='"-"';
  end;
  TGUSLTokenKind.Star:begin
   result:='"*"';
  end;
  TGUSLTokenKind.Slash:begin
   result:='"/"';
  end;
  TGUSLTokenKind.Percent:begin
   result:='"%"';
  end;
  TGUSLTokenKind.Ampersand:begin
   result:='"&"';
  end;
  TGUSLTokenKind.Pipe:begin
   result:='"|"';
  end;
  TGUSLTokenKind.Caret:begin
   result:='"^"';
  end;
  TGUSLTokenKind.Tilde:begin
   result:='"~"';
  end;
  TGUSLTokenKind.ShiftLeft:begin
   result:='"<<"';
  end;
  TGUSLTokenKind.ShiftRight:begin
   result:='">>"';
  end;
  TGUSLTokenKind.Assign:begin
   result:='"="';
  end;
  TGUSLTokenKind.PlusAssign:begin
   result:='"+="';
  end;
  TGUSLTokenKind.MinusAssign:begin
   result:='"-="';
  end;
  TGUSLTokenKind.StarAssign:begin
   result:='"*="';
  end;
  TGUSLTokenKind.SlashAssign:begin
   result:='"/="';
  end;
  TGUSLTokenKind.PercentAssign:begin
   result:='"%="';
  end;
  TGUSLTokenKind.AmpersandAssign:begin
   result:='"&="';
  end;
  TGUSLTokenKind.PipeAssign:begin
   result:='"|="';
  end;
  TGUSLTokenKind.CaretAssign:begin
   result:='"^="';
  end;
  TGUSLTokenKind.ShiftLeftAssign:begin
   result:='"<<="';
  end;
  TGUSLTokenKind.ShiftRightAssign:begin
   result:='">>="';
  end;
  TGUSLTokenKind.Increment:begin
   result:='"++"';
  end;
  TGUSLTokenKind.Decrement:begin
   result:='"--"';
  end;
  TGUSLTokenKind.Equal:begin
   result:='"=="';
  end;
  TGUSLTokenKind.NotEqual:begin
   result:='"!="';
  end;
  TGUSLTokenKind.Less:begin
   result:='"<"';
  end;
  TGUSLTokenKind.LessEqual:begin
   result:='"<="';
  end;
  TGUSLTokenKind.Greater:begin
   result:='">"';
  end;
  TGUSLTokenKind.GreaterEqual:begin
   result:='">="';
  end;
  TGUSLTokenKind.AndAnd:begin
   result:='"&&"';
  end;
  TGUSLTokenKind.OrOr:begin
   result:='"||"';
  end;
  TGUSLTokenKind.XorXor:begin
   result:='^^';
  end;
  else begin
   result:='"!"';
  end;
 end;
end;

// Split shader source into tokens with their original source positions.
function GUSLTokenize(const aSource:TGUSLUTF8String;const aModule:TGUSLUTF8String):TGUSLTokens;
var Index,Length_,Line,LineStart,Count,Start,KeywordIndex:TGUSLInt32;
    Character,Next:AnsiChar;
    Token:TGUSLToken;
    IsFloat:boolean;
    ValidNumber:boolean;
    Text:TGUSLUTF8String;
    IntegerValue:TGUSLUInt64;
    DigitIndex:TGUSLInt32;
 function PositionAt(const aIndex:TGUSLInt32):TGUSLPosition;
 begin
  result:=TGUSLPosition.Create(Line,(aIndex-LineStart)+1);
 end;

 // Records the token text and its location before literal decoding.
 procedure Add(const aKind:TGUSLTokenKind;const aStart,aLength:TGUSLInt32);
 begin

  Token.Kind:=aKind;
  Token.Text:=Copy(aSource,aStart,aLength);
  Token.IntValue:=0;
  Token.FloatValue:=0.0;
  Token.Position:=PositionAt(aStart);

  if Count>=length(result) then begin
   SetLength(result,(Count*2)+64);
  end;

  result[Count]:=Token;
  inc(Count);

 end;

 function PeekAt(const aIndex:TGUSLInt32):AnsiChar;
 begin
  if (aIndex>=1) and (aIndex<=Length_) then begin
   result:=aSource[aIndex];
  end else begin
   result:=#0;
  end;
 end;

 // The suffix determines the width. Integer bits never pass through floating point.
 procedure AddInteger;
 var Unsigned,Wide:boolean;
     Kind:TGUSLTokenKind;
 begin
  Unsigned:=PeekAt(Index) in ['u','U'];
  if Unsigned then begin
   inc(Index);
  end;
  Wide:=PeekAt(Index) in ['l','L'];
  if Wide then begin
   inc(Index);
   if (not Unsigned) and (PeekAt(Index) in ['u','U']) then begin
    Unsigned:=true;
    inc(Index);
   end;
  end;
  if ((not Wide) and (IntegerValue>high(TGUSLUInt32))) or
     (Wide and (not Unsigned) and (IntegerValue>TGUSLUInt64(high(TGUSLInt64)))) then begin
   raise EGUSLError.CreateAt(PositionAt(Start),'The number is too large for its suffix',aModule);
  end;
  if Wide then begin
   if Unsigned then begin
    Kind:=TGUSLTokenKind.UInt64Literal;
   end else begin
    Kind:=TGUSLTokenKind.Int64Literal;
   end;
  end else if Unsigned then begin
   Kind:=TGUSLTokenKind.UIntLiteral;
  end else begin
   Kind:=TGUSLTokenKind.IntLiteral;
  end;
  Add(Kind,Start,Index-Start);
  result[Count-1].IntValue:=TGUSLInt64(IntegerValue);
  result[Count-1].FloatValue:=IntegerValue;
 end;
begin

 result:=nil;
 Count:=0;
 Length_:=length(aSource);
 Line:=1;
 LineStart:=1;
 Index:=1;

 while Index<=Length_ do begin

  Character:=aSource[Index];
  Next:=PeekAt(Index+1);

  // Blanks and the ends of lines
  if Character in [#9,#11,#12,#13,' '] then begin
   inc(Index);
   continue;
  end;

  if Character=#10 then begin
   inc(Index);
   inc(Line);
   LineStart:=Index;
   continue;
  end;

  // Comments
  if (Character='/') and (Next='/') then begin
   while (Index<=Length_) and (aSource[Index]<>#10) do begin
    inc(Index);
   end;

   continue;
  end;

  if (Character='/') and (Next='*') then begin

   Start:=Index;
   inc(Index,2);

   while (Index<=Length_) and (not ((aSource[Index]='*') and (PeekAt(Index+1)='/'))) do begin
    if aSource[Index]=#10 then begin
     inc(Line);
     LineStart:=Index+1;
    end;

    inc(Index);
   end;

   if Index>Length_ then begin
    raise EGUSLError.CreateAt(PositionAt(Start),'The comment is never closed',aModule);
   end;

   inc(Index,2);
   continue;

  end;

  // The quoted operand of an instruction declaration is an extension name.
  if Character='"' then begin
   Start:=Index;
   inc(Index);
   while (Index<=Length_) and not (aSource[Index] in ['"',#10,#13,#0]) do begin
    inc(Index);
   end;
   if PeekAt(Index)<>'"' then begin
    raise EGUSLError.CreateAt(PositionAt(Start),'Unterminated extension name',aModule);
   end;
   inc(Index);
   Add(TGUSLTokenKind.StringLiteral,Start,Index-Start);
   continue;
  end;

  // Names and the words of the language
  if Character in ['A'..'Z','a'..'z','_'] then begin

   Start:=Index;

   while (Index<=Length_) and (aSource[Index] in ['A'..'Z','a'..'z','0'..'9','_']) do begin
    inc(Index);
   end;

   Add(TGUSLTokenKind.Identifier,Start,Index-Start);

   for KeywordIndex:=0 to length(GUSLKeywords)-1 do begin
    if result[Count-1].Text=GUSLKeywords[KeywordIndex].Text then begin
     result[Count-1].Kind:=GUSLKeywords[KeywordIndex].Kind;
     break;
    end;
   end;

   continue;

  end;

  // Hexadecimal integers, perhaps unsigned
  if ((Character='0') and (Next in ['x','X'])) and (PeekAt(Index+2) in ['0'..'9','a'..'f','A'..'F']) then begin

   Start:=Index;
   inc(Index,2);
   IntegerValue:=0;

   while (Index<=Length_) and (aSource[Index] in ['0'..'9','a'..'f','A'..'F']) do begin

    if IntegerValue>(high(TGUSLUInt64) shr 4) then begin
     raise EGUSLError.CreateAt(PositionAt(Start),'The number is too large',aModule);
    end;

    // Accumulate the next hexadecimal digit.
    case aSource[Index] of
     '0'..'9':begin
      IntegerValue:=(IntegerValue shl 4) or (ord(aSource[Index])-ord('0'));
     end;
     'a'..'f':begin
      IntegerValue:=(IntegerValue shl 4) or ((ord(aSource[Index])-ord('a'))+10);
     end;
     else begin
      IntegerValue:=(IntegerValue shl 4) or ((ord(aSource[Index])-ord('A'))+10);
     end;
    end;

    inc(Index);

   end;

   AddInteger;

   if (Index<=Length_) and (aSource[Index] in ['A'..'Z','a'..'z','_']) then begin
    raise EGUSLError.CreateAt(PositionAt(Index),'A letter right after a number',aModule);
   end;

   continue;

  end;

  // A leading zero selects octal only after the token is known to be an integer.
  if (Character in ['0'..'9']) or ((Character='.') and (Next in ['0'..'9'])) then begin

   Start:=Index;
   IsFloat:=false;

   while (Index<=Length_) and (aSource[Index] in ['0'..'9']) do begin
    inc(Index);
   end;

   if ((Index<=Length_) and (aSource[Index]='.')) and (PeekAt(Index+1)<>'.') then begin

    IsFloat:=true;
    inc(Index);

    while (Index<=Length_) and (aSource[Index] in ['0'..'9']) do begin
     inc(Index);
    end;

   end;

   if ((Index<=Length_) and (aSource[Index] in ['e','E'])) and
      ((PeekAt(Index+1) in ['0'..'9']) or ((PeekAt(Index+1) in ['+','-']) and (PeekAt(Index+2) in ['0'..'9']))) then begin
    IsFloat:=true;
    inc(Index,2);

    while (Index<=Length_) and (aSource[Index] in ['0'..'9']) do begin
     inc(Index);
    end;
   end;

   if IsFloat then begin

    Add(TGUSLTokenKind.FloatLiteral,Start,Index-Start);
    Text:=result[Count-1].Text;

    if (length(Text)>0) and (Text[1]='.') then begin
     Text:='0'+Text;
    end;

    result[Count-1].FloatValue:=ConvertStringToDouble(PAnsiChar(Text),length(Text),rmNearest,@ValidNumber,10);
    if (not ValidNumber) or IsInfinite(result[Count-1].FloatValue) then begin
     raise EGUSLError.CreateAt(PositionAt(Start),'Invalid or out-of-range floating-point literal',aModule);
    end;
    if (PeekAt(Index) in ['l','L']) and (PeekAt(Index+1) in ['f','F']) then begin
     result[Count-1].Kind:=TGUSLTokenKind.DoubleLiteral;
     result[Count-1].Text:=copy(aSource,Start,(Index-Start)+2);
     inc(Index,2);
    end else if PeekAt(Index) in ['f','F'] then begin
     inc(Index);
    end;

   end else begin

    if (aSource[Start]='0') and ((Index-Start)>1) then begin
     IntegerValue:=0;
     for DigitIndex:=Start+1 to Index-1 do begin
      if aSource[DigitIndex]>'7' then begin
       raise EGUSLError.CreateAt(PositionAt(DigitIndex),'Invalid octal digit',aModule);
      end else if IntegerValue>(high(TGUSLUInt64) shr 3) then begin
       raise EGUSLError.CreateAt(PositionAt(Start),'The number is too large',aModule);
      end;
      IntegerValue:=(IntegerValue shl 3) or (ord(aSource[DigitIndex])-ord('0'));
     end;
    end else if not TryStrToUInt64(string(copy(aSource,Start,Index-Start)),IntegerValue) then begin
     raise EGUSLError.CreateAt(PositionAt(Start),'The number is too large',aModule);
    end;
    AddInteger;

   end;

   if (Index<=Length_) and (aSource[Index] in ['A'..'Z','a'..'z','_']) then begin
    raise EGUSLError.CreateAt(PositionAt(Index),'A letter right after a number',aModule);
   end;

   continue;

  end;

  // The marks, the longest first
  Start:=Index;

  case Character of
   '(':begin
    Add(TGUSLTokenKind.LeftParenthesis,Start,1);
   end;
   ')':begin
    Add(TGUSLTokenKind.RightParenthesis,Start,1);
   end;
   '{':begin
    Add(TGUSLTokenKind.LeftBrace,Start,1);
   end;
   '}':begin
    Add(TGUSLTokenKind.RightBrace,Start,1);
   end;
   '[':begin
    Add(TGUSLTokenKind.LeftBracket,Start,1);
   end;
   ']':begin
    Add(TGUSLTokenKind.RightBracket,Start,1);
   end;
   ',':begin
    Add(TGUSLTokenKind.Comma,Start,1);
   end;
   ';':begin
    Add(TGUSLTokenKind.Semicolon,Start,1);
   end;
   ':':begin
    Add(TGUSLTokenKind.Colon,Start,1);
   end;
   '?':begin
    Add(TGUSLTokenKind.Question,Start,1);
   end;
   '.':begin
    if Next='.' then begin
     Add(TGUSLTokenKind.DotDot,Start,2);
     inc(Index);
    end else begin
     Add(TGUSLTokenKind.Dot,Start,1);
    end;
   end;
   '~':begin
    Add(TGUSLTokenKind.Tilde,Start,1);
   end;
   '^':begin
    if Next='^' then begin
     Add(TGUSLTokenKind.XorXor,Start,2);
     inc(Index);
    end else if Next='=' then begin
     Add(TGUSLTokenKind.CaretAssign,Start,2);
     inc(Index);
    end else begin
     Add(TGUSLTokenKind.Caret,Start,1);
    end;
   end;
   '+':begin
    if Next='+' then begin
     Add(TGUSLTokenKind.Increment,Start,2);
     inc(Index);
    end else if Next='=' then begin
     Add(TGUSLTokenKind.PlusAssign,Start,2);
     inc(Index);
    end else begin
     Add(TGUSLTokenKind.Plus,Start,1);
    end;
   end;
   '-':begin
    if Next='-' then begin
     Add(TGUSLTokenKind.Decrement,Start,2);
     inc(Index);
    end else if Next='=' then begin
     Add(TGUSLTokenKind.MinusAssign,Start,2);
     inc(Index);
    end else begin
     Add(TGUSLTokenKind.Minus,Start,1);
    end;
   end;
   '*':begin
    if Next='=' then begin
     Add(TGUSLTokenKind.StarAssign,Start,2);
     inc(Index);
    end else begin
     Add(TGUSLTokenKind.Star,Start,1);
    end;
   end;
   '/':begin
    if Next='=' then begin
     Add(TGUSLTokenKind.SlashAssign,Start,2);
     inc(Index);
    end else begin
     Add(TGUSLTokenKind.Slash,Start,1);
    end;
   end;
   '%':begin
    if Next='=' then begin
     Add(TGUSLTokenKind.PercentAssign,Start,2);
     inc(Index);
    end else begin
     Add(TGUSLTokenKind.Percent,Start,1);
    end;
   end;
   '=':begin
    if Next='=' then begin
     Add(TGUSLTokenKind.Equal,Start,2);
     inc(Index);
    end else begin
     Add(TGUSLTokenKind.Assign,Start,1);
    end;
   end;
   '!':begin
    if Next='=' then begin
     Add(TGUSLTokenKind.NotEqual,Start,2);
     inc(Index);
    end else begin
     Add(TGUSLTokenKind.Bang,Start,1);
    end;
   end;
   '<':begin
    if (Next='<') and (PeekAt(Index+2)='=') then begin
     Add(TGUSLTokenKind.ShiftLeftAssign,Start,3);
     inc(Index,2);
    end else if Next='<' then begin
     Add(TGUSLTokenKind.ShiftLeft,Start,2);
     inc(Index);
    end else if Next='=' then begin
     Add(TGUSLTokenKind.LessEqual,Start,2);
     inc(Index);
    end else begin
     Add(TGUSLTokenKind.Less,Start,1);
    end;
   end;
   '>':begin
    if (Next='>') and (PeekAt(Index+2)='=') then begin
     Add(TGUSLTokenKind.ShiftRightAssign,Start,3);
     inc(Index,2);
    end else if Next='>' then begin
     Add(TGUSLTokenKind.ShiftRight,Start,2);
     inc(Index);
    end else if Next='=' then begin
     Add(TGUSLTokenKind.GreaterEqual,Start,2);
     inc(Index);
    end else begin
     Add(TGUSLTokenKind.Greater,Start,1);
    end;
   end;
   '&':begin
    if Next='&' then begin
     Add(TGUSLTokenKind.AndAnd,Start,2);
     inc(Index);
    end else if Next='=' then begin
     Add(TGUSLTokenKind.AmpersandAssign,Start,2);
     inc(Index);
    end else begin
     Add(TGUSLTokenKind.Ampersand,Start,1);
    end;
   end;
   '|':begin
    if Next='|' then begin
     Add(TGUSLTokenKind.OrOr,Start,2);
     inc(Index);
    end else if Next='=' then begin
     Add(TGUSLTokenKind.PipeAssign,Start,2);
     inc(Index);
    end else begin
     Add(TGUSLTokenKind.Pipe,Start,1);
    end;
   end;
   else begin
    raise EGUSLError.CreateAt(PositionAt(Start),'"'+String(Character)+'" is no mark of the language',aModule);
   end;
  end;

  inc(Index);

 end;

 Add(TGUSLTokenKind.EndOfFile,Length_+1,0);
 SetLength(result,Count);

end;

end.
