(struct_declaration "struct" @context name: (identifier) @name) @item
(spirv_type_declaration "spirv_type" @context name: (identifier) @name) @item
(spirv_global type: (identifier) @context name: (identifier) @name) @item
(instruction_declaration "spirv_instruction" @context name: (identifier) @name) @item
(param_declaration "param" @context "color"? @context type: (identifier) @context name: (identifier) @name) @item
(block_declaration type: (identifier) @context name: (identifier) @name) @item
(block_declaration !type name: (identifier) @name) @item
(block_declaration type: (identifier) @name !name) @item
(buffer_reference_declaration "buffer_reference" @context name: (identifier) @name) @item
(member_declaration type: (identifier) @context (declarator name: (identifier) @name)) @item
(function_definition (stage)? @context type: (identifier) @context name: (identifier) @name) @item
(subroutine_declaration "subroutine" @context name: (identifier) @name) @item
(subroutine_declaration "uniform" @context type: (identifier) @context (declarator name: (identifier) @name)) @item
(global_declaration (storage) @context (declarator name: (identifier) @name)) @item
(global_declaration ["accelerationStructure" (sampled_type) (image_type) (attachment_type) "sampler"] @context name: (identifier) @name) @item
