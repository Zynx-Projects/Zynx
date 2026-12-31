# 架构决策记录 003：泛型数据类型（`struct<T>`、`enum<T>`、`class<T>`）

## 状态

已接受并于 Zynx v0.1.0 实现。本记录说明设计背景与取舍；当前语法与诊断以 [grammar.md](./grammar.md) 和 [design.md](./design.md) 为准。

## 背景

早期版本已经支持编译期泛型函数（`fn f<T>(...)`）的单态化，但缺少泛型数据类型（`struct`、`enum`、`class`），`std/` 只能手写 `OptionInt`、`ResultInt`、`ResultStr`、`IntList`、`StrIntMap` 等特化类型。泛型 `Result<T, E>` 同时也是 `try` 错误传播的前提。v0.1.0 已补齐泛型数据类型，旧特化类型已在 v0.6.0 中移除。

## 设计决策

1. **纯单态化编译**：
   - 泛型声明 `struct Name<T...>`、`enum Name<T...>` 与 `class Name<T...>` 仅作为模板保存（`tp_len > 0`），绝不直接进入代码生成。
   - 每次具体实例化 `Name<A, B>` 都会生成确定性的修饰名类型 `Name__<mangle(A)>__<mangle(B)>`，并按规范名缓存。
   - 由于单态化实例就是普通的具象 `IT_STRUCT` / `IT_ENUM` / `IT_CLASS` 项，既有的 ABI 布局（`layout.zx`）、虚表、DWARF v4 类型 DIE 以及 ARM64/x86-64 代码生成均可统一工作，零运行时装箱或类型擦除开销。

2. **语法**：
   - 类型声明：`struct Pair<A, B> { ... }`、`enum Option<T> { Some(T), None }`、`class Vec<T> { ... }`。
   - 类型引用：`Option<int>`、`Result<int, str>`、`*Vec<int>`、`[]Pair<int, str>`。
   - 构造方式：
     - 泛型结构体字面量：`Pair<int, str> { first: 1, second: "ok" }`。
     - 泛型枚举构造：`Option<int>::Some(42)`、`Option<int>::None`，或在期望类型上下文中推断为 `Option::Some(42)`、`Option::None`。
     - 泛型类构造：`Vec<int>()` 与 `new Vec<int>()`。

3. **诊断与约束**：
   - 泛型类型在实例化点执行类型检查；v0.1.0 当时没有特征约束语法，v0.6 起已由 [adr-generic-constraints.md](./adr-generic-constraints.md)（上下文 `where T: Bound` 约束、诊断码 `E0249`）补充。
   - 实例化递归超过上限时报 `E0212`（泛型类型递归超限）；不额外输出“在某某实例化中”的包装诊断。

4. **ABI 与 `.zp` 影响**：
   - 单态化具象类型遵循与手写类型完全一致的 ABI v1 布局规则。
   - 8 段式 `ZPX1` `.zp` 包默认保存经优化的预编译 `ZXB1` 二进制 AST（仅在 `--with-source` 时附加压缩 `ZXA1` 源码归档）；泛型模板在消费端编译时按实际类型实参单态化。
