// Scratch workaround, not a fix: in HostSandbox template prep, treat files that
// arrive under <workspace>/skills/ as skills (where they were meant to go).
// Usage: node apply-workaround.mjs [--revert]
import { readFileSync, writeFileSync } from "node:fs";

const file = "node_modules/eve/dist/src/execution/sandbox/bindings/host.js";
const anchor = "async writeFiles({files:e}){for(let n of e){let e=posix.normalize(n.path);";
const insert =
  "if(e.startsWith(`${CAPTURE_WORKSPACE_ROOT}/skills/`))e=`${CAPTURE_SKILLS_ROOT}/`+e.slice(CAPTURE_WORKSPACE_ROOT.length+8);";

const src = readFileSync(file, "utf8");
const patched = src.includes(anchor + insert);
if (process.argv.includes("--revert")) {
  if (!patched) { console.log("not patched"); process.exit(0); }
  writeFileSync(file, src.replace(anchor + insert, anchor));
  console.log("reverted", file);
} else {
  if (patched) { console.log("already patched"); process.exit(0); }
  if (src.split(anchor).length !== 2) throw new Error("anchor not found exactly once; eve version changed?");
  writeFileSync(file, src.replace(anchor, anchor + insert));
  console.log("patched", file);
}
