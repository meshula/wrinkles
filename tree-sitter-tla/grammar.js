// See src/opentimelineio/serialization/tla_text.zig in Wrinkles.
function list(rule) {
  return optional(seq(rule, repeat(seq(',', rule)), optional(',')));
}

module.exports = grammar({
  name: 'wrinkles_tla',
  extras: $ => [/[ \t\r\n]/, $.comment],

  rules: {
    document: $ => choice($.struct, list($.field)),
    comment: _ => token(seq('//', /[^\n]*/)),
    field: $ => seq(field('name', $.tag), '=', field('value', $._value)),
    tag: $ => seq('.', choice(token.immediate(/[a-zA-Z0-9_]+/),
      seq(token.immediate('@'), $._string))),

    _value: $ => choice($.struct, $.union, $.tag, $.array, $.object,
      $._string, $.number, $.boolean, $.null, $.legacy_union),
    struct: $ => seq('.', '{', list($.field), '}'),
    union: $ => seq(field('tag', $.tag), '(', field('value', $._value), ')'),
    array: $ => seq('[', list($._value), ']'),
    object: $ => seq('{', optional(choice($._pairs, $._legacy_fields)), '}'),
    _pairs: $ => seq($.pair, repeat(seq(',', $.pair)), optional(',')),
    pair: $ => seq(field('key', $._string), ':', field('value', $._value)),

    // Schema 1 production timelines use bare structs and prefix unions.
    _legacy_fields: $ => seq($.field, repeat(seq(',', $.field)), optional(',')),
    legacy_union: $ => seq(field('tag', choice($.identifier, $.null)),
      field('value', choice($.object, $.array, $.number, $._string))),
    identifier: _ => /[a-zA-Z_][a-zA-Z0-9_]*/,

    _string: $ => choice($.string, $.multiline_string),
    string: $ => seq('"', repeat(choice(token.immediate(/[^"\\\r\n]+/),
      $.escape_sequence)), token.immediate('"')),
    escape_sequence: _ => token.immediate(/\\(["'\\nrt]|x[0-9a-fA-F]{2}|u\{[0-9a-fA-F]+\})/),
    multiline_string: _ => repeat1(token(/\\\\[^\n]*/)),
    number: _ => token(prec(1, /[+-]?(inf|nan|[0-9][0-9_]*(\.[0-9_]*)?([eE][+-]?[0-9_]+)?)/)),
    boolean: _ => choice('true', 'false'),
    null: _ => 'null',
  },
});
