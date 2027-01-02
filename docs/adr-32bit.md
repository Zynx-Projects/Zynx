# 架构决策记录 004：32 位数据模型与纯 32 位宿主支持

- **状态**：已接受（已实现；`windows-x86` 已在 WOW64 实机通过自举不动点与全套工具链验证，`linux-x86` 已在 Debian 13 `x86_64` `CONFIG_IA32_EMULATION=y` 实机通过自举不动点与 `zxtest --opt --binfmt-verify` 214/0 全绿，`linux-arm`/`windows-arm` 完成产物结构与 DWARF 校验，待原生 32 位宿主/QEMU 实机运行）
- **日期**：2026-12-30
- **适用范围**：`compiler_zx/core.zx`、`compiler_zx/native/layout.zx`、`compiler_zx/native/{x86_asm,codegen_x86,runtime_x86,runtime_linux_x86,runtime_windows_x86}.zx`、`compiler_zx/native/{arm32_asm,codegen_arm32,runtime_arm32,runtime_linux_arm}.zx`、`compiler_zx/native/{thumb2_asm,codegen_thumb2,runtime_windows_arm}.zx`、`binfmt.zx`、`dwarf.zx`、`lib/zynx_binfmt/`、`std/`、`tools/zxdb/`

## 1. 背景与目标

本决策的目标不仅是让编译器交叉生成 32 位用户程序，更是让 **Zynx 编译器与整套工具链（`zynxc`、`zxtest`、`zxfmt`、`zxdoc`、`zxdb`、`zxprof`、`zxpkg`）能够在纯 32 位操作系统上原生运行并完成三阶段自举**。

同时，该 32 位数据模型与 [adr-wasm.md](./adr-wasm.md) 中的 `wasm32` 目标共用同一套布局参数化机制。

## 2. 新目标与 CPU 基线

| 目标名 | 别名 | 常量 | 格式 | `os_id()` | `arch_id()` | CPU 基线 |
| --- | --- | --- | --- | --- | --- | --- |
| `linux-x86` | `linux-i386`、`i686-linux` | `XTARGET_LINUX_X86 = 7` | 静态 ELF32（`EM_386`） | `OS_LINUX = 1` | `ARCH_X86 = 3` | i686 + SSE2（浮点不用 x87） |
| `windows-x86` | `win32`、`i686-windows` | `XTARGET_WINDOWS_X86 = 8` | PE32（`0x14C`） | `OS_WINDOWS = 2` | `ARCH_X86 = 3` | i686 + SSE2，启用 `LARGE_ADDRESS_AWARE` 与 ASLR `.reloc` |
| `linux-arm` | `linux-arm32`、`armv7-linux` | `XTARGET_LINUX_ARM = 9` | 静态 ELF32（`EM_ARM`） | `OS_LINUX = 1` | `ARCH_ARM = 4` | ARMv7-A（ARM 模式）、EABI5 硬浮点（VFPv3-D16） |
| `windows-arm` | `win-arm32` | `XTARGET_WINDOWS_ARM = 10` | PE32（`0x1C4`） | `OS_WINDOWS = 2` | `ARCH_ARM = 4` | ARMv7 Thumb-2、VFPv3-D16 |

不计划支持 32 位 macOS（系统已停止支持）。

## 3. 32 位数据模型（`g_ptr_size = 4`）

`compiler_zx/native/layout.zx` 通过全局 `g_ptr_size`（`4` 或 `8`）参数化布局；所有 64 位目标保持 `g_ptr_size = 8`，产物字节布局零变化。

| 类型 | 64 位（`g_ptr_size = 8`） | 32 位（`g_ptr_size = 4`） |
| --- | --- | --- |
| `int`、`i64`、`u64`、`float`、`f64` | 8 / 对齐 8 | **保持 8 / 对齐 8**（语义不变） |
| `i8`、`u8`、`bool` / `i16`、`u16` / `i32`、`u32`、`f32` | 1 / 2 / 4 | 不变 |
| `*T`、裸 `fn` | 8 / 8 | **4 / 4** |
| `str` | 16（`ptr@0`、`len@8`） | **16**（`ptr@0`、`len@8`，中间 4 字节填充） |
| `[]T` | 24（`ptr@0`、`len@8`、`cap@16`） | **24**（`ptr@0`、`len@8`、`cap@16`，偏移不变） |
| `any` | 24 | **24** |
| `Fn`（捕获闭包） | 16（`fn@0`、`env@8`） | **8**（`fn@0`、`env@4`） |
| `interface` | 16 | **8** |
| `class` 对象头 `__vptr` | 8（偏移 0..8） | **4**（偏移 0..4） |
| 闭包环境 | `{ rc@0, drop_fn@8, 捕获… }` | `{ rc@0, drop_fn@8, 捕获… }`（`drop_fn` 占 4B，捕获从偏移 16 起，保持一致） |

保持 `str`、`[]T`、`any` 字节尺寸与字段偏移不变，确保 `std/core/mem.zx` 中的 `RawSliceParts` 等结构与切片内存布局在 32/64 位上完全一致。指针与整数转换：`ptr as int` 零扩展至 64 位，`int as *T` 截断低 32 位。

## 4. 调用约定与 64 位运算

### 4.1 x86（`linux-x86` 与 `windows-x86`）

- 内部调用约定：栈传参（cdecl 风格），标量按槽传递（64 位 `int` 与 `double` 占 8 字节，指针与 32 位标量占 4 字节，槽位对齐到 4 字节）；返回值 `EDX:EAX`（64 位）、`EAX`（32 位/指针）、`XMM0`（`f32`/`f64`）；聚合体通过隐藏 `sret` 首参指针返回并在 `EAX` 返回该指针。
- 64 位 `int` 运算：加/减/按位/比较/常量移位内联生成 `add`/`adc`、`sub`/`sbb` 等指令序列；64 位乘/除/取余/变量移位调用 `runtime_x86.zx` 中的确定性辅助例程。
- `@extern("c")` 边界：调用前保存 `ESP`，调用后直接恢复，使同一调用序列兼容 `cdecl` 与 Win32 `stdcall`。
- `linux-x86` 系统调用：通过 `int 0x80`；优先使用 `mmap2`、`_llseek`、`getdents64`、`clock_gettime64`（规避 2038 溢出）；网络直接使用 i386 独立 `socket` 系列系统调用（`359`–`371`）；线程使用 `clone`（`0x250F00`）与 `futex`（`240`）等待回收，共享分配器 slab 由自旋锁保护。
- `windows-x86`：PE32 格式，复用 `kernel32.dll` 导入表并生成 `HIGHLOW`（type 3）`.reloc` 重定位项，启用 `LARGE_ADDRESS_AWARE`。

### 4.2 ARM32（`linux-arm`）与 Thumb-2（`windows-arm`）

- AAPCS 硬浮点：`R0`–`R3` 传递通用/指针参数（64 位整数占偶奇寄存器对），`S0`–`S15` / `D0`–`D7` 传递浮点参数，栈保持 8 字节对齐。
- 64 位算术：`adds`/`adc`、`subs`/`sbc`、`umull`；除法/取余走 `runtime_arm32.zx` 辅助例程（不假定 ARMv7-A 均带 `udiv`）。
- `linux-arm` 系统调用：`svc #0`，`R7` 存放系统调用号，网络使用独立 `socket` 系列系统调用号。
- `windows-arm`：PE32 机器码 `0x1C4`，ARM Thumb-2 指令编码与重定位（`IMAGE_REL_BASED_THUMB_MOV32`）。

## 5. 32 位洁净审计要点

所有代码在 32 位目标上必须满足：

1. 不得把指针数组当 `*int` 按 8 字节步长读写（应使用 `sizeof(*T)` 或 `*ptr` 类型）。
2. 不得使用 `if arch_id() == ARCH_ARM64 { ... } else { /* x64 */ }` 的隐式回退，必须显式覆盖 `ARCH_X64`、`ARCH_ARM64`、`ARCH_X86`、`ARCH_ARM`、`ARCH_WASM32`。
3. Linux `envp`/`argv` 元素宽度、32 位 `timespec`/`stat`/`dirent`/`sockaddr` 必须按目标指针宽度与 ABI 分别处理。
4. 实测当前 64 位 `zynxc` 自编 `compiler_zx/main.zx` 峰值工作集约 `125 MiB`，远低于 32 位 2–3 GiB 地址空间上限；各目标基线记录在 [performance.md](./performance.md)。

## 6. 32 位宿主自举与锚点策略（锚定 `v0.7.0`）

- 现有 64 位 `stage0`（`0.2.2`）纪律继续保留，`compiler_zx/` 源码保持对其兼容。
- 32 位宿主锚点规划锚定 **`v0.7.0`** 基线：待 32 位后端在 CI/真实或仿真环境中完成 `zynxc-x64 → zynxc-32bit == zynxc-32bit(stage2)` 逐字节复现验证后，将经验证的 32 位锚点哈希写入 `bootstrap/bootstrap.lock`（绝不写入未验证的占位哈希）。
- `scripts/bootstrap_selfhosted.{sh,ps1}` 识别 `i386`/`i686`/`armv7l` 及 PowerShell 32 位宿主进程架构，自动选用对应 32 位锚点完成 `stage0 → stage1 → stage2 == stage3` 并构建全部 7 个工具。

## 7. 调试与工具链范围

- `dwarf.zx` 支持 4 字节地址的 DWARF v4（ELF32 与 PE32）。
- `lib/zynx_binfmt/` 的读取器与格式校验器覆盖 ELF32（`EM_386`、`EM_ARM`）与 PE32（`0x14C`、`0x1C4`）。
- `tools/zxdb` 完整支持 32 位目标的 `inspect`/`symbols`/`addr2line` 与 `run`（i386/ARM32 `ptrace` 寄存器布局与 Win32 `CONTEXT`）。
- 首版 32 位目标仍对 `--emit=obj`、`--lib=static|dynamic` 与 `--zir` 报 `E0412`，待可执行文件与工具链自举稳定后补齐。
- 32 位内联汇编已落地：`@asm("x86")`（`inline_asm_x86.zx`，`linux-x86`/`windows-x86` 共用，保留 PE32 `HIGHLOW` `.reloc`）与 `@asm("arm")`（`inline_asm_arm32.zx` 对应 `linux-arm` A32，`inline_asm_thumb2.zx` 对应 `windows-arm` Thumb-2 T32 + `THUMB_MOV32` 重定位）。

## 8. 当前验证边界

- **`windows-x86`（PE32 `0x014C`）**：已通过 WOW64 实机验证——三阶段自举不动点 `gen1 == gen2 == gen3`、全部 7 个工具链交叉编译、49 项运行测试、`@asm("x86")` 实跑（`55 / 0 / 0 / x86-asm: OK`）及 `zxdb run --break main` 断点调试通过。
- **`linux-x86`（ELF32 `EM_386`）**：已在 Debian 13 `x86_64`（`CONFIG_IA32_EMULATION=y`）实机通过——三阶段自举不动点（`s1 == s2 == s3 == 3ce13d4f...`）、`clone`/`futex` 多线程运行时与 `r86_alloc` 共享 slab 自旋锁（`009_concurrency_threads_async` 连跑 5/5 稳定通过）、全部 7 个工具运行（`zxfmt`、`zxdoc`、`zxprof`、`zxpkg`、`zxdb run --break sum_list`），以及完整 `zxtest --opt --binfmt-verify` **`214 passed, 0 failed`**（184/184 词法/语法、65/65 正例 `-O0` 与 `-O` 全过、全部负例/诊断/4 项跨目标确定性/文档测试通过；32 位下 `asm/{x64,arm64}` 正例按契约以 `E0251` 拒绝；`dl_*` 在静态 ELF32 下按契约返回不可用错误）。新增 `@asm("x86")` 的 `linux-x86` 交叉产物已通过 `ELF32-x86` 结构校验，待 Linux 宿主实机运行。
- **`linux-arm`（ELF32 `EM_ARM` EABI5 硬浮点）**：已完成全部 7 个工具链生成、`zxtest --verify-binfmt`（`ELF32-arm`）、`@asm("arm")` A32 交叉构建与 `-g` DWARF v4 结构校验；合并远端 `38ca423` 后已补齐 `clone`/`futex` 线程、`run_capture`、`ffi`/`dl`、OOP RTTI、`Result` `main`、`try`/`defer` 与 64 位浮点转换，待 ARMv7 Linux 宿主或 QEMU 实机验证。
- **`windows-arm`（PE32 `0x01C4` Thumb-2）**：已完成全部 7 个工具链生成、`zxtest --verify-binfmt`（`PE32-arm`，含 `IMAGE_REL_BASED_THUMB_MOV32` type 7 重定位与入口 LSB=1 校验）、`@asm("arm")` Thumb-2 T32 交叉构建与 `-g` DWARF-in-PE 结构校验；当前 `runtime_windows_arm.zx` 覆盖启动、控制台 I/O、堆分配与 64 位算术，文件系统/目录/环境/动态库/FFI/线程暂为桩实现，待 ARMv7 Windows 宿主实机验证与补齐。
