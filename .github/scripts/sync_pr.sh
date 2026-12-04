#!/usr/bin/env bash
set -euo pipefail

SYNC_BRANCH="sync/upstream-pending"
PR_TITLE="[Auto-Sync] 上游更新需要合并或兼容处理"
cmd="${1:-}"

find_open_pr_json() {
  gh pr list \
    --repo "${GITHUB_REPOSITORY}" \
    --state open \
    --head "${SYNC_BRANCH}" \
    --limit 5 \
    --json number,title,body,url \
    | jq -c 'first // empty'
}

upsert_pr() {
  local body_file="$1"
  local pr_json
  pr_json="$(find_open_pr_json)"
  if [[ -z "${pr_json}" ]]; then
    if ! gh pr create \
      --repo "${GITHUB_REPOSITORY}" \
      --base main \
      --head "${SYNC_BRANCH}" \
      --title "${PR_TITLE}" \
      --body-file "${body_file}"; then
      echo "::notice::Could not auto-create PR for ${SYNC_BRANCH} (enable 'Allow GitHub Actions to create and approve pull requests' in repository Settings -> Actions -> General). Compare & open manually: https://github.com/${GITHUB_REPOSITORY}/compare/main...${SYNC_BRANCH}"
    fi
  else
    local pr_number
    pr_number="$(printf '%s' "${pr_json}" | jq -r '.number')"
    gh pr edit "${pr_number}" \
      --repo "${GITHUB_REPOSITORY}" \
      --title "${PR_TITLE}" \
      --body-file "${body_file}"
    gh pr comment "${pr_number}" \
      --repo "${GITHUB_REPOSITORY}" \
      --body-file "${body_file}"
  fi
}

case "${cmd}" in
  has-marker)
    marker="${2:?marker required}"
    pr_json="$(find_open_pr_json)"
    if [[ -z "${pr_json}" ]]; then
      exit 1
    fi
    body="$(printf '%s' "${pr_json}" | jq -r '.body // ""')"
    if printf '%s' "${body}" | grep -Fq -- "${marker}"; then
      exit 0
    fi
    exit 1
    ;;

  open-ref)
    target_ref="${2:?target ref required}"
    body_file="${3:?body file required}"
    git push --force origin "${target_ref}:refs/heads/${SYNC_BRANCH}"
    upsert_pr "${body_file}"
    ;;

  close)
    comment_file="${2:-}"
    pr_json="$(find_open_pr_json)"
    if [[ -n "${pr_json}" ]]; then
      pr_number="$(printf '%s' "${pr_json}" | jq -r '.number')"
      if [[ -n "${comment_file}" && -f "${comment_file}" ]]; then
        gh pr close "${pr_number}" \
          --repo "${GITHUB_REPOSITORY}" \
          --comment "$(cat "${comment_file}")" \
          --delete-branch || true
      else
        gh pr close "${pr_number}" \
          --repo "${GITHUB_REPOSITORY}" \
          --delete-branch || true
      fi
    else
      git push origin --delete "${SYNC_BRANCH}" 2>/dev/null || true
    fi
    ;;

  *)
    echo "Usage: $0 {has-marker <marker>|open-ref <ref> <body_file>|close [comment_file]}" >&2
    exit 2
    ;;
esac
