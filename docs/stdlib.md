# Zynx 标准库契约

本文档描述 `std/` 的公开 API、错误语义、字符串所有权与平台差异，只对应原生后端（Windows x64、Linux x64、Linux ARM64、macOS ARM64）。早期 C99 后端已归档至 `Zynx-Seed`，不属于当前 CLI。

标准库是外置纯 Zynx 源码。通过 `import "std/<分类>/<名称>";` 导入（用户源码中的旧扁平路径 `import "std/<名称>";` 仍由编译器别名表兼容并发出 `W0108` 弃用警告，`std/` 内部豁免），查找优先级与 `std_hash` 完整性边界见 [module-loader.md](./module-loader.md)。

## 错误模型

Zynx 标准库**不使用异常**。v0.1.0 起推荐通过泛型 `Result<T, E>` + `try` 传播错误，同时保留底层 `(bool, T)` / `bool` / `int` 契约：

- `Result<T, E>`（`std/core/result`）：`Ok(T)` / `Err(E)`，配合 `try` 操作符自动传播并按 LIFO 执行 `defer` 与 RAII 析构；配套 `IoError`（`NotFound` / `PermissionDenied` / `Other(str)`）及 `fs_read_file` / `fs_write_file` / `dir_list` / `proc_run`；
- `Option<T>`（`std/core/option`）与 `Vec<T>`（`std/collections/vec`）：单态化泛型可选值与 RAII 动态数组；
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

### `std/io/console`

```zynx
import "std/io/console";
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

### `std/io/fs`

```zynx
import "std/io/fs";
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

**已知歧义**：`read_file` 用空串表示失败，因此“空文件”与“读取失败”无法仅凭返回值区分。请优先使用 `try_read_file` 或 `std/core/result` 中的 `fs_read_file`（返回 `Result<str, IoError>`）；`try_read_file` 用 `file_size` 做常见场景的区分，但零长度文件的权限错误仍可能被当作成功。需要精确 errno 时应扩展原生原语，而不是猜测。

`file_exists` 的预期用途是常规文件；目录判断请显式使用 `std/io/dir` 中的 `is_dir` / `is_file` / `is_symlink`（三者均不跟随符号链接）。

### `std/io/dir`

```zynx
import "std/io/dir";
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

### `std/core/mem`

```zynx
import "std/core/mem";
```

| API | 说明 |
| --- | --- |
| `alloc(int bytes) => *u8` | 至少分配 `max(bytes, 1)` 字节；内容未指定 |
| `realloc_bytes(*u8, int) => *u8` | 调整大小；保留 `min(old, new)` 字节；新区域未初始化 |
| `copy_bytes(*u8 dst, *u8 src, int len)` | 逐字节复制；**不支持重叠区域** |
| `str_from_parts(*u8, int) => str` | 包装指针与长度，不复制 |
| `free(*u8)` | 释放 `alloc`/`realloc_bytes` 返回的指针；`free(null)` 安全 |
| `str_free(str)` | 释放堆所有权字符串的底层指针 |

**分配失败**：Windows（`HeapAlloc`）、macOS（`malloc`）与 Linux x64 / ARM64（`mmap` 错误码 `>= -4095`）在分配失败时均统一返回空指针 `null`（`v0.2.3` 修复 Linux `slab_refill`/`big_mmap` 未判错缺陷；`slice_dup` 与 `realloc_bytes` 失败时亦返回 `null` 且不释放原缓冲）。标准库仍不提供统一的 OOM 异常或自动恢复机制；对可靠性要求高的程序应主动对返回指针判空。

**内容未指定**：Windows/Linux 的实现恰好返回零初始化内存，macOS 的 `malloc` 不保证；不要依赖 `alloc` 零初始化。

### `std/sys/os`

```zynx
import "std/sys/os";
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

### `std/sys/process`

`import "std/sys/process";` 提供带 stdout/stderr 捕获的子进程执行原语：

| API | 说明 |
| --- | --- |
| `run_capture(str cmd) => (int, str, str)` | 执行命令并同时捕获 `(exit_code, stdout, stderr)`；启动失败返回 `-1` 与空串 |
| `run_capture_clean(str cmd) => (int, str, str)` | 与 `run_capture` 相同，但子进程环境显式清空 `PATH=""` |
| `run_cmd_capture_raw(str cmd, bool clear_path, *str stdout_out, *str stderr_out) => int` | 底层 `@extern("native")` 原语 |

所有权契约：返回的 `stdout` 与 `stderr` 在非空时指向独立堆缓冲，调用方应在用完后调用 `str_free`（对空串调用 `str_free` 也是安全空操作）。内部同时通过 `poll`（POSIX）或 `PeekNamedPipe`（Windows）轮询读写两个管道，避免大量输出时的管道死锁。

### `std/time/time`

`import "std/time/time";` 提供高分辨率单调时钟：

| API | 说明 |
| --- | --- |
| `std/time/time` | 单调时钟、墙钟与 UTC 格式化：`clock_monotonic_ns` / `monotonicNs`、`wallClockUnixSec`、`wallClockNs`、`DateTime`、`unixToUtcDateTime`、`formatRfc3339`、`formatRfc3339Ns` | Linux `SYS_clock_gettime` / macOS `clock_gettime` / Windows `GetSystemTimeAsFileTime`；`formatRfc3339*` 返回堆所有权 `str` 须 `str_free` |

### `std/io/io`

`import "std/io/io";` 聚合导入 `std/io/console` 与 `std/io/fs`，并额外提供基于 RAII `String` 与 `Result<int, IoError>` 的 `readTextInto`/`writeText`/`appendText`（见下文 Phase A 封装说明）。

### `std/net/net`

`std/net/net.zx` 是**最底层跨平台网络原语模块**，面向自定义协议实现与底层网络通信（灵活性最高）；**禁止**在其中加入 DNS、HTTP/TLS、缓冲流、行读取、连接池或应用层便利 API（公开符号白名单由 `scripts/check_net_boundary.py` 检查）。快速开发网络应用请使用官方包 `Zynx-Packages/packages/zx-net`（封装更方便、更智能，但底层灵活性不如 `std/net/net`）。

- **允许与保留范围**：
  - OS 常量与初始化：`SHUT_{RD,WR,RDWR}`、`POLL_*`、`ETH_*`、`AF_INET`、`afInet6()`、`SOCK_*`、`IPPROTO_*`、`netInit()`；
  - `sockaddr` 与选项/查询：`encodeSockAddrV4`/`encodeSockAddrV6`/`decodeSockAddr`、`setSocketRecvTimeout`/`SendTimeout`/`ReuseAddr`/`NoDelay`/`KeepAlive`、`setNonBlocking`、`shutdownSocket`、`getSocketLocalAddr`/`PeerAddr`；
  - 底层连接与就绪等待：`tcpConnectFd`/`tcpConnectTimeout`/`tcpConnectV6`/`tcpConnectV6Timeout`、`PollFd`/`pollFds`/`pollOne`；
  - 原始 RAII 句柄：`TcpStream`（仅持 `fd`，无隐藏缓冲：`rawFd`/`isOpen`/`send`/`recv`/`close`/`set*`/`shutdownWrite`/`localAddr`/`peerAddr`）、`TcpListener`（`bindAndListen*`/`bindAddr`/`acceptFd`/`localAddr`/`rawFd`/`setNonBlocking`/`close`）、`UdpSocket`（`bind`/`bindV6`/`bindAddr`/`sendTo*`/`recvFrom*`/`localAddr`/`rawFd`/`setRecvTimeout`/`setNonBlocking`/`close`）；
  - 二层原语与无状态地址类型：`MacAddr`/`EthHeader`/`parseMac`/`encodeEthHeader`/`decodeEthHeader`/`ifaceIndex`/`ifaceMacAddr`/`L2Socket`，以及 `Ipv4Addr`/`Ipv6Addr`/`IpAddr`/`Ipv4Cidr`/`Ipv6Cidr`/`SocketAddr` 纯值类型与解析/格式化函数。
- **平台实现**：Windows x64 基于 `std/sys/ffi` 动态加载 `ws2_32.dll`（`WSAPoll`/`ioctlsocket`），Linux x64 / ARM64 静态 ELF64 直接通过 `std/sys/os::linux_syscall6` 调用内核 syscall（无需动态链接器；ARM64 使用 `asm-generic` 系统调用号及 `ppoll`），macOS ARM64 基于 `std/sys/ffi` 解析 `libSystem`（`setNonBlocking`/`L2Socket` 显式使用非变参 `__fcntl`/`__ioctl` 绕开 Apple Silicon 变参栈传递差异）。
- **已移除/迁出至 `Zynx-Packages`**：
  - 高层缓冲与便利封装（`TcpStream.{sendAllRaw,sendAll,sendAllTimeout,recvSome,recvExact,readLine,localPort}`、`TcpListener.{bind,bindWithBacklog,acceptStream,localPort}`、`UdpSocket.{bindStr,localPort}`、`tcpConnectSocketAddr`、`tcpConnectAddr`）已从 `std/net/net` 移除，统一由 `zx-net`（`NetStream`/`NetListener`/`NetUdp`/`Endpoint`）提供；
  - `HttpRequestLine`/`parseHttpRequestLine` 已迁出至 `zx-http`；DNS 客户端由 `zx-dns` 提供。

## 平台能力矩阵

| 能力 | Windows x64 | Linux x64 / ARM64 | macOS ARM64 | 备注 |
| --- | :---: | :---: | :---: | --- |
| console I/O / 格式化 | 是 | 是 | 是 | 原生写系统调用 |
| 常规文件 I/O | 是 | 是 | 是 | UTF-8 路径 |
| 内存分配/复制 | 是 | 是 | 是 | 内容未指定 |
| 参数/环境变量 | 是 | 是 | 是 | `env_get` 所有权见上 |
| 子进程 | 是 | 是 | 是 | shell 语义不同 |
| 网络（C/S、TCP/UDP 与二层） | 部分（TCP/UDP/poll/超时/非阻塞；无内置原始 L2） | 是（`AF_INET` + `AF_PACKET`） | 是（`libSystem` + BPF） | 仅基础 C/S、TCP/UDP 与二层，无 DNS/HTTP 扩张；Linux/macOS L2 需相应权限 |
| 动态库 / C ABI 跳板（`std/sys/ffi`） | 是（`LoadLibraryW` + `GetLastError()`） | 部分（静态 ELF64 不可动态加载；`dl_error()` 返回原因） | 是（`libSystem` + `dlerror()`） | `openLibResult`/`loadSymResult` 通过内置互斥锁串行化并返回堆所有权错误串（线程安全）；低层 `dl_error()` 保留但非线程安全 |
| OS 硬件熵源（`std/math/entropy` / `std/math/rand::deviceRandom*`） | 是 | 是 | 是 | Windows `bcrypt.dll` `BCryptGenRandom` / Linux `SYS_getrandom(318)`（`ENOSYS`/`EPERM` 回退 `/dev/urandom`） / macOS `libSystem` `arc4random_buf` |
| 目录遍历/创建 | 是 | 是 | 是 | 不跟随符号链接；`DirEntries` 需显式释放 |
| 线程/并发/原子 | 是 | 是 | 是 | 原生 OS 线程（`pthread` / `clone`+`futex` / `CreateThread`）与原子指令（`std/sync/thread` / `std/sync/sync` / `std/sync/async`） |

### `std/sys/ffi` `dl_open` / `dl_error` 三平台能力矩阵

| 平台 | `dl_open` / `dl_sym` 可用性 | 失败/不可用原因通道 | 替代方案 |
| --- | :---: | --- | --- |
| Windows x64 | 是 | `GetLastError()` → `"LoadLibraryW failed (win32 error <code>)"` / `"GetProcAddress failed (win32 error <code>)"` | `openLibResult` / `loadSymResult` |
| macOS ARM64 | 是 | `libSystem` `_dlerror()` 副本 | `openLibResult` / `loadSymResult` |
| Linux x64 / ARM64（静态 ELF64） | 否 | 固定原因 `"dynamic loading is unavailable in static Linux ELF64 binaries (use in-process ffi_call6 or linux_syscall6)"` | 进程内函数指针 `ffi_call6`、`std/sys/os::linux_syscall6` |

- `openLibResult` / `loadSymResult` 通过 `std/sys/ffi` 内置互斥锁串行化调用并返回堆所有权 `Err(str)`（非空须 `str_free`），**线程安全**。旧包装 `lastDlError()` 已移除；低层原语 `dl_error()` 仍保留供 `openLibResult`/`loadSymResult` 内部加锁读取（直接调用非线程安全）。
- `ffi_call_abi(*u8 fnPtr, *int args, *u8 kinds, int count) => int` 与 `ffi_call_abi_f64(...) => float`（及驼峰包装 `ffiCallAbi`、`ffiCallAbiF64`、`ffiCallInts`）：支持最多 16 个混合整数/指针与 IEEE-754 `f64` 参数（`kinds == null` 表示全整数，`kinds[i] != 0` 表示 `f64` 位模式），按目标平台 C ABI（Win64 位置槽 `0..3` + `[rsp+32..]`、SysV 分离池 + `AL = fpCount`、AAPCS64 `X0..X7`/`D0..D7` 兼容 4×`f64` HFA）调用外部函数指针；参数越界或 `fnPtr == null` 时安全返回 `0`。

### `std/` 裸 `null` 返回审计表（v0.6.0，非破坏性策略）

底层裸指针原语保持签名不变（避免破坏 `compiler_zx/` 自举依赖与 C ABI 零开销），在文档注释中明示保留原因并提供高层安全包装：

| 模块 | 接口 | 处置 | 保留原因 / 安全替代 |
| --- | --- | --- | --- |
| `std/sys/ffi` | `dl_open`、`dl_sym`、`openLib`、`loadSym` | 保留 + 新增包装 | 低层系统库加载原语；新代码优先 `openLibResult` / `loadSymResult` |
| `std/core/rc` | `Rc::get`、`Arc::get` | 保留 + 新增包装 | 零开销裸指针原语；安全访问优先 `Rc::tryGet` / `Arc::tryGet`（`Option<*T>`） |
| `std/core/mem` | `alloc`、`realloc_bytes`、`allocArray`、`allocZeroed`、`reallocArray`、`allocBytesAligned` | 保留 + 标注 | `compiler_zx/` 与 `std/` 依赖的底层分配原语；`null` 表示长度 `<= 0` 或 OOM |
| `std/core/arena` | `Arena::allocBytes`、`arenaAlloc`、`arenaAllocZeroed` | 保留 + 标注 | 对应 `std/core/mem` 的 bump 分配原语；`null` 表示 `arena == null` 或长度 `<= 0` |

## 使用建议

- 读取文件优先使用 `try_read_file`，并只在其返回 `true` 时 `str_free`。
- 循环读取文件/行时及时 `str_free`，避免长生命周期进程持续增长。
- 不要对借用字符串释放；需要长期保存 `arg_get`/`env_get` 的结果时，使用 `std/text/string::strDup` 复制为堆所有权字符串并在用完后 `str_free`。
- 依赖平台能力前先查上面的矩阵；需要精确错误分类时，先扩展运行时原语，不要在标准库层猜测。

## 其余标准库模块

以下模块与上面的 `console`/`fs`/`dir`/`mem`/`os`/`process`/`time`/`io`/`net` 并列，均通过 `import "std/<分类>/<名称>";` 导入（旧扁平路径兼容并发出 `W0108` 弃用警告）。

| 模块 | 主要类型与函数 | 契约说明 |
| --- | --- | --- |
| `std/sync/sync` | `sleep_ms`、`AtomicInt`（`atomic_new`/`atomic_load`/`atomic_fetch_add`/`atomic_compare_exchange`）、`Mutex`（`mutex_new`/`mutex_lock`/`mutex_unlock`）、RAII `Lock` 守卫、`WaitGroup`（`wg_new`/`wg_add`/`wg_done`/`wg_wait`） | 基于原生原子指令（x64 `lock xadd`/`lock cmpxchg`、ARM64 `ldaxr`/`stlxr`）；`Mutex`/`WaitGroup` 本身是自旋等待原语，自动解锁需配合 `Lock` RAII 守卫 |
| `std/sync/thread` | `Thread`、`spawn_thread(entry, arg)`、`join_thread(t)` | 原生 OS 线程（macOS `pthread`、Linux `clone`+`futex`、Win64 `CreateThread`） |
| `std/sync/async` | `Poll<T>`、`Waker`/`wakerWake`/`noopWaker`、`YieldOnce`/`yieldOnce`、RAII `Reactor`（封装 `std/sync/poll::Poller`）、泛型 RAII `Channel<T>`（`~Channel()` 析构未读元素）；保留轻量无 OS 轮询的 `Executor` | 支撑上下文 `async fn`/`.await` 状态机降级与单线程事件循环（旧 `IntChannel` 已移除） |
| `std/core/option` | `Option<T>`（`Some(T)` / `None`）、`option_is_some`、`option_is_none`、`option_unwrap_or` | 编译期单态化泛型可选值 |
| `std/core/result` | `Result<T, E>`（`Ok(T)` / `Err(E)`）、`IoError`、`result_is_ok`、`result_is_err`、`result_unwrap_or`、`fs_read_file`、`fs_write_file` | 泛型结果类型，配合 `try` 传播错误并在提前返回时按 LIFO 执行 `defer` 与 RAII 析构（旧 `OptionInt`/`ResultInt`/`ResultStr` 已移除） |
| `std/collections/vec` | 泛型 RAII `Vec<T>`（`push` / `pop` / `get` / `set` / `len` / `is_empty` / `clear` / `asSlice`） | 单态化动态数组；`pop`/`get` 返回 `Option<T>`，`asSlice()` 返回借用切片视图，`~Vec()`、`clear()`、`set()` 覆盖均通过 `dropInPlace<T>` 析构元素 |
| `std/text/string` | `str_starts_with`/`str_ends_with`/`str_contains`/`str_trim`，Phase 2 新增 `indexOf`/`strDup`/`split`/`join`/`replace`/`parseInt`/`parseFloat`/`formatFloat`，`v0.6.1+` 新增 `cmpStr`，RAII `String` 与 `StringBuilder` | `strDup`/`join`/`replace`/`formatFloat` 返回堆所有权 `str` 须 `str_free`；`split(s, sep, &out)` 写入借用切片至 `Vec<str>` 无需释放元素；`parseInt` 精确检测 `i64` 溢出；`cmpStr` 为无符号字节字典序 |
| `std/collections/sort` | `cmpInt`/`cmpU8`/`cmpFloat`（IEEE-754 全序 `NaN` 排末）、`cmp*Ptr`、`sort<T>`/`isSorted<T>`（`where T: Ord`，原生 `str` `< <= > >=` 已在 x64/ARM64 支持）、`sortBy`/`sortRaw`（Introsort）、`stableSortBy`/`stableSortRaw`（MergeSort + OOM 原地稳定旋转回退）、`reverse`/`isSortedBy`/`lowerBoundBy`/`upperBoundBy`/`binarySearchBy`（`Result<int, int>`）、标量快捷函数 | 全部泛型交换/移动通过 `std/core/mem::swapRaw<T>` 原始字节操作完成，零析构触发，安全兼容 move-only RAII 类型（`String`/`Vec<T>`/`~Class()`）；`std/math/rand::shuffleRaw` 已同步改为 `swapRaw<T>` |
| `std/sys/sys` | `setEnv`/`unsetEnv`/`listEnv`、`pid`/`ppid`/`cpuCount`/`pageSize`/`hostname`/`username`/`homeDir`/`tempDir`/`currentExePath`/`isTty` | 与 `std/sys/os` 解耦以兼容旧 `stage0`；Windows 使用 `kernel32.dll` + 缓存失效，macOS 使用 `libSystem`（`setenv`/`unsetenv`/`_NSGetEnviron`），Linux 静态 ELF64 通过自旋锁保护的 CoW 堆 `xrt_envp_off` 表实现 `env_get()` 与子进程**均即时可见**；字符串返回值（除 `env_get` 外）均为堆所有权须 `str_free` |
| `std/net/net` | 基础 C/S、TCP/UDP 与二层原语 + **IPv4/IPv6/`IpAddr`/CIDR/`SocketAddr`/MAC 工具**（`parseIpv6`/`formatIpv6` RFC 5952、`ipv6ToIpv4Mapped`、`parseIp`/`formatIp`、`parseIpv4Cidr`/`parseIpv6Cidr`/`Contains`/`Network`/`Broadcast`、`parseSocketAddr`/`formatSocketAddr`、`formatMac`/`macOui`/分类谓词） | 仅限基础传输、二层与地址工具，不做 DNS/HTTP 扩张（`HttpRequestLine` 已迁至 `zx-http`） |
| `std/time/time` + `std/time/tzdata` | 原有单调/墙钟/UTC 格式化 + `Duration`、`isLeapYear`/`daysInMonth`/`dateTimeToUnixSec`/`dayOfWeek`/`isoWeekday`/`dayOfYear`/`addMonths`（月末钳制）、`TimeZone`/`ZonedDateTime`/`parseTzOffset`/`formatTzOffset`、`loadZoneInfoFile`（TZif v1/v2/v3）、`loadTimeZone`/`localTimeZone`/`utcToZoned`/`zonedToUtc`（`GAP_EARLIER`/`GAP_LATER`/`GAP_ERROR`）/`convertZone`、**ISO token** 格式化与解析（`YYYY`/`MM`/`DD`/`HH`/`mm`/`ss`/`SSS`/`SSSSSSSSS`/`Z`/`XXX`/`XX`/`E`/`EEE`/`'...'`）及 `parseRfc3339` | `std/time/tzdata.zx` 为人工维护的纯 Zynx 现代 IANA 规则与别名表（57 个常用时区 + `Etc/GMT±N`）；POSIX 优先读取 `/usr/share/zoneinfo/` TZif 以获取完整历史跳变；`timeZoneFree` 释放 TZif 表（固定/内置规则零堆分配，安全空操作） |
| `std/text/regex` | `compileRegex`/`compileRegexWithFlags`（`REGEX_ICASE`/`REGEX_MULTILINE`/`REGEX_DOTALL`）、`regexIsMatch`/`regexFind`/`regexFindCaptures`/`regexFindAll`/`regexReplaceFirst`/`regexReplaceAll`（`$0..$9`/`$$`）/`regexSplit`/`escapeRegex`、`regexFree`/`regexMatchFree` | 纯 Zynx Thompson NFA / Pike VM，最坏线性时间 `O(len(text) * len(prog))`（免疫 ReDoS）；不支持反向引用 `\1` 与环视 |
| `std/text/charset` + `std/text/charset_tables` | `utf8Validate`/`utf8DecodeAt`/`utf8AppendCp`/`utf8CodepointLen`/`detectBom`、`parseCharsetName`、`decodeToUtf8`/`encodeFromUtf8`/`transcode`（`POLICY_STRICT`/`POLICY_REPLACE`）；已准确内置 `UTF-8`/`ASCII`/`UTF-16LE/BE`（代理对）/`UTF-32LE/BE`/`ISO-8859-1/5/9/15`/`Windows-1251/1252` 与 `GB18030` 4 字节算法区 | `std/text/charset_tables.zx` 为人工维护表（单字节映射已与 Python `codecs` 逐字节核对 0 误差）；`GB2312`/`GBK`/`Big5`/`Shift-JIS`/`EUC-JP`/`EUC-KR` 的 2 字节 BMP 映射预留 `csDbcsLookup*` 人工扩展钩子（不填充未核验码点） |
| `std/text/i18n` + `std/text/i18n_data` | BCP 47 `Locale`/`parseLocale`/`formatLocale`/`localeFallbackChain`/`systemLocale`、RAII `MessageCatalog`、`formatMessage`（`{name}`/`{{`/`}}`）、CLDR `pluralCategory`/`selectPlural`/`selectPluralFull`、`formatIntLocalized`/`formatNumber`/`formatPercent`/`formatCurrency`/`formatLocalizedDate`/`formatLocalizedTime` | `std/text/i18n_data.zx` 人工内置 41 套常用地区档案（复用 `std/time/time` ISO token 模板）；堆所有权返回 `str` 须 `str_free`，`Locale` 通过 `localeFree` 释放 |
| `std/collections/collections` | 泛型 RAII `Deque<T>`、`RingBuf<T>`、`BitSet`、`HashMap<K, V>`（附 `hashInt`/`eqInt`/`hashStr`/`eqStr`） | 离开作用域、`clear()`、`HashMap::remove()` 与值覆盖时通过 `dropInPlace<T>` 析构元素（旧 `IntList`/`StrIntMap` 已移除） |
| `std/io/path` | `path_is_abs`、`path_basename`、`path_dirname`、`path_ext`、`path_join` | `path_join` 返回堆分配字符串，需 `str_free` |
| `std/text/json` | `JsonBuf`、`jb_new`/`jb_as_str`/`jb_free`、`json_find_raw`、`json_get_str`、`json_get_int` | **冻结不再扩张**（完整值树解析移至 `zx-json`）；`json_get_str` 返回 `(true, s)` 时 `s` 为堆分配解码字符串，需 `str_free`；`(false, "")` 无需释放 |
| `std/diag/prof` | `prof_reset`、`prof_begin`、`prof_end`、`prof_flush` | 记录 `ZPROF1` 追踪文件，供独立工具 `zxprof` 消费 |
| `std/diag/dbg` | `dbg_validate_range`、`dbg_read_checked`、`dbg_write_checked`、`dbg_launch_child` | 仅由 `tools/zxdb` 导入的隔离调试原语，不进入普通用户产物 |
| `std/core/arena` | RAII `Arena`（`allocBytes`、`registerDrop`、`reset`、`bytesUsed`）、`arenaAlloc<T>`、`arenaAllocZeroed<T>` | 分块 bump 分配器，离开作用域整块释放；可选 `registerDrop` 在 `reset()`/`~Arena()` 按 LIFO 调用析构回调；返回指针不得传入 `free` 或在 `reset()` 后访问 |
| `std/core/rc` | `Rc<T>` / `Weak<T>` / `Arc<T>` / `ArcWeak<T>`、`RcBox<T>` / `ArcBox<T>`、`rcNewBox<T>`、`arcNewBox<T>`、`Rc::tryGet`/`Arc::tryGet` | 库级引用计数智能指针；强引用归零时调用 `dropInPlace<T>` 递归析构 `T`；支持 `downgrade()` / `Weak::upgradeBox()` / `ArcWeak::upgradeBox()`（CAS 无锁升级）；不含环检测 |
| `std/math/math` | `INT_MIN`/`INT_MAX`、`PI`/`E`、基础标量运算、`checkedAdd`/`checkedSub`/`checkedMul`/`checkedDiv`/`checkedRem`/`checkedNeg`/`checkedAbs`、`divCeil`/`checkedDivCeil`/`divFloor`/`checkedDivFloor`、`isnan`/`isinf`/`floor`/`ceil`/`round`/`fmod`/`exp`/`log`/`log2`/`pow`/`sin`/`cos`/`tan`/`atan`/`atan2`（`Complex`/`Matrix` 已迁出至 `Zynx-Packages/packages/zx-matrix`） | 纯 Zynx 溢出安全整数原语（`Option<int>`）与 IEEE-754 双精度 FDLIBM 内核；实测最坏 ULP 误差见下方精度表 |
| `std/core/scope` | `let(value, transform)`、`also(value, action)`、`run(block)` | Kotlin 风格作用域辅助函数（`let` 不是 Zynx 关键字；`apply`/`with` 后置） |
| `std/sys/ffi` | `C_INT_SIZE`/`C_SIZE_T_BYTES`/`C_CHAR_SIZE`、`dl_open`/`dl_sym`/`dl_close`/`dl_error`/`ffi_call6`/`ffi_call_abi`/`ffi_call_abi_f64`、`openLib`/`loadSym`/`closeLib`/`openLibResult`/`loadSymResult`/`ffiCall0..5`/`ffiCallAbi`/`ffiCallAbiF64`/`ffiCallInts` | Windows x64 (`kernel32.dll` + `GetLastError`) 与 macOS ARM64 (`libSystem` + `dlerror`) 动态加载及 C ABI 跳板；Linux 静态 ELF64 `dl_open` 返回 `null`；`openLibResult`/`loadSymResult` 加锁并返回堆所有权 `Err(str)`（线程安全，非空须 `str_free`）；旧 `lastDlError()` 已移除 |
| `std/sync/poll` | RAII `Poller`（`isValid`/`backendName`/`add`/`modify`/`remove`/`post`/`wait`/`close`）、`PollEvent`、`POLL_READ`/`POLL_WRITE`/`POLL_ERROR`/`POLL_HUP` | v0.6 原型事件多路复用：Linux x64 / ARM64 `epoll`（直连 `linux_syscall6`；ARM64 使用 `epoll_pwait` 与 16B `epoll_event`）、Windows x64 `IOCP`（`kernel32.dll`）、macOS ARM64 `kqueue`（`libSystem`）；已封装进 `std/sync/async::Reactor`（轻量协作式 `Executor` 仍保持无 OS 轮询） |
| `std/net/net` | 见上表与 `std/net/net` 专节（基础 C/S、TCP/UDP、二层与 IPv4/IPv6/CIDR/SocketAddr/MAC 工具） | 不做 DNS 或 HTTP 扩张（`HttpRequestLine` 已迁至 `zx-http`） |
| `std/math/entropy` | `EntropyError`、`entropyBackendName`、`entropyBytesRaw`/`entropyBytes`/`entropyBytesOrPanic`/`entropyU64`、`zeroSensitiveRaw` | 从原 `std/crypto` 抽离的最小跨平台 OS 硬件熵源与清零原语，无弱 PRNG 回退，供 `std/math/rand` 与 `zx-crypto` 共用 |
| `std/crypto` | **已迁出至 `Zynx-Packages/packages/zx-crypto`**（不再位于 `std/`）；OS CSPRNG 与清零由 `std/math/entropy` 提供 | 仍为纯 Zynx Tier 1（未经独立第三方安全审计） |
| `std/math/rand` | `RandError`（`SeedFailed(EntropyError)`）、`SplitMix64`、`Rng`（`Xoshiro256**`）、`shuffleSlice`/`shuffleRaw`/`choose`、`deviceRandom*`、全局惰性 OS 播种便利函数 | **已与 `std/crypto` 解耦**（改为直接依赖 `std/math/entropy`）；`Rng`/`SplitMix64` **非密码学安全**，仅 `deviceRandom*` 直通 OS 硬件熵池 |

### `std/math/math` 实测精度表（macOS ARM64 对照 C `libm`）

| 函数 | 实测最大 ULP 误差 | 测试域与备注 |
| --- | :---: | --- |
| `isnan` / `isinf` / `floor` / `ceil` / `round` / `fmod` | `0` | 含 `NaN`/`±Inf`/`±0.0`/次正规数/`|x| >= 2^52` 特殊值 |
| `exp` / `log` / `log2` / `atan` / `atan2` | `<= 1` | 有限正规数与次正规数（`exp` 上溢 `+Inf`、下溢 `+0.0`；`log2(2^n)` 精确 `0 ULP`） |
| `sin` / `cos` | `<= 1` | `|x| <= 1e6`（3 段 `pi/2` Cody-Waite 归约） |
| `tan` | `<= 3` | `|x| <= 1e6`（远离 `pi/2` 奇数倍） |
| `pow` | `<= 13` | `|y| <= 1048576` 的整数幂走快速平方；一般正底数走 `exp(y * log(x))`（误差随 `|y * log(x)|` 增长） |

### `std/sys/os` 补充说明

`std/sys/os.zx` 统一承载唯一一份 `@extern("native") fn linux_syscall6(...)` 声明，避免多模块同时导入时触发重载歧义（`E0206`）。

| `std/sys/wasm_rt` | `wasmMemoryBytes`、`wasmMemoryGrowPages`、`isWasmTarget`、`wasmRuntimeKind` | WASM 线性内存内建指令封装；非 WASM 目标安全返回 `0` / `-1` / `false` / `"native"` |

### WASM 与 32 位平台能力矩阵

| 模块/原语 | 64 位原生 | `wasm32-browser` | `wasm32-wasi` | 32 位原生 |
| --- | :---: | :---: | :---: | :---: |
| `std/core/*`、`std/collections/*`、`std/text/*`、`std/math/math` | 支持 | 支持 | 支持 | 支持 |
| `std/io/console`（`print`/`eprint`/`read_byte`） | 支持 | 支持（宿主回调） | 支持（`fd_write`/`fd_read`） | 支持 |
| `std/io/fs`、`std/io/dir` | 支持 | 支持（内存虚拟文件系统） | 规划补齐 WASI FS 封装 | 支持 |
| `std/sys/os`（`os_id`/`arch_id`/`exit_proc`/`arg_*`/`env_get`） | 支持 | 支持 | 支持（`env_get` 待补全遍历） | 支持 |
| `std/sys/process`（`run_cmd`/`run_cmd_capture_raw`） | 支持 | 可达时报 `E0401` | 可达时报 `E0401` | 支持 |
| `std/sync/thread`（`thread_spawn`/`thread_join`） | 支持 | 可达时报 `E0401` | 可达时报 `E0401` | 支持 |
| `std/sys/ffi`（`dl_*`/`ffi_call*`）、`linux_syscall6` | Windows/macOS（Linux 静态返回 `null`） | 可达时报 `E0401` | 可达时报 `E0401` | 规划中 |
| `std/sys/wasm_rt` | 空实现 | 支持 | 支持 | 空实现 |

### 体积预算说明

当前 `std/` 分为 10 个分类目录（`core`/`collections`/`text`/`io`/`sys`/`net`/`sync`/`time`/`math`/`diag`），合计 38 个模块（不含 11 个 `.zm` 清单）；标准库体积预算为 **50,000 行**。旧扁平路径通过 `compiler_zx/module.zx` 的只读别名表兼容（仅对非 `std/` 用户源码发出 `W0108` 弃用警告，`std/` 内部豁免），且不引入离线代码生成脚本，`std/time/tzdata.zx`、`std/text/charset_tables.zx`、`std/text/i18n_data.zx` 均为人工可直接审阅维护的纯 Zynx 数据模块。

### Phase A 新增 L2 封装与 `camelCase` API

- `std/core/mem`：`zeroBytes`、`allocArray<T>`、`allocZeroed<T>`、`reallocArray<T>`、`allocBytesAligned`/`freeAligned`、`sliceFromParts<T>`、`swapRaw<T>`、`moveElemRaw<T>`（保留全部 L0/L1 `snake_case` 原语）。
- `std/text/string`：RAII 拥有型 `String`（`adoptOwned`、`append`、`appendByte`、`appendInt`、`clear`、`len`、`isEmpty`、`view`）。
- `std/io/io`：`readTextInto(path, &out)`、`writeText(path, content)`、`appendText(path, content)`，返回 `Result<int, IoError>` 并由 `String` 自动管理释放。
- `std/sys/process`：RAII `ProcessOutput`（`exitCode`/`stdout`/`stderr`）与 `runProcessInto(cmd, &out)`。
- `std/sync/sync`：`ORDER_RELAXED`/`ORDER_ACQUIRE`/`ORDER_RELEASE`/`ORDER_SEQ_CST`、`atomicNew`/`atomicLoad`/`atomicStore`（无锁 CAS 循环）/`atomicFetchAdd`/`atomicCompareExchange`、RAII `Lock` 守卫。
- `std/core/option`：`isSome`/`isNone`/`unwrapOr`。
- `std/sys/os`：`panicCode(code, msg)`（打印 `error[CODE]: msg` 到 stderr 并以 `1` 退出，配合 `EUXXX` 约定）。
- `std/collections/collections`：泛型 RAII `Deque<T>`、`RingBuf<T>`、`BitSet`、`HashMap<K, V>`（附 `hashInt`/`eqInt`/`hashStr`/`eqStr`）；旧 `IntList`/`StrIntMap` 已在 v0.6.0 移除。

- `std/net/net` 已在上面独立列出；旧 `@extern("c") socket` 草案已废弃，统一使用基于 `std/sys/ffi` 的实现。

> 标准库是外置源码，查找顺序由 [module-loader.md](./module-loader.md) 唯一规定；运行时安全陷阱与 panic 的退出码区别见 [runtime-semantics.md](./runtime-semantics.md)。
