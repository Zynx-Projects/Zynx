#!/usr/bin/env node
// Node.js runner for Zynx WebAssembly modules (`wasm32-browser` & `wasm32-wasi`).
// Usage: node web/zynx-run.mjs <module.wasm> [args...]

import fs from "node:fs";
import path from "node:path";
import { createZynxHost, ZynxExit } from "./zynx-host.mjs";

const argv = process.argv.slice(2);
if (argv.length < 1) {
    process.stderr.write("usage: node web/zynx-run.mjs <module.wasm> [args...]\n");
    process.exit(2);
}

const wasmPath = argv[0];
const progArgs = [path.basename(wasmPath), ...argv.slice(1)];
const bytes = fs.readFileSync(wasmPath);
const mod = new WebAssembly.Module(bytes);
const imps = WebAssembly.Module.imports(mod);
const usesWasi = imps.some((i) => i.module === "wasi_snapshot_preview1");

if (usesWasi) {
    const { WASI } = await import("node:wasi");
    const wasi = new WASI({
        version: "preview1",
        args: progArgs,
        env: process.env,
        preopens: { ".": process.cwd(), "/": path.parse(process.cwd()).root },
    });
    const inst = new WebAssembly.Instance(mod, {
        wasi_snapshot_preview1: wasi.wasiImport,
    });
    try {
        wasi.start(inst);
    } catch (e) {
        if (e instanceof ZynxExit) process.exit(e.exitCode);
        throw e;
    }
} else {
    const host = createZynxHost({
        args: progArgs,
        env: process.env,
        onStdout: (chunk) => process.stdout.write(chunk),
        onStderr: (chunk) => process.stderr.write(chunk),
    });
    const inst = await host.instantiate(bytes);
    const code = host.run();
    process.exitCode = code;
}
