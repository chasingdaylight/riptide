// The form of the hello example, made with RIPTIDE: the designer reads and
// edits this file and hello.form.c.
#ifndef HELLO_FORM_H
#define HELLO_FORM_H

#include "riptide_form.h"

enum {
    HELLO_PROMPT,
    HELLO_NAME,
    // read when the name changes; a click alone does nothing
    HELLO_LOUD,
    HELLO_GREETING,
    HELLO_CLOSE,
    HELLO_COUNT
};

extern const RiptideFormDesc hello_form;

void hello_greet(RiptideForm *form);
void hello_ask_clear(RiptideForm *form);
void hello_close(RiptideForm *form);

#endif // HELLO_FORM_H
