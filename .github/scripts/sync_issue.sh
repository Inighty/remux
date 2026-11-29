#!/usr/bin/env bash
set -euo pipefail

ISSUE_TITLE="[Auto-Sync] 上游合并需要人工介入"
cmd="${1:-}"

issues_enabled() {
  local enabled
  enabled="$(gh api "repos/${GITHUB_REPOSITORY}" --jq '.has_issues' 2>/dev/null || echo "false")"
  [[ "${enabled}" == "true" ]]
}

find_open_issue_json() {
  gh issue list \
    --repo "${GITHUB_REPOSITORY}" \
    --state open \
    --limit 50 \
    --json number,title,body \
    | jq -c --arg title "${ISSUE_TITLE}" 'map(select(.title == $title)) | first // empty'
}

case "${cmd}" in
  has-marker)
    marker="${2:?marker required}"
    if ! issues_enabled; then
      exit 1
    fi
    issue_json="$(find_open_issue_json)"
    if [[ -z "${issue_json}" ]]; then
      exit 1
    fi
    body="$(printf '%s' "${issue_json}" | jq -r '.body // ""')"
    if printf '%s' "${body}" | grep -Fq -- "${marker}"; then
      exit 0
    fi
    exit 1
    ;;

  report)
    marker="${2:?marker required}"
    report_file="${3:?report file required}"

    if [[ -n "${GITHUB_STEP_SUMMARY:-}" ]]; then
      cat "${report_file}" >> "${GITHUB_STEP_SUMMARY}"
      printf '\n' >> "${GITHUB_STEP_SUMMARY}"
    fi

    if ! issues_enabled; then
      echo "::notice::GitHub Issues are disabled on ${GITHUB_REPOSITORY}; enable Issues in repository Settings if you want automatic tracking issues for failed upstream syncs."
      exit 0
    fi

    issue_json="$(find_open_issue_json)"
    if [[ -z "${issue_json}" ]]; then
      gh issue create \
        --repo "${GITHUB_REPOSITORY}" \
        --title "${ISSUE_TITLE}" \
        --body-file "${report_file}"
    else
      issue_number="$(printf '%s' "${issue_json}" | jq -r '.number')"
      existing_body="$(printf '%s' "${issue_json}" | jq -r '.body // ""')"
      if printf '%s' "${existing_body}" | grep -Fq -- "${marker}"; then
        echo "Open tracking issue #${issue_number} already records ${marker}; skipping duplicate update."
      else
        gh issue edit "${issue_number}" \
          --repo "${GITHUB_REPOSITORY}" \
          --body-file "${report_file}"
        gh issue comment "${issue_number}" \
          --repo "${GITHUB_REPOSITORY}" \
          --body-file "${report_file}"
      fi
    fi
    ;;

  close)
    comment_file="${2:?comment file required}"
    if ! issues_enabled; then
      exit 0
    fi
    issue_json="$(find_open_issue_json)"
    if [[ -n "${issue_json}" ]]; then
      issue_number="$(printf '%s' "${issue_json}" | jq -r '.number')"
      gh issue close "${issue_number}" \
        --repo "${GITHUB_REPOSITORY}" \
        --comment "$(cat "${comment_file}")"
    fi
    ;;

  *)
    echo "Usage: $0 {has-marker <marker>|report <marker> <file>|close <file>}" >&2
    exit 2
    ;;
esac
