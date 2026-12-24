// Threads made by Threading::RunThread get the 8 MB stack on macOS and ThreadId() names the thread that runs the body.
// Builds the real ThreadUtil.h and the macOS block of ThreadUtil.cpp with stubs for the rest of xrCore:
//   ./run_thread_stack_test.sh <build-source>
#include <atomic>
#include <cassert>
#include <condition_variable>
#include <cstdio>
#include <cstring>
#include <memory>
#include <mutex>
#include <pthread.h>
#include <unordered_map>

#define XRCORE_API
#define XR_PLATFORM_APPLE
using pcstr = const char*;
using cpcstr = const char* const;
using u32 = unsigned int;

static std::atomic<int> g_named{0};
static std::atomic<int> g_cpu_init{0};
static void _initialize_cpu_thread() { ++g_cpu_init; }
static void Msg(const char* fmt, ...) { (void)fmt; }

#include "xrCore/Threading/ThreadUtil.h"

namespace Threading
{
void SetCurrentThreadName(cpcstr name) { if (name && *name) ++g_named; }
} // namespace Threading

namespace Threading
{
#include "thread_util_apple_block.inc"
} // namespace Threading

static size_t own_stack() { return pthread_get_stacksize_np(pthread_self()); }

// ~3 MB of stack: a 512 KB std::thread would crash here
static int deep(int n)
{
    volatile char pad[64 * 1024];
    pad[0] = char(n);
    return n == 0 ? pad[0] : deep(n - 1) + pad[0];
}

struct Worker
{
    std::atomic<size_t> stack{0};
    std::thread::id id;
    void Start(int a, int b) { stack = own_stack(); id = std::this_thread::get_id(); assert(a + b == 3); }
};

int main()
{
    int cases = 0;
    {
        std::atomic<size_t> stack{0};
        std::thread::id inside;
        std::mutex m;
        std::condition_variable cv;
        bool go = false;
        std::thread t = Threading::RunThread("lambda", [&]
        {
            stack = own_stack();
            inside = std::this_thread::get_id();
            std::unique_lock<std::mutex> lock(m);
            cv.wait(lock, [&] { return go; });
        });
        // the id the engine compares with std::this_thread::get_id() inside the thread, before it ends
        const std::thread::id seen = Threading::ThreadId(t);
        { std::lock_guard<std::mutex> lock(m); go = true; }
        cv.notify_all();
        t.join();
        assert(stack >= 8u * 1024 * 1024 && "the body runs on an 8 MB stack");
        assert(seen == inside && "ThreadId gives the id of the thread running the body");
        assert(seen != std::thread::id{});
        ++cases; std::puts("PASS a lambda body runs on 8 MB and ThreadId names its thread");
    }
    {
        Worker w;
        std::thread t = Threading::RunThread("member", &Worker::Start, &w, 1, 2);
        t.join();
        assert(w.stack >= 8u * 1024 * 1024 && w.id != std::thread::id{});
        ++cases; std::puts("PASS a member function with arguments, as TaskManager starts its workers");
    }
    {
        int result = -1;
        std::thread t = Threading::RunThread("deep", [&result] { result = deep(48); });
        t.join();
        assert(result >= 0);
        ++cases; std::puts("PASS 3 MB of recursion on the body thread");
    }
    {
        std::atomic<int> done{0};
        int value = 5;
        auto add = [&done](int& v) { v += 1; ++done; };
        Threading::RunThread("ref", add, std::ref(value)).join();
        assert(value == 6 && done == 1 && "std::ref arguments reach the body by reference");
        ++cases; std::puts("PASS reference arguments as with std::thread");
    }
    {
        std::atomic<int> done{0};
        for (int i = 0; i < 50; ++i)
            Threading::SpawnThread("detached", [&done] { ++done; });
        for (int i = 0; i < 2000 && done < 50; ++i)
            std::this_thread::sleep_for(std::chrono::milliseconds(1));
        assert(done == 50 && "detached threads run their bodies");
        ++cases; std::puts("PASS fifty detached threads");
    }
    assert(g_named > 0 && g_cpu_init > 0);
    std::printf("ALL THREAD STACK CHECKS PASSED (%d cases)\n", cases);
    return 0;
}
