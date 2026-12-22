# `.agents/` — AI 协作与历史计划归档

本目录保存面向 AI 编程助手的协作入口索引与早期计划存档，与面向用户/贡献者的 `README.md`、`docs/` 分开维护。

## 文档索引

| 文件 | 状态 | 说明 |
| --- | --- | --- |
| [`../Agent.md`](../Agent.md) | **当前** | AI 与贡献者入口：仓库地图、构建验证、编码/文档约定、完成定义 |
| [`../docs/release.md`](../docs/release.md) | **当前** | 版本号（SemVer 2.0.0）、五阶段发布生命周期与 `Zynx-Seed` 应急兼容规范（SSOT） |
| [`skills/zynx-versioning/SKILL.md`](skills/zynx-versioning/SKILL.md) | **当前** | Skill：SemVer 校验、升版提醒、自定义版本审查与 `check_version.{ps1,sh}` |
| [`skills/zynx-release/SKILL.md`](skills/zynx-release/SKILL.md) | **当前** | Skill：五阶段发布（`Nightly`/`Alpha`/`Beta`/`RC`/`R`）、冻结门禁与无历史发布分支 |
| [`skills/zynx-seed-compat/SKILL.md`](skills/zynx-seed-compat/SKILL.md) | **当前** | Skill：每大版本 `bootstrap/seed-compat/v<MAJOR>/` 应急兼容桥接与 DDC 复核 |
| [`skills/zynx-privacy-audit/SKILL.md`](skills/zynx-privacy-audit/SKILL.md) | **当前** | Skill：隐私泄露、内网链接、凭据、本机路径与 Git 元数据审查（`check_privacy.{ps1,sh}`） |
| [`docs/project-plan.md`](docs/project-plan.md) | 历史存档 | 早期 v0.1 Rust + C99 阶段的原始项目计划摘要；已被当前文档取代 |
| [`docs/multi-agent-plan.md`](docs/multi-agent-plan.md) | 历史存档 | Task 3–5 的多 Agent 分工与交接协议存档；已被当前文档取代 |

## 阅读顺序

1. [`../Agent.md`](../Agent.md) — 先读约束、质量门禁、工作流与权威文档索引。
2. 当前用户文档：[`README.md`](../README.md) / [`README.en.md`](../README.en.md)、[`docs/grammar.md`](../docs/grammar.md)、[`docs/design.md`](../docs/design.md)。
3. 仅在追溯历史时阅读本目录下的两份存档计划。**它们描述的 Rust/C99 文件布局和流程已不在主仓库中，不是当前操作指南。**

当前权威文档分工见 [`../Agent.md`](../Agent.md) 开头的表格与 [`docs/module-loader.md`](../docs/module-loader.md) 的跨文档索引。
