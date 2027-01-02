# Agent.md — Zynx 开发手册

> 面向进入本仓库的 AI 编码助手与人类贡献者。**开始工作前请读本文件与相关权威文档**；若文档描述与实现冲突，以代码、测试和对应的权威文档为准：
>
> | 主题 | 权威文档 |
> | --- | --- |
> | 词法、关键字（43 个）、EBNF 与运算符 | [docs/grammar.md](docs/grammar.md) |
> | 模块加载、`.zm` 清单、`std/` 查找路径与 `std_hash` | [docs/module-loader.md](docs/module-loader.md) |
> | 标准库 API、所有权与平台差异 | [docs/stdlib.md](docs/stdlib.md) |
> | 运行时安全语义 | [docs/runtime-semantics.md](docs/runtime-semantics.md) |
> | ABI、对象模型、泛型布局 | [docs/adr-abi-v2.md](docs/adr-abi-v2.md)（当前生效）、[docs/adr-abi-v1.md](docs/adr-abi-v1.md)、[docs/adr-object-model.md](docs/adr-object-model.md)、[docs/adr-generic-types.md](docs/adr-generic-types.md) |
> | 架构、错误码与测试策略 | [docs/design.md](docs/design.md) |
> | 命名规范、原语封装分层与 C 式写法红线 | [docs/style.md](docs/style.md) |
> | 注释规范、`///` 文档结构与 `zxdoc` 规划 | [docs/comments.md](docs/comments.md) |
> | 版本号（SemVer 2.0.0）、五阶段发布与 `Zynx-Seed` 兼容 | [docs/release.md](docs/release.md) |
> | 性能测量记录 | [docs/performance.md](docs/performance.md) |
>
> 最后更新：2027-01-02；当前版本：**Zynx v0.7.2**。

## 1. 项目概览

Zynx 是面向系统底层开发、独立原生工具链与可复现自举构建的静态编译型语言。主仓库是**纯 Zynx 实现**：`compiler_zx/` 中的原生编译器直接产出

- Windows x86-64 的 PE32+ 可执行文件；
- Linux x86-64 与 ARM64 的静态 ELF64 可执行文件；
- macOS Apple Silicon（ARM64）的 Mach-O 可执行文件（内置确定性 SHA-256 ad-hoc 签名）；
- WebAssembly（`wasm32-browser` / `wasm32-wasi`）的 `.wasm` 模块（配套 `web/` 宿主运行时与自托管 `zynxc.wasm`）；
- 32 位原生可执行文件：`windows-x86`（PE32 `0x014C`，已通过 WOW64 实机自举、工具链与 `@asm("x86")` 验证）、`linux-x86`（ELF32 `EM_386`）、`linux-arm`（ELF32 `EM_ARM`，已补充 `clone`/`futex` 线程、`run_capture`、`ffi`/`dl`、OOP RTTI、`Result` `main`、`try`/`defer` 与 64 位浮点转换）、`windows-arm`（PE32 `0x01C4` Thumb-2）（后三者及 `@asm("x86"|"arm")` 交叉产物已完成结构与 DWARF 校验，待原生宿主/QEMU/CI 实机验证）；
- 以及 `.o`/`.obj`、`.a`/`.lib`、`.so`/`.dylib`/`.dll` 与 `.zp` 原生包。

整个过程不调用外部 C 编译器、汇编器、链接器或 `codesign`。

文件后缀：`.zx` 源码；`.zm` 项目/模块清单（`zynx.zm` / `mod.zm` / `std.zm`）；`.zp` 原生包。工具链：`zynxc` 编译器，`zxtest` 测试器，`zxfmt` 格式化器，`zxdoc` 文档提取/检查器，`zxdb` 调试器，`zxprof` 性能分析器，`zxpkg` 打包/缓存工具。

CLI 严格要求源码参数带 `.zx` 或 `.zm` 后缀；不带后缀且不是已知命令的词元按未知命令处理（退出码 `2`）。`lex`/`parse` 只接受 `.zx`。

> 历史说明：原 Rust 种子编译器（`bootstrap_rs/`）、C99 后端（`codegen_c.rs`、`runtime/`）及早期 C99 链路脚本（原 `scripts/bootstrap.{sh,ps1}`，已从主仓库移除）均已归档于 [`Zynx-Seed`](https://github.com/Zynx-Projects/Seed.git)。

## 2. 仓库地图

```text
.
├── Agent.md              # 本手册（AI / 贡献者入口）
├── README.md             # 中文用户文档（主 README）
├── README.en.md          # 英文用户文档（与中文版同步维护）
├── bootstrap/            # stage0 信任锚锁文件与再生说明
├── compiler_zx/          # 纯 Zynx 自举编译器
│   ├── main.zx           # CLI、目标分派、编译流程
│   ├── core.zx           # 字符串/缓冲区等基础工具
│   ├── explain.zx        # 诊断码说明表与默认修正建议（`zynxc explain`）
│   ├── diag.zx           # 诊断输出、源码片段、关联 `note:` 与汇总
│   ├── lexer.zx          # 编译器侧词法封装
│   ├── ast.zx            # Arena AST 定义
│   ├── parser.zx         # 递归下降 + Pratt 解析器
│   ├── sema.zx           # 类型检查、单态化、作用域、泛型、OOP、defer、@asm 目标/符号解析
│   ├── async_lower.zx    # 上下文 async fn / .await 状态机降级
│   ├── opt.zx            # -O1/-O2/-O3 AST 优化管线（对含 ST_ASM 函数整体跳过）
│   ├── zir.zx            # 可选 ZIR 块参数 SSA IR、优化与 LSRA（--zir / --emit=zir）
│   ├── inline_asm_scan.zx # @asm 裸块共享词法扫描与寄存器表（x64/arm64/x86/arm）
│   ├── import_plan.zx    # 三阶段非递归导入规划器与 O(1) 缓存（Scan -> Optimize -> Materialize）
│   ├── module.zx         # .zm 清单、三阶段 import 加载、std/ 内部 W0108 豁免、ZXA1 归档与外部 std/ 加载
│   └── native/           # 布局、x64/ARM64/x86/ARM32/Thumb-2/WASM 代码生成、inline_asm_{x64,arm64,x86,arm32,thumb2}.zx、运行时桩、PE/ELF/Mach-O、对象/库与 ZPX1/ZXD1 等
├── lib/                  # 工具共享纯 Zynx 库：zynx_syntax、zynx_binfmt（含 DWARF 读取与纯 Zynx 格式校验器 verify.zx）、zynx_compress、zynx_pkg
├── std/                  # 外置纯 Zynx 标准库（38 个 .zx 模块、11 个 .zm 清单，按 10 大类组织，见 std/std.zm）
├── tools/                # zxtest / zxfmt / zxdoc / zxdb / zxprof / zxpkg
├── benchmarks/           # matmul_1024.zx / tcp_echo.zx / poll_echo.zx
├── scripts/              # bootstrap_selfhosted.{sh,ps1}、ddc_check.sh 等
├── tests/                # 示例、cases/、asm/（分架构与跨架构拒绝）、invalid/、differential/{positive,invalid}/
└── docs/                 # 文法、设计、标准库契约、运行时语义与 ADR
```

## 3. 构建与验证

日常只需要固定 `bootstrap/stage0/` 信任锚，不需要 Rust 或 C 工具链：

```bash
# 校验 stage0 与 std_hash，执行 stage0 -> zynxc_1 -> zynxc_2 == zynxc_3，
# 再构建并冒烟验证 zxtest/zxfmt/zxdoc/zxdb/zxprof/zxpkg
bash scripts/bootstrap_selfhosted.sh
# Windows:
# pwsh -NoProfile -ExecutionPolicy Bypass -File scripts/bootstrap_selfhosted.ps1
```

产物在 `target/bootstrap-native/`（Windows 为 `.exe`）。脚本会清空编译器阶段的 `PATH`，只有固定点与行为检查全部通过后才发布 canonical 产物；失败不会覆盖上一版。

常用局部验证：

```bash
./target/bootstrap-native/zynxc run tests/hello.zx
./target/bootstrap-native/zynxc build --std-dir std tests/hello.zx -o /tmp/hello
./target/bootstrap-native/zxtest --zynxc ./target/bootstrap-native/zynxc --std-dir std --root .
./target/bootstrap-native/zxtest --zynxc ./target/bootstrap-native/zynxc --std-dir std --root . --fixed-point
./target/bootstrap-native/zxfmt --verify tools/zxfmt/main.zx
./target/bootstrap-native/zxdoc --check-markers std
```

- `zxtest` 当前覆盖词法/语法扫描、正例、负例、差分用例、跨目标确定性、文档代码块编译；加 `--fixed-point` 额外跑三阶段字节不动点。
- `zxtest` 会编译 `README.md` 与 `README.en.md` 中所有 ```` ```zynx ```` 代码块。**新增或修改这些代码块后必须重新运行 `zxtest`。**
- 归档 Rust 种子的 DDC 对照（可选，需要另行检出归档仓库）：

```bash
ZYNX_SEED_DIR=../Zynx-Seed bash scripts/ddc_check.sh
```

`scripts/bootstrap_native.{sh,ps1}` 默认转发到 `bootstrap_selfhosted` 流程；Rust 种子归档后不再作为常规构建入口。

## 4. 编译器结构与关键契约

```text
entry (.zx/.zm)
  └─ module.zx + import_plan.zx：读清单、三阶段非递归导入（Scan -> Optimize -> Materialize，默认保守裁剪 std/*/mod.zm 伞模块子项，--no-import-opt / --import-plan）、合并为单个 Program
       └─ lexer.zx（共享 lib/zynx_syntax/lexer.zx）→ parser.zx → ast.zx
            └─ sema.zx：类型检查、单态化、重载/变参/any、OOP、defer 清理计划
                 └─ async_lower.zx（上下文 async fn / .await -> Future 状态机）
                      └─ opt.zx（仅 -O1/-O2/-O3）→ zir.zx（可选 --zir/--emit=zir）
                           └─ native/*：
                      layout.zx        → 类型大小/对齐/字段偏移（str 16B，slice 24B，any 24B）
                      codegen_x64.zx   → Windows/Linux x86-64 + runtime_x64.zx + runtime_linux_x64.zx + runtime_windows_x64.zx（约 40 个原生原语）
                      codegen_arm64.zx → ARM64 + runtime_arm64.zx / runtime_macos_arm64.zx / runtime_linux_arm64.zx
                      binfmt.zx        → PE32+ / ELF64 封装
                      macho.zx+sha256  → Mach-O 与 ad-hoc 签名
                      obj_writer.zx / linker.zx / dynlib.zx → 对象、静态/动态库、链接
                      dwarf.zx / zp.zx → DWARF v4 与 ZPX1 原生包（含向后兼容非关键 ZXD1 依赖 TLV）
  └─ main.zx：参数解析、目标分派、输出
```

要点：

- 共享词法器在 `lib/zynx_syntax/lexer.zx`，`compiler_zx` 与 `zxfmt` 共用同一份词法/CST 定义。
- AST/类型/符号是全局 arena + 整数索引；Sema 把解析结果写回节点与侧表，不依赖对象图或指针归属。
- 符号/名字查找可用开放寻址索引，但**遍历顺序必须保持数组/注册顺序**；禁止依赖哈希遍历顺序、随机数、进程 id 或绝对路径生成输出。ELF64 与 Mach-O 默认确定性输出；PE32+/COFF 的 `TimeDateStamp` 默认写入当前 Unix 墙钟秒数，需要字节一致的可复现构建时须传 `--reproducible` 将其归零。
- 运行时检查默认开启：切片/字符串越界、除零/取余零、`INT_MIN / -1` 陷阱，失败写 stderr 并以 **101** 退出；`zynxc build --unchecked` 可关闭。`std/sys/os::panic` 是库函数，按 `std/sys/os` 契约以 1 退出——两者不要混淆。
- 优化等级支持 `-O0`（**默认永久关闭**）、`-O1`（单轮折叠+窥孔）、`-O`/`-O2`（`os_id()`/`arch_id()` 目标检查折叠与前置常量传播分支裁剪、2 轮折叠+DCE+可执行产物函数裁剪与未引用 `@export("c")` 裁剪+扩展 LSRA/叶子寄存器提升）、`-O3`（纯标量单表达式叶子内联+不可变局部常量传播+最多 6 轮不动点收敛）；`-g` 自动降级为 `-O0`，库输出默认保留全部 `pub` 符号。PE32+ 全零 `.data` 按 BSS 输出（不占磁盘字节），`xpe_emit`/`xelf_emit` 调用 `xin_gc_rodata()` 回收未引用 `.rodata`。二进制产物格式由纯 Zynx 校验器 `lib/zynx_binfmt/verify.zx` 校验（已接入 `zxtest --opt --binfmt-verify` 与 `bootstrap_selfhosted.{sh,ps1}`；`scripts/verify_binfmt.py` 仅作可选跨语言 CI 对照脚本）；任何涉及 `binfmt.zx`/`dynlib.zx`/`x64_asm.zx`/`arm64_asm.zx` 或寄存器分配的改动合入前均须重跑格式校验。
- `--strict` 禁止隐式变量声明（`E0243`）。CLI 细节、退出码与完整错误码表见 [docs/design.md](docs/design.md)。
- 标准库搜索顺序与 `std_hash` 信任边界**只在** [docs/module-loader.md](docs/module-loader.md) 维护；不要在 README/其它文档重复另一套顺序。
- `compiler_zx/` 不允许循环 import（会报 `E0107`）；模块依赖保持 DAG。

## 5. 语言与诊断约定

- 关键字 43 个（28 个基础 + 15 个 OOP/链接/错误传播），完整清单见 [docs/grammar.md](docs/grammar.md)。
- 诊断格式：`error[E0xxx]: message` 加可选源码位置，无颜色、无时间戳；错误码不得复用。
- 三段制错误码规划（详见 [docs/design.md](docs/design.md)）：
  - `E0XXX`（十进制）：编译器诊断；现有 `E0001`–`E0410` 全部冻结不重编号（新增内联汇编检查码 `E0411`）；
  - `E1XXX`（十进制）：规划用于新增的环境/系统类诊断；
  - `EUXXX`（`EU` + 3 位大写十六进制）：**已实施**，用于用户自定义诊断（编译期 `@error("EUXXX", "message");` / 运行时 `std/sys/os::panicCode`）。
- 现行编译器错误码分区：

| 区间 | 用途 |
| --- | --- |
| `E0001`–`E0005` | 词法 |
| `E0100`–`E0106` | 语法 |
| `E0107`–`E0108` | 模块/清单加载、`.zp` 包 |
| `E0200`–`E0254` | 语义、类型、OOP、`try`、`--strict`、`delete`、`@dep`/`@bind`、`E0248`、`where`、`async`/`await`、`@asm`、移动检查、返回局部地址、逃逸 `this` |
| `E0400`–`E0416` | 原生/WASM/32 位后端、对象读取、链接与内联汇编检查器 |

新增诊断前先查 `docs/design.md` 的完整表，选同区间未占用的码并同步文档与测试。

- 空值铁律：`null` / `[]` 的隐式推断必须报 `E0203`，要求显式类型。
- `defer`：词法作用域、编译期展开、LIFO；禁止在 `if`/`while`/`match` 体内注册（`E0218`）。修改语义前先改文法/运行时文档与测试。
- 结构体字面量在 `if`/`while`/`match` 的 scrutinee 中必须加括号。
- Lambda 捕获检查在 Sema；`fn(...)` 是无捕获函数指针，`Fn(...)` 是捕获闭包。
- 词法/语法/语义限制（如双引号字符串已支持 `\uXXXX`/`\u{H...}` 与 Rust 风格跨行 raw 字符串，而单引号字符字面量仍为单字节 `u8`、不支持 `'\u{...}'`）以 `docs/grammar.md` 为准。

## 6. 代码与协作约定

- 源码语言：主仓库编译器、标准库、共享库与工具只提交纯 Zynx 代码；仅允许在根目录 `web/` 中存放用于 WASM 宿主运行时、Node 测试运行器与浏览器 Playground 的零依赖 JS/HTML 文件（`.mjs`/`.html`）。不要重新引入 Rust/C 编译器、外部工具链或第三方依赖。
- 命名与风格：新增代码遵循 [docs/style.md](docs/style.md)（变量/参数/字段/函数 `camelCase`，常量 `UPPER_SNAKE`，类型 `PascalCase`）。风格仅为约定与可选 lint，不得让编译器因命名或排版风格拒绝合法代码；保留裸指针、`goto`、隐式声明（非 `--strict`）、`--unchecked` 等 C 式写法自由。
- 注释与语言：`std/` 与 `compiler_zx/` 内 `//!` / `///` 文档注释与小节标题统一用英文（详见 [docs/comments.md](docs/comments.md)）；**禁止在同一篇文档内混写中英文正文与标题**，`docs/` 全员使用纯中文，双语文档拆分为 `*.md`（中文）与 `*.en.md`（英文），如 `README.md`/`README.en.md`、`TRADEMARK.md`/`TRADEMARK.en.md`。中文文档避免生硬直译词：**禁止使用“发射”直译英文 `emit`**，按语境改为自然中文表达——警告/诊断用“发出”，代码/指令/机器码/产物用“生成”，代码 `emitter` 用“生成器”。
- **Stage0 纪律**：`compiler_zx/` 的源码必须始终能被 `bootstrap/bootstrap.lock` 锁定的 `stage0` 编译。当前 `stage0` 已轮换至 **`0.2.2`**（三平台哈希与 `std_hash` 均已在三端原生 CI 逐字节复现一致，见 `bootstrap/README.md`）。后续新增语法仍须先在编译器中实现，待下一次 `stage0` 轮换并更新锁文件后再在 `compiler_zx/` 自身源码中使用。
- **版本号与发布纪律**：遵循 [docs/release.md](docs/release.md) 与 SemVer 2.0.0；`0.y.z` 阶段破坏性变更与兼容新功能升 `MINOR`，缺陷修复/性能优化升 `PATCH`。开发完成后如满足升版条件须主动提醒建议版本；自定义版本号须经 `.agents/skills/zynx-versioning/scripts/check_version.{ps1,sh}` 校验。
- **项目级 Skills**（`.agents/skills/`）：
  - `zynx-versioning`：SemVer 校验、主动升版提醒、自定义版本号审查与一致性检查脚本。
  - `zynx-release`：五阶段发布（`Nightly` UTC / `Alpha` / `Beta` / `RC` / `R`）、冻结门禁、三端锁校验与孤儿发布分支。
  - `zynx-seed-compat`：每大版本 `bootstrap/seed-compat/v<MAJOR>/` 纯 Zynx `Zynx-Seed` 应急兼容桥接与 DDC 复核。
- **TODO/FIXME 与占位符**：禁止提交裸 `TODO` / `FIXME` 或未实现的公共 API；仅允许带路线图阶段标签的过渡标记（如 `// TODO(phase-B): ...`），须经 `zxdoc --check-markers` 校验标签存在，且该阶段验收关闭时对应标签必须清零。不提交调试打印；修 bug 先补最小复现用例。
- 同一文件同一时间只由一个 writer 修改。跨模块接口（AST/侧表、原生 ABI、运行时原语、CLI/清单契约）先更新权威文档/ADR，再分派实现。
- 文档同步：用户可见行为变化要更新 `README.md`、`README.en.md`、相关 `docs/`，并检查权威文档之间是否出现重复且冲突的表述。模块加载规则只改 `docs/module-loader.md`，错误码表只改 `docs/design.md`，文法只改 `docs/grammar.md`，标准库只改 `docs/stdlib.md`。

## 7. 任务工作流与完成定义

1. **读**：本文件、相关权威文档、实现与测试。
2. **声明**：说明范围、涉及文件与接口假设；跨模块先冻结契约。
3. **实现**：小步提交，只改自己负责的文件，不做无关重构。
4. **测试**：单元 + 集成 + 负例；修复先写失败用例。
5. **验证**：至少运行与变更相关的上述验证命令，记录实际输出。
6. **文档**：同步错误码/API/行为文档，不留下过期状态描述。
7. **交接**：按任务约定报告改动、验证结果与剩余风险。

完成定义：

- 实现覆盖任务范围，没有新增外部工具链依赖。
- 相关测试通过，`bash scripts/bootstrap_selfhosted.sh` 通过（或说明为何只跑了局部验证及结果）。
- 无调试残留、无裸 `TODO`/`FIXME`、无已完成阶段的过期标签；错误码在分区内且文档一致。
- 公开 API 有契约说明；诊断仍保持 `error[E0xxx]: ...` 格式。
- **诊断消息规范**：小写开头、无句末句号、简洁（建议 ≤ 80 字符）；标识符与类型一律使用单引号（`'x'`、`'int'`）；给出期望/实际值与相关位置 `note:`（单条最多 10 行代码片段）；提供可执行的 1 行 `help:` 并同步 `compiler_zx/explain.zx`；工具统一 `<tool>: error: <msg>` 前缀。
- 用户文档/权威文档状态与代码一致；涉及版本变更时已跑 `check_version.{ps1,sh}` 并提醒下一建议版本号；工作树干净并形成可回滚提交。
- 涉及跨模块接口的改动经过非作者复核。

## 8. 已知边界与后续方向

- `std/net/net` 是**最底层网络原语层**（仅限原始 socket、`sockaddr`、选项、`shutdown`、`poll`、二层 `L2Socket` 与无状态 IP/CIDR/MAC 类型，已移除高层缓冲/行读取/字面量绑定等便利封装，并由 `scripts/check_net_boundary.py` 锁定公开符号白名单），支持三平台 TCP/UDP（线程每连接）：Windows x64（`ws2_32.dll`）、Linux x64 / ARM64 静态 ELF64（直接经 `linux_syscall6` 调用内核 syscall，无需动态链接器）与 macOS ARM64（`libSystem`）。需要更快上手网络应用开发时请使用官方包 `Zynx-Packages/packages/zx-net`（更方便、更省心，但底层灵活性不如 `std/net/net`）。
- 仅 Windows x64、Linux x64、Linux ARM64、macOS ARM64 有默认目标；其它主机/组合必须显式 `--target`，`run` 只执行本机目标，并通过 `-- <args...>` 转发用户程序参数（`--strict`/`--unchecked` 仅限 `build`）。
- Phase F 已用脏列表追踪替换 `codegen_x64`/`codegen_arm64` 的全量清零循环（Windows x64 `codegen` -51.6%）；随后在 `codegen_x64.zx`/`x64_asm.zx` 加入内层标量 `while` 寄存器提升（mini-LSRA + SIB + SSE2 `movsd`）并优化 `Matrix.mulInto`（现已迁至独立包 `zx-matrix`）4 行分块外提，使 `matmul_1024` 由 `105,163 ms` 降至 **`1.35–1.56 s`**（约 **70–78×**）；已实现可选标量 `ZIR` 原型（`--zir` / `--emit=zir`），但尚无聚合体 IR/SSA 优化器与跨平台峰值内存基线，见 [docs/performance.md](docs/performance.md)。
- 后续工作（网络、优化器等）先更新 `docs/design.md` 与相关 ADR，再实现；不要把规划写成已完成事实。
