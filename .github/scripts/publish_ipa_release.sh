#!/usr/bin/env bash
set -euo pipefail

ipa_path="${1:-Remux.ipa}"
target_sha="${2:-${GITHUB_SHA}}"
extra_notes="${3:-}"

if [[ ! -f "${ipa_path}" ]]; then
  echo "Error: IPA file not found at ${ipa_path}" >&2
  exit 1
fi

script_dir="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
eval "$(bash "${script_dir}/resolve_release_version.sh" --exports)"

tag="${RELEASE_TAG}"
title="${RELEASE_TITLE}"
build_label="${RELEASE_BUILD_LABEL}"

notes="$(cat <<EOF
### 📥 安装包直接下载
- 👉 **[点此直接下载 Remux.ipa](https://github.com/${GITHUB_REPOSITORY}/releases/download/${tag}/Remux.ipa)**
- 📲 **[AltStore / SideStore 源 JSON](https://github.com/${GITHUB_REPOSITORY}/releases/download/${tag}/altstore.json)**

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
#### Sideloading & Updates
- Install using **TrollStore**, AltStore, SideStore, Sideloadly, LiveContainer, or Scarlet.
- Sideloaded builds support in-app update checking in **Settings → Updates** (one-tap install with TrollStore, or IPA download & share sheet for signing apps).
EOF
)"

notes_file="$(mktemp)"
altstore_path="$(dirname "${ipa_path}")/altstore.json"
trap 'rm -f "${notes_file}" "${altstore_path}"' EXIT
printf '%s\n' "${notes}" > "${notes_file}"

bash "${script_dir}/generate_altstore_source.sh" "${tag}" "${ipa_path}" "${notes_file}" > "${altstore_path}"

gh release create "${tag}" "${ipa_path}" "${altstore_path}" \
  --repo "${GITHUB_REPOSITORY}" \
  --title "${title}" \
  --notes-file "${notes_file}" \
  --target "${target_sha}" || {
    echo "Release ${tag} may already exist, uploading assets to existing release..."
    gh release upload "${tag}" "${ipa_path}" "${altstore_path}" --repo "${GITHUB_REPOSITORY}" --clobber
  }

if [[ -n "${GITHUB_OUTPUT:-}" ]]; then
  printf 'tag=%s\n' "${tag}" >> "${GITHUB_OUTPUT}"
  printf 'url=https://github.com/%s/releases/tag/%s\n' "${GITHUB_REPOSITORY}" "${tag}" >> "${GITHUB_OUTPUT}"
fi
