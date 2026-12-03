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

unit GUSL.ShaderLanguage.Syntax;
{$i GUSL.inc}

// The tree of a source of the shading language, as the parser makes it and the checker completes it: every
// expression its type, every name what it names, every call what it calls with its arguments in the order of the
// parameters, the defaults filled in, and the conversions the language makes by itself - an integer number where a
// float or a uint is wanted, a scalar where a vector is, a half where a float is - as nodes of their own. Every node
// belongs to the TGUSLArena it was made in and goes with it.

interface

uses SysUtils,
     Classes,
     Math,
     Contnrs,
     GUSL.Types,
     GUSL.ShaderLanguage.Lexer,
     GUSL.ShaderLanguage.Types;

type TGUSLFunction=class;

     { TGUSLArena }

     // Owns the nodes of a compilation
     TGUSLArena=class
      private
       fNodes:TObjectList;
      public
       constructor Create; reintroduce;
       destructor Destroy; override;
       function Own(const aNode:TObject):TObject;
     end;

     { TGUSLNode }

     TGUSLNode=class
      private
       fPosition:TGUSLPosition;
       fModule:TGUSLUTF8String;
      public
       constructor Create;
       destructor Destroy; override;
       property Position:TGUSLPosition read fPosition write fPosition;
       property Module:TGUSLUTF8String read fModule write fModule;
     end;

     // What a name stands for: a variable of a function, a parameter, a constant of a module, a storage buffer, a push
     // constant, a specialization constant, a shared array, a value the device gives every invocation
     TGUSLVariableKind=
      (
       Local,
       Parameter,
       Constant,
       Buffer,
       Push,
       Spec,
       Shared,
       Builtin,
       Input,
       Output,
       Payload,
       AccelerationStructure,RayPayloadOut,RayPayloadIn,HitAttribute,CallableOut,CallableIn,ShaderRecord,RayBuiltin,
       SampledImage,
       Texture,
       Sampler,
       StorageImage,
       UniformBuffer,
       GLSLBuiltin,
       AtomicCounter,
       UniformValue,
       HostParam,
       SPIRVGlobal
      );

     // Which names occur in an inline uniform or storage block declaration.
     TGUSLBlockNames=(TypeAndInstance,TypeOnly,InstanceOnly);

     // The values the device gives every invocation
     TGUSLBuiltinVariable=
      (
       GlobalID,
       LocalID,
       GroupID,
       GroupCount,
       LocalIndex,
       SubgroupSize,
       SubgroupInvocation,
       SubgroupID,
       SubgroupCount,
       VertexIndex,
       InstanceIndex,
       FragCoord,
       FrontFacing,
       SampleID,
       SamplePosition,
       HelperInvocation,
       ViewIndex,
       FragDepth,
       PointSize,
       SampleMaskIn,
       SampleMask,
       ClipDistance,
       BaryCoord,
       BaryCoordNoPersp,
       BaseVertex,BaseInstance,DrawID,PointCoord,PrimitiveID,Layer,ViewportIndex,NumSamples,WorkgroupSize,CullDistance
      );

     TGUSLExpression=class;

     { TGUSLVariable }

     TGUSLVariable=class(TGUSLNode)
      private
       fName:TGUSLUTF8String;
       fVariableType:TGUSLType;
       fKind:TGUSLVariableKind;
       fSPIRVStorage:TGUSLSPIRVSpecifier;
       fSPIRVDecorations:TGUSLSPIRVSpecifiers;
       fReadOnly:boolean;
       fModuleConstant:boolean;
       fModuleVariable:boolean;
       fWriteOnly:boolean;
       fMemoryQualifiers:TGUSLMemoryQualifiers;
       fAtomicAccess:boolean;
       fIsArray:boolean;
       fArrayLength:TGUSLInt64;
       fInnerLengths:TGUSLInt32DynamicArray;
       fArraySpec:TGUSLVariable;
       fNumber:TGUSLInt32;
       fSlot:TGUSLInt32;
       fLocation:TGUSLInt32;
       fLocationComponent:TGUSLInt32;
       fColorIndex:TGUSLInt32;
       fFeedbackBuffer:TGUSLInt32;
       fFeedbackOffset:TGUSLInt32;
       fFeedbackStride:TGUSLInt32;
       fCounterOffset:TGUSLInt32;
       fFlat:boolean;
       fInvariantOutput:boolean;
       fInterpolation:TGUSLInterpolations;
       fPullInterpolation:boolean;
       fPerPrimitive:boolean;
       fRoot:TGUSLVariable;
       fMeshBuiltin:boolean;
       fMeshBuiltinID:TGUSLUInt32;
       fReferenced:boolean;
       fBinding:TGUSLInt32;
       fDescriptorSet:TGUSLInt32;
       fDescriptorBinding:TGUSLInt32;
       fInputAttachmentIndex:TGUSLInt32;
       fBufferIndex:TGUSLInt32;
       fTextureIndex:TGUSLInt32;
       fSamplerIndex:TGUSLInt32;
       fImageFormat:TGUSLImageFormat;
       fResource:TGUSLVariable;
       fConstantValue:TGUSLExpression;
       fInitializerError:EGUSLError;
       fTextureType:TGUSLTextureType;
       fBlockLayout:TGUSLBlockLayout;
       fBlockRowMajor:boolean;
       fDirectBlock:boolean;
       fBlockNames:TGUSLBlockNames;
       fBlockOwner:TGUSLVariable;
       fDescriptorLength:TGUSLInt32;
       fDescriptorDimensions:TGUSLInt32DynamicArray;
       fUsesElementLength:boolean;
       fArgumentBuffer:TGUSLInt32;
       fArgumentID:TGUSLInt32;
       fSpecInt:TGUSLInt64;
       fSpecFloat:TGUSLDouble;
       function GetConstantValue:TGUSLExpression;
      public
       constructor Create;
       destructor Destroy; override;
       procedure RememberInitializerError(const aError:EGUSLError);
       procedure RaiseInitializerError;
       property Name:TGUSLUTF8String read fName write fName;

       // The type of the variable, of an element for a buffer or a shared array
       property VariableType:TGUSLType read fVariableType write fVariableType;
       property Kind:TGUSLVariableKind read fKind write fKind;
       property SPIRVStorage:TGUSLSPIRVSpecifier read fSPIRVStorage write fSPIRVStorage;
       property SPIRVDecorations:TGUSLSPIRVSpecifiers read fSPIRVDecorations write fSPIRVDecorations;

       // Whether it cannot be assigned to, and whether it cannot be read: a readonly and a writeonly buffer
       property ReadOnly:boolean read fReadOnly write fReadOnly;
       property ModuleConstant:boolean read fModuleConstant write fModuleConstant;
       property ModuleVariable:boolean read fModuleVariable write fModuleVariable;
       property WriteOnly:boolean read fWriteOnly write fWriteOnly;
       property MemoryQualifiers:TGUSLMemoryQualifiers read fMemoryQualifiers write fMemoryQualifiers;
       property AtomicAccess:boolean read fAtomicAccess write fAtomicAccess; // At least one atomic operation addresses this storage
       // Whether it is an array, a buffer or a shared array, which is only indexed; the length of a shared array, from
       // a number or from a specialization constant
       property IsArray:boolean read fIsArray write fIsArray;
       property ArrayLength:TGUSLInt64 read fArrayLength write fArrayLength;
       property InnerLengths:TGUSLInt32DynamicArray read fInnerLengths write fInnerLengths;
       property ArraySpec:TGUSLVariable read fArraySpec write fArraySpec;

       // The number the outputs give it, -1 before they do
       property Number:TGUSLInt32 read fNumber write fNumber;

       // For a buffer its binding, for a push constant its member, for a specialization constant its ID, for a built-in
       // which one (TGUSLBuiltinVariable)
       property Slot:TGUSLInt32 read fSlot write fSlot;
       property Location:TGUSLInt32 read fLocation write fLocation;
       property LocationComponent:TGUSLInt32 read fLocationComponent write fLocationComponent;
       property ColorIndex:TGUSLInt32 read fColorIndex write fColorIndex;
       property FeedbackBuffer:TGUSLInt32 read fFeedbackBuffer write fFeedbackBuffer;
       property FeedbackOffset:TGUSLInt32 read fFeedbackOffset write fFeedbackOffset;
       property FeedbackStride:TGUSLInt32 read fFeedbackStride write fFeedbackStride;
       property CounterOffset:TGUSLInt32 read fCounterOffset write fCounterOffset;
       property Flat:boolean read fFlat write fFlat;
       property InvariantOutput:boolean read fInvariantOutput write fInvariantOutput;
       property Interpolation:TGUSLInterpolations read fInterpolation write fInterpolation;
       property PullInterpolation:boolean read fPullInterpolation write fPullInterpolation;
       property PerPrimitive:boolean read fPerPrimitive write fPerPrimitive;
       // Qualified source name and the root declaration of a flattened stage field.
       property Root:TGUSLVariable read fRoot write fRoot;
       property MeshBuiltin:boolean read fMeshBuiltin write fMeshBuiltin;
       property MeshBuiltinID:TGUSLUInt32 read fMeshBuiltinID write fMeshBuiltinID;
       property Referenced:boolean read fReferenced write fReferenced;
       property Binding:TGUSLInt32 read fBinding write fBinding;
       property DescriptorSet:TGUSLInt32 read fDescriptorSet write fDescriptorSet;
       property DescriptorBinding:TGUSLInt32 read fDescriptorBinding write fDescriptorBinding;
       property InputAttachmentIndex:TGUSLInt32 read fInputAttachmentIndex write fInputAttachmentIndex;
       property BufferIndex:TGUSLInt32 read fBufferIndex write fBufferIndex;
       property TextureIndex:TGUSLInt32 read fTextureIndex write fTextureIndex;
       property SamplerIndex:TGUSLInt32 read fSamplerIndex write fSamplerIndex;
       property ImageFormat:TGUSLImageFormat read fImageFormat write fImageFormat;
       property Resource:TGUSLVariable read fResource write fResource;
       property ConstantValue:TGUSLExpression read GetConstantValue write fConstantValue;
       property TextureType:TGUSLTextureType read fTextureType write fTextureType;
       property BlockLayout:TGUSLBlockLayout read fBlockLayout write fBlockLayout;
       property BlockRowMajor:boolean read fBlockRowMajor write fBlockRowMajor;
       property DirectBlock:boolean read fDirectBlock write fDirectBlock;
       property BlockNames:TGUSLBlockNames read fBlockNames write fBlockNames;
       property BlockOwner:TGUSLVariable read fBlockOwner write fBlockOwner;
       property DescriptorLength:TGUSLInt32 read fDescriptorLength write fDescriptorLength;
       property DescriptorDimensions:TGUSLInt32DynamicArray read fDescriptorDimensions write fDescriptorDimensions;
       property UsesElementLength:boolean read fUsesElementLength write fUsesElementLength;
       property ArgumentBuffer:TGUSLInt32 read fArgumentBuffer write fArgumentBuffer;
       property ArgumentID:TGUSLInt32 read fArgumentID write fArgumentID;

       // The value a specialization constant has by default: an integer, a float, a bool as 0 or 1
       property SpecInt:TGUSLInt64 read fSpecInt write fSpecInt;
       property SpecFloat:TGUSLDouble read fSpecFloat write fSpecFloat;
       function SpecializationBits:TGUSLUInt64;
     end;

     TGUSLVariables=array of TGUSLVariable;

     { TGUSLExpression }

     TGUSLExpression=class(TGUSLNode)
      private
       fExpressionType:TGUSLType;
       fAssignable:boolean;
      public
       constructor Create;
       destructor Destroy; override;
       property ExpressionType:TGUSLType read fExpressionType write fExpressionType;

       // Whether it can be assigned to
       property Assignable:boolean read fAssignable write fAssignable;
     end;

     TGUSLExpressions=array of TGUSLExpression;

     TGUSLLiteralKind=
      (
       Int,
       UInt,
       Int64_,
       UInt64_,
       Float,
       Double_,
       Bool
      );

     { TGUSLLiteral }

     TGUSLLiteral=class(TGUSLExpression)
      private
       fKind:TGUSLLiteralKind;
       fIntValue:TGUSLInt64;
       fFloatValue:TGUSLDouble;
       fBoolValue:boolean;
      public
       constructor Create;
       destructor Destroy; override;
       property Kind:TGUSLLiteralKind read fKind write fKind;
       property IntValue:TGUSLInt64 read fIntValue write fIntValue;
       property FloatValue:TGUSLDouble read fFloatValue write fFloatValue;
       property BoolValue:boolean read fBoolValue write fBoolValue;
     end;

     { TGUSLNameExpression }

     TGUSLNameExpression=class(TGUSLExpression)
      private
       fName:TGUSLUTF8String;
       fVariable:TGUSLVariable;
      public
       constructor Create;
       destructor Destroy; override;
       property Name:TGUSLUTF8String read fName write fName;
       property Variable:TGUSLVariable read fVariable write fVariable;
     end;

     TGUSLUnaryOperator=
      (
       Negate,
       Plus,
       Invert,
       BitNot,
       PreIncrement,
       PreDecrement,
       PostIncrement,
       PostDecrement
      );

     { TGUSLUnary }

     TGUSLUnary=class(TGUSLExpression)
      private
       fOperator:TGUSLUnaryOperator;
       fOperand:TGUSLExpression;
      public
       constructor Create;
       destructor Destroy; override;
       property Operator_:TGUSLUnaryOperator read fOperator write fOperator;
       property Operand:TGUSLExpression read fOperand write fOperand;
     end;

     TGUSLBinaryOperator=
      (
       Add,
       Subtract,
       Multiply,
       Divide,
       Modulo,
       BitAnd,
       BitOr,
       BitXor,
       ShiftLeft,
       ShiftRight,
       Equal,
       NotEqual,
       Less,
       LessEqual,
       Greater,
       GreaterEqual,
       LogicalAnd,
       LogicalOr,
       LogicalXor,
       Sequence
      );

     { TGUSLBinary }

     TGUSLBinary=class(TGUSLExpression)
      private
       fOperator:TGUSLBinaryOperator;
       fLeft:TGUSLExpression;
       fRight:TGUSLExpression;
       fMatrixProduct:boolean;
      public
       constructor Create;
       destructor Destroy; override;
       property Operator_:TGUSLBinaryOperator read fOperator write fOperator;
       property Left:TGUSLExpression read fLeft write fLeft;
       property Right:TGUSLExpression read fRight write fRight;

       // Set by the checker: a multiplication of a matrix by a vector, of a vector by a matrix or of two matrices
       property MatrixProduct:boolean read fMatrixProduct write fMatrixProduct;
     end;

     { TGUSLConditional }

     TGUSLConditional=class(TGUSLExpression)
      private
       fCondition:TGUSLExpression;
       fIfTrue:TGUSLExpression;
       fIfFalse:TGUSLExpression;
      public
       constructor Create;
       destructor Destroy; override;
       property Condition:TGUSLExpression read fCondition write fCondition;
       property IfTrue:TGUSLExpression read fIfTrue write fIfTrue;
       property IfFalse:TGUSLExpression read fIfFalse write fIfFalse;
     end;

     TGUSLAssignmentOperator=
      (
       Assign,
       Add,
       Subtract,
       Multiply,
       Divide,
       Modulo,
       BitAnd,
       BitOr,
       BitXor,
       ShiftLeft,
       ShiftRight
      );

     { TGUSLAssignment }

     TGUSLAssignment=class(TGUSLExpression)
      private
       fOperator:TGUSLAssignmentOperator;
       fTarget:TGUSLExpression;
       fValue:TGUSLExpression;
      public
       constructor Create;
       destructor Destroy; override;
       property Operator_:TGUSLAssignmentOperator read fOperator write fOperator;
       property Target:TGUSLExpression read fTarget write fTarget;
       property Value:TGUSLExpression read fValue write fValue;
     end;

     TGUSLCallKind=
      (
       Unresolved,
       Function_,
       Builtin,
       SPIRVInstruction,
       Construct,
       RayOperation,
       Sample,
       SampleLod,
       SampleGrad,
       SampleBias,
       Gather,
       TexelFetch,
       TextureSamples,
       TextureQueryLevels,
       TextureQueryLod,
       TextureSize,
       ImageSize,
       ImageSamples,
       ImageLoad,
       ImageStore,
       ImageAtomic,
       SubpassLoad,
       Interpolate,
       AddressCast,
       AddressLoad,
       AddressStore,
       GLSLCompatibility,
       GLSLCompatibilitySample,
       AtomicCounter,
       ArrayLength,
       GLSLGroupVote
      );

     TGUSLArgumentNames=array of TGUSLUTF8String;

     TGUSLPositions=array of TGUSLPosition;

     { TGUSLCall }

     TGUSLCall=class(TGUSLExpression)
      private
       fName:TGUSLUTF8String;
       fTypeArgument:TGUSLUTF8String;
       fArrayLength:TGUSLInt32;
       fInnerLengths:TGUSLInt32DynamicArray;
       fAddressElement:TGUSLType;
       fArguments:TGUSLExpressions;
       fArgumentNames:TGUSLArgumentNames;
       fSPIRVOperandKinds:TGUSLUTF8String;
       fSamplingPair:TGUSLInt32;
       fOffsetArgument:TGUSLInt32;
       fOffsetValues:TGUSLInt32DynamicArray;
       fGatherComponent:TGUSLInt32;
       fProjected:boolean;
       fZeroLod:boolean;
       fBiasArgument:TGUSLInt32;
       fInterpolant:TGUSLVariable;
       fInterpolantBase:TGUSLExpression;
       fLengthBuffer:TGUSLVariable;
       fKind:TGUSLCallKind;
       fCallee:TGUSLFunction;
       fSelector:TGUSLExpression;
       fBuiltin:TGUSLInt32;
      public
       constructor Create;
       destructor Destroy; override;
       // Each argument has a corresponding name, empty for positional arguments.
       procedure ResizeArguments(const aCount:TGUSLInt32);
       property Name:TGUSLUTF8String read fName write fName;
       property TypeArgument:TGUSLUTF8String read fTypeArgument write fTypeArgument;
       property ArrayLength:TGUSLInt32 read fArrayLength write fArrayLength;
       property InnerLengths:TGUSLInt32DynamicArray read fInnerLengths write fInnerLengths;
       property AddressElement:TGUSLType read fAddressElement write fAddressElement;
       property Arguments:TGUSLExpressions read fArguments write fArguments;
       property ArgumentNames:TGUSLArgumentNames read fArgumentNames write fArgumentNames;
       property SPIRVOperandKinds:TGUSLUTF8String read fSPIRVOperandKinds write fSPIRVOperandKinds;
       property SamplingPair:TGUSLInt32 read fSamplingPair write fSamplingPair;
       property OffsetArgument:TGUSLInt32 read fOffsetArgument write fOffsetArgument;
       property OffsetValues:TGUSLInt32DynamicArray read fOffsetValues write fOffsetValues;
       property GatherComponent:TGUSLInt32 read fGatherComponent write fGatherComponent;
       property Projected:boolean read fProjected write fProjected;
       property ZeroLod:boolean read fZeroLod write fZeroLod;
       property BiasArgument:TGUSLInt32 read fBiasArgument write fBiasArgument;
       property Interpolant:TGUSLVariable read fInterpolant write fInterpolant;
       property InterpolantBase:TGUSLExpression read fInterpolantBase write fInterpolantBase;
       property LengthBuffer:TGUSLVariable read fLengthBuffer write fLengthBuffer;
       property Kind:TGUSLCallKind read fKind write fKind;
       property Callee:TGUSLFunction read fCallee write fCallee;
       property Selector:TGUSLExpression read fSelector write fSelector;
       property Builtin:TGUSLInt32 read fBuiltin write fBuiltin;
     end;

     TGUSLSwizzle=array[0..3] of TGUSLInt32;

     { TGUSLMember }

     // A member of a struct (MemberIndex its index) or components of a vector (MemberIndex -1, the swizzle)
     TGUSLMember=class(TGUSLExpression)
      private
       fTarget:TGUSLExpression;
       fName:TGUSLUTF8String;
       fSwizzle:TGUSLSwizzle;
       fCount:TGUSLInt32;
       fMemberIndex:TGUSLInt32;
      public
       constructor Create;
       destructor Destroy; override;
       property Target:TGUSLExpression read fTarget write fTarget;
       property Name:TGUSLUTF8String read fName write fName;
       property Swizzle:TGUSLSwizzle read fSwizzle write fSwizzle;
       property Count:TGUSLInt32 read fCount write fCount;
       property MemberIndex:TGUSLInt32 read fMemberIndex write fMemberIndex;
     end;

     { TGUSLIndex }

     TGUSLIndex=class(TGUSLExpression)
      private
       fTarget:TGUSLExpression;
       fIndex:TGUSLExpression;
       fAddressReference:PGUSLBufferReferenceType;
       fStorageBlockElement:boolean;
      public
       constructor Create;
       destructor Destroy; override;
       property Target:TGUSLExpression read fTarget write fTarget;
       property Index:TGUSLExpression read fIndex write fIndex;
       property AddressReference:PGUSLBufferReferenceType read fAddressReference write fAddressReference;
       property StorageBlockElement:boolean read fStorageBlockElement write fStorageBlockElement;
     end;

     { TGUSLConvert }

     // A conversion the language makes by itself: a number to another type, a scalar to a vector of it, a half to a
     // float
     TGUSLConvert=class(TGUSLExpression)
      private
       fValue:TGUSLExpression;
      public
       constructor Create;
       destructor Destroy; override;
       property Value:TGUSLExpression read fValue write fValue;
     end;

     { TGUSLStatement }

     TGUSLStatement=class(TGUSLNode)
      public
       constructor Create;
       destructor Destroy; override;
     end;

     TGUSLStatements=array of TGUSLStatement;

     { TGUSLBlock }

     TGUSLBlock=class(TGUSLStatement)
      private
       fStatements:TGUSLStatements;
      public
       constructor Create;
       destructor Destroy; override;
       // Storage for the statements in source order.
       procedure ResizeStatements(const aCount:TGUSLInt32);
       property Statements:TGUSLStatements read fStatements write fStatements;
     end;

     // A case and its fall-through body. The default arm has no value.
     TGUSLSwitchArm=record
      EndPosition:TGUSLPosition;
      Value:TGUSLInt64;
      IsDefault:boolean;
      Body:TGUSLBlock;
     end;

     TGUSLSwitchArms=array of TGUSLSwitchArm;

     { TGUSLSwitch }

     TGUSLSwitch=class(TGUSLStatement)
      private
       fSelector:TGUSLExpression;
       fArms:TGUSLSwitchArms;
      public
       constructor Create;
       destructor Destroy; override;
       property Selector:TGUSLExpression read fSelector write fSelector;
       property Arms:TGUSLSwitchArms read fArms write fArms;
     end;

     { TGUSLDeclaration }

     TGUSLDeclaration=class(TGUSLStatement)
      private
       fTypeName:TGUSLUTF8String;
       fIsConst:boolean;
       fVariables:TGUSLVariables;
       fInitializers:TGUSLExpressions;
      public
       constructor Create;
       destructor Destroy; override;
       // Each declared variable has a slot for its optional initializer.
       procedure ResizeVariables(const aCount:TGUSLInt32);
       property TypeName:TGUSLUTF8String read fTypeName write fTypeName;
       property IsConst:boolean read fIsConst write fIsConst;
       property Variables:TGUSLVariables read fVariables write fVariables;
       property Initializers:TGUSLExpressions read fInitializers write fInitializers;
     end;

     { TGUSLIf }

     TGUSLIf=class(TGUSLStatement)
      private
       fCondition:TGUSLExpression;
       fThenPart:TGUSLStatement;
       fElsePart:TGUSLStatement;
      public
       constructor Create;
       destructor Destroy; override;
       property Condition:TGUSLExpression read fCondition write fCondition;
       property ThenPart:TGUSLStatement read fThenPart write fThenPart;
       property ElsePart:TGUSLStatement read fElsePart write fElsePart;
     end;

     { TGUSLFor }

     TGUSLFor=class(TGUSLStatement)
      private
       fInit:TGUSLStatement;
       fConditionDeclaration:TGUSLDeclaration;
       fCondition:TGUSLExpression;
       fStep:TGUSLExpression;
       fBody:TGUSLStatement;
      public
       constructor Create;
       destructor Destroy; override;
       property Init:TGUSLStatement read fInit write fInit;
       property ConditionDeclaration:TGUSLDeclaration read fConditionDeclaration write fConditionDeclaration;
       property Condition:TGUSLExpression read fCondition write fCondition;
       property Step:TGUSLExpression read fStep write fStep;
       property Body:TGUSLStatement read fBody write fBody;
     end;

     { TGUSLWhile }

     TGUSLWhile=class(TGUSLStatement)
      private
       fTestAfterBody:boolean;
       fCondition:TGUSLExpression;
       fBody:TGUSLStatement;
      public
       constructor Create;
       destructor Destroy; override;
       property Condition:TGUSLExpression read fCondition write fCondition;
       property TestAfterBody:boolean read fTestAfterBody write fTestAfterBody;
       property Body:TGUSLStatement read fBody write fBody;
     end;

     { TGUSLReturn }

     TGUSLReturn=class(TGUSLStatement)
      private
       fValue:TGUSLExpression;
      public
       constructor Create;
       destructor Destroy; override;
       property Value:TGUSLExpression read fValue write fValue;
     end;

     { TGUSLDiscard }

     TGUSLDiscard=class(TGUSLStatement)
      public
       constructor Create;
       destructor Destroy; override;
     end;

     { TGUSLBreak }

     TGUSLBreak=class(TGUSLStatement)
      public
       constructor Create;
       destructor Destroy; override;
     end;

     { TGUSLContinue }

     TGUSLContinue=class(TGUSLStatement)
      public
       constructor Create;
       destructor Destroy; override;
     end;

     { TGUSLExpressionStatement }

     TGUSLExpressionStatement=class(TGUSLStatement)
      private
       fExpression:TGUSLExpression;
      public
       constructor Create;
       destructor Destroy; override;
       property Expression:TGUSLExpression read fExpression write fExpression;
     end;

     TGUSLParameterMode=(Input,Output,InputOutput);

     { TGUSLParameter }

     TGUSLParameter=class(TGUSLNode)
      private
       fName:TGUSLUTF8String;
       fTypeName:TGUSLUTF8String;
       fParameterType:TGUSLType;
       fDimensions:TGUSLInt32DynamicArray;
       fMode:TGUSLParameterMode;
       fSPIRVByReference:boolean;
       fSPIRVLiteral:boolean;
       fReadOnly:boolean;
       fResourceParameter:boolean;
       fResource:TGUSLVariable;
       fDefault:TGUSLExpression;
       fVariable:TGUSLVariable;
      public
       constructor Create;
       destructor Destroy; override;
       property Name:TGUSLUTF8String read fName write fName;
       property TypeName:TGUSLUTF8String read fTypeName write fTypeName;
       property ParameterType:TGUSLType read fParameterType write fParameterType;
       property Dimensions:TGUSLInt32DynamicArray read fDimensions write fDimensions;
       property Mode:TGUSLParameterMode read fMode write fMode;
       property SPIRVByReference:boolean read fSPIRVByReference write fSPIRVByReference;
       property SPIRVLiteral:boolean read fSPIRVLiteral write fSPIRVLiteral;
       property ReadOnly:boolean read fReadOnly write fReadOnly;
       property ResourceParameter:boolean read fResourceParameter write fResourceParameter;
       property Resource:TGUSLVariable read fResource write fResource;
       property Default:TGUSLExpression read fDefault write fDefault;
       property Variable:TGUSLVariable read fVariable write fVariable;
     end;

     TGUSLParameters=array of TGUSLParameter;

     TGUSLFunctions=array of TGUSLFunction;

     TGUSLSubroutineKind=(None,Signature,Implementation_,Uniform_);

     // One of the three sizes of the workgroup of a kernel: a number, or a specialization constant by its name
     TGUSLKernelSize=record
      Value:TGUSLInt64;
      Name:TGUSLUTF8String;
      Position:TGUSLPosition;

      // Set by the checker for a specialization constant
      Spec:TGUSLVariable;
     end;

     PGUSLKernelSize=^TGUSLKernelSize;

     TGUSLKernelSizes=array[0..2] of TGUSLKernelSize;

     // A shader function, its parameters, body and generic specializations.
     { TGUSLFunction }

     TGUSLFunction=class(TGUSLNode)
      private
       fName:TGUSLUTF8String;
       fGeneric:boolean;
       fGenericNames:TGUSLUTF8StringDynamicArray;
       fActualTypes:TGUSLTypes;

       // Whether it is the kernel, the entry of the program, and the size of its workgroup
       fIsKernel:boolean;
       fStage:TGUSLStage;
       fEarlyFragmentTests:boolean;
       fPostDepthCoverage:boolean;
       fOriginUpperLeft:boolean;
       fPixelCenterInteger:boolean;
       fFragmentDepth:TGUSLFragmentDepth;
       fInterlock:TGUSLInterlock;
       fClipDistanceCount:TGUSLInt32;
       fCullDistanceCount:TGUSLInt32;
       fSampleMaskWords:TGUSLInt32;
       fKernelSizes:TGUSLKernelSizes;
       fTopology:TGUSLTopology;
       fMaxVertices:TGUSLInt32;
       fMaxPrimitives:TGUSLInt32;
       fReturnTypeName:TGUSLUTF8String;
       fReturnDimensions:TGUSLInt32DynamicArray;
       fSubroutineKind:TGUSLSubroutineKind;
       fSubroutineCount:TGUSLInt32;
       fSubroutineLocation:TGUSLInt32;
       fSubroutineTypes:TGUSLFunctions;
       fReturnType:TGUSLType;
       fParameters:TGUSLParameters;
       fBody:TGUSLBlock;

       // For an instance of a generic function: the function it was made of and what T is in it
       fGenericOf:TGUSLFunction;
       fActual:TGUSLType;
       fInstances:TGUSLFunctions;
       fInstanceCount:TGUSLInt32;

       // Checked, and the name the outputs give it
       fChecked:boolean;
       fChecking:boolean;
       fHasExternalEffects:boolean;
       fPrototype:boolean;
       fInstruction:TGUSLInt32;
       fInstructionCapability:TGUSLUTF8String;
       fInstructionExtension:TGUSLUTF8String;
       fEmitName:TGUSLUTF8String;
       fNumber:TGUSLInt32;

       // Where its words begin in those of its module: a generic function is read anew from there for each T
       fFirstToken:TGUSLInt32;
      public
       constructor Create;
       destructor Destroy; override;
       // Storage for the parameters in declaration order.
       procedure ResizeParameters(const aCount:TGUSLInt32);
       // Storage for generic specializations. InstanceCount counts the populated slots.
       procedure ResizeInstances(const aCount:TGUSLInt32);
       // The index in the specialization tuple, or -1 for an ordinary type name.
       function GenericIndex(const aName:TGUSLUTF8String):TGUSLInt32;
       property GenericNames:TGUSLUTF8StringDynamicArray read fGenericNames write fGenericNames;
       property ActualTypes:TGUSLTypes read fActualTypes write fActualTypes;
       property Name:TGUSLUTF8String read fName write fName;
       property Generic:boolean read fGeneric write fGeneric;
       property IsKernel:boolean read fIsKernel write fIsKernel;
       property Stage:TGUSLStage read fStage write fStage;
       property EarlyFragmentTests:boolean read fEarlyFragmentTests write fEarlyFragmentTests;
       property PostDepthCoverage:boolean read fPostDepthCoverage write fPostDepthCoverage;
       property OriginUpperLeft:boolean read fOriginUpperLeft write fOriginUpperLeft;
       property PixelCenterInteger:boolean read fPixelCenterInteger write fPixelCenterInteger;
       property FragmentDepth:TGUSLFragmentDepth read fFragmentDepth write fFragmentDepth;
       property Interlock:TGUSLInterlock read fInterlock write fInterlock;
       property ClipDistanceCount:TGUSLInt32 read fClipDistanceCount write fClipDistanceCount;
       property CullDistanceCount:TGUSLInt32 read fCullDistanceCount write fCullDistanceCount;
       property SampleMaskWords:TGUSLInt32 read fSampleMaskWords write fSampleMaskWords;
       property KernelSizes:TGUSLKernelSizes read fKernelSizes write fKernelSizes;
       property Topology:TGUSLTopology read fTopology write fTopology;
       property MaxVertices:TGUSLInt32 read fMaxVertices write fMaxVertices;
       property MaxPrimitives:TGUSLInt32 read fMaxPrimitives write fMaxPrimitives;
       property ReturnTypeName:TGUSLUTF8String read fReturnTypeName write fReturnTypeName;
       property ReturnDimensions:TGUSLInt32DynamicArray read fReturnDimensions write fReturnDimensions;
       property SubroutineKind:TGUSLSubroutineKind read fSubroutineKind write fSubroutineKind;
       property SubroutineCount:TGUSLInt32 read fSubroutineCount write fSubroutineCount;
       property SubroutineLocation:TGUSLInt32 read fSubroutineLocation write fSubroutineLocation;
       property SubroutineTypes:TGUSLFunctions read fSubroutineTypes write fSubroutineTypes;
       property ReturnType:TGUSLType read fReturnType write fReturnType;
       property Parameters:TGUSLParameters read fParameters write fParameters;
       property Body:TGUSLBlock read fBody write fBody;
       property GenericOf:TGUSLFunction read fGenericOf write fGenericOf;
       property Actual:TGUSLType read fActual write fActual;
       property Instances:TGUSLFunctions read fInstances write fInstances;
       property InstanceCount:TGUSLInt32 read fInstanceCount write fInstanceCount;
       property Checked:boolean read fChecked write fChecked;
       property Checking:boolean read fChecking write fChecking;
       property HasExternalEffects:boolean read fHasExternalEffects write fHasExternalEffects;
       property Prototype:boolean read fPrototype write fPrototype;
       property Instruction:TGUSLInt32 read fInstruction write fInstruction;
       property InstructionCapability:TGUSLUTF8String read fInstructionCapability write fInstructionCapability;
       property InstructionExtension:TGUSLUTF8String read fInstructionExtension write fInstructionExtension;
       property EmitName:TGUSLUTF8String read fEmitName write fEmitName;
       property Number:TGUSLInt32 read fNumber write fNumber;
       property FirstToken:TGUSLInt32 read fFirstToken write fFirstToken;
     end;

     TGUSLStructMemberNames=array of TGUSLUTF8String;
     // One flat-interpolation flag per struct member.
     TGUSLStructMemberFlags=array of boolean;
     TGUSLStructMemberInterpolations=array of TGUSLInterpolations;

     { TGUSLStructDeclaration }

     // A struct: the types and the names of its members, each with where it stands
     TGUSLStructDeclaration=class(TGUSLNode)
      private
       fName:TGUSLUTF8String;
       fMemberTypeNames:TGUSLStructMemberNames;
       fSPIRVType:TGUSLSPIRVSpecifier;
       fMemberNames:TGUSLStructMemberNames;
       fMemberPositions:TGUSLPositions;
       fMemberFlat:TGUSLStructMemberFlags;
       fMemberInterpolation:TGUSLStructMemberInterpolations;
       fMemberLayouts:TGUSLMemberLayouts;
       fInterfaceBlock:boolean;
       fBlockVariable:TGUSLVariable;
       fMemberLengths:TGUSLInt32DynamicArray;
       fMemberInnerLengths:TGUSLArrayDimensions;

       // Made by the checker
       fStruct:TGUSLStructType;
      public
       constructor Create;
       destructor Destroy; override;
       // Member names, types, positions and qualifiers share a common index.
       procedure ResizeMembers(const aCount:TGUSLInt32);
       property Name:TGUSLUTF8String read fName write fName;
       property MemberTypeNames:TGUSLStructMemberNames read fMemberTypeNames write fMemberTypeNames;
       property SPIRVType:TGUSLSPIRVSpecifier read fSPIRVType write fSPIRVType;
       property MemberNames:TGUSLStructMemberNames read fMemberNames write fMemberNames;
       property MemberPositions:TGUSLPositions read fMemberPositions write fMemberPositions;
       property MemberFlat:TGUSLStructMemberFlags read fMemberFlat write fMemberFlat;
       property MemberInterpolation:TGUSLStructMemberInterpolations read fMemberInterpolation write fMemberInterpolation;
       property MemberLayouts:TGUSLMemberLayouts read fMemberLayouts;
       property InterfaceBlock:boolean read fInterfaceBlock write fInterfaceBlock;
       property BlockVariable:TGUSLVariable read fBlockVariable write fBlockVariable;
       property MemberLengths:TGUSLInt32DynamicArray read fMemberLengths write fMemberLengths;
       property MemberInnerLengths:TGUSLArrayDimensions read fMemberInnerLengths write fMemberInnerLengths;
       property Struct:TGUSLStructType read fStruct write fStruct;
     end;

     TGUSLStructDeclarations=array of TGUSLStructDeclaration;

     { TGUSLGlobalDeclaration }

     // A buffer, a push constant, a specialization constant or a shared array: its variable, the name of its type, the
     // value of a specialization constant, the length of a shared array as a number or as the name of a
     // specialization constant
     TGUSLGlobalDeclaration=class(TGUSLNode)
      private
       fVariable:TGUSLVariable;
       fParamInfo:TGUSLParamInfo;
       fTypeName:TGUSLUTF8String;
       fDefault:TGUSLExpression;
       fLengthValue:TGUSLInt64;
       fLengthName:TGUSLUTF8String;
       fLengthPosition:TGUSLPosition;
      public
       constructor Create;
       destructor Destroy; override;
       property Variable:TGUSLVariable read fVariable write fVariable;
       property ParamInfo:TGUSLParamInfo read fParamInfo write fParamInfo;
       property TypeName:TGUSLUTF8String read fTypeName write fTypeName;
       property Default:TGUSLExpression read fDefault write fDefault;
       property LengthValue:TGUSLInt64 read fLengthValue write fLengthValue;
       property LengthName:TGUSLUTF8String read fLengthName write fLengthName;
       property LengthPosition:TGUSLPosition read fLengthPosition write fLengthPosition;
     end;

     TGUSLGlobalDeclarations=array of TGUSLGlobalDeclaration;

     TGUSLDeclarations=array of TGUSLDeclaration;

     TGUSLImportNames=array of TGUSLUTF8String;

     { TGUSLBufferReferenceDeclaration }

     // The declaration owns the identity used by all occurrences of its reference type.
     TGUSLBufferReferenceDeclaration=class(TGUSLNode)
      private
       fElementName:TGUSLUTF8String;
       fDescription:TGUSLBufferReferenceType;
       function GetDescription:PGUSLBufferReferenceType;
      public
       constructor Create;
       destructor Destroy; override;
       property ElementName:TGUSLUTF8String read fElementName write fElementName;
       property Description:PGUSLBufferReferenceType read GetDescription;
     end;

     TGUSLBufferReferenceDeclarations=array of TGUSLBufferReferenceDeclaration;

     { TGUSLModule }

     // What one source declares: its imports with where they stand, its structs, its buffers, push constants,
     // specialization constants and shared arrays in their order, its constants and its functions
     TGUSLModule=class(TGUSLNode)
      private
       fName:TGUSLUTF8String;
       fTokens:TGUSLTokens;
       fPrecise:boolean;
       fInvariantPosition:boolean;
       fImports:TGUSLImportNames;
       fImportPositions:TGUSLPositions;
       fStructs:TGUSLStructDeclarations;
       fSPIRVModes:TGUSLSPIRVSpecifiers;
       fReferences:TGUSLBufferReferenceDeclarations;
       fGlobals:TGUSLGlobalDeclarations;
       fConstants:TGUSLDeclarations;
       fFunctions:TGUSLFunctions;
      public
       constructor Create;
       destructor Destroy; override;
       // Import names and their source positions share a common index.
       procedure ResizeImports(const aCount:TGUSLInt32);
       // Storage for struct declarations.
       procedure ResizeStructs(const aCount:TGUSLInt32);
       procedure ResizeReferences(const aCount:TGUSLInt32);
       // Storage for global variables and shader resources.
       procedure ResizeGlobals(const aCount:TGUSLInt32);
       // Storage for module constants.
       procedure ResizeConstants(const aCount:TGUSLInt32);
       // Storage for functions and stage entry points.
       procedure ResizeFunctions(const aCount:TGUSLInt32);
       property Name:TGUSLUTF8String read fName write fName;
       property Tokens:TGUSLTokens read fTokens write fTokens;
       property Precise:boolean read fPrecise write fPrecise;
       property InvariantPosition:boolean read fInvariantPosition write fInvariantPosition;
       property Imports:TGUSLImportNames read fImports write fImports;
       property ImportPositions:TGUSLPositions read fImportPositions write fImportPositions;
       property Structs:TGUSLStructDeclarations read fStructs write fStructs;
       property SPIRVModes:TGUSLSPIRVSpecifiers read fSPIRVModes write fSPIRVModes;
       property References:TGUSLBufferReferenceDeclarations read fReferences;
       property Globals:TGUSLGlobalDeclarations read fGlobals write fGlobals;
       property Constants:TGUSLDeclarations read fConstants write fConstants;
       property Functions:TGUSLFunctions read fFunctions write fFunctions;
     end;

     TGUSLModules=array of TGUSLModule;

// Component-wise relational functions use the same operations as vector comparisons.
const GUSLComparisonNames:array[TGUSLBinaryOperator.Equal..TGUSLBinaryOperator.GreaterEqual] of TGUSLUTF8String=
       (
        'equal','notEqual','lessThan','lessThanEqual','greaterThan','greaterThanEqual'
       );

// The declaration behind a named resource or an indexed descriptor.
function GUSLResourceVariable(const aExpression:TGUSLExpression):TGUSLVariable;
function GUSLTextureOffsetText(const aCall:TGUSLCall;const aVectorName:TGUSLUTF8String;const aVectorIndex:TGUSLInt32):TGUSLUTF8String;

// The nearest physical dereference underlying this member or element.
function GUSLPhysicalElement(const aExpression:TGUSLExpression):TGUSLIndex;

implementation

function GUSLPhysicalElement(const aExpression:TGUSLExpression):TGUSLIndex;
var Target:TGUSLExpression;
begin
 Target:=aExpression;
 while assigned(Target) do begin
  if Target is TGUSLIndex then begin
   if assigned(TGUSLIndex(Target).fAddressReference) then begin
    result:=TGUSLIndex(Target);
    exit;
   end;
   Target:=TGUSLIndex(Target).fTarget;
  end else if Target is TGUSLMember then begin
   Target:=TGUSLMember(Target).fTarget;
  end else begin
   break;
  end;
 end;
 result:=nil;
end;

function GUSLResourceVariable(const aExpression:TGUSLExpression):TGUSLVariable;
var Target:TGUSLExpression;
begin
 Target:=aExpression;
 if Target is TGUSLIndex then begin
  Target:=TGUSLIndex(Target).Target;
 end;
 if Target is TGUSLNameExpression then begin
  result:=TGUSLNameExpression(Target).Variable;
 end else begin
  result:=nil;
 end;
end;

function GUSLTextureOffsetText(const aCall:TGUSLCall;const aVectorName:TGUSLUTF8String;const aVectorIndex:TGUSLInt32):TGUSLUTF8String;
var Index,Width:TGUSLInt32;
begin
 Width:=aCall.Arguments[aCall.OffsetArgument].ExpressionType.Size;
 if Width=1 then begin
  result:=IntToStr(aCall.OffsetValues[aVectorIndex]);
  exit;
 end;
 result:=aVectorName+IntToStr(Width)+'(';
 for Index:=0 to Width-1 do begin
  if Index<>0 then begin
   result:=result+',';
  end;
  result:=result+IntToStr(aCall.OffsetValues[(aVectorIndex*Width)+Index]);
 end;
 result:=result+')';
end;

{ TGUSLArena }

constructor TGUSLArena.Create;
begin
 inherited Create;
 fNodes:=TObjectList.Create(true);
end;

destructor TGUSLArena.Destroy;
begin
 FreeAndNil(fNodes);
 inherited Destroy;
end;

function TGUSLArena.Own(const aNode:TObject):TObject;
begin
 fNodes.Add(aNode);
 result:=aNode;
end;

{ TGUSLNode }

constructor TGUSLNode.Create;
begin
 inherited Create;
end;

destructor TGUSLNode.Destroy;
begin
 inherited Destroy;
end;

{ TGUSLVariable }

constructor TGUSLVariable.Create;
begin
 inherited Create;
 fLocationComponent:=-1;
 fColorIndex:=-1;
 fFeedbackBuffer:=-1;
 fFeedbackOffset:=-1;
 fFeedbackStride:=-1;
 fCounterOffset:=-1;
end;

destructor TGUSLVariable.Destroy;
begin
 FreeAndNil(fInitializerError);
 inherited Destroy;
end;

// Dependent uses share the original source location, including the module it came from.
procedure TGUSLVariable.RememberInitializerError(const aError:EGUSLError);
begin
 FreeAndNil(fInitializerError);
 fInitializerError:=EGUSLError.CreateAt(aError.Position,aError.Message,aError.Module);
end;

procedure TGUSLVariable.RaiseInitializerError;
begin
 if assigned(fInitializerError) then begin
  raise EGUSLError.CreateAt(fInitializerError.Position,fInitializerError.Message,fInitializerError.Module);
 end;
end;

function TGUSLVariable.GetConstantValue:TGUSLExpression;
begin
 if fKind=TGUSLVariableKind.Constant then begin
  RaiseInitializerError;
 end;
 result:=fConstantValue;
end;

// Return the default specialization value in the representation consumed by the device.
function TGUSLVariable.SpecializationBits:TGUSLUInt64;
var SingleValue:TGUSLFloat;
    WordValue:TGUSLUInt32;
begin
 case fVariableType.Base of
  TGUSLBase.Double_:begin
   Move(fSpecFloat,result,SizeOf(result));
  end;
  TGUSLBase.Float:begin
   SingleValue:=fSpecFloat;
   Move(SingleValue,WordValue,SizeOf(WordValue));
   result:=WordValue;
  end;
  else begin
   result:=TGUSLUInt32(fSpecInt);
  end;
 end;
end;

{ TGUSLExpression }

constructor TGUSLExpression.Create;
begin
 inherited Create;
end;

destructor TGUSLExpression.Destroy;
begin
 inherited Destroy;
end;

{ TGUSLLiteral }

constructor TGUSLLiteral.Create;
begin
 inherited Create;
end;

destructor TGUSLLiteral.Destroy;
begin
 inherited Destroy;
end;

{ TGUSLNameExpression }

constructor TGUSLNameExpression.Create;
begin
 inherited Create;
end;

destructor TGUSLNameExpression.Destroy;
begin
 inherited Destroy;
end;

{ TGUSLUnary }

constructor TGUSLUnary.Create;
begin
 inherited Create;
end;

destructor TGUSLUnary.Destroy;
begin
 inherited Destroy;
end;

{ TGUSLBinary }

constructor TGUSLBinary.Create;
begin
 inherited Create;
end;

destructor TGUSLBinary.Destroy;
begin
 inherited Destroy;
end;

{ TGUSLConditional }

constructor TGUSLConditional.Create;
begin
 inherited Create;
end;

destructor TGUSLConditional.Destroy;
begin
 inherited Destroy;
end;

{ TGUSLAssignment }

constructor TGUSLAssignment.Create;
begin
 inherited Create;
end;

destructor TGUSLAssignment.Destroy;
begin
 inherited Destroy;
end;

{ TGUSLCall }

constructor TGUSLCall.Create;
begin
 inherited Create;
 fOffsetArgument:=-1;
 fBiasArgument:=-1;
end;

destructor TGUSLCall.Destroy;
begin
 inherited Destroy;
end;

procedure TGUSLCall.ResizeArguments(const aCount:TGUSLInt32);
begin
 SetLength(fArguments,aCount);
 SetLength(fArgumentNames,aCount);
end;

{ TGUSLMember }

constructor TGUSLMember.Create;
begin
 inherited Create;
end;

destructor TGUSLMember.Destroy;
begin
 inherited Destroy;
end;

{ TGUSLIndex }

constructor TGUSLIndex.Create;
begin
 inherited Create;
end;

destructor TGUSLIndex.Destroy;
begin
 inherited Destroy;
end;

{ TGUSLConvert }

constructor TGUSLConvert.Create;
begin
 inherited Create;
end;

destructor TGUSLConvert.Destroy;
begin
 inherited Destroy;
end;

{ TGUSLStatement }

constructor TGUSLStatement.Create;
begin
 inherited Create;
end;

destructor TGUSLStatement.Destroy;
begin
 inherited Destroy;
end;

{ TGUSLSwitch }

constructor TGUSLSwitch.Create;
begin
 inherited Create;
end;

destructor TGUSLSwitch.Destroy;
begin
 inherited Destroy;
end;

{ TGUSLDiscard }

constructor TGUSLDiscard.Create;
begin
 inherited Create;
end;

destructor TGUSLDiscard.Destroy;
begin
 inherited Destroy;
end;

{ TGUSLBreak }

constructor TGUSLBreak.Create;
begin
 inherited Create;
end;

destructor TGUSLBreak.Destroy;
begin
 inherited Destroy;
end;

{ TGUSLContinue }

constructor TGUSLContinue.Create;
begin
 inherited Create;
end;

destructor TGUSLContinue.Destroy;
begin
 inherited Destroy;
end;

{ TGUSLBlock }

constructor TGUSLBlock.Create;
begin
 inherited Create;
end;

destructor TGUSLBlock.Destroy;
begin
 inherited Destroy;
end;

procedure TGUSLBlock.ResizeStatements(const aCount:TGUSLInt32);
begin
 SetLength(fStatements,aCount);
end;

{ TGUSLDeclaration }

constructor TGUSLDeclaration.Create;
begin
 inherited Create;
end;

destructor TGUSLDeclaration.Destroy;
begin
 inherited Destroy;
end;

procedure TGUSLDeclaration.ResizeVariables(const aCount:TGUSLInt32);
begin
 SetLength(fVariables,aCount);
 SetLength(fInitializers,aCount);
end;

{ TGUSLIf }

constructor TGUSLIf.Create;
begin
 inherited Create;
end;

destructor TGUSLIf.Destroy;
begin
 inherited Destroy;
end;

{ TGUSLFor }

constructor TGUSLFor.Create;
begin
 inherited Create;
end;

destructor TGUSLFor.Destroy;
begin
 inherited Destroy;
end;

{ TGUSLWhile }

constructor TGUSLWhile.Create;
begin
 inherited Create;
end;

destructor TGUSLWhile.Destroy;
begin
 inherited Destroy;
end;

{ TGUSLReturn }

constructor TGUSLReturn.Create;
begin
 inherited Create;
end;

destructor TGUSLReturn.Destroy;
begin
 inherited Destroy;
end;

{ TGUSLExpressionStatement }

constructor TGUSLExpressionStatement.Create;
begin
 inherited Create;
end;

destructor TGUSLExpressionStatement.Destroy;
begin
 inherited Destroy;
end;

{ TGUSLParameter }

constructor TGUSLParameter.Create;
begin
 inherited Create;
end;

destructor TGUSLParameter.Destroy;
begin
 inherited Destroy;
end;

{ TGUSLFunction }

constructor TGUSLFunction.Create;
begin
 inherited Create;
 fInstruction:=-1;
end;

destructor TGUSLFunction.Destroy;
begin
 inherited Destroy;
end;

function TGUSLFunction.GenericIndex(const aName:TGUSLUTF8String):TGUSLInt32;
begin
 for result:=0 to length(fGenericNames)-1 do begin
  if fGenericNames[result]=aName then begin
   exit;
  end;
 end;
 result:=-1;
end;

procedure TGUSLFunction.ResizeParameters(const aCount:TGUSLInt32);
begin
 SetLength(fParameters,aCount);
end;

procedure TGUSLFunction.ResizeInstances(const aCount:TGUSLInt32);
begin
 SetLength(fInstances,aCount);
end;

{ TGUSLStructDeclaration }

constructor TGUSLStructDeclaration.Create;
begin
 inherited Create;
end;

destructor TGUSLStructDeclaration.Destroy;
begin
 inherited Destroy;
end;

procedure TGUSLStructDeclaration.ResizeMembers(const aCount:TGUSLInt32);
begin
 SetLength(fMemberNames,aCount);
 SetLength(fMemberTypeNames,aCount);
 SetLength(fMemberPositions,aCount);
 SetLength(fMemberFlat,aCount);
 SetLength(fMemberInterpolation,aCount);
 SetLength(fMemberLayouts,aCount);
 SetLength(fMemberLengths,aCount);
 SetLength(fMemberInnerLengths,aCount);
end;

{ TGUSLGlobalDeclaration }

constructor TGUSLGlobalDeclaration.Create;
begin
 inherited Create;
end;

destructor TGUSLGlobalDeclaration.Destroy;
begin
 inherited Destroy;
end;

{ TGUSLBufferReferenceDeclaration }

constructor TGUSLBufferReferenceDeclaration.Create;
begin
 inherited Create;
end;

destructor TGUSLBufferReferenceDeclaration.Destroy;
begin
 inherited Destroy;
end;

function TGUSLBufferReferenceDeclaration.GetDescription:PGUSLBufferReferenceType;
begin
 result:=@fDescription;
end;

{ TGUSLModule }

constructor TGUSLModule.Create;
begin
 inherited Create;
end;

destructor TGUSLModule.Destroy;
begin
 inherited Destroy;
end;

procedure TGUSLModule.ResizeImports(const aCount:TGUSLInt32);
begin
 SetLength(fImports,aCount);
 SetLength(fImportPositions,aCount);
end;

procedure TGUSLModule.ResizeStructs(const aCount:TGUSLInt32);
begin
 SetLength(fStructs,aCount);
end;

procedure TGUSLModule.ResizeReferences(const aCount:TGUSLInt32);
begin
 SetLength(fReferences,aCount);
end;

procedure TGUSLModule.ResizeGlobals(const aCount:TGUSLInt32);
begin
 SetLength(fGlobals,aCount);
end;

procedure TGUSLModule.ResizeConstants(const aCount:TGUSLInt32);
begin
 SetLength(fConstants,aCount);
end;

procedure TGUSLModule.ResizeFunctions(const aCount:TGUSLInt32);
begin
 SetLength(fFunctions,aCount);
end;

end.
