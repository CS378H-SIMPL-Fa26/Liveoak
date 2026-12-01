#include <chrono>
#include <coroutine>
#include <cstdio>
#include <cstdlib>
#include <exception>
#include <string_view>

class Generator {
public:
    struct promise_type {
        int value;
        Generator get_return_object() {
            return Generator{std::coroutine_handle<promise_type>::from_promise(*this)};
        }
        std::suspend_always initial_suspend() noexcept { return {}; }
        std::suspend_always final_suspend() noexcept { return {}; }
        std::suspend_always yield_value(int n) noexcept { value = n; return {}; }
        void return_void() noexcept {}
        void unhandled_exception() { std::terminate(); }
    };

    Generator(const Generator&) = delete;
    ~Generator() { frame.destroy(); }

    bool next(int& value) {
        if (frame.done()) return false;
        frame.resume();
        if (frame.done()) return false;
        value = frame.promise().value;
        return true;
    }

private:
    explicit Generator(std::coroutine_handle<promise_type> frame) : frame(frame) {}
    std::coroutine_handle<promise_type> frame;
};

static Generator single(int n, int)
{
    for (int i = 0; i < n; i++) co_yield i % 97;
}

static Generator dispatch(int n, int)
{
    for (int i = 0; i < n; i += 8) {
        co_yield i % 97;
        co_yield (i + 1) % 97;
        co_yield (i + 2) % 97;
        co_yield (i + 3) % 97;
        co_yield (i + 4) % 97;
        co_yield (i + 5) % 97;
        co_yield (i + 6) % 97;
        co_yield (i + 7) % 97;
    }
}

static Generator live_state(int n, int seed)
{
    int a = seed, b = seed + 1;
    const int c = seed + 2, d = seed + 3, e = seed + 4;
    const int f = seed + 5, g = seed + 6, h = seed + 7;
    for (int i = 0; i < n; i++) {
        co_yield (a + b + c + d + e + f + g + h) % 97;
        a++;
        b += 2;
    }
}

static Generator nested(int n, int)
{
    for (int outer = 0; outer < n / 24; outer++)
        for (int inner = 0; inner < 96; inner++)
            if ((outer + inner) % 2 == 0 && inner % 4 < 2)
                co_yield (outer * 13 + inner) % 97;
}

using Factory = Generator (*)(int, int);

static int consume(Factory factory)
{
    int sum = 0;
    for (int seed = 0; seed < 24; seed++) {
        auto generator = factory(60000, seed);
        int value;
        while (generator.next(value)) sum += value;
    }
    return sum;
}

int main(int argc, char **argv)
{
    if (argc != 4) return EXIT_FAILURE;
    const struct { std::string_view name; Factory factory; } cases[] = {
        {"single", single}, {"dispatch", dispatch}, {"live_state", live_state}, {"nested", nested},
    };
    Factory factory = nullptr;
    for (auto entry : cases)
        if (entry.name == argv[1]) factory = entry.factory;
    if (factory == nullptr) return EXIT_FAILURE;

    using namespace std::chrono;
    for (int i = 0; i < std::atoi(argv[2]); i++) consume(factory);
    for (int i = 0; i < std::atoi(argv[3]); i++) {
        auto start = steady_clock::now();
        int checksum = consume(factory);
        auto ns = duration_cast<nanoseconds>(steady_clock::now() - start).count();
        std::printf("{\"ns\":%lld,\"checksum\":%d}\n", static_cast<long long>(ns), checksum);
    }
}
