#!/usr/bin/env bash
# Compute the immutable metadata shared by both architecture builds and publish.

set -euo pipefail

usage() {
  cat >&2 <<'EOF'
usage: prepare-release-metadata.sh --source-sha SHA --run-id ID --output FILE [options]

Options:
  --channel stable          Release channel (only stable is supported)
  --marketing-version VER   Override calculate-version.sh (tests/manual dispatch)
  --previous-tag VER        Override the previous v* tag without the v prefix
  --timestamp-build NUMBER  Override the UTC YYYYMMDDHHmmss candidate
  --xcode-version VALUE     Override the detected Xcode version
EOF
  exit 2
}

channel="stable"
source_sha=""
run_id=""
output=""
marketing_version=""
previous_tag=""
timestamp_build=""
xcode_version=""

while [ "$#" -gt 0 ]; do
  case "$1" in
    --channel) channel="${2:-}"; shift 2 ;;
    --source-sha) source_sha="${2:-}"; shift 2 ;;
    --run-id) run_id="${2:-}"; shift 2 ;;
    --output) output="${2:-}"; shift 2 ;;
    --marketing-version) marketing_version="${2:-}"; shift 2 ;;
    --previous-tag) previous_tag="${2:-}"; shift 2 ;;
    --timestamp-build) timestamp_build="${2:-}"; shift 2 ;;
    --xcode-version) xcode_version="${2:-}"; shift 2 ;;
    *) echo "error: unknown option: $1" >&2; usage ;;
  esac
done

[ "${channel}" = "stable" ] || usage
[ -n "${source_sha}" ] && [ -n "${run_id}" ] && [ -n "${output}" ] || usage
[[ "${source_sha}" =~ ^[0-9a-fA-F]{40}$ ]] || { echo "error: source SHA must be 40 hexadecimal characters" >&2; exit 2; }
source_sha="$(printf '%s' "${source_sha}" | tr 'A-F' 'a-f')"

repo_root="$(git rev-parse --show-toplevel 2>/dev/null || pwd)"
cd "${repo_root}"
actual_sha="$(git rev-parse HEAD 2>/dev/null || true)"
if [ -n "${actual_sha}" ] && [ "${actual_sha}" != "${source_sha}" ]; then
  echo "error: checkout SHA ${actual_sha} does not match requested source SHA ${source_sha}" >&2
  exit 1
fi

main_lock="LumiCode.xcodeproj/project.xcworkspace/xcshareddata/swiftpm/Package.resolved"
[ -f "${main_lock}" ] || { echo "error: required lock missing: ${main_lock}" >&2; exit 1; }

if [ -z "${marketing_version}" ]; then
  marketing_version="$(.github/scripts/calculate-version.sh)"
fi
[[ "${marketing_version}" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]] || { echo "error: invalid marketing version: ${marketing_version}" >&2; exit 1; }

if [ -z "${previous_tag}" ]; then
  previous_tag="$(git tag -l 'v*' | sort -V | tail -n 1 2>/dev/null || true)"
  previous_tag="${previous_tag#v}"
  previous_tag="${previous_tag:-0.0.0}"
fi

source_max=0
for file in LumiApp/Config/LumiCode-Debug.xcconfig LumiApp/Config/LumiCode-Release.xcconfig; do
  value="$(awk '/^CURRENT_PROJECT_VERSION[[:space:]]*=/ { v=$3; gsub(/[^0-9]/, "", v); print v; exit }' "${file}")"
  if [[ "${value}" =~ ^[0-9]+$ ]] && (( value > source_max )); then source_max="${value}"; fi
done

if [ -z "${timestamp_build}" ]; then timestamp_build="$(date -u +%Y%m%d%H%M%S)"; fi
[[ "${timestamp_build}" =~ ^[0-9]{14}$ ]] || { echo "error: build candidate must be 14 digits" >&2; exit 1; }
build_floor="${source_max}"
if (( timestamp_build > build_floor )); then build_number="${timestamp_build}"; else build_number="$((build_floor + 1))"; fi

tag="v${marketing_version}"

if [ -z "${xcode_version}" ]; then
  xcode_version="$(xcodebuild -version | tr '\n' ' ' | sed 's/[[:space:]]*$//')"
fi

main_lock_hash="$(shasum -a 256 "${main_lock}" | awk '{print $1}')"
mkdir -p "$(dirname "${output}")"

SOURCE_SHA="${source_sha}" RUN_ID="${run_id}" MARKETING_VERSION="${marketing_version}" \
BUILD_NUMBER="${build_number}" BUILD_FLOOR="${build_floor}" TAG="${tag}" CHANNEL="${channel}" \
PREVIOUS_TAG="${previous_tag}" \
XCODE_VERSION="${xcode_version}" MAIN_LOCK_HASH="${main_lock_hash}" \
OUTPUT="${output}" python3 - <<'PY'
import json, os
version = os.environ["MARKETING_VERSION"]
build = os.environ["BUILD_NUMBER"]
tag = os.environ["TAG"]
metadata = {
    "schema_version": 1,
    "source_sha": os.environ["SOURCE_SHA"].lower(),
    "run_id": str(os.environ["RUN_ID"]),
    "marketing_version": version,
    "build_number": str(build),
    "build_floor": str(os.environ["BUILD_FLOOR"]),
    "tag": tag,
    "channel": os.environ["CHANNEL"],
    "download_root": f"https://github.com/CofficLab/LumiCode/releases/download/{tag}",
    "previous_tag": os.environ["PREVIOUS_TAG"],
    "is_prerelease": False,
    "xcode_version": os.environ["XCODE_VERSION"],
    "lock_hashes": {
        "main": os.environ["MAIN_LOCK_HASH"],
    },
    "dmg_filenames": {
        arch: f"LumiCode_{version}_{build}_{arch}.dmg" for arch in ("arm64", "x86_64")
    },
    "dsym_filenames": {
        arch: f"LumiCode_{version}_{build}_{arch}_dSYMs.zip" for arch in ("arm64", "x86_64")
    },
    "state_filename": f"release-state-{build}.json",
}
with open(os.environ["OUTPUT"], "w", encoding="utf-8") as handle:
    json.dump(metadata, handle, ensure_ascii=False, indent=2, sort_keys=True)
    handle.write("\n")
PY

if [ -n "${GITHUB_OUTPUT:-}" ]; then
  while IFS='=' read -r key value; do printf '%s=%s\n' "${key}" "${value}" >> "${GITHUB_OUTPUT}"; done <<EOF
source_sha=${source_sha}
marketing_version=${marketing_version}
build_number=${build_number}
build_floor=${build_floor}
tag=${tag}
channel=${channel}
is_prerelease=false
previous_tag=${previous_tag}
EOF
fi

echo "Prepared stable metadata: ${marketing_version} (${build_number}) from ${source_sha}"
