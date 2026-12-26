// The containers of the C++ library that Zig builds with, LLVM's libc++, for
// the tests of type views (#875).
#include <array>
#include <list>
#include <map>
#include <memory>
#include <optional>
#include <set>
#include <span>
#include <string>
#include <string_view>
#include <unordered_map>
#include <unordered_set>
#include <vector>

struct point {
  int x, y;
};

static volatile int kept;

int main() {
  std::vector<int> numbers = {3, 5, 8};
  std::vector<int> none;
  std::string small = "short text";
  std::string large = "a text too long to be kept in the string itself";
  std::wstring wide = L"wide";
  std::string_view view = std::string_view(large).substr(2, 4);
  std::unique_ptr<point> owner(new point{4, 9});
  std::shared_ptr<point> shared = std::make_shared<point>(point{6, 7});
  std::shared_ptr<point> nobody;
  std::optional<int> some = 12;
  std::optional<int> nothing;
  std::array<int, 3> three = {1, 2, 3};
  std::span<int> part(numbers.data() + 1, 2);
  std::span<int, 3> all = three;
  std::weak_ptr<point> watcher = shared;
  std::multimap<int, char> twice = {{1, 'b'}, {1, 'c'}};
  std::list<int> chain = {10, 20, 30};
  std::map<int, int> ages = {{2, 20}, {1, 10}, {3, 30}, {4, 40}, {5, 50}};
  std::set<int> marks = {9, 7, 8};
  std::map<int, int> empty;
  std::unordered_map<int, int> table = {{1, 100}};
  std::unordered_set<int> bag = {42};
  std::map<std::string, std::vector<int>> nested = {{"one", {1}}, {"two", {1, 2}}};
  kept = numbers[0] + (int)none.size() + (int)small.size() + (int)wide.size() + (int)view.size() + owner->y + shared->y + some.value_or(0) +
         three[0] + part[0] + all[0] + (int)watcher.use_count() + (int)twice.size() + (int)chain.size() + (int)ages.size() + (int)marks.size() + (int)table.size() + (int)bag.size() +
         (int)nested.size() + (nobody ? 1 : 0) + nothing.value_or(0) + (int)empty.size(); // mark: stop
  return 0;
}
