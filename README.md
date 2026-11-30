# eve 1.6.0: HostSandbox fails every session when the agent has any skill

## Setup

The smallest app that fails is the HostSandbox example from `docs/sandbox/host.mdx`, plus one authored skill:

- `agent/sandbox.ts`: `HostSandbox.environment()` and `defineSandbox(() => environment.open())`, copied from the docs.
- `agent/skills/hello.md`: a single plain markdown skill.
- `eve` is pinned to `1.6.0`. HostSandbox doesn't exist in 1.5.0 (`./sandbox/host` is not exported).

Mounting `code({})` from `eve/extensions/code` instead of the plain skill fails the same way, because it adds the skills `code__investigate` and `code__review`. This is the setup `docs/code-extension.mdx` and `docs/sandbox/host.mdx` recommend for local coding agents.

## Run it

```sh
npm install
./repro.sh
```

`repro.sh` starts `eve dev --no-ui` with a clean environment and opens one session over HTTP. It then prints the sandbox template log lines and `RESULT: PASS` or `RESULT: FAIL`. The template is prepared when a session starts, before any model call, so no `/login` is needed. An inherited `PORT`, `EVE_DEV_*` or `WORKFLOW_LOCAL_BASE_URL` from a parent `eve dev` breaks the child server, so the script scrubs them with `env -i`.

## Expected

```
eve: initialized 2 sandbox templates.
RESULT: PASS (template initialized)
```

The skill should be written under HostSandbox's private skills directory (`$EVE_SKILLS_DIR`), and the session should open in the working directory.

## Actual

```
eve: sandbox template "root" (host): writing workspace and skills
eve: failed to initialize sandbox template "root" on provider "host": HostSandbox connects directly to an existing host directory and does not seed `agent/sandbox/workspace/` files into it. Remove `agent/sandbox/workspace/` or use DockerSandbox, VercelSandbox, or JustBashSandbox.
RESULT: FAIL (bug reproduced)
```

There is no `agent/sandbox/workspace/` directory. eve retries the template on every sandbox use, and each tool call that needs the sandbox (`bash`, `read_file`, and so on) fails with the same error. Removing the skill makes it pass, which is the control case.

## Root cause

1. `HostSandbox.prepare` (`dist/src/execution/sandbox/bindings/host.js`) builds a capture connection and registers `{ skillsRoot: "/__eve_host_prepare_skills__" }` on it with `withConnectionFastPaths()`. That function stores the value in a module-level `WeakMap` in `execution/sandbox/internal-shell.js`.
2. The template's `populate()` (`dist/src/execution/sandbox/prewarm.js`) calls `createConnectionSession(conn)`, which reads `getConnectionFastPaths(conn)` back. It gets `undefined`, so the session has no `skillsRoot`.
3. Then `resolveSandboxSkillRoot()` (`dist/src/shared/skill-paths.js`) falls back to `$HOME/.agents/skills`. The capture connection has no home, so the path becomes `<workspace>/skills`. The skill goes out as `/__eve_host_prepare_workspace__/skills/hello/SKILL.md`, and HostSandbox's capture `writeFiles` rejects any workspace path with the "does not seed" error.

`getConnectionFastPaths()` returns `undefined` because the dev server process loads `internal-shell.js` **twice**. I added a load-time log line to that module, and it printed both paths in the same PID:

```
internal-shell loaded file:///…/.eve/dev-hosts/<id>/nitro/dev/_libs/eve39.mjs           pid 89215
internal-shell loaded file:///…/node_modules/eve/dist/src/execution/sandbox/internal-shell.js pid 89215
```

The HostSandbox provider comes from the authored `agent/sandbox.ts`, which is bundled into the Nitro dev build, so it writes to the bundled copy's `WeakMap`. The template prep code reads from the `node_modules` copy's `WeakMap`, which is empty. A probe in `createConnectionSession` confirmed that `getConnectionFastPaths(conn)` returns `undefined` for the HostSandbox capture connection. I only checked `eve dev`. I did not check whether `eve build` or a deployment has the same split.

A real fix keeps the fast-path side channel on one module instance: mark `internal-shell.js` external in the dev bundle, or keep that state on `globalThis` or on the connection object instead of in a module `WeakMap`. Other `WeakMap` side channels in the same module (`sessionFastPaths`, `jobsRoot`, `runFast`) can hit the same split.

## Workaround (scratch only)

`node apply-workaround.mjs` patches the installed `host.js` so the capture connection accepts files under `<workspace>/skills/` as skills. `node apply-workaround.mjs --revert` undoes it. The change, unminified:

```diff
 async writeFiles({ files: e }) {
   for (let n of e) {
     let e = posix.normalize(n.path);
+    if (e.startsWith(`${CAPTURE_WORKSPACE_ROOT}/skills/`))
+      e = `${CAPTURE_SKILLS_ROOT}/` + e.slice(CAPTURE_WORKSPACE_ROOT.length + 8);
     if (e === CAPTURE_SKILLS_ROOT || e.startsWith(`${CAPTURE_SKILLS_ROOT}/`)) {
```

With the patch, `./repro.sh` prints `eve: initialized 2 sandbox templates.` and `RESULT: PASS`. In a fuller prototype (`code({})` + `git({})`), the skills then loaded and `bash`, `read_file` and `edit_file` worked in the host folder. The patch hides the symptom and leaves the duplicate module in place.

## Environment

macOS 27.2.1, Node 24.22.2 (the template's `engines` says 26.x), npm 11.17.0, eve 1.6.0.
