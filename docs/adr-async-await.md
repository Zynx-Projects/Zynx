# ADR-004: `async`/`await` Design (Deferred to v0.7)

- **Status**: Accepted design record (design only in v0.6; no compiler state-machine implementation yet)
- **Date**: 2026-12-23
- **Scope**: `compiler_zx` (`ast`/`parser`/`sema`/`codegen_*`), `std/async`, `std/poll`

## 1. Context

Zynx v0.6 establishes the prerequisites needed before implementing compiler-lowered `async`/`await`:

1. **Resource correctness (M1)**: closure `env_ptr` reference counting + `drop_fn`, `dropInPlace<T>`, container element destruction, and `W0205`/`E0248` move-only warnings/errors.
2. **Typed message passing (M2)**: generic thread-safe `Channel<T>` (`std/async`).
3. **Readiness/completion I/O multiplexing (M3)**: cross-platform `std/poll` prototype (`epoll` / `IOCP` / `kqueue`).

Implementing stackless coroutine state machines before these three primitives stabilize would cause unnecessary churn across ABI layout, destructor scopes, and I/O drivers.

## 2. Core Model (Stackless Poll State Machines)

### 2.1 `Poll<T>` and `Future<T>`

```zynx
pub enum Poll<T> {
    Ready(T),
    Pending,
}

pub interface Future {
    // Lowered per concrete state machine; concrete poll function returns Poll<T>.
    fn cancel() => void;
}
```

Because Zynx prohibits virtual generic methods (`E0231`), generic futures are monomorphized concrete structs generated per `async fn` rather than heap-boxed trait objects.

### 2.2 Lowering Strategy

An `async fn foo(A a) => R` lowers into:

1. A concrete state struct `Foo__Future` holding:
   - `int state` (`0` = initial, `1..N` = suspended `.await` points, `-1` = completed/cancelled)
   - Parameters and live locals that cross any `.await` suspension point
   - Child future storage for each suspended `.await` expression
   - Drop order tracking compatible with LIFO `defer` / `~Class()` cleanup on cancellation
2. A poll function `foo__poll(*Foo__Future self, *Waker waker) => Poll<R>`.
3. A synthesized destructor `~Foo__Future()` that drops only the locals currently initialized in `self.state` via `dropInPlace`.

### 2.3 Integration with `std/poll`

- `Waker` holds `{ fn(*u8) => void wakeFn, *u8 data }`.
- The reactor wraps `std/poll::Poller` (`epoll` on Linux, `IOCP` on Windows, `kqueue` on macOS).
- Non-blocking socket reads/writes register interest tokens mapped to task IDs; readiness events invoke `wakeFn(data)` to reschedule tasks on the run queue.

## 3. Non-Goals in v0.6

- No new reserved keywords (`async` / `await`) are added in v0.6.
- No work-stealing multi-threaded scheduler yet; v0.7 starts with a single-threaded reactor + explicit `spawn_thread` pools.
- No self-referential pinning checks until borrowing exists; locals borrowed across `.await` remain rejected or flagged under `--strict`.
