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

unit GUSL.ShaderLanguage.RayTracing;
{$i GUSL.inc}

// Ray pipeline and inline query operations shared by the checker and shader backends.

interface

uses GUSL.Types,GUSL.ShaderLanguage.Types;

type // The available ray pipeline and inline query operations.
     TGUSLRayOperation=(
      Trace,Report,Ignore,TerminateRay,Execute,
      Init,Proceed,Confirm,Generate,Terminate,
      CandidateType,CandidateT,CandidateInstanceCustomIndex,CandidateInstanceID,CandidateGeometryIndex,
      CandidatePrimitiveIndex,CandidateBarycentrics,CandidateFrontFacing,CommittedType,CommittedT,
      CommittedInstanceCustomIndex,CommittedInstanceID,CommittedGeometryIndex,CommittedPrimitiveIndex,CommittedBarycentrics,
      CommittedFrontFacing,Flags,CandidateObjectToWorld,CommittedObjectToWorld,CandidateWorldToObject,CommittedWorldToObject
     );

     // Which intersection of an inline query the operation reads.
     TGUSLIntersectionSelector=(None,Candidate,Committed);

     // The GUSL result type, SPIR-V opcode and Metal method for an operation.
     TGUSLRayOperationInfo=record
      Name:shortstring;
      Opcode:TGUSLUInt32;
      Base:TGUSLBase;
      Components:byte;
      Selector:TGUSLIntersectionSelector;
      MetalMethod:shortstring;
     end;

const GUSLRayOperations:array[TGUSLRayOperation] of TGUSLRayOperationInfo=(
       (Name:'traceRay';Opcode:4445;Base:TGUSLBase.Void;Components:1;Selector:TGUSLIntersectionSelector.None;MetalMethod:''),
       (Name:'reportIntersection';Opcode:5334;Base:TGUSLBase.Bool;Components:1;Selector:TGUSLIntersectionSelector.None;MetalMethod:''),
       (Name:'ignoreIntersection';Opcode:4448;Base:TGUSLBase.Void;Components:1;Selector:TGUSLIntersectionSelector.None;MetalMethod:''),
       (Name:'terminateRay';Opcode:4449;Base:TGUSLBase.Void;Components:1;Selector:TGUSLIntersectionSelector.None;MetalMethod:''),
       (Name:'executeCallable';Opcode:4446;Base:TGUSLBase.Void;Components:1;Selector:TGUSLIntersectionSelector.None;MetalMethod:''),
       (Name:'rayQueryInit';Opcode:4473;Base:TGUSLBase.Void;Components:1;Selector:TGUSLIntersectionSelector.None;MetalMethod:''),
       (Name:'rayQueryProceed';Opcode:4477;Base:TGUSLBase.Bool;Components:1;Selector:TGUSLIntersectionSelector.None;MetalMethod:'next'),
       (Name:'rayQueryConfirmTriangle';Opcode:4476;Base:TGUSLBase.Void;Components:1;Selector:TGUSLIntersectionSelector.None;MetalMethod:'commit_triangle_intersection'),
       (Name:'rayQueryGenerateIntersection';Opcode:4475;Base:TGUSLBase.Void;Components:1;Selector:TGUSLIntersectionSelector.None;MetalMethod:'commit_bounding_box_intersection'),
       (Name:'rayQueryTerminate';Opcode:4474;Base:TGUSLBase.Void;Components:1;Selector:TGUSLIntersectionSelector.None;MetalMethod:'abort'),
       (Name:'rayQueryCandidateType';Opcode:4479;Base:TGUSLBase.UInt;Components:1;Selector:TGUSLIntersectionSelector.Candidate;MetalMethod:'get_candidate_intersection_type'),
       (Name:'rayQueryCandidateT';Opcode:6018;Base:TGUSLBase.Float;Components:1;Selector:TGUSLIntersectionSelector.Candidate;MetalMethod:'get_candidate_triangle_distance'),
       (Name:'rayQueryCandidateInstanceCustomIndex';Opcode:6019;Base:TGUSLBase.UInt;Components:1;Selector:TGUSLIntersectionSelector.Candidate;MetalMethod:'get_candidate_user_instance_id'),
       (Name:'rayQueryCandidateInstanceID';Opcode:6020;Base:TGUSLBase.UInt;Components:1;Selector:TGUSLIntersectionSelector.Candidate;MetalMethod:'get_candidate_instance_id'),
       (Name:'rayQueryCandidateGeometryIndex';Opcode:6022;Base:TGUSLBase.UInt;Components:1;Selector:TGUSLIntersectionSelector.Candidate;MetalMethod:'get_candidate_geometry_id'),
       (Name:'rayQueryCandidatePrimitiveIndex';Opcode:6023;Base:TGUSLBase.UInt;Components:1;Selector:TGUSLIntersectionSelector.Candidate;MetalMethod:'get_candidate_primitive_id'),
       (Name:'rayQueryCandidateBarycentrics';Opcode:6024;Base:TGUSLBase.Float;Components:2;Selector:TGUSLIntersectionSelector.Candidate;MetalMethod:'get_candidate_triangle_barycentric_coord'),
       (Name:'rayQueryCandidateFrontFacing';Opcode:6025;Base:TGUSLBase.Bool;Components:1;Selector:TGUSLIntersectionSelector.Candidate;MetalMethod:'is_candidate_triangle_front_facing'),
       (Name:'rayQueryCommittedType';Opcode:4479;Base:TGUSLBase.UInt;Components:1;Selector:TGUSLIntersectionSelector.Committed;MetalMethod:'get_committed_intersection_type'),
       (Name:'rayQueryCommittedT';Opcode:6018;Base:TGUSLBase.Float;Components:1;Selector:TGUSLIntersectionSelector.Committed;MetalMethod:'get_committed_distance'),
       (Name:'rayQueryCommittedInstanceCustomIndex';Opcode:6019;Base:TGUSLBase.UInt;Components:1;Selector:TGUSLIntersectionSelector.Committed;MetalMethod:'get_committed_user_instance_id'),
       (Name:'rayQueryCommittedInstanceID';Opcode:6020;Base:TGUSLBase.UInt;Components:1;Selector:TGUSLIntersectionSelector.Committed;MetalMethod:'get_committed_instance_id'),
       (Name:'rayQueryCommittedGeometryIndex';Opcode:6022;Base:TGUSLBase.UInt;Components:1;Selector:TGUSLIntersectionSelector.Committed;MetalMethod:'get_committed_geometry_id'),
       (Name:'rayQueryCommittedPrimitiveIndex';Opcode:6023;Base:TGUSLBase.UInt;Components:1;Selector:TGUSLIntersectionSelector.Committed;MetalMethod:'get_committed_primitive_id'),
       (Name:'rayQueryCommittedBarycentrics';Opcode:6024;Base:TGUSLBase.Float;Components:2;Selector:TGUSLIntersectionSelector.Committed;MetalMethod:'get_committed_triangle_barycentric_coord'),
       (Name:'rayQueryCommittedFrontFacing';Opcode:6025;Base:TGUSLBase.Bool;Components:1;Selector:TGUSLIntersectionSelector.Committed;MetalMethod:'is_committed_triangle_front_facing'),
       (Name:'rayQueryFlags';Opcode:6017;Base:TGUSLBase.UInt;Components:1;Selector:TGUSLIntersectionSelector.None;MetalMethod:''),
       (Name:'rayQueryCandidateObjectToWorld';Opcode:6031;Base:TGUSLBase.Float;Components:4;Selector:TGUSLIntersectionSelector.Candidate;MetalMethod:'get_candidate_object_to_world_transform'),
       (Name:'rayQueryCommittedObjectToWorld';Opcode:6031;Base:TGUSLBase.Float;Components:4;Selector:TGUSLIntersectionSelector.Committed;MetalMethod:'get_committed_object_to_world_transform'),
       (Name:'rayQueryCandidateWorldToObject';Opcode:6032;Base:TGUSLBase.Float;Components:4;Selector:TGUSLIntersectionSelector.Candidate;MetalMethod:'get_candidate_world_to_object_transform'),
       (Name:'rayQueryCommittedWorldToObject';Opcode:6032;Base:TGUSLBase.Float;Components:4;Selector:TGUSLIntersectionSelector.Committed;MetalMethod:'get_committed_world_to_object_transform')
      );

type // Named constants shared by the compiler and editor completions.
     TGUSLRayConstantInfo=record
      Name:shortstring;
      Value:TGUSLUInt32;
     end;

const GUSLRayConstants:array[0..16] of TGUSLRayConstantInfo=(
       (Name:'rayFlagsNone';Value:0),(Name:'rayFlagsOpaque';Value:1),(Name:'rayFlagsNoOpaque';Value:2),
       (Name:'rayFlagsTerminateOnFirstHit';Value:4),(Name:'rayFlagsSkipClosestHit';Value:8),
       (Name:'rayFlagsCullBackFacingTriangles';Value:16),(Name:'rayFlagsCullFrontFacingTriangles';Value:32),
       (Name:'rayFlagsCullOpaque';Value:64),(Name:'rayFlagsCullNoOpaque';Value:128),
       (Name:'rayFlagsSkipTriangles';Value:256),(Name:'rayFlagsSkipAABBs';Value:512),
       (Name:'hitKindFrontFacingTriangle';Value:254),(Name:'hitKindBackFacingTriangle';Value:255),
       (Name:'hitNone';Value:0),(Name:'hitTriangle';Value:1),(Name:'hitAABB';Value:2),(Name:'hitGenerated';Value:2)
      );

// Whether aName names a ray flag or hit kind, and its numeric value when found.
function GUSLRayConstant(const aName:TGUSLUTF8String;out aValue:TGUSLUInt32):boolean;

implementation

function GUSLRayConstant(const aName:TGUSLUTF8String;out aValue:TGUSLUInt32):boolean;
var Index:TGUSLInt32;
begin
 for Index:=0 to length(GUSLRayConstants)-1 do begin
  if GUSLRayConstants[Index].Name=aName then begin
   aValue:=GUSLRayConstants[Index].Value;
   result:=true;
   exit;
  end;
 end;
 result:=false;
end;

end.
