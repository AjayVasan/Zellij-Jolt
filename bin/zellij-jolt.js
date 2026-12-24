#!/usr/bin/env node
// npx github:AjayVasan/Zellij-Jolt                install or upgrade
// npx github:AjayVasan/Zellij-Jolt --uninstall …  options, see install.sh
//
// After `npm install -g zellij-jolt` the same command is the picker itself:
// it installs on first use and then hands over to the installed script.
"use strict";
const { spawnSync } = require("node:child_process");
const fs = require("node:fs");
const os = require("node:os");
const path = require("node:path");

const root = path.join(__dirname, "..");
const args = process.argv.slice(2);

if (process.platform === "win32") {
  console.error("zellij-jolt needs Linux, macOS or WSL.");
  process.exit(1);
}

function run(script, argv) {
  const r = spawnSync("bash", [script, ...argv], { stdio: "inherit" });
  if (r.error) {
    console.error(`zellij-jolt: cannot run bash: ${r.error.message}`);
    return 1;
  }
  return r.status ?? 1;
}

// npx, pnpm dlx and bunx run from a throwaway cache; a global install doesn't.
const oneOff =
  process.env.npm_command === "exec" ||
  /[\\/](_npx|dlx[^\\/]*|bunx-[^\\/]*)[\\/]/.test(fs.realpathSync(__filename));
const installerFlags = new Set([
  "--yes", "-y", "--deps", "--no-agents", "--no-claude", "--no-shortcut", "--terminal", "--uninstall",
]);
const installer = path.join(root, "install.sh");

if (args[0] === "install" || args[0] === "uninstall") {
  const flag = args.shift() === "uninstall" ? ["--uninstall"] : [];
  process.exit(run(installer, [...flag, ...args]));
}
if (args.some((a) => installerFlags.has(a)) || (oneOff && (args.length === 0 || /^(-h|--help)$/.test(args[0])))) {
  process.exit(run(installer, args));
}

const data = process.env.XDG_DATA_HOME || path.join(os.homedir(), ".local", "share");
const picker = path.join(data, "zellij-jolt", "zellij-jolt.sh");
if (!fs.existsSync(picker)) {
  const rc = run(installer, []);
  if (rc !== 0 || !fs.existsSync(picker)) process.exit(rc || 1);
}
process.exit(run(picker, args));
