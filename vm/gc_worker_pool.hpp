#ifndef __FACTOR_GC_WORKER_POOL_HPP__
#define __FACTOR_GC_WORKER_POOL_HPP__

#include <atomic>
#include <condition_variable>
#include <memory>
#include <mutex>
#include <thread>

namespace factor {

static constexpr cell gc_par_min_words = 65536; // 64 MB on 64-bit
static constexpr int gc_par_threads = 4;
static constexpr int gc_par_workers = gc_par_threads - 1;

struct alignas(64) gc_par_job {
  void* a;
  void* b;
  cell start;
  cell end;
  cell acc;
};

struct gc_worker_pool {
  using job_fn = void (*)(gc_par_job*);

  std::mutex use_mtx;
  std::mutex mtx;
  std::condition_variable cv;
  alignas(64) std::atomic<uint64_t> epoch{0};
  alignas(64) std::atomic<int> done{0};
  std::atomic<bool> stop{false};
  job_fn fn = nullptr;
#ifndef WINDOWS
  pid_t owner_pid = getpid();
#endif
  gc_par_job jobs[gc_par_threads];
  std::unique_ptr<std::thread> workers[gc_par_workers];

  gc_worker_pool() {
#ifndef WINDOWS
    // Block asynchronous signals while spawning workers so process-directed
    // signals (SIGINT, SIGALRM, SIGWINCH, etc.) are never delivered to worker
    // threads that have no associated factor_vm.
    sigset_t block_mask, saved_mask;
    sigfillset(&block_mask);
    sigdelset(&block_mask, SIGSEGV);
    sigdelset(&block_mask, SIGBUS);
    sigdelset(&block_mask, SIGILL);
    sigdelset(&block_mask, SIGFPE);
    sigdelset(&block_mask, SIGABRT);
    bool masked = (pthread_sigmask(SIG_SETMASK, &block_mask, &saved_mask) == 0);
#endif
    for (int w = 0; w < gc_par_workers; w++) {
      workers[w].reset(new std::thread([this, w]() { worker_loop(w + 1); }));
    }
#ifndef WINDOWS
    if (masked)
      pthread_sigmask(SIG_SETMASK, &saved_mask, NULL);
#endif
  }

  ~gc_worker_pool() {
#ifndef WINDOWS
    // In a forked child the parent's worker threads do not exist; do not touch
    // their pthread handles or let ~std::thread() call std::terminate().
    if (owner_pid != getpid()) {
      for (int w = 0; w < gc_par_workers; w++)
        workers[w].release();
      return;
    }
#endif
    {
      std::lock_guard<std::mutex> lock(mtx);
      stop.store(true, std::memory_order_relaxed);
      epoch.fetch_add(1, std::memory_order_release);
    }
    cv.notify_all();
    for (int w = 0; w < gc_par_workers; w++) {
      if (workers[w] && workers[w]->joinable())
        workers[w]->join();
    }
  }

  static gc_worker_pool& instance() {
#ifdef WINDOWS
    // Avoid joining worker threads during DLL_PROCESS_DETACH under the Windows
    // loader lock when libfactor is embedded as a DLL.
    static gc_worker_pool* pool = new gc_worker_pool();
    return *pool;
#else
    static gc_worker_pool pool;
    return pool;
#endif
  }

  // Acquire exclusive use of the pool across VMs; returns an unlocked lock if
  // another VM is currently using the pool or if this process was forked.
  std::unique_lock<std::mutex> try_acquire() {
#ifndef WINDOWS
    if (owner_pid != getpid())
      return std::unique_lock<std::mutex>();
#endif
    return std::unique_lock<std::mutex>(use_mtx, std::try_to_lock);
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
    unsigned spins = 0;
    while (done.load(std::memory_order_acquire) < gc_par_workers) {
      if (++spins < 1024) {
#if defined(WINDOWS)
        YieldProcessor();
#elif defined(__aarch64__)
        __asm__ __volatile__("yield" ::: "memory");
#elif defined(__x86_64__) || defined(__i386__)
        __asm__ __volatile__("pause" ::: "memory");
#else
        std::this_thread::yield();
#endif
      } else {
        std::this_thread::yield();
      }
    }
  }
};

}

#endif // __FACTOR_GC_WORKER_POOL_HPP__
