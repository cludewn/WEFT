#!/usr/bin/env bash
set -euo pipefail

image=${1:?Pass a local image reference}

# Inspect metadata and parse files only. Never import or execute application entrypoints.
docker image inspect "$image" | node --input-type=module -e '
import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
const [image] = JSON.parse(readFileSync(0, "utf8"));
assert.equal(image.Config.User, "node");
assert.equal(image.Config.WorkingDir, "/app");
assert.deepEqual(image.Config.Cmd, ["node", "dist/index.js"]);
'

docker run --rm --network none --read-only --cap-drop ALL \
  --security-opt no-new-privileges --entrypoint node "$image" --input-type=module -e '
import assert from "node:assert/strict";
import { accessSync, constants, lstatSync, readdirSync } from "node:fs";
import { execFileSync } from "node:child_process";
assert.equal(process.versions.node.split(".")[0], "24");
for (const entry of ["dist/index.js", "dist/migrate.js", "dist/deploy-commands.js"]) {
  accessSync(entry, constants.R_OK);
  execFileSync(process.execPath, ["--check", entry], { stdio: "inherit" });
}
for (const name of ["npm", "npx", "corepack", "yarn", "yarnpkg", "pnpm", "pnpx"]) {
  assert.equal(lstatSync(`../usr/local/bin/${name}`, { throwIfNoEntry: false }), undefined, name);
}
for (const directory of [
  "../usr/local/lib/node_modules/npm",
  "../usr/local/lib/node_modules/corepack",
]) {
  assert.equal(lstatSync(directory, { throwIfNoEntry: false }), undefined, directory);
}
assert.ok(!readdirSync("../opt").some((name) => name.startsWith("yarn-v")));
for (const license of [
  "LICENSE",
  "THIRD_PARTY_LICENSES.md",
  "../usr/local/LICENSE",
  "../usr/local/share/licenses/npm-LICENSE",
  "../usr/local/share/licenses/corepack-LICENSE.md",
  "../usr/local/share/licenses/yarn-LICENSE",
]) {
  accessSync(license, constants.R_OK);
}
console.log("Verified Node.js 24, runtime entrypoints, package manager removal, and licenses offline.");
'
