#!/usr/bin/env bash
set -euo pipefail

git fetch origin --tags --quiet || true

if [[ "${GITHUB_REF_TYPE:-}" == "tag" && -n "${GITHUB_REF_NAME:-}" ]]; then
  tag="${GITHUB_REF_NAME}"
  title="Remux ${tag} - iOS 17.0+"
  build_label="${tag}"
  marketing_version="${tag#v}"
  marketing_version="${marketing_version%%-*}"
else
  latest_build="$(git tag -l 'v0.1.0-build.*' \
    | sed 's/^v0\.1\.0-build\.//' \
    | grep -E '^[0-9]+$' \
    | sort -n \
    | tail -n 1 || true)"
  next_build="$(( ${latest_build:-0} + 1 ))"
  tag="v0.1.0-build.${next_build}"
  title="Remux v0.1.0 (Build ${next_build}) - iOS 17.0+"
  build_label="#${next_build}"
  marketing_version="0.1.0"
fi

if [[ "${1:-}" == "--exports" ]]; then
  printf 'RELEASE_TAG=%q\n' "${tag}"
  printf 'RELEASE_TITLE=%q\n' "${title}"
  printf 'RELEASE_BUILD_LABEL=%q\n' "${build_label}"
  printf 'RELEASE_MARKETING_VERSION=%q\n' "${marketing_version}"
else
  printf '%s\n' "${tag}"
fi
