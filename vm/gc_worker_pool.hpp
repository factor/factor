#ifndef __FACTOR_GC_WORKER_POOL_HPP__
#define __FACTOR_GC_WORKER_POOL_HPP__

#include <atomic>
#include <condition_variable>
#include <mutex>
#include <thread>

namespace factor {

static constexpr cell gc_par_min_words = 65536; // 64 MB on 64-bit
static constexpr int gc_par_threads = 4;
static constexpr int gc_par_workers = gc_par_threads - 1;

struct gc_par_job {
  void* a;
  void* b;
  cell start;
  cell end;
  cell acc;
};

struct gc_worker_pool {
  using job_fn = void (*)(gc_par_job*);

  std::mutex mtx;
  std::condition_variable cv;
  std::atomic<uint64_t> epoch{0};
  std::atomic<int> done{0};
  std::atomic<bool> stop{false};
  job_fn fn = nullptr;
  gc_par_job jobs[gc_par_threads];
  std::thread workers[gc_par_workers];

  gc_worker_pool() {
    for (int w = 0; w < gc_par_workers; w++) {
      workers[w] = std::thread([this, w]() { worker_loop(w + 1); });
    }
  }

  ~gc_worker_pool() {
    {
      std::lock_guard<std::mutex> lock(mtx);
      stop.store(true, std::memory_order_relaxed);
      epoch.fetch_add(1, std::memory_order_release);
    }
    cv.notify_all();
    for (int w = 0; w < gc_par_workers; w++) {
      if (workers[w].joinable())
        workers[w].join();
    }
  }

  static gc_worker_pool& instance() {
    static gc_worker_pool pool;
    return pool;
  }

  void worker_loop(int idx) {
    uint64_t seen = 0;
    for (;;) {
      job_fn run_fn = nullptr;
      {
        std::unique_lock<std::mutex> lock(mtx);
        cv.wait(lock, [&]() {
          return epoch.load(std::memory_order_acquire) != seen;
        });
        seen = epoch.load(std::memory_order_relaxed);
        if (stop.load(std::memory_order_relaxed))
          return;
        run_fn = fn;
      }
      run_fn(&jobs[idx]);
      done.fetch_add(1, std::memory_order_release);
    }
  }

  void dispatch(job_fn f) {
    {
      std::lock_guard<std::mutex> lock(mtx);
      done.store(0, std::memory_order_relaxed);
      fn = f;
      epoch.fetch_add(1, std::memory_order_release);
    }
    cv.notify_all();
  }

  void wait() {
    while (done.load(std::memory_order_acquire) < gc_par_workers) {
#if defined(WINDOWS)
      YieldProcessor();
#elif defined(__aarch64__)
      __asm__ __volatile__("yield" ::: "memory");
#elif defined(__x86_64__) || defined(__i386__)
      __asm__ __volatile__("pause" ::: "memory");
#else
      std::this_thread::yield();
#endif
    }
  }
};

}

#endif // __FACTOR_GC_WORKER_POOL_HPP__
