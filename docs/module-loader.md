# 模块加载器、`.zm` 清单与跨文档仲裁规范（SSOT）

本文件是 Zynx `v0.6.0-rc.1` 标准库查找路径、`.zm` 清单语义、`std_hash` 信任边界与跨文档一致性的**单一事实来源（Single Source of Truth）**。若其他文档的表述与本文件冲突，以本文件及 `compiler_zx/module.zx` / `scripts/bootstrap_selfhosted.sh` 的实际行为为准；修改加载规则时只修改本文件与实现/测试。

## 1. 跨文档权威索引

| 主题 | 权威文档 | 实现位置 |
| --- | --- | --- |
| 词法、关键字（43 个）、EBNF 与优先级 | [grammar.md](./grammar.md) | `lib/zynx_syntax/lexer.zx`, `compiler_zx/parser.zx` |
| 标准库查找路径、`.zm` 清单、`std_hash` 边界 | **本文档** | `compiler_zx/module.zx`, `scripts/bootstrap_selfhosted.sh` |
| 标准库 API、所有权与平台能力矩阵 | [stdlib.md](./stdlib.md) | `std/*.zx` |
| 越界/除零/`INT_MIN/-1` 陷阱与退出码 `101` | [runtime-semantics.md](./runtime-semantics.md) | `compiler_zx/native/codegen_*.zx` |
| ABI v1、`class`/vtable/闭包、泛型类型布局 | [adr-abi-v1.md](./adr-abi-v1.md), [adr-object-model.md](./adr-object-model.md), [adr-generic-types.md](./adr-generic-types.md) | `compiler_zx/sema.zx`, `compiler_zx/native/layout.zx` |
| 自举信任锚、`bootstrap.lock` 与 DDC 验证 | [../bootstrap/README.md](../bootstrap/README.md) | `bootstrap/bootstrap.lock`, `scripts/ddc_check.sh` |
| 性能基线与阶段归因 | [performance.md](./performance.md) | `compiler_zx/main.zx` (`--timings`, `--profile`) |

## 2. 标准库（`std/`）查找优先级（5 级确定性搜索）

当源码执行 `import "std/<mod>";` 时，`compiler_zx/module.zx`（`mod_find_std_file`）按以下唯一顺序解析 `<mod>.zx` 或 `<mod>/mod.zm`：

1. CLI 显式参数 `--std-dir <dir>`；
2. 环境变量 `ZYNX_STD_DIR`；
3. 项目清单 `zynx.zm` 中的 `std "<dir>";` 指令；
4. 编译器可执行文件所在目录及其最多 4 级父目录中的 `std/`（`argv[0]` 目录先查，共最多 5 个候选）；
5. 当前工作目录下的 `./std`。

每级都先找 `<mod>.zx`，再找 `<mod>/mod.zm`。`zynx.zm` 从入口文件所在目录向上最多找 6 层（入口目录 + 最多 5 级祖先），项目清单中的 `std "..."` 相对于该清单所在目录解析。

> **安全约束**：已刻意移除“从被编译 `.zx` 源文件所在目录向上遍历祖先目录寻找 `std/`”的行为，防止在含恶意 `std/` 的目录中编译不可信源码时发生标准库劫持。若以上 5 级均未命中，直接报 `E0107`（无内嵌兜底）。

## 2.1 非 `std/` 的 import 解析顺序

对 `import "spec";`（`spec` 不是以 `std/` 开头、也不是 `./`/`../` 相对路径）：

1. 先按 §2 的 5 级标准库查找规则找 `spec`（因此 `import "console";` 可命中 `std/console.zx`）；
2. 再匹配入口项目 `zynx.zm` 的 `dep <alias> "<dir>";`（或 TOML `[dependencies]` 中的 `<alias> = { version = "...", source = "local" }` → `deps/<alias>`）：`spec == alias` 依次找 `<dir>/mod.zm`、`<dir>/src/lib.zx`、`<dir>.zx`；`spec == alias/rest` 在 `<dir>/rest` 下找 `rest.zx` 或 `rest/mod.zm`；
3. 再找 `.zp` 包：`-L <dir>` 指定的目录、`<入口目录>/libs/`、`<入口目录>/` 下的 `<spec>.zp`；命中后校验 `ZPX1` 头与 SHA-256，若内嵌 `ZXA1` v1 多文件归档则直接在内存中注册虚拟包（按 `manifest.zm` `exports[0]` → `src/lib.zx` → 首 `.zx` 选择入口，包内相对 `import "./..."` / `"../..."` 在内存解析且禁止越界/符号链接，`std/` 导入与本地依赖仍回退文件系统）；非 `ZXA1` 旧单文件包仍按 `primary_src` 加载；`@dep("<spec>")` 与 `@bind("<spec>")` 走同一逻辑且不污染 `g_imp_*`；
4. 最后按当前文件目录解析相对路径：`spec` 已带 `.zx`/`.zm` 时直接查找，否则先 `<spec>.zx` 再 `<spec>/mod.zm`。

相对 import（`./` 或 `../` 开头）只走第 4 步的相对解析。任意路径均做规范路径去重；同一路径只加载一次，导入环报 `E0107`。

## 3. `std_hash` 校验与信任边界

- **自举与 CI 强制校验**：运行 `bash scripts/bootstrap_selfhosted.sh`（不传 `--skip-stage0-hash`）时，脚本会校验 `bootstrap/stage0/zynxc-<target>` 的 SHA-256 **以及**仓库 `std/` 目录下所有 `*.zx` 与 `std.zm` 的排序 SHA-256 清单哈希（`bootstrap/bootstrap.lock` 中的 `std_hash`），并在编译器阶段以 `PATH=""` + `--std-dir "$REPO_ROOT/std"` 调用。`--skip-stage0-hash` 会同时跳过这两项校验，仅限本地开发。
- **用户显式覆盖行为**：`zynxc` 二进制自身不硬编码 `std_hash`。当用户主动通过 `--std-dir`、`ZYNX_STD_DIR` 或 `zynx.zm`（`std "..."`）覆盖标准库目录时，`zynxc` 直接使用调用方指定的外部 `std/` 而不校验 `bootstrap.lock`。因此，`std_hash` 闭合的是**可复现自举构建与官方发布树**的信任链；显式覆盖路径完全由调用方负责。

## 4. `.zm` 清单语法与 `dep` 别名解析

`mod_parse_zm_manifest` 同时支持传统指令式 `.zm` 与离线 `.zp` 包采用的 TOML 式 `.zm`（首条非空非注释行以 `[` 开头或在 `;`/`//` 前含 `=` 时自动进入 TOML 模式，解析 `name`/`version`/`entry`/`std` 及 `[dependencies]`）。传统指令关键字仅在解析 `.zm` 文件时识别，不占用 `.zx` 核心关键字表：

| 指令 | 适用文件 | 语义 |
| --- | --- | --- |
| `module IDENT;` | 全部 `.zm` | 声明模块/包名 |
| `version STRING;` | 全部 `.zm` | 声明版本号（如 `"0.6.0-rc.1"`） |
| `entry STRING;` | `zynx.zm` | 声明默认入口文件（相对清单目录） |
| `std STRING;` | `zynx.zm` | 指定项目级标准库目录（第 3 级优先级） |
| `dep IDENT STRING;` | `zynx.zm` | 注册本地依赖别名 `dep foo "../foo";` |
| `import STRING;` | `mod.zm` / `.zm` | 聚合导出子模块 |

- 锁文件 `zynx.lock` 校验（`mod_verify_dep_lock`）：同时接受 TOML `lock_version = 2`（`[[package]]` 含 `name`/`sha256`（64 位十六进制）/`path`，并检查依赖目录存在）以及旧行式 `ZYNXLOCK1`/`ZYNXLOCK2`（`dep:<alias>=<sha256>`）。
- 相对路径导入：`import "./helper";`（可省略 `.zx`）依次查找 `<dir>/helper.zx` 与 `<dir>/helper/mod.zm`。
- 依赖别名导入：`import "foo/bar";` 命中 `dep foo "<root>";` 后按 `<root>/bar.zx` 或 `<root>/bar/mod.zm` 解析；`import "foo";` 查找 `<root>/mod.zm`、`<root>/src/lib.zx` 或 `<root>.zx`。
- 规范路径去重与循环检测：同一规范路径仅加载一次；检测到导入环或缺失文件时统一报 `E0107`。
