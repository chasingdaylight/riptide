// The question the hello example asks before it clears the name, made with
// RIPTIDE: the designer reads and edits this file and clear.form.h.
#include "clear.form.h"

static const RiptideControl clear_controls[CLEAR_COUNT] = {
    [CLEAR_QUESTION] = { .kind = RIPTIDE_LABEL, .text = L"Clear the name you typed?", .x = 52, .y = 16, .width = 192, .height = 20 },
    [CLEAR_CLEAR] = { .kind = RIPTIDE_BUTTON, .text = L"Clear", .image = L"clear.bmp", .x = 64, .y = 52, .width = 88, .height = 26, .default_button = true, .click = clear_name },
    [CLEAR_KEEP] = { .kind = RIPTIDE_BUTTON, .text = L"Keep", .x = 156, .y = 52, .width = 88, .height = 26, .click = clear_keep },
    [CLEAR_MARK] = { .kind = RIPTIDE_PICTURE, .image = L"hello.ico", .x = 12, .y = 10, .width = 32, .height = 32 },
};

const RiptideFormDesc clear_form = {
    .title = L"Clear the name",
    .width = 260,
    .height = 90,
    .controls = clear_controls,
    .count = CLEAR_COUNT,
};
