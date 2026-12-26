// The program the tests of what a C++ exception threw debug (#874): it
// catches all it throws, through Itanium's runtime and as Microsoft's
// compiler would raise one, and exits with 23.
#include <windows.h>

#include <stdexcept>
#include <string>

namespace shapes {
struct plain {
  int number;
};
struct tag {
  virtual ~tag() = default;
  int mark = 3;
};
// the text is not in its first base
struct odd : tag, std::out_of_range {
  explicit odd(int n) : std::out_of_range("odd " + std::to_string(n)), count(n) {}
  int count;
};
template <class T, int N> struct box {
  T held[N];
};
} // namespace shapes

template <class F> static void run(F throws) {
  try {
    throws();
  } catch (...) {
  }
}

// what Microsoft's compiler leaves of a type for `catch`, with offsets from
// the image in 64-bit programs and addresses in 32-bit ones
struct descriptor {
  const void *table;
  void *spare;
  char name[32];
};
struct catchable {
  unsigned flags;
  unsigned type;
  int member, table, inner;
  int size;
  unsigned copy;
};
struct catchables {
  int count;
  unsigned types[2];
};
struct throw_info {
  unsigned flags;
  unsigned unwind;
  unsigned compatible;
  unsigned types;
};
struct failure {
  const void *table;
  const char *what;
  bool owned;
  int code;
};

static descriptor failure_type = {nullptr, nullptr, ".?AUfailure@@"};
static descriptor exception_type = {nullptr, nullptr, ".?AVexception@std@@"};
static catchable of_failure = {0, 0, 0, -1, 0, sizeof(failure), 0};
static catchable of_exception = {0, 0, 0, -1, 0, sizeof(failure), 0};
static catchables types = {2, {}};
static throw_info info = {};

static LONG CALLBACK handler(EXCEPTION_POINTERS *p) {
  return p->ExceptionRecord->ExceptionCode == 0xE06D7363 ? EXCEPTION_CONTINUE_EXECUTION : EXCEPTION_CONTINUE_SEARCH;
}

static void microsoft() {
  ULONG_PTR base = sizeof(void *) == 8 ? (ULONG_PTR)GetModuleHandleW(nullptr) : 0;
  auto off = [base](const void *p) { return (unsigned)((ULONG_PTR)p - base); };
  of_failure.type = off(&failure_type);
  of_exception.type = off(&exception_type);
  types.types[0] = off(&of_failure);
  types.types[1] = off(&of_exception);
  info.types = off(&types);
  AddVectoredExceptionHandler(1, handler);
  failure f = {nullptr, "it failed", false, 7};
  const ULONG_PTR params[] = {0x19930520, (ULONG_PTR)&f, (ULONG_PTR)&info, base};
  RaiseException(0xE06D7363, 0, sizeof(void *) == 8 ? 4 : 3, params);
}

int main() {
  microsoft();
#ifdef _WIN64
  run([] { throw std::runtime_error("no such\nfile"); });
  run([] { throw shapes::odd(5); });
  run([] { throw shapes::plain{41}; }); // mark: plain
  run([] { throw shapes::box<int, 2>{{1, 2}}; });
  run([] { throw "only text"; });
  run([] { throw 12; });
#endif
  return 23;
}
