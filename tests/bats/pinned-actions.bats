#!/usr/bin/env bats
# Every third-party action must be pinned by commit SHA, and every container image by digest.
# A mutable tag (@v4, :latest) means the code that runs in CI — and in four consumer repositories
# that call these reusable workflows — can change without a commit here.
#
# Written with the pins, not after: before this suite existed, 31 of 35 refs were on floating
# major tags while three third-party actions were already SHA-pinned, so the repository's own
# convention was being applied inconsistently and nothing noticed.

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

@test "every SHA-pinned action carries a version comment, so the pin stays readable" {
  # `uses: owner/repo@<sha>` with no `# vX.Y.Z` is unreviewable: nobody can tell what was pinned.
  run grep -rhnE '^[[:space:]]*(- )?uses:[[:space:]]*[A-Za-z0-9_.-]+/[A-Za-z0-9_./-]+@[0-9a-f]{40}[[:space:]]*$' \
    "$REPO_ROOT/.github/workflows" "$REPO_ROOT/.github/actions"
  [ "$status" -ne 0 ]
}

@test "no container image runs from a floating tag" {
  # Reads the structure with yq, not a regex over the text: `image:` is also a job output name and
  # a matrix key in this repository, and a grep for it reports both as container images.
  command -v yq >/dev/null 2>&1 || skip "yq required"
  local found=0 bad=()
  for f in "$REPO_ROOT"/.github/workflows/*.yml; do
    while read -r img; do
      [ -z "$img" ] || [ "$img" = "null" ] && continue
      case "$img" in *'${{'*) continue;; esac   # resolved at run time; nothing to check here
      found=$((found + 1))
      [[ "$img" == *"@sha256:"* ]] || bad+=("$f: $img")
    done < <(yq eval '[.jobs[].services[].image, .jobs[].container.image, .jobs[].container] | .[] | select(. != null) | select(type == "!!str")' "$f" 2>/dev/null)
    while read -r u; do
      [ -z "$u" ] && continue
      found=$((found + 1))
      [[ "$u" == *"@sha256:"* ]] || bad+=("$f: $u")
    done < <(yq eval '.. | select(has("uses")) | .uses | select(. == "docker://*")' "$f" 2>/dev/null)
  done
  if [ "${#bad[@]}" -gt 0 ]; then
    printf 'image without a digest: %s\n' "${bad[@]}" >&2
  fi
  [ "${#bad[@]}" -eq 0 ]
  # Guard: this repo has at least the actionlint action image and the mongo service. A zero here
  # means the yq paths stopped matching, and an empty set passes the assertion above for free.
  [ "$found" -ge 2 ]
}
