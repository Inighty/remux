#!/usr/bin/env bash
set -euo pipefail

tag="${1:?tag required}"
ipa_path="${2:?ipa path required}"
notes_file="${3:?notes file required}"

if [[ ! -f "${ipa_path}" ]]; then
  echo "Error: IPA file not found at ${ipa_path}" >&2
  exit 1
fi

repo="${GITHUB_REPOSITORY:-Inighty/remux}"
ipa_name="$(basename "${ipa_path}")"
download_url="https://github.com/${repo}/releases/download/${tag}/${ipa_name}"
icon_url="https://raw.githubusercontent.com/${repo}/main/remux-site/apple-touch-icon.png"
size_bytes="$(wc -c < "${ipa_path}" | tr -d '[:space:]')"
date_utc="$(date -u +%Y-%m-%d)"

version_stripped="${tag#v}"
marketing_version="${version_stripped%%-*}"
if [[ "${version_stripped}" == *-build.* ]]; then
  build_version="${version_stripped##*-build.}"
else
  build_version="1"
fi

notes_content="$(cat "${notes_file}")"

jq -n \
  --arg repo "${repo}" \
  --arg tag "${tag}" \
  --arg version "${marketing_version}" \
  --arg buildVersion "${build_version}" \
  --arg date "${date_utc}" \
  --arg downloadURL "${download_url}" \
  --arg iconURL "${icon_url}" \
  --arg notes "${notes_content}" \
  --argjson size "${size_bytes}" \
  '{
    name: "Remux",
    subtitle: "iOS Terminal Client (iOS 17.0+)",
    description: "Unsigned iOS 17.0+ IPA builds of Remux for sideloading and TrollStore.",
    iconURL: $iconURL,
    website: ("https://github.com/" + $repo),
    featuredApps: ["dev.remux.app"],
    apps: [
      {
        name: "Remux",
        bundleIdentifier: "dev.remux.app",
        developerName: "Inighty",
        subtitle: "Ghostty-powered SSH, tmux, and Herdr terminal for iOS",
        localizedDescription: "Unsigned iOS 17.0+ build of Remux with TrollStore in-app update support.",
        iconURL: $iconURL,
        category: "developer",
        versions: [
          {
            version: $version,
            buildVersion: $buildVersion,
            marketingVersion: $version,
            date: $date,
            localizedDescription: $notes,
            downloadURL: $downloadURL,
            size: $size,
            minOSVersion: "17.0"
          }
        ],
        appPermissions: {
          entitlements: [],
          privacy: {}
        }
      }
    ]
  }'
