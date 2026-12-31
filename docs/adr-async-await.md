# 架构决策记录 004：`async`/`await` 状态机设计

- **状态**：状态机降级已实现（`compiler_zx/async_lower.zx` + `std/sync/async::Reactor`，随 Zynx `v0.6.0` 发布；后续版本已补齐取消安全局部析构追踪）
- **已实现范围**：上下文关键字 `async fn` 与后缀 `.await`（仍保持 43 个保留字）；状态机降级为 `<name>__Future` / `<name>__zero()` / 构造包装 / `<name>__cancel(*<name>__Future)` / `<name>__poll(*<name>__Future, *Waker) => Poll<R>`；带逐局部 `__init_*` 标志、`__active_fut` 递归子任务取消与运行时 `__defer_n` 后进先出 `defer` 追踪的自动作用域退出与显式幂等取消；覆盖 `class`/`struct`/`tuple`/`enum`/闭包局部变量（含隐式 RAII 字段类）的 `dropInPlace<T>` 清理；`void` 返回类型 `async fn`（降级为 `Poll<int>` 的 `Ready(0)` 并拒绝绑定/返回值）；`if`/`else if`/`else`/`while`/`loop` 内 `.await`（含 `break`/`continue`）；`Poll<T>` / `Waker` / `YieldOnce` / `YieldOnce__cancel` / `yieldOnce` / 基于 `std/sync/poll` 的 RAII `Reactor`；`E0250` 诊断；以及 `module.zx` 的 `own_is_async` 保留（见测试 `035_async_await_and_reactor`、`036_async_advanced`、`039_async_cancel_drop`）。
- **待完成工作**：泛型 `async fn`、`for` 循环与嵌套值表达式内的 `.await`、跨 `.await` 借用检查，以及多线程工作窃取调度器。
- **日期**：2026-12-23
- **范围**：`compiler_zx`（`ast`/`parser`/`sema`/`async_lower`/`codegen_*`）、`std/sync/async`、`std/sync/poll`

## 1. 背景

Zynx v0.6 先确立了编译器降级 `async`/`await` 所需的三个前提：

1. **资源正确性（M1）**：闭包 `env_ptr` 引用计数与 `drop_fn`、`dropInPlace<T>`、容器元素析构以及仅可移动类型检查（`W0205` → `E0248`）。
2. **类型化消息传递（M2）**：泛型线程安全通道 `Channel<T>`（`std/sync/async`）。
3. **就绪/完成 I/O 多路复用（M3）**：跨平台 `std/sync/poll` 原型（`epoll` / `IOCP` / `kqueue`）。

在这三项原语稳定之前就实现无栈协程状态机，会给 ABI 布局、析构作用域和 I/O 驱动带来不必要的返工。

## 2. 核心模型（无栈轮询状态机）

### 2.1 `Poll<T>` 与 `Future`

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

由于 Zynx 禁止泛型虚方法（`E0231`），每个 `async fn` 会单态化生成具象结构体，而不是堆装箱特征对象。

### 2.2 降级策略

每个 `async fn foo(A a) => R` 会降级为：

1. 具象状态结构体 `Foo__Future`，保存：
   - `int state`（`0` 表示初始，`1..N` 表示挂起的 `.await` 点，`-1` 表示已完成或已取消）；
   - 跨越任意 `.await` 挂起点的参数与活跃局部变量；
   - 每个挂起 `.await` 表达式对应的子任务存储；
   - 与取消路径后进先出 `defer` / `~Class()` 清理一致的析构顺序追踪状态。
2. 轮询函数 `foo__poll(*Foo__Future self, *Waker waker) => Poll<R>`。
3. 合成析构与取消函数，仅通过 `dropInPlace` 释放当前状态中已初始化的局部变量。

### 2.3 与 `std/sync/poll` 集成

- `Waker` 持有 `{ fn(*u8) => void wakeFn, *u8 data }`。
- `Reactor` 封装 `std/sync/poll::Poller`（Linux `epoll`、Windows `IOCP`、macOS `kqueue`）。
- 非阻塞套接字读写将关注令牌映射至任务标识；就绪事件触发 `wakeFn(data)`，将任务重新排入运行队列。

## 3. 非目标

- 不新增 `async` / `await` 保留字（保持 43 个关键字）。
- 暂不实现多线程工作窃取调度器；现阶段采用单线程 `Reactor` 加显式 `spawn_thread` 线程池。
- 在具备借用检查之前不引入自引用钉住检查；跨 `.await` 借用局部变量仍由后续规范约束。
