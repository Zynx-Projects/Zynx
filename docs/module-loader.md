# 模块加载器、`.zm` 清单与跨文档仲裁规范（SSOT）

本文件是 Zynx `v0.7.1` 标准库查找路径、`.zm` 清单语义、`std_hash` 信任边界与跨文档一致性的**单一事实来源**。若其他文档的表述与本文件冲突，以本文件及 `compiler_zx/module.zx` / `scripts/bootstrap_selfhosted.sh` 的实际行为为准；修改加载规则时只修改本文件与实现/测试。

## 1. 跨文档权威索引

| 主题 | 权威文档 | 实现位置 |
| --- | --- | --- |
| 词法、关键字（43 个）、EBNF 与优先级 | [grammar.md](./grammar.md) | `lib/zynx_syntax/lexer.zx`, `compiler_zx/parser.zx` |
| 标准库查找路径、`.zm` 清单、`std_hash` 边界 | **本文档** | `compiler_zx/module.zx`, `scripts/bootstrap_selfhosted.sh` |
| 标准库 API、所有权与平台能力矩阵 | [stdlib.md](./stdlib.md) | `std/<category>/*.zx` |
| 越界/除零/`INT_MIN/-1` 陷阱与退出码 `101` | [runtime-semantics.md](./runtime-semantics.md) | `compiler_zx/native/codegen_*.zx` |
| ABI v1/v2、`class`/vtable/闭包、泛型类型布局 | [adr-abi-v2.md](./adr-abi-v2.md), [adr-abi-v1.md](./adr-abi-v1.md), [adr-object-model.md](./adr-object-model.md), [adr-generic-types.md](./adr-generic-types.md) | `compiler_zx/sema.zx`, `compiler_zx/native/layout.zx` |
| 自举信任锚、`bootstrap.lock` 与 DDC 验证 | [../bootstrap/README.md](../bootstrap/README.md) | `bootstrap/bootstrap.lock`, `scripts/ddc_check.sh` |
| 性能基线与阶段归因 | [performance.md](./performance.md) | `compiler_zx/main.zx` (`--timings`, `--profile`) |

## 2. 标准库（`std/`）查找优先级（5 级确定性搜索）

当源码执行 `import "std/<category>/<mod>";` 时，`compiler_zx/module.zx`（`mod_find_std_file` / `mod_find_std_file_resolved`）按以下唯一顺序解析 `<category>/<mod>.zx` 或 `<category>/<mod>/mod.zm`：

1. CLI 显式参数 `--std-dir <dir>`；
2. 环境变量 `ZYNX_STD_DIR`；
3. 项目清单 `zynx.zm` 中的 `std "<dir>";` 指令；
4. 编译器可执行文件所在目录及其最多 4 级父目录中的 `std/`（`argv[0]` 目录先查，共最多 5 个候选）；
5. 当前工作目录下的 `./std`。

> **分类目录与 `mod.zm` 聚合（方案 A2 升级）**：`std/` 顶层保留 `std.zm` 与 10 个分类目录（`core`、`collections`、`text`、`io`、`sys`、`net`、`sync`、`time`、`math`、`diag`），每个分类目录均含 `mod.zm` 聚合清单。`import "std/core";` / `import std::core;` 或 `import "std/math";` / `import std::math;` 直接命中 `<cat>/mod.zm` 自动导入并透传子模块别名（**零 `W0108`**）；`import "std/core" as {mem, result};` 则不读取 `mod.zm` 而按需解析子模块（严格限定于该目录下，不存在则报 `E0107`）。非分类旧扁平模块名（如 `import "std/mem";`、`import "mem";` 或 `@bind("std/math")`）仍由 `mod_legacy_std_alias` 映射并**发出 `W0108` 弃用警告**；仅对非 `std/` 来源的用户源码发出，`std/` 内部模块（含 `mod.zm` 与隐式 prelude 及其传递依赖）自身的旧路径兼容导入不向用户泄露 `W0108`（位于名为 `std` 目录下的用户项目仍正常发出 `W0108`）。
>
> **隐式 Prelude**：默认在入口前自动载入 `std/core/mem`、`std/core/option`、`std/core/result`（若 `std/` 不可达则静默跳过，不会打包进 `.zp`）。用户同名定义静默优先（不发 `W0203`），显式导入自动去重。可通过 `--no-prelude` 或 `ZYNX_NO_PRELUDE=1` 关闭（自举脚本默认开启）。`.zp` 库名默认别名会自动将 `-` 规范为 `_`（如 `import "zx-ui";` → `zx_ui`），但不做 `_` ↔ `-` 文件名模糊匹配。

每级都先找 `<mod>.zx`，再找 `<mod>/mod.zm`。`zynx.zm` 从入口文件所在目录向上最多找 6 层（入口目录 + 最多 5 级祖先），项目清单中的 `std "..."` 相对于该清单所在目录解析。

> **安全约束**：已刻意移除“从被编译 `.zx` 源文件所在目录向上遍历祖先目录寻找 `std/`”的行为，防止在含恶意 `std/` 的目录中编译不可信源码时发生标准库劫持。若以上 5 级均未命中，直接报 `E0107`（无内嵌兜底）。

## 2.1 非 `std/` 的 import 解析顺序

对 `import "spec";`（`spec` 不是以 `std/` 开头、也不是 `./`/`../` 相对路径）：

1. 先按 §2 的 5 级标准库查找规则找 `spec`（因此 `import "io/console";` 可直接命中 `std/io/console.zx`；旧扁平写法 `import "console";` 经 `mod_legacy_std_alias` 命中同一文件并发出 `W0108` 弃用警告）；
2. 再匹配入口项目 `zynx.zm` 的 `dep <alias> "<dir>";`（或 TOML `[dependencies]` 中的 `<alias> = { version = "...", source = "local" }` → `deps/<alias>`）：`spec == alias` 依次找 `<dir>/mod.zm`、`<dir>/src/lib.zx`、`<dir>.zx`、`<dir>/<alias>.zp`（纯预编译 `ZXB1` 包不落盘明文 `.zx`）；`spec == alias/rest` 在 `<dir>/rest` 下找 `rest.zx` 或 `rest/mod.zm`；
3. 再找三层级 `.zp` 或已解包源码包：依次查找 `-L <dir>`、`<入口目录>/libs/`、`<入口目录>/`（`<spec>.zp`）、**用户级包目录**与**全局级包目录**（每个目录按 `<dir>/<spec>/<spec>.zp` → `<dir>/<spec>/mod.zm` → `<dir>/<spec>/src/lib.zx` → `<dir>/<spec>.zp` 顺序命中）；命中 `.zp` 后按 8 段式 `ZPX1` 校验 `ZPE1` 文件结尾声明、`ZXC1` 元头 CRC-32 与三重 SHA-256（旧未压缩包报 `E0108`），优先解压 `ZHF1` 并直接将 `ZXB1` 预编译优化 AST 注入全局 arena（跳过词法/语法分析，仅在无 `ZXB1` 且含 `ZXA1` 分块时回退源码解析；包内 `std/` 导入与本地依赖仍按规则解析）；`@dep("<spec>")` 与 `@bind("<spec>")` 走同一逻辑且不污染 `g_imp_*`。
   - **三层级默认路径与隔离开关**（单一事实来源 `lib/zynx_pkg/paths.zx`）：
     - 项目级（默认）：`<项目>/deps/<name>/` + `zynx.zm` + `zynx.lock`；
     - 用户级：`ZYNX_USER_PKG_DIR` → `<ZYNX_HOME>/packages` → Windows `%LOCALAPPDATA%\Zynx\packages`（回退 `%USERPROFILE%\.zynx\packages`）、macOS `$HOME/Library/Application Support/Zynx/packages`、Linux `$XDG_DATA_HOME/zynx/packages`（回退 `$HOME/.local/share/zynx/packages`）；
     - 全局级：`ZYNX_GLOBAL_PKG_DIR` → Windows `%ProgramData%\Zynx\packages`、Linux `/usr/lib/zynx/packages`（若编译器位于 `/usr/lib/zynx/bin/`）或 `/usr/local/lib/zynx/packages`、macOS `/usr/local/lib/zynx/packages`；
     - 隔离控制：传入 `--no-system-pkgs` 或设置 `ZYNX_NO_SYSTEM_PKGS=1` 可关闭用户级与全局级自动查找（自举脚本默认开启）。
     - 落盘规范：用户级与全局级均采用单活跃版本 + `registry.lock`（TOML `lock_version = 2`）；纯 `ZXB1` 包仅存 `<scope>/<name>/<name>.zp`，含 `ZXA1` 源码包（`--with-source`）在三层均解包并核验 `CHECKSUMS`。
4. 最后按当前文件目录解析相对路径：`spec` 已带 `.zx`/`.zm` 时直接查找，否则先 `<spec>.zx` 再 `<spec>/mod.zm`。

相对 import（`./` 或 `../` 开头）只走第 4 步的相对解析。任意路径均做规范路径去重；同一路径只加载一次，导入环报 `E0107`。

## 3. `std_hash` 校验与信任边界

- **自举与 CI 强制校验**：运行 `bash scripts/bootstrap_selfhosted.sh`（不传 `--skip-stage0-hash`）时，脚本会校验 `bootstrap/stage0/zynxc-<target>` 的 SHA-256 **以及**仓库 `std/` 目录（含 10 个分类子目录）下所有 `*.zx`、`std.zm` 与 `mod.zm` 的排序 SHA-256 清单哈希（`bootstrap/bootstrap.lock` 中的 `std_hash`），并在编译器阶段以 `PATH=""` + `--std-dir "$REPO_ROOT/std"` 调用。`--skip-stage0-hash` 会同时跳过这两项校验，仅限本地开发。
- **用户显式覆盖行为**：`zynxc` 二进制自身不硬编码 `std_hash`。当用户主动通过 `--std-dir`、`ZYNX_STD_DIR` 或 `zynx.zm`（`std "..."`）覆盖标准库目录时，`zynxc` 直接使用调用方指定的外部 `std/` 而不校验 `bootstrap.lock`。因此，`std_hash` 闭合的是**可复现自举构建与官方发布树**的信任链；显式覆盖路径完全由调用方负责。

## 4. `.zm` 清单语法与 `dep` 别名解析

`mod_parse_zm_manifest` 同时支持传统指令式 `.zm` 与离线 `.zp` 包采用的 TOML 式 `.zm`（首条非空非注释行以 `[` 开头或在 `;`/`//` 前含 `=` 时自动进入 TOML 模式，解析 `name`/`version`/`entry`/`std` 及 `[dependencies]`）。传统指令关键字仅在解析 `.zm` 文件时识别，不占用 `.zx` 核心关键字表：

| 指令 | 适用文件 | 语义 |
| --- | --- | --- |
| `module IDENT;` | 全部 `.zm` | 声明模块/包名 |
| `version STRING;` | 全部 `.zm` | 声明版本号（如 `"0.7.1"`） |
| `entry STRING;` | `zynx.zm` | 声明默认入口文件（相对清单目录） |
| `std STRING;` | `zynx.zm` | 指定项目级标准库目录（第 3 级优先级） |
| `dep IDENT STRING;` | `zynx.zm` | 注册本地依赖别名 `dep foo "../foo";` |
| `import STRING;` | `mod.zm` / `.zm` | 聚合导出子模块 |

- 锁文件 `zynx.lock` 校验（`mod_verify_dep_lock`）：同时接受 TOML `lock_version = 2`（`[[package]]` 含 `name`/`sha256`（64 位十六进制）/`path`，并检查依赖目录存在）以及旧行式 `ZYNXLOCK1`/`ZYNXLOCK2`（`dep:<alias>=<sha256>`）。
- 相对路径导入：`import "./helper";`（可省略 `.zx`）依次查找 `<dir>/helper.zx` 与 `<dir>/helper/mod.zm`。
- 依赖别名导入：`import "foo/bar";` 命中 `dep foo "<root>";` 后按 `<root>/bar.zx` 或 `<root>/bar/mod.zm` 解析；`import "foo";` 查找 `<root>/mod.zm`、`<root>/src/lib.zx` 或 `<root>.zx`。
- 规范路径去重与循环检测：同一规范路径仅加载一次；检测到导入环或缺失文件时统一报 `E0107`。

## 4.1 三阶段非递归导入优化管线与 `ZXD1` 依赖元数据

- **`compiler_zx/import_plan.zx`（`Scan -> Optimize -> Materialize`）**：
  - 将 `mod_find_by_key`、`mod_find_alias`、`g_mod_visited`、`g_mod_loading`、`g_zm_map_key` 全部升级为开放寻址哈希索引（O(1) 均摊），并对 `env_get`、`self_exe_dir`、`mod_resolve_under`、`mod_find_std_file_raw`、`mod_find_third_party_pkg` 与 `mod_verify_dep_lock` 建立单次编译期正/负缓存，消除重复 syscall 与 O(V² + E·V) 退化。
  - 阶段 1 用显式工作队列迭代扫描 `.zx` 头部（`import`/`@dep`/`@bind`）、`.zm` 与 `.zp` Header/`ZXD1` TLV（不建 AST、不解压 `.zp` 正文），并设硬护栏：`IMP_MAX_NODES=4096`、`IMP_MAX_EDGES=16384`、`IMP_MAX_DEPTH=128`。
  - 阶段 2 执行 Zero-AST 环检测（输出完整确定性环路径）、`.zp` 版本/SHA 冲突检测、等价边去重、Prelude 折叠与拓扑序排序；可执行文件构建默认对未被引用的 `std/*/mod.zm` 伞模块子模块启用保守裁剪（可通过 `--no-import-opt` 关闭，`--import-plan` 打印规划与缓存统计；`.zp` 打包与 `--lib=*` 禁用裁剪）。
  - 阶段 3 按拓扑序线性物化，复用扫描阶段缓存的源码文本并原地压缩 `g_items`，每个规范节点仅读盘、解压、解析 1 次。
- **`ZPX1` Section 3 非关键 TLV `ZXD1`（`tag = 1`）**：保持 `ZP_ABI_VERSION = 1` 向后兼容（旧校验器/加载器自动跳过），记录规范化的包依赖、版本/范围约束、可选 SHA-256 与 `declared`/`imported`/`optional` 标记。`zxpkg deps [--tree|--optimize|--json|--strict|--include-std|--no-system-pkgs]` 基于 `ZXD1`（老包回退 `ZXB1`/`ZXA1`）支持 SemVer 2.0 范围匹配（`^`, `~`, `>=`, `<=`, `>`, `<`, `=`, `*`）、跨作用域完整性判定与最小导入建议；`zxpkg install`/`import` 默认在必选依赖不完整时回滚并阻断安装（可选 `@dep`/`@bind` 仅警告，`--no-deps-check` 可跳过）。

## 5. WASM 运行时前置模块与 `web/` 宿主查找

- 编译目标为 `wasm32-browser` 或 `wasm32-wasi` 时，编译器在 `std/` 可达的前提下自动载入 `std/sys/wasm_rt`（沿用隐式 prelude 去重规则；`--no-prelude` 下仍可通过显式导入或运行时链接使用）。
- 执行 `zynxc run --target wasm32-browser|wasm32-wasi` 时，宿主运行器 `web/zynx-run.mjs` 按以下顺序查找：编译器可执行文件所在目录及其最多 4 级父目录下的 `web/zynx-run.mjs`，最后回退到当前工作目录下的 `./web/zynx-run.mjs`。
