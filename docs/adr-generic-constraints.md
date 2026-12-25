# ADR-005: Generic Constraints (`where T: Bound`)

- **Status**: Accepted and implemented (parse + monomorphization checking) in v0.6
- **Date**: 2026-12-23
- **Scope**: `compiler_zx/{ast,parser,sema,module}.zx`, `docs/design.md`

## 1. Decision

Zynx adopts Rust-style trailing `where` constraints for generic declarations without reserving a new keyword (preserving the 43-keyword budget):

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

## 2. Syntax Rules

- `where` is a **contextual keyword** parsed as `TK_IDENT` with text `"where"` immediately after:
  - `fn name<T...>(params) => RetTy where ... { ... }` (or `=> expr;` or omitted return type `{ ... }`)
  - `struct Name<T...> where ... { ... }`
  - `enum Name<T...> where ... { ... }`
  - `class Name<T...> [: Base, Iface...] where ... { ... }`
- Each clause has the form `TypeParam: Bound1 + Bound2`, separated by commas.
- Existing identifiers named `where` outside declaration headers remain completely valid.

## 3. Monomorphization Checking & Diagnostics

- Constraints are stored in side-tables (`g_where_bounds`, `g_item_where_start`, `g_item_where_len`) and preserved across module imports.
- At monomorphization time (`instantiate_generic_fn` and `instantiate_generic_type`), each bound is checked against the concrete type argument:
  - **User `interface` bounds**: concrete type must be a `TY_CLASS` implementing the named interface (`class_implements_iface`).
  - **Built-in bounds**:
    - `Eq`: integer types, `float`, `f32`, `bool`, `str`, raw pointers `*T`.
    - `Ord`: integer types, `float`, `f32`, `str`.
    - `Copy`: any type without a destructor (`!ty_has_dtor(T)`).
- Violations, unknown type parameters, or unknown bounds emit **`E0249`**.
- **Virtual generic methods remain disallowed (`E0231`)** so vtable layouts stay fixed at class definition time.
