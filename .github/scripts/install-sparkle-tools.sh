#!/bin/bash
# Installs Sparkle release tools (generate_appcast, sign_update) for CI appcast generation.
# Verifies the official release tarball against a pinned SHA-256 digest.
#
# Prints the tools bin directory path to stdout (for command substitution).
# All status logs go to stderr so callers can safely use: SPARKLE_BIN="$(...)"

set -euo pipefail

SPARKLE_VERSION="${SPARKLE_VERSION:-2.10.1}"
if [ "${SPARKLE_VERSION}" = "2.10.1" ]; then
    SPARKLE_SHA256="${SPARKLE_SHA256:-1a856d2a9edb8e628de88121d7be04cf0e2167f8641650b78fca00b14244cf27}"
else
    if [ -z "${SPARKLE_SHA256:-}" ]; then
        echo "error: SPARKLE_SHA256 is required for unpinned Sparkle version ${SPARKLE_VERSION}" >&2
        exit 1
    fi
fi

INSTALL_ROOT="${1:-${RUNNER_TEMP:-/tmp}/sparkle-tools}"
INSTALL_DIR="${INSTALL_ROOT}/${SPARKLE_VERSION}"
SPARKLE_BIN="${INSTALL_DIR}/bin"
MARKER="${INSTALL_DIR}/.verified-sha256"

if [ -x "${SPARKLE_BIN}/generate_appcast" ] && [ -x "${SPARKLE_BIN}/sign_update" ] \
    && [ -f "${MARKER}" ] && [ "$(cat "${MARKER}")" = "${SPARKLE_SHA256}" ]; then
    echo "${SPARKLE_BIN}"
    exit 0
fi

mkdir -p "${INSTALL_ROOT}"
ARCHIVE="${INSTALL_ROOT}/Sparkle-${SPARKLE_VERSION}-${SPARKLE_SHA256}.tar.xz"
URL="https://github.com/sparkle-project/Sparkle/releases/download/${SPARKLE_VERSION}/Sparkle-${SPARKLE_VERSION}.tar.xz"

echo "Downloading Sparkle ${SPARKLE_VERSION} tools..." >&2
curl -fsSL --retry 3 --retry-delay 2 "${URL}" -o "${ARCHIVE}"
echo "${SPARKLE_SHA256}  ${ARCHIVE}" | shasum -a 256 -c - >&2

STAGING="$(mktemp -d "${INSTALL_ROOT}/staging.XXXXXX")"
trap 'rm -rf "${STAGING}"' EXIT
tar -xf "${ARCHIVE}" -C "${STAGING}"

if [ ! -x "${STAGING}/bin/generate_appcast" ] || [ ! -x "${STAGING}/bin/sign_update" ]; then
    echo "error: generate_appcast or sign_update missing after extracting ${ARCHIVE}" >&2
    exit 1
fi

rm -rf "${INSTALL_DIR}"
mv "${STAGING}" "${INSTALL_DIR}"
trap - EXIT
printf '%s' "${SPARKLE_SHA256}" > "${MARKER}"

echo "${SPARKLE_BIN}"
