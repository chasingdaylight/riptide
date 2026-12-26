// `step_past.c` in C++: functions named by their namespace and class.

volatile int sq_total = 0;

namespace tools {
struct Box {
  int v;
  int get() {
    int out = v;
    return out;
  }
};
template <class T> struct Holder {
  T v;
  T operator[](int i) {
    T out = v + i;
    return out;
  }
};
} // namespace tools

static int sq_wanted(int v) {
  int more = v + 1;
  return more;
}

int main() {
  tools::Box box = {1};
  tools::Holder<int> holder = {2};
  sq_total = sq_wanted(box.get() + holder[1]); // mark: direct
  return 0;
}
