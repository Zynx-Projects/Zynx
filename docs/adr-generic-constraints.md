# 架构决策记录 005：泛型约束（`where T: Bound`）

- **状态**：已接受并实现（解析与单态化检查，v0.6）
- **日期**：2026-12-23
- **范围**：`compiler_zx/{ast,parser,sema,module}.zx`、`docs/design.md`

## 1. 决策

Zynx 为泛型声明引入 Rust 风格尾置 `where` 约束，且不新增保留字（保持 43 个关键字预算）：

```zynx
fn maxVal<T>(T a, T b) => T where T: Ord {
    return if a > b { a } else { b };
}

class SafeBox<T> where T: Copy {
    pub T val;
    pub SafeBox(T v) { this.val = v; }
}

fn show<T>(*T item) => void where T: Printable + Copy {
    item.print();
}
```

## 2. 语法规则

- `where` 为**上下文关键字**（词法上仍是 `TK_IDENT`，文本为 `"where"`），紧跟在以下声明头之后：
  - `fn name<T...>(params) => RetTy where ... { ... }`（或 `=> expr;` / 省略返回类型的 `{ ... }`）
  - `struct Name<T...> where ... { ... }`
  - `enum Name<T...> where ... { ... }`
  - `class Name<T...> [: Base, Iface...] where ... { ... }`
- 每条约束子句形如 `TypeParam: Bound1 + Bound2`，多个子句之间以逗号分隔。
- 在声明头之外，名为 `where` 的普通标识符仍然完全合法。

## 3. 单态化检查与诊断

- 约束存放在侧表（`g_where_bounds`、`g_item_where_start`、`g_item_where_len`）中，并在跨模块导入时完整保留。
- 在单态化阶段（`instantiate_generic_fn` 与 `instantiate_generic_type`），逐条校验类型实参是否满足约束：
  - **用户 `interface` 约束**：具体类型必须是实现了指定接口的 `TY_CLASS`（`class_implements_iface`）。
  - **内置约束**：
    - `Eq`：整数类型、`float`、`f32`、`bool`、`str`、裸指针 `*T`。
    - `Ord`：整数类型、`float`、`f32`、`str`。
    - `Copy`：任意不含析构函数的类型（`!ty_has_dtor(T)`）。
- 违反约束、引用未知类型参数或未知约束名时报错 **`E0249`**。
- **泛型虚方法仍然禁用（`E0231`）**，确保虚表布局在类定义时固定。
