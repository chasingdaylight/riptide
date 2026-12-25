// The form of the hello example, made with RIPTIDE: the designer reads and
// edits this file and hello.form.h.
#include "hello.form.h"

static const RiptideControl hello_controls[HELLO_COUNT] = {
    [HELLO_PROMPT] = { .kind = RIPTIDE_LABEL, .text = L"Your name:", .x = 16, .y = 20, .width = 80, .height = 20 },
    [HELLO_NAME] = { .kind = RIPTIDE_TEXTBOX, .x = 100, .y = 17, .width = 224, .height = 23, .anchor = RIPTIDE_ANCHOR_LEFT | RIPTIDE_ANCHOR_RIGHT, .change = hello_greet },
    // read when the name changes; a click alone does nothing
    [HELLO_LOUD] = { .kind = RIPTIDE_CHECKBOX, .text = L"In capitals", .x = 100, .y = 50, .width = 120, .height = 20 },
    [HELLO_GREETING] = { .kind = RIPTIDE_LABEL, .text = L"Hello!", .x = 16, .y = 84, .width = 308, .height = 20, .alignment = RIPTIDE_CENTER },
    [HELLO_CLOSE] = { .kind = RIPTIDE_BUTTON, .text = L"Close", .x = 236, .y = 110, .width = 88, .height = 26, .anchor = RIPTIDE_ANCHOR_RIGHT | RIPTIDE_ANCHOR_BOTTOM, .click = hello_close },
};

const RiptideFormDesc hello_form = {
    .title = L"Hello from RIPTIDE",
    .icon = L"hello.ico",
    .width = 340,
    .height = 150,
    .min_width = 340,
    .min_height = 150,
    .load = hello_greet,
    .menu = (const RiptideMenuItem[]){
        { .text = L"File", .letter = 'F', .items = (const RiptideMenuItem[]){
            { .text = L"Clear name", .letter = 'N', .click = hello_ask_clear },
            { .text = L"Close", .letter = 'C', .shortcut = { .key = RIPTIDE_KEY_W, .ctrl = true }, .click = hello_close },
        }, .count = 2 },
    },
    .menu_count = 1,
    .controls = hello_controls,
    .count = HELLO_COUNT,
    .tab_order = (const int[]){HELLO_PROMPT, HELLO_NAME, HELLO_LOUD, HELLO_GREETING, HELLO_CLOSE},
    .tab_count = 5,
};
