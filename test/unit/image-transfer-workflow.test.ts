import { readFileSync } from "node:fs";
import { resolve } from "node:path";
import { describe, expect, it } from "vitest";

// Remove this contract test with the temporary hosted workflow after Issue #169 verification.
const root = resolve(import.meta.dirname, "../../.github/workflows");
const production = readFileSync(resolve(root, "image.yml"), "utf8");
const fixture = readFileSync(resolve(root, "image-transfer-check.yml"), "utf8");

function step(workflow: string, name: string) {
  return workflow
    .split(`      - name: ${name}\n`)[1]!
    .split(/\n(?: {6}- name: | {2}[\w-]+:\n)/)[0]!
    .trim();
}

describe("temporary hosted image transfer workflow", () => {
  it("runs on pull requests with read-only jobs and no publication route", () => {
    expect(fixture).toContain("pull_request:\n    branches: [main]");
    expect(fixture).toContain("permissions:\n  contents: read");
    expect(fixture).toMatch(/transfer:\n {4}needs: verify[\s\S]*?permissions: \{\}/);
    expect(fixture).not.toMatch(
      /release:\n|pull_request_target|environment:|packages:|secrets\.|docker (login|push|tag)/,
    );
  });

  it("uses the publisher's Actions pins, artifact options, and identity validation", () => {
    for (const name of [
      "Check out event commit",
      "Set up Node.js",
      "Validate the artifact ID and verification attempt",
      "Download this run's verified image by artifact ID",
    ]) {
      expect(step(fixture, name)).toBe(step(production, name));
    }
    expect(step(fixture, "Upload the verified release image")).toBe(
      step(production, "Upload the verified release image").replace(
        "if: github.event_name == 'release'\n        ",
        "",
      ),
    );
    expect(step(fixture, "Check the received archive and image identity")).toBe(
      step(production, "Check archive integrity and image identity before authentication").split(
        "\n          docker tag ",
      )[0],
    );
  });

  it("expects missing IDs to fail and keeps the malformed ID away from the downloader", () => {
    const missing = step(fixture, "Reject a missing artifact ID target");
    expect(missing).toContain('artifact-ids: "9007199254740991"');
    expect(missing).toContain("continue-on-error: true");
    const malformed = step(fixture, "Validate a malformed artifact ID");
    expect(malformed.split("run: |")[1]).toBe(
      step(production, "Validate the artifact ID and verification attempt").split("run: |")[1],
    );
    expect(step(fixture, "Try download only if malformed ID passed validation")).toContain(
      "if: steps.malformed-id.outcome == 'success'",
    );
    const failures = step(fixture, "Confirm the transfer failure paths");
    expect(failures).toContain('test "$MISSING_OUTCOME" = failure');
    expect(failures).toContain('test "$MALFORMED_DOWNLOAD_OUTCOME" = skipped');
    expect(failures).toContain(
      '"$bad_sha" "$RUNNER_TEMP/verified-image/weft-image.tar" | sha256sum --check --status',
    );
  });
});
