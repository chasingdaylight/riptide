// What RIPTIDE calls of tree-sitter, for Zig's translation: the runtime's API
// and the entry points of the grammars build/tree_sitter.zig builds in.
#include <tree_sitter/api.h>

const TSLanguage *tree_sitter_c(void);
const TSLanguage *tree_sitter_zig(void);
const TSLanguage *tree_sitter_markdown(void);
const TSLanguage *tree_sitter_markdown_inline(void);
