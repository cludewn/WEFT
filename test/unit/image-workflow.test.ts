import { spawnSync } from "node:child_process";
import { mkdtempSync, readFileSync, rmSync, writeFileSync, mkdirSync, symlinkSync } from "node:fs";
import { tmpdir } from "node:os";
import { dirname, isAbsolute, join, resolve } from "node:path";
import { afterEach, beforeAll, describe, expect, it } from "vitest";

const root = resolve(import.meta.dirname, "../..");
const workflow = readFileSync(join(root, ".github/workflows/image.yml"), "utf8");
const [verification, publication] = workflow.split("\n  publish:\n") as [string, string];
const temporary: string[] = [];
const sha = "a".repeat(40);

afterEach(() => {
  for (const directory of temporary.splice(0)) rmSync(directory, { recursive: true, force: true });
});

function fixture() {
  const directory = mkdtempSync(join(tmpdir(), "weft-image-"));
  temporary.push(directory);
  const bin = join(directory, "bin");
  mkdirSync(bin);
  return { directory, bin, path: `${bin}:${dirname(process.execPath)}:/usr/bin:/bin` };
}

function resolvePython3(searchPath?: string): string {
  const result = spawnSync(
    "python3",
    ["-I", "-c", "import sys; assert sys.version_info[0] == 3; print(sys.executable)"],
    {
      encoding: "utf8",
      timeout: 5000,
      ...(searchPath === undefined ? {} : { env: { PATH: searchPath } }),
    },
  );
  const executable = result.stdout?.trim() ?? "";
  if (result.error || result.status !== 0 || !isAbsolute(executable)) {
    throw new Error("Python 3 is required for image-workflow tests. Install python3 on PATH.");
  }
  return executable;
}

describe("image release validation", () => {
  function check(overrides: Record<string, string> = {}, version = "1.0.0", tag = "v1.0.0") {
    const { directory, bin, path } = fixture();
    writeFileSync(join(directory, "package.json"), JSON.stringify({ version }));
    const output = join(directory, "output");
    const calls = join(directory, "calls");
    writeFileSync(output, "");
    writeFileSync(calls, "");
    // Fake only the Git boundary; no branches, commits, or tags are created.
    writeFileSync(
      join(bin, "git"),
      `#!/usr/bin/env bash
set -eu
printf '%s\\n' "$*" >> "$GIT_CALLS"
case "$*" in
  'rev-parse HEAD') echo "$HEAD_SHA" ;;
  'rev-parse --verify refs/tags/${tag}^{commit}')
    test "$TAG_EXISTS" = true
    echo "$TAG_SHA" ;;
  "merge-base --is-ancestor $HEAD_SHA refs/remotes/origin/main") test "$ON_MAIN" = true ;;
  *) exit 2 ;;
esac
`,
      { mode: 0o700 },
    );
    const result = spawnSync("bash", [join(root, "scripts/check-image-release.sh")], {
      cwd: directory,
      encoding: "utf8",
      env: {
        PATH: path,
        GITHUB_EVENT_NAME: "release",
        GITHUB_REPOSITORY: "cludewn/WEFT",
        GITHUB_REF: `refs/tags/${tag}`,
        GITHUB_SHA: sha,
        RELEASE_TAG: tag,
        GITHUB_OUTPUT: output,
        GIT_CALLS: calls,
        HEAD_SHA: sha,
        TAG_SHA: sha,
        TAG_EXISTS: "true",
        ON_MAIN: "true",
        ...overrides,
      },
    });
    expect(result.error).toBeUndefined();
    return { result, output: readFileSync(output, "utf8"), calls: readFileSync(calls, "utf8") };
  }

  it.each(["1.0.0", "0.1.0"])(
    "accepts the matching tag for %s after checking the event commit and main ancestry",
    (version) => {
      const tag = `v${version}`;
      const { result, output, calls } = check({}, version, tag);
      expect(result.status, result.stderr).toBe(0);
      expect(output).toBe(`tag=${tag}\n`);
      expect(calls).toContain(`rev-parse --verify refs/tags/${tag}^{commit}`);
      expect(calls).toContain(`merge-base --is-ancestor ${sha} refs/remotes/origin/main`);
    },
  );

  it("rejects v0.9.0 even when the tag, ref, and package version match", () => {
    const { result, output, calls } = check({}, "0.9.0", "v0.9.0");
    expect(result.status).toBe(1);
    expect(result.stderr).toContain("other than v0.9.0");
    expect(output).toBe("");
    expect(calls).toBe("");
  });

  it.each([
    { GITHUB_EVENT_NAME: "pull_request" },
    { GITHUB_EVENT_NAME: "push" },
    { GITHUB_REPOSITORY: "fork/WEFT" },
    { GITHUB_REF: "refs/heads/main" },
    { RELEASE_TAG: "" },
    { RELEASE_TAG: "1.0.0" },
    { RELEASE_TAG: "v01.0.0" },
    { RELEASE_TAG: "v1.0" },
    { RELEASE_TAG: "v1.0.0-rc.1" },
    { RELEASE_TAG: "v1.0.0+build" },
    { RELEASE_TAG: "v1.0.0\n" },
    { RELEASE_TAG: "v1.0.0; exit 0" },
    { GITHUB_SHA: "b".repeat(40) },
    { TAG_SHA: "b".repeat(40) },
    { TAG_EXISTS: "false" },
    { ON_MAIN: "false" },
  ])("rejects invalid publication context without producing a tag output: %j", (overrides) => {
    const { result, output } = check(overrides);
    expect(result.status).not.toBe(0);
    expect(output).toBe("");
  });

  it("rejects a package version mismatch before any Git checks", () => {
    const { result, output, calls } = check({}, "0.9.0");
    expect(result.status).toBe(1);
    expect(result.stderr).toContain("does not match package.json");
    expect(output).toBe("");
    expect(calls).toBe("");
  });
});

describe("offline image verification", () => {
  function check(
    options: {
      missing?: string;
      invalid?: string;
      user?: string;
      npmLink?: boolean;
      noLicense?: boolean;
    } = {},
  ) {
    const { directory, bin, path } = fixture();
    const app = join(directory, "app");
    const local = join(directory, "usr/local");
    const licenses = join(local, "share/licenses");
    mkdirSync(join(app, "dist"), { recursive: true });
    mkdirSync(licenses, { recursive: true });
    mkdirSync(join(directory, "opt"));
    writeFileSync(join(app, "package.json"), '{"type":"module"}');
    writeFileSync(join(app, "LICENSE"), "fixture");
    if (!options.noLicense) writeFileSync(join(app, "THIRD_PARTY_LICENSES.md"), "fixture");
    writeFileSync(join(local, "LICENSE"), "fixture");
    for (const file of ["npm-LICENSE", "corepack-LICENSE.md", "yarn-LICENSE"]) {
      writeFileSync(join(licenses, file), "fixture");
    }
    if (options.npmLink) {
      mkdirSync(join(local, "bin"));
      symlinkSync("../lib/node_modules/npm/bin/npm-cli.js", join(local, "bin/npm"));
    }
    for (const entry of ["index.js", "migrate.js", "deploy-commands.js"]) {
      if (entry === options.missing) continue;
      writeFileSync(
        join(app, "dist", entry),
        entry === options.invalid ? "invalid syntax {" : 'throw new Error("must never execute");',
      );
    }
    writeFileSync(
      join(directory, "image.json"),
      JSON.stringify([
        {
          Config: {
            User: options.user ?? "node",
            WorkingDir: "/app",
            Cmd: ["node", "dist/index.js"],
          },
        },
      ]),
    );
    // Execute the actual file/syntax probe on fixtures, substituting only Docker isolation.
    writeFileSync(
      join(bin, "docker"),
      `#!/usr/bin/env bash
set -eu
if [[ "$*" == 'image inspect weft:fixture' ]]; then
  cat image.json
elif [[ "$1" == run ]]; then
  while [[ "$1" != --input-type=module ]]; do shift; done
  cd app
  exec node "$@"
else
  exit 2
fi
`,
      { mode: 0o700 },
    );
    const result = spawnSync("bash", [join(root, "scripts/verify-image.sh"), "weft:fixture"], {
      cwd: directory,
      encoding: "utf8",
      env: { PATH: path },
    });
    expect(result.error).toBeUndefined();
    expect(result.stderr).not.toContain("must never execute");
    return result;
  }

  it("parses all entrypoints without importing or running them", () => {
    const result = check();
    expect(result.status, result.stderr).toBe(0);
    expect(result.stdout).toContain("runtime entrypoints, package manager removal, and licenses");
  });

  it.each(["index.js", "migrate.js", "deploy-commands.js"])("rejects missing %s", (missing) => {
    expect(check({ missing }).status).not.toBe(0);
  });

  it("rejects a dangling npm executable link", () => {
    expect(check({ npmLink: true }).status).not.toBe(0);
  });

  it("rejects missing license material", () => {
    expect(check({ noLicense: true }).status).not.toBe(0);
  });

  it("rejects invalid compiled JavaScript", () => {
    expect(check({ invalid: "migrate.js" }).status).not.toBe(0);
  });

  it("rejects a root runtime user", () => {
    expect(check({ user: "root" }).status).not.toBe(0);
  });
});

describe("registry tag check before publication", () => {
  type Reply = {
    status?: number;
    body?: unknown;
    raw?: string;
    contentLength?: number | string;
    failure?: "network" | "timeout" | "truncated";
  };
  const missing = { status: 404, body: { errors: [{ code: "MANIFEST_UNKNOWN" }] } };
  const token = { status: 200, body: { token: "fixture-bearer-token" } };
  let pythonExecutable: string;
  beforeAll(() => {
    // Resolve from the developer's original PATH before constructing any fixture shim.
    pythonExecutable = resolvePython3();
  });
  const publishRun = publication
    .split("      - name: Authenticate with the job token and publish the verified image\n")[1]!
    .split("        run: |\n")[1]!
    .replace(/^ {10}/gm, "");

  function check(
    manifest: Reply = missing,
    tokenReply: Reply = token,
    script = publishRun,
    python = pythonExecutable,
  ) {
    const { directory, bin, path } = fixture();
    const calls = join(directory, "calls");
    writeFileSync(calls, "");
    writeFileSync(
      join(directory, "responses.json"),
      JSON.stringify({ token: tokenReply, manifest }),
    );
    writeFileSync(
      join(bin, "docker"),
      `#!/usr/bin/env bash
set -eu
printf '%s\\n' "$*" >> "$FIXTURE_CALLS"
case "$1" in
  login) cat >/dev/null ;;
  logout|push) ;;
  manifest) exit 1 ;;
  image) echo '[]' ;;
  *) exit 2 ;;
esac
`,
      { mode: 0o700 },
    );
    writeFileSync(join(bin, "python3"), '#!/bin/sh\nexec "$FIXTURE_PYTHON" "$REGISTRY_FIXTURE"\n', {
      mode: 0o700,
    });
    // Replace only HTTP I/O; execute the workflow's actual Python and shell code.
    // A bootstrap failure exits Python before the workflow code can make a request.
    writeFileSync(
      join(directory, "registry.py"),
      `import base64, io, json, os, sys
from http.client import HTTPResponse, IncompleteRead
from urllib.error import HTTPError, URLError
from urllib.request import OpenerDirector

with open("responses.json") as file:
    replies = json.load(file)

def fake_open(self, request, timeout):
    assert timeout == 30
    url = request.full_url
    if url == "https://ghcr.io/token?service=ghcr.io&scope=repository:cludewn/weft:pull":
        kind = "token"
        basic = base64.b64encode(b"fixture-actor:fixture-job-token").decode()
        assert request.get_header("Authorization") == "Basic " + basic
        assert request.get_header("Accept") == "application/json"
    elif url == "https://ghcr.io/v2/cludewn/weft/manifests/v1.0.0":
        kind = "manifest"
        assert request.get_header("Authorization") == "Bearer fixture-bearer-token"
        assert "application/vnd.oci.image.index.v1+json" in request.get_header("Accept")
        assert "application/vnd.docker.distribution.manifest.list.v2+json" in request.get_header("Accept")
    else:
        raise AssertionError("Unexpected registry URL")
    with open(os.environ["FIXTURE_CALLS"], "a") as file:
        file.write("registry " + kind + "\\n")
    reply = replies[kind]
    failure = reply.get("failure")
    if failure == "network":
        raise URLError("fixture-bearer-token")
    if failure == "timeout":
        raise TimeoutError("fixture-bearer-token")
    if failure == "truncated":
        raise IncompleteRead(b"fixture-bearer-token")
    body = reply.get("raw", json.dumps(reply.get("body"))).encode()
    status = reply.get("status", 200)
    length = reply.get("contentLength", len(body))
    class Socket:
        def makefile(self, mode):
            return io.BytesIO(
                f"HTTP/1.1 {status} Fixture\\r\\nContent-Length: {length}\\r\\n\\r\\n".encode() + body
            )
    response = HTTPResponse(Socket())
    response.begin()
    response.code = status
    if status != 200:
        raise HTTPError(url, status, "fixture-bearer-token", response.headers, response)
    return response

OpenerDirector.open = fake_open
exec(compile(sys.stdin.read(), "workflow-publication", "exec"))
`,
    );
    const result = spawnSync(
      "bash",
      ["--noprofile", "--norc", "-e", "-o", "pipefail", "-c", script],
      {
        cwd: directory,
        encoding: "utf8",
        timeout: 10_000,
        env: {
          PATH: path,
          IMAGE_TAG: "v1.0.0",
          SOURCE_SHA: sha,
          IMAGE_ID: `sha256:${"b".repeat(64)}`,
          GITHUB_ACTOR: "fixture-actor",
          GHCR_TOKEN: "fixture-job-token",
          DOCKER_CONFIG: join(directory, "docker-auth"),
          GITHUB_STEP_SUMMARY: join(directory, "summary"),
          FIXTURE_CALLS: calls,
          FIXTURE_PYTHON: python,
          REGISTRY_FIXTURE: join(directory, "registry.py"),
        },
      },
    );
    expect(result.error).toBeUndefined();
    expect(result.stdout + result.stderr).not.toMatch(/fixture-(?:bearer|job)-token/);
    return { result, calls: readFileSync(calls, "utf8") };
  }

  it("uses Python 3 from PATH outside system directories, including paths with shell metacharacters", () => {
    const { directory } = fixture();
    const pythonBin = join(directory, "developer's Python bin");
    mkdirSync(pythonBin);
    symlinkSync(pythonExecutable, join(pythonBin, "python3"));
    const python = resolvePython3(pythonBin);
    expect(python).toBe(join(pythonBin, "python3"));
    const { result } = check(missing, token, publishRun, python);
    expect(result.status, result.stderr).toBe(0);
  });

  it("reports a clear prerequisite error when Python 3 is missing from PATH", () => {
    const { bin } = fixture();
    expect(() => resolvePython3(bin)).toThrow(
      "Python 3 is required for image-workflow tests. Install python3 on PATH.",
    );
  });

  it("demonstrates that the applied CLI suggestion proceeds after an ambiguous inspection failure", () => {
    const { result, calls } = check(
      missing,
      token,
      `
if docker manifest inspect "ghcr.io/cludewn/weft:$IMAGE_TAG" >/dev/null 2>&1; then
  exit 1
fi
docker push "ghcr.io/cludewn/weft:$IMAGE_TAG"
`,
    );
    expect(result.status).toBe(0);
    expect(calls).toContain("push ghcr.io/cludewn/weft:v1.0.0");
  });

  it.each([
    missing,
    { status: 404, body: { errors: [{ code: "NAME_UNKNOWN" }] } },
    { status: 404, body: { errors: [{ code: "NAME_UNKNOWN" }, { code: "MANIFEST_UNKNOWN" }] } },
  ])("pushes only after an authenticated, explicit absence response: %#", (reply) => {
    const { result, calls } = check(reply);
    expect(result.status, result.stderr).toBe(0);
    expect(calls.indexOf("registry token")).toBeLessThan(calls.indexOf("registry manifest"));
    expect(calls.indexOf("registry manifest")).toBeLessThan(calls.indexOf("push "));
    expect(calls).toContain("push ghcr.io/cludewn/weft:v1.0.0");
    expect(calls).toContain("logout ghcr.io");
  });

  it("rejects valid absence JSON shorter than the declared Content-Length", () => {
    const { result, calls } = check({
      ...missing,
      contentLength: Buffer.byteLength(JSON.stringify(missing.body)) + 100,
    });
    expect(result.status).toBe(1);
    expect(result.stderr).toContain("invalid or incomplete Content-Length");
    expect(calls).toContain("registry manifest");
    expect(calls).not.toContain("push ");
  });

  it("rejects a valid token JSON body shorter than the declared Content-Length", () => {
    const { result, calls } = check(missing, {
      ...token,
      contentLength: Buffer.byteLength(JSON.stringify(token.body)) + 100,
    });
    expect(result.status).toBe(1);
    expect(result.stderr).toContain("invalid or incomplete Content-Length");
    expect(calls).not.toMatch(/registry manifest|push /);
  });

  it.each([
    { status: 200, body: {} },
    { status: 401, body: { errors: [{ code: "UNAUTHORIZED" }] } },
    { status: 403, body: { errors: [{ code: "DENIED" }] } },
    { status: 404, body: { errors: [{ code: "MANIFEST_UNKNOWN" }, { code: "DENIED" }] } },
    { status: 404, body: { errors: [{ code: "NAME_UNKNOWN" }, { code: "DENIED" }] } },
    { status: 404, body: { errors: [{ code: "UNAUTHORIZED" }] } },
    { status: 404, body: { errors: [] } },
    { status: 404, body: { errors: [null] } },
    { status: 404, body: { errors: "MANIFEST_UNKNOWN" } },
    { status: 404, body: [] },
    { status: 404, raw: "<html>Not found</html>" },
    { status: 404, raw: "x".repeat(65537) },
    { ...missing, contentLength: "invalid" },
    { ...missing, contentLength: -1 },
    { status: 302, body: missing.body },
    { status: 429, body: missing.body },
    { status: 500, body: missing.body },
    { failure: "network" },
    { failure: "timeout" },
    { failure: "truncated" },
  ] satisfies Reply[])("stops without pushing for manifest response %#", (reply) => {
    const { result, calls } = check(reply);
    expect(result.status).toBe(1);
    expect(calls).toContain("registry manifest");
    expect(calls).not.toContain("push ");
    expect(calls).toContain("logout ghcr.io");
  });

  it.each([
    { status: 401 },
    { status: 403 },
    { status: 404, body: missing.body },
    { status: 500 },
    { status: 302 },
    { status: 200, raw: "not JSON" },
    { status: 200, body: {} },
    { status: 200, body: { token: "" } },
    { status: 200, body: { token: 1 } },
    { status: 200, body: { token: "invalid\ntoken" } },
    { failure: "network" },
    { failure: "timeout" },
  ] satisfies Reply[])(
    "stops before inspecting or pushing when token acquisition fails: %#",
    (reply) => {
      const { result, calls } = check(missing, reply);
      expect(result.status).toBe(1);
      expect(calls).not.toMatch(/registry manifest|push /);
      expect(calls).toContain("logout ghcr.io");
    },
  );
});

describe("release artifact preflight", () => {
  const gate = publication
    .split("      - name: Validate the artifact ID and verification attempt\n")[1]!
    .split("\n      - name: ")[0]!
    .split("        run: |\n")[1]!
    .replace(/^ {10}/gm, "");

  function check(artifactId: string, verifiedAttempt = "2", runAttempt = "2") {
    const { directory, path } = fixture();
    const output = join(directory, "output");
    writeFileSync(output, "");
    const result = spawnSync(
      "bash",
      ["--noprofile", "--norc", "-e", "-o", "pipefail", "-c", gate],
      {
        cwd: directory,
        encoding: "utf8",
        env: {
          PATH: path,
          GITHUB_OUTPUT: output,
          ARTIFACT_ID: artifactId,
          VERIFIED_ATTEMPT: verifiedAttempt,
          GITHUB_RUN_ATTEMPT: runAttempt,
        },
      },
    );
    expect(result.error).toBeUndefined();
    return { result, output: readFileSync(output, "utf8") };
  }

  it.each(["1", "42", "9007199254740991"])("passes through a valid ID %s", (id) => {
    const { result, output } = check(id);
    expect(result.status, result.stderr).toBe(0);
    expect(output).toBe(`id=${id}\n`);
  });

  it.each(["", " ", "0", "-7", "+7", "01", "7.5", "1e3", "1,2", "21\n", "9007199254740992"])(
    "stops before emitting a downloader ID for invalid input %j",
    (id) => {
      const { result, output } = check(id);
      expect(result.status).toBe(1);
      expect(result.stderr).toContain("positive, safely representable integer");
      expect(output).toBe("");
    },
  );

  it.each([
    ["1", "2"],
    ["", "2"],
    ["", ""],
  ])(
    "rejects a verification from attempt %j in publication attempt %j",
    (verifiedAttempt, runAttempt) => {
      const { result, output } = check("42", verifiedAttempt, runAttempt);
      expect(result.status).toBe(1);
      expect(result.stderr).toContain("Rerun all jobs");
      expect(output).toBe("");
    },
  );
});

describe("container workflow publication boundary", () => {
  it("triggers only for PRs and published releases, with release guards on both jobs", () => {
    expect(workflow).toContain("pull_request:\n    branches: [main]");
    expect(workflow).toContain("release:\n    types: [published]");
    expect(workflow).not.toMatch(
      /\n {2}(push|workflow_dispatch|workflow_run|pull_request_target):/,
    );
    for (const job of [verification, publication]) {
      expect(job).toContain("github.repository == 'cludewn/WEFT'");
      expect(job).toContain("github.event_name == 'release'");
      expect(job).toContain("github.event.action == 'published'");
      expect(job).toContain("!github.event.release.draft");
      expect(job).toContain("!github.event.release.prerelease");
    }
  });

  it("grants package write only to the isolated release publisher", () => {
    expect(verification).toContain("permissions:\n  contents: read");
    expect(verification).not.toMatch(/packages:|docker login|docker push|secrets\./);
    expect(publication).toContain("permissions:\n      packages: write");
    expect(publication).toContain("environment: ghcr-release");
    expect(verification).not.toContain("environment: ghcr-release");
    expect(publication).toContain("REVIEW_GATE: ${{ vars.WEFT_GHCR_REVIEW_GATE }}");
    expect(publication.indexOf("Require the configured release environment")).toBeLessThan(
      publication.indexOf("Validate the artifact ID and verification attempt"),
    );
    expect(publication).not.toMatch(/actions\/checkout|docker (build|run)|pnpm|bash scripts\//);
    expect(publication).toContain("secrets.GITHUB_TOKEN");
    expect(publication).toContain('--username "$GITHUB_ACTOR" --password-stdin');
    expect(workflow).not.toMatch(/write-all|contents: write|secrets\.(?!GITHUB_TOKEN)|:latest/);
    for (const [, action] of workflow.matchAll(/uses: (\S+)/g)) {
      expect(action).toMatch(/^actions\/[a-z-]+@[0-9a-f]{40}$/);
    }
    expect(verification).toContain("persist-credentials: false");
  });

  it("requires all verification to succeed and transfers exactly that image", () => {
    expect(publication).toContain("needs: verify");
    expect(publication).toContain("needs.verify.result == 'success'");
    expect(workflow).not.toMatch(/continue-on-error|if: always\(\)/);
    const gates = [
      "bash scripts/check-image-release.sh",
      "corepack pnpm test",
      "docker build",
      "bash scripts/verify-image.sh",
      "docker save",
      "actions/upload-artifact@",
    ];
    for (let i = 1; i < gates.length; i++) {
      expect(verification.indexOf(gates[i - 1]!)).toBeLessThan(verification.indexOf(gates[i]!));
    }
    expect(verification).toContain("archive: true");
    expect(verification).toContain("Record the release image for security review");
    expect(verification).toContain("attempt: ${{ steps.archive.outputs.attempt }}");
    expect(publication).toContain("ARTIFACT_ID: ${{ needs.verify.outputs.artifact-id }}");
    expect(publication).toContain("VERIFIED_ATTEMPT: ${{ needs.verify.outputs.attempt }}");
    expect(publication).toContain("artifact-ids: ${{ steps.artifact.outputs.id }}");
    expect(publication.indexOf("Validate the artifact ID and verification attempt")).toBeLessThan(
      publication.indexOf("actions/download-artifact@"),
    );
    expect(publication).toContain('test "$SOURCE_SHA" = "$GITHUB_SHA"');
    expect(publication).toContain("org.opencontainers.image.licenses");
    expect(publication).toContain("digest-mismatch: error");
    expect(publication).not.toMatch(/\n {10}(github-token|repository|run-id|skip-decompress):/);
    expect(publication).toContain("sha256sum --check --status");
    expect(publication).toContain('test "$IMAGE_TAG" != v0.9.0');
    expect(publication).toContain(
      'test "$(docker image inspect --format \'{{.Id}}\' weft:validated)" = "$IMAGE_ID"',
    );
    expect(publication.indexOf("sha256sum --check")).toBeLessThan(
      publication.indexOf("docker login"),
    );
    expect(publication.indexOf("docker login")).toBeLessThan(publication.indexOf("docker push"));
    expect(publication).toContain('docker push "ghcr.io/cludewn/weft:$IMAGE_TAG"');
    expect(publication).toContain('stop("Version tag already exists; refusing to overwrite it.")');
    expect(publication).toContain('error.get("code") not in ("MANIFEST_UNKNOWN", "NAME_UNKNOWN")');
    expect(publication).toContain("build_opener(NoRedirect())");
    expect(publication.indexOf("python3 - <<'PY'")).toBeLessThan(
      publication.indexOf("docker push"),
    );
    expect(workflow).toContain(
      "group: weft-image-${{ github.event.release.tag_name || github.ref }}",
    );
    expect(verification).toContain(
      "org.opencontainers.image.source=https://github.com/cludewn/WEFT",
    );
    expect(verification).toContain("org.opencontainers.image.revision=$SOURCE_SHA");
    const probe = readFileSync(join(root, "scripts/verify-image.sh"), "utf8");
    expect(probe).toContain("--network none --read-only --cap-drop ALL");
    expect(probe).toContain('["--check", entry]');
    expect(probe).not.toContain('import("');
  });
});
