// The DLL of `exports.c`, built without debug info: a function it exports,
// and one after it that it does not.

typedef int (*callback)(int);

static int hidden(callback f, int v);

__declspec(dllexport) int exp_outer(callback f, int v) {
  int got = f(v);
  return got + hidden(f, got);
}

__attribute__((noinline)) static int hidden(callback f, int v) {
  int got = f(v);
  return got + 1;
}
