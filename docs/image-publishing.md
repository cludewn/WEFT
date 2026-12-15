# GHCR image publication

Issue #163 adds distribution infrastructure for `ghcr.io/cludewn/weft`. It does not publish an
image by itself or change the existing source-build Compose installation. Image availability and
public visibility remain unverified until the first approved release is actually published.

## Trigger and release prerequisites

The `Container image` workflow builds the existing production Dockerfile for PRs targeting `main`.
PR jobs have only `contents: read`, never authenticate to GHCR, and never upload a release image.
Ordinary branch pushes and tag pushes do not start this workflow.

The release verification starts only on `release: published` in `cludewn/WEFT`.
Publishing a regular GitHub Release requests verification of that tag. The isolated publisher
then waits for approval through the `ghcr-release` Environment. Drafts and GitHub pre-releases
cannot publish images. A regular `0.x.y` Release is eligible for image publication. The GitHub
Release type is independent of API stability under [Semantic Versioning](https://semver.org/),
where major version zero denotes initial development.

Before publishing a GitHub Release:

- Merge and review the workflow, including the independent CodeRabbit PR review required by
  Issue #163. Require passing repository CI, including PostgreSQL integration tests.
- Verify the [release Environment settings](#configure-the-release-environment).
- Review the release commit's Dockerfile `COPY` sources, build context and `.dockerignore`, build
  arguments and other workflow inputs. Check that no credentials, private settings, or other
  sensitive material can enter any layer or the uploaded image archive. Do this before publishing
  the GitHub Release, which triggers the artifact upload.
- Ensure the release commit includes the workflow and is already reachable from `main`.
- Use a `vX.Y.Z` tag with no leading zeroes, pre-release suffix, or build metadata. It must exactly
  equal `v` plus that commit's `package.json` version. The event SHA, checked-out commit, and resolved
  tag must agree.
- Do not reuse or move published release tags. Protect release tags and restrict Release publishing
  to trusted maintainers through repository rules and permissions.
- Verify Actions are allowed to publish packages. A pre-existing GHCR package may need its Actions
  repository access configured. Do not add a personal access token to work around missing access.

The workflow also checks that the `WEFT_IMAGE` default in `compose.yaml` is `ghcr.io/cludewn/weft:v<package-version>`. Update the Compose default and `package.json` together for each release. Pull requests run the same check, plus a deployment test using a local runtime image, disposable PostgreSQL and Discord fixtures.

The workflow explicitly rejects `v0.9.0`. A successful release run writes only its exact version
tag, such as `:vX.Y.Z`.

The Release event was chosen over tag push because tag creation alone need not mean approval to
distribute an image. GitHub's `published` event also handles publication from a saved draft;
the workflow separately excludes pre-releases. Tag-push workflows can publish too early and do
not receive an event when more than three tags are pushed at once. See GitHub's
[event semantics](https://docs.github.com/en/actions/reference/workflows-and-actions/events-that-trigger-workflows#release).

## Validation and permission boundary

The read-only verification job checks the release version and `main` ancestry, runs standard
format/lint/type/unit/build checks for releases, and builds the Node.js 24 runtime image. PRs run
the image build and probe; the existing CI workflow runs their standard checks.

The offline probe checks `USER node`, the working directory, the default application command,
Node.js 24, and readable, syntactically valid `dist/index.js`, `dist/migrate.js`, and
`dist/deploy-commands.js`. It also checks that package manager links and installations are
absent and that the retained license files are readable. It overrides the entrypoint, disables
networking, and never imports or executes those files. It needs no Discord or database credentials. This is an artifact smoke check,
not proof of application startup, dependency resolution, migration success, or Discord registration.

On a release run, `verify` uploads the image archive after the required checks, including the
offline image probe, pass and the archive is prepared. The upload has a one-day retention period.
For example, if writing the security review summary fails after upload, the publisher never starts
and the artifact can remain downloadable until it expires.

Signed-in GitHub users with read access to this public repository can download the retained
artifact. The `publish` job requires successful completion of `verify` and waits for `ghcr-release`
Environment approval before it can push to GHCR with `packages: write`. Artifact downloads follow
the repository's read permissions independently of that approval, so the approval provides no
artifact confidentiality.
[GitHub's workflow artifact download requirements](https://docs.github.com/en/actions/how-tos/manage-workflow-runs/download-workflow-artifacts)
and [Environment protection rules](https://docs.github.com/en/actions/how-tos/deploy/configure-and-manage-deployments/manage-environments)
describe these separate controls.

After approval, the publisher requires a positive
artifact ID in the downloader's safe integer range and a verification result from the current
run attempt. It downloads that exact same-run artifact ID. The download fails on a mismatch when
the artifact service supplies a digest. Before authentication, publishing always checks the tar
SHA-256, image ID, event commit, and OCI source/revision/version/license labels.
It does not check out source, install dependencies, build again, or run a container. PR artifacts
cannot reach this job. Any earlier step failure prevents login and push. A registry/network failure
during push can leave uploaded blobs or an already accepted manifest even if the job reports failure;
publication is not a transaction with the workflow or GitHub Release.

After Docker login, the publisher uses Python 3's standard library on the Ubuntu runner to request
a repository-scoped pull token and GET the exact tag's manifest from GHCR over HTTPS. Only HTTP 404
with a nonempty JSON `errors` array containing only `MANIFEST_UNKNOWN` or `NAME_UNKNOWN` permits the push.
HTTP 200 blocks an existing tag. Token acquisition errors, HTTP 401/403, timeouts, transport errors,
redirects, rate limits, server errors, malformed responses, and other error codes all stop publication.
Requests use a 30-second socket timeout and a bounded response size; raw responses and credentials are not
logged. Fixed-length responses must contain exactly the bytes declared by `Content-Length`, even
when a shorter body would otherwise parse as valid JSON. The 64 KiB body limit still applies.
`docker manifest inspect` failure alone cannot distinguish these cases from tag absence.
The response interpretation follows the OCI Distribution Specification's
[manifest endpoint and error codes](https://github.com/opencontainers/distribution-spec/blob/v1.1.1/spec.md).

The OCI specification defines `MANIFEST_UNKNOWN` as a missing manifest and `NAME_UNKNOWN` as a
repository not known to the registry. An explicit authenticated 404 with either absence code supports
the first publication when the package does not exist yet. Token acquisition and repository access
must still succeed far enough to obtain that response. An unstructured 404, authorization denial, or
any other error remains a stop condition. Actual GHCR first-publication responses and permissions are
unverified locally and must be checked during the first authorized release. Do not bypass the check
or add credentials to force it through.

The existing per-tag concurrency group serializes runs of this workflow for the same release tag.
It does not lock GHCR or other writers. There is still a check-to-push (TOCTOU) window: another writer
outside that concurrency group can publish after the check and before this push. No registry-side
atomic create-if-absent operation is used, so this guard does not guarantee complete tag immutability.
Restrict registry writers and retain digest references; do not describe the preflight as an atomic lock.

Authentication uses the job's short-lived `GITHUB_TOKEN` over `--password-stdin` with a temporary
Docker configuration, removed on exit. No long-lived registry secret is needed. Actions are pinned
to full commit SHAs. Their official release tags and action manifests were checked for these pins:

- `actions/checkout` v7.0.1: `3d3c42e5aac5ba805825da76410c181273ba90b1`
- `actions/setup-node` v6.5.0: `249970729cb0ef3589644e2896645e5dc5ba9c38`
- `actions/upload-artifact` v7.0.2: `cf430e030ddbb5b0abf93d22962f4752f3646cd9`
- `actions/download-artifact` v8.0.2: `9000827ccba6bdab643e8b6fd33ac0654aef8333`

## Configure the release Environment

A repository administrator must create and configure `ghcr-release` before any release uses this
workflow. A workflow reference can create an Environment with no protection rules. Set up the
required reviewers before enabling it for the release process.

1. Open **Settings → Environments → ghcr-release**. Enable **Required reviewers** under
   **Deployment protection rules** and list the trusted reviewers who will inspect the release
   artifact. GitHub requires approval from one listed reviewer.

   - If a sole maintainer starts the release and also approves it, list that maintainer as a
     required reviewer and disable **Prevent self-review**. Record this approval as self-review.
   - If a separate reviewer approves the release, **Prevent self-review** can be enabled to
     require approval by someone other than the initiator. Record the separate reviewer's approval
     as third-party review.

   Disable **Allow administrators to bypass configured protection rules** in both cases.

2. Under **Deployment branches and tags**, choose **Selected branches and tags**. Add a **Tag**
   rule for the intended release tag or approved release tag pattern. Leave branch rules empty.
   The workflow still enforces the stable tag syntax, upstream repository and main ancestry.
3. After saving the protection rules, add the Environment variable
   `WEFT_GHCR_REVIEW_GATE=required-reviewers`. Define it only in this Environment. The publisher
   stops when the variable is missing or different, which also covers an unconfigured,
   automatically created Environment. The variable records configuration intent. GitHub's
   Required reviewers rule enforces the review.
4. Reopen the Environment settings. Verify that **Required reviewers** is enabled, the reviewer
   list and **Prevent self-review** match the approval process, and administrator bypass is
   disabled. Verify the tag rule and variable. Check that the variable name has no organization-
   or repository-level value. Before any approval, confirm the release workflow shows `publish`
   waiting for `ghcr-release` review after `verify` succeeded. If review is unavailable or the
   publisher does not wait, stop the release and correct the settings.

The Environment uses no extra registry credentials. See
[GitHub's Environment setup](https://docs.github.com/en/actions/how-tos/deploy/configure-and-manage-deployments/manage-environments).

## Review the release artifact before approval

1. Open the upstream **Container image** run for the release. On the latest attempt,
   require successful `verify` and a waiting `publish` deployment. Read `verify`'s
   **Image pending security review** summary. Record the run ID, attempt, source commit,
   version tag, artifact ID, ZIP digest, tar SHA-256 and image ID. Confirm the source commit
   agrees with the release event, the run, and the commit resolved by the intended release tag.
2. Fetch the exact artifact ID with an account authorized to read Actions artifacts.
   Confirm the API returns the same ID, run and commit, the name `verified-image-<attempt>`
   and `expired: false`. Check the current run attempt too. For example, with the summary
   values set as shell variables in a disposable review directory:

   ```bash
   set -euo pipefail
   repo=cludewn/WEFT
   gh api "repos/$repo/actions/runs/$run_id" > run.json
   jq -e --arg attempt "$attempt" --arg sha "$source_sha" \
     '.event == "release" and (.run_attempt | tostring) == $attempt and .head_sha == $sha' run.json
   gh api "repos/$repo/actions/artifacts/$artifact_id" > artifact.json
   jq -e --arg id "$artifact_id" --arg run "$run_id" --arg name "verified-image-$attempt"      --arg sha "$source_sha"      '(.id | tostring) == $id and (.workflow_run.id | tostring) == $run and
      .workflow_run.head_sha == $sha and .name == $name and .expired == false' artifact.json
   gh api "repos/$repo/actions/artifacts/$artifact_id/zip" > verified-image.zip

   # zip_sha is the artifact ZIP SHA-256 from verify, if supplied.
   if [[ -n "${zip_sha:-}" ]]; then
     printf '%s  verified-image.zip\n' "${zip_sha#sha256:}" | sha256sum --check
   fi
   test "$(unzip -Z1 verified-image.zip)" = weft-image.tar
   unzip -p verified-image.zip weft-image.tar > weft-image.tar
   printf '%s  weft-image.tar\n' "$tar_sha" | sha256sum --check
   ```

   The remaining variables are `run_id`, `attempt`, `artifact_id`, `source_sha`
   and `tar_sha`, all from the summary. See
   [GitHub's artifact metadata and download endpoints](https://docs.github.com/en/rest/actions/artifacts).

3. In an isolated Docker environment, load the verified tar and inspect `weft:validated`.
   Require the expected image ID, `linux/amd64`, OCI source
   `https://github.com/cludewn/WEFT`, revision equal to the verified commit, version equal
   to the release tag, and license `MIT`. Run the offline probe if repeating runtime checks.
   Use the tar as the scanner input with a current database. Record the build's resolved base
   digest from the verify logs, installed package evidence, scanner and DB versions, and
   findings and dispositions for this exact image. Reassess any changed dependencies and
   residual findings against the [technical security record](pre-release-security.md).
   Unresolved Critical or High findings require a technically justified decision before approval.
4. Record the audit outcome with the run ID, attempt, artifact ID, tar SHA-256, image ID and
   commit. Recheck that the run is still on the same attempt and the artifact has not expired.
   Only then use **Review deployments → ghcr-release → Approve and deploy** and reference the
   audit evidence in the approval. Reject if identity or evidence is incomplete. See
   [GitHub's review instructions](https://docs.github.com/en/actions/how-tos/deploy/configure-and-manage-deployments/review-deployments).

A one-day artifact expiry, failed identity check, replaced artifact, rebuild, or new attempt
invalidates the approval evidence. Use **Re-run all jobs** and repeat verification and auditing
with the new artifact. A publish-only retry can inherit outputs from a prior attempt. The
publisher rejects those outputs, even if the old artifact is still downloadable.

## Hosted transfer verification

Both `verify` and `transfer` passed on
[Issue #169's GitHub-hosted run](https://github.com/cludewn/WEFT/actions/runs/49000959989),
attempt 1, for [PR #170](https://github.com/cludewn/WEFT/pull/170) at
`3a0019c4ea1dcd5b22f650ad56a0ee338ccbc2b1`.
The same-run artifact transfer by ID passed, including the tar SHA-256, image ID, source
commit and OCI label checks. The logs confirmed rejection of a nonexistent ID, a malformed
ID before download and an incorrect tar SHA-256. Each release still requires review of its
own artifact and approval through `ghcr-release`.

## Inspecting the image and its origin

For local validation, without starting the application or reading an environment file:

```sh
docker build --target runtime -t weft:image-check .
bash scripts/verify-image.sh weft:image-check
```

Once an approved release's image is present, substitute its exact tag for `vX.Y.Z`. These commands
also apply to the recovery checks below when a push succeeded but later bookkeeping failed:

```sh
docker buildx imagetools inspect ghcr.io/cludewn/weft:vX.Y.Z
docker pull ghcr.io/cludewn/weft:vX.Y.Z
docker image inspect ghcr.io/cludewn/weft:vX.Y.Z --format '{{json .RepoDigests}} {{json .Config.Labels}}'
bash scripts/verify-image.sh ghcr.io/cludewn/weft:vX.Y.Z
```

Compare the registry digest with the publication summary or the original `docker push` output. Check
`org.opencontainers.image.source=https://github.com/cludewn/WEFT`, the revision against the release
tag's commit and run summary, and the version against the tag and `package.json`. The source label
links the GHCR package to this repository. OCI labels and run records describe origin; they are not
cryptographic provenance attestations. No signing or OIDC/attestation permissions are introduced.
Use the recorded `ghcr.io/cludewn/weft@sha256:...` reference when an immutable image identity is needed;
version tags can still be overwritten by an authorized registry writer.

The workflow builds `linux/amd64` on the GitHub-hosted Ubuntu runner. The Dockerfile pins the
official Node base by digest. A rebuild can still differ because the runtime resolves targeted APT
updates at build time and the release run supplies its own labels. Use the image produced by the
actual release run for the checks in the [pre-release security review](pre-release-security.md).

## Failure and first-publication checks

A GitHub Release can be visible before its image finishes building or even when publication fails.
Normally, announce availability only after the run succeeds and the registry is checked. If the
manifest was accepted but later bookkeeping failed, availability can instead be confirmed through
the recovery checks below; the workflow itself remains failed. Release edits, ordinary pushes, and
promoting an already published prerelease do not trigger this workflow again.
After diagnosing a failure, inspect the exact version's registry state and digest before deciding
whether a retry is needed. An existing tag stops a rerun, including when the previous push succeeded
but a later summary step failed. Before confirming that image as available:

- Confirm that the original verification job passed for the approved release commit.
- Resolve and record the existing registry digest. Compare it with the original push output or
  summary. If that record is missing, compare the pulled image ID with the retained verified image
  artifact. Do not substitute the archive checksum or image ID for the registry manifest digest.
- Pull and inspect the image by that digest. Check its source label, revision against the release
  commit, and version against the release tag and that commit's `package.json`.
- Run the offline probe against the digest reference and confirm the intended package visibility.
- Record the digest and these verification results as operator-confirmed recovery, separately from
  the failed workflow result. If the evidence is incomplete or inconsistent, do not claim availability.

Preserve the existing tag and digest; do not delete or republish them as routine recovery. If the
published image is wrong, prepare a corrected version through the normal review process.

When absence is explicitly confirmed and the failure has been addressed, use **Re-run all jobs**
on the original release workflow. The new attempt rebuilds and uploads a new artifact for a fresh
security review. The release still requires the same tag-absence check. Authentication, transport,
or unexpected-response failures require diagnosis and a new check. A failure during push leaves the outcome uncertain
until the registry is inspected. Do not move a release tag to repair a version mismatch.

This protection applies to runs whose release commit contains this guard. A rerun retains the
original event's SHA and ref; later workflow changes do not retrofit earlier runs. Do not retry an
older unguarded publication run as a recovery shortcut. See GitHub's
[rerun behavior](https://docs.github.com/en/actions/how-tos/manage-workflow-runs/re-run-workflows-and-jobs).

During the first authorized publication, separately verify package repository association, package
visibility, anonymous pull if intended to be public, the digest and labels, and the offline probe.
New GHCR packages can default to private. This workflow does not change visibility settings.
Actual GHCR publication and these checks are deliberately outside Issue #163 implementation.
