import {mkdtemp, readdir, rm} from "node:fs/promises";
import {tmpdir} from "node:os";
import path from "node:path";
import {spawnSync} from "node:child_process";
import {fileURLToPath} from "node:url";

import {build as esbuild} from "esbuild";

const __dirname = path.dirname(fileURLToPath(import.meta.url));
const appRoot = path.resolve(__dirname, "..");
const testsDir = path.resolve(appRoot, "tests");

// Upstream keeps TypeScript tests in tests/*.test.ts; the Dox additions live in
// nested *.test.mjs files because they bundle and run the patched modules directly.
async function collect(dir, suffix) {
  const found = [];
  for (const entry of await readdir(dir, { withFileTypes: true })) {
    const full = path.join(dir, entry.name);
    if (entry.isDirectory()) {
      found.push(...await collect(full, suffix));
    } else if (entry.name.endsWith(suffix)) {
      found.push(full);
    }
  }
  return found;
}

const entries = await collect(testsDir, ".test.ts");
const scripts = await collect(testsDir, ".test.mjs");

if (entries.length === 0 && scripts.length === 0) {
  console.log("No test files found.");
  process.exit(0);
}

const outDir = entries.length > 0 ? await mkdtemp(path.join(tmpdir(), "gd4b-tests-")) : null;
try {
  if (outDir) {
    await esbuild({
      entryPoints: entries,
      bundle: true,
      format: "esm",
      platform: "node",
      target: "node22",
      outdir: outDir,
      outExtension: { ".js": ".mjs" },
    });
  }

  const builtFiles = outDir
    ? (await readdir(outDir)).filter((name) => name.endsWith(".mjs")).map((name) => path.join(outDir, name))
    : [];
  const result = spawnSync(process.execPath, ["--test", ...builtFiles, ...scripts], {
    stdio: "inherit",
  });
  process.exitCode = result.status ?? 1;
} finally {
  if (outDir) {
    await rm(outDir, { recursive: true, force: true });
  }
}
