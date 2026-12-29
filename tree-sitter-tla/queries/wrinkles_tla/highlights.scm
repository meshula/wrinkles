(comment) @comment
(field name: (tag) @variable.member)
(union tag: (tag) @constructor)
(legacy_union tag: (_) @constructor)
((tag) @constant (#set! priority 90))
[(string) (multiline_string)] @string
(pair key: (_) @property)
(escape_sequence) @string.escape
(number) @number
(boolean) @boolean
(null) @constant.builtin
["[" "]" "{" "}" "(" ")"] @punctuation.bracket
["," ":"] @punctuation.delimiter
"=" @operator
