// `returned.c` for what C++ returns: it exits with 0 on its own.

#define KEPT __attribute__((noinline))

namespace rt {

volatile int total = 0;

struct small_t {
  int x;
  int y;
};

struct large_t {
  long long first;
  long long second;
  int count;
};

KEPT void stop() {
  total = total + 1; // mark: stop
}

struct shape {
  int side = 4;

  KEPT int area() const {
    stop();
    return side * side;
  }

  KEPT const int &edge() const {
    stop();
    return side;
  }

  KEPT large_t whole() const {
    stop();
    return {side, side + 1, side + 2};
  }

  KEPT small_t half() const {
    stop();
    return {side / 2, side};
  }
};

} // namespace rt

int main() {
  rt::shape s;
  rt::total = rt::total + s.area();
  rt::total = rt::total + s.edge();
  rt::total = rt::total + s.whole().count;
  rt::total = rt::total + s.half().x;
  return 0;
}
