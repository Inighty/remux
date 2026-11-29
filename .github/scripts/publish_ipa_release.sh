#!/usr/bin/env bash
set -euo pipefail

ipa_path="${1:-Remux.ipa}"
target_sha="${2:-${GITHUB_SHA}}"
extra_notes="${3:-}"

if [[ ! -f "${ipa_path}" ]]; then
  echo "Error: IPA file not found at ${ipa_path}" >&2
  exit 1
fi

git fetch origin --tags --quiet || true

if [[ "${GITHUB_REF_TYPE:-}" == "tag" && -n "${GITHUB_REF_NAME:-}" ]]; then
  tag="${GITHUB_REF_NAME}"
  title="Remux ${tag} - iOS 17.0+"
  build_label="${tag}"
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
fi

notes="$(cat <<EOF
### 📥 安装包直接下载
- 👉 **[点此直接下载 Remux.ipa](https://github.com/${GITHUB_REPOSITORY}/releases/download/${tag}/Remux.ipa)**

---
### Remux iOS Client (Unsigned IPA)
- **Target OS**: iOS 17.0 or later
- **Architecture**: arm64
- **Commit**: \`${target_sha}\`
- **Build**: ${build_label}
EOF
)"

if [[ -n "${extra_notes}" ]]; then
  notes="${notes}"$'\n\n'"${extra_notes}"
fi

notes="${notes}"$'\n\n'"$(cat <<'EOF'
#### Sideloading
Install using TrollStore, AltStore, Sideloadly, LiveContainer, or Scarlet.
EOF
)"

gh release create "${tag}" "${ipa_path}" \
  --title "${title}" \
  --notes "${notes}" \
  --target "${target_sha}" || {
    echo "Release ${tag} may already exist, uploading asset to existing release..."
    gh release upload "${tag}" "${ipa_path}" --clobber
  }

if [[ -n "${GITHUB_OUTPUT:-}" ]]; then
  printf 'tag=%s\n' "${tag}" >> "${GITHUB_OUTPUT}"
  printf 'url=https://github.com/%s/releases/tag/%s\n' "${GITHUB_REPOSITORY}" "${tag}" >> "${GITHUB_OUTPUT}"
fi
