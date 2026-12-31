// Dedicated Web Worker for Zynx Browser Playground (`web/playground/worker.mjs`).
// Runs both `zynxc.wasm` compilation and user `app.wasm` execution off the main thread
// so infinite loops can be interrupted cleanly via `worker.terminate()`.

import { createZynxHost, ZynxVfs } from "../zynx-host.mjs";

const dec = new TextDecoder("utf-8", { fatal: false });
const MAX_OUTPUT_BYTES = 256 * 1024;
const VALID_OPTS = new Set(["-O0", "-O1", "-O2", "-O3"]);

let compilerModule = null;
let compilerBytesLen = 0;
let stdFiles = null;
let loadPromise = null;

function post(msg) {
    self.postMessage(msg);
}

async function compileCompilerFromUrl(url) {
    const resp = await fetch(url);
    if (!resp.ok) throw new Error(`加载 zynxc.wasm 失败：HTTP ${resp.status}`);
    if (typeof WebAssembly.compileStreaming === "function") {
        try {
            const lenHeader = Number(resp.headers.get("content-length") || 0);
            const mod = await WebAssembly.compileStreaming(resp.clone());
            if (!lenHeader) {
                const buf = await resp.arrayBuffer();
                return { mod, bytesLen: buf.byteLength };
            }
            if (resp.body && typeof resp.body.cancel === "function") {
                resp.body.cancel().catch(() => {});
            }
            return { mod, bytesLen: lenHeader };
        } catch {
            // Fallback when server lacks `application/wasm` MIME type.
        }
    }
    const buf = await resp.arrayBuffer();
    const mod = await WebAssembly.compile(buf);
    return { mod, bytesLen: buf.byteLength };
}

async function ensureAssets(seed) {
    if (seed) {
        if (!compilerModule && seed.compilerModule instanceof WebAssembly.Module) {
            compilerModule = seed.compilerModule;
            compilerBytesLen = seed.compilerBytesLen | 0;
        }
        if (!stdFiles && seed.stdFiles && typeof seed.stdFiles === "object") {
            stdFiles = seed.stdFiles;
        }
    }
    if (compilerModule && stdFiles) {
        return { fromCache: true };
    }
    if (!loadPromise) {
        loadPromise = (async () => {
            post({ type: "status", stage: "loading", message: "正在加载并编译 zynxc.wasm…" });
            const tasks = [];
            if (!compilerModule) {
                tasks.push(
                    compileCompilerFromUrl("./zynxc.wasm").then((res) => {
                        compilerModule = res.mod;
                        compilerBytesLen = res.bytesLen;
                    }),
                );
            }
            if (!stdFiles) {
                tasks.push(
                    fetch("./std-bundle.json").then(async (resp) => {
                        if (!resp.ok) throw new Error(`加载 std-bundle.json 失败：HTTP ${resp.status}`);
                        stdFiles = await resp.json();
                    }),
                );
            }
            await Promise.all(tasks);
            try {
                post({
                    type: "cache",
                    compilerModule,
                    compilerBytesLen,
                    stdFiles,
                });
            } catch {
                // If structured cloning of WebAssembly.Module fails, still share stdFiles.
                post({
                    type: "cache",
                    compilerBytesLen,
                    stdFiles,
                });
            }
        })().finally(() => {
            loadPromise = null;
        });
    }
    await loadPromise;
    return { fromCache: false };
}

function mountStd(vfs) {
    for (const [rel, content] of Object.entries(stdFiles)) {
        vfs.writeFile(`/std/${rel}`, content);
    }
}

function makeOutputCollector(id, phase) {
    let total = 0;
    let truncated = false;
    let stdout = "";
    let stderr = "";
    const push = (stream, bytes) => {
        if (truncated || !bytes || bytes.length === 0) return;
        let slice = bytes;
        if (total + slice.length > MAX_OUTPUT_BYTES) {
            const keep = Math.max(0, MAX_OUTPUT_BYTES - total);
            slice = slice.subarray(0, keep);
            truncated = true;
        }
        total += slice.length;
        const text = dec.decode(slice);
        if (text) {
            if (stream === "stdout") stdout += text;
            else stderr += text;
            post({ type: "stream", id, phase, stream, text });
        }
        if (truncated) {
            const note = "\n…（输出超过 256 KiB，已截断）\n";
            stderr += note;
            post({ type: "stream", id, phase, stream: "stderr", text: note });
        }
    };
    return {
        onStdout: (b) => push("stdout", b),
        onStderr: (b) => push("stderr", b),
        get stdout() { return stdout; },
        get stderr() { return stderr; },
        get truncated() { return truncated; },
    };
}

async function handleRun(msg) {
    const id = msg.id;
    const optLevel = VALID_OPTS.has(msg.optLevel) ? msg.optLevel : "-O2";
    const source = String(msg.source ?? "");
    const stdin = String(msg.stdin ?? "");
    const userArgs = Array.isArray(msg.args) ? msg.args.map(String) : [];

    try {
        const assetInfo = await ensureAssets(msg.seed);
        post({
            type: "status",
            stage: "compiling",
            message: assetInfo.fromCache ? "编译中（模块已缓存）…" : "编译中…",
            compilerBytesLen,
        });

        const t0 = performance.now();
        const vfs = new ZynxVfs();
        mountStd(vfs);
        vfs.writeFile("/main.zx", source);

        const compOut = makeOutputCollector(id, "compile");
        const compHost = createZynxHost({
            args: ["zynxc", "build", "--std-dir", "/std", "--target", "wasm32-browser", optLevel, "/main.zx", "-o", "/out.wasm"],
            vfs,
            onStdout: compOut.onStdout,
            onStderr: compOut.onStderr,
        });
        await compHost.instantiate(compilerModule);
        const compCode = compHost.run();
        const t1 = performance.now();

        if (compCode !== 0) {
            post({
                type: "done",
                id,
                phase: "compile",
                ok: false,
                exitCode: compCode,
                compileMs: t1 - t0,
                runMs: 0,
                wasmSize: 0,
                stdout: compOut.stdout,
                stderr: compOut.stderr,
                truncated: compOut.truncated,
                compilerBytesLen,
                fromCache: assetInfo.fromCache,
            });
            return;
        }

        const appBytes = vfs.readFile("/out.wasm");
        if (!appBytes) {
            post({
                type: "done",
                id,
                phase: "compile",
                ok: false,
                exitCode: 1,
                compileMs: t1 - t0,
                runMs: 0,
                wasmSize: 0,
                stdout: compOut.stdout,
                stderr: compOut.stderr || "编译未生成 /out.wasm",
                truncated: compOut.truncated,
                compilerBytesLen,
                fromCache: assetInfo.fromCache,
            });
            return;
        }

        if (compOut.stderr && !compOut.stderr.endsWith("\n")) {
            post({ type: "stream", id, phase: "compile", stream: "stderr", text: "\n" });
        }

        post({
            type: "status",
            stage: "running",
            message: "运行中…",
            compilerBytesLen,
        });

        const runOut = makeOutputCollector(id, "run");
        const appHost = createZynxHost({
            args: ["app.wasm", ...userArgs],
            stdin,
            onStdout: runOut.onStdout,
            onStderr: runOut.onStderr,
        });
        await appHost.instantiate(appBytes);
        const appCode = appHost.run();
        const t2 = performance.now();

        post({
            type: "done",
            id,
            phase: "run",
            ok: appCode === 0,
            exitCode: appCode,
            compileMs: t1 - t0,
            runMs: t2 - t1,
            wasmSize: appBytes.length,
            compileWarnings: compOut.stderr,
            stdout: runOut.stdout,
            stderr: runOut.stderr,
            truncated: compOut.truncated || runOut.truncated,
            compilerBytesLen,
            fromCache: assetInfo.fromCache,
        });
    } catch (e) {
        post({
            type: "done",
            id,
            phase: "error",
            ok: false,
            exitCode: -1,
            compileMs: 0,
            runMs: 0,
            wasmSize: 0,
            stdout: "",
            stderr: String(e && e.message ? e.message : e),
            truncated: false,
            compilerBytesLen,
        });
    }
}

self.onmessage = async (ev) => {
    const msg = ev.data;
    if (!msg || typeof msg !== "object") return;
    if (msg.type === "seed") {
        try {
            await ensureAssets(msg.seed);
            post({ type: "status", stage: "ready", message: "已就绪（模块已缓存）", compilerBytesLen });
        } catch (e) {
            post({ type: "error", message: String(e && e.message ? e.message : e) });
        }
        return;
    }
    if (msg.type === "run") {
        await handleRun(msg);
    }
};
