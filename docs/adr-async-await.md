# ADR-004: `async`/`await` Design (Deferred to v0.7)

- **Status**: State-Machine Lowering Implemented (`compiler_zx/async_lower.zx` + `std/async::Reactor`; version held at `0.6.0-beta.1`)
- **Implemented Scope**: Contextual `async fn` and postfix `.await` (still 43 keywords), state-machine lowering into `<name>__Future` / `<name>__zero()` / constructor wrapper / `<name>__poll(*<name>__Future, *Waker) => Poll<R>`, `void` `async fn` (lowered to `Poll<int>` `Ready(0)` with binding/return rejection), top-level LIFO `defer` cleanup across `.await` points and early returns, `.await` inside `if`/`else if`/`else`/`while`/`loop` (with `break`/`continue`), `Poll<T>` / `Waker` / `YieldOnce` / `yieldOnce` / `std/poll`-backed RAII `Reactor`, `E0250` diagnostics, and `module.zx` `own_is_async` preservation (`035_async_await_and_reactor` and `036_async_advanced` pass on `-O0`/`-O2` and verify across all 3 targets).
- **Remaining Work**: Partial `~Class()` drop tracking on cancellation, `async fn` generics, `.await` inside `for` loops and nested value expressions, borrowing across `.await`, and multi-threaded work-stealing scheduling.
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
