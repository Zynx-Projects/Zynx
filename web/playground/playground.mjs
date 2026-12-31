// Zynx Browser Playground driver (`web/playground/playground.mjs`).
// Features:
//   - Dedicated Web Worker execution with Stop & Timeout (`worker.terminate()`)
//   - Main-thread cache of compiled `WebAssembly.Module` + `std-bundle.json`
//     (survives worker termination after infinite loops; lazy-loaded on first run)
//   - URL `#code=` sharing (raw base64url or deflate-raw `z:`), `?embed=1`, `?autorun=1`
//   - `postMessage` bridge in embed mode for Zynx101 iframe integration

import { buildShareHash, parsePlaygroundParams } from "./codec.mjs";

const PRESETS = {
    hello: `import "std/io/console";

fn main() => int {
    println("Hello from Zynx in the browser!");
    return 0;
}
`,
    fib: `import "std/io/console";

fn fib(int n) => int {
    if n <= 1 { return n; }
    return fib(n - 1) + fib(n - 2);
}

fn main() => int {
    int i = 0;
    while i <= 10 {
        print("fib(");
        print_int(i);
        print(") = ");
        print_int(fib(i));
        print("\\n");
        i += 1;
    }
    return 0;
}
`,
    struct: `import "std/io/console";

struct Point {
    int x;
    int y;
}

fn main() => int {
    Point p = Point { x: 12, y: 30 };
    print("sum = ");
    print_int(p.x + p.y);
    print("\\n");
    return 0;
}
`,
    diag: `import "std/io/console";

fn add(int a, int b) -> int {
    return a + b;
}

fn main() => int {
    print_int(add(1, "oops"));
    return 0;
}
`,
    panic: `import "std/io/console";

fn main() => int {
    str s = "hi";
    print_int(s[9] as int);
    return 0;
}
`,
};

const elSource = document.getElementById("source");
const elStdin = document.getElementById("stdin");
const elOutput = document.getElementById("output");
const elStatus = document.getElementById("compilerStatus");
const elMeta = document.getElementById("runMeta");
const elRunBtn = document.getElementById("runBtn");
const elStopBtn = document.getElementById("stopBtn");
const elShareBtn = document.getElementById("shareBtn");
const elOpt = document.getElementById("optLevel");
const elPreset = document.getElementById("preset");
const elStdinWrap = document.getElementById("stdinWrap");

const DEFAULT_TIMEOUT_SEC = 10;
let timeoutSecSetting = DEFAULT_TIMEOUT_SEC;

let worker = null;
let runSeq = 0;
let activeRunId = 0;
let timeoutTimer = null;
let execTimerStarted = false;
let isEmbed = false;
const LOAD_TIMEOUT_MS = 90000;

// Persisted across worker terminations so stopping a hung loop won't re-download or re-compile zynxc.wasm.
let cachedCompilerModule = null;
let cachedCompilerBytesLen = 0;
let cachedStdFiles = null;

function setStatus(text, cls = "") {
    elStatus.textContent = text;
    elStatus.className = cls;
}

function setMeta(text, cls = "") {
    elMeta.textContent = text;
    elMeta.className = cls;
}

function startExecTimer() {
    if (execTimerStarted || activeRunId === 0) return;
    execTimerStarted = true;
    clearRunTimer();
    const timeoutSec = getTimeoutSec();
    if (timeoutSec > 0) {
        timeoutTimer = setTimeout(() => {
            killWorker(`已超时（>${timeoutSec}s），已强制终止 Worker`);
        }, timeoutSec * 1000);
    }
}

function clearRunTimer() {
    if (timeoutTimer !== null) {
        clearTimeout(timeoutTimer);
        timeoutTimer = null;
    }
}

function setRunningUI(running) {
    elRunBtn.disabled = running;
    elStopBtn.disabled = !running;
}

function formatCacheLabel() {
    if (!cachedCompilerModule && !cachedStdFiles) return "未加载（点击运行后按需加载）";
    const size = cachedCompilerBytesLen > 0 ? ` · ${(cachedCompilerBytesLen / 1024).toFixed(1)} KiB` : "";
    return `zynxc.wasm 已缓存${size}`;
}

function getSeedPayload() {
    if (!cachedCompilerModule && !cachedStdFiles) return null;
    return {
        compilerModule: cachedCompilerModule,
        compilerBytesLen: cachedCompilerBytesLen,
        stdFiles: cachedStdFiles,
    };
}

function notifyParent(payload) {
    if (!isEmbed || window.parent === window) return;
    try {
        window.parent.postMessage(payload, "*");
    } catch {
        // Ignore cross-origin posting failures.
    }
}

function killWorker(reasonText) {
    clearRunTimer();
    const hadActive = activeRunId !== 0;
    activeRunId = 0;
    if (worker) {
        worker.terminate();
        worker = null;
    }
    setRunningUI(false);
    if (hadActive && reasonText) {
        elOutput.textContent += (elOutput.textContent && !elOutput.textContent.endsWith("\n") ? "\n" : "") + `[${reasonText}]\n`;
        setMeta(reasonText, "status-err");
        setStatus(formatCacheLabel(), cachedCompilerModule ? "status-ok" : "");
        notifyParent({ type: "zynx-playground:done", ok: false, exitCode: -1, stopped: true, reason: reasonText });
    }
}

function ensureWorker() {
    if (worker) return worker;
    worker = new Worker("./worker.mjs", { type: "module" });
    worker.onmessage = onWorkerMessage;
    worker.onerror = (ev) => {
        const msg = ev && ev.message ? ev.message : "Worker 运行异常";
        clearRunTimer();
        activeRunId = 0;
        worker.terminate();
        worker = null;
        setRunningUI(false);
        elOutput.textContent += `\n${msg}\n`;
        setMeta("Worker 异常", "status-err");
        setStatus("Worker 已重置", "status-err");
        notifyParent({ type: "zynx-playground:done", ok: false, exitCode: -1, error: msg });
    };
    return worker;
}

function onWorkerMessage(ev) {
    const msg = ev.data;
    if (!msg || typeof msg !== "object") return;

    if (msg.type === "cache") {
        if (msg.compilerModule instanceof WebAssembly.Module) {
            cachedCompilerModule = msg.compilerModule;
        }
        if (msg.compilerBytesLen > 0) {
            cachedCompilerBytesLen = msg.compilerBytesLen;
        }
        if (msg.stdFiles && typeof msg.stdFiles === "object") {
            cachedStdFiles = msg.stdFiles;
        }
        return;
    }

    if (msg.type === "status") {
        if (msg.stage === "compiling" || msg.stage === "running") {
            startExecTimer();
        }
        const size = msg.compilerBytesLen > 0 ? `（${(msg.compilerBytesLen / 1024).toFixed(1)} KiB）` : "";
        const cls = msg.stage === "ready" ? "status-ok" : "";
        setStatus(`${msg.message}${msg.stage === "ready" ? size : ""}`, cls);
        return;
    }

    if (msg.type === "stream") {
        if (msg.id !== activeRunId) return;
        elOutput.textContent += msg.text;
        return;
    }

    if (msg.type === "done") {
        if (msg.id !== activeRunId) return;
        clearRunTimer();
        activeRunId = 0;
        setRunningUI(false);

        if (msg.compilerBytesLen > 0) cachedCompilerBytesLen = msg.compilerBytesLen;
        setStatus(formatCacheLabel(), cachedCompilerModule ? "status-ok" : "");

        if (msg.phase === "compile" && !msg.ok) {
            if (!elOutput.textContent) {
                elOutput.textContent = msg.stderr || msg.stdout || `编译失败（退出码 ${msg.exitCode}）`;
            }
            setMeta(`编译失败 · 退出码 ${msg.exitCode} · ${msg.compileMs.toFixed(1)} ms`, "status-err");
        } else if (msg.phase === "error") {
            if (!elOutput.textContent) elOutput.textContent = msg.stderr || "执行失败";
            setMeta("执行异常", "status-err");
        } else {
            const warnPrefix = msg.compileWarnings ? `${msg.compileWarnings}\n` : "";
            if (warnPrefix && !elOutput.textContent.startsWith(msg.compileWarnings)) {
                elOutput.textContent = warnPrefix + elOutput.textContent;
            }
            const cacheTag = msg.fromCache ? " · 缓存命中" : "";
            setMeta(
                `退出码 ${msg.exitCode} · 体积 ${msg.wasmSize} B · 编译 ${msg.compileMs.toFixed(1)} ms · 运行 ${msg.runMs.toFixed(1)} ms${cacheTag}`,
                msg.exitCode === 0 ? "status-ok" : "status-err",
            );
        }

        notifyParent({
            type: "zynx-playground:done",
            ok: msg.ok,
            phase: msg.phase,
            exitCode: msg.exitCode,
            compileMs: msg.compileMs,
            runMs: msg.runMs,
            wasmSize: msg.wasmSize,
            truncated: !!msg.truncated,
        });
    }
}

function getTimeoutSec() {
    return Number.isFinite(timeoutSecSetting) && timeoutSecSetting > 0 ? timeoutSecSetting : 0;
}

function compileAndRun() {
    if (activeRunId !== 0) return;
    const id = ++runSeq;
    activeRunId = id;
    execTimerStarted = false;
    elOutput.textContent = "";
    setMeta("");
    setRunningUI(true);

    const w = ensureWorker();
    clearRunTimer();
    timeoutTimer = setTimeout(() => {
        killWorker("加载 zynxc.wasm 超时（>90s），请检查网络后重试");
    }, LOAD_TIMEOUT_MS);

    w.postMessage({
        type: "run",
        id,
        source: elSource.value,
        optLevel: elOpt.value,
        stdin: elStdin ? elStdin.value : "",
        seed: getSeedPayload(),
    });
}

async function copyShareLink() {
    const oldText = elShareBtn.textContent;
    try {
        const hash = await buildShareHash(elSource.value, {
            optLevel: elOpt.value,
            stdin: elStdin ? elStdin.value : "",
        });
        history.replaceState(null, "", `${location.pathname}${location.search}${hash}`);
        const url = location.href;
        if (navigator.clipboard && typeof navigator.clipboard.writeText === "function") {
            await navigator.clipboard.writeText(url);
            elShareBtn.textContent = "已复制";
            setStatus("分享链接已复制到剪贴板", "status-ok");
        } else {
            elShareBtn.textContent = "已更新 URL";
            setStatus("已更新地址栏链接（可手动复制）", "status-ok");
        }
    } catch (e) {
        elShareBtn.textContent = "复制失败";
        setStatus(`生成分享链接失败：${e && e.message ? e.message : e}`, "status-err");
    } finally {
        setTimeout(() => {
            elShareBtn.textContent = oldText;
        }, 1600);
    }
}

async function init() {
    elSource.value = PRESETS.hello;

    const params = await parsePlaygroundParams(location.search, location.hash);
    if (params.embed) {
        isEmbed = true;
        document.body.classList.add("embed");
    }
    if (params.optLevel) elOpt.value = params.optLevel;
    if (params.timeoutSec !== null) {
        timeoutSecSetting = params.timeoutSec;
    }
    if (params.stdin !== null && elStdin) {
        elStdin.value = params.stdin;
        if (elStdinWrap) elStdinWrap.open = true;
    }
    if (params.hasCode) {
        if (params.codeError) {
            setStatus(`解析分享链接失败：${params.codeError}`, "status-err");
        } else {
            elSource.value = params.code;
            setStatus("已从 #code= 载入代码（点击运行后加载编译器）");
        }
    } else {
        setStatus(formatCacheLabel());
    }

    elPreset.addEventListener("change", () => {
        elSource.value = PRESETS[elPreset.value] || PRESETS.hello;
    });
    elRunBtn.addEventListener("click", compileAndRun);
    elStopBtn.addEventListener("click", () => killWorker("已手动停止运行"));
    elShareBtn.addEventListener("click", copyShareLink);

    elSource.addEventListener("keydown", (ev) => {
        if ((ev.ctrlKey || ev.metaKey) && ev.key === "Enter") {
            ev.preventDefault();
            compileAndRun();
        } else if (ev.key === "Tab") {
            ev.preventDefault();
            const start = elSource.selectionStart;
            const end = elSource.selectionEnd;
            elSource.setRangeText("    ", start, end, "end");
        }
    });

    window.addEventListener("message", (ev) => {
        if (isEmbed && ev.source !== window.parent) return;
        const msg = ev.data;
        if (!msg || typeof msg !== "object" || msg.type !== "zynx-playground:set") return;
        if (typeof msg.source === "string") elSource.value = msg.source;
        if (typeof msg.optLevel === "string" && Array.from(elOpt.options).some((o) => o.value === msg.optLevel)) {
            elOpt.value = msg.optLevel;
        }
        if (typeof msg.stdin === "string" && elStdin) {
            elStdin.value = msg.stdin;
        }
        if (msg.autorun) compileAndRun();
    });

    notifyParent({ type: "zynx-playground:ready" });
    if (params.autorun) {
        compileAndRun();
    }
}

init();
