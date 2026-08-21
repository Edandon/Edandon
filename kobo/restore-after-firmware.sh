#!/usr/bin/env bash
# Restore KFMon after a Kobo firmware update (OCP post-update fix).
set -euo pipefail

SCRIPT_NAME="$(basename "$0")"
INDEX_URL_DEFAULT="https://storage.gra.cloud.ovh.net/v1/AUTH_2ac4bfee353948ec8ea7fd1710574097/kfmon-pub/kfmon.html"
NICKELMENU_URL_DEFAULT="https://github.com/pgaskin/NickelMenu/releases/latest/download/KoboRoot.tgz"
EXCLUDE_LINE='ExcludeSyncFolders=(calibre|\\.(?!kobo|adobe|calibre).+|([^.][^/]*/)+\\..+)'
NICKELMENU_LINE='menu_item:main:KOReader (direct):cmd_spawn:quiet:exec /mnt/onboard/.adds/koreader/koreader.sh'

INDEX_URL="${INDEX_URL_DEFAULT}"
NICKELMENU_URL="${NICKELMENU_URL_DEFAULT}"
MOUNT=""
PACKAGE=""
CACHE_DIR="${XDG_CACHE_HOME:-${HOME}/.cache}/kobo-ocp"
DRY_RUN=0
CHECK=0
WRITE_NICKELMENU=1
RESTORE_NICKELMENU=0

usage() {
  cat <<EOF
Restore KFMon after a Kobo firmware update, or reinstall NickelMenu.

A stock Kobo firmware update overwrites the startup script KFMon patches, so
the One-Click Package icon (and any NickelMenu entries that call KFMon) stop
launching KOReader. KOReader itself is usually still on the device. This
script reinstalls the small OCP-KFMon package, restores Nickel's hidden-folder
excludes, and writes a NickelMenu launcher that does not depend on KFMon.

Exiting KOReader with Bluetooth still on can also uninstall NickelMenu. Use
--nickelmenu to put the menu back (do not Exit next time; Reboot instead).

Usage:
  ${SCRIPT_NAME} [options]

Options:
  --help                  Show this help
  --dry-run               Print the plan; write nothing
  --check                 Report device state; write nothing
  --mount PATH            Use PATH instead of auto-detecting KOBOeReader
  --package PATH          Local OCP-KFMon-*.zip, or NickelMenu KoboRoot.tgz with --nickelmenu
  --index-url URL         Package index (default: NiLuJe kfmon-pub listing)
  --cache-dir PATH        Where to store downloaded zips (default: ~/.cache/kobo-ocp)
  --no-nickelmenu-direct  Do not write the durable NickelMenu launcher
  --nickelmenu            Reinstall NickelMenu (use after it vanishes from the Kobo menu)

Exit codes:
  0  success
  2  Kobo not found / not a Kobo volume
  1  other failure

Examples:
  ${SCRIPT_NAME}
  ${SCRIPT_NAME} --dry-run
  ${SCRIPT_NAME} --check
  ${SCRIPT_NAME} --nickelmenu
  ${SCRIPT_NAME} --mount /media/KOBOeReader
  ${SCRIPT_NAME} --package ~/Downloads/OCP-KFMon-1.4.6-191-gca31869.zip
EOF
}

die() {
  local code="$1"
  shift
  echo "Error: $*" >&2
  if [[ "${code}" == "2" ]]; then
    echo "  ${SCRIPT_NAME} --mount /path/to/KOBOeReader" >&2
    echo "  Plug the Kobo in, unlock it, and wait until the computer mounts KOBOeReader." >&2
  fi
  exit "${code}"
}

log() {
  echo "$*"
}

have_cmd() {
  command -v "$1" >/dev/null 2>&1
}

fetch_url() {
  local url="$1"
  if [[ "${url}" == file://* ]]; then
    cat -- "${url#file://}"
    return
  fi
  if have_cmd curl; then
    curl -fsSL -- "${url}"
  elif have_cmd wget; then
    wget -qO- -- "${url}"
  else
    die 1 "Need curl or wget to download ${url}"
  fi
}

download_url() {
  local url="$1" dest="$2"
  if [[ "${url}" == file://* ]]; then
    cp -- "${url#file://}" "${dest}"
    return
  fi
  if have_cmd curl; then
    curl -fsSL --output "${dest}" -- "${url}"
  elif have_cmd wget; then
    wget -qO "${dest}" -- "${url}"
  else
    die 1 "Need curl or wget to download ${url}"
  fi
}

file_md5() {
  local path="$1"
  if have_cmd md5sum; then
    md5sum -- "${path}" | awk '{print $1}'
  elif have_cmd md5; then
    md5 -q -- "${path}"
  else
    echo ""
  fi
}

detect_kobo() {
  local platform
  platform="$(uname -s)"
  case "${platform}" in
    Linux)
      have_cmd findmnt || die 1 "This script relies on findmnt (util-linux). Or pass --mount."
      findmnt -nlo TARGET LABEL=KOBOeReader || true
      ;;
    Darwin)
      diskutil info -plist "KOBOeReader" 2>/dev/null \
        | grep -A1 "MountPoint" | tail -n 1 | cut -d'>' -f2 | cut -d'<' -f1 || true
      ;;
    *)
      die 1 "Unsupported OS (${platform}). Pass --mount PATH."
      ;;
  esac
}

parse_ocp_kfmon() {
  local html="$1"
  OCP_URL="$(printf '%s\n' "${html}" | sed -n 's/.*href="\([^"]*OCP-KFMon[^"]*\.zip\)".*/\1/p' | head -n 1)"
  OCP_NAME="$(basename -- "${OCP_URL}")"
  OCP_MD5="$(printf '%s\n' "${html}" | sed -n 's/.*OCP-KFMon[^<]*<\/a><\/td>.*<td class="c">\([0-9a-fA-F]\{32\}\).*/\1/p' | head -n 1)"
  [[ -n "${OCP_URL}" ]] || die 1 "Could not find OCP-KFMon-*.zip in ${INDEX_URL}"
}

ensure_excludes() {
  local conf="$1"
  mkdir -p "$(dirname -- "${conf}")"
  if [[ ! -f "${conf}" ]]; then
    : > "${conf}"
  fi
  if grep -Fq -- "${EXCLUDE_LINE}" "${conf}"; then
    return 0
  fi
  if grep -q '^ExcludeSyncFolders=' "${conf}"; then
    local tmp
    tmp="$(mktemp)"
    EXCLUDE_LINE="${EXCLUDE_LINE}" awk '
      /^ExcludeSyncFolders=/ { print ENVIRON["EXCLUDE_LINE"]; next }
      { print }
    ' "${conf}" > "${tmp}"
    mv -- "${tmp}" "${conf}"
  else
    printf '\n[FeatureSettings]\n%s\n' "${EXCLUDE_LINE}" >> "${conf}"
  fi
}

write_nickelmenu() {
  local dest="$1"
  mkdir -p "$(dirname -- "${dest}")"
  printf '%s\n' "${NICKELMENU_LINE}" > "${dest}"
}

conf_has_excludes() {
  local conf="$1"
  [[ -f "${conf}" ]] && grep -q '^ExcludeSyncFolders=' "${conf}"
}

print_check() {
  local kobo="$1"
  local conf="${kobo}/.kobo/Kobo/Kobo eReader.conf"
  local kr_yes="no" ex_yes="no" nm_yes="no" staged="no" kfmon_png="no"

  [[ -e "${kobo}/.adds/koreader/koreader.sh" ]] && kr_yes="yes"
  conf_has_excludes "${conf}" && ex_yes="yes"
  [[ -f "${kobo}/.adds/nm/koreader-direct" ]] && nm_yes="yes"
  [[ -f "${kobo}/.kobo/KoboRoot.tgz" ]] && staged="yes"
  [[ -f "${kobo}/kfmon.png" ]] && kfmon_png="yes"

  cat <<EOF
mount: ${kobo}
KOReader: ${kr_yes}
ExcludeSyncFolders: ${ex_yes}
NickelMenu direct launcher: ${nm_yes}
KFMon icon: ${kfmon_png}
Staged KoboRoot.tgz: ${staged}
EOF
}

while [[ $# -gt 0 ]]; do
  case "$1" in
    --help|-h)
      usage
      exit 0
      ;;
    --dry-run)
      DRY_RUN=1
      shift
      ;;
    --check)
      CHECK=1
      shift
      ;;
    --mount)
      [[ $# -ge 2 ]] || die 1 "Missing value for --mount
  ${SCRIPT_NAME} --mount /path/to/KOBOeReader"
      MOUNT="$2"
      shift 2
      ;;
    --package)
      [[ $# -ge 2 ]] || die 1 "Missing value for --package
  ${SCRIPT_NAME} --package /path/to/OCP-KFMon-*.zip"
      PACKAGE="$2"
      shift 2
      ;;
    --index-url)
      [[ $# -ge 2 ]] || die 1 "Missing value for --index-url
  ${SCRIPT_NAME} --index-url ${INDEX_URL_DEFAULT}"
      INDEX_URL="$2"
      shift 2
      ;;
    --cache-dir)
      [[ $# -ge 2 ]] || die 1 "Missing value for --cache-dir
  ${SCRIPT_NAME} --cache-dir ~/.cache/kobo-ocp"
      CACHE_DIR="$2"
      shift 2
      ;;
    --no-nickelmenu-direct)
      WRITE_NICKELMENU=0
      shift
      ;;
    --nickelmenu)
      RESTORE_NICKELMENU=1
      shift
      ;;
    *)
      die 1 "Unknown option: $1
  ${SCRIPT_NAME} --help"
      ;;
  esac
done

KOBO="${MOUNT}"
if [[ -z "${KOBO}" ]]; then
  KOBO="$(detect_kobo)"
fi
if [[ -z "${KOBO}" ]]; then
  die 2 "Couldn't find a Kobo eReader volume. Is one actually mounted?"
fi
if [[ ! -d "${KOBO}/.kobo" ]]; then
  die 2 "Can't find a .kobo directory; ${KOBO} doesn't appear to be a Kobo eReader."
fi

CONF="${KOBO}/.kobo/Kobo/Kobo eReader.conf"
NM_FILE="${KOBO}/.adds/nm/koreader-direct"
NM_UNINSTALL="${KOBO}/.adds/nm/uninstall"

apply_onboard_fixes() {
  log "preventing Nickel from scanning hidden directories"
  ensure_excludes "${CONF}"
  grep -Fq -- "${EXCLUDE_LINE}" "${CONF}" || die 1 "Nickel config update was ineffective."
  if [[ -f "${NM_UNINSTALL}" ]]; then
    log "removing NickelMenu uninstall marker"
    rm -f -- "${NM_UNINSTALL}"
  fi
  if [[ "${WRITE_NICKELMENU}" -eq 1 ]]; then
    log "writing durable NickelMenu launcher (survives the next firmware update)"
    write_nickelmenu "${NM_FILE}"
  fi
}

if [[ "${CHECK}" -eq 1 ]]; then
  print_check "${KOBO}"
  exit 0
fi

if [[ "${RESTORE_NICKELMENU}" -eq 1 ]]; then
  NM_PKG_URL="${NICKELMENU_URL}"
  NM_PKG_NAME="NickelMenu-KoboRoot.tgz"
  if [[ -n "${PACKAGE}" ]]; then
    [[ -f "${PACKAGE}" ]] || die 1 "Package not found: ${PACKAGE}
  ${SCRIPT_NAME} --nickelmenu --package /path/to/KoboRoot.tgz"
    NM_PKG_NAME="$(basename -- "${PACKAGE}")"
    NM_PKG_URL="${PACKAGE}"
  fi
  if [[ "${DRY_RUN}" -eq 1 ]]; then
    cat <<EOF
dry-run: no files will be written
mount: ${KOBO}
package: ${NM_PKG_NAME} (NickelMenu)
package_url: ${NM_PKG_URL}
would_write: ${KOBO}/.kobo/KoboRoot.tgz
would_remove: ${NM_UNINSTALL}
EOF
    if [[ "${WRITE_NICKELMENU}" -eq 1 ]]; then
      echo "would_write: ${NM_FILE}"
    fi
    echo "next: eject and unplug; wait for the NickelMenu install reboot"
    exit 0
  fi
  if [[ -z "${PACKAGE}" ]]; then
    mkdir -p -- "${CACHE_DIR}"
    PACKAGE="${CACHE_DIR}/${NM_PKG_NAME}"
    log "downloading ${NM_PKG_URL}"
    tmp="${PACKAGE}.partial"
    download_url "${NM_PKG_URL}" "${tmp}"
    mv -- "${tmp}" "${PACKAGE}"
  fi
  apply_onboard_fixes
  log "installing NickelMenu"
  cp -- "${PACKAGE}" "${KOBO}/.kobo/KoboRoot.tgz"
  [[ -f "${KOBO}/.kobo/KoboRoot.tgz" ]] || die 1 "Failed to stage NickelMenu KoboRoot.tgz."
  sync "${KOBO}" 2>/dev/null || sync
  cat <<EOF
restored: NickelMenu (${NM_PKG_NAME})
mount: ${KOBO}
kobo_root: ${KOBO}/.kobo/KoboRoot.tgz
nickelmenu: ${NM_FILE}
next: eject and unplug the Kobo; wait for it to install the update and reboot
note: if Bluetooth is on in KOReader, leave via Reboot, not Exit, or NickelMenu can vanish again
EOF
  exit 0
fi

OCP_URL=""
OCP_NAME=""
OCP_MD5=""
if [[ -n "${PACKAGE}" ]]; then
  [[ -f "${PACKAGE}" ]] || die 1 "Package not found: ${PACKAGE}
  ${SCRIPT_NAME} --package /path/to/OCP-KFMon-*.zip"
  OCP_NAME="$(basename -- "${PACKAGE}")"
else
  html="$(fetch_url "${INDEX_URL}")"
  parse_ocp_kfmon "${html}"
fi

if [[ "${DRY_RUN}" -eq 1 ]]; then
  cat <<EOF
dry-run: no files will be written
mount: ${KOBO}
package: ${OCP_NAME}
package_url: ${OCP_URL:-${PACKAGE}}
would_write: ${CONF} (${EXCLUDE_LINE%%=*}=...)
would_unzip: ${OCP_NAME} -> ${KOBO}
would_verify: ${KOBO}/.kobo/KoboRoot.tgz ${KOBO}/kfmon.png
EOF
  if [[ "${WRITE_NICKELMENU}" -eq 1 ]]; then
    echo "would_write: ${NM_FILE}"
  fi
  echo "next: eject and unplug; wait for the KFMon install reboot"
  exit 0
fi

have_cmd unzip || die 1 "This script relies on unzip."

if [[ -z "${PACKAGE}" ]]; then
  mkdir -p -- "${CACHE_DIR}"
  PACKAGE="${CACHE_DIR}/${OCP_NAME}"
  need_dl=1
  if [[ -f "${PACKAGE}" && -n "${OCP_MD5}" ]]; then
    got="$(file_md5 "${PACKAGE}")"
    if [[ "${got}" == "${OCP_MD5}" ]]; then
      need_dl=0
      log "cache hit: ${PACKAGE}"
    fi
  fi
  if [[ "${need_dl}" -eq 1 ]]; then
    log "downloading ${OCP_URL}"
    tmp="${PACKAGE}.partial"
    download_url "${OCP_URL}" "${tmp}"
    if [[ -n "${OCP_MD5}" ]]; then
      got="$(file_md5 "${tmp}")"
      if [[ "${got}" != "${OCP_MD5}" ]]; then
        rm -f -- "${tmp}"
        die 1 "MD5 mismatch for ${OCP_NAME} (got ${got}, want ${OCP_MD5})"
      fi
    fi
    mv -- "${tmp}" "${PACKAGE}"
  fi
fi

apply_onboard_fixes

log "installing ${OCP_NAME}"
unzip -o "${PACKAGE}" -d "${KOBO}" >/dev/null

if [[ ! -f "${KOBO}/.kobo/KoboRoot.tgz" ]]; then
  die 1 "Unpacking was ineffective (no KoboRoot.tgz)."
fi
if [[ ! -f "${KOBO}/kfmon.png" ]]; then
  die 1 "Unpacking was ineffective (no kfmon.png)."
fi

sync "${KOBO}" 2>/dev/null || sync

cat <<EOF
restored: ${OCP_NAME}
mount: ${KOBO}
kobo_root: ${KOBO}/.kobo/KoboRoot.tgz
nickelmenu: ${NM_FILE}
next: eject and unplug the Kobo; wait for it to install the update and reboot
note: if KFMon still looks dead after that reboot, power-cycle once more
EOF
