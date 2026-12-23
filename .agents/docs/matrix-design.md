# `zx-matrix` 设计草案(MATLAB 式矩阵体验)

> 状态:**滞后项**。依赖编译器 M1(运算符重载、点运算符、区间、泛型约束)与 std M2 完成后再启动。主计划见 `docs/` 外的计划书 `zynx_ecosystem_plan`,总览见 [ecosystem-roadmap.md](./ecosystem-roadmap.md)。

## 目标

数值代码读起来接近 MATLAB,而不是 `complexAdd(a, b)`、`m.set(i, j, v)`。

## 写法对照

| MATLAB | 目标 Zynx 写法 | 需要的语言/库能力 |
|---|---|---|
| `A = [1 2; 3 4]` | `Mat A = mat![1, 2; 3, 4];` | 矩阵字面量语法糖,降为 `Mat::fromRows` |
| `A(i,j)` | `A[i, j]` | 多下标 `[]` 重载 |
| `A(2:end, :)` | `A[1.., ..]` | 区间表达式 `a..b`、`..` |
| `A * B`、`A + B` | 同 | 运算符重载 |
| `A .* B`、`A ./ B` | 同 | 点运算符(逐元素),可重载 |
| `A'` | `A.T` | 属性/方法;不用 `'`(与未来字符字面量冲突) |
| `A \ b` | `solve(A, b)`;`A \ b` 为可选 | 二元反斜杠运算符,可重载 |
| `A + 1`、`A + rowVec` | 同 | 重载集合 + 广播规则 |
| `zeros(3,4)`、`eye(3)` | 同 | 包函数 |
| `sum(A, 1)`、`mean(A)` | `sum(A, axis: 0)` | 命名参数(已支持) |
| `inv/det/eig` | 同 | `zx-linalg` |
| `linspace(0,1,100)` | 同 | 包函数 |
| `plot(x, y)` | 同,输出 SVG | `zx-plot` |

## 设计决定

1. 矩阵放扩展包 `zx-matrix`,**不进 std**。`std/math` 现有 `Matrix`/`Complex` 先标记弃用(v0.6),后迁出(v0.7)。
2. 语言只提供通用机制,不内置矩阵类型:运算符重载(含 `[]`、`[]=`、`+=`)、点运算符 `.* ./ .^`、区间表达式、`mat![...]` 字面量宏、泛型约束 `T: Numeric`。
3. 列主序(对接 LAPACK/BLAS,与 MATLAB 一致);切片返回视图(数据指针 + 偏移 + 步长),`.copy()` 才复制。
4. `Mat<T>` 是带析构的类(RAII)。`A * B + C` 会产生临时对象,v1 接受额外分配,后续用融合内核优化。
5. 维度不匹配默认 `panic`;同时提供 `tryMul` 等返回 `Result` 的版本供服务端使用。
6. 支持 `f64`/`f32`/`Complex`/`i32`;`Complex` 与 `Mat` 同包。

## 示例

```zynx
import "zx-matrix";

fn main() => int {
    Mat A = mat![4, 1; 2, 3];
    Mat b = mat![1; 2];
    Mat x = solve(A, b);
    Mat C = A * A.T + eye(2);
    Mat D = C .* C;
    printf("{}\n", D[0..1, ..]);
    return 0;
}
```

## 验收

- 上表每一行都有可运行测试,结果与 NumPy/MATLAB 参考值在容差内一致。
- 512×512 矩阵乘性能不低于现有 `matmul_1024` 基准同规模结果。

## 开放问题

1. 语法激进程度:仅运算符重载 + `.T` + 区间,还是再加 `mat![]`、`.*`、`\`。建议全做,分两步。
2. 布局:列主序(建议)还是行主序。
3. 是否弃用并迁出 `std/math::Matrix`/`Complex`。
