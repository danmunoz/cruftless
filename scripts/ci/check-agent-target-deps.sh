#!/usr/bin/env bash
# Fails when an agent CLI target reaches CruftlessCore or CruftlessFixtures, directly or through another target.

set -euo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd -P)"
PACKAGE_PATH="${1:-$REPO_ROOT/CruftlessCore}"
CHECKED_TARGETS=(
  CruftlessAgentProtocol
  CruftlessAgentClient
  CruftlessAgentServer
  CruftlessAgentTests
  CruftlessAgentServerTests
)
FORBIDDEN='["CruftlessCore","CruftlessFixtures"]'

manifest="$(swift package dump-package --package-path "$PACKAGE_PATH")"
failed=0

for target in "${CHECKED_TARGETS[@]}"; do
  if ! jq -e --arg name "$target" 'any(.targets[]; .name == $name)' <<<"$manifest" >/dev/null; then
    echo "error: target $target is missing from $PACKAGE_PATH/Package.swift" >&2
    failed=1
    continue
  fi
  # Every target, product or by-name dependency names its target first; follow them through the package.
  reached="$(jq -r --arg name "$target" '
    def deps($n): [.targets[] | select(.name == $n) | .dependencies[] | (.byName // .target // .product)[0]];
    . as $manifest
    | [$name]
    | until(
        . as $seen | ([$seen[] as $n | $manifest | deps($n)[]] | unique - $seen) | length == 0;
        . as $seen | ($seen + [$seen[] as $n | $manifest | deps($n)[]]) | unique
      )
    | map(select(. != $name))
    | join(" ")
  ' <<<"$manifest")"
  offending="$(jq -rn --arg reached "$reached" --argjson forbidden "$FORBIDDEN" \
    '($reached | split(" ")) as $r | [$forbidden[] | select(. as $f | $r | index($f))] | join(" ")')"
  if [[ -n "$offending" ]]; then
    echo "error: $target depends on $offending (reaches: $reached)" >&2
    failed=1
  else
    echo "ok: $target reaches ${reached:-nothing}"
  fi
done

exit "$failed"
