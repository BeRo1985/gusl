// The editor grammar follows the compiler's declaration, statement and expression syntax.
const separated = rule => seq(rule, repeat(seq(',', rule)));
const storage = $ => choice($.storage, alias($.block_storage, $.storage));
const sampledTypes = ['texture', 'sampler'].flatMap(family => [
  ...['', 'i', 'u'].flatMap(base => ['1D', '1DArray', '2D', '2DRect', '3D', 'Cube', '2DArray', 'CubeArray', '2DMS', '2DMSArray', 'Buffer'].map(shape => base + family + shape)),
  ...['1D', '1DArray', '2D', '2DRect', 'Cube', '2DArray', 'CubeArray'].map(shape => family + shape + 'Shadow')
]);

module.exports = grammar({
  name: 'gusl',
  word: $ => $.identifier,
  conflicts: $ => [[$._expression, $.typed_address_call], [$._expression, $.array_constructor]],
  extras: $ => [/\s/, $.comment],

  rules: {
    source_file: $ => repeat(choice($.import_declaration, $.struct_declaration, $.buffer_reference_declaration,
      $.global_declaration, $.param_declaration, $.block_declaration, $.function_definition, $.instruction_declaration,
      $.spirv_type_declaration, $.spirv_mode, $.spirv_global, $.subroutine_declaration, $.precision_declaration, $.invariant_declaration)),
    comment: () => token(choice(seq('//', /[^\n]*/), seq('/*', /[^*]*\*+([^/*][^*]*\*+)*/, '/'))),
    identifier: () => /[A-Za-z_][A-Za-z_0-9]*/,
    number: () => token(choice(/(0[xX][a-fA-F0-9]+|0[0-7]*|[1-9][0-9]*)([uU][lL]?|[lL][uU]?)?/,
      /([0-9]+\.[0-9]*|\.[0-9]+)([eE][+-]?[0-9]+)?([lL]?[fF])?/, /[0-9]+[eE][+-]?[0-9]+([lL]?[fF])?/)),

    import_declaration: $ => seq('import', field('name', $.identifier), ';'),
    param_declaration: $ => seq('param', optional('color'), field('type', $.identifier), field('name', $.identifier),
      optional(seq('=', $._expression)), optional(seq('in', $.param_bound, '..', $.param_bound)), ';'),
    param_bound: () => seq(optional(choice('-', '+')), choice(/0[xX][a-fA-F0-9]+[uU]?/, /[0-9]+[uU]/,
      /([0-9]*\.[0-9]+([eE][+-]?[0-9]+)?|[0-9]+\.?[eE][+-]?[0-9]+)([lL]?[fF])?/,
      seq(/[0-9]+/, optional(token.immediate(/\.([lL]?[fF])?/))))),
    buffer_reference_declaration: $ => seq('buffer_reference', '(', 'align', '=', $._expression, ')', optional('readonly'),
      field('type', $.identifier), field('name', $.identifier), ';'),
    struct_declaration: $ => seq('struct', field('name', $.identifier), '{', repeat($.member_declaration), '}', optional(';')),
    interpolation: () => choice('flat', 'smooth', 'noperspective', 'centroid', 'sample'),
    type_qualifier: () => choice('lowp', 'mediump', 'highp', 'precise'),
    precision_declaration: $ => seq('precision', $.type_qualifier, field('type', choice($.identifier, $.sampled_type, $.image_type)), ';'),
    invariant_declaration: $ => seq('invariant', choice(seq($.identifier, ';'), $.global_declaration)),
    member_declaration: $ => seq(repeat($.interpolation), repeat($.type_qualifier), field('type', $.identifier), separated($.declarator), ';'),
    block_declaration: $ => {
      const members = seq('{', repeat1($.block_member_declaration), '}');
      const instance = seq(field('name', $.identifier), repeat($.array_size));
      return seq(repeat($.layout), alias($.block_storage, $.storage), choice(seq(field('type', $.identifier), members, optional(instance)),
        seq(members, instance)), ';');
    },
    block_member_declaration: $ => seq(repeat($.member_layout), $.member_declaration),
    member_layout: $ => seq('layout', '(', separated(choice('row_major', 'column_major',
      seq(choice('offset', 'align'), '=', $._expression))), ')'),
    declarator: $ => seq(field('name', $.identifier), repeat($.array_size), optional(seq('=', $._initializer))),
    _initializer: $ => choice($._expression, $.initializer_list),
    initializer_list: $ => seq('{', separated($._initializer), optional(','), '}'),
    array_size: $ => seq('[', optional($._expression), ']'),
    layout: $ => seq('layout', '(', separated(choice($.block_layout, 'row_major', 'column_major',
      seq($.identifier, '=', $._expression))), ')'),
    global_declaration: $ => choice(
      seq(repeat1($.layout), 'uniform', 'atomic_uint', optional(separated($.declarator)), ';'),
      seq(repeat1($.layout), choice('uniform', 'buffer', 'out'), ';'),
      seq(repeat1($.layout), storage($), field('type', $.identifier), separated($.declarator), ';'),
      seq('accelerationStructure', optional($.descriptor_binding), field('name', $.identifier), ';'),
      seq($.attachment_type, optional(seq('(', $._expression, ',', $._expression, optional(seq(',', $._expression)), ')')),
        field('name', $.identifier), optional($.array_size), ';'),
      seq(choice($.sampled_type, 'sampler'), optional($.descriptor_binding), field('name', $.identifier), optional($.array_size), ';'),
      seq($.image_type, optional($.descriptor_binding), repeat($.memory_qualifier),
        optional(field('format', $.identifier)), field('name', $.identifier), optional($.array_size), ';'),
      seq(optional(storage($)), repeat($.type_qualifier), field('type', $.identifier), separated($.declarator), ';')
    ),
    sampled_type: () => choice(...sampledTypes),
    attachment_type: () => choice('subpassInput', 'isubpassInput', 'usubpassInput', 'subpassInputMS', 'isubpassInputMS', 'usubpassInputMS'),
    image_type: () => choice(...['image', 'iimage', 'uimage', 'i64image', 'u64image'].flatMap(prefix =>
      ['1D', '1DArray', '2D', '2DRect', '2DArray', '2DMS', '2DMSArray', '3D', 'Cube', 'CubeArray', 'Buffer'].map(shape => prefix + shape))),
    descriptor_binding: $ => seq('(', $._expression, ',', $._expression, ')'),
    storage: $ => choice(
      'const', 'push', 'spec', 'shared', 'payload', 'hitAttribute', 'shaderRecord', 'uniform_value',
      seq(choice('in', 'out'), optional(seq('(', $._expression, ')')), optional('perPrimitive'), optional('invariant'), repeat($.interpolation)),
      seq(choice('rayPayload', 'callableData'), choice('in', 'out'))
    ),
    block_storage: $ => choice(
      seq('buffer', optional($.descriptor_binding), repeat($.memory_qualifier), optional($.block_layout)),
      seq('uniform', optional($.descriptor_binding), optional($.block_layout))
    ),

    block_layout: () => choice('std140', 'std430', 'scalar', 'shared', 'packed'),
    subroutine_declaration: $ => seq(optional($.layout), 'subroutine', choice(
      seq('uniform', field('type', $.identifier), $.declarator, ';'),
      seq('(', separated($.identifier), ')', $.function_definition),
      seq(field('type', $.identifier), field('name', $.identifier), '(', optional(separated($.prototype_parameter)), ')', ';'))),
    prototype_parameter: $ => seq(repeat(choice('const', 'in', 'out', 'inout')), repeat($.type_qualifier), field('type', $.identifier),
      optional(field('name', $.identifier)), repeat($.array_size)),
    function_definition: $ => seq(optional($.stage), repeat($.type_qualifier), field('type', $.identifier), repeat($.array_size), field('name', $.identifier),
      optional(seq('<', separated(field('generic', $.identifier)), '>')), '(', optional(separated($.parameter)), ')', choice(field('body', $.block), ';')),
    instruction_declaration: $ => seq('spirv_instruction', '(',
      choice(field('opcode', $.identifier), separated($.instruction_attribute)), ')', repeat($.type_qualifier),
      field('type', $.identifier), field('name', $.identifier), '(', optional(separated($.parameter)), ')', ';'),
    instruction_attribute: $ => choice(seq(choice('opcode', 'capability'), '=', $._expression),
      seq('extension', '=', $.extension_name)),
    extension_name: () => /"[^"\r\n]*"/,
    spirv_arguments: $ => seq('(', separated(choice($._expression, $.extension_name)), ')'),
    spirv_type_declaration: $ => seq('spirv_type', $.spirv_arguments, field('name', $.identifier), ';'),
    spirv_mode: $ => seq('spirv_execution_mode', $.spirv_arguments, ';'),
    spirv_global: $ => seq(repeat1(seq(choice('spirv_decorate', 'spirv_storage_class'), $.spirv_arguments)),
      optional(choice('in', 'out')), field('type', $.identifier), field('name', $.identifier), repeat($.array_size), ';'),
    parameter: $ => seq(optional(choice('spirv_by_reference', 'spirv_literal')), repeat(choice('const', 'in', 'out', 'inout')), repeat($.type_qualifier), field('type', choice($.identifier, $.sampled_type, $.attachment_type, $.image_type, 'sampler', 'atomic_uint')),
      optional(field('name', $.identifier)), repeat($.array_size), optional(seq('=', $._expression))),
    stage: $ => choice(seq('vertex', repeat($.clip_distances)), seq('fragment', repeat(choice($.clip_distances,
      'early_fragment_tests', 'post_depth_coverage', 'origin_upper_left', 'pixel_center_integer', 'depth_any', 'depth_greater', 'depth_less', 'depth_unchanged',
      'pixel_interlock_ordered', 'pixel_interlock_unordered', 'sample_interlock_ordered', 'sample_interlock_unordered',
      seq('sample_mask_words', '(', $._expression, ')')))), 'rayGen', 'closestHit', 'anyHit', 'intersection', 'miss', 'callable',
      seq(choice('kernel', 'task'), $.workgroup), seq('mesh', $.workgroup, $.topology, repeat($.clip_distances))),
    clip_distances: $ => seq(choice('clip_distances', 'cull_distances'), '(', $._expression, ')'),
    workgroup: $ => seq('(', separated($._expression), ')'),
    topology: $ => seq(choice('points', 'lines', 'triangles'), '(', 'maxVertices', '=', $._expression, ',', 'maxPrimitives', '=', $._expression, ')'),

    block: $ => seq('{', repeat($._statement), '}'),
    _statement: $ => choice($.block, $.local_declaration, $.expression_statement, $.if_statement, $.for_statement,
      $.while_statement, $.do_statement, $.switch_statement, $.return_statement, seq(choice('break', 'continue', 'discard', 'demote'), ';')),
    local_declaration: $ => seq(optional('const'), repeat($.type_qualifier), field('type', choice($.identifier, 'auto')), separated($.declarator), ';'),
    expression_statement: $ => seq(optional(separated($._expression)), ';'),
    if_statement: $ => prec.right(seq('if', '(', separated($._expression), ')', $._statement, optional(seq('else', $._statement)))),
    condition_declaration: $ => seq(optional('const'), repeat($.type_qualifier), field('type', $.identifier),
      field('name', $.identifier), '=', $._initializer),
    while_statement: $ => seq('while', '(', choice($.condition_declaration, separated($._expression)), ')', $._statement),
    do_statement: $ => seq('do', $._statement, 'while', '(', separated($._expression), ')', ';'),
    switch_statement: $ => seq('switch', '(', separated($._expression), ')', '{', repeat($.switch_arm), '}'),
    switch_arm: $ => seq(choice(seq('case', $._expression), 'default'), ':', repeat($._statement)),
    for_statement: $ => seq('for', '(', choice($.local_declaration, $.expression_statement),
      optional(choice($.condition_declaration, separated($._expression))), ';', optional(separated($._expression)), ')', $._statement),
    return_statement: $ => seq('return', optional(separated($._expression)), ';'),

    _expression: $ => choice($.identifier, $.number, $.boolean, $.parenthesized_expression, $.call_expression, $.typed_address_call, $.array_constructor,
      $.index_expression, $.member_expression, $.length_expression, $.unary_expression, $.binary_expression, $.conditional_expression, $.assignment_expression),
    boolean: () => choice('true', 'false'),
    parenthesized_expression: $ => seq('(', separated($._expression), ')'),
    memory_qualifier: () => choice('readonly', 'writeonly', 'coherent', 'restrict', 'volatile'),
    array_constructor: $ => prec.dynamic(1, seq(field('type', $.identifier), repeat1($.array_size), '(', separated($._expression), ')')),
    call_expression: $ => prec(15, seq(field('function', choice($.identifier, $.index_expression)), '(', optional(separated(choice($.named_argument, $._expression))), ')')),
    // Keep comparisons viable until the closing angle and argument list establish a typed call.
    typed_address_call: $ => prec.dynamic(1, seq(field('function', $.identifier), '<', field('type', $.identifier),
      '>', '(', separated($._expression), ')')),
    named_argument: $ => seq(field('name', $.identifier), ':', $._expression),
    index_expression: $ => prec.left(15, seq($._expression, '[', separated($._expression), ']')),
    member_expression: $ => prec.left(15, seq($._expression, '.', field('member', $.identifier))),
    length_expression: $ => prec.left(15, seq($._expression, '.', 'length', '(', ')')),
    unary_expression: $ => choice(
      prec.right(14, seq(choice('!', '~', '-', '+', '++', '--'), $._expression)),
      prec.left(15, seq($._expression, choice('++', '--')))
    ),
    binary_expression: $ => choice(...[
      [13, ['*', '/', '%']], [12, ['+', '-']], [11, ['<<', '>>']], [10, ['<', '<=', '>', '>=']],
      [9, ['==', '!=']], [8, ['&']], [7, ['^']], [6, ['|']], [5, ['&&']], [4, ['^^']], [3, ['||']]
    ].map(([level, operators]) => prec.left(level, seq($._expression, choice(...operators), $._expression)))),
    conditional_expression: $ => prec.right(2, seq($._expression, '?', $._expression, ':', $._expression)),
    assignment_expression: $ => prec.right(1, seq($._expression,
      choice('=', '+=', '-=', '*=', '/=', '%=', '&=', '|=', '^=', '<<=', '>>='), $._expression))
  }
});
