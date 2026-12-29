# Changelog

All notable changes to this repository are documented here. Format loosely follows
[Keep a Changelog](https://keepachangelog.com/en/1.1.0/). See
[`docs/adr/0004-versioning-strategy.md`](docs/adr/0004-versioning-strategy.md) for the
versioning and tagging policy.

## [Unreleased]

Nothing yet.

## [v1.1.0] — 2026-12-29

Security hardening of the three legacy reusable workflows, supply-chain pinning, and the tooling
script added since `v1.0.0`. Seven commits; no input, secret or output of any workflow changed.

**Correction to this file's history:** the section below was headed "[Unreleased] — platform
maturity (iteration 2)" and said "Still pre-`v1.0.0`". That was wrong on both counts: `v1.0.0` was
tagged on 2026-08-02 at `b4f4a7d`, and everything iteration 2 added — `ci-cd.yml`, the plugin
system, the lifecycle hooks, `release.yml`, the release manifest — is inside that tag. Verified by
reading the files out of `v1.0.0^{tree}`. The entries are kept verbatim below under the release
that actually shipped them, rather than rewritten.

### Security
- The three legacy reusable workflows interpolated caller inputs straight into `run:` blocks, which
  is a textual substitution performed before any shell parses the script — so a quoted heredoc did
  not contain it. `docker-deploy-ssh.yml` now validates nine string inputs against strict character
  classes before first use; `github-release.yml` validates the version and routes the tag through
  `env:`. Proven against payloads that previously executed with the job exiting 0:
  `api_tag: v1'; echo "$GHCR_AUTH_TOKEN" > leak; echo '` wrote the token to a file on the deploy
  server; a newline plus `ENDSSH` closed the heredoc and ran on the deploy runner with the
  ssh-agent loaded; `release_version: 1.0.0$(id)` ran in a job holding `contents: write`. All four
  consumer configurations pass unchanged. Behaviour change: `deploy_path` with a trailing slash and
  `api_image` with a registry port are now refused; no consumer uses either.
  **The gate is the only protection, and these workflows were not rewritten**: 20 `${{ inputs.* }}`
  interpolations remain inside `docker-deploy-ssh.yml`'s `run:` blocks, the remote heredoc included,
  and `${{ inputs.prerelease }}` still reaches a `github-script`. Inputs outside the nine — the two
  health-check numbers and the booleans — are not gated. `swagger-pages.yml` is not covered at all:
  issue #14.
- `github-release.yml` checked tag existence with `git rev-parse`, which resolves a
  git-describe-shaped value (`v1.2.3-5-g<sha>`) as a revision even in a repository with no tags, so
  a release could be skipped in silence. It now uses `git show-ref --verify`.
- Every third-party action is pinned to a commit SHA and every container image a workflow declares
  to a `@sha256:` digest, `actions/*` and `docker/*` included. This **amends constitution principle
  XIII** (1.1.0 → 2.0.0), which exempted those two namespaces. Of the seven references the principle
  already covered, all seven carried a SHA but four carried a comment naming a major rather than the
  version of that commit (`# v1` on v1.16.0 ×3, `# v4` on v4.1.2), which the principle already
  required; those are corrected too. `tests/bats/pinned-actions.bats` enforces the rule, within the
  limits stated in that file.
- `dependabot.yml` now lists `/.github/actions/*` alongside `/`. With `directory: "/"` Dependabot
  reaches `.github/workflows` and a root `action.yml` only, so the SHA pins inside the composite
  actions had never received an update PR — zero Dependabot commits had touched them. It still
  cannot reach the `docker://` digest or the `services:` image; those are manual.

### Added
- `scripts/sync-secrets.sh`: propagates shared secrets across the consumer repositories, with
  `--dry-run` that invokes no `gh`. `scripts/sync-secrets.repos` is gitignored on purpose — the
  real target list is a local artefact, so adding a project needs no commit here.

### Changed
- `dependabot.yml` lists `/.github/actions/*` alongside `/`.

## [v1.0.0] — 2026-08-02 — platform maturity (iteration 2)

See `specs/002-platform-maturity/` for the full critical analysis (done before any code changed,
per explicit instruction) and spec/plan/tasks/analysis trail.

### Added
- `ci-cd.yml`: the new recommended entry point — a build matrix over the config's `images` list
  (adding an image is now a config-only change) with artifact-based fan-in, feeding
  `deploy-stack.yml`. `docker-build.yml`/`deploy-stack.yml` remain independently callable.
- Plugin system (`.github/plugins/`, `docs/plugins.md`): `postgres`, `redis`, `prisma`, `nestjs`,
  `nextjs`, `vite`. Resolved by the Node config loader via dynamic `import()` — no reusable
  workflow or composite action changes when a new plugin is added.
- 12 lifecycle hooks (`pre_build` .. `post_cleanup`, `docs/hooks.md`), each resolvable as an
  inline command, a script path, or a plugin default.
- Release manifest (`release-manifest.json`, `docs/release-manifest.md`): git provenance,
  per-image ref/digest/size, Compose/env checksums, backup reference, per-phase timings, health
  results, and a literal `rollbackCommand`. The deploy summary now renders from it instead of
  computing its own values.
- `release.yml` automatically moves the floating `vMAJOR` tag after each non-prerelease release,
  with an ancestry check to avoid regressing it from an out-of-order hotfix, and a
  `update_major_tag` opt-out input.
- Expanded semantic validation: Dockerfile/context/Compose-file existence, cross-referencing
  every service name against the Compose file's own `services:` map, duplicate env-file
  destinations, unknown plugin/hook names.
- Constitution v1.1.0: Principle XVI (extensibility lives in data/scripts, never dynamic
  `uses:`) and Principle XVII (every deploy produces a release manifest).

### Changed (non-breaking — see Assumptions in `specs/002-platform-maturity/spec.md`)
- `run-database-command` renamed `run-remote-command` (now the executor for all remote hooks,
  not just migration/reset/seed); its `service` input is now optional (host-level execution when
  empty). Zero released consumers of the old name existed.
- `deploy-compose` gains a `cleanup` stage (previously image pruning was embedded in `recreate`).
- `deployment-summary`'s input contract changed to take the manifest JSON instead of individual
  fields — internal-only, no external caller.
- `docker-build.yml` gains `artifact_id`, `pre_build_command`, `post_build_command` inputs (all
  optional, default off) for matrix/hook support — standalone callers unaffected.

## [v1.0.0] — 2026-08-02 — reusable CI/CD platform rewrite (iteration 1)

### Added
- `deploy-stack.yml`, `release.yml`, `validate-caller.yml`, `ci.yml` reusable workflows.
- Composite actions: `resolve-project`, `load-config`, `setup-network`, `setup-ssh`,
  `prepare-deploy-files`, `upload-deploy-files`, `deploy-compose`, `backup-postgres`,
  `run-database-command`, `health-check`, `deployment-summary`.
- Declarative deploy config format (`.github/deploy/<environment>.yml`) with JSON Schema
  (`.github/schema/deploy-config.schema.json`) and a dependency-free validator
  (`.github/scripts/validate-config.mjs`).
- Full test suite: `node --test` unit tests for the config validator, `bats` specs for the
  shared image-tag logic, the push-triggered reset guard, and secret-exposure/no-project-literal
  regression checks.
- `Makefile`, `scripts/bootstrap.sh`, `.yamllint.yml`, `.github/dependabot.yml`.
- Full documentation set under `docs/`, six ADRs, and the Spec Kit process artifacts under
  `specs/001-reusable-ci-platform/`.

### Changed (non-breaking)
- `docker-build.yml`: added optional `version_file` input (default `./package.json`, preserving
  the exact previous behavior), `build_args`, and `default_branch` inputs. A missing
  `version_file` now skips version-tag extraction instead of failing the build, which is what
  unblocks monorepo images (e.g. `backend/package.json`, `web/package.json`) without breaking
  any existing caller that has a root `package.json`.

### Unchanged (explicitly)
- `docker-deploy-ssh.yml`, `github-release.yml`, `swagger-pages.yml` keep their exact existing
  contract and behavior — `CoGuide_PPS_BackEnd`, `CoGuide_PPS_FrontEnd`, and `Conecta_SLA` are
  pinned to them at `v1.5`/`v1.7`/`v1.8` (discovered via `gh search code`, not assumed; see
  `specs/001-reusable-ci-platform/analysis-report.md` Finding 2).

## Prior history (pre-rewrite)

See `git log` for `v1` through `v1.8` — org-wide reusable workflows for build, SSH+Compose
deploy, GitHub Releases, and Swagger-to-Pages publishing.
