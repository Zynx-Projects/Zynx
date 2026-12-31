#!/usr/bin/env node
// Populates local browser Playground assets (`web/playground/std-bundle.json` & `zynxc.wasm`).
// Usage: node web/playground/build-assets.mjs [path-to-zynxc.wasm]

import fs from "node:fs";
import path from "node:path";

const repoRoot = path.resolve(path.dirname(new URL(import.meta.url).pathname.replace(/^\/([A-Za-z]:)/, "$1")), "..", "..");
const outDir = path.join(repoRoot, "web", "playground");
const stdDir = path.join(repoRoot, "std");
const bundle = {};

function walk(dir, relBase) {
    for (const ent of fs.readdirSync(dir, { withFileTypes: true }).sort((a, b) => a.name.localeCompare(b.name))) {
        const full = path.join(dir, ent.name);
        const rel = relBase ? `${relBase}/${ent.name}` : ent.name;
        if (ent.isDirectory()) walk(full, rel);
        else if (ent.name.endsWith(".zx") || ent.name.endsWith(".zm")) {
            bundle[rel] = fs.readFileSync(full, "utf8");
        }
    }
}
walk(stdDir, "");
fs.writeFileSync(path.join(outDir, "std-bundle.json"), JSON.stringify(bundle));
console.log(`wrote std-bundle.json (${Object.keys(bundle).length} files)`);

const wasmSrc = process.argv[2] || path.join(repoRoot, "target", "zynxc.wasm");
if (fs.existsSync(wasmSrc)) {
    fs.copyFileSync(wasmSrc, path.join(outDir, "zynxc.wasm"));
    const sz = fs.statSync(path.join(outDir, "zynxc.wasm")).size;
    console.log(`copied zynxc.wasm (${(sz / 1024).toFixed(1)} KiB)`);
} else {
    console.log(`skipped zynxc.wasm (not found at ${wasmSrc})`);
}
