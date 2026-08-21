#!/usr/bin/env bash
# Tests for restore-after-firmware.sh. Run from repo: kobo/tests/restore-after-firmware.test.sh
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
SCRIPT="${ROOT}/restore-after-firmware.sh"
FAILS=0

assert_eq() {
  local want="$1" got="$2" msg="$3"
  if [[ "${want}" != "${got}" ]]; then
    echo "FAIL: ${msg}"
    echo "  want: ${want}"
    echo "  got:  ${got}"
    FAILS=$((FAILS + 1))
  fi
}

assert_file() {
  local path="$1" msg="$2"
  if [[ ! -f "${path}" ]]; then
    echo "FAIL: ${msg} (missing ${path})"
    FAILS=$((FAILS + 1))
  fi
}

assert_contains() {
  local haystack="$1" needle="$2" msg="$3"
  if ! grep -Fq -- "${needle}" <<<"${haystack}"; then
    echo "FAIL: ${msg}"
    echo "  missing: ${needle}"
    echo "  in: ${haystack}"
    FAILS=$((FAILS + 1))
  fi
}

assert_file_contains() {
  local path="$1" needle="$2" msg="$3"
  if [[ ! -f "${path}" ]] || ! grep -Fq -- "${needle}" "${path}"; then
    echo "FAIL: ${msg}"
    echo "  expected ${path} to contain: ${needle}"
    FAILS=$((FAILS + 1))
  fi
}

assert_exit() {
  local want="$1" got="$2" msg="$3"
  if [[ "${want}" != "${got}" ]]; then
    echo "FAIL: ${msg} (exit ${got}, expected ${want})"
    FAILS=$((FAILS + 1))
  fi
}

make_fake_kobo() {
  local dir="$1"
  mkdir -p "${dir}/.kobo/Kobo" "${dir}/.adds/koreader"
  printf '%s\n' '[ApplicationPreferences]' 'CurrentLocale=en-US' > "${dir}/.kobo/Kobo/Kobo eReader.conf"
  printf '%s\n' '#!/bin/sh' 'echo koreader' > "${dir}/.adds/koreader/koreader.sh"
}

make_ocp_kfmon_zip() {
  local zip="$1"
  local staging
  staging="$(mktemp -d)"
  mkdir -p "${staging}/.kobo" "${staging}/.adds/kfmon/config"
  printf 'kfmon-root\n' > "${staging}/.kobo/KoboRoot.tgz"
  printf 'png\n' > "${staging}/kfmon.png"
  printf 'png\n' > "${staging}/koreader.png"
  printf '[watch]\nfilename=/mnt/onboard/koreader.png\naction=/mnt/onboard/.adds/koreader/koreader.sh\n' \
    > "${staging}/.adds/kfmon/config/koreader.ini"
  (cd "${staging}" && zip -q -r "${zip}" .)
  rm -rf "${staging}"
}

make_index_html() {
  local path="$1" zip_url="$2" md5="$3"
  cat > "${path}" <<EOF
<tr><td class="n"><a href="${zip_url}" rel="nofollow">OCP-KFMon-1.4.6-test.zip</a></td>
<td class="m">2026-Jun-07 21:55:26</td><td class="s">873.6K</td>
<td class="t">application/zip</td><td class="c">${md5}</td></tr>
EOF
}

if [[ ! -x "${SCRIPT}" && ! -f "${SCRIPT}" ]]; then
  echo "FAIL: ${SCRIPT} does not exist yet"
  exit 1
fi

WORKDIR="$(mktemp -d)"
trap 'rm -rf "${WORKDIR}"' EXIT

HELP_OUT="$("${SCRIPT}" --help)"
HELP_EC=$?
assert_exit 0 "${HELP_EC}" "--help exits 0"
assert_contains "${HELP_OUT}" "Examples:" "--help includes Examples"
assert_contains "${HELP_OUT}" "--dry-run" "--help documents --dry-run"
assert_contains "${HELP_OUT}" "--nickelmenu" "--help documents --nickelmenu"
assert_contains "${HELP_OUT}" "restore-after-firmware.sh" "--help shows invocation"

set +e
NO_KOBO_OUT="$("${SCRIPT}" 2>&1)"
NO_KOBO_EC=$?
set -e
assert_exit 2 "${NO_KOBO_EC}" "no mounted Kobo exits 2"
assert_contains "${NO_KOBO_OUT}" "--mount" "missing Kobo error mentions --mount"

FAKE="${WORKDIR}/KOBOeReader"
make_fake_kobo "${FAKE}"
ZIP="${WORKDIR}/OCP-KFMon-1.4.6-test.zip"
make_ocp_kfmon_zip "${ZIP}"

DRY_OUT="$("${SCRIPT}" --dry-run --mount "${FAKE}" --package "${ZIP}")"
DRY_EC=$?
assert_exit 0 "${DRY_EC}" "--dry-run exits 0"
assert_contains "${DRY_OUT}" "dry-run" "--dry-run says dry-run"
if [[ -f "${FAKE}/.kobo/KoboRoot.tgz" ]]; then
  echo "FAIL: dry-run wrote KoboRoot.tgz"
  FAILS=$((FAILS + 1))
fi

"${SCRIPT}" --mount "${FAKE}" --package "${ZIP}" >/dev/null
assert_file "${FAKE}/.kobo/KoboRoot.tgz" "install writes KoboRoot.tgz"
assert_file "${FAKE}/kfmon.png" "install writes kfmon.png"
assert_file_contains "${FAKE}/.kobo/Kobo/Kobo eReader.conf" "ExcludeSyncFolders=" "writes ExcludeSyncFolders"
assert_file_contains "${FAKE}/.kobo/Kobo/Kobo eReader.conf" "calibre" "ExcludeSyncFolders includes calibre"
assert_file "${FAKE}/.adds/nm/koreader-direct" "writes durable NickelMenu launcher"
assert_file_contains "${FAKE}/.adds/nm/koreader-direct" "cmd_spawn" "NickelMenu launcher uses cmd_spawn"

BEFORE="$(grep -c 'ExcludeSyncFolders=' "${FAKE}/.kobo/Kobo/Kobo eReader.conf" || true)"
"${SCRIPT}" --mount "${FAKE}" --package "${ZIP}" >/dev/null
AFTER="$(grep -c 'ExcludeSyncFolders=' "${FAKE}/.kobo/Kobo/Kobo eReader.conf" || true)"
assert_eq "${BEFORE}" "${AFTER}" "second run does not duplicate ExcludeSyncFolders"

OFFICIAL="${WORKDIR}/kobo-official"
make_fake_kobo "${OFFICIAL}"
printf '\n[FeatureSettings]\nExcludeSyncFolders=(\\.(?!kobo|adobe).+|([^.][^/]*/)+\\..+)\n' \
  >> "${OFFICIAL}/.kobo/Kobo/Kobo eReader.conf"
"${SCRIPT}" --mount "${OFFICIAL}" --package "${ZIP}" --no-nickelmenu-direct >/dev/null
assert_file_contains "${OFFICIAL}/.kobo/Kobo/Kobo eReader.conf" "calibre" \
  "upgrades official ExcludeSyncFolders to include calibre"
OFFICIAL_COUNT="$(grep -c '^ExcludeSyncFolders=' "${OFFICIAL}/.kobo/Kobo/Kobo eReader.conf")"
assert_eq "1" "${OFFICIAL_COUNT}" "replaces existing ExcludeSyncFolders instead of duplicating"

if [[ -f "${OFFICIAL}/.adds/nm/koreader-direct" ]]; then
  echo "FAIL: --no-nickelmenu-direct wrote launcher on official fixture"
  FAILS=$((FAILS + 1))
fi

CHECK_OUT="$("${SCRIPT}" --check --mount "${FAKE}")"
assert_contains "${CHECK_OUT}" "KOReader: yes" "--check sees KOReader"
assert_contains "${CHECK_OUT}" "ExcludeSyncFolders: yes" "--check sees excludes"
assert_contains "${CHECK_OUT}" "NickelMenu direct launcher: yes" "--check sees durable launcher"

BAD="${WORKDIR}/not-a-kobo"
mkdir -p "${BAD}"
set +e
BAD_OUT="$("${SCRIPT}" --mount "${BAD}" --package "${ZIP}" 2>&1)"
BAD_EC=$?
set -e
assert_exit 2 "${BAD_EC}" "mount without .kobo exits 2"
assert_contains "${BAD_OUT}" ".kobo" "bad mount error mentions .kobo"

INDEX="${WORKDIR}/index.html"
ZIP_HTTP_NAME="OCP-KFMon-1.4.6-test.zip"
# file:// URL so --dry-run can resolve a package name without downloading
make_index_html "${INDEX}" "file://${ZIP}" "deadbeef"
RESOLVE_OUT="$("${SCRIPT}" --dry-run --mount "${FAKE}" --index-url "file://${INDEX}")"
assert_contains "${RESOLVE_OUT}" "OCP-KFMon-" "--dry-run resolves OCP-KFMon from index"

NM="${WORKDIR}/nm-kobo"
make_fake_kobo "${NM}"
mkdir -p "${NM}/.adds/nm"
printf 'pending\n' > "${NM}/.adds/nm/uninstall"
NM_TGZ="${WORKDIR}/KoboRoot.tgz"
printf 'nickelmenu-root\n' > "${NM_TGZ}"

NM_DRY="$("${SCRIPT}" --nickelmenu --dry-run --mount "${NM}" --package "${NM_TGZ}")"
assert_contains "${NM_DRY}" "NickelMenu" "--nickelmenu dry-run mentions NickelMenu"
if [[ -f "${NM}/.kobo/KoboRoot.tgz" ]]; then
  echo "FAIL: --nickelmenu --dry-run wrote KoboRoot.tgz"
  FAILS=$((FAILS + 1))
fi
if [[ ! -f "${NM}/.adds/nm/uninstall" ]]; then
  echo "FAIL: --nickelmenu --dry-run deleted uninstall marker"
  FAILS=$((FAILS + 1))
fi

"${SCRIPT}" --nickelmenu --mount "${NM}" --package "${NM_TGZ}" >/dev/null
assert_file "${NM}/.kobo/KoboRoot.tgz" "--nickelmenu stages KoboRoot.tgz"
assert_file_contains "${NM}/.kobo/KoboRoot.tgz" "nickelmenu-root" "--nickelmenu copies the NickelMenu tarball"
assert_file "${NM}/.adds/nm/koreader-direct" "--nickelmenu writes launcher"
if [[ -f "${NM}/.adds/nm/uninstall" ]]; then
  echo "FAIL: --nickelmenu left .adds/nm/uninstall in place"
  FAILS=$((FAILS + 1))
fi

if [[ "${FAILS}" -ne 0 ]]; then
  echo
  echo "${FAILS} test(s) failed"
  exit 1
fi

echo "All tests passed"
