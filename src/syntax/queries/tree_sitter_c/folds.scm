; RIPTIDE's own folds query for C, written for tree-sitter-c v0.24.1, which
; has none (riptide#169). Kept up with the grammar's nodes when it is bumped.
; A capture folds from its first line to its last, when they differ.
; cspell:ignore elifdef -- the grammar's node for C23's #elifdef

[
  ; function bodies and other blocks
  (compound_statement)
  ; struct and union bodies
  (field_declaration_list)
  ; enum bodies
  (enumerator_list)
  ; brace initializers
  (initializer_list)
  ; extern "C" blocks
  (declaration_list)
  ; parameters over several lines
  (parameter_list)
  ; the statements of a case
  (case_statement)
  ; block comments
  (comment)
  ; #if, #ifdef and their branches
  (preproc_if)
  (preproc_ifdef)
  (preproc_elif)
  (preproc_elifdef)
  (preproc_else)
  ; macros continued over several lines
  (preproc_function_def)
  (preproc_def)
] @fold
