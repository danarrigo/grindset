#!/usr/bin/env bash
# Decides whether this run publishes a release: a push to main whose
# pubspec.yaml version has no release on grindset-releases yet.
set -euo pipefail

repository="${RELEASES_REPOSITORY:-danarrigo/grindset-releases}"
mapfile -t version_lines < <(tr -d '\r' < pubspec.yaml | grep '^version:' || true)
if [ "${#version_lines[@]}" -ne 1 ] || [[ ! "${version_lines[0]}" =~ ^version:\ *([0-9]+\.[0-9]+\.[0-9]+)(\+[0-9]+)?$ ]]; then
  echo '::error::Could not read a valid version from pubspec.yaml.'
  exit 1
fi
version="${BASH_REMATCH[1]}"

release=false
if [ "${GITHUB_EVENT_NAME:-}" = push ] && [ "${GITHUB_REF:-}" = refs/heads/main ]; then
  if output=$(gh api "repos/$repository/releases/tags/v$version" 2>&1); then
    echo "v$version is already released."
  elif printf '%s' "$output" | grep -q 'HTTP 404'; then
    release=true
  else
    echo "$output"
    exit 1
  fi
fi

if [ "$release" = true ]; then
  failed=false
  if [ ! -f "docs/releases/v$version.md" ]; then
    echo "::error::docs/releases/v$version.md is missing."
    failed=true
  fi
  if [ "$(jq -r .version site/latest.json)" != "$version" ]; then
    echo "::error::site/latest.json must name version $version."
    failed=true
  fi
  if [ "$(jq -r .version extension/manifest.json)" != "$version" ]; then
    echo "::error::extension/manifest.json must name version $version."
    failed=true
  fi
  if [ "$failed" = true ]; then
    exit 1
  fi
  echo "Releasing v$version."
fi

echo "version=$version" >> "${GITHUB_OUTPUT:-/dev/null}"
echo "release=$release" >> "${GITHUB_OUTPUT:-/dev/null}"
