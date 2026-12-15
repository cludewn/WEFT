# Pre-release security review (Issue #169)

Reviewed on 2026-12-13 (JST) from `c65de4f953e1b2cee15cf1ebe98cdea64e0140e5`.
Scope is [Issue #169](https://github.com/cludewn/WEFT/issues/169) and the WEFT 0.1.0 release
candidate. This is an implementation and verification record. The previous dependency review is
in [Issue #138's record](development-dependency-security.md).

## Dependencies

The npm registry published all seven candidates. UTC publication dates for the selected versions
are listed below. Parent constraints and distribution integrity came from the registry. Targeted
pnpm resolution provided the ESLint graph. The patch-only Discord edges were updated in the
lockfile from registry integrity with the same dependency shape, then verified through a fresh
frozen installation and installed resolution. The existing esbuild override remains the only
override. The manifest changes only the minimum versions of two existing development dependencies.

| Package                | Before → after   | Published (UTC) | Parent constraints                                                                                      |
| ---------------------- | ---------------- | --------------- | ------------------------------------------------------------------------------------------------------- |
| `ws`                   | 8.21.2 → 8.23.2  | 2026-12-09      | `@discordjs/ws@1.2.3` uses `^8.17.0`                                                                    |
| `cross-spawn`          | 7.0.6 → 7.1.2    | 2026-11-29      | ESLint 10.8.0 and 10.15.0 both use `^7.0.6`                                                             |
| `undici`               | 6.29.1 → 6.29.2  | 2026-12-04      | `discord.js@14.27.0` and `@discordjs/rest@2.6.3` both use `^6.27.0`                                     |
| `eslint`               | 10.8.0 → 10.15.0 | 2026-11-13      | Direct dev dependency, `^10.15.0`                                                                       |
| `@eslint/config-array` | 0.23.5 → 0.23.6  | 2026-11-13      | ESLint 10.15.0 uses `^0.23.6`                                                                           |
| `typescript-eslint`    | 8.66.0 → 8.73.0  | 2026-11-16      | Direct dev dependency, `^8.73.0`. Accepts ESLint 10 and TypeScript 5.9.3                                |
| `minimatch`            | 10.2.6 → 11.0.12 | 2026-12-08      | ESLint and its config-array use `^11.0.5`. `@typescript-eslint/typescript-estree@8.73.0` uses `^11.0.1` |

The ESLint parents previously required minimatch 10. Their upstream migration permits a single
minimatch 11.0.12 without a major-version override. Minimatch 11.0.12 also clears the later
11.x matcher-cache and compile-time advisories
([GHSA-3924-r96c-gp9w](https://github.com/advisories/GHSA-3924-r96c-gp9w),
[GHSA-hqmv-qgp3-jx75](https://github.com/advisories/GHSA-hqmv-qgp3-jx75),
[GHSA-cf2h-pxjq-68xw](https://github.com/advisories/GHSA-cf2h-pxjq-68xw)).
The lockfile retains unrelated resolutions where the upgraded parents permit it. The new
development dependency paths come from ESLint's file-entry-cache and plugin-kit requirements,
the typescript-eslint version family, and minimatch's new glob matcher. Config-array 0.23.7 was
resolved on the first pass. The supported 0.23.6 candidate suffices. No direct dependency was
added or removed and no application dependency range changed.

| Advisory                                                                                                                                                                                         | Severity | Affected baseline and execution condition                                                                                                                                                    | Resolution                                       |
| ------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------ | -------- | -------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- | ------------------------------------------------ |
| [GHSA-37g9-w4hg-h9qr](https://github.com/advisories/GHSA-37g9-w4hg-h9qr)                                                                                                                         | High     | `ws@8.21.2` can exhaust memory through automatic pong buffering with a hostile peer. WEFT uses it for the Gateway client.                                                                    | 8.23.2, first fix 8.23.0                         |
| [GHSA-ghv9-86vm-4v8m](https://github.com/advisories/GHSA-ghv9-86vm-4v8m)                                                                                                                         | Critical | `cross-spawn@7.0.6` can execute unintended commands through Windows batch-file spawning with attacker-influenced inputs. Development graph only.                                             | 7.1.2, first fix 7.1.0                           |
| [GHSA-m6qr-m48x-3xhh](https://github.com/advisories/GHSA-m6qr-m48x-3xhh), [GHSA-w3gc-668g-rf8f](https://github.com/advisories/GHSA-w3gc-668g-rf8f)                                               | High     | The same Windows helper can inject arguments with misquoted input or commands with a non-plain executable name or path. Linux deployment does not use this helper.                           | 7.1.2, fixes in 7.1.0 and 7.1.1 respectively     |
| [GHSA-g3hv-75wg-m249](https://github.com/advisories/GHSA-g3hv-75wg-m249), [GHSA-c859-jr93-m5j4](https://github.com/advisories/GHSA-c859-jr93-m5j4)                                               | Moderate | `minimatch@10.2.6` risks glob expansion DoS and inaccurate escape matching with crafted patterns. Development graph only.                                                                    | 11.0.12, fixes in 11.0.1 and 11.0.8 respectively |
| [GHSA-h5rf-4xrf-76mc](https://github.com/nodejs/undici/security/advisories/GHSA-h5rf-4xrf-76mc)                                                                                                  | High     | `undici@6.29.1` can terminate the process when the HTTP/1.1 peer closes a backpressured response. Discord REST uses Undici requests.                                                         | 6.29.2                                           |
| [GHSA-fgj4-8x8v-fqhm](https://github.com/nodejs/undici/security/advisories/GHSA-fgj4-8x8v-fqhm), [GHSA-5p8q-mfqp-v63m](https://github.com/nodejs/undici/security/advisories/GHSA-5p8q-mfqp-v63m) | High     | The same version can misverify TLS on an explicit-SNI cross-origin redirect or drop TLS options on an environment-proxy route. WEFT has no configurable redirect or proxy-agent entry point. | 6.29.2                                           |
| [GHSA-qfv9-2fjm-5p4m](https://github.com/nodejs/undici/security/advisories/GHSA-qfv9-2fjm-5p4m)                                                                                                  | Low      | Configured proxies sharing custom headers can expose proxy credentials. That setup is outside WEFT's Discord transport.                                                                      | 6.29.2                                           |

| pnpm audit scope | Baseline (exit 1 with findings) | Candidate (exit 0) |
| ---------------- | ------------------------------- | ------------------ |
| Full lockfile    | 1 Critical, 3 High, 2 Moderate  | 0                  |
| Production only  | 1 High                          | 0                  |

Those counts come from the saved npm registry responses. Upstream maintainer disclosures can
appear there later. The four December Undici disclosures in the table were checked directly
against the [6.29.2 security release](https://github.com/nodejs/undici/releases/tag/v6.29.2)
and were absent from the baseline npm response.

The follow-up compared these additional records against the actual lockfile versions. None of the
four IDs was in the saved full or production npm audit responses. The npm counts above are
unchanged. Affected ranges and first fixes below are for the relevant release line.

| Maintainer advisory                                                                                | Severity | Affected range                 | First fix | Baseline and selected version                                                                                                                 |
| -------------------------------------------------------------------------------------------------- | -------- | ------------------------------ | --------- | --------------------------------------------------------------------------------------------------------------------------------------------- |
| [GHSA-rx28-c24h-x234](https://github.com/websockets/ws/security/advisories/GHSA-rx28-c24h-x234)    | High     | `ws >=8.0.0 <8.23.2`           | `8.23.2`  | `8.21.2` was affected by peer-triggered memory exhaustion through retained fragment buffers. The selected `8.23.2` resolves it.               |
| [GHSA-w7p6-25gg-jppr](https://github.com/websockets/ws/security/advisories/GHSA-w7p6-25gg-jppr)    | High     | `ws >=8.0.0 <8.23.2`           | `8.23.2`  | `8.21.2` was affected by a peer-triggered uncaught exception during frame parsing. The selected `8.23.2` resolves it.                         |
| [GHSA-2mvf-44v5-7m6v](https://github.com/isaacs/minimatch/security/advisories/GHSA-2mvf-44v5-7m6v) | Low      | `minimatch >=11.0.6 <=11.0.10` | `11.0.11` | Baseline `10.2.6` is outside the range. The selected `11.0.12` includes the fix for shared-cache poisoning via inherited matcher options.     |
| [GHSA-49wm-jrhm-7jr8](https://github.com/isaacs/minimatch/security/advisories/GHSA-49wm-jrhm-7jr8) | Low      | `minimatch >=11.0.3 <=11.0.11` | `11.0.12` | Baseline `10.2.6` is outside the range. The selected `11.0.12` fixes shared-cache collisions between distinct numeric and null option values. |

The four additional advisories therefore require no further dependency changes in this branch.

## WEFT container

Both stages share the official Node.js 24.24.0 Bookworm slim base. The pinned index and the moving
`node:24-bookworm-slim` tag resolved to the same digest during this review. This
[Node security release](https://nodejs.org/en/blog/release/v24.24.0) already includes the December
Node fixes and provides built-in Undici 7.30.4, OpenSSL 3.5.10, zstd 1.6.0 and
zlib 1.4-02826db. The before and after WEFT images use this same base for the comparison.

APT simulated and then installed the following 16 existing binary package updates from
Bookworm Security, with no new packages or removals. The production image's dpkg inventory
confirmed the versions. Review the list when updating the official base.

| Binary packages                                                                                              | Base → final (amd64)                                             | Main findings covered                                              |
| ------------------------------------------------------------------------------------------------------------ | ---------------------------------------------------------------- | ------------------------------------------------------------------ |
| `bsdutils`, `libblkid1`, `libmount1`, `libsmartcols1`, `libuuid1`, `mount`, `util-linux`, `util-linux-extra` | `2.38.1-5+deb12u3` → `2.38.1-5+deb12u4` (epoch `1:` on bsdutils) | CVE-2026-53613, CVE-2026-13595, CVE-2026-27456, CVE-2026-53615     |
| `libc-bin`, `libc6`                                                                                          | `2.36-9+deb12u14` → `2.36-9+deb12u15`                            | CVE-2026-136270, CVE-2026-115819, CVE-2026-121758, CVE-2026-126765 |
| `libpam-modules`, `libpam-modules-bin`, `libpam-runtime`, `libpam0g`                                         | `1.5.2-6+deb12u2` → `1.5.2-6+deb12u3`                            | CVE-2025-6020, CVE-2024-22365                                      |
| `libzstd1`                                                                                                   | `1.5.4+dfsg2-5` → `1.5.4+dfsg2-5+deb12u1`                        | CVE-2026-124851                                                    |
| `zlib1g`                                                                                                     | `1:1.2.13.dfsg-1` → `1:1.2.13.dfsg-1+deb12u1`                    | CVE-2026-85091, CVE-2026-27171                                     |

Runtime removal covers npm 11.21.3, npx, Corepack 0.37.0 and Yarn 1.22.22, their bundled code and
the associated executable links. The runtime retains copies of the three upstream license files
under `/usr/local/share/licenses`. Their bytes matched the base, and the app's license files and
Debian and Node license material remain available. The build stage still uses Corepack and pnpm
11.20.0. The image still runs at UID 1000 and supports the app, migration and command registration
entrypoints. The real Gateway selector returned `false`, with `ws@8.23.2` loaded through
`@discordjs/ws@1.2.3`. Both Discord.js and `@discordjs/rest@2.6.3` resolved `undici@6.29.2`.

The comparison uses Trivy 0.77.0 vulnerability DB schema 2, updated
2026-12-12 13:08:19 UTC, downloaded 2026-12-12 15:04:43 UTC. Scans cover OS and library
packages on Linux/amd64. The numbers are package/advisory pairs, with source-package issues
sometimes repeated for related binaries.

| Image / merged scan             | Critical | High | Medium | Low | Unknown |
| ------------------------------- | -------: | ---: | -----: | --: | ------: |
| Official Node base              |        1 |   46 |    124 |  99 |      16 |
| Baseline WEFT                   |        1 |   47 |    124 |  99 |      16 |
| Candidate WEFT                  |        1 |    8 |     93 |  89 |      16 |
| Official `postgres:18-bookworm` |        4 |  126 |    275 | 215 |      31 |
| Official `postgres:18`          |        2 |  102 |    176 | 176 |      31 |

| Audited image                | Image ID (config digest)                                                  | OCI index or Linux/amd64 manifest                                                                                                                                |
| ---------------------------- | ------------------------------------------------------------------------- | ---------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| `node:24.24.0-bookworm-slim` | `sha256:171871cd5a058e209fa2aa446dd48b41e2eeb0f86e81b9f5b2b1d22c65192670` | Index `sha256:115c0283a4266dd3efe6c0cd3841738842d8fd66fb8b4fd2eebbaee2ff7d27b8`, amd64 `sha256:987aaf3d2df4ec9686fff519d7a4f88b30843b1eed8576c14a045db49fcced96` |
| Local baseline WEFT          | `sha256:1103f24e009ef406914a0a425e9beadb21684139e5c91108523d1c6dd23deb86` | Export manifest `sha256:044086c3e83ff32b1316c17e3eb2115ed9f6c65175a9b4d826b9102081631758`                                                                        |
| Local candidate WEFT         | `sha256:21a46c592c555e593a808d0f5a08df5b093ce6fa73d2b9b220523132d86ed66b` | Export manifest `sha256:5ecea07fed472c7f4d9ff04ddeadee1bd380656ae51769e61233b711337079f8`                                                                        |
| `postgres:18-bookworm`       | `sha256:b13c09fd6715320d084ad6f6f91373d07129f4678d3776b63291f1354a838be3` | Index `sha256:e742a2668255221388004f3a42b6150a2103f5054ab3a4a93ae9e4f01e551c35`, amd64 `sha256:e7213419f07ddec4185ba84d357ab644cf19c52e7ef95ac59ff37cb6c8e1c763` |
| `postgres:18`                | `sha256:71351f08f4be0e8675d0c8c35c7613b37a8e247e1a346e87ae06592cfa6e2b63` | Index `sha256:64c8b0d31e4ab6ea665e8426ea406a94bf52de3c05b3a4a8bf713704eefa9328`, amd64 `sha256:32f5fdbf4d27ebe0d4552313126a593400f40b21bff207e43617b2305838bce3` |

The WEFT images were scanned from `docker save` archives. Their export manifest digests identify
those local archives, which have no registry repository digest. The npm-bundled Undici 6.29.1,
tar 7.5.22, glob 13.0.6 and minimatch 10.2.5 remain recoverable from the base layers.
A scanner that reports individual layers can still flag them. The runtime filesystem hides
the tools with deletion entries and contains the updated Debian files. Base-layer review still
matters for redistribution, derived images, build tooling and scanners that examine every blob.

### Remaining WEFT findings

| Advisory and installed package                                                                                          | Condition and impact                                                                                                                                                                                                         | Disposition and re-evaluation                                                                                              |
| ----------------------------------------------------------------------------------------------------------------------- | ---------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- | -------------------------------------------------------------------------------------------------------------------------- |
| Critical [CVE-2023-45853](https://security-tracker.debian.org/tracker/CVE-2023-45853), `zlib1g 1:1.2.13.dfsg-1+deb12u1` | Heap overflow in MiniZip archive creation with attacker-sized metadata. Debian Bookworm does not build the affected code into zlib1g, and the image's libz exports no `zipOpenNewFileInZip*` symbol.                         | Debian records the source-package finding. Re-evaluate if MiniZip is introduced or Debian changes the binary packaging.    |
| High CVE-2026-41992, `gzip 1.12-1`                                                                                      | Information disclosure or crash when the same gzip decompression process receives specially crafted LZW and LZH inputs. The app never launches gzip on user-supplied files.                                                  | No Bookworm fixed package in the scan. Re-evaluate on a Debian update or a new archive-processing path.                    |
| High CVE-2026-54369, `libacl1 2.3.1-3`                                                                                  | A privileged ACL caller operating on attacker-controlled path components can redirect ACL reads or writes and enable privilege escalation. WEFT runs non-root with Compose capability restrictions and has no such ACL path. | No Bookworm fixed package in the scan. Re-evaluate on a Debian update or a change to privileges, mounts or file handling.  |
| High CVE-2026-16742, `libsystemd0` and `libudev1 252.39-1~deb12u2`                                                      | Forged home records can elevate privileges when processed by systemd-homed. The applicable daemon is absent in the image.                                                                                                    | No Bookworm fixed package in the scan. Re-evaluate if the daemon enters the image or a fix lands.                          |
| High CVE-2025-69720, `libtinfo6`, `ncurses-base`, `ncurses-bin 6.4-4`                                                   | `infocmp` can overflow its stack when analyzing hostile terminfo. The binary is present, but the app and operational entrypoints do not invoke it.                                                                           | No Bookworm fixed package in the scan. Re-evaluate on a Debian update or if operator automation accepts external terminfo. |
| High CVE-2026-9538, `perl-base 5.36.0-7+deb12u4`                                                                        | Archive::Tar may allocate memory from an untrusted tar entry size. The affected Perl module is absent from the slim runtime.                                                                                                 | Re-evaluate on a Debian update or if Perl archive tooling is added.                                                        |

Trivy showed no remaining fixed version for the merged WEFT filesystem, including lower
severities. The scoped upgrades covered the currently applicable Medium and Low Debian fixes.
The late Undici patch also addresses its Low proxy-credential issue.

## PostgreSQL images

Runtime Compose retains `postgres:18-bookworm`, PostgreSQL **18.7-1.pgdg12+5** on Debian
**12.15**. CI retains `postgres:18`, PostgreSQL **18.7-1.pgdg13+5** on Debian **13.8**.
The observed `postgres --version` and dpkg package versions agree. The tags and any existing
containers remain untouched. The upstream [18.7 notes](https://www.postgresql.org/docs/release/18.7/)
and [PostgreSQL 18 security list](https://www.postgresql.org/support/security/18/) were checked
separately from the Debian scanner because the engine is supplied by PGDG.

### Remaining Critical and High findings

The Bookworm image shares the WEFT gzip, acl, MiniZip, ncurses and systemd records above at
the same versions, except its `zlib1g` is still `1:1.2.13.dfsg-1`. Trixie has acl
`2.3.2-2+b1`, ncurses `6.5+20250216-2` and systemd `257.13-1~deb13u1`. In both images,
libz has no MiniZip symbols and the systemd-homed executable is absent. The Bookworm and Trixie
PostgreSQL images also have the following paths. Preserve the existing loopback binding,
authenticated database access, and named-volume boundary when assessing the deployment.

| Advisory and installed component                                                                                                                                                                              | Required input and impact                                                                                                                                                                                                                                                                                                                                           | Disposition                                                                                                                                                                                                                                                                                             |
| ------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- | ------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- | ------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| Critical CVE-2026-6653, `libxml2 2.9.14+dfsg-1.3~deb12u6` (Bookworm), `2.12.7+dfsg+really2.9.14-2.1+deb13u3` (Trixie)                                                                                         | Crafted XML with entity resolution can cause a use-after-free and backend DoS. PostgreSQL links libxml2 and an authenticated SQL client can use XML functionality. WEFT's SQL does not process Discord content as XML.                                                                                                                                              | Debian has no stable fix for these lines. Recheck each upstream image and before exposing SQL/XML or admitting untrusted database clients. The linked library is applicable even though the WEFT path does not exercise it. [Debian tracker](https://security-tracker.debian.org/tracker/CVE-2026-6653) |
| High CVE-2026-86138, CVE-2026-86140, CVE-2026-86142, CVE-2026-86143, CVE-2026-86144, same libxml2 builds                                                                                                      | A crafted dictionary input can corrupt heap memory, a hostile validation diagnostic can overflow a stack buffer, an oversized XPointer can corrupt heap memory, a malformed output length can affect a write callback, and XInclude can lose parser flags and trigger outbound access or disclosure. Each requires the corresponding XML API, document or callback. | SQL/XML is a real boundary for authenticated clients. WEFT does not enable XInclude or accept XML input. No supported Debian build at the reviewed tags contains these fixes. Recheck on upstream refresh or XML feature changes.                                                                       |
| High CVE-2026-74860, same libxml2 builds                                                                                                                                                                      | Crafted input to the libxml2 Python bindings can free memory twice. PostgreSQL's C XML linkage is a different entry point.                                                                                                                                                                                                                                          | Do not add Python libxml2 workloads to the images without review. Recheck the bindings and upstream package at refresh.                                                                                                                                                                                 |
| Critical CVE-2025-7458 (Bookworm), High CVE-2026-11822, CVE-2026-11824 (Bookworm), CVE-2026-119373 and CVE-2026-119379 (both), CVE-2026-119374 (Trixie), `libsqlite3-0 3.40.1-2+deb12u2` / `3.46.1-7+deb13u2` | Respectively require crafted SQLite SQL with excessive sort expressions, crafted FTS5 data or indexes, or a crafted SQLite session changeset. Impacts include DoS, memory disclosure and code execution.                                                                                                                                                            | PostgreSQL does not execute SQLite SQL. No SQLite CLI is installed. Assess before adding any SQLite consumer or processing external database files and recheck stable Debian package fixes.                                                                                                             |
| High CVE-2023-2953 (Bookworm), `libldap-2.5-0 2.5.13+dfsg-5`                                                                                                                                                  | Reachability requires LDAP operations exercising the vulnerable decoder or server. A NULL dereference can crash it. The image has a linked client library and no `slapd`.                                                                                                                                                                                           | WEFT's database setup does not enable LDAP auth. Re-evaluate before configuring LDAP or after a Debian update.                                                                                                                                                                                          |
| High CVE-2026-107364, CVE-2026-112315 through CVE-2026-112323, CVE-2026-118380, CVE-2026-119079, CVE-2026-71199 and CVE-2026-71200 (Bookworm), Kerberos runtime libraries `1.20.1-2+deb12u5`                  | The KDC cases require Kerberos protocol or PKINIT input and can exhaust CPU/memory or crash the KDC. The kadmind cases require RPC/GSS management requests, some authenticated, and can cause DoS or affect protected request data. CAMMAC tampering requires a Kerberos authentication-indicator path.                                                             | Neither `krb5kdc` nor `kadmind` is installed. WEFT's disposable and reference DB setup uses password authentication. Re-evaluate if Kerberos is enabled or Debian publishes fixes.                                                                                                                      |
| High CVE-2025-6020, CVE-2026-136270 and CVE-2026-53613 (Bookworm), PAM `1.5.2-6+deb12u2`, glibc `2.36-9+deb12u14`, util-linux `2.38.1-5+deb12u3`                                                              | Local PAM namespace path manipulation, a crafted locale variable passed to an AT_SECURE process, or privileged mount path replacement can give access outside the intended path or elevate privileges.                                                                                                                                                              | Fixed packages are available, as demonstrated in WEFT. Await an official database image refresh. No WEFT path supplies PAM namespace configuration or privileged mount arguments. Recheck when the tag moves or deployment grants new local access.                                                     |
| High CVE-2026-124851 (both), `libzstd1 1.5.4+dfsg2-5` / `1.5.7+dfsg-1`, and CVE-2026-85091 (Bookworm), `zlib1g 1:1.2.13.dfsg-1`                                                                               | Zstd compression under the affected conditions can disclose stale memory. Crafted bytes entering the affected gzip I/O path can corrupt the heap. PostgreSQL and its tools can use these linked libraries.                                                                                                                                                          | Compatible fixes are available upstream in Bookworm and zstd in Trixie. Avoid untrusted compressed artifacts on the backup/restore path. Re-scan refreshed official tags.                                                                                                                               |
| High CVE-2026-136270 (Trixie), glibc `2.41-12+deb13u5`                                                                                                                                                        | Privileged process with a hostile locale environment can escalate local privileges.                                                                                                                                                                                                                                                                                 | Debian fixes exist. Await the CI image refresh and recheck on tag change. CI starts a disposable service using fixed test settings.                                                                                                                                                                     |
| High CVE-2026-107494 and CVE-2026-124709 (Trixie), OpenSSL `3.5.9-1~deb13u1`                                                                                                                                  | Hostile QUIC traffic or stream handling can exhaust memory. The PostgreSQL service uses PostgreSQL over TCP.                                                                                                                                                                                                                                                        | Debian has `3.5.10-1~deb13u1`. Await the official image refresh, then re-scan. Re-evaluate before using the runtime for QUIC.                                                                                                                                                                           |
| High CVE-2026-76642, CVE-2026-78408, CVE-2026-78409, CVE-2026-78410 (Trixie), util-linux `2.41.5-0+deb13u1`                                                                                                   | A reachable privileged mount helper, cgroup namespace join or crafted mount source/component can trigger post-hooks, leak privileges or redirect mount effects.                                                                                                                                                                                                     | Unprivileged SQL clients do not get these execution paths. No Trixie fix shown by the scanner. Recheck official tag and any change to mount helpers or privileges.                                                                                                                                      |
| High CVE-2026-24882 (Trixie), GnuPG `2.4.7-21+deb13u1` family, binary rebuilds `+b5` where packaged                                                                                                           | Data reaching GnuPG tpm2daemon can overflow a stack buffer. The CI PostgreSQL service is not configured with a TPM or GnuPG service.                                                                                                                                                                                                                                | Recheck on upstream refresh or if an operator changes that workload.                                                                                                                                                                                                                                    |
| High CVE-2026-9538 (both), Perl `5.36.0-7+deb12u4` / `5.40.1-6+deb13u1`                                                                                                                                       | Archive::Tar 2.40 / 3.02_001 is installed. Processing untrusted tar metadata can exhaust memory. PostgreSQL's reference startup and WEFT backup path do not invoke Archive::Tar.                                                                                                                                                                                    | Defer pending a stable fix. Re-evaluate any external tar handling or tag refresh.                                                                                                                                                                                                                       |

Both images package `gosu 1.20` built with Go **1.24.6**. Trivy's Go findings are version
matches on the embedded standard library. The stock entrypoint runs gosu for credential switching
and exec. It does not run gosu as a network service or feed it certificates, URLs, HTTP,
mail, XML, templates or attacker-selected rooted paths. These matches are deferred pending
an official image with a rebuilt gosu. Re-evaluate when gosu, its use, or the official images change.

| Severity | CVEs in gosu's Go standard library                                                                                                              | Input needed and impact                                                                                                                                                                                              |
| -------- | ----------------------------------------------------------------------------------------------------------------------------------------------- | -------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| Critical | CVE-2025-68121                                                                                                                                  | TLS session resumption with changed or untrusted identity can bypass certificate validation.                                                                                                                         |
| High     | CVE-2025-61729, CVE-2026-111943, CVE-2026-27145, CVE-2026-32280, CVE-2026-32281, CVE-2026-32283, CVE-2026-56862, CVE-2026-97031, CVE-2026-33818 | Attacker-influenced certificates, TLS updates, ECH or ASN.1 data can cause trust bypass, excess work, recursion or memory exhaustion during parse and validation.                                                    |
| High     | CVE-2025-61726, CVE-2026-25679, CVE-2026-56860, CVE-2026-33811, CVE-2026-39836                                                                  | Processing hostile query strings, IPv6 host literals, paths or DNS names can misparse input or exhaust resources. Dial/LookupPort NUL handling is Windows-specific.                                                  |
| High     | CVE-2026-33814, CVE-2026-56853, CVE-2026-78667, CVE-2026-78669                                                                                  | Malformed HTTP/2 frames, h2c traffic or HTTP Range headers can exhaust resources in a Go HTTP client/server.                                                                                                         |
| High     | CVE-2026-39820, CVE-2026-42499, CVE-2026-42504, CVE-2026-39821, CVE-2026-56858, CVE-2026-56859, CVE-2026-39822                                  | Mail and MIME parsing can cause DoS. IDNA label processing can alter authority checks, template inputs can cause XSS, deeply nested XML can cause DoS, and attacker-controlled symlinks can escape a Go rooted path. |

The scanner also reports Medium and lower findings with compatible pending Debian updates,
including util-linux, glibc, PAM and zlib in Bookworm, and glibc, OpenSSL and shadow in Trixie.
These are tracked with the corresponding official base refreshes. Changing a tag or constructing
a custom database image would alter the deployment contract of this issue. A refreshed official
tag does not update existing containers. Review the new digest, the deployment upgrade
procedure and the actual target image before any separate replacement.

## Audit evidence

The companion archive `weft-169-audit-evidence.zip` is available alongside the follow-up
review report. Its SHA-256 is
`e3b249371bfa3ca59a113666e5fccd9b07512ff8dcf6cc18aec5995ccec12955`.
It is kept outside the repository. `manifest.json` links every evidence file to the
original input path and SHA-256. The archive contains selected fields and checksums, without
image layers, environment variables, full build logs, or credentials.

- `npm/*.json` reproduces the baseline and candidate audit totals and dependency findings.
  `upstream/*.json` records the four advisories independently of those counts.
- `images/summary.tsv` reproduces the Trivy comparison. Filter the per-image `*-findings.tsv`
  by severity and advisory ID to see the package, installed version, fix and scanner status
  behind the disposition tables above. The registry and inspect records identify the exact
  images. The dpkg inventories, DB metadata and libz symbol checks support the OS version,
  packaging and applicability decisions.
- `licenses/` contains the original base/runtime license comparisons and the two WEFT license
  checksums. `probes/` contains the runtime transport result and the prior loopback
  transfer result from the original local review.

All npm scans, Docker archives, Trivy findings and license hashes are from the original
verification. The follow-up read the saved files and queried the four public upstream
advisories. It did not rebuild, rescan, or substitute any image.

## GitHub Actions

The full pins, official release metadata, `action.yml` inputs, Node 24 execution files and
declared post entrypoints were checked against the official repositories. The source lockfiles
identify bundled dependency versions. The compiled files were inspected to distinguish imported
modules and reached branches from packages that merely occur in a lockfile.

| Action                                                                                       | Disposition and full commit                                                        | Entry point and reason                                                                                                                                                                                                                                                                  |
| -------------------------------------------------------------------------------------------- | ---------------------------------------------------------------------------------- | --------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| [checkout v7.0.1](https://github.com/actions/checkout/releases/tag/v7.0.1)                   | Wiki now matches CI and image verify at `3d3c42e5aac5ba805825da76410c181273ba90b1` | `dist/index.js` for main and post. Updates HTTP client dependencies and escapes Git config values in cleanup. The Wiki still checks out main with `persist-credentials: false` and resolves authoritative main separately.                                                              |
| [setup-node v6.5.0](https://github.com/actions/setup-node/releases/tag/v6.5.0)               | Keep `249970729cb0ef3589644e2896645e5dc5ba9c38`                                    | `dist/setup/index.js`, success-only `dist/cache-save/index.js`. Empty cache input and `package-manager-cache: false` skip dependency caching. The post routine exits without saving.                                                                                                    |
| [upload-artifact v7.0.2](https://github.com/actions/upload-artifact/releases/tag/v7.0.2)     | Adopt `cf430e030ddbb5b0abf93d22962f4752f3646cd9`                                   | `dist/upload/index.js`, no post. Artifact SDK 6.3.1 and fast-xml-parser 5.4.1 replace SDK 5.0.1 and parser 5.3.3. The parser clears GHSA-m7jm-9gc2-mpf2, GHSA-jmr7-xgp7-cmfj and GHSA-37qj-frw5-hhjh. Retain a ZIP upload containing the known tar path, with explicit `archive: true`. |
| [download-artifact v8.0.2](https://github.com/actions/download-artifact/releases/tag/v8.0.2) | Adopt `9000827ccba6bdab643e8b6fd33ac0654aef8333`                                   | `dist/index.js`, no post. SDK 6.3.1 and parser 5.3.4 replace SDK 5.0.1 and parser 5.3.3. It clears GHSA-37qj-frw5-hhjh and can fail on an artifact-service SHA-256 mismatch, specified explicitly as `digest-mismatch: error`.                                                          |

The verify job remains read-only. On a qualified release it uploads one locally generated
`weft-image.tar` and passes the returned ID, its own tar SHA-256 and the inspected image ID.
The publisher remains scoped to `packages: write`, with no checkout or build. It supplies
only the same-run artifact ID, merge behavior and runner-temp directory to the downloader,
without external repository, run or token selectors. In the bundle the local-run list and
signed URL requests use Twirp JSON. The signed blob is requested with the Actions HTTP client
and the successful response is streamed to ZIP extraction, without the Azure XML
deserialization policy. If the artifact service supplies a digest, the downloader checks it
after extraction. The unconditional tar SHA-256, image ID and source/revision/version OCI checks
still gate registry authentication, followed by the explicit absence check that refuses to overwrite a version tag.

The Action's own
[GHSA-cxww-7g56-2vh6](https://github.com/actions/download-artifact/security/advisories/GHSA-cxww-7g56-2vh6)
arbitrary-write issue affects the 4.0–4.1.2 extractor. Both the old and new WEFT pins postdate
the 4.1.3 fix. ZIP extraction still runs in the publish job and before either integrity guard.

### Residual bundle findings

- **Artifact XML.** Download 5.3.4 still contains the vulnerable parser code for Critical
  [GHSA-m7jm-9gc2-mpf2](https://github.com/advisories/GHSA-m7jm-9gc2-mpf2) (entity substitution
  when a hostile DOCTYPE reaches the parser) and High
  [GHSA-jmr7-xgp7-cmfj](https://github.com/advisories/GHSA-jmr7-xgp7-cmfj) (entity expansion
  memory exhaustion). Upload 5.4.1 removes those ranges. Both versions are affected by High
  [GHSA-8gc5-j5rx-235r](https://github.com/advisories/GHSA-8gc5-j5rx-235r), requiring numeric
  entities in parsed XML and capable of DoS. The upload SDK builds the block list from its own
  IDs and may deserialize Azure XML service/error responses. The upload runs in the read-only
  job, to a service-provided signed URL. Download uses the raw stream path described above.
  Supplying XML as the artifact body does not reach the XML parser. The publish job has package
  write capability while the third-party action runs, so later tar verification would not protect
  against compromise during the action. Re-evaluate immediately if the signed-URL, response
  handling or job inputs change, or when either upstream release ships a patched parser.
- **Setup-node XML.** Parser 5.9.3 retains High
  [GHSA-8r6m-32jq-jx6q](https://github.com/advisories/GHSA-8r6m-32jq-jx6q), requiring repeated
  DOCTYPE input to exhaust memory. The Azure cache paths are disabled in these workflows.
  Re-evaluate after an upstream bundle update or before enabling caching.
- **Undici transport.** The Action lockfiles declare 6.27.0 for checkout/setup-node and
  6.23.0 for both artifact candidates. For 6.27.0 and 6.23.0, High GHSA-rfgv-xxqx-mfg5
  needs a WebSocket peer and causes a crash. High GHSA-xjj6-f33q-929c needs excessive
  content-encoding in a response decoded by the affected Undici API. High GHSA-2m5v-pch6-74hx
  requires custom Agent TLS options to be dropped. High GHSA-qrxm-fqhp-jwvm requires TLS 1.2
  renegotiation with a changed certificate. The 6.23.0 lockfiles additionally match High
  GHSA-f269-vfmq-vjvj, GHSA-vrm6-8vpv-qv8q, GHSA-v9p9-hfj2-hcw8 and GHSA-vxpw-j846-p89q
  for hostile WebSocket frame length, compression, parameter or fragmentation handling.
  Configured operations use Git or ordinary HTTP requests to fixed providers and the artifact
  download uses Node's HTTP stream path. None opens an Undici WebSocket, sets vulnerable custom
  TLS options or decodes a user-selected URL. Recheck the actual executing modules when upgrading
  the bundles, enabling a proxy/cache, or introducing caller-provided network addresses. The
  December Undici fixes also merit review whenever Action HTTP or proxy options change.
- **Pattern expansion.** The reviewed locks contain affected brace-expansion ranges
  (`5.0.7` checkout, `1.1.13` setup-node, `5.0.3` upload, `2.0.2` download at the package root).
  High GHSA-mh99-v99m-4gvg and GHSA-rgw5-rvv9-x895 require patterns that expand into
  unbounded arrays. High GHSA-3jxr-9vmj-r5cp requires repeated non-expanding groups
  (setup/upload/download). High GHSA-6j4f-fj2g-mc7p and GHSA-qhr7-859c-m2p7 require nested
  brace patterns capable of stack exhaustion. Download's minimatch 10.1.1 additionally matches
  High GHSA-3ppc-4f35-3m26, GHSA-7r86-cg39-jmmj and GHSA-23c5-xmqv-rm74, with DoS requiring
  a pathological wildcard, globstar or extglob pattern. Cache globs are off, the upload path
  is fixed and the downloader never enters pattern mode. Treat these as lockfile matches
  unless the corresponding code is bundled and reached. Recheck if inputs become configurable
  or upstream bundles change.

- **Other artifact dependencies.** Both artifact action locks contain `cross-spawn 7.0.6`
  (Critical GHSA-ghv9-86vm-4v8m and High GHSA-m6qr-m48x-3xhh and GHSA-w3gc-668g-rf8f)
  and `lodash 4.17.23` (High GHSA-r5fr-rjxr-66jc and Moderate GHSA-f23m-r3pf-42rh).
  The relevant triggers need Windows spawning, attacker-selected template imports, or an unsafe
  Lodash mutator path. Bundle review did not identify these calls in the Linux upload or
  download routes. The upload bundle's `fast-xml-builder 1.0.0` has High GHSA-5wm8-gmm8-39j9,
  which needs attacker-controlled attribute values to change generated XML. The SDK constructs
  the storage block list from internally generated IDs. The download bundle includes
  `@isaacs/brace-expansion 5.0.0` (High GHSA-7h2j-956f-4vf2), which needs untrusted patterns
  to exhaust resources. By-ID retrieval does not enter the pattern branch. Recheck if the
  artifact inputs, platform or bundle change.

Medium and Low matches include XML attribute scanning/validation, XML emission, stop-node
scanning, glob cancellation and ignore handling, minimatch escaping/expansion, and Undici retry,
cookie and body/response parsing. They were reviewed alongside their higher-severity paths.
There is no newer compatible official artifact release in the reviewed release listings.
Record these limitations and track patched upstream bundles. A fork, custom parser patch,
alternate artifact path or weakening of the same-run and integrity requirements is outside
this change.

## Original verification

The source, tools, image builds and checks used a disposable Linux/amd64 source copy and
a Docker 29.6.0 daemon isolated from the existing Docker environment by a separate socket,
storage, mount, PID and network namespaces. The database and deployment fixtures used dummy
settings. Repository `.env` files, private settings, live Discord and existing databases
were outside the test inputs.

| Check                                                                                                                                | Result                                                                                                                                                                                                                                                                                             |
| ------------------------------------------------------------------------------------------------------------------------------------ | -------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| pnpm 11.20.0 frozen install with an empty temporary store                                                                            | PASS                                                                                                                                                                                                                                                                                               |
| `pnpm why ws cross-spawn undici minimatch`, installed versions and lockfile review                                                   | PASS, one version of each, plus build/runtime graph inspection                                                                                                                                                                                                                                     |
| `pnpm audit --json`, `pnpm audit --prod --json`                                                                                      | Both exit 0 after remediation, comparison above                                                                                                                                                                                                                                                    |
| `pnpm format:check`, `pnpm lint`, `pnpm typecheck`, `pnpm build`, `pnpm db:check`, `pnpm wiki:check`                                 | PASS                                                                                                                                                                                                                                                                                               |
| `pnpm test`                                                                                                                          | PASS, 3,015 tests across 82 files                                                                                                                                                                                                                                                                  |
| `pnpm test:integration` with disposable `postgres:18`                                                                                | PASS, 709 tests across 41 files                                                                                                                                                                                                                                                                    |
| Baseline and candidate Linux/amd64 Docker build, `scripts/verify-image.sh`, installed transports, license hashes and linked packages | PASS                                                                                                                                                                                                                                                                                               |
| Trivy input-archive and remote-only OS and library scans                                                                             | Completed. Findings are recorded above.                                                                                                                                                                                                                                                            |
| `scripts/check-compose-release.sh`, Compose configuration and Bash syntax                                                            | PASS with dummy settings. Release tag/ancestry validation exercised against the unit fixture.                                                                                                                                                                                                      |
| ShellCheck 0.12.0 on deployment, release, image probe and Wiki scripts                                                               | PASS                                                                                                                                                                                                                                                                                               |
| `bash test/deployment/mock.sh`, `bash test/deployment/docker.sh weft-issue-169:candidate`                                            | PASS with disposable PostgreSQL, mock Discord and local registry fixtures                                                                                                                                                                                                                          |
| Action workflow contracts, loopback transfer and failures                                                                            | PASS. Both pinned artifact bundles transferred a byte-identical tar by ID. Missing ID and digest mismatch exited 1. The workflow's verification shell rejected a wrong tar SHA, image ID, source, revision, version or old tag before authentication. Registry refusal cases passed in unit tests. |
| `git diff --check`                                                                                                                   | PASS                                                                                                                                                                                                                                                                                               |

An earlier unit run hit Wiki fixture timeouts during concurrent image builds and exposed a missing
filesystem fixture in the expanded offline probe test. The fixture was corrected, including negative
cases for missing licenses and a dangling npm link. The complete retry used two Vitest workers
and unchanged timeouts. The final standalone `pnpm test` also passed at default parallelism.
The temporary daemon initially lacked iptables and a private OCI runtime
directory, causing startup and Docker exec/health failures. Both were repaired in the isolated
environment and the failed integration and deployment checks were rerun. The first ShellCheck
0.9.0 run reported SC2015 on the unchanged deploy script. ShellCheck 0.12.0 passed without an
exclusion. An earlier Trivy invocation was declined by automatic approval review because default
image lookup could use an existing daemon. Subsequent scans specified remote-only or archive
input and used a nonexistent Docker socket.

## Local follow-up verification

The two workflow contract suites passed all 91 tests, covering missing or malformed artifact IDs,
stale verification attempts and parity between the production and temporary transfer workflows.
Actionlint 1.7.12 with ShellCheck 0.12.0, format, lint, typecheck, Wiki validation and
`git diff --check` passed. Local shell fixtures also rejected a missing setup marker, a wrong
commit or tar digest before image loading, and a wrong license label before mock tagging.

## GitHub-hosted verification

At [PR #170](https://github.com/cludewn/WEFT/pull/170) head
`3a0019c4ea1dcd5b22f650ad56a0ee338ccbc2b1`, CI / Verify, CI / Integration and Container image /
verify passed. CodeRabbit reported zero findings and rated merge risk Minimal.

Both Artifact transfer jobs, `verify` and `transfer`, passed on
[run 49000959989](https://github.com/cludewn/WEFT/actions/runs/49000959989), attempt 1. The logs
confirmed same-run transfer by ID and matching tar SHA-256, image ID, source commit and OCI labels.
A nonexistent ID was rejected as missing, a malformed ID was rejected before download, and the
tar checksum check rejected an incorrect SHA-256.

## Release verification still required

Before an authorized release, configure and verify the `ghcr-release` GitHub Environment's
protection rules. The hosted PR checks cover image verification and artifact transfer. Review
the linked PostgreSQL XML findings if any deployment exposes SQL/XML to users or other untrusted
clients, and the Action bundle findings if the publisher receives broader inputs or permissions.

The Release event builds its own artifact. Use the
[pre-publication security review procedure](image-publishing.md#review-the-release-artifact-before-approval)
to confirm the run, attempt, artifact ID, tar SHA-256, image ID, OCI labels and source commit.
Scan that verified tar with a current scanner database and document the resulting assessment
before approving the waiting publish job. A new attempt or rebuild requires a fresh review.
Once an authorized publication exists, pull the immutable GHCR digest and compare the config and
labels against the approved release evidence. The historical image in this record has a local
export identity and cannot substantiate a later approval.

## Additional release-readiness assessment (Issue #172)

Assessed on 2026-12-15 against base commit `0d3ccfc87982eef2af67ad8d10961ad37d98d725`
and the Issue #172 working-tree changes described below.

### Build-time pnpm

WEFT selected pnpm 11.29.1 to replace 11.20.0. The [pnpm registry](https://registry.npmjs.org/-/package/pnpm/dist-tags)
listed 11.29.1 as the stable 11.x release at assessment time. Its [package metadata](https://registry.npmjs.org/pnpm/11.29.1)
requires Node.js 22.13 or newer, which includes WEFT's Node.js 24. CI and the Docker build use
[Corepack](https://github.com/nodejs/corepack) to run the npm-distributed pnpm on Node.js 24.
The production image runs the built application and omits package managers.

The [upstream advisories](https://github.com/pnpm/pnpm/security/advisories) and
[GitHub's npm advisory entries for pnpm](https://github.com/advisories?query=ecosystem%3Anpm+affects%3Apnpm)
establish the build-time exposure:

| Upstream advisory                                                                                         | Affected 11.x versions | First 11.x fix | Applicability to WEFT                                                                                                                                                                                                                                                                   |
| --------------------------------------------------------------------------------------------------------- | ---------------------- | -------------- | --------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| [GHSA-vhr2-359g-qgjm](https://github.com/pnpm/pnpm/security/advisories/GHSA-vhr2-359g-qgjm)               | `>=11.5.3 <11.28.5`    | 11.28.5        | A tampered lockfile can bypass registry tarball URL verification and run a dependency script during install. WEFT permits esbuild build scripts and installs in CI and Docker. The evaluated lockfile uses registry packages with integrity hashes and has no `variations` resolutions. |
| [GHSA-8phr-vrxr-cgqc](https://github.com/pnpm/pnpm/security/advisories/GHSA-8phr-vrxr-cgqc)               | `<11.28.1`             | 11.28.1        | Installing a malicious compressed package archive can exhaust memory on a developer machine or builder. The prerequisite is fetching and unpacking such an archive.                                                                                                                     |
| [GHSA-xwqh-w7q3-hm98](https://github.com/pnpm/pnpm/security/advisories/GHSA-xwqh-w7q3-hm98)               | `>=11.0.9 <11.28.5`    | 11.28.5        | A malicious Git dependency can cause files from outside its clone to be imported during installation. WEFT's evaluated dependency graph contains no Git dependencies.                                                                                                                   |
| [GHSA-w8f5-6m3h-r453](https://github.com/pnpm/pnpm/security/advisories/GHSA-w8f5-6m3h-r453) (`@pnpm/exe`) | `>=11.0.0 <11.28.8`    | 11.28.8        | The affected standalone binary embeds a Node.js version that still trusts compromised TLS intermediates. WEFT uses Corepack with the host's Node.js 24 runtime.                                                                                                                         |

The earlier install and config findings [GHSA-c59q-g84q-2gj5](https://github.com/pnpm/pnpm/security/advisories/GHSA-c59q-g84q-2gj5),
[GHSA-vq4v-j7r6-jq4m](https://github.com/pnpm/pnpm/security/advisories/GHSA-vq4v-j7r6-jq4m), and
[GHSA-vx52-2968-3vc6](https://github.com/pnpm/pnpm/security/advisories/GHSA-vx52-2968-3vc6)
were already fixed by 11.11.0. The upstream v12 advisory ranges were outside WEFT's major version.

[11.28.5](https://github.com/pnpm/pnpm/releases/tag/v11.28.5) verifies the tarball URLs inside
variation resolutions. [11.28.7](https://github.com/pnpm/pnpm/releases/tag/v11.28.7) rejects registry
metadata naming a different package, which could let it bypass the requested package's build rules.
[11.28.9](https://github.com/pnpm/pnpm/releases/tag/v11.28.9) fixes a registry-response denial of
service in its bundled Undici. [11.28.13](https://github.com/pnpm/pnpm/releases/tag/v11.28.13)
rechecks lockfile policies when the registry changes.

WEFT retains the [pnpm 11 defaults](https://pnpm.io/blog/releases/11.0#security--build-defaults),
including a one-day `minimumReleaseAge` and `blockExoticSubdeps` enabled. [11.29.0](https://github.com/pnpm/pnpm/releases/tag/v11.29.0)
extends `blockExoticSubdeps` enforcement to frozen lockfile entries and restricts registry credential
forwarding and global commands' use of repository config. [11.29.1](https://github.com/pnpm/pnpm/releases/tag/v11.29.1)
adds dependency security updates, hardened tar parsing and `node_modules` symlink handling, and
build script ordering that waits for dependency builds. The v9.0 lockfile passed supply-chain
verification and frozen installation without a format change. The esbuild build allowlist and
override remain in place. `pnpm audit` evaluates the project dependency graph and cannot establish
whether pnpm's own advisories are fixed.

### Docker Engine and artifact visibility

For the default Compose bridge network, the PostgreSQL port mapping binds to `127.0.0.1` on the
host. [Docker's port publishing guidance](https://docs.docker.com/engine/network/port-publishing/#publishing-ports)
documents that on Engine versions older than 28.0.0 another host on the same L2 network may reach
a port published to localhost. Separately, [GHSA-x4rx-4gw3-53p4](https://github.com/moby/moby/security/advisories/GHSA-x4rx-4gw3-53p4)
affects 28.2.0 through 28.3.2 when `firewalld` reloads. A remote host with a route to the Docker
bridge may then reach a loopback-published port. Engine 28.3.3 includes the fix for this advisory.
The standard installation uses Engine 28.3.3 or newer with the security fixes applicable to the
environment, Compose 2.24.4 or newer and Bash 4.4 or newer. Operators below the Engine minimum must
provide separate network isolation and [verify it with a temporary listener](wiki/Installation-and-Setup.md#verify-network-isolation)
under equivalent network and firewall conditions, including relevant firewall reloads. The port
binding and deployment script are unchanged.

The `verify` job uploads the release image archive after the image checks pass and the archive is
prepared. The artifact can remain available during its one-day retention period if a later step
fails and the publisher never starts. [GitHub's artifact access rules](https://docs.github.com/en/actions/how-tos/manage-workflow-runs/download-workflow-artifacts)
allow signed-in users with repository read access to download a retained artifact from the public
repository. The [Environment protection rules](https://docs.github.com/en/actions/how-tos/deploy/configure-and-manage-deployments/manage-environments)
gate the job that pushes to GHCR. That approval provides no confidentiality for the uploaded archive.
Before publishing the GitHub Release, review Docker's copy sources and build inputs, including the
context and ignore rules, for any path that could put credentials or sensitive material in the
image layers or archive. The same-run artifact and digest checks and registry tag protections remain
in the published workflow.

### Local verification

Node.js 24.24.0 and Corepack 0.37.0 selected pnpm 11.29.1 from `package.json`. A CI-mode
`corepack pnpm install --frozen-lockfile` passed with an empty temporary store. The manifest
comparison against the base found only the `packageManager` change. The dependency declarations,
override, and resolved dependency graph are identical. The lockfile compared byte-for-byte with
the base and its checksum stayed identical after installation.

`pnpm format:check`, `pnpm lint`, `pnpm typecheck`, `pnpm test`, `pnpm build`, `pnpm db:check` and
`pnpm wiki:check` passed. The unit run passed 3,032 tests across 82 files. `bash -n deploy.sh`,
`bash scripts/check-compose-release.sh`, `bash test/deployment/mock.sh`, and `git diff --check`
also passed.

`pnpm test:integration` passed 709 tests across 41 files against disposable PostgreSQL 18.7.
On a disposable Docker Engine 28.5.2 with Compose 2.40.3, the `runtime` and `build` targets built
successfully and the build stage reported pnpm 11.29.1 through Corepack. `bash scripts/verify-image.sh`
passed with networking disabled. It verified the license files and checked the application,
migration, and command registration entrypoints. The runtime ran as UID 1000 in the offline
inspection. `bash test/deployment/docker.sh weft-172:runtime` passed the existing Compose and
deployment tests with disposable PostgreSQL, a local registry, and Discord fixtures. Those tests
included the synthetic v0.9.0 fixture.

The offline comparison of the rebuilt base and candidate images found the same seven direct
production dependencies, the same versions for all 70 package instances retained in the
candidate, and identical hashes for 66 package license files and six top-level and base-image
license files. The candidate's `pnpm prune --prod` omitted only `@types/pg@8.20.4` and its bundled
license. It is a development dependency and an optional type peer of Drizzle ORM. The build
still installs it from the unchanged lockfile. An offline import check passed for all direct
production dependencies, Drizzle ORM's PostgreSQL integration, and its migrator. The build
stage's `pnpm list --prod --depth Infinity --json` and `pnpm licenses list --prod --json` also ran
successfully offline.

Initial setup attempts failed because pnpm 11.29.1, invoked explicitly through Corepack, refused
to run in the baseline checkout pinned to 11.20.0. The temporary daemon also lacked an iptables
extension path, and the namespace commands started outside the source directory. The normal version
check and all affected validation commands passed after correcting the pin and test environment.

### Remaining release verification

Review the exact Release artifact and scan it with a current vulnerability database before
approving GHCR publication. Repeat the review for any rebuilt artifact. Verify the actual published
digest and the real legacy migration during the authorized release process. These local checks use
test data and Discord fixtures. They do not change the hosted Environment or exercise publication.
GitHub-hosted CI against the Issue #172 changes requires a repository ref containing them and remains
pending.
