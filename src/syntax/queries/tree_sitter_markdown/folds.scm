; A heading, marked or underlined, with what is under it: `@fold.N` folds to
; the next one of its level N or a lower N. The grammar's sections do not
; serve, as none begins at an underlined heading.
(atx_heading
  (atx_h1_marker)) @fold.1

(setext_heading
  (setext_h1_underline)) @fold.1

(atx_heading
  (atx_h2_marker)) @fold.2

(setext_heading
  (setext_h2_underline)) @fold.2

(atx_heading
  (atx_h3_marker)) @fold.3

(atx_heading
  (atx_h4_marker)) @fold.4

(atx_heading
  (atx_h5_marker)) @fold.5

(atx_heading
  (atx_h6_marker)) @fold.6

(fenced_code_block) @fold
