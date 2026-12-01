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

unit GUSL.Types;
{$i GUSL.inc}

// Scalar, string and array types shared by the compiler and its callers.

interface

// The final four digits count versions within the same minute (YYYY-MM-DD-HH-MM-NNNN).
{$i GUSL.Version.inc}

type TGUSLInt32=Int32;
     TGUSLUInt32=UInt32;
     TGUSLUInt8=UInt8;
     TGUSLInt64=Int64;
     TGUSLUInt64=UInt64;
     TGUSLPtrInt=NativeInt;
     TGUSLPtrUInt=NativeUInt;
     TGUSLFloat=Single;
     TGUSLDouble=Double;
     TGUSLRawByteString=RawByteString;
     TGUSLUTF8String=UTF8String;

     TGUSLInt32DynamicArray=array of TGUSLInt32;
     TGUSLUInt32DynamicArray=array of TGUSLUInt32;
     TGUSLUInt8DynamicArray=array of TGUSLUInt8;
     TGUSLUTF8StringDynamicArray=array of TGUSLUTF8String;

implementation

end.
