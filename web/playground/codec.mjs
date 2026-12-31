// URL hash/query codec for Zynx Playground (`#code=...`, embed & autorun flags).
// Supports:
//   - Raw base64url UTF-8:       #code=<b64url>
//   - Explicit UTF-8 prefix:     #code=u:<b64url>
//   - Deflate-raw compressed:    #code=z:<b64url>  (requires CompressionStream/DecompressionStream)
// Optional params in either query (?...) or hash (#...):
//   opt=-O0|-O1|-O2|-O3, embed=1, autorun=1, timeout=<seconds|0>, stdin=<text>

const enc = new TextEncoder();
const dec = new TextDecoder("utf-8", { fatal: false });
const VALID_OPTS = new Set(["-O0", "-O1", "-O2", "-O3"]);

export function toBase64Url(bytes) {
    let bin = "";
    const chunk = 0x8000;
    for (let i = 0; i < bytes.length; i += chunk) {
        bin += String.fromCharCode(...bytes.subarray(i, i + chunk));
    }
    return btoa(bin).replace(/\+/g, "-").replace(/\//g, "_").replace(/=+$/, "");
}

export function fromBase64Url(input) {
    const clean = String(input || "").replace(/-/g, "+").replace(/_/g, "/");
    const pad = clean.length % 4 === 0 ? "" : "=".repeat(4 - (clean.length % 4));
    const bin = atob(clean + pad);
    const out = new Uint8Array(bin.length);
    for (let i = 0; i < bin.length; i++) out[i] = bin.charCodeAt(i);
    return out;
}

async function pipeStream(bytes, stream) {
    const writer = stream.writable.getWriter();
    writer.write(bytes);
    writer.close();
    const reader = stream.readable.getReader();
    const chunks = [];
    let total = 0;
    while (true) {
        const { value, done } = await reader.read();
        if (done) break;
        chunks.push(value);
        total += value.length;
    }
    const out = new Uint8Array(total);
    let off = 0;
    for (const c of chunks) {
        out.set(c, off);
        off += c.length;
    }
    return out;
}

export async function encodeCodeValue(source) {
    const raw = enc.encode(String(source ?? ""));
    const plain = toBase64Url(raw);
    if (typeof CompressionStream === "function" && raw.length >= 96) {
        try {
            const compressed = await pipeStream(raw, new CompressionStream("deflate-raw"));
            const z = "z:" + toBase64Url(compressed);
            if (z.length < plain.length) return z;
        } catch {
            // Fall back to plain base64url when deflate-raw is unavailable.
        }
    }
    return plain;
}

export async function decodeCodeValue(value) {
    const v = String(value || "");
    if (!v) return "";
    if (v.startsWith("z:")) {
        if (typeof DecompressionStream !== "function") {
            throw new Error("当前环境不支持 deflate-raw 解压分享链接");
        }
        const raw = fromBase64Url(v.slice(2));
        const out = await pipeStream(raw, new DecompressionStream("deflate-raw"));
        return dec.decode(out);
    }
    if (v.startsWith("u:")) {
        return dec.decode(fromBase64Url(v.slice(2)));
    }
    return dec.decode(fromBase64Url(v));
}

export async function buildShareHash(source, options = {}) {
    const params = new URLSearchParams();
    params.set("code", await encodeCodeValue(source));
    if (options.optLevel && VALID_OPTS.has(options.optLevel) && options.optLevel !== "-O2") {
        params.set("opt", options.optLevel);
    }
    if (typeof options.stdin === "string" && options.stdin.length > 0) {
        params.set("stdin", options.stdin);
    }
    return "#" + params.toString();
}

function truthyFlag(v) {
    return v === "1" || v === "true" || v === "yes";
}

export async function parsePlaygroundParams(searchStr = "", hashStr = "") {
    const q = new URLSearchParams(searchStr.startsWith("?") ? searchStr.slice(1) : searchStr);
    const rawHash = hashStr.startsWith("#") ? hashStr.slice(1) : hashStr;
    const h = new URLSearchParams(rawHash);
    const pick = (k) => (h.has(k) ? h.get(k) : q.get(k));

    let code = null;
    let hasCode = false;
    let codeError = null;
    const rawCode = pick("code");
    if (rawCode !== null && rawCode !== "") {
        hasCode = true;
        try {
            code = await decodeCodeValue(rawCode);
        } catch (e) {
            codeError = String(e && e.message ? e.message : e);
        }
    }

    const optRaw = pick("opt");
    const optLevel = optRaw && VALID_OPTS.has(optRaw) ? optRaw : null;

    const timeoutRaw = pick("timeout");
    let timeoutSec = null;
    if (timeoutRaw !== null && timeoutRaw !== "") {
        const n = Number(timeoutRaw);
        if (Number.isFinite(n) && n >= 0) timeoutSec = Math.floor(n);
    }

    const stdin = pick("stdin");
    return {
        hasCode,
        code,
        codeError,
        optLevel,
        embed: truthyFlag(pick("embed")),
        autorun: truthyFlag(pick("autorun")),
        timeoutSec,
        stdin: stdin !== null ? stdin : null,
    };
}
