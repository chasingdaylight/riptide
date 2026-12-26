// The containers of GCC's C++ library, libstdc++, for the tests of type views
// (#875). Zig does not build with it, so these are types with the names,
// bases and members of GCC 16.2's headers, filled in by hand.
// cspell:ignore cxx11 libstdc

namespace __gnu_cxx {
template <class T> struct __aligned_membuf {
  alignas(T) unsigned char _M_storage[sizeof(T)];
};
} // namespace __gnu_cxx

namespace std {
typedef decltype(sizeof(0)) size_t;
template <class T> struct allocator {};
template <class T> struct char_traits {};
template <class T> struct less {};
template <class T> struct default_delete {};
template <class A, class B> struct pair {
  A first;
  B second;
};

template <class T, class A> struct _Vector_base {
  struct _Vector_impl_data {
    T *_M_start, *_M_finish, *_M_end_of_storage;
  };
  struct _Vector_impl : A, _Vector_impl_data {};
  _Vector_impl _M_impl;
};
template <class T, class A = allocator<T>> struct vector : protected _Vector_base<T, A> {
  vector(T *at, size_t n) {
    this->_M_impl._M_start = at;
    this->_M_impl._M_finish = this->_M_impl._M_end_of_storage = at + n;
  }
};

namespace __cxx11 {
template <class C, class T = char_traits<C>, class A = allocator<C>> struct basic_string {
  struct _Alloc_hider : A {
    C *_M_p;
  } _M_dataplus;
  size_t _M_string_length;
  union {
    C _M_local_buf[16];
    size_t _M_allocated_capacity;
  };
  basic_string(const C *text) : _M_string_length(0) {
    while (text[_M_string_length]) _M_local_buf[_M_string_length] = text[_M_string_length], _M_string_length++;
    _M_local_buf[_M_string_length] = 0;
    _M_dataplus._M_p = _M_local_buf;
  }
};
} // namespace __cxx11
typedef __cxx11::basic_string<char> string;

template <class C, class T = char_traits<C>> struct basic_string_view {
  size_t _M_len;
  const C *_M_str;
};

template <class T, class D> struct __uniq_ptr_impl {
  struct tuple : D {
    T *_M_head_impl;
  } _M_t;
};
template <class T, class D> struct __uniq_ptr_data : __uniq_ptr_impl<T, D> {};
template <class T, class D = default_delete<T>> struct unique_ptr {
  __uniq_ptr_data<T, D> _M_t;
};

struct __shared_count {
  void *_M_pi;
};
template <class T> struct __shared_ptr {
  T *_M_ptr;
  __shared_count _M_refcount;
};
template <class T> struct shared_ptr : __shared_ptr<T> {};

template <class T> struct _Optional_payload_base {
  union _Storage {
    char _M_empty;
    T _M_value;
  } _M_payload;
  bool _M_engaged;
};
template <class T> struct _Optional_payload : _Optional_payload_base<T> {};
template <class T> struct _Optional_base {
  _Optional_payload<T> _M_payload;
};
template <class T> struct optional : _Optional_base<T> {};

template <class T, size_t N> struct array {
  T _M_elems[N];
};

template <size_t N> struct __extent_storage {};
template <> struct __extent_storage<(size_t)-1> {
  size_t _M_extent_value;
};
template <class T, size_t N = (size_t)-1> struct span {
  T *_M_ptr;
  [[no_unique_address]] __extent_storage<N> _M_extent;
};

namespace __detail {
struct _List_node_base {
  _List_node_base *_M_next, *_M_prev;
};
struct _List_node_header : _List_node_base {
  size_t _M_size;
};
struct _Hash_node_base {
  _Hash_node_base *_M_nxt;
};
template <class V> struct _Hash_node_value_base {
  __gnu_cxx::__aligned_membuf<V> _M_storage;
};
template <class V, bool Kept> struct _Hash_node : _Hash_node_base, _Hash_node_value_base<V> {
  size_t _M_hash_code;
};
} // namespace __detail

template <class T> struct _List_node : __detail::_List_node_base {
  __gnu_cxx::__aligned_membuf<T> _M_storage;
};
namespace __cxx11 {
template <class T, class A> struct _List_base {
  struct _List_impl : A {
    __detail::_List_node_header _M_node;
  } _M_impl;
};
template <class T, class A = allocator<T>> struct list : protected _List_base<T, A> {
  list(_List_node<T> *nodes, size_t n) {
    __detail::_List_node_base *header = &this->_M_impl._M_node;
    this->_M_impl._M_node._M_size = n;
    header->_M_next = nodes;
    for (size_t i = 0; i < n; i++) nodes[i]._M_next = i + 1 < n ? &nodes[i + 1] : header;
  }
};
} // namespace __cxx11

struct _Rb_tree_node_base {
  int _M_color;
  _Rb_tree_node_base *_M_parent, *_M_left, *_M_right;
};
template <class V> struct _Rb_tree_node : _Rb_tree_node_base {
  __gnu_cxx::__aligned_membuf<V> _M_storage;
};
struct _Rb_tree_header {
  _Rb_tree_node_base _M_header;
  size_t _M_node_count;
};
template <class K, class V, class C, class A> struct _Rb_tree {
  struct _Rb_tree_impl : A, C, _Rb_tree_header {
  } _M_impl;
};
template <class K, class V, class C = less<K>, class A = allocator<pair<const K, V>>> struct map {
  _Rb_tree<K, pair<const K, V>, C, A> _M_t;
};
template <class K, class C = less<K>, class A = allocator<K>> struct set {
  _Rb_tree<K, K, C, A> _M_t;
};

template <class K, class V, class A> struct _Hashtable {
  void **_M_buckets;
  size_t _M_bucket_count;
  __detail::_Hash_node_base _M_before_begin;
  size_t _M_element_count;
};
template <class K, class A = allocator<K>> struct unordered_set {
  _Hashtable<K, K, A> _M_h;
};
} // namespace std

struct point {
  int x, y;
};

template <class T, class N> static void put(N &node, const T &value) {
  __builtin_memcpy(&node._M_storage, &value, sizeof(T));
}

static volatile int kept;

int main() {
  int some_numbers[] = {3, 5, 8};
  std::vector<int> numbers(some_numbers, 3);
  std::vector<int> none(nullptr, 0);
  std::string small = "short text";
  std::basic_string_view<char> view = {4, "text and more"};
  point first = {4, 9};
  std::unique_ptr<point> owner = {{{{{}, &first}}}};
  std::shared_ptr<point> shared = {{&first, {nullptr}}};
  std::optional<int> some = {};
  some._M_payload._M_payload._M_value = 12;
  some._M_payload._M_engaged = true;
  std::optional<int> nothing = {};
  std::array<int, 3> three = {{1, 2, 3}};
  std::span<int> part = {some_numbers + 1, {2}};
  std::span<int, 3> all = {some_numbers, {}};
  std::_List_node<unsigned long long> links[3] = {};
  for (int i = 0; i < 3; i++) put<unsigned long long>(links[i], (i + 1) * 10);
  std::__cxx11::list<unsigned long long> chain(links, 3);
  typedef std::pair<const long long, std::string> entry;
  static std::_Rb_tree_node<entry> nodes[3];
  const char *names[] = {"one", "two", "three"};
  for (int i = 0; i < 3; i++) {
    entry e = {i + 1, names[i]};
    put<entry>(nodes[i], e);
    // a short string points into itself
    entry *at = (entry *)&nodes[i]._M_storage;
    at->second._M_dataplus._M_p = at->second._M_local_buf;
  }
  std::map<long long, std::string> ages = {};
  ages._M_t._M_impl._M_node_count = 3;
  ages._M_t._M_impl._M_header._M_parent = &nodes[1];
  nodes[1]._M_left = &nodes[0];
  nodes[1]._M_right = &nodes[2];
  std::map<long long, std::string> empty = {};
  std::_Rb_tree_node<point *> mark = {};
  put<point *>(mark, &first);
  std::set<point *> marks = {};
  marks._M_t._M_impl._M_node_count = 1;
  marks._M_t._M_impl._M_header._M_parent = &mark;
  std::__detail::_Hash_node<short, true> hashed[2] = {};
  put<short>(hashed[0], 42);
  put<short>(hashed[1], 43);
  hashed[0]._M_nxt = &hashed[1];
  std::unordered_set<short> bag = {{nullptr, 0, {&hashed[0]}, 2}};
  kept = (int)view._M_len + owner._M_t._M_t._M_head_impl->y + shared._M_ptr->x + some._M_payload._M_engaged + nothing._M_payload._M_engaged +
         three._M_elems[0] + part._M_ptr[0] + all._M_ptr[0] + (int)small._M_string_length + (int)empty._M_t._M_impl._M_node_count +
         (int)bag._M_h._M_element_count + (int)marks._M_t._M_impl._M_node_count; // mark: stop
  return 0;
}
