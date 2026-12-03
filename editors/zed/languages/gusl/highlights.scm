(comment) @comment
(number) @number
(boolean) @boolean

["if" "else" "for" "while" "do" "switch" "case" "default" "discard" "return" "continue" "break" "import" "struct"] @keyword
["vertex" "fragment" "kernel" "task" "mesh" "rayGen" "intersection" "closestHit" "anyHit" "miss" "callable"] @keyword
["const" "buffer" "push" "spec" "shared" "auto" "in" "out" "readonly" "writeonly" "flat" "perPrimitive" "payload"
 "rayPayload" "callableData" "hitAttribute" "shaderRecord" "accelerationStructure" "uniform" (block_layout)
 "uniform_value" "subroutine" "precision" "invariant" "coherent" "restrict" "volatile" (type_qualifier)] @keyword
[(sampled_type) (image_type) (attachment_type) "sampler"] @type
["layout" "atomic_uint"] @keyword
(layout (identifier) @attribute)
(layout ["row_major" "column_major"] @attribute)
(member_layout ["row_major" "column_major" "offset" "align"] @attribute)
(block_declaration name: (identifier) @variable)
[(interpolation) "inout" "early_fragment_tests" "post_depth_coverage" "pixel_interlock_ordered" "pixel_interlock_unordered"
 "origin_upper_left" "pixel_center_integer" "depth_any" "depth_greater" "depth_less" "depth_unchanged"
 "sample_interlock_ordered" "sample_interlock_unordered" "clip_distances" "cull_distances" "sample_mask_words" "demote"] @keyword
(global_declaration format: (identifier) @type)

((identifier) @variable.builtin
 (#any-of? @variable.builtin "globalID" "localID" "groupID" "groupCount" "localIndex"
   "subgroupSize" "subgroupInvocation" "subgroupID" "subgroupCount" "workgroupSize"
   "vertexIndex" "instanceIndex" "baseVertex" "baseInstance" "drawID" "viewIndex"
   "fragCoord" "frontFacing" "sampleID" "samplePosition" "helperInvocation" "fragDepth"
   "pointSize" "pointCoord" "clipDistance" "cullDistance" "sampleMaskIn" "sampleMask"
   "baryCoord" "baryCoordNoPersp" "primitiveID" "layer" "viewportIndex" "numSamples"
   "meshPosition" "meshPointSize" "meshClipDistance" "meshCullDistance" "primitiveLayer" "primitiveViewportIndex"
   "primitiveCull" "primitiveIndices" "launchID" "launchSize" "instanceID" "instanceCustomIndex"
   "geometryIndex" "worldRayOrigin" "worldRayDirection" "objectRayOrigin" "objectRayDirection"
   "rayTMin" "rayTMax" "incomingRayFlags" "objectToWorld" "worldToObject" "hitKind"))

(_ type: (identifier) @type)
(struct_declaration name: (identifier) @type)
(buffer_reference_declaration ["buffer_reference" "align"] @keyword)
(buffer_reference_declaration name: (identifier) @type)
(function_definition name: (identifier) @function)
(instruction_declaration "spirv_instruction" @keyword)
["spirv_type" "spirv_execution_mode" "spirv_storage_class" "spirv_decorate" "spirv_by_reference" "spirv_literal"] @keyword
(spirv_type_declaration name: (identifier) @type)
(spirv_arguments (identifier) @constant)
(call_expression function: (identifier) @function.builtin (#eq? @function.builtin "spirv_id"))
(param_declaration ["param" "color"] @keyword)
(param_declaration name: (identifier) @variable)
(param_bound) @number
(instruction_declaration opcode: (identifier) @constant)
(instruction_declaration name: (identifier) @function)
(instruction_attribute ["opcode" "capability" "extension"] @attribute)
(extension_name) @string
(subroutine_declaration name: (identifier) @type)
(binary_expression ["==" "!="] @operator)
(call_expression function: (identifier) @function)
(call_expression function: (identifier) @function.builtin
 (#any-of? @function.builtin "equal" "notEqual" "lessThan" "lessThanEqual" "greaterThan" "greaterThanEqual"))
(typed_address_call function: (identifier) @function)
(member_expression member: (identifier) @property)
(parameter name: (identifier) @variable.parameter)
(named_argument name: (identifier) @property)
(member_declaration (declarator name: (identifier) @property))

["." "," ";" ":"] @punctuation.delimiter
["(" ")" "[" "]" "{" "}"] @punctuation.bracket
