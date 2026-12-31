# 架构决策记录 002：Zynx 混合对象模型（`class` 与 `interface`）

- **状态**：已接受的设计记录（核心特性已于 Zynx v0.1.0 实现）
- **日期**：2026-12-13
- **范围**：`class`、`interface`、继承、`new`/`delete`、析构函数（`~Class`）、虚分派、运行时类型信息（`is`/`as`）、泛型

> **阅读提示**：本记录定义混合对象模型的设计目标。`class`/`interface`、单继承、`virtual`/`override`、`new`/`delete`、`~Class` 与 RAII 后进先出析构、泛型 `class`、`is`/`as` 等核心已在 v0.1.0 实现并通过测试；下列条目仍属于**未实现的设计目标**，请勿当作当前行为依据：调试构建下的运行时 `delete` 内存毒化/释放头检测、显式拷贝构造函数。逃逸闭包捕获裸 `this` 的检查最初在 `v0.2.3` 作为 `W0202` 警告落地，后续已于 `v0.6.1` 系列升级为硬错误 `E0254`（仍无运行时借用检查）。当前实现与能力边界以 [grammar.md](./grammar.md)、[design.md](./design.md) 与测试为准。

## 1. 设计理念

Zynx 结合了 C++ 的**零开销确定性内存模型**与 Java 的**单继承 + 多接口层次结构**：

- **值与堆双重分配**：`class` 实例既可驻留在栈上/内联存储中（`Point p = Point(1, 2);`，离开作用域时按 RAII 确定性析构），也可分配在堆上（`*Point p = new Point(1, 2); ... delete p;`）。
- **类单继承 + 多接口**：`class Derived : Base, IComparable, IPrintable { ... }`（至多一个基类 `class`，零个或多个接口 `interface`），避免 C++ 菱形虚基类指针的复杂性。
- **显式虚方法与覆写**：方法默认为非虚直接调用；`virtual` 引入虚表槽位，`override` 覆写继承的虚方法（由语义分析器校验）。

## 2. 内存布局

### 2.1 非多态类（无 `virtual` 方法且未实现任何 `interface`）

布局与 `struct` 完全一致（零虚表开销）：

```text
[ 基类字段（若有） ... | 派生类字段 ... ]
```

### 2.2 多态类（含 `virtual` 方法、基类是多态类，或实现了 `interface`）

偏移 `0` 处的前 8 字节存放指向静态类虚表的只读指针 `__vptr`：

```text
offset 0 : *VTable __vptr
offset 8 : [ 基类字段 ... ]
offset N : [ 派生类字段 ... ]
```

静态 `VTable` 布局（位于 `.rodata` / `__const`）：

```text
slot 0 : *TypeInfo type_info     // 规范名、基类 TypeInfo*、接口表指针、type_id 哈希
slot 1 : *void     dtor_fn       // 虚析构函数 ~Class(*Self)（无自定义析构时为 null）
slot 2 : *void     vmethod_0     // 按声明顺序排列的基类虚方法
...
slot K : *void     vmethod_{K-2} // 派生类新增虚方法
```

`TypeInfo` 布局：

```text
offset 0  : int       type_id        // 规范全限定名的 64 位快速路径哈希（FNV-1a / SHA-256 截断）
offset 8  : *u8       name_ptr       // 以 NUL 结尾的规范全限定名（如 "mod::Class<int>"）
offset 16 : int       name_len
offset 24 : *TypeInfo base_type      // 根类为 null
offset 32 : int       iface_count
offset 40 : *ITable   ifaces         // 排序数组：{ *TypeInfo iface_type, *void* methods }
```

**单一定义规则与跨模块运行时类型检查**：

- `is` 与 `as` 优先比较 `TypeInfo` 指针（快速路径），跨动态库或 `.zp` 边界时回退比较 `(type_id == other.type_id && name == other.name)`，避免重复 `TypeInfo` 导致检查失败或 64 位哈希碰撞产生误判。
- `zxdb` 仅把 `__vptr[0]`（`TypeInfo.name_ptr`）当作动态类型发现提示，所有字段偏移与类型仍从标准 DWARF DIE 解析。

### 2.3 接口胖指针（`interface I`）

接口引用（类型 `I` 或 `*I` 的值）为 16 字节胖指针：

```text
offset 0 : *void data_ptr   // 指向具体对象实例
offset 8 : *void itable_ptr // 指向 (具体类, I) 的静态方法表
```

`*Concrete` → `I` 的转换在编译期为 $O(1)$ 静态查表；动态 `*Base` → `I`（`x as I`）查找 `Base.__vptr->type_info->ifaces`。

## 3. 拷贝、移动与对象切片规则

1. **栈值赋值（`Derived d = ...; Base b = d;`）**：
   - **默认禁止多态类对象切片**（`E0230`）：将 `Derived` 值直接赋给 `Base` 值变量属于编译期错误，因为这会截断派生字段并改写 `__vptr`。
   - 多态通过指针（`*Base b = &d;` 或 `*Base b = new Derived(...);`）或接口胖指针（`I iface = &d;`）进行。
2. **拷贝语义**：
   - 未定义自定义析构函数 `~Class` 且字段均可平凡拷贝的类支持按位拷贝（`Copy`），必要时将 `__vptr` 重置为目标静态类型。
   - 定义了自定义析构函数 `~Class` 的类为**仅可移动类型**：默认禁止按值拷贝或捕获（未标注 `@allow("copy")` 报 `E0248`），移动后再次使用报 `E0252`；需共享时应使用指针或库级 `Rc<T>`/`Arc<T>`，避免重复释放所持资源。**显式拷贝构造函数尚未实现**，保留为后续设计目标。
3. **值对象虚调用**：
   - 在静态类型已知的具体值变量上调用 `virtual` 方法（`Derived d; d.speak();`）会在编译期**去虚化**为直接调用（`Derived::speak(&d)`）。
   - 通过指针调用（`*Base b; b.speak();`）经由 `b.__vptr[slot]` 分派。

## 4. 构造、`new`/`delete` 与析构顺序

### 4.1 构造函数与 `super(...)`

- 基类构造函数在派生类字段初始化器与派生类构造函数体之前运行（`super(args...)`）。
- 在 `Base` 构造函数执行期间，`__vptr` 指向 `Base` 虚表（遵循 C++ 规则，防止调用尚未初始化的派生类覆写方法）；进入 `Derived` 构造函数体时，`__vptr` 更新为 `Derived` 虚表。

### 4.2 `new` 与 `delete`

- `new T(args...)`：经运行时 `alloc` 分配 `sizeof(T)` 字节，清零初始化后设置 `__vptr`，执行构造函数 `T(this, args...)` 并返回 `*T`。
- `delete p`：
  - 若 `p == null`：**保证安全空操作**（与 C++ `delete nullptr` 一致）。
  - 若 `p != null`：调用虚析构函数 `p.__vptr->dtor_fn(p)`（多态类）或静态 `~T(p)`，再调用 `free(p as *u8)`。
  - **重复释放与释放后使用诊断**：编译期在直线路径以及 `if`/`else`/`match` 分支合并后执行保守的“可能已释放”检查（`E0244` 重复释放 / `E0245` 释放后使用，不追踪指针别名）。**运行时 `-g` 内存毒化/释放头检测尚未实现**，建议优先使用栈上 RAII 或在 `delete` 后将指针置空。

### 4.3 析构与 `defer` / `goto` / `break` / `continue` / `return`

带析构函数的局部类实例与 `defer` 共享同一词法作用域栈，严格遵循**声明逆序（后进先出）**：

- 在单个词法块 `{ ClassA a; defer f(); ClassB b; }` 中，退出顺序为：`~ClassB(&b)` → `f()` → `~ClassA(&a)`。
- `return`：先将返回表达式求值写入返回槽，再从最内层作用域到函数根部执行所有活跃析构与 `defer`。
- `break` / `continue`：仅执行严格位于目标循环内部作用域的析构与 `defer`。
- `goto label`：
  - **跳出**作用域时，按后进先出顺序执行所有被退出作用域的析构与 `defer`。
  - **跳入**嵌套作用域（如跳过局部 `class` 声明）属于编译期错误，按 `defer` 规则报 `E0214`/`E0218`（而非 `E0220`；`E0220` 专用于 `main` 入口缺失或签名错误）。

## 5. `this` 生命周期与闭包

- 在任意实例方法内，`this` 的类型为 `*Self`（指向接收者的非空指针）。
- 允许在非逃逸闭包中直接捕获 `this`。
- 若闭包捕获裸 `this` 并逃逸出当前方法（函数/方法返回、赋给字段/下标/全局/外层变量、存入复合字面量，或经局部闭包变量、`match`/聚合体/`as` 包装转出），编译器将直接拒绝并报硬错误 **`E0254`**（早期 `v0.2.3` 为警告 `W0202`，`v0.6.1` 系列已升级为硬错误），防止栈对象销毁后解引用悬垂指针。

## 6. 可见性与静态成员

- 成员可见性修饰符：`pub`（处处可访问）、`protected`（当前类及子类可访问）、`private`（`class` 内默认，仅声明类内部可访问）。
- `static` 字段位于 `.data` 段（在 `main` 前按模块顺序初始化），`static` 方法不含 `this` 参数（通过 `ClassName::method(...)` 调用）。
- 访问语法：`obj.field`、`obj.method(...)`、`ptr.field` / `ptr.method(...)`（自动解引用规则与 Zynx `*Struct` 一致）、`ClassName::static_member`。

## 7. 泛型类

- `class Box<T> : IClone { T value; ... }` 按具体类型实参元组进行单态化（如 `Box<int>`、`Box<str>`）。
- 每个单态化实例各自生成对应的 `VTable`、`TypeInfo`（规范名 `"mod::Box<int>"`）与接口 `ITable` 条目。
- **禁止泛型虚方法**（`virtual fn f<U>(...)`，报 `E0231`），以确保虚表大小在类定义时固定。
