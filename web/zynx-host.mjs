// Zynx WebAssembly Host Runtime (`web/zynx-host.mjs`).
// Zero-dependency ES module implementing:
//   - `zynx_env_v1` imports (browser/Node direct host ABI)
//   - `wasi_snapshot_preview1` shim (for running WASI modules inside browsers)
//   - In-memory virtual filesystem (supports preloading `std/` and source files)
//   - `ZynxExit` exception unwinding for `exit_proc(code)`

export class ZynxExit extends Error {
    constructor(code) {
        super(`zynx process exited with code ${code}`);
        this.name = "ZynxExit";
        this.exitCode = code | 0;
    }
}

const enc = new TextEncoder();
const dec = new TextDecoder("utf-8", { fatal: false });

export class ZynxVfs {
    constructor() {
        this.files = new Map(); // normalized path -> Uint8Array
        this.dirs = new Set(["/"]);
        this.cwd = "/";
        this.nextFd = 1;
        this.openDirs = new Map(); // handle -> { entries: string[], index: number }
    }

    norm(raw) {
        let p = String(raw || "").replace(/\\/g, "/");
        if (!p.startsWith("/")) {
            p = (this.cwd.endsWith("/") ? this.cwd : this.cwd + "/") + p;
        }
        const parts = p.split("/");
        const out = [];
        for (const seg of parts) {
            if (!seg || seg === ".") continue;
            if (seg === "..") {
                if (out.length > 0) out.pop();
            } else {
                out.push(seg);
            }
        }
        return "/" + out.join("/");
    }

    ensureParent(path) {
        const idx = path.lastIndexOf("/");
        if (idx <= 0) return;
        const dir = path.slice(0, idx);
        const parts = dir.split("/").filter(Boolean);
        let cur = "";
        for (const seg of parts) {
            cur += "/" + seg;
            this.dirs.add(cur);
        }
    }

    writeFile(path, content) {
        const np = this.norm(path);
        const bytes = typeof content === "string" ? enc.encode(content) : new Uint8Array(content);
        this.ensureParent(np);
        this.files.set(np, bytes);
        return true;
    }

    appendFile(path, content) {
        const np = this.norm(path);
        const add = typeof content === "string" ? enc.encode(content) : new Uint8Array(content);
        const prev = this.files.get(np);
        if (!prev) {
            this.ensureParent(np);
            this.files.set(np, add);
            return true;
        }
        const merged = new Uint8Array(prev.length + add.length);
        merged.set(prev, 0);
        merged.set(add, prev.length);
        this.files.set(np, merged);
        return true;
    }

    readFile(path) {
        return this.files.get(this.norm(path)) || null;
    }

    exists(path) {
        const np = this.norm(path);
        return this.files.has(np) || this.dirs.has(np);
    }

    isFile(path) {
        return this.files.has(this.norm(path));
    }

    isDir(path) {
        return this.dirs.has(this.norm(path));
    }

    removeFile(path) {
        return this.files.delete(this.norm(path));
    }

    rename(oldP, newP) {
        const a = this.norm(oldP);
        const b = this.norm(newP);
        const data = this.files.get(a);
        if (!data) return false;
        this.ensureParent(b);
        this.files.set(b, data);
        this.files.delete(a);
        return true;
    }

    mkdir(path) {
        const np = this.norm(path);
        this.ensureParent(np);
        this.dirs.add(np);
        return true;
    }

    rmdir(path) {
        const np = this.norm(path);
        if (np === "/") return false;
        return this.dirs.delete(np);
    }

    openDir(path) {
        const np = this.norm(path);
        if (!this.dirs.has(np)) return -1;
        const prefix = np === "/" ? "/" : np + "/";
        const names = new Set();
        for (const f of this.files.keys()) {
            if (f.startsWith(prefix)) {
                const rest = f.slice(prefix.length);
                const slash = rest.indexOf("/");
                names.add(slash >= 0 ? rest.slice(0, slash) : rest);
            }
        }
        for (const d of this.dirs) {
            if (d !== np && d.startsWith(prefix)) {
                const rest = d.slice(prefix.length);
                const slash = rest.indexOf("/");
                names.add(slash >= 0 ? rest.slice(0, slash) : rest);
            }
        }
        const entries = Array.from(names).sort();
        const h = this.nextFd++;
        this.openDirs.set(h, { entries, index: 0 });
        return h;
    }

    dirNext(handle) {
        const st = this.openDirs.get(handle);
        if (!st) return { status: -1, bytes: null };
        if (st.index >= st.entries.length) return { status: 0, bytes: null };
        const name = st.entries[st.index++];
        return { status: 1, bytes: enc.encode(name) };
    }

    closeDir(handle) {
        this.openDirs.delete(handle);
    }

    chdir(path) {
        const np = this.norm(path);
        if (!this.dirs.has(np)) return false;
        this.cwd = np;
        return true;
    }
}

export function createZynxHost(options = {}) {
    const args = options.args ? options.args.map(String) : ["zynx.wasm"];
    const env = options.env ? { ...options.env } : {};
    const isWinHost = typeof process !== "undefined" && process.platform === "win32";
    const envLower = new Map();
    if (isWinHost) {
        for (const [ek, ev] of Object.entries(env)) {
            envLower.set(ek.toLowerCase(), ev);
        }
    }
    const lookupEnv = (k) => {
        if (Object.prototype.hasOwnProperty.call(env, k)) return env[k];
        if (isWinHost) {
            const lk = k.toLowerCase();
            if (envLower.has(lk)) return envLower.get(lk);
        }
        return undefined;
    };
    const vfs = options.vfs || new ZynxVfs();
    const stdinBytes = options.stdin ? (typeof options.stdin === "string" ? enc.encode(options.stdin) : new Uint8Array(options.stdin)) : new Uint8Array(0);
    let stdinPos = 0;
    const onStdout = options.onStdout || ((chunk) => {});
    const onStderr = options.onStderr || ((chunk) => {});
    const startNs = BigInt(Math.floor(performance.now() * 1e6));

    let instance = null;
    const memU8 = () => new Uint8Array(instance.exports.memory.buffer);
    const memDV = () => new DataView(instance.exports.memory.buffer);
    const readStr = (ptr, len) => dec.decode(memU8().subarray(ptr, ptr + len));

    const writeBytes = (fd, bytes) => {
        if (fd === 1) onStdout(bytes);
        else if (fd === 2) onStderr(bytes);
    };

    const zynx_env_v1 = {
        write(fd, ptr, len) {
            if (len > 0) writeBytes(fd, memU8().slice(ptr, ptr + len));
        },
        read(fd, ptr, cap) {
            if (fd !== 0 || cap <= 0 || stdinPos >= stdinBytes.length) return 0;
            const n = Math.min(cap, stdinBytes.length - stdinPos);
            memU8().set(stdinBytes.subarray(stdinPos, stdinPos + n), ptr);
            stdinPos += n;
            return n;
        },
        exit(code) {
            throw new ZynxExit(code | 0);
        },
        args_count() {
            return args.length | 0;
        },
        arg_len(i) {
            if (i < 0 || i >= args.length) return -1;
            return enc.encode(args[i]).length | 0;
        },
        arg_copy(i, ptr, cap) {
            if (i < 0 || i >= args.length) return;
            const b = enc.encode(args[i]);
            memU8().set(b.subarray(0, cap), ptr);
        },
        env_len(kptr, klen) {
            const k = readStr(kptr, klen);
            const v = lookupEnv(k);
            if (v === undefined) return -1;
            return enc.encode(String(v)).length | 0;
        },
        env_copy(kptr, klen, ptr, cap) {
            const k = readStr(kptr, klen);
            const v = lookupEnv(k);
            if (v === undefined) return;
            const b = enc.encode(String(v));
            memU8().set(b.subarray(0, cap), ptr);
        },
        clock_ns() {
            const now = BigInt(Math.floor(performance.now() * 1e6));
            return now >= startNs ? now - startNs : 0n;
        },
        sleep_ms(_ms) {
            // Non-blocking fallback on browser main thread.
        },
        fs_read_len(pptr, plen) {
            const data = vfs.readFile(readStr(pptr, plen));
            return data ? data.length | 0 : -1;
        },
        fs_read(pptr, plen, dst, cap) {
            const data = vfs.readFile(readStr(pptr, plen));
            if (!data) return;
            memU8().set(data.subarray(0, cap), dst);
        },
        fs_write(pptr, plen, cptr, clen) {
            return vfs.writeFile(readStr(pptr, plen), memU8().slice(cptr, cptr + clen)) ? 1 : 0;
        },
        fs_append(pptr, plen, cptr, clen) {
            return vfs.appendFile(readStr(pptr, plen), memU8().slice(cptr, cptr + clen)) ? 1 : 0;
        },
        fs_exists(pptr, plen) {
            return vfs.exists(readStr(pptr, plen)) ? 1 : 0;
        },
        fs_size(pptr, plen) {
            const data = vfs.readFile(readStr(pptr, plen));
            return data ? BigInt(data.length) : -1n;
        },
        fs_remove(pptr, plen) {
            return vfs.removeFile(readStr(pptr, plen)) ? 1 : 0;
        },
        fs_rename(optr, olen, nptr, nlen) {
            return vfs.rename(readStr(optr, olen), readStr(nptr, nlen)) ? 1 : 0;
        },
        is_dir(pptr, plen) {
            return vfs.isDir(readStr(pptr, plen)) ? 1 : 0;
        },
        is_file(pptr, plen) {
            return vfs.isFile(readStr(pptr, plen)) ? 1 : 0;
        },
        is_symlink(_pptr, _plen) {
            return 0;
        },
        mkdir(pptr, plen) {
            return vfs.mkdir(readStr(pptr, plen)) ? 1 : 0;
        },
        rmdir(pptr, plen) {
            return vfs.rmdir(readStr(pptr, plen)) ? 1 : 0;
        },
        dir_open(pptr, plen) {
            return vfs.openDir(readStr(pptr, plen)) | 0;
        },
        dir_next_len(handle, statusPtr) {
            const res = vfs.dirNext(handle);
            memDV().setBigInt64(statusPtr, BigInt(res.status), true);
            if (res.status !== 1 || !res.bytes) return -1;
            const st = vfs.openDirs.get(handle);
            st._last = res.bytes;
            return res.bytes.length | 0;
        },
        dir_next_copy(handle, dst, cap) {
            const st = vfs.openDirs.get(handle);
            if (!st || !st._last) return;
            memU8().set(st._last.subarray(0, cap), dst);
            st._last = null;
        },
        dir_close(handle) {
            vfs.closeDir(handle);
        },
        getcwd_len(okPtr) {
            const b = enc.encode(vfs.cwd);
            memU8()[okPtr] = 1;
            return b.length | 0;
        },
        getcwd_copy(dst, cap) {
            const b = enc.encode(vfs.cwd);
            memU8().set(b.subarray(0, cap), dst);
        },
        chdir(pptr, plen) {
            return vfs.chdir(readStr(pptr, plen)) ? 1 : 0;
        },
    };

    const wasi_snapshot_preview1 = {
        fd_write(fd, iovs, iovsLen, nwrittenPtr) {
            const dv = memDV();
            const u8 = memU8();
            let total = 0;
            for (let i = 0; i < iovsLen; i++) {
                const ptr = dv.getUint32(iovs + i * 8, true);
                const len = dv.getUint32(iovs + i * 8 + 4, true);
                if (len > 0) writeBytes(fd, u8.slice(ptr, ptr + len));
                total += len;
            }
            dv.setUint32(nwrittenPtr, total, true);
            return 0;
        },
        fd_read(fd, iovs, iovsLen, nreadPtr) {
            const dv = memDV();
            const u8 = memU8();
            let total = 0;
            if (fd === 0) {
                for (let i = 0; i < iovsLen; i++) {
                    const ptr = dv.getUint32(iovs + i * 8, true);
                    const cap = dv.getUint32(iovs + i * 8 + 4, true);
                    const n = Math.min(cap, stdinBytes.length - stdinPos);
                    if (n <= 0) break;
                    u8.set(stdinBytes.subarray(stdinPos, stdinPos + n), ptr);
                    stdinPos += n;
                    total += n;
                }
            }
            dv.setUint32(nreadPtr, total, true);
            return 0;
        },
        proc_exit(code) {
            throw new ZynxExit(code | 0);
        },
        args_sizes_get(argcPtr, bufSizePtr) {
            const dv = memDV();
            let total = 0;
            for (const a of args) total += enc.encode(a).length + 1;
            dv.setUint32(argcPtr, args.length, true);
            dv.setUint32(bufSizePtr, total, true);
            return 0;
        },
        args_get(argvPtr, bufPtr) {
            const dv = memDV();
            const u8 = memU8();
            let off = bufPtr;
            for (let i = 0; i < args.length; i++) {
                dv.setUint32(argvPtr + i * 4, off, true);
                const b = enc.encode(args[i]);
                u8.set(b, off);
                off += b.length;
                u8[off++] = 0;
            }
            return 0;
        },
        clock_time_get(_id, _prec, timePtr) {
            const ns = zynx_env_v1.clock_ns();
            memDV().setBigUint64(timePtr, ns, true);
            return 0;
        },
    };

    const imports = { zynx_env_v1, wasi_snapshot_preview1, ...(options.extraImports || {}) };

    return {
        vfs,
        imports,
        attach(inst) {
            instance = inst;
        },
        async instantiate(wasmBytes) {
            if (wasmBytes instanceof WebAssembly.Module) {
                instance = await WebAssembly.instantiate(wasmBytes, imports);
                return instance;
            }
            const { instance: inst } = await WebAssembly.instantiate(wasmBytes, imports);
            instance = inst;
            return inst;
        },
        run() {
            if (!instance) throw new Error("module not instantiated");
            if (typeof instance.exports._start !== "function") return 0;
            try {
                instance.exports._start();
                return 0;
            } catch (e) {
                if (e instanceof ZynxExit) return e.exitCode;
                throw e;
            }
        },
        get exports() {
            return instance ? instance.exports : null;
        },
    };
}
