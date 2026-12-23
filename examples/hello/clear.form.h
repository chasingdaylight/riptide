// The question the hello example asks before it clears the name, made with
// RIPTIDE: a form that main.c shows as a modal dialog of hello's form. The
// designer reads and edits this file and clear.form.c.
#ifndef CLEAR_FORM_H
#define CLEAR_FORM_H

#include "riptide_form.h"

enum {
    CLEAR_QUESTION,
    CLEAR_CLEAR,
    CLEAR_KEEP,
    CLEAR_MARK,
    CLEAR_COUNT
};

extern const RiptideFormDesc clear_form;

void clear_name(RiptideForm *form);
void clear_keep(RiptideForm *form);

#endif // CLEAR_FORM_H
