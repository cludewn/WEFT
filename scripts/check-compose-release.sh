#!/usr/bin/env bash
set -euo pipefail

# Compare the literal default, independent of the developer's shell and private Compose settings.
node --input-type=module <<'JS'
import { readFileSync } from "node:fs";

const { version } = JSON.parse(readFileSync("package.json", "utf8"));
const compose = readFileSync("compose.yaml", "utf8");
const defaults = [...compose.matchAll(/^    image: \$\{WEFT_IMAGE:-(ghcr\.io\/cludewn\/weft:[^}]+)\}\r?$/gm)];
if (defaults.length !== 1 || defaults[0][1] !== `ghcr.io/cludewn/weft:v${version}` ||
    !/^(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)$/.test(version) || version === "0.9.0") {
  console.error("The Compose default must be the upstream versioned image for package.json.");
  process.exitCode = 1;
}
JS
