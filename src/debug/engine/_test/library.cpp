// Types with the names and members of MSVC's C++ library and one with GCC's,
// for the tests of type views (#863), without either library.
namespace std {
template <class T> struct allocator {};
template <class T> struct _Compressed_pair {
  T _Myval2;
};
template <class T> struct _Vector_val {
  T *_Myfirst, *_Mylast, *_Myend;
};
template <class T, class A = allocator<T>> struct vector {
  _Compressed_pair<_Vector_val<T>> _Mypair;
};
template <class T> struct unique_ptr {
  _Compressed_pair<T *> _Mypair;
};
// GCC's
template <class T> struct basic_string {
  T *_M_p;
};
} // namespace std

struct point {
  int x, y;
};

static volatile int kept;

int main() {
  int numbers[] = {3, 5, 8, 0};
  std::vector<int> list = {{{numbers, numbers + 3, numbers + 4}}};
  point spot = {4, 9};
  std::unique_ptr<point> owner = {{&spot}};
  char letters[] = "gcc";
  std::basic_string<char> text = {letters};
  kept = list._Mypair._Myval2._Myfirst[1] + owner._Mypair._Myval2->y + text._M_p[0]; // mark: stop
  return 0;
}
