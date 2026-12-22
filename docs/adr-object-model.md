# ADR-002: Zynx Hybrid Java/C++ Object Model (`class` & `interface`)

- **Status**: Accepted design record — core features implemented in Zynx v0.1.0
- **Date**: 2026-12-13
- **Scope**: `class`, `interface`, inheritance, `new`/`delete`, destructors (`~Class`), virtual dispatch, RTTI (`is`/`as`), generics

> **阅读提示**：本 ADR 记录混合对象模型的设计目标。`class`/`interface`、单继承、`virtual`/`override`、`new`/`delete`、`~Class` 与 RAII LIFO、泛型 class、`is`/`as` 等核心已在 v0.1.0 实现并通过测试；下列条目属于**未实现的设计目标**，不要作为当前行为依据：debug 构建的运行时 `delete` 毒化/占用头检测、显式拷贝构造函数。逃逸 `this` 捕获告警已于 `v0.2.3` 作为 `W0202` 警告实现（仍无运行时借用检查）。当前实现和能力边界以 [grammar.md](./grammar.md)、[design.md](./design.md) 与测试为准。

## 1. Design Philosophy

Zynx combines C++'s **zero-overhead deterministic memory model** with Java's **clean single-inheritance + multi-interface hierarchy**:

- **Value AND Heap Allocation**: A `class` value can live on the stack/inline (`Point p = Point(1, 2);`, deterministic RAII destruction on scope exit) OR on the heap (`*Point p = new Point(1, 2); ... delete p;`).
- **Single Class Inheritance + Multi-Interface**: `class Derived : Base, IComparable, IPrintable { ... }` (at most one base `class`, zero or more `interface`s). No C++ diamond virtual-base-pointer complexity.
- **Explicit Virtuality & Overrides**: Methods are non-virtual (direct call) by default; `virtual` introduces a vtable slot, `override` overrides an inherited virtual method (checked by sema).

## 2. Memory Layout

### 2.1 Non-Polymorphic Class (no `virtual` methods and no `interface`s)

Identical layout to `struct` (zero vtable overhead):
```text
[ base fields (if any) ... | derived fields ... ]
```

### 2.2 Polymorphic Class (has `virtual` methods, base is polymorphic, or implements an `interface`)

First 8 bytes at offset `0` hold a read-only pointer `__vptr` to the static class vtable:
```text
offset 0 : *VTable __vptr
offset 8 : [ base fields ... ]
offset N : [ derived fields ... ]
```

Static `VTable` layout (in `.rodata` / `__const`):
```text
slot 0 : *TypeInfo type_info     // canonical name, base TypeInfo*, interface table ptr, type_id hash
slot 1 : *void     dtor_fn       // virtual destructor ~Class(*Self) (null if trivial)
slot 2 : *void     vmethod_0     // base virtual methods in declaration order
...
slot K : *void     vmethod_{K-2} // derived virtual methods
```

`TypeInfo` layout:
```text
offset 0  : int       type_id        // FNV-1a / SHA-256 truncated 64-bit fast-path hash of canonical name
offset 8  : *u8       name_ptr       // NUL-terminated canonical qualified name ("mod::Class<int>")
offset 16 : int       name_len
offset 24 : *TypeInfo base_type      // null for root class
offset 32 : int       iface_count
offset 40 : *ITable   ifaces         // sorted array of { *TypeInfo iface_type, *void* methods }
```

**ODR & Cross-Module RTTI Rule**:
- `is` and `as` compare `TypeInfo` pointers first (fast path), falling back to `(type_id == other.type_id && name == other.name)` across dynamic libraries / `.zp` boundaries so duplicate `TypeInfo` records never fail RTTI checks and 64-bit hash collisions cannot cause false positives.
- `zxdb` inspects `__vptr[0]` (`TypeInfo.name_ptr`) only as a dynamic-type discovery hint, then resolves all field offsets and types from standard DWARF DIEs.

### 2.3 Interface Fat Pointer (`interface I`)

An interface reference (value of type `I` or `*I`) is a 16-byte fat pointer:
```text
offset 0 : *void data_ptr   // pointer to concrete object instance
offset 8 : *void itable_ptr // pointer to static method table for (ConcreteClass, I)
```

Converting `*Concrete` -> `I` is $O(1)$ static table lookup at compile time; dynamic `*Base` -> `I` (`x as I`) searches `Base.__vptr->type_info->ifaces`.

## 3. Copy, Move, and Object Slicing Rules

1. **Stack value assignment (`Derived d = ...; Base b = d;`)**:
   - **Object slicing is forbidden for polymorphic classes by default** (`E0230`): assigning a `Derived` value directly to a `Base` value variable is a compile-time error because it would truncate derived fields and rewrite `__vptr`.
   - Polymorphism operates through pointers (`*Base b = &d;` or `*Base b = new Derived(...);`) or interface fat pointers (`I iface = &d;`).
2. **Copy semantics**:
   - Classes without a custom destructor (`~Class`) and with trivially copyable fields are bitwise-copyable (`Copy`), resetting `__vptr` to the target static type if needed.
   - Classes defining a custom destructor `~Class` should be treated as **non-copyable (move-only)** by callers: share them through pointers or library `Rc<T>`/`Arc<T>` rather than copying by value (to prevent double-free of owned handles). **Explicit copy constructors are not implemented yet** and are left as a future design goal.
3. **Value-object virtual calls**:
   - Calling a `virtual` method on a value variable whose concrete type is statically known (`Derived d; d.speak();`) is **devirtualized** at compile time to a direct call (`Derived::speak(&d)`).
   - Calling via pointer (`*Base b; b.speak();`) dispatches through `b.__vptr[slot]`.

## 4. Construction, `new`/`delete`, and Destruction Order

### 4.1 Constructors & `super(...)`

- Base constructor runs **before** derived field initializers and derived constructor body (`super(args...)`).
- During `Base`'s constructor, `__vptr` points to `Base`'s vtable (C++ rule — prevents calling uninitialized derived overrides); upon entering `Derived`'s constructor body, `__vptr` is updated to `Derived`'s vtable.

### 4.2 `new` and `delete`

- `new T(args...)`: allocates `sizeof(T)` bytes via runtime `alloc`, zero-initializes storage, sets `__vptr`, runs constructor `T(this, args...)`, returns `*T`.
- `delete p`:
  - If `p == null`: **guaranteed safe no-op** (matches C++ `delete nullptr`).
  - If `p != null`: invokes virtual destructor `p.__vptr->dtor_fn(p)` (if polymorphic) or static `~T(p)`, then calls `free(p as *u8)`.
  - **Double-delete & UAF diagnostics**: Compile-time conservative `may-be-freed` checking (`E0244` double delete / `E0245` use-after-delete) runs across straight-line code and merged `if`/`else`/`match` branches (without pointer-alias tracking). **Runtime `-g` memory poisoning / freed-header checks are not implemented yet**; user code is advised to prefer stack RAII or null out pointers after `delete`.

### 4.3 Destruction vs `defer` / `goto` / `break` / `continue` / `return`

Local class instances with destructors follow **strict reverse-declaration LIFO order**, unified with `defer` on the same lexical scope stack:

- Within a single lexical block `{ ClassA a; defer f(); ClassB b; }`, exit order is: `~ClassB(&b)` -> `f()` -> `~ClassA(&a)`.
- `return`: runs all active destructors and `defer`s from innermost scope to function root, **after** evaluating the return expression into the return slot.
- `break` / `continue`: runs destructors and `defer`s of scopes strictly inside the target loop.
- `goto label`:
  - Jumping **out** of scopes runs destructors and `defer`s for all exited scopes in LIFO order.
  - Jumping **into** a nested scope（如跳过局部 `class` 声明）是编译期错误，按 `defer` 规则报 `E0214`/`E0218`（不是 `E0220`；`E0220` 专用于 `main` 入口缺失/签名错误）。

## 5. `this` Lifetime & Closures

- Inside any instance method, `this` has type `*Self` (non-null pointer to the receiver).
- Capturing `this` in a non-escaping closure is allowed directly.
- Capturing `this` in an **escaping closure** (returned from a function/method, assigned to a field/index/global/outer variable, or stored in a composite literal, including forwarding via a local closure variable) emits compiler warning `W0202` because `this` is a raw borrowed pointer; if the stack receiver is destroyed before the closure runs, dereferencing `this` is undefined behavior (same as C++ `[this]`).

## 6. Visibility & Static Members

- Member visibility modifiers: `pub` (accessible everywhere), `protected` (accessible in class and subclasses), `private` (default inside `class`, accessible only inside the declaring class).
- `static` fields live in `.data` (initialized before `main` in module order) and `static` methods have no `this` parameter (`ClassName::method(...)`).
- Access syntax: `obj.field`, `obj.method(...)`, `ptr.field` / `ptr.method(...)` (auto-deref consistent with existing Zynx `*Struct` rules), `ClassName::static_member`.

## 7. Generic Classes

- `class Box<T> : IClone { T value; ... }` is monomorphized per concrete type argument tuple (`Box<int>`, `Box<str>`).
- Each monomorphization emits its own weak/COMDAT `VTable`, `TypeInfo` (canonical name `"mod::Box<int>"`), and interface `ITable` entries.
- Generic virtual methods (`virtual fn f<U>(...)`) are **disallowed** (`E0231`) because vtable size must be fixed at class definition time.
