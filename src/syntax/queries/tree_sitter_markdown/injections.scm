; A fence's code, in the language the fence names.
(fenced_code_block
  (info_string
    (language) @injection.language)
  (code_fence_content) @injection.content)

; What a paragraph, a heading or a table's cell has.
([
  (inline)
  (pipe_table_cell)
] @injection.content
  (#set! injection.language "markdown_inline"))
