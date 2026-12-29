#!/usr/bin/env bats
# Enforces constitution principle XIII: every `uses:` reference to a third-party action is pinned
# to a commit SHA with a version comment, and every container image declared in a workflow carries
# a digest. A mutable tag (@v4, :latest) means the code that runs in CI — and in the four consumer
# repositories that call these reusable workflows — can change without a commit here.
#
# Written together with the pins it guards. Before them, 31 of 38 `uses:` references ran from a
# floating major tag; all 31 were in `actions/*` or `docker/*`, which principle XIII exempted until
# this change amended it (constitution 2.0.0). The seven references the principle already covered
# all carried a SHA, so the pinning half was being followed; the comment half was not — four named a
# major (`# v1` on a v1.16.0 commit, `# v4` on a v4.1.2 one) where XIII already asked for the
# version. So this suite enforces a rule the repository widened, and a part of it that was quietly
# slipping.
#
# shortcut: the two `uses:` cases read lines, so they see only the form this repository writes — a
# plain unquoted scalar, one per line. Measured 2026-12-29 against actionlint 1.7.7 and yamllint
# 1.38.0: a quoted value, a flow mapping (`- {uses: x@v7}`) and `docker run alpine:latest` inside a
# `run:` block pass all three checks unseen, while `uses :` with a space before the colon is caught
# by yamllint, which the CI runs as its own job. Upgrade when a real commit here introduces one of
# the three that nothing catches. The container-image case does not share this limit: it reads the
# parsed document, so quoting and flow style cannot hide anything from it — but it reads workflow
# files only, so `uses: docker://alpine:latest` inside a composite action, and any `docker run` in a
# `run:` block, are outside what this file checks at all.

setup() {
  REPO_ROOT="$(cd "$(dirname "$BATS_TEST_FILENAME")/../.." && pwd)"
}

# Every `uses:` that names a repository (owner/name), i.e. excluding ./local and docker://.
third_party_uses() {
  grep -rhoE '^[[:space:]]*(- )?uses:[[:space:]]*[A-Za-z0-9_.-]+/[A-Za-z0-9_./-]+@[^[:space:]]+' \
    "$REPO_ROOT/.github/workflows" "$REPO_ROOT/.github/actions" \
    | sed -E 's/^[[:space:]]*(- )?uses:[[:space:]]*//'
}

@test "the scan finds refs at all (guard: an empty result would pass every case below)" {
  run third_party_uses
  [ "$status" -eq 0 ]
  [ "${#lines[@]}" -ge 10 ]
}

@test "every third-party action is pinned by a 40-character commit SHA" {
  local bad=()
  while read -r ref; do
    [[ "$ref" =~ @[0-9a-f]{40}$ ]] || bad+=("$ref")
  done < <(third_party_uses)
  if [ "${#bad[@]}" -gt 0 ]; then
    printf 'not pinned by SHA: %s\n' "${bad[@]}" >&2
  fi
  [ "${#bad[@]}" -eq 0 ]
}

@test "every SHA-pinned action carries a version comment shaped like a release tag" {
  # `uses: owner/repo@<sha>` with no `# vX.Y.Z` is unreviewable: nobody can tell what was pinned.
  # The shape is required too: this repository carried `# v1` on a commit that is v1.16.0 while the
  # floating `v1` had moved on to v1.17.1. A major-shaped comment tracks wherever that tag now
  # points, so it stops describing the commit it sits on the first time upstream ships a release.
  # Correctness of the version cannot be checked offline; `gh api` at pin time is what proves it.
  local bad=() line
  while IFS= read -r line; do
    [[ "$line" =~ \#[[:space:]]*v[0-9]+\.[0-9]+\.[0-9]+([.+-][A-Za-z0-9.+-]+)?[[:space:]]*$ ]] || bad+=("$line")
  done < <(grep -rhE '^[[:space:]]*(- )?uses:[[:space:]]*[A-Za-z0-9_.-]+/[A-Za-z0-9_./-]+@[0-9a-f]{40}' \
    "$REPO_ROOT/.github/workflows" "$REPO_ROOT/.github/actions")
  if [ "${#bad[@]}" -gt 0 ]; then
    printf 'SHA without a vX.Y.Z comment: %s\n' "${bad[@]}" >&2
  fi
  [ "${#bad[@]}" -eq 0 ]
  # Guard: an empty read passes the loop for free. grep's own exit code is not usable here — it
  # returns 2 when any file is unreadable even though matches were found.
  [ "$(grep -rhcE '^[[:space:]]*(- )?uses:[[:space:]]*[A-Za-z0-9_.-]+/[A-Za-z0-9_./-]+@[0-9a-f]{40}' \
    "$REPO_ROOT/.github/workflows" "$REPO_ROOT/.github/actions" | paste -sd+ | bc)" -ge 10 ]
}

@test "no container image runs from a floating tag" {
  # Reads the structure with yq, not a regex over the text: `image:` is also a job output name and
  # a matrix key in this repository, and a grep for it reports both as container images.
  command -v yq >/dev/null 2>&1 || skip "yq required"
  local found=0 bad=() img u f
  for f in "$REPO_ROOT"/.github/workflows/*.yml "$REPO_ROOT"/.github/workflows/*.yaml; do
    [ -e "$f" ] || continue
    while read -r img; do
      { [ -z "$img" ] || [ "$img" = "null" ]; } && continue
      # An expression is skipped: its value is not in the file. That is a real gap — a tag can be
      # built at run time (`redis:${{ github.run_id }}`) — and closing it needs the expression's
      # own source checked, which is not something this file can see.
      case "$img" in *'${{'*) continue;; esac
      found=$((found + 1))
      [[ "$img" =~ @sha256:[0-9a-f]{64}$ ]] || bad+=("$f: $img")
    done < <(yq eval '[.jobs[].services[].image, .jobs[].container.image, .jobs[].container] | .[] | select(. != null) | select(type == "!!str")' "$f" 2>/dev/null)
    while read -r u; do
      [ -z "$u" ] && continue
      found=$((found + 1))
      [[ "$u" =~ @sha256:[0-9a-f]{64}$ ]] || bad+=("$f: $u")
    done < <(yq eval '.. | select(has("uses")) | .uses | select(. == "docker://*")' "$f" 2>/dev/null)
  done
  if [ "${#bad[@]}" -gt 0 ]; then
    printf 'image without a 64-hex digest: %s\n' "${bad[@]}" >&2
  fi
  [ "${#bad[@]}" -eq 0 ]
  # Guard: this repo has at least the actionlint action image and the mongo service. A zero here
  # means the yq paths stopped matching, and an empty set passes the assertion above for free.
  # A file yq cannot parse is silent here, by the 2>/dev/null above; measured 2026-12-29, yamllint
  # exits 1 on the same file, and the CI runs it as its own job, so that case is not unguarded.
  [ "$found" -ge 2 ]
}
