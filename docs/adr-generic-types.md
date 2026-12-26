# ADR-003: 泛型数据类型（`struct<T>`、`enum<T>`、`class<T>`）

## Status

Accepted and implemented in Zynx v0.1.0. This ADR records the design rationale; current syntax and diagnostics are defined by [grammar.md](./grammar.md) and [design.md](./design.md).

## Context
早期版本已经支持编译期泛型函数（`fn f<T>(...)`）的单态化，但缺少泛型数据类型（`struct`、`enum`、`class`），`std/` 只能手写 `OptionInt`、`ResultInt`、`ResultStr`、`IntList`、`StrIntMap` 等特化类型。泛型 `Result<T, E>` 同时也是 `try` 错误传播的前提。v0.1.0 已补齐泛型数据类型，旧特化类型仅作为 deprecated 兼容 API 保留。

## Design Decisions

1. **Monomorphization-Only Compilation**:
   - Generic `struct Name<T...>`, `enum Name<T...>`, and `class Name<T...>` declarations are stored as templates (`tp_len > 0`) and never emitted directly to codegen.
   - Each concrete instantiation `Name<A, B>` produces a deterministic mangled concrete type `Name__<mangle(A)>__<mangle(B)>` cached by canonical name.
   - Because monomorphized instances are ordinary concrete `IT_STRUCT` / `IT_ENUM` / `IT_CLASS` items, existing ABI layout (`layout.zx`), vtables, DWARF v4 type DIEs, and ARM64/x86-64 codegen work uniformly with zero runtime boxing or type-erasure overhead.

2. **Syntax**:
   - Type declarations: `struct Pair<A, B> { ... }`, `enum Option<T> { Some(T), None }`, `class Vec<T> { ... }`.
   - Type references: `Option<int>`, `Result<int, str>`, `*Vec<int>`, `[]Pair<int, str>`.
   - Construction:
     - Generic struct literal: `Pair<int, str> { first: 1, second: "ok" }`.
     - Generic enum constructor: `Option<int>::Some(42)`, `Option<int>::None`, or inferred from expected type: `Option::Some(42)`, `Option::None`.
     - Generic class constructor: `Vec<int>()` and `new Vec<int>()`.

3. **Diagnostics & Constraints**:
   - 泛型类型在实例化点进行类型检查；v0.1.0 当时没有 trait bounds 语法，v0.6 起已由 [adr-generic-constraints.md](./adr-generic-constraints.md)（上下文 `where T: Bound` 约束、`E0249`）补充。
   - 实例化递归超过上限时报 `E0212`（`generic type recursion limit exceeded`）；不存在单独的 “in instantiation of” 诊断包装。

4. **ABI & `.zp` Impact**:
   - Monomorphized concrete types follow ABI v1 layout rules identically to hand-written types.
   - `.zp` 包保留源码载荷；当前 `import` 会重新解析并编译源码载荷，泛型实例同样在导入方编译时单态化。
