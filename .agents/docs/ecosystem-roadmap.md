# 扩展包路线(滞后项,细节文档)

> 前提:**std 只放基础能力**。下列内容全部放独立仓库 `zx-*`,通过 `dep` 引用,**不进 `std/`**。启动条件:编译器阶段(C1–C3)与 std 最小补全(S1–S2)完成。注:外部计划书 `zynx_ecosystem_plan` 不在本仓库内;v0.7 拆包执行清单见 [docs/roadmap-v07-migration.md](../../docs/roadmap-v07-migration.md)。

## std 准入规则

同时满足才能进 `std/`:

1. 语言或三个目标平台离不开(文件、线程、socket、基础字符串、基础数学)。
2. 实现约 500 行以内,不引入新协议或格式(HTTP、TLS、CSV、HDF5 都不算)。
3. 接口稳定、可长期兼容,不依赖领域约定。
4. 不能在包里实现得同样好。

预算:std 总行数 ≤ 50,000（当前 `std/` 共 10 个分类目录、37 个 `.zx` 模块、13,509 行，不含 11 个 `.zm` 清单；详见 [docs/stdlib.md](../../docs/stdlib.md)）。超出需要 ADR。原 `std/crypto`(2,015 行)已于 v0.6 迁出至独立 `.zp` 包 `Zynx-Packages/packages/zx-crypto`,OS 熵源与清零原语抽离为 `std/math/entropy` 供 `std/math/rand` 与 `zx-crypto` 共用。

## P1 网络包

| 包 | 内容 | 依赖 |
|---|---|---|
| `zx-dns` | DNS 解析客户端(不在 `std/net` 内) | `std/net` |
| `zx-http` | 服务端(路由、头、体、keep-alive、chunked)与客户端 | `std/net`、`std/thread` |
| `zx-eventloop` | epoll/kqueue/IOCP 事件循环、`Channel<T>` | Linux 动态加载、`std/ffi` |
| `zx-json` | 完整 JSON 值树(数组、对象、浮点) | `[]` 重载 |
| `zx-tls` | TLS 1.3 客户端,复用 `zx-crypto` / `std/entropy` 原语 | `zx-http` |

交付物:不到 100 行的 REST 原型,返回 JSON,能被 `curl` 访问。

## P2 科学计算包

| 包 | 内容 |
|---|---|
| `zx-matrix` | MATLAB 式 `Mat<T>`,见 [matrix-design.md](./matrix-design.md) |
| `zx-ndarray` | 三维及以上数组,复用 `zx-matrix` 内核 |
| `zx-linalg` | LU/QR/Cholesky/求解/特征值,可选 BLAS/LAPACK 绑定 |
| `zx-stats` | 均值/方差/分位数、分布、线性回归 |
| `zx-numeric` | FFT、积分、插值、ODE、优化 |
| `zx-csv` | CSV 读写 |
| `zx-plot` | 输出 SVG(折线、散点、直方图) |

## P3 应用与体验

`zx-cli`(参数解析)、`zx-log`、`zx-regex`、`zx-sqlite`(FFI)、REPL/脚本模式、LSP、官方包索引(git 仓库中的 `index.zm`)。

## 风险

| 风险 | 缓解 |
|---|---|
| 每次改语言都要轮换 stage0 | C1 每项独立提交 |
| 没有中心化仓库,发现性差 | 先用 git 索引文件 |
| 扩展包过多,维护成本高 | 只做上表列出的包 |

## 不做

GUI、GPU、垃圾回收、异常/栈展开、新目标平台(另立计划)。
