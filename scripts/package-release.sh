#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "${SCRIPT_DIR}/.." && pwd)"
DIST_DIR="${REPO_ROOT}/dist"
STAGE_NAME="ps1-plymouth-theme"
ARCHIVE_PATH="${DIST_DIR}/${STAGE_NAME}.tar.gz"
VERSION="${1:-}"

if [[ -n "${VERSION}" ]]; then
    ARCHIVE_PATH="${DIST_DIR}/${STAGE_NAME}-${VERSION}.tar.gz"
fi

if [[ ! -f "${REPO_ROOT}/theme/ps1/ps1.plymouth" || ! -f "${REPO_ROOT}/theme/ps1/ps1.script" ]]; then
    printf "Error: theme/ps1 is incomplete. Run scripts/extract-assets.py first.\n" >&2
    exit 1
fi

mkdir -p "${DIST_DIR}"
TMP_STAGE="$(mktemp -d)"
trap 'rm -rf "${TMP_STAGE}"' EXIT

STAGE_DIR="${TMP_STAGE}/${STAGE_NAME}"
mkdir -p "${STAGE_DIR}/theme" "${STAGE_DIR}/assets"

cp -a "${REPO_ROOT}/theme/ps1" "${STAGE_DIR}/theme/ps1"
cp "${REPO_ROOT}/install.sh" "${STAGE_DIR}/install.sh"
chmod +x "${STAGE_DIR}/install.sh"
cp "${REPO_ROOT}/LICENSE" "${STAGE_DIR}/LICENSE"

for doc in README.md README.pt-BR.md AGENT_INSTALL.md; do
    if [[ -f "${REPO_ROOT}/${doc}" ]]; then
        cp "${REPO_ROOT}/${doc}" "${STAGE_DIR}/${doc}"
    fi
done

for asset in preview.png preview.gif; do
    if [[ -f "${REPO_ROOT}/assets/${asset}" ]]; then
        cp "${REPO_ROOT}/assets/${asset}" "${STAGE_DIR}/assets/${asset}"
    fi
done

find "${STAGE_DIR}" -type d -exec chmod 755 {} +
find "${STAGE_DIR}" -type f -exec chmod 644 {} +
chmod 755 "${STAGE_DIR}/install.sh"

tar -czf "${ARCHIVE_PATH}" -C "${TMP_STAGE}" "${STAGE_NAME}"

printf "Created release package: %s (%s)\n" \
    "${ARCHIVE_PATH}" \
    "$(du -h "${ARCHIVE_PATH}" | cut -f1)"
