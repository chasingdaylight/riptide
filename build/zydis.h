// cspell:ignore zycore zyan
// What RIPTIDE calls of Zydis, for Zig's translation: its API, as
// build/zydis.zig builds it. Zig 0.17.1 translates Zycore's static
// assertions wrongly, so they are left out here; the library's own
// compilation checks them.
#include <Zycore/Defines.h>
#undef ZYAN_STATIC_ASSERT
#define ZYAN_STATIC_ASSERT(x) extern int zyan_static_assert_checked_by_the_library
#include <Zydis/Zydis.h>
