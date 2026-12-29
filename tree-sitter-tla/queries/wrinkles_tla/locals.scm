; Snacks uses the first definition in each scope as its outline label.
((union
   tag: (tag) @_kind
   value: (struct
     (field name: (tag) @_key value: (string) @local.definition.field))) @local.scope
 (#any-of? @_kind ".track" ".stack" ".clip" ".gap" ".transition" ".warp")
 (#eq? @_key ".name"))

((legacy_union
   tag: (identifier) @_kind
   value: (object
     (field name: (tag) @_key value: (string) @local.definition.field))) @local.scope
 (#any-of? @_kind "track" "stack" "clip" "gap" "transition" "warp")
 (#eq? @_key ".name"))
