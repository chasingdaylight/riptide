// The second file of conditions.c: a constant with the name of one of its
// variables.

enum con_shades { con_shade = 7 };

int con_other(int x);
int con_other(int x) { return x + con_shade; }
