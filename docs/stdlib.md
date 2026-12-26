# Zynx 标准库契约

本文档描述 `std/` 的公开 API、错误语义、字符串所有权与平台差异，只对应原生后端（Windows x64、Linux x64、macOS ARM64）。早期 C99 后端已归档至 `Zynx-Seed`，不属于当前 CLI。

标准库是外置纯 Zynx 源码。通过 `import "std/<名称>";` 导入，查找优先级与 `std_hash` 完整性边界见 [module-loader.md](./module-loader.md)。

## 错误模型

Zynx 标准库**不使用异常**。v0.1.0 起推荐通过泛型 `Result<T, E>` + `try` 传播错误，同时保留底层 `(bool, T)` / `bool` / `int` 契约：

- `Result<T, E>`（`std/result`）：`Ok(T)` / `Err(E)`，配合 `try` 操作符自动传播并按 LIFO 执行 `defer` 与 RAII 析构；配套 `IoError`（`NotFound` / `PermissionDenied` / `Other(str)`）及 `fs_read_file` / `fs_write_file` / `dir_list` / `proc_run`；
- `Option<T>`（`std/option`）与 `Vec<T>`（`std/vec`）：单态化泛型可选值与 RAII 动态数组；
- `bool`：成功/失败；
- `int`：`-1` 表示失败，或返回子进程退出码；
- `(bool, T)`：显式成功标志 + 值；
- 空 `str`：缺失/失败，但需注意下文歧义。

调用方必须检查返回值；忽略失败标志通常会把空值继续传给后续逻辑。运行时安全语义（数组/切片越界、除零、`INT_MIN / -1`、退出码 `101` 与 `--unchecked`）见 [runtime-semantics.md](runtime-semantics.md)。

## 所有权模型

`str` 本身不携带“是否堆分配”的标记，因此释放责任由 API 契约决定：

| 来源 | 所有权 | 释放 |
| --- | --- | --- |
| `read_file`（成功时） / `read_line` / `read_line_checked`（返回 `true`） / `try_read_file`（返回 `true`） | 堆所有权 | `str_free` |
| `dir_next`（`status == 1`） / `getcwd`（`ok == true`） / `path_join` / `json_get_str`（`ok == true`） / `run_capture`（非空 `stdout`/`stderr`） | 堆所有权 | `str_free` |
| `read_dir`（`ok == true` 返回的 `DirEntries`） | 堆所有权集合 | `dir_entries_free(&entries)` |
| `StringBuilder` / `Vec<T>` / `HashMap<K, V>` | RAII 类实例 | 离开词法作用域时 `~Class()` 自动释放 |
| `arg_get` / `arg_or` / `env_get` / `env_or` | 借用（进程生命周期） | **禁止** `str_free` |
| 字符串字面量 | 静态/借用 | 禁止 `str_free` |
| `str_from_parts(ptr, len)` | 不复制；所有权仍由传入指针决定 | 由调用方保证指针生命周期 |
| `StrBuf`/编译器内部缓冲导出的 `str` | 借用，直到内部缓冲释放 | 由缓冲所有者释放 |

### `str_free`

```zynx
@extern("native") fn str_free(str s) => void;
```

- 等价于释放 `s` 的底层指针；`str_free` 对空指针安全。
- **只能**用于明确标记为“堆所有权”的字符串。
- 对字面量、`arg_get`/`env_get` 的借用指针、`StrBuf` 借用指针或已释放指针调用会导致崩溃/未定义行为。
- `read_line_checked` 返回 `false` 时字符串是空的借用值，不应释放；返回 `true` 时（包括空行）应释放。

## 模块与 API

### `std/console`

```zynx
import "std/console";
```

| API | 说明 | 失败/边界 |
| --- | --- | --- |
| `print(str)` / `eprint(str)` | 写 stdout/stderr 原始字节 | 不可恢复的写失败不回报 |
| `println(str)` / `eprintln(str)` | 写字符串 + `\n` | 同上 |
| `read_byte() => int` | 读一个字节 | EOF/错误返回 `-1` |
| `read_line() => str` | 读一行，去掉换行与行尾 `\r` | EOF 返回空串；所有权为堆 |
| `read_line_checked() => (bool, str)` | 区分 EOF 与空行 | 立即 EOF：`(false, "")`；空行：`(true, "")`；有数据：`(true, text)` |
| `input(str) => str` | 打印提示后读一行 | 同 `read_line` |
| `print_bool` / `print_int` / `print_float` | 格式化标量 | `print_float` 为固定 6 位小数、去尾零的简化实现 |
| `printf(any)` | 打印单个动态值（非格式串的运行时 `str` 按原样打印） | 支持 `str`/`int`/`u8`/`float`/`bool` |
| `printf(str, ...any)` | 统一支持 `{name}`、`{}`、`{{`/`}}`、`%%`、`{%spec}`、`{name%spec}` 与 C `%spec`（`d`/`i`/`u`/`x`/`X`/`o`/`f`/`F`/`g`/`G`/`s`/`c`/`p`/`b`） | 格式串须为字面量或常量 `val str`（否则 `E0202`）；实参数须严格等于位置占位符数（否则 `E0206`）；无 `%` 时混用 `{name}` 与 `{}` 发出 `W0201`（推荐 `{name}`）；`{%.2}` 等价 `%.2f`；`i8`–`u64`/`f32` 与 `%p` 指针自动转换 |
| `flush_stdout()` / `flush_stderr()` | 兼容性空操作 | 原生写不缓冲 |

### `std/fs`

```zynx
import "std/fs";
```

| API | 成功 | 失败 |
| --- | --- | --- |
| `read_file(str) => str` | 文件内容（堆所有权） | 空串（缺失/不可读） |
| `try_read_file(str) => (bool, str)` | `(true, content)`；空文件 `(true, "")` | `(false, "")` |
| `write_file(str, str) => bool` | 创建/截断并写入 | `false` |
| `append_file(str, str) => bool` | 创建/追加 | `false` |
| `file_exists(str) => bool` | 路径存在 | `false` |
| `file_size(str) => int` | 字节数 | `-1` |
| `try_file_size(str) => (bool, int)` | `(true, size)` | `(false, 0)` |
| `remove_file(str) => bool` | 删除成功 | `false` |
| `rename_file(str, str) => bool` | 重命名成功 | `false` |

**已知歧义**：`read_file` 用空串表示失败，因此“空文件”与“读取失败”无法仅凭返回值区分。请优先使用 `try_read_file` 或 `std/result` 中的 `fs_read_file`（返回 `Result<str, IoError>`）；`try_read_file` 用 `file_size` 做常见场景的区分，但零长度文件的权限错误仍可能被当作成功。需要精确 errno 时应扩展原生原语，而不是猜测。

`file_exists` 的预期用途是常规文件；目录判断请显式使用 `std/dir` 中的 `is_dir` / `is_file` / `is_symlink`（三者均不跟随符号链接）。

### `std/dir`

```zynx
import "std/dir";
```

| API | 成功 | 失败 |
| --- | --- | --- |
| `is_dir(str) => bool` | 非符号链接且为目录 | `false`（含 symlink/缺失） |
| `is_file(str) => bool` | 非符号链接且为常规文件 | `false`（含 symlink/缺失） |
| `is_symlink(str) => bool` | 为符号链接 / reparse point | `false` |
| `mkdir(str) => bool` / `mkdir_all(str) => bool` | 创建目录（及父目录）成功 | `false` |
| `rmdir(str) => bool` | 删除空目录成功 | `false` |
| `dir_open(str) => int` / `try_dir_open(str) => (bool, int)` | 目录迭代器句柄（`> 0`） | `-1` / `(false, -1)` |
| `dir_next(int) => (int, str)` | `(1, name)`（堆所有权，跳过 `.`/`..`）；`(0, "")`（EOF） | `(-1, "")`（错误） |
| `dir_close(int) => void` | 关闭目录迭代器 | 空操作（`handle <= 0` 安全） |
| `read_dir(str) => (bool, DirEntries)` | `(true, entries)`（需 `dir_entries_free(&entries)` 释放） | `(false, empty)`（不泄露部分条目） |
| `remove_dir_all(str) => bool` | 递归删除成功（遇到符号链接仅删链接本身，不跟随） | `false` |
| `getcwd() => (bool, str)` | `(true, path)`（堆所有权，需 `str_free`） | `(false, "")` |
| `chdir(str) => bool` | 切换进程当前工作目录成功（**进程全局状态**，多线程下须谨慎） | `false` |

### `std/mem`

```zynx
import "std/mem";
```

| API | 说明 |
| --- | --- |
| `alloc(int bytes) => *u8` | 至少分配 `max(bytes, 1)` 字节；内容未指定 |
| `realloc_bytes(*u8, int) => *u8` | 调整大小；保留 `min(old, new)` 字节；新区域未初始化 |
| `copy_bytes(*u8 dst, *u8 src, int len)` | 逐字节复制；**不支持重叠区域** |
| `str_from_parts(*u8, int) => str` | 包装指针与长度，不复制 |
| `free(*u8)` | 释放 `alloc`/`realloc_bytes` 返回的指针；`free(null)` 安全 |
| `str_free(str)` | 释放堆所有权字符串的底层指针 |

**分配失败**：Windows（`HeapAlloc`）、macOS（`malloc`）与 Linux x64（`mmap` 错误码 `>= -4095`）在分配失败时均统一返回空指针 `null`（`v0.2.3` 修复 Linux `slab_refill`/`big_mmap` 未判错缺陷；`slice_dup` 与 `realloc_bytes` 失败时亦返回 `null` 且不释放原缓冲）。标准库仍不提供统一的 OOM 异常或自动恢复机制；对可靠性要求高的程序应主动对返回指针判空。

**内容未指定**：Windows/Linux 的实现恰好返回零初始化内存，macOS 的 `malloc` 不保证；不要依赖 `alloc` 零初始化。

### `std/os`

```zynx
import "std/os";
```

| API | 说明 |
| --- | --- |
| `OS_LINUX` / `OS_WINDOWS` / `OS_MACOS` | `1` / `2` / `3` |
| `ARCH_X64` / `ARCH_ARM64` | `1` / `2` |
| `os_id() => int` | 当前目标 OS |
| `arch_id() => int` | 当前目标 CPU 架构 |
| `arg_count() => int` | 进程参数个数（含 argv[0]） |
| `arg_get(int) => str` | 参数；越界/负数返回空串（借用） |
| `arg_or(int, str) => str` | 越界时返回备用值（借用） |
| `env_get(str) => str` | 环境变量；缺失返回空串（借用） |
| `env_or(str, str) => str` | 缺失/空值时返回备用值（借用） |
| `run_cmd(str) => int` | 执行命令并等待；返回子进程退出码 |
| `exit_proc(int) => void` | 立即退出 |
| `panic(str) => void` | 向 stderr 打印 `panic: ...` 并退出 1（**不展开栈**，不执行 `defer`/`~Class()`） |
| `panicCode(str code, str msg) => void` | 向 stderr 打印 `error[CODE]: msg` 并退出 1（配合 `EUXXX` 约定；**不展开栈**，不执行 `defer`/`~Class()`） |

`run_cmd` 的平台差异：

- **Windows**：`CreateProcessA` 直接执行命令行；不保证 shell 内建命令可用。
- **Linux**：命令不含空格时直接 `execve`；含空格时走 `/bin/sh -c`。
- **macOS**：固定 `/bin/sh -c`。
- 启动失败返回 `-1`；POSIX 子进程被信号终止时返回 `1`。

`env_get` 的平台差异：Linux 直接返回指向 `envp` 环境变量块的借用指针（零分配）；Windows 内部通过自旋锁保护的进程级缓存复用 UTF-8 缓冲，消除重复轮询时的泄漏。无论哪个平台，都**不要** `str_free` `env_get` 的返回值。若需要独立可释放的副本，请调用 `env_get_owned`（使用完调用 `str_free`）。

### `std/process`

`import "std/process";` 提供带 stdout/stderr 捕获的子进程执行原语：

| API | 说明 |
| --- | --- |
| `run_capture(str cmd) => (int, str, str)` | 执行命令并同时捕获 `(exit_code, stdout, stderr)`；启动失败返回 `-1` 与空串 |
| `run_capture_clean(str cmd) => (int, str, str)` | 与 `run_capture` 相同，但子进程环境显式清空 `PATH=""` |
| `run_cmd_capture_raw(str cmd, bool clear_path, *str stdout_out, *str stderr_out) => int` | 底层 `@extern("native")` 原语 |

所有权契约：返回的 `stdout` 与 `stderr` 在非空时指向独立堆缓冲，调用方应在用完后调用 `str_free`（对空串调用 `str_free` 也是安全空操作）。内部同时通过 `poll`（POSIX）或 `PeekNamedPipe`（Windows）轮询读写两个管道，避免大量输出时的管道死锁。

### `std/time`

`import "std/time";` 提供高分辨率单调时钟：

| API | 说明 |
| --- | --- |
| `std/time` | 单调时钟、墙钟与 UTC 格式化：`clock_monotonic_ns` / `monotonicNs`、`wallClockUnixSec`、`wallClockNs`、`DateTime`、`unixToUtcDateTime`、`formatRfc3339`、`formatRfc3339Ns` | Linux `SYS_clock_gettime` / macOS `clock_gettime` / Windows `GetSystemTimeAsFileTime`；`formatRfc3339*` 返回堆所有权 `str` 须 `str_free` |

### `std/io`

`import "std/io";` 聚合导入 `std/console` 与 `std/fs`，并额外提供基于 RAII `String` 与 `Result<int, IoError>` 的 `readTextInto`/`writeText`/`appendText`（见下文 Phase A 封装说明）。

### `std/net`

`std/net.zx` **仅提供基础 C/S、TCP/UDP 协议与二层（Ethernet / data-link）原语**，不包含 DNS 客户端或新的 HTTP 能力：

- **传输层与 C/S**：`TcpListener`（新增 `rawFd`/`setNonBlocking`）、`TcpStream`（新增 `setRecvTimeout`/`setSendTimeout`/`setNonBlocking`）、`UdpSocket`（新增 `rawFd`/`recvFrom`/`setRecvTimeout`/`setNonBlocking`）、`tcpConnectFd`、`tcpConnectTimeout`、`parseIpv4`、`setSocketRecvTimeout`、`setSocketSendTimeout`、`setNonBlocking`、`PollFd`（`POLL_IN`/`POLL_OUT`/`POLL_ERR`/`POLL_HUP`/`POLL_NVAL`）、`pollFds`/`pollOne`。
- **二层原语**：`ETH_HDR_LEN`/`ETH_TYPE_IPV4`/`ETH_TYPE_ARP`/`ETH_TYPE_IPV6`/`ETH_P_ALL`、`MacAddr`、`EthHeader`、`parseMac`、`encodeEthHeader`/`decodeEthHeader`、`ifaceIndex`、`ifaceMacAddr`、RAII `L2Socket`（Linux `AF_PACKET` + `SOCK_RAW`；macOS `/dev/bpfN` + 非变参 `__ioctl(BIOCSETIF)`，读取结果含 BPF 头前缀；Windows Winsock2 无内置原始二层套接字，需 Npcap/NDIS，返回不支持错误）。
- **平台实现**：Windows x64 基于 `std/ffi` 动态加载 `ws2_32.dll`（`WSAPoll`/`ioctlsocket`），Linux x64 静态 ELF64 直接通过 `std/os::linux_syscall6` 调用内核 syscall（无需动态链接器），macOS ARM64 基于 `std/ffi` 解析 `libSystem`（`setNonBlocking`/`L2Socket` 显式使用非变参 `__fcntl`/`__ioctl` 绕开 Apple Silicon 变参栈传递差异）。
- **已迁出**：`HttpRequestLine` / `parseHttpRequestLine` 已从 `std/net` 迁出至官方包仓库 `Zynx-Packages` 中的 `zx-http`。DNS 客户端不在 `std/net` 范围内（规划为独立包 `zx-dns`）。

## 平台能力矩阵

| 能力 | Windows x64 | Linux x64 | macOS ARM64 | 备注 |
| --- | :---: | :---: | :---: | --- |
| console I/O / 格式化 | 是 | 是 | 是 | 原生写系统调用 |
| 常规文件 I/O | 是 | 是 | 是 | UTF-8 路径 |
| 内存分配/复制 | 是 | 是 | 是 | 内容未指定 |
| 参数/环境变量 | 是 | 是 | 是 | `env_get` 所有权见上 |
| 子进程 | 是 | 是 | 是 | shell 语义不同 |
| 网络（C/S、TCP/UDP 与二层） | 部分（TCP/UDP/poll/超时/非阻塞；无内置原始 L2） | 是（`AF_INET` + `AF_PACKET`） | 是（`libSystem` + BPF） | 仅基础 C/S、TCP/UDP 与二层，无 DNS/HTTP 扩张；Linux/macOS L2 需相应权限 |
| 动态库 / C ABI 跳板（`std/ffi`） | 是（`LoadLibraryW` + `GetLastError()`） | 部分（静态 ELF64 不可动态加载；`dl_error()` 返回原因） | 是（`libSystem` + `dlerror()`） | `openLibResult`/`loadSymResult` 通过内置互斥锁串行化并返回堆所有权错误串（线程安全）；低层 `dl_error()` 保留但非线程安全 |
| OS 硬件熵源（`std/entropy` / `std/crypto` / `std/rand::deviceRandom*`） | 是 | 是 | 是 | Windows `bcrypt.dll` `BCryptGenRandom` / Linux `SYS_getrandom(318)`（`ENOSYS`/`EPERM` 回退 `/dev/urandom`） / macOS `libSystem` `arc4random_buf` |
| 目录遍历/创建 | 是 | 是 | 是 | 不跟随符号链接；`DirEntries` 需显式释放 |
| 线程/并发/原子 | 是 | 是 | 是 | 原生 OS 线程（`pthread` / `clone`+`futex` / `CreateThread`）与原子指令（`std/thread` / `std/sync` / `std/async`） |

### `std/ffi` `dl_open` / `dl_error` 三平台能力矩阵

| 平台 | `dl_open` / `dl_sym` 可用性 | 失败/不可用原因通道 | 替代方案 |
| --- | :---: | --- | --- |
| Windows x64 | 是 | `GetLastError()` → `"LoadLibraryW failed (win32 error <code>)"` / `"GetProcAddress failed (win32 error <code>)"` | `openLibResult` / `loadSymResult` |
| macOS ARM64 | 是 | `libSystem` `_dlerror()` 副本 | `openLibResult` / `loadSymResult` |
| Linux x64（静态 ELF64） | 否 | 固定原因 `"dynamic loading is unavailable in static Linux ELF64 binaries (use in-process ffi_call6 or linux_syscall6)"` | 进程内函数指针 `ffi_call6`、`std/os::linux_syscall6` |

- `openLibResult` / `loadSymResult` 通过 `std/ffi` 内置互斥锁串行化调用并返回堆所有权 `Err(str)`（非空须 `str_free`），**线程安全**。旧包装 `lastDlError()` 已移除；低层原语 `dl_error()` 仍保留供 `openLibResult`/`loadSymResult` 内部加锁读取（直接调用非线程安全）。
- `ffi_call_abi(*u8 fnPtr, *int args, *u8 kinds, int count) => int` 与 `ffi_call_abi_f64(...) => float`（及驼峰包装 `ffiCallAbi`、`ffiCallAbiF64`、`ffiCallInts`）：支持最多 16 个混合整数/指针与 IEEE-754 `f64` 参数（`kinds == null` 表示全整数，`kinds[i] != 0` 表示 `f64` 位模式），按目标平台 C ABI（Win64 位置槽 `0..3` + `[rsp+32..]`、SysV 分离池 + `AL = fpCount`、AAPCS64 `X0..X7`/`D0..D7` 兼容 4×`f64` HFA）调用外部函数指针；参数越界或 `fnPtr == null` 时安全返回 `0`。

### `std/` 裸 `null` 返回审计表（v0.6.0-beta.1，非破坏性策略）

底层裸指针原语保持签名不变（避免破坏 `compiler_zx/` 自举依赖与 C ABI 零开销），在文档注释中明示保留原因并提供高层安全包装：

| 模块 | 接口 | 处置 | 保留原因 / 安全替代 |
| --- | --- | --- | --- |
| `std/ffi` | `dl_open`、`dl_sym`、`openLib`、`loadSym` | 保留 + 新增包装 | 低层系统库加载原语；新代码优先 `openLibResult` / `loadSymResult` |
| `std/rc` | `Rc::get`、`Arc::get` | 保留 + 新增包装 | 零开销裸指针原语；安全访问优先 `Rc::tryGet` / `Arc::tryGet`（`Option<*T>`） |
| `std/mem` | `alloc`、`realloc_bytes`、`allocArray`、`allocZeroed`、`reallocArray`、`allocBytesAligned` | 保留 + 标注 | `compiler_zx/` 与 `std/` 依赖的底层分配原语；`null` 表示长度 `<= 0` 或 OOM |
| `std/arena` | `Arena::allocBytes`、`arenaAlloc`、`arenaAllocZeroed` | 保留 + 标注 | 对应 `std/mem` 的 bump 分配原语；`null` 表示 `arena == null` 或长度 `<= 0` |

## 使用建议

- 读取文件优先使用 `try_read_file`，并只在其返回 `true` 时 `str_free`。
- 循环读取文件/行时及时 `str_free`，避免长生命周期进程持续增长。
- 不要对借用字符串释放；需要长期保存 `arg_get`/`env_get` 的结果时，使用 `std/string::strDup` 复制为堆所有权字符串并在用完后 `str_free`。
- 依赖平台能力前先查上面的矩阵；需要精确错误分类时，先扩展运行时原语，不要在标准库层猜测。

## 其余标准库模块

以下模块与上面的 `console`/`fs`/`dir`/`mem`/`os`/`process`/`time`/`io`/`net` 并列，均通过 `import "std/<mod>";` 导入。

| 模块 | 主要类型与函数 | 契约说明 |
| --- | --- | --- |
| `std/sync` | `sleep_ms`、`AtomicInt`（`atomic_new`/`atomic_load`/`atomic_fetch_add`/`atomic_compare_exchange`）、`Mutex`（`mutex_new`/`mutex_lock`/`mutex_unlock`）、RAII `Lock` 守卫、`WaitGroup`（`wg_new`/`wg_add`/`wg_done`/`wg_wait`） | 基于原生原子指令（x64 `lock xadd`/`lock cmpxchg`、ARM64 `ldaxr`/`stlxr`）；`Mutex`/`WaitGroup` 本身是自旋等待原语，自动解锁需配合 `Lock` RAII 守卫 |
| `std/thread` | `Thread`、`spawn_thread(entry, arg)`、`join_thread(t)` | 原生 OS 线程（macOS `pthread`、Linux `clone`+`futex`、Win64 `CreateThread`） |
| `std/async` | `Poll<T>`、`Waker`/`wakerWake`/`noopWaker`、`YieldOnce`/`yieldOnce`、RAII `Reactor`（封装 `std/poll::Poller`）、泛型 RAII `Channel<T>`（`~Channel()` 析构未读元素）；保留轻量无 OS 轮询的 `Executor` | 支撑上下文 `async fn`/`.await` 状态机降级与单线程事件循环（旧 `IntChannel` 已移除） |
| `std/option` | `Option<T>`（`Some(T)` / `None`）、`option_is_some`、`option_is_none`、`option_unwrap_or` | 编译期单态化泛型可选值 |
| `std/result` | `Result<T, E>`（`Ok(T)` / `Err(E)`）、`IoError`、`result_is_ok`、`result_is_err`、`result_unwrap_or`、`fs_read_file`、`fs_write_file` | 泛型结果类型，配合 `try` 传播错误并在提前返回时按 LIFO 执行 `defer` 与 RAII 析构（旧 `OptionInt`/`ResultInt`/`ResultStr` 已移除） |
| `std/vec` | 泛型 RAII `Vec<T>`（`push` / `pop` / `get` / `set` / `len` / `is_empty` / `clear` / `asSlice`） | 单态化动态数组；`pop`/`get` 返回 `Option<T>`，`asSlice()` 返回借用切片视图，`~Vec()`、`clear()`、`set()` 覆盖均通过 `dropInPlace<T>` 析构元素 |
| `std/string` | `str_starts_with`/`str_ends_with`/`str_contains`/`str_trim`，Phase 2 新增 `indexOf`/`strDup`/`split`/`join`/`replace`/`parseInt`/`parseFloat`/`formatFloat`，RAII `String` 与 `StringBuilder` | `strDup`/`join`/`replace`/`formatFloat` 返回堆所有权 `str` 须 `str_free`；`split(s, sep, &out)` 写入借用切片至 `Vec<str>` 无需释放元素；`parseInt` 精确检测 `i64` 溢出 |
| `std/collections` | 泛型 RAII `Deque<T>`、`RingBuf<T>`、`BitSet`、`HashMap<K, V>`（附 `hashInt`/`eqInt`/`hashStr`/`eqStr`） | 离开作用域、`clear()`、`HashMap::remove()` 与值覆盖时通过 `dropInPlace<T>` 析构元素（旧 `IntList`/`StrIntMap` 已移除） |
| `std/path` | `path_is_abs`、`path_basename`、`path_dirname`、`path_ext`、`path_join` | `path_join` 返回堆分配字符串，需 `str_free` |
| `std/json` | `JsonBuf`、`jb_new`/`jb_as_str`/`jb_free`、`json_find_raw`、`json_get_str`、`json_get_int` | **冻结不再扩张**（完整值树解析移至 `zx-json`）；`json_get_str` 返回 `(true, s)` 时 `s` 为堆分配解码字符串，需 `str_free`；`(false, "")` 无需释放 |
| `std/prof` | `prof_reset`、`prof_begin`、`prof_end`、`prof_flush` | 记录 `ZPROF1` 追踪文件，供独立工具 `zxprof` 消费 |
| `std/dbg` | `dbg_validate_range`、`dbg_read_checked`、`dbg_write_checked`、`dbg_launch_child` | 仅由 `tools/zxdb` 导入的隔离调试原语，不进入普通用户产物 |
| `std/arena` | RAII `Arena`（`allocBytes`、`registerDrop`、`reset`、`bytesUsed`）、`arenaAlloc<T>`、`arenaAllocZeroed<T>` | 分块 bump 分配器，离开作用域整块释放；可选 `registerDrop` 在 `reset()`/`~Arena()` 按 LIFO 调用析构回调；返回指针不得传入 `free` 或在 `reset()` 后访问 |
| `std/rc` | `Rc<T>` / `Weak<T>` / `Arc<T>` / `ArcWeak<T>`、`RcBox<T>` / `ArcBox<T>`、`rcNewBox<T>`、`arcNewBox<T>`、`Rc::tryGet`/`Arc::tryGet` | 库级引用计数智能指针；强引用归零时调用 `dropInPlace<T>` 递归析构 `T`；支持 `downgrade()` / `Weak::upgradeBox()` / `ArcWeak::upgradeBox()`（CAS 无锁升级）；不含环检测 |
| `std/math` | `PI`/`E`、基础标量运算、`isnan`/`isinf`/`floor`/`ceil`/`round`/`fmod`/`exp`/`log`/`log2`/`pow`/`sin`/`cos`/`tan`/`atan`/`atan2`（`Complex`/`Matrix` 已迁出至 `Zynx-Packages/packages/zx-matrix`） | 纯 Zynx IEEE-754 双精度 FDLIBM 内核；实测最坏 ULP 误差见下方精度表 |
| `std/scope` | `let(value, transform)`、`also(value, action)`、`run(block)` | Kotlin 风格作用域辅助函数（`let` 不是 Zynx 关键字；`apply`/`with` 后置） |
| `std/ffi` | `C_INT_SIZE`/`C_SIZE_T_BYTES`/`C_CHAR_SIZE`、`dl_open`/`dl_sym`/`dl_close`/`dl_error`/`ffi_call6`/`ffi_call_abi`/`ffi_call_abi_f64`、`openLib`/`loadSym`/`closeLib`/`openLibResult`/`loadSymResult`/`ffiCall0..5`/`ffiCallAbi`/`ffiCallAbiF64`/`ffiCallInts` | Windows x64 (`kernel32.dll` + `GetLastError`) 与 macOS ARM64 (`libSystem` + `dlerror`) 动态加载及 C ABI 跳板；Linux 静态 ELF64 `dl_open` 返回 `null`；`openLibResult`/`loadSymResult` 加锁并返回堆所有权 `Err(str)`（线程安全，非空须 `str_free`）；旧 `lastDlError()` 已移除 |
| `std/poll` | RAII `Poller`（`isValid`/`backendName`/`add`/`modify`/`remove`/`post`/`wait`/`close`）、`PollEvent`、`POLL_READ`/`POLL_WRITE`/`POLL_ERROR`/`POLL_HUP` | v0.6 原型事件多路复用：Linux x64 `epoll`（直连 `linux_syscall6`）、Windows x64 `IOCP`（`kernel32.dll`）、macOS ARM64 `kqueue`（`libSystem`）；暂未接入 `std/async` `Executor` |
| `std/net` | 基础 C/S、TCP/UDP 与二层原语（见上文 `std/net` 专节；`HttpRequestLine`/`parseHttpRequestLine` 已迁出至 `Zynx-Packages/packages/zx-http`） | 仅限基础 C/S、TCP/UDP 与二层，不做 DNS 或 HTTP 扩张 |
| `std/entropy` | `EntropyError`、`entropyBackendName`、`entropyBytesRaw`/`entropyBytes`/`entropyBytesOrPanic`/`entropyU64`、`zeroSensitiveRaw` | 从原 `std/crypto` 抽离的最小跨平台 OS 硬件熵源与清零原语，无弱 PRNG 回退，供 `std/rand` 与 `zx-crypto` 共用 |
| `std/crypto` | **已迁出至 `Zynx-Packages/packages/zx-crypto`**（不再位于 `std/`）；OS CSPRNG 与清零由 `std/entropy` 提供 | 仍为纯 Zynx Tier 1（未经独立第三方安全审计） |
| `std/rand` | `RandError`（`SeedFailed(EntropyError)`）、`SplitMix64`、`Rng`（`Xoshiro256**`）、`shuffleSlice`/`shuffleRaw`/`choose`、`deviceRandom*`、全局惰性 OS 播种便利函数 | **已与 `std/crypto` 解耦**（改为直接依赖 `std/entropy`）；`Rng`/`SplitMix64` **非密码学安全**，仅 `deviceRandom*` 直通 OS 硬件熵池 |

### `std/math` 实测精度表（macOS ARM64 对照 C `libm`）

| 函数 | 实测最大 ULP 误差 | 测试域与备注 |
| --- | :---: | --- |
| `isnan` / `isinf` / `floor` / `ceil` / `round` / `fmod` | `0` | 含 `NaN`/`±Inf`/`±0.0`/次正规数/`|x| >= 2^52` 特殊值 |
| `exp` / `log` / `log2` / `atan` / `atan2` | `<= 1` | 有限正规数与次正规数（`exp` 上溢 `+Inf`、下溢 `+0.0`；`log2(2^n)` 精确 `0 ULP`） |
| `sin` / `cos` | `<= 1` | `|x| <= 1e6`（3 段 `pi/2` Cody-Waite 归约） |
| `tan` | `<= 3` | `|x| <= 1e6`（远离 `pi/2` 奇数倍） |
| `pow` | `<= 13` | `|y| <= 1048576` 的整数幂走快速平方；一般正底数走 `exp(y * log(x))`（误差随 `|y * log(x)|` 增长） |

### `std/os` 补充说明

`std/os.zx` 统一承载唯一一份 `@extern("native") fn linux_syscall6(...)` 声明，避免多模块同时导入时触发重载歧义（`E0206`）。

### 体积预算说明

当前 `std/*.zx` 合计 29 个模块、7,452 行（不含 `std.zm`），在迁出 `zx-crypto`、`Complex`/`Matrix` 与 `HttpRequestLine` 后已回落至约 9,000 行预算之内。

### Phase A 新增 L2 封装与 `camelCase` API

- `std/mem`：`zeroBytes`、`allocArray<T>`、`allocZeroed<T>`、`reallocArray<T>`、`allocBytesAligned`/`freeAligned`、`sliceFromParts<T>`（保留全部 L0/L1 `snake_case` 原语）。
- `std/string`：RAII 拥有型 `String`（`adoptOwned`、`append`、`appendByte`、`appendInt`、`clear`、`len`、`isEmpty`、`view`）。
- `std/io`：`readTextInto(path, &out)`、`writeText(path, content)`、`appendText(path, content)`，返回 `Result<int, IoError>` 并由 `String` 自动管理释放。
- `std/process`：RAII `ProcessOutput`（`exitCode`/`stdout`/`stderr`）与 `runProcessInto(cmd, &out)`。
- `std/sync`：`ORDER_RELAXED`/`ORDER_ACQUIRE`/`ORDER_RELEASE`/`ORDER_SEQ_CST`、`atomicNew`/`atomicLoad`/`atomicStore`（无锁 CAS 循环）/`atomicFetchAdd`/`atomicCompareExchange`、RAII `Lock` 守卫。
- `std/option`：`isSome`/`isNone`/`unwrapOr`。
- `std/os`：`panicCode(code, msg)`（打印 `error[CODE]: msg` 到 stderr 并以 `1` 退出，配合 `EUXXX` 约定）。
- `std/collections`：泛型 RAII `Deque<T>`、`RingBuf<T>`、`BitSet`、`HashMap<K, V>`（附 `hashInt`/`eqInt`/`hashStr`/`eqStr`）；旧 `IntList`/`StrIntMap` 标记 deprecated。

- `std/net` 已在上面独立列出；旧 `@extern("c") socket` 草案已废弃，统一使用基于 `std/ffi` 的实现。

> 标准库是外置源码，查找顺序由 [module-loader.md](./module-loader.md) 唯一规定；运行时安全陷阱与 panic 的退出码区别见 [runtime-semantics.md](./runtime-semantics.md)。
