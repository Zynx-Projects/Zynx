# Zynx 版本、发布与 Seed 兼容规范

> 权威文档：本文是 Zynx 版本号规则（SemVer 2.0.0）、五阶段发布生命周期、发布分支规则与每大版本 `Zynx-Seed` 应急兼容策略的**单一事实来源（SSOT）**。相关工作流 Skill 位于 `.agents/skills/{zynx-versioning,zynx-release,zynx-seed-compat}/`。

---

## 1. 语义化版本规则（SemVer 2.0.0）

参考 [语义化版本 2.0.0（semver.org/lang/zh-CN）](https://semver.org/lang/zh-CN/)。版本号格式固定为：

```text
MAJOR.MINOR.PATCH[-PRERELEASE][+BUILD]
```

- **`.zm` 清单与工具源码中禁止带 `v` 前缀**（如写 `"0.2.2"`，不写 `"v0.2.2"`）；Git tag 使用 `v` 前缀（如 `v0.2.2`、`v1.2.0-rc.1`）。
- 数字标识符禁止前导零（如 `0.2.01` 非法）；预发布标识符仅允许 `[0-9A-Za-z-]` 且不得为空；构建元数据 `+...` 不参与版本优先级排序。

### 1.1 跃迁判定矩阵（含 `0.y.z` 特例，SemVer §4）

| 改动类型 | `0.y.z` 阶段（当前） | `>= 1.0.0` 正式线 | 示例 |
| --- | --- | --- | --- |
| **破坏性变更**（删除/不兼容修改语法、公开 `std/` API、ABI v1、错误码复用、`ZPX1` 不兼容） | 升 **`MINOR`** | 升 **`MAJOR`** | `0.2.2 → 0.3.0` / `1.2.0 → 2.0.0` |
| **向后兼容的新功能**（新语法/属性、新 `std/` API/模块、新 CLI 标志、新目标平台） | 升 **`MINOR`** | 升 **`MINOR`** | `0.2.2 → 0.3.0` / `1.2.0 → 1.3.0` |
| **向后兼容的缺陷修复 / 性能优化 / 诊断改进** | 升 **`PATCH`** | 升 **`PATCH`** | `0.2.2 → 0.2.3` / `1.2.0 → 1.2.1` |
| **纯文档、注释、测试补充、无用户可见变化的内部重构** | 不升版 | 不升版 | 保持当前版本 |

### 1.2 开发期与自定义版本号检查规则

1. **主动提醒**：当开发完成的功能、修复或破坏性变更满足上表跃迁条件时，贡献者与 AI **必须**主动提醒下一建议版本号（例如：“本次新增兼容特性符合 `MINOR` 规则，建议由 `0.2.2` 升至 `0.3.0`”）。
2. **自定义版本号审查**：当用户指定自定义版本号时，必须运行 `scripts/check_version.{ps1,sh}` 检查：
   - SemVer 2.0.0 语法合规性；
   - 与当前版本按 SemVer §11 的严格递增关系（禁止倒退或正式版降回同号预发布）；
   - 是否匹配五阶段预发布命名格式；
   - 是否与当前改动类型及阶段冻结规则一致；若不一致须明确指出风险并给出推荐版本。

### 1.3 仓库版本号单一同步清单

升级版本号时，以下位置必须保持完全一致（由 `check_version.{ps1,sh}` 校验）：

- **9 个 `.zm` 清单**：
  `compiler_zx/zynx.zm`、`lib/zynx_syntax/zynx_syntax.zm`、`std/std.zm`、
  `tools/{zxdb,zxdoc,zxfmt,zxpkg,zxprof,zxtest}/*.zm`
- **8 个源码版本串**：
  `compiler_zx/main.zx`、`compiler_zx/native/dwarf.zx`、
  `tools/{zxdb,zxdoc,zxfmt,zxpkg,zxprof,zxtest}/main.zx`
- **用户/权威文档**：
  `README.md`、`README.en.md`、`Agent.md`（顶部当前版本行）、
  `docs/{design,grammar,module-loader,runtime-semantics}.md`
  （`bootstrap/README.md`、`bootstrap/bootstrap.lock` 中的历史 `stage0` 来源记录与 `docs/performance.md` 历史基准记录保持原样，仅在 `stage0` 实际轮换时更新。）
- **文档语言约定**：`docs/` 下所有文档统一使用纯中文；双语文档拆分为 `*.md` 与 `*.en.md`，禁止在同一篇中混写中英文正文与标题（见 [comments.md](./comments.md)）。

---

## 2. 五阶段发布生命周期

| 阶段 | 常见命名示例 | 稳定性 | 主要变化范围 | 目标受众 | 核心目的 |
| --- | --- | --- | --- | --- | --- |
| 每夜构建 (`Nightly`) | `1.2.0-nightly.20261222` | 最低，可能随时崩溃或无法编译 | 每日主分支最新提交，包含未完成的实验性功能 | 核心开发者、极客用户 | 持续验证集成状态，最快暴露编译或回归问题 |
| `Alpha`（内测） | `1.2.0-alpha.1` | 较低，存在较多已知/未知 Bug | 功能仍在快速增删和重构（未功能冻结） | 内部团队、核心贡献者 | 验证核心架构与主要功能是否跑通 |
| `Beta`（公测） | `1.2.0-beta.1` | 中等，主流程可用，偶有边缘问题 | **功能冻结（Feature Freeze）**，不再加新特性，只修 Bug 和优化性能 | 早期尝鲜用户、社区测试者 | 收集真实环境反馈，暴露兼容性与边界条件问题 |
| `RC`（候选发布） | `1.2.0-rc.1`、`rc.2`、`rc.3` | 较高，理论上已可作为正式版 | **代码冻结（Code Freeze）**，仅修复阻塞发版的严重 Bug 或安全漏洞 | 准备升级的测试用户、运维团队 | 最终回归验证；若 `rc.1` 发现阻塞问题则修补后发 `rc.2`，直到某一个 RC 无重大问题 |
| `R`（正式版 / `Release`） | `1.2.0`（或 GA / RTM / Stable） | 最高，符合发布质量标准 | 与最后一个通过验证的 RC 代码完全一致（通常仅变更版本号） | 所有终端用户、生产环境 | 正式交付，进入常规维护和补丁周期 |

### 2.1 命名与门禁细则

- **`Nightly`**：`X.Y.Z-nightly.YYYYMMDD`，日期统一使用 **UTC**；不要求轮换 `stage0` 或打永久发布 tag（允许预览构建标记）。
- **`Alpha`**：`X.Y.Z-alpha.N`（`N >= 1` 正整数，无前导零）。允许 `--skip-stage0-hash` 开发验证。
- **`Beta`**：`X.Y.Z-beta.N`（`N >= 1`）。进入 **Feature Freeze**：拒绝 `MINOR`/`MAJOR` 新特性合入，仅允许 Bug 修复与性能优化。
- **`RC`**：`X.Y.Z-rc.N`（`N >= 1`）。进入 **Code Freeze**：**强制**三端（`windows-x64` / `linux-x64` / `macos-arm64`）自举固定点、`bootstrap/bootstrap.lock`（`stage0` 与 `std_hash`）校验、`SHA256SUMS.txt` 与 Git tag `vX.Y.Z-rc.N`。
- **`R`（正式版）**：`X.Y.Z`（无预发布后缀）。必须与最后一个通过验证的 RC 代码完全一致（通常仅变更版本号），**强制**三端锁校验、`zxtest --fixed-point`、三端产物与 `SHA256SUMS.txt`，打 Git tag `vX.Y.Z`。

### 2.1.1 Windows NSIS 安装包静默参数与升级行为

`packaging/windows/zynx.nsi` 默认按当前用户（无 UAC）安装全部 7 个工具、`std/`、`docs/*.md`、`CHANGELOG.md`、`README*.md` 与双许可；选“所有用户”触发 UAC 后会通过 `/SKIPINTRO` 直达目录页。

| 参数 | 说明 |
| --- | --- |
| `/S` | 静默安装或卸载 |
| `/CurrentUser` / `/AllUsers` | 安装范围（静默 `/AllUsers` 无管理员权限返回退出码 `740`） |
| `/PATH` / `/NOPATH` | 是否将 `$INSTDIR\bin` 加入 `PATH`（默认开启） |
| `/STDDIR` / `/NOSTDDIR` | 是否写入 `ZYNX_STD_DIR`（默认关闭；`zynxc` 已支持 `<exe_dir>/../std` 自动定位） |
| `/SHORTCUTS` / `/NOSHORTCUTS` | 是否创建开始菜单快捷方式（默认开启，含开发者命令行、README、docs 与卸载） |
| `/D=<目录>` | 自定义安装目录（须置于命令行末尾且不加引号） |

覆盖升级会先检测运行中工具占用、清理旧 `std/` 文件（及已有安装目录下的 `docs/*.md`），并在更换目录时自动迁移旧目录受管理的 `PATH` / `ZYNX_STD_DIR`；重装取消勾选原受管环境变量选项时也会主动撤回。

### 2.2 隐藏开发历史的发布分支（孤儿分支）

若需要对外提供**不包含开发历史提交记录**的发布分支（不影响 `main` 主分支历史）：

```bash
# 1. 创建无父提交的孤儿分支（暂命名为 release）
git checkout --orphan release

# 2. 确保只包含待发布快照文件，提交为单一初始提交
git add -A
git commit -m "release: Zynx vX.Y.Z"

# 3. 推送发布分支（并可按需打标签）
git push -u origin release
git tag -a vX.Y.Z -m "Zynx vX.Y.Z"
git push origin vX.Y.Z
```

后续更新无历史发布分支时，切回 `main` 完成发版后重新创建临时孤儿分支或用 `git commit-tree` 生成无父提交覆盖推送；**切勿对 `main` 执行历史重写**。

---

## 3. 每大版本 `Zynx-Seed` 应急兼容策略

归档种子仓库 [`Zynx-Seed`](https://github.com/Zynx-Projects/Seed.git)（固定于 `source_commit = 77e879d6ebcd53347ad10c2ceb7338aed5ed1623`）冻结了早期语言子集。随着 `Zynx` 演进，日常 `compiler_zx/` 与 `std/` 会逐步超出种子能力。

为保留独立于 `stage0` 的**应急重建与双链复核（DDC）能力**：

- **每大版本（`MAJOR`）维护一份**纯 Zynx 应急兼容代码，存放在 `bootstrap/seed-compat/v<MAJOR>/`（例如 `v0/`、`v1/`、`v2/`），**不污染日常 `compiler_zx/` 主干、不重新引入 Rust/C 代码**。
- 目标应急构建链：

```text
Zynx-Seed (77e879d)
  └─▶ bootstrap/seed-compat/v<MAJOR>/ (bridge_stage1 -> bridge_stage2, std_min/)
        └─▶ 当前 compiler_zx/ + std/ (stage3 == stage4 SHA-256 不动点)
```

- 详细限制、历史大版本矩阵与实测记录见 `.agents/skills/zynx-seed-compat/REFERENCE.md` 及对应版本的 `bootstrap/seed-compat/v<MAJOR>/README.md`。
