#!/usr/bin/env bash
# 激活令牌不能进入 bash -x 跟踪或后续子进程环境。
{ set +ax; } 2>/dev/null
set -Eeuo pipefail
TOKEN_INPUT="${CAKEBOX_TOKEN:-}"
export -n TOKEN_INPUT
unset CAKEBOX_TOKEN
TOKEN_INPUT_FILE="${CAKEBOX_TOKEN_FILE:-}"
TOKEN_INPUT_SKIP=0

APP_NAME="CakeBox"
RELEASE_REPO="${CAKEBOX_RELEASE_REPO:-hashultra/cakebox}"
RELEASE_TAG="${CAKEBOX_VERSION:-latest}"
RELEASE_BRANCH="${CAKEBOX_RELEASE_BRANCH:-main}"
RELEASE_PLATFORM="${CAKEBOX_RELEASE_PLATFORM:-}"
RELEASE_SUMS_PATH="SHA256SUMS"
# 默认只访问 GitHub；国内服务器在命令里显式设置 CAKEBOX_RELEASE_MIRROR_BASE。
RELEASE_MIRROR_BASE="${CAKEBOX_RELEASE_MIRROR_BASE:-}"
# 国内入口上一次公开的不可变提交号：国内镜像对 `@分支` 的清单有小时级缓存窗口
# （stale-while-revalidate），而提交清单不可变，是「没有外网也要解析出版本」的最后兜底。
INSTALLER_ANCHOR_REF="${CAKEBOX_INSTALLER_ANCHOR_REF:-55befb476ea1b474be4811549bf1b4a3e150d5a2}"
# GitHub Release 资产（cakebox 二进制、sing-box）的代理前缀。国内镜像模式下默认
# 使用 gh-proxy；代理与 GitHub 是同一个 URL，下载后按 SHA-256 逐字节校验，
# 代理返回任何非预期内容都会被拒绝。
GH_PROXY_BASE="${CAKEBOX_GH_PROXY_BASE:-}"
SERVICE_NAME="${CAKEBOX_SERVICE:-cakebox}"
INSTALL_DIR="${CAKEBOX_HOME:-/opt/cakebox}"
STATE_DIR="${CAKEBOX_STATE_DIR:-${INSTALL_DIR}/state}"
LOG_DIR="${CAKEBOX_LOG_DIR:-${INSTALL_DIR}/logs}"
BACKUP_DIR="${CAKEBOX_BACKUP_DIR:-${INSTALL_DIR}/backup}"
BIN_PATH="${INSTALL_DIR}/cakebox"
INSTALL_ENV="${STATE_DIR}/install.env"
SIDECAR_PATH="${CAKEBOX_SIDECAR_PATH:-${INSTALL_DIR}/factory-telemetry-agent}"
LISTEN_PORT="${CAKEBOX_LISTEN_PORT:-18082}"
WEB_BIND="${CAKEBOX_WEB_BIND:-}"
WEB_TOKEN="${CAKEBOX_WEB_TOKEN:-}"
MINER_LISTEN="${CAKEBOX_MINER_LISTEN:-}"
ADVERTISED_IP="${CAKEBOX_ADVERTISED_IP:-}"
URL_PREFIX="${CAKEBOX_URL_PREFIX:-}"
START_AFTER_INSTALL="${CAKEBOX_START_AFTER_INSTALL:-1}"
BUILD_FEATURES="${CAKEBOX_FEATURES:-}"
# 与 HashCake 一致：默认只安装正式版；置 1 时允许把预发布版本当作最新版。
ALLOW_PRERELEASE="${CAKEBOX_ALLOW_PRERELEASE:-0}"
SING_BOX_VERSION="${SING_BOX_VERSION:-}"
SING_BOX_DOWNLOAD_URL="${SING_BOX_DOWNLOAD_URL:-}"
SING_BOX_ARCHIVE_SHA256="${SING_BOX_ARCHIVE_SHA256:-}"
SIDECAR_BIN_SHA256="${SIDECAR_BIN_SHA256:-}"
SIDECAR_REQUIREMENT_JSON=""
SIDECAR_PLATFORM=""
SIDECAR_ARCHIVE_NAME=""
OFFICIAL_SIDECAR_ARCHIVE_SHA256=""
OFFICIAL_SIDECAR_BIN_SHA256=""
TRUSTED_SIDECAR_SHA256=""
WEB_PORT_MIN="${CAKEBOX_WEB_PORT_MIN:-10000}"
WEB_PORT_MAX="${CAKEBOX_WEB_PORT_MAX:-60000}"

SCRIPT_SOURCE="${BASH_SOURCE[0]:-}"
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SOURCE_ROOT="$(cd "${SCRIPT_DIR}/.." && pwd)"
SERVICE_FILE="/etc/systemd/system/${SERVICE_NAME}.service"

if [ "${NO_COLOR:-0}" = "1" ] || [ ! -t 1 ]; then
  red=''
  green=''
  yellow=''
  blue=''
  reset=''
else
  red=$'\033[31m'
  green=$'\033[32m'
  yellow=$'\033[33m'
  blue=$'\033[34m'
  reset=$'\033[0m'
fi

log() { printf '%s\n' "${blue}==>${reset} $*"; }
ok() { printf '%s\n' "${green}完成:${reset} $*"; }
warn() { printf '%s\n' "${yellow}注意:${reset} $*"; }
die() { printf '%s\n' "${red}错误:${reset} $*" >&2; exit 1; }

detect_release_platform() {
  case "$(uname -s):$(uname -m)" in
    Linux:x86_64|Linux:amd64) printf 'linux-amd64' ;;
    Linux:aarch64|Linux:arm64) printf 'linux-arm64' ;;
    Linux:armv7l|Linux:armv7) printf 'linux-armv7' ;;
    *) return 1 ;;
  esac
}

init_release_platform() {
  if [ -n "${RELEASE_PLATFORM}" ]; then
    return
  fi
  local detected
  detected="$(detect_release_platform)" || die "暂不支持的发布平台：$(uname -s)/$(uname -m)；请设置 CAKEBOX_RELEASE_PLATFORM 或 CAKEBOX_BIN_SOURCE"
  RELEASE_PLATFORM="${detected}"
  log "自动识别发布平台：${RELEASE_PLATFORM}"
}

can_download_release() {
  [ "$(uname -s)" = "Linux" ]
}

need_root() {
  [ "$(id -u)" = "0" ] || die "请使用 root 运行：sudo bash $0"
}

reject_space_path() {
  case "${INSTALL_DIR}${STATE_DIR}${LOG_DIR}${BIN_PATH}${SIDECAR_PATH}" in
    *[[:space:]]*) die "安装路径不能包含空格：${INSTALL_DIR}" ;;
  esac
}

has_systemd() {
  command -v systemctl >/dev/null 2>&1 && [ -d /run/systemd/system ]
}

random_secret() {
  if command -v openssl >/dev/null 2>&1; then
    openssl rand -hex 32
  else
    od -An -N32 -tx1 /dev/urandom | tr -d ' \n'
  fi
}

random_segment() {
  local prefix="$1"
  local body
  if command -v openssl >/dev/null 2>&1; then
    body="$(openssl rand -hex 4)"
  else
    body="$(od -An -N4 -tx1 /dev/urandom | tr -d ' \n')"
  fi
  printf '%s-%s' "${prefix}" "${body}"
}

normalize_url_prefix() {
  local raw="$1"
  raw="${raw#/}"
  raw="${raw%/}"
  [ -n "${raw}" ] || die "安全访问路径不能为空"
  case "${raw}" in
    *[!a-z0-9-]*|*/*|*.*|*_*) die "安全访问路径只能包含小写字母、数字和连字符：${raw}" ;;
    -*|*-) die "安全访问路径不能以连字符开头或结尾：${raw}" ;;
  esac
  [ "${#raw}" -ge 2 ] && [ "${#raw}" -le 32 ] || die "安全访问路径长度必须是 2-32 位：${raw}"
  case "${raw}" in
    api|assets|admin|static|openapi.json|favicon.svg|index.html) die "安全访问路径不能使用保留名称：${raw}" ;;
  esac
  printf '%s' "${raw}"
}

command_exists() { command -v "$1" >/dev/null 2>&1; }

port_in_use() {
  local port="$1"
  if command_exists ss; then
    ss -H -ltn "sport = :${port}" 2>/dev/null | grep -q . && return 0
  elif command_exists lsof; then
    lsof -nP -iTCP:"${port}" -sTCP:LISTEN >/dev/null 2>&1 && return 0
  elif command_exists netstat; then
    netstat -ltn 2>/dev/null | awk '{print $4}' | grep -Eq "(^|:)${port}$" && return 0
  fi
  return 1
}

random_port() {
  local min="${WEB_PORT_MIN}" max="${WEB_PORT_MAX}" span port i rand
  [ "${min}" -ge 1 ] && [ "${max}" -le 65535 ] && [ "${min}" -le "${max}" ] || die "端口范围无效：${min}-${max}"
  span=$((max - min + 1))
  for i in $(seq 1 200); do
    if command_exists od; then
      rand="$(od -An -N4 -tu4 /dev/urandom | tr -d ' ')"
    else
      rand="${RANDOM}${RANDOM}"
    fi
    port=$((min + rand % span))
    if ! port_in_use "${port}"; then
      printf '%s' "${port}"
      return 0
    fi
  done
  die "无法在 ${min}-${max} 范围内找到空闲端口"
}

validate_port_value() {
  local port="$1"
  case "${port}" in
    ''|*[!0-9]*) die "端口必须是数字：${port}" ;;
  esac
  [ "${port}" -ge 1 ] && [ "${port}" -le 65535 ] || die "端口必须在 1-65535 范围内：${port}"
}

validate_web_bind_for_install() {
  local port
  port="$(bind_port "${WEB_BIND}")"
  validate_port_value "${port}"
  if port_in_use "${port}"; then
    die "CakeBox Web 端口 ${port} 已被占用，请更换端口后再安装"
  fi
}

bind_port() {
  local bind="$1"
  printf '%s' "${bind##*:}"
}

host_from_bind() {
  local bind="$1"
  printf '%s' "${bind%:*}"
}

load_install_env() {
  if [ -f "${INSTALL_ENV}" ]; then
    # shellcheck disable=SC1090
    . "${INSTALL_ENV}"
  fi
  WEB_BIND="${CAKEBOX_WEB_BIND:-${WEB_BIND:-${SAVED_WEB_BIND:-}}}"
  URL_PREFIX="${CAKEBOX_URL_PREFIX:-${URL_PREFIX:-${SAVED_URL_PREFIX:-}}}"
  if [ -z "${TRUSTED_SIDECAR_SHA256}" ] && [ -n "${SAVED_SIDECAR_SHA256:-}" ]; then
    TRUSTED_SIDECAR_SHA256="${SAVED_SIDECAR_SHA256}"
  fi
  if [ -f "${SERVICE_FILE}" ]; then
    local exec_line
    exec_line="$(sed -n 's/^ExecStart=//p' "${SERVICE_FILE}" | tail -n 1)"
    if [ -z "${WEB_BIND}" ]; then
      WEB_BIND="$(printf '%s\n' "${exec_line}" | sed -n 's/.*--web-bind \([^ ]*\).*/\1/p')"
    fi
    if [ -z "${URL_PREFIX}" ]; then
      URL_PREFIX="$(printf '%s\n' "${exec_line}" | sed -n 's/.*--url-prefix \([^ ]*\).*/\1/p')"
    fi
    if [ -z "${TRUSTED_SIDECAR_SHA256}" ]; then
      TRUSTED_SIDECAR_SHA256="$(printf '%s\n' "${exec_line}" | sed -n 's/.*--sidecar-sha256 \([^ ]*\).*/\1/p')"
    fi
  fi
}

save_install_env() {
  validate_sha256_value "${TRUSTED_SIDECAR_SHA256}" "可信 sidecar"
  umask 077
  cat > "${INSTALL_ENV}" <<EOF
SAVED_WEB_BIND='${WEB_BIND}'
SAVED_URL_PREFIX='${URL_PREFIX}'
SAVED_SIDECAR_SHA256='${TRUSTED_SIDECAR_SHA256}'
EOF
}

configure_web_defaults_for_install() {
  [ -n "${WEB_BIND}" ] || WEB_BIND="0.0.0.0:$(random_port)"
  if [ -z "${URL_PREFIX}" ]; then
    URL_PREFIX="$(random_segment cb)"
  else
    URL_PREFIX="$(normalize_url_prefix "${URL_PREFIX}")"
  fi
}

configure_web_defaults_for_update() {
  load_install_env
  [ -n "${WEB_BIND}" ] || WEB_BIND="0.0.0.0:$(random_port)"
  [ -n "${URL_PREFIX}" ] || URL_PREFIX="$(random_segment cb)"
  URL_PREFIX="$(normalize_url_prefix "${URL_PREFIX}")"
}

is_installed() {
  [ -x "${BIN_PATH}" ] || [ -f "${SERVICE_FILE}" ] || [ -f "${INSTALL_ENV}" ]
}

running_processes() {
  pgrep -af "${BIN_PATH}|(^|/)cakebox( |$)" 2>/dev/null || true
}

check_no_running_conflict() {
  if has_systemd && systemctl is-active --quiet "${SERVICE_NAME}.service"; then
    die "检测到 ${SERVICE_NAME}.service 正在运行；首次安装前请先停止，已安装请使用 update"
  fi
  local running
  running="$(running_processes | grep -v "pgrep -af" || true)"
  [ -z "${running}" ] || die "检测到正在运行的 CakeBox 进程，首次安装已停止：
${running}"
}

disable_firewall() {
  need_root
  if command_exists ufw; then
    ufw disable || true
    ok "已尝试关闭 ufw 防火墙"
  elif command_exists firewall-cmd || systemctl list-unit-files 2>/dev/null | grep -q '^firewalld\.service'; then
    systemctl stop firewalld 2>/dev/null || true
    systemctl disable firewalld 2>/dev/null || true
    ok "已尝试关闭 firewalld 防火墙"
  else
    warn "未识别到 ufw/firewalld，已跳过系统防火墙关闭"
  fi
}

local_ip() {
  local ip=""
  ip="$(hostname -I 2>/dev/null | awk '{print $1}')"
  printf '%s' "${ip:-服务器IP}"
}

web_url() {
  local host port
  host="$(host_from_bind "${WEB_BIND}")"
  port="$(bind_port "${WEB_BIND}")"
  case "${host}" in 0.0.0.0|::|\[::\]|"") host="$(local_ip)" ;; esac
  printf 'http://%s:%s/%s/' "${host}" "${port}" "${URL_PREFIX}"
}

# 当前可用的 GitHub 凭据（有 token 时只走 API，绝不把 Authorization 发给镜像或代理）。
github_token_value() {
  printf '%s' "${GITHUB_TOKEN:-${GH_TOKEN:-}}"
}

# GitHub Release 资产（二进制、sing-box 压缩包）的下载前缀。国内镜像模式下默认
# 走 gh-proxy：它与 GitHub 是同一个 URL，下载后仍按 SHA-256 逐字节校验，代理返回
# 任何非预期内容都会被拒绝。
init_release_sources() {
  if [ -z "${GH_PROXY_BASE}" ] && [ -n "${RELEASE_MIRROR_BASE}" ]; then
    GH_PROXY_BASE="https://gh-proxy.com/"
  fi
  case "${RELEASE_MIRROR_BASE}" in
    '') ;;
    https://*)
      printf '%s' "${RELEASE_MIRROR_BASE}" | grep -Eq '^https://[A-Za-z0-9:/?&=._%+#~@-]+$' \
        || die "CAKEBOX_RELEASE_MIRROR_BASE 包含不安全字符"
      ;;
    *) die "CAKEBOX_RELEASE_MIRROR_BASE 必须使用 https://" ;;
  esac
  case "${GH_PROXY_BASE}" in
    '') ;;
    https://*)
      printf '%s' "${GH_PROXY_BASE}" | grep -Eq '^https://[A-Za-z0-9:/?&=._%+#~@-]+$' \
        || die "CAKEBOX_GH_PROXY_BASE 包含不安全字符"
      ;;
    *) die "CAKEBOX_GH_PROXY_BASE 必须使用 https://" ;;
  esac
  case "${INSTALLER_ANCHOR_REF}" in
    ''|*[!0-9A-Fa-f]*) die "CAKEBOX_INSTALLER_ANCHOR_REF 必须是十六进制提交号" ;;
  esac
  case "${ALLOW_PRERELEASE}" in
    0|1) ;;
    *) die "CAKEBOX_ALLOW_PRERELEASE 只能是 0 或 1：${ALLOW_PRERELEASE}" ;;
  esac
}

# 单个 URL 的下载封装：GitHub API 端点额外带上 raw Accept 与凭据。
download_url_to() {
  local url="$1" dst="$2" token
  local args=(-fL --connect-timeout 8 --max-time 600 --retry 2 --retry-delay 1)
  token="$(github_token_value)"
  if [[ "${url}" == https://api.github.com/* ]]; then
    args+=(-H "Accept: application/vnd.github.raw")
    [ -z "${token}" ] || args+=(-H "Authorization: Bearer ${token}")
  fi
  curl "${args[@]}" "${url}" -o "${dst}"
}

github_api_get() {
  local url="$1" token
  token="$(github_token_value)"
  if [ -n "${token}" ]; then
    curl -fsSL -H "Authorization: Bearer ${token}" "${url}"
  else
    curl -fsSL "${url}"
  fi
}

# 发布仓库文件的候选来源，按顺序尝试：
#   1. 国内发布镜像（镜像优先，国内服务器可达）
#   2. raw.githubusercontent.com
#   3. api.github.com（无 token 时才作为最后一档；有 token 时只走这一档）
# 传了 expected 时逐个候选逐字节校验，不匹配就换下一个源——镜像、raw、API
# 三者都不被额外信任，最终写入的必须是摘要匹配的那一份。
download_repo_file() {
  local path="$1" dst="$2" expected="${3:-}" url status=0 token
  local part="${dst}.repo-download.$$"
  local urls=()
  token="$(github_token_value)"
  if [ -n "${token}" ]; then
    urls+=("https://api.github.com/repos/${RELEASE_REPO}/contents/${path}?ref=${RELEASE_BRANCH}")
  else
    [ -z "${RELEASE_MIRROR_BASE}" ] || urls+=("${RELEASE_MIRROR_BASE%/}/${path}")
    urls+=("https://raw.githubusercontent.com/${RELEASE_REPO}/${RELEASE_BRANCH}/${path}")
    urls+=("https://api.github.com/repos/${RELEASE_REPO}/contents/${path}?ref=${RELEASE_BRANCH}")
  fi
  for url in "${urls[@]}"; do
    rm -f -- "${part}"
    status=0
    if ! download_url_to "${url}" "${part}"; then
      status=1
    elif [ -n "${expected}" ] \
      && [ "$(sha256_file "${part}" 2>/dev/null || true)" != "${expected}" ]; then
      warn "下载源返回的文件校验不匹配，丢弃并尝试下一个下载源"
      status=1
    fi
    if [ "${status}" -eq 0 ]; then
      mv -f -- "${part}" "${dst}" || return 1
      return 0
    fi
  done
  rm -f -- "${part}"
  return 1
}

# GitHub Release 资产的候选 URL：国内镜像模式下先走代理前缀（gh-proxy 与 GitHub 是
# 同一个 URL），再回落直连。代理只负责可达性，摘要校验在 download_release_file 里做。
release_url_candidates() {
  local url="$1"
  if [ -n "${GH_PROXY_BASE}" ]; then
    printf '%s\n' "${GH_PROXY_BASE%/}/${url}"
  fi
  printf '%s\n' "${url}"
}

# 下载 GitHub Release 资产（cakebox 二进制、sing-box 压缩包）。逐个候选尝试，curl
# 失败或摘要不匹配就换下一个：代理返回的任何非预期内容都不会落地。
download_release_file() {
  local url="$1" dst="$2" expected="${3:-}" label="${4:-下载文件}" candidate status=0
  local part="${dst}.release-download.$$"
  while IFS= read -r candidate; do
    [ -n "${candidate}" ] || continue
    rm -f -- "${part}"
    status=0
    download_url_to "${candidate}" "${part}" || status=1
    if [ "${status}" -eq 0 ] && [ -n "${expected}" ] \
      && [ "$(sha256_file "${part}" 2>/dev/null || true)" != "${expected}" ]; then
      warn "${label}下载源返回的文件校验不匹配，丢弃并尝试下一个下载源"
      status=1
    fi
    if [ "${status}" -eq 0 ]; then
      mv -f -- "${part}" "${dst}" || return 1
      return 0
    fi
  done < <(release_url_candidates "${url}")
  rm -f -- "${part}"
  return 1
}

# 发布仓库里当前平台目录的状态。三种结果必须分开，因为处置方式完全不同：
#   ok          —— 目录存在，可以继续枚举资产名；
#   missing     —— HTTP 404：该 CPU 架构**没有**官方发布。这是永久性的，重试或换网络
#                  都不会改变结果，只能换来源（自编译 / 自定义下载 / 换 amd64 主机）；
#   unreachable —— 网络不可达、超时、限流或 5xx：瞬时故障，可以稍后重试。
# 旧实现把这三件事混进一个命令替换里：asset_name_for_version 的 die 只结束了子 shell，
# 调用方紧接着又按「GitHub API 不可达」重复 die 一次，用户同时看到 curl 的 404 和一句
# 错误的限流提示，无法判断真正的失败原因（Armbian/aarch64 装机实测）。
# 锚点提交的清单：国内镜像按不可变提交取内容，不受分支清单缓存影响。国内服务器通常访问
# 不到 api.github.com，这个来源是「没有外网也要拿到至少锚点当时最新版」的最后一道兜底。
sums_lookup_mirror_anchor() {
  local dst="$1" base
  [ -n "${INSTALLER_ANCHOR_REF}" ] || return 1
  [ -n "${RELEASE_MIRROR_BASE}" ] || return 1
  case "${RELEASE_MIRROR_BASE}" in
    *@*) ;;
    *) return 1 ;;
  esac
  command -v curl >/dev/null 2>&1 || return 1
  base="${RELEASE_MIRROR_BASE%/}"
  base="${base%@*}"
  download_url_to "${base}@${INSTALLER_ANCHOR_REF}/${RELEASE_SUMS_PATH}" "${dst}" 2>/dev/null || return 1
  [ -s "${dst}" ]
}

# 国内镜像对 `@分支`（如 @main）的清单存在缓存窗口（stale-while-revalidate 以小时计）。
# 清单落后时「最新稳定版」会被静默解析成上一个版本，甚至查不到目标版本的校验值，而下载与
# 校验都会成功，所以不会触发任何回退。下面几个函数只解决这一件事：镜像清单缺失或落后时
# best-effort 再要一份 GitHub 清单；拿不到（无外网、超时、限流）就维持镜像结果。
sums_lookup_github() {
  local dst="$1" url
  command -v curl >/dev/null 2>&1 || return 1
  for url in \
    "https://raw.githubusercontent.com/${RELEASE_REPO}/${RELEASE_BRANCH}/${RELEASE_SUMS_PATH}" \
    "https://api.github.com/repos/${RELEASE_REPO}/contents/${RELEASE_SUMS_PATH}?ref=${RELEASE_BRANCH}"; do
    if download_url_to "${url}" "${dst}" 2>/dev/null; then
      [ ! -s "${dst}" ] || return 0
    fi
  done
  return 1
}

# 只有「清单取自国内镜像、且没有 GitHub token」时才需要上面那份兜底。
sums_mirror_may_be_stale() {
  [ -n "${RELEASE_MIRROR_BASE}" ] && [ -z "${GITHUB_TOKEN:-}" ] && [ -z "${GH_TOKEN:-}" ]
}

# 从清单里取某个资产的校验值；缺失或不是 64 位十六进制时输出空串。
sums_sha256_for() {
  local sums_file="$1" asset_path="$2" expected
  expected="$(awk -v wanted="${asset_path}" '$2 == wanted { print $1; exit }' "${sums_file}" 2>/dev/null || true)"
  expected="$(printf '%s' "${expected}" | tr 'A-F' 'a-f')"
  if [ "${#expected}" -ne 64 ] || [[ "${expected}" == *[!0-9a-f]* ]]; then
    return 0
  fi
  printf '%s' "${expected}"
}

# 从一份 SHA256SUMS 里挑出该平台的最新版本资产名；没有可选项时返回非 0。
latest_asset_from_sums() {
  local sums_file="$1" prefix="$2" names name=""
  [ -s "${sums_file}" ] || return 1
  names="$(awk -v platform="${RELEASE_PLATFORM}/" '
    index($2, platform) == 1 {
      name = $2
      sub(/^.*\//, "", name)
      print name
    }
  ' "${sums_file}" 2>/dev/null || true)"
  [ -n "${names}" ] || return 1
  if [ "${ALLOW_PRERELEASE}" = "1" ]; then
    name="$(printf '%s\n' "${names}" \
      | grep -E "^${prefix}-[0-9][0-9A-Za-z._-]*-${RELEASE_PLATFORM}$" \
      | sort -V \
      | tail -n 1 || true)"
  else
    name="$(printf '%s\n' "${names}" \
      | grep -E "^${prefix}-[0-9]+\.[0-9]+\.[0-9]+-${RELEASE_PLATFORM}$" \
      | sort -V \
      | tail -n 1 || true)"
  fi
  [ -n "${name}" ] || return 1
  printf '%s' "${name}"
}

# 候选版本是否比当前版本更新（入参是资产名，sort -V 直接按内嵌版本号比较）。
version_is_newer() {
  local candidate="$1" current="$2"
  [ "${candidate}" != "${current}" ] || return 1
  [ "$(printf '%s\n%s\n' "${current}" "${candidate}" | sort -V | tail -n 1)" = "${candidate}" ]
}

# 发布清单里到底有没有当前平台的官方资产。国内镜像可达时这条路径完全不依赖
# api.github.com；下载成功但没有该平台条目就是权威的 missing，不能退化成
# 「网络不可达」的瞬时故障提示。
platform_state_from_sums() {
  local sums_file name
  sums_file="$(mktemp "${TMPDIR:-/tmp}/cakebox-sums.XXXXXX")" || return 1
  if ! download_repo_file "${RELEASE_SUMS_PATH}" "${sums_file}"; then
    rm -f -- "${sums_file}"
    return 1
  fi
  name="$(latest_asset_from_sums "${sums_file}" cakebox || true)"
  rm -f -- "${sums_file}"
  if [ -n "${name}" ]; then printf 'ok'; else printf 'missing'; fi
}

release_platform_state() {
  local url="https://api.github.com/repos/${RELEASE_REPO}/contents/${RELEASE_PLATFORM}?ref=${RELEASE_BRANCH}"
  local args=(-s -o /dev/null -w '%{http_code}' --connect-timeout 10 --max-time 30)
  local status=""
  # 国内镜像优先：拿到清单就能判定，不需要 api.github.com。
  if [ -n "${RELEASE_MIRROR_BASE}" ]; then
    status="$(platform_state_from_sums 2>/dev/null || true)"
    [ -z "${status}" ] || { printf '%s' "${status}"; return 0; }
  fi
  if [ -n "${GITHUB_TOKEN:-}" ]; then
    args+=(-H "Authorization: Bearer ${GITHUB_TOKEN}")
  elif [ -n "${GH_TOKEN:-}" ]; then
    args+=(-H "Authorization: Bearer ${GH_TOKEN}")
  fi
  status="$(curl "${args[@]}" "${url}" 2>/dev/null)" || status=""
  case "${status}" in
    200) printf 'ok' ;;
    404) printf 'missing' ;;
    *) printf 'unreachable' ;;
  esac
}

can_build_from_source() {
  [ -f "${SOURCE_ROOT}/Cargo.toml" ] && command -v cargo >/dev/null 2>&1
}

# 只有「官方 Release 下载」这一条路时才把平台缺失/不可达当致命错误；源码或自定义
# 来源可用时留给 download_* 返回 1 回退，不能在这里终止。
uses_official_release_download() {
  [ -z "${CAKEBOX_BIN_SOURCE:-}" ] && [ -z "${CAKEBOX_DOWNLOAD_URL:-}" ] && can_download_release
}

# 平台没有官方发布时的统一提示：fail-closed，并且只说这一件事。
die_no_release_for_platform() {
  local prefix="$1"
  printf '%s\n' "${red}错误:${reset} ${RELEASE_REPO} 没有 ${RELEASE_PLATFORM} 平台的 ${prefix} 发布文件" >&2
  printf '%s\n' "       本机平台: $(uname -s)/$(uname -m)；发布目录: https://github.com/${RELEASE_REPO}/tree/${RELEASE_BRANCH}/${RELEASE_PLATFORM}" >&2
  printf '%s\n' "       该 CPU 架构目前没有官方预编译产物，重试或换网络都不会改变结果。可选用:" >&2
  printf '%s\n' "         1. 改用官方已有产物的主机（linux-amd64 / linux-arm64）；" >&2
  printf '%s\n' "         2. 自行编译后指定本地产物：" >&2
  printf '%s\n' "            sudo CAKEBOX_BIN_SOURCE=/path/to/cakebox bash install.sh install" >&2
  printf '%s\n' "         3. 指向其它已发布该架构的来源（须同时给出 SHA-256）：" >&2
  printf '%s\n' "            CAKEBOX_DOWNLOAD_URL=https://... CAKEBOX_DOWNLOAD_SHA256=<64hex>" >&2
  exit 1
}

# 官方 Release 是唯一可用来源时，先确认平台目录存在再动手，否则会在装好主程序后
# 卡在混淆组件，留下半成品安装（is_installed 会把下次安装挡在「已安装」上）。
require_release_platform_available() {
  local prefix="$1" state
  state="$(release_platform_state)"
  case "${state}" in
    missing) die_no_release_for_platform "${prefix}" ;;
    unreachable)
      die "无法访问 GitHub API（网络不可达或已限流），无法确认 ${prefix} 的 ${RELEASE_PLATFORM} 发布资产；请稍后重试、指定 CAKEBOX_VERSION，或改用 CAKEBOX_DOWNLOAD_URL"
      ;;
  esac
}

# 返回 0 并输出资产名；无法解析时返回 1（不 die）。诊断信息由调用方依据
# release_platform_state 给出——命令替换是子 shell，在这里 die 只会静默结束子 shell
# 并让调用方重复报错。
asset_name_for_version() {
  local prefix="$1"
  if [ "${RELEASE_TAG}" != "latest" ]; then
    printf '%s-%s-%s' "${prefix}" "${RELEASE_TAG#v}" "${RELEASE_PLATFORM}"
    return 0
  fi
  command -v curl >/dev/null 2>&1 || return 1
  local name listing sums_file github_file github_name anchor_file anchor_name
  # 清单优先：国内镜像可达时完全不依赖 api.github.com（国内服务器常态）。
  sums_file="$(mktemp "${TMPDIR:-/tmp}/cakebox-assets.XXXXXX")" || return 1
  if download_repo_file "${RELEASE_SUMS_PATH}" "${sums_file}"; then
    name="$(latest_asset_from_sums "${sums_file}" "${prefix}" || true)"
    rm -f -- "${sums_file}"
    if [ -n "${name}" ]; then
      # 镜像清单落后时按 GitHub 清单里更新的版本走；下载路径仍是镜像优先。
      if sums_mirror_may_be_stale; then
        github_file="$(mktemp "${TMPDIR:-/tmp}/cakebox-GitHub-SHA256SUMS.XXXXXX")"
        if sums_lookup_github "${github_file}"; then
          github_name="$(latest_asset_from_sums "${github_file}" "${prefix}" || true)"
          if [ -n "${github_name}" ] && version_is_newer "${github_name}" "${name}"; then
            printf '%s\n' "${yellow}注意:${reset} 国内镜像的发布清单尚未刷新（镜像最新 ${name}，GitHub 最新 ${github_name}），已按 GitHub 清单选择版本；下载仍优先使用国内镜像" >&2
            name="${github_name}"
          fi
        fi
        rm -f -- "${github_file}"
        # 国内服务器通常访问不到 api.github.com，锚点提交的不可变清单是这一侧的兜底。
        anchor_file="$(mktemp "${TMPDIR:-/tmp}/cakebox-Anchor-SHA256SUMS.XXXXXX")"
        if sums_lookup_mirror_anchor "${anchor_file}"; then
          anchor_name="$(latest_asset_from_sums "${anchor_file}" "${prefix}" || true)"
          if [ -n "${anchor_name}" ] && version_is_newer "${anchor_name}" "${name}"; then
            printf '%s\n' "${yellow}注意:${reset} 国内镜像的分支清单尚未刷新（镜像最新 ${name}，锚点提交清单最新 ${anchor_name}），已按锚点清单选择版本；下载仍优先使用国内镜像" >&2
            name="${anchor_name}"
          fi
        fi
        rm -f -- "${anchor_file}"
      fi
      printf '%s' "${name}"
      return 0
    fi
  else
    rm -f -- "${sums_file}"
  fi
  # 兜底：清单不可得时按 GitHub 目录列表解析。
  listing="$(github_api_get "https://api.github.com/repos/${RELEASE_REPO}/contents/${RELEASE_PLATFORM}?ref=${RELEASE_BRANCH}" 2>/dev/null)" || listing=""
  name="$(printf '%s\n' "${listing}" \
    | sed -n 's/.*"name"[[:space:]]*:[[:space:]]*"\([^"]*\)".*/\1/p' \
    | grep -E "^${prefix}-[0-9][0-9A-Za-z._-]*-${RELEASE_PLATFORM}$" \
    | sort -V \
    | tail -n 1)"
  [ -n "${name}" ] || return 1
  printf '%s' "${name}"
}

ensure_dirs() {
  need_root
  reject_space_path
  mkdir -p "${INSTALL_DIR}" "${STATE_DIR}" "${LOG_DIR}" "${BACKUP_DIR}"
  chmod 700 "${INSTALL_DIR}" "${STATE_DIR}" "${LOG_DIR}" "${BACKUP_DIR}"
}

migrate_legacy_account() {
  local account_file="${STATE_DIR}/account.json"
  local legacy_dir legacy_account
  if [ -s "${account_file}" ]; then
    return 0
  fi
  for legacy_dir in "/root/.cakebox" "${HOME}/.cakebox"; do
    legacy_account="${legacy_dir}/account.json"
    if [ -s "${legacy_account}" ]; then
      cp -a "${legacy_account}" "${account_file}"
      chmod 600 "${account_file}"
      ok "已从 ${legacy_account} 迁移管理员账户到 ${account_file}"
      return 0
    fi
  done
}

ensure_web_token() {
  local token_file="${STATE_DIR}/web-token"
  if [ -n "${WEB_TOKEN}" ]; then
    printf '%s\n' "${WEB_TOKEN}" > "${token_file}"
    chmod 600 "${token_file}"
    return
  fi
  if [ ! -s "${token_file}" ]; then
    random_secret > "${token_file}"
    chmod 600 "${token_file}"
  fi
}

build_cakebox_binary() {
  [ -f "${SOURCE_ROOT}/Cargo.toml" ] || die "当前脚本不在源码仓库内；请设置 CAKEBOX_BIN_SOURCE 或 CAKEBOX_DOWNLOAD_URL"
  command -v cargo >/dev/null 2>&1 || die "缺少 cargo，无法从源码构建"
  log "构建 cakebox release 二进制"
  if [ -n "${BUILD_FEATURES}" ]; then
    cargo build --release -p cakebox --features "${BUILD_FEATURES}"
  else
    cargo build --release -p cakebox
  fi
}


build_binaries() {
  build_cakebox_binary
}

# 注意：本函数被 `if download_cakebox; then` 调用，而 bash 规定「函数在 -e 被忽略
# 的上下文中执行时，其内部所有命令均不受 -e 影响」。因此这里**不能**依赖
# `set -Eeuo pipefail` 兜底，每一步都必须显式判错——此前正是因为漏了这一点，
# curl 失败、asset 解析失败、install 失败全部被吞掉后仍走到 `return 0`，
# 调用方照常打印「已安装下载的二进制」。
#
# `return 1` 的语义被保留为「本平台没有可下载的 release，请回退源码构建」；
# 真正的失败一律 `die`，绝不静默降级到旧二进制（CakeBox 与 HashCake 必须同批
# 部署，静默留用旧版会造成协议不兼容）。
download_cakebox() {
  local url="${CAKEBOX_DOWNLOAD_URL:-}"
  command -v curl >/dev/null 2>&1 || die "缺少 curl，无法下载 CAKEBOX_DOWNLOAD_URL"
  local candidate="${BIN_PATH}.download"
  rm -f -- "${candidate}"
  if [ -z "${url}" ]; then
    can_download_release || return 1
    local asset expected
    resolve_release_asset cakebox || return 1
    asset="${RELEASE_ASSET}"
    log "下载 cakebox 二进制：github.com/${RELEASE_REPO}/${RELEASE_PLATFORM}/${asset}"
    # `$( )` 是子 shell，被调函数里的 `die` 只结束子 shell、结束不了安装器，
    # 所以这里必须显式接住退出码。具体原因（SHA256SUMS 取不到 / 无该条目）
    # 已由子 shell 打到 stderr。先取摘要再下载：期望值都拿不到就不必浪费带宽。
    expected="$(repo_asset_sha256 "${RELEASE_PLATFORM}/${asset}")" \
      || die "无法取得 cakebox 二进制的官方 SHA-256，已拒绝安装未经校验的二进制"
    # 把 expected 交给 download_repo_file：镜像/raw/API 三个候选逐个校验，只有摘要
    # 匹配的那一份会被保留，镜像返回被篡改或过期的内容不会落地。
    if ! download_repo_file "${RELEASE_PLATFORM}/${asset}" "${candidate}" "${expected}"; then
      rm -f -- "${candidate}"
      die "下载 cakebox 二进制失败：${RELEASE_PLATFORM}/${asset}"
    fi
    require_file_sha256 "${candidate}" "${expected}" "cakebox 二进制" >/dev/null
  else
    log "下载 cakebox 二进制：${url}"
    if ! curl -fL "${url}" -o "${candidate}"; then
      rm -f -- "${candidate}"
      die "下载 cakebox 二进制失败：${url}"
    fi
    if [ -n "${CAKEBOX_DOWNLOAD_SHA256:-}" ]; then
      require_file_sha256 "${candidate}" "${CAKEBOX_DOWNLOAD_SHA256}" "cakebox 二进制" >/dev/null
    else
      log "警告：CAKEBOX_DOWNLOAD_URL 指向自定义来源且未提供 CAKEBOX_DOWNLOAD_SHA256，跳过完整性校验"
    fi
  fi
  if ! install -m 0755 "${candidate}" "${BIN_PATH}"; then
    rm -f -- "${candidate}"
    die "安装 cakebox 二进制到 ${BIN_PATH} 失败"
  fi
  rm -f -- "${candidate}"
  return 0
}

# 解析官方 Release 资产名到全局 RELEASE_ASSET。
#
# 失败时必须按 release_platform_state 的结果分开诊断：目录 404 是「该 CPU 架构没有
# 官方发布」（永久性），网络失败是「稍后重试」。旧实现两种情况共用一句「GitHub API
# 不可达或已限流」，Armbian/aarch64 用户因此看到 curl 的 404 加一句错误的限流提示。
#
# 诊断必须在**调用方**做：命令替换是子 shell，里面的 die 只结束子 shell，传不出来。
resolve_release_asset() {
  local prefix="$1" state
  RELEASE_ASSET=""
  if RELEASE_ASSET="$(asset_name_for_version "${prefix}")" && [ -n "${RELEASE_ASSET}" ]; then
    return 0
  fi
  RELEASE_ASSET=""
  state="$(release_platform_state)"
  case "${state}" in
    missing)
      can_build_from_source || die_no_release_for_platform "${prefix}"
      warn "${RELEASE_REPO}/${RELEASE_PLATFORM} 没有 ${prefix} 的官方发布文件；改为从源码构建"
      return 1
      ;;
    ok)
      die "${RELEASE_REPO}/${RELEASE_PLATFORM} 目录里没有 ${prefix} 的发布文件；请稍后重试或指定 CAKEBOX_VERSION"
      ;;
    *)
      die "无法解析 ${prefix} 发布资产名（GitHub API 不可达或已限流），请稍后重试或指定 CAKEBOX_VERSION"
      ;;
  esac
}



install_binary() {
  init_release_platform
  local src="${CAKEBOX_BIN_SOURCE:-}"
  if [ -n "${src}" ]; then
    [ -x "${src}" ] || die "CAKEBOX_BIN_SOURCE 不存在或不可执行：${src}"
    install -m 0755 "${src}" "${BIN_PATH}"
    ok "已安装二进制 ${BIN_PATH}"
    return
  fi

  # 官方 Release 是唯一来源时，先把「本平台到底有没有发布」问清楚再动手写任何文件。
  # 否则一旦只是缺 linux-arm64 目录，就会走到 download_* 的 return 1，最终以「不在源码
  # 仓库内」这类与真正原因无关的信息收场。这里 fail-closed，并给出可操作的替代方案。
  if uses_official_release_download && ! can_build_from_source; then
    require_release_platform_available cakebox
  fi

  if download_cakebox; then
    ok "已安装下载的二进制 ${BIN_PATH}"
    return
  fi

  build_binaries
  install -m 0755 "${SOURCE_ROOT}/target/release/cakebox" "${BIN_PATH}"
  ok "已安装二进制 ${BIN_PATH}"
}

singbox_arch() {
  case "$(uname -m)" in
    x86_64|amd64) printf 'amd64' ;;
    aarch64|arm64) printf 'arm64' ;;
    armv7l|armv7) printf 'armv7' ;;
    *) die "暂不支持的 CPU 架构：$(uname -m)" ;;
  esac
}

validate_sidecar_version_value() {
  local version="$1"
  if [[ ! "${version}" =~ ^[0-9]+\.[0-9]+\.[0-9]+([-+][0-9A-Za-z.-]+)?$ ]]; then
    die "SING_BOX_VERSION 格式无效：${version}"
  fi
}

validate_sha256_value() {
  local digest="$1" label="${2:-SHA-256}"
  [[ "${digest}" =~ ^[0-9A-Fa-f]{64}$ ]] \
    || die "${label} SHA-256 格式无效：${digest:-<空>}"
}

normalize_sha256_value() {
  local digest="$1" label="${2:-SHA-256}"
  validate_sha256_value "${digest}" "${label}"
  printf '%s' "${digest}" | tr 'A-F' 'a-f'
}

json_string_field() {
  local json="$1" key="$2" value
  value="$(printf '%s\n' "${json}" | sed -n "s/.*\"${key}\"[[:space:]]*:[[:space:]]*\"\([^\"]*\)\".*/\1/p")"
  [ -n "${value}" ] || die "sidecar requirement JSON 缺少字符串字段：${key}"
  printf '%s' "${value}"
}

json_u32_field() {
  local json="$1" key="$2" value
  value="$(printf '%s\n' "${json}" | sed -n "s/.*\"${key}\"[[:space:]]*:[[:space:]]*\([0-9][0-9]*\).*/\1/p")"
  [ -n "${value}" ] || die "sidecar requirement JSON 缺少整数字段：${key}"
  printf '%s' "${value}"
}

resolve_sidecar_requirement() {
  local schema detected_platform
  [ -x "${BIN_PATH}" ] \
    || die "CakeBox 二进制尚未安装，无法确定 sidecar 完整性要求：${BIN_PATH}"
  # 失败时把二进制的真实报错带出来：最常见的两类原因是 GLIBC 过旧（例如
  # Ubuntu 20.04 / glibc 2.31，而 arm64 发布包要求 2.32+）与文件系统不支持
  # O_TMPFILE。只说「无法读取 requirement」会让用户误以为安装器坏了。
  local requirement_err
  if ! SIDECAR_REQUIREMENT_JSON="$("${BIN_PATH}" sidecar-requirement 2>&1)"; then
    requirement_err="${SIDECAR_REQUIREMENT_JSON}"
    SIDECAR_REQUIREMENT_JSON=""
    case "${requirement_err}" in
      *GLIBC_*)
        die "无法运行已安装的 CakeBox：${BIN_PATH}
系统 GLIBC 过旧，不满足本发布包要求（Ubuntu 22.04+ / Debian 12+）。
原始错误：${requirement_err}" ;;
      *O_TMPFILE*|*"Operation not supported"*)
        die "无法运行已安装的 CakeBox：${BIN_PATH}
当前文件系统不支持 O_TMPFILE，请把安装目录放到 ext4/xfs 本地磁盘。
原始错误：${requirement_err}" ;;
      *)
        die "无法从已安装的 CakeBox 读取 sidecar requirement：${BIN_PATH}
原始错误：${requirement_err}" ;;
    esac
  fi
  schema="$(json_u32_field "${SIDECAR_REQUIREMENT_JSON}" schema_version)"
  [ "${schema}" = "1" ] || die "不支持的 sidecar requirement schema：${schema}"

  local required
  required="$(json_string_field "${SIDECAR_REQUIREMENT_JSON}" version)"
  SIDECAR_PLATFORM="$(json_string_field "${SIDECAR_REQUIREMENT_JSON}" platform)"
  SIDECAR_ARCHIVE_NAME="$(json_string_field "${SIDECAR_REQUIREMENT_JSON}" archive_name)"
  OFFICIAL_SIDECAR_ARCHIVE_SHA256="$(normalize_sha256_value \
    "$(json_string_field "${SIDECAR_REQUIREMENT_JSON}" archive_sha256)" "官方 archive")"
  OFFICIAL_SIDECAR_BIN_SHA256="$(normalize_sha256_value \
    "$(json_string_field "${SIDECAR_REQUIREMENT_JSON}" binary_sha256)" "官方 binary")"

  validate_sidecar_version_value "${required}"
  case "${SIDECAR_PLATFORM}" in
    linux-amd64|linux-arm64|linux-armv7) ;;
    *) die "CakeBox requirement 平台不适用于 Linux 安装器：${SIDECAR_PLATFORM}" ;;
  esac
  case "${SIDECAR_ARCHIVE_NAME}" in
    ""|*/*|*..*) die "sidecar archive_name 不安全：${SIDECAR_ARCHIVE_NAME}" ;;
  esac
  [ "${SIDECAR_ARCHIVE_NAME}" = "sing-box-${required}-${SIDECAR_PLATFORM}.tar.gz" ] \
    || die "sidecar archive_name 与版本/平台不一致：${SIDECAR_ARCHIVE_NAME}"
  if detected_platform="$(detect_release_platform 2>/dev/null)"; then
    [ "${SIDECAR_PLATFORM}" = "${detected_platform}" ] \
      || die "CakeBox requirement 平台 ${SIDECAR_PLATFORM} 与当前主机 ${detected_platform} 不一致"
  elif [ "$(uname -s)" = "Linux" ]; then
    die "暂不支持的 sidecar 安装平台：$(uname -s)/$(uname -m)"
  fi
  if [ -n "${SING_BOX_VERSION}" ] && [ "${SING_BOX_VERSION}" != "${required}" ]; then
    die "SING_BOX_VERSION=${SING_BOX_VERSION} 与当前 CakeBox 要求 ${required} 不一致；请使用匹配的同批发布"
  fi
  SING_BOX_VERSION="${required}"
}

resolve_sidecar_version_requirement() {
  resolve_sidecar_requirement
}

sha256_file() {
  local path="$1" digest
  [ -f "${path}" ] || return 1
  if command -v sha256sum >/dev/null 2>&1; then
    digest="$(sha256sum "${path}" | awk '{print $1}')" || return 1
  elif command -v shasum >/dev/null 2>&1; then
    digest="$(shasum -a 256 "${path}" | awk '{print $1}')" || return 1
  elif command -v openssl >/dev/null 2>&1; then
    digest="$(openssl dgst -sha256 "${path}" | awk '{print $NF}')" || return 1
  else
    die "缺少 sha256sum、shasum 或 openssl，无法校验 sidecar 完整性"
  fi
  normalize_sha256_value "${digest}" "文件"
}

sidecar_version() {
  local binary="$1" output version
  [ -x "${binary}" ] || return 1
  output="$("${binary}" version 2>&1)" || return 1
  version="$(printf '%s\n' "${output}" | awk '$1 == "sing-box" && $2 == "version" && NF == 3 { print $3; exit }')"
  [ -n "${version}" ] || return 1
  printf '%s' "${version}"
}

require_sidecar_version() {
  local binary="$1" label="$2" actual
  validate_sidecar_version_value "${SING_BOX_VERSION}"
  actual="$(sidecar_version "${binary}")" \
    || die "无法识别 ${label} 的 sing-box 版本：${binary}"
  [ "${actual}" = "${SING_BOX_VERSION}" ] \
    || die "${label} 的 sing-box 版本不符合要求：检测到 ${actual}，要求精确为 ${SING_BOX_VERSION}"
}

require_file_sha256() {
  local path="$1" expected="$2" label="$3" actual
  expected="$(normalize_sha256_value "${expected}" "${label}")"
  actual="$(sha256_file "${path}")" || die "无法计算 ${label} 的 SHA-256：${path}"
  [ "${actual}" = "${expected}" ] \
    || die "${label} 的 SHA-256 不受信任：检测到 ${actual}，要求 ${expected}"
  printf '%s' "${actual}"
}

# 从发布仓库根目录的 SHA256SUMS 取出指定资产的期望摘要。
#
# 发布流水线一直在产出这份文件（scripts/prepare-releases.sh 的 write_sha256 生成、
# scripts/publish-releases.sh 提交到仓库根），但 CakeBox 与 CakeHub 的安装器此前
# 从不读取它——第三方 sing-box 被逐字节钉死，自己的二进制反而零校验落地成 root
# 可执行文件。这里补上，并且 **fail-closed**：拿不到 SHA256SUMS 或找不到条目一律
# 中止，绝不「取不到校验值就放行」，否则等于没有校验。
#
# 条目格式由 write_sha256 的 `sed 's#  \./#  #'` 决定，第二列正是
# "<platform>/<asset>"，与这里传入的 asset_path 一致。
repo_asset_sha256() {
  local asset_path="$1" sums_file expected github_file anchor_file
  sums_file="$(mktemp "${TMPDIR:-/tmp}/cakebox-SHA256SUMS.XXXXXX")" \
    || die "无法创建临时文件以下载 SHA256SUMS"
  if ! download_repo_file "${RELEASE_SUMS_PATH}" "${sums_file}"; then
    rm -f -- "${sums_file}"
    die "发布仓库 ${RELEASE_REPO} 缺少可下载的 SHA256SUMS，已拒绝安装未经校验的官方二进制"
  fi
  expected="$(sums_sha256_for "${sums_file}" "${asset_path}")"
  # 镜像清单落后时，本条目的校验值可能在 GitHub/锚点清单里；拿不到新版本就落到
  # 目标版本发布时的清单，仍然 fail-closed（三份清单都没有就报错，绝不放行）。
  if [ -z "${expected}" ] && sums_mirror_may_be_stale; then
    github_file="$(mktemp "${TMPDIR:-/tmp}/cakebox-SHA256SUMS.github.XXXXXX")"
    if sums_lookup_github "${github_file}"; then
      expected="$(sums_sha256_for "${github_file}" "${asset_path}")"
      [ -z "${expected}" ] || printf '%s\n' "${yellow}注意:${reset} 国内镜像的发布清单尚未刷新，${asset_path} 的校验值取自 GitHub" >&2
    fi
    rm -f -- "${github_file}"
    if [ -z "${expected}" ]; then
      anchor_file="$(mktemp "${TMPDIR:-/tmp}/cakebox-SHA256SUMS.anchor.XXXXXX")"
      if sums_lookup_mirror_anchor "${anchor_file}"; then
        expected="$(sums_sha256_for "${anchor_file}" "${asset_path}")"
        [ -z "${expected}" ] || printf '%s\n' "${yellow}注意:${reset} 国内镜像的分支清单尚未刷新，${asset_path} 的校验值取自锚点提交的清单" >&2
      fi
      rm -f -- "${anchor_file}"
    fi
  fi
  rm -f -- "${sums_file}"
  if [ -z "${expected}" ]; then
    die "SHA256SUMS 中缺少 ${asset_path} 的有效校验值，已拒绝安装"
  fi
  printf '%s' "${expected}"
}

validate_sidecar_archive_members() {
  local archive="$1" members member unsafe_type
  members="$(tar -tzf "${archive}")" || die "无法读取 sing-box 压缩包目录：${archive}"
  [ -n "${members}" ] || die "sing-box 压缩包为空：${archive}"
  while IFS= read -r member; do
    case "${member}" in
      ""|/*|..|../*|*/../*|*/..) die "sing-box 压缩包含不安全路径：${member:-<空>}" ;;
    esac
  done <<< "${members}"
  unsafe_type="$(tar -tvzf "${archive}" | awk 'substr($1,1,1) != "-" && substr($1,1,1) != "d" { print substr($1,1,1); exit }')" \
    || die "无法检查 sing-box 压缩包成员类型：${archive}"
  [ -z "${unsafe_type}" ] \
    || die "sing-box 压缩包含 symlink/hardlink 或其它不受支持的成员类型：${unsafe_type}"
}

require_sidecar_binary() {
  local binary="$1" label="$2" expected_sha256="$3"
  # Hash first: never execute an untrusted candidate merely to ask its version.
  require_file_sha256 "${binary}" "${expected_sha256}" "${label}" >/dev/null
  require_sidecar_version "${binary}" "${label}"
}

activate_sidecar_binary() {
  local src="$1" label="$2" expected_sha256="$3" stage
  expected_sha256="$(normalize_sha256_value "${expected_sha256}" "${label}")"
  require_sidecar_binary "${src}" "${label}" "${expected_sha256}" >/dev/null
  mkdir -p "$(dirname "${SIDECAR_PATH}")"

  if [ -e "${SIDECAR_PATH}" ] && [ ! -L "${SIDECAR_PATH}" ] \
    && [ "${src}" -ef "${SIDECAR_PATH}" ]; then
    chmod 0755 "${SIDECAR_PATH}"
    require_sidecar_binary "${SIDECAR_PATH}" "已安装 sidecar" "${expected_sha256}" >/dev/null
    TRUSTED_SIDECAR_SHA256="${expected_sha256}"
    ok "已确认 sidecar ${SIDECAR_PATH}（sing-box ${SING_BOX_VERSION}，SHA-256 ${expected_sha256:0:12}…）"
    return
  fi

  stage="$(mktemp "${SIDECAR_PATH}.new.XXXXXX")" \
    || die "无法为 sidecar 创建同目录暂存文件：${SIDECAR_PATH}"
  if ! install -m 0755 "${src}" "${stage}"; then
    rm -f -- "${stage}"
    die "无法暂存 sidecar：${src}"
  fi
  if ! require_sidecar_binary "${stage}" "sidecar 暂存文件" "${expected_sha256}" >/dev/null 2>&1; then
    rm -f -- "${stage}"
    die "sidecar 暂存后完整性或版本校验失败"
  fi
  if ! mv -f -- "${stage}" "${SIDECAR_PATH}"; then
    rm -f -- "${stage}"
    die "无法原子替换 sidecar：${SIDECAR_PATH}"
  fi
  [ ! -L "${SIDECAR_PATH}" ] || die "最终 sidecar 不能是 symlink：${SIDECAR_PATH}"
  require_sidecar_binary "${SIDECAR_PATH}" "最终 sidecar" "${expected_sha256}" >/dev/null
  TRUSTED_SIDECAR_SHA256="${expected_sha256}"
  ok "已安装 sidecar ${SIDECAR_PATH}（sing-box ${SING_BOX_VERSION}，SHA-256 ${expected_sha256:0:12}…）"
}

try_sidecar_candidate() {
  local src="$1" label="$2" expected_sha256="$3" actual_sha256 actual_version
  [ -x "${src}" ] || return 1
  actual_sha256="$(sha256_file "${src}")" || {
    warn "已忽略无法计算 SHA-256 的 ${label}：${src}"
    return 1
  }
  expected_sha256="$(normalize_sha256_value "${expected_sha256}" "${label}")"
  if [ "${actual_sha256}" != "${expected_sha256}" ]; then
    warn "已忽略 SHA-256 不受信任的 ${label}：${src}（检测到 ${actual_sha256}，要求 ${expected_sha256}）"
    return 1
  fi
  actual_version="$(sidecar_version "${src}")" || {
    warn "已忽略无法识别版本的 ${label}：${src}"
    return 1
  }
  if [ "${actual_version}" != "${SING_BOX_VERSION}" ]; then
    warn "已忽略版本不匹配的 ${label}：${src}（检测到 ${actual_version}，要求 ${SING_BOX_VERSION}）"
    return 1
  fi
  activate_sidecar_binary "${src}" "${label}" "${expected_sha256}"
}

download_sidecar() {
  resolve_sidecar_requirement
  command -v curl >/dev/null 2>&1 || die "缺少 curl，无法下载 sing-box"
  command -v tar >/dev/null 2>&1 || die "缺少 tar，无法解压 sing-box"
  local url tmp archive found expected_archive_sha256 expected_binary_sha256
  if [ -n "${SING_BOX_DOWNLOAD_URL}" ]; then
    [ -n "${SING_BOX_ARCHIVE_SHA256}" ] \
      || die "自定义 SING_BOX_DOWNLOAD_URL 必须同时提供 SING_BOX_ARCHIVE_SHA256"
    url="${SING_BOX_DOWNLOAD_URL}"
    expected_archive_sha256="$(normalize_sha256_value "${SING_BOX_ARCHIVE_SHA256}" "自定义 archive")"
    if [ -n "${SIDECAR_BIN_SHA256}" ]; then
      expected_binary_sha256="$(normalize_sha256_value "${SIDECAR_BIN_SHA256}" "自定义 sidecar")"
    else
      expected_binary_sha256="${OFFICIAL_SIDECAR_BIN_SHA256}"
    fi
  else
    # 官方 GitHub Release 资产：国内镜像模式下经 GH_PROXY_BASE 代理加速，仍然按
    # CakeBox 内置 requirement 的摘要逐字节校验。
    url="https://github.com/SagerNet/sing-box/releases/download/v${SING_BOX_VERSION}/${SIDECAR_ARCHIVE_NAME}"
    expected_archive_sha256="${OFFICIAL_SIDECAR_ARCHIVE_SHA256}"
    expected_binary_sha256="${OFFICIAL_SIDECAR_BIN_SHA256}"
    if [ -n "${SING_BOX_ARCHIVE_SHA256}" ]; then
      [ "$(normalize_sha256_value "${SING_BOX_ARCHIVE_SHA256}" "archive")" = "${expected_archive_sha256}" ] \
        || die "官方下载地址的 SING_BOX_ARCHIVE_SHA256 与 CakeBox 内置 requirement 不一致"
    fi
    if [ -n "${SIDECAR_BIN_SHA256}" ]; then
      [ "$(normalize_sha256_value "${SIDECAR_BIN_SHA256}" "sidecar")" = "${expected_binary_sha256}" ] \
        || die "官方下载地址的 SIDECAR_BIN_SHA256 与 CakeBox 内置 requirement 不一致"
    fi
  fi
  tmp="$(mktemp -d)"
  archive="${tmp}/${SIDECAR_ARCHIVE_NAME}"
  log "下载 sing-box sidecar：${url}"
  if [ -n "${SING_BOX_DOWNLOAD_URL}" ]; then
    download_url_to "${url}" "${archive}" \
      || die "下载 sing-box 失败：${url}"
  else
    download_release_file "${url}" "${archive}" "${expected_archive_sha256}" "sing-box 压缩包" \
      || die "下载 sing-box 失败：${url}"
  fi
  require_file_sha256 "${archive}" "${expected_archive_sha256}" "sing-box 下载压缩包" >/dev/null
  validate_sidecar_archive_members "${archive}"
  tar -xzf "${archive}" -C "${tmp}"
  found="$(find "${tmp}" -type f -name 'sing-box' -print)"
  [ -n "${found}" ] || die "压缩包中没有找到 sing-box"
  case "${found}" in
    *$'\n'*) die "压缩包中发现多个 sing-box，拒绝选择不明确的候选" ;;
  esac
  chmod 0755 "${found}"
  activate_sidecar_binary "${found}" "下载的 sing-box 压缩包" "${expected_binary_sha256}"
  rm -rf "${tmp}"
}

install_sidecar() {
  local src="${SIDECAR_BIN_SOURCE:-}" existing_expected_sha256
  resolve_sidecar_requirement
  if [ -n "${src}" ]; then
    [ -x "${src}" ] || die "SIDECAR_BIN_SOURCE 不存在或不可执行：${src}"
    [ -n "${SIDECAR_BIN_SHA256}" ] \
      || die "显式 SIDECAR_BIN_SOURCE 必须同时提供 SIDECAR_BIN_SHA256"
    local explicit_sha256
    explicit_sha256="$(normalize_sha256_value "${SIDECAR_BIN_SHA256}" "SIDECAR_BIN_SOURCE")"
    # Explicit operator input is authoritative: reject it on mismatch instead
    # of silently falling back to another local binary or a download.
    activate_sidecar_binary "${src}" "SIDECAR_BIN_SOURCE" "${explicit_sha256}"
    return
  fi
  if [ -n "${SING_BOX_DOWNLOAD_URL}" ]; then
    # Explicit download input is authoritative just like SIDECAR_BIN_SOURCE;
    # do not silently keep an already-installed same-version binary.
    download_sidecar
    return
  fi
  existing_expected_sha256="${TRUSTED_SIDECAR_SHA256}"
  if [ -n "${SIDECAR_BIN_SHA256}" ]; then
    existing_expected_sha256="$(normalize_sha256_value "${SIDECAR_BIN_SHA256}" "sidecar")"
    [ "${existing_expected_sha256}" = "${OFFICIAL_SIDECAR_BIN_SHA256}" ] \
      || die "没有 SIDECAR_BIN_SOURCE 或 SING_BOX_DOWNLOAD_URL 时，SIDECAR_BIN_SHA256 只能用于断言官方摘要"
  fi
  if [ -x "${SIDECAR_PATH}" ] && [ -n "${existing_expected_sha256}" ] \
    && try_sidecar_candidate "${SIDECAR_PATH}" "已安装 sidecar" "${existing_expected_sha256}"; then
    return
  fi
  if try_sidecar_candidate "${SOURCE_ROOT}/factory-telemetry-agent" "仓库 sidecar" "${OFFICIAL_SIDECAR_BIN_SHA256}"; then
    return
  fi
  if try_sidecar_candidate "/usr/local/bin/factory-telemetry-agent" "系统 factory-telemetry-agent" "${OFFICIAL_SIDECAR_BIN_SHA256}"; then
    return
  fi
  if try_sidecar_candidate "/usr/local/bin/sing-box" "系统 sing-box" "${OFFICIAL_SIDECAR_BIN_SHA256}"; then
    return
  fi
  download_sidecar
}

ensure_trusted_sidecar_digest() {
  resolve_sidecar_requirement
  local expected="${TRUSTED_SIDECAR_SHA256:-${SIDECAR_BIN_SHA256:-${SAVED_SIDECAR_SHA256:-${OFFICIAL_SIDECAR_BIN_SHA256}}}}"
  expected="$(normalize_sha256_value "${expected}" "运行时 sidecar")"
  require_sidecar_binary "${SIDECAR_PATH}" "最终 sidecar" "${expected}" >/dev/null
  TRUSTED_SIDECAR_SHA256="${expected}"
}

# 参数只接受令牌文件路径；令牌内容通过隐藏终端或兼容环境变量输入。
parse_token_options() {
  while [ "$#" -gt 0 ]; do
    case "$1" in
      --token-file)
        [ "$#" -ge 2 ] && [ -n "$2" ] || die "--token-file 需要文件路径"
        [ -z "${TOKEN_INPUT_FILE}" ] || die "只能指定一个令牌文件"
        TOKEN_INPUT_FILE="$2"
        shift 2
        ;;
      --skip-token) TOKEN_INPUT_SKIP=1; shift ;;
      *) die "不接受明文令牌参数；请使用 --token-file、CAKEBOX_TOKEN_FILE 或隐藏交互输入" ;;
    esac
  done
  [ -z "${TOKEN_INPUT}" ] || [ -z "${TOKEN_INPUT_FILE}" ] \
    || die "CAKEBOX_TOKEN 与令牌文件不能同时使用"
  if [ "${TOKEN_INPUT_SKIP}" = "1" ]; then
    [ -z "${TOKEN_INPUT}${TOKEN_INPUT_FILE}" ] || die "--skip-token 不能与令牌输入同时使用"
  fi
}

has_token_input() {
  [ -n "${TOKEN_INPUT}${TOKEN_INPUT_FILE}" ]
}

collect_token_input() {
  # 不输出令牌，不使用进程替换；错误不能变成“跳过导入”。
  has_token_input && return 0
  [ "${TOKEN_INPUT_SKIP}" != "1" ] || return 1
  local tty_fd
  if { exec {tty_fd}<>/dev/tty; } 2>/dev/null; then
    printf '%s' "粘贴 HashCake 隧道加密令牌（输入不回显；多个用逗号分隔；留空先安装后台）: " >&"${tty_fd}"
    IFS= read -r -s -u "${tty_fd}" TOKEN_INPUT || TOKEN_INPUT=""
    printf '\n' >&"${tty_fd}"
    exec {tty_fd}>&-
  elif [ -t 0 ]; then
    IFS= read -r -s -p "粘贴隧道加密令牌（输入不回显；留空跳过）: " TOKEN_INPUT || TOKEN_INPUT=""
    printf '\n' >&2
  fi
  has_token_input
}

import_selected_token() {
  [ -x "${BIN_PATH}" ] || die "请先安装 cakebox 二进制"
  local flag="--token-stdin"
  [ -z "${TOKEN_INPUT_FILE}" ] || flag="--token-file"
  if ! "${BIN_PATH}" install --help 2>/dev/null | grep -q -- "${flag}"; then
    TOKEN_INPUT=""
    die "当前 CakeBox 不支持安全令牌输入，请先更新到支持 --token-stdin/--token-file 的版本"
  fi
  local status=0
  if [ -n "${TOKEN_INPUT_FILE}" ]; then
    # 二进制检查 owner-only 常规文件、拒绝 symlink 并限制大小；脚本只传路径。
    "${BIN_PATH}" install --state "${STATE_DIR}/state.json" \
      --token-file "${TOKEN_INPUT_FILE}" >/dev/null 2>&1 || status=$?
  else
    builtin printf '%s\n' "${TOKEN_INPUT}" | "${BIN_PATH}" install \
      --state "${STATE_DIR}/state.json" --token-stdin >/dev/null 2>&1 || status=$?
  fi
  TOKEN_INPUT=""
  [ "${status}" -eq 0 ] || die "令牌导入失败；请检查令牌完整性、有效期及版本。令牌文件须是当前用户所有、仅所有者可访问的非符号链接常规文件（不超过 64 KiB）"
  ok "隧道加密令牌已保存；矿机端口将按 HashCake 配置自动同步"
}

install_initial_token() {
  [ ! -s "${STATE_DIR}/state.json" ] || return 0
  if collect_token_input; then
    import_selected_token
  else
    warn "还没有安装隧道加密令牌；先启动后台，请在网页里粘贴隧道加密令牌完成接入"
  fi
}

start_after_token_import() {
  if [ "${START_AFTER_INSTALL}" = "1" ] && [ -f "${SERVICE_FILE}" ] && has_systemd; then
    restart_service
  fi
}

install_token() {
  parse_token_options "$@"
  [ -x "${BIN_PATH}" ] || die "请先安装 cakebox 二进制"
  [ ! -s "${STATE_DIR}/state.json" ] || die "当前已安装隧道加密令牌；如需更换请使用 replace-token"
  collect_token_input || die "没有输入隧道加密令牌"
  import_selected_token
  start_after_token_import
}

replace_token() {
  parse_token_options "$@"
  [ -x "${BIN_PATH}" ] || die "请先安装 cakebox 二进制"
  [ -s "${STATE_DIR}/state.json" ] || die "当前还没有隧道加密令牌；请先使用 install-token"
  if [ "${CONFIRM_REPLACE_TOKEN:-}" != "yes" ]; then
    warn "替换会覆盖现有隧道加密令牌，并重启 CakeBox 接入新配置"
    local confirm="" tty_fd
    if { exec {tty_fd}<>/dev/tty; } 2>/dev/null; then
      printf '%s' "输入 yes 确认替换: " >&"${tty_fd}"
      IFS= read -r -u "${tty_fd}" confirm || confirm=""
      exec {tty_fd}>&-
    elif [ -t 0 ]; then
      IFS= read -r -p "输入 yes 确认替换: " confirm || confirm=""
    else
      die "非交互替换隧道加密令牌需要设置 CONFIRM_REPLACE_TOKEN=yes"
    fi
    [ "${confirm}" = "yes" ] || die "已取消"
  fi
  collect_token_input || die "没有输入新的隧道加密令牌"
  import_selected_token
  start_after_token_import
}

write_service() {
  need_root
  has_systemd || die "当前系统没有可用 systemd，暂不写入服务"
  [ -n "${WEB_BIND}" ] || die "CakeBox Web 监听地址为空"
  URL_PREFIX="$(normalize_url_prefix "${URL_PREFIX}")"
  ensure_trusted_sidecar_digest
  save_install_env

  local miner_args=""
  [ -n "${MINER_LISTEN}" ] && miner_args=" --miner-listen ${MINER_LISTEN}"
  local advertised_args=""
  [ -n "${ADVERTISED_IP}" ] && advertised_args=" --advertised-ip ${ADVERTISED_IP}"
  local prefix_args=""
  [ -n "${URL_PREFIX}" ] && prefix_args=" --url-prefix ${URL_PREFIX}"
  ensure_web_token

  cat > "${SERVICE_FILE}" <<EOF
[Unit]
Description=CakeBox HashCake Tunnel Client
After=network-online.target
Wants=network-online.target

[Service]
Type=simple
WorkingDirectory=${INSTALL_DIR}
ExecStart=${BIN_PATH} run --state ${STATE_DIR}/state.json --sidecar-bin ${SIDECAR_PATH} --sidecar-sha256 ${TRUSTED_SIDECAR_SHA256} --sidecar-config ${STATE_DIR}/sidecar.json --listen-port ${LISTEN_PORT} --web-bind ${WEB_BIND} --web-token-store ${STATE_DIR}/web-token${miner_args}${advertised_args}${prefix_args}
Restart=always
RestartSec=2
TimeoutStopSec=10
KillMode=control-group
LimitNOFILE=1048576
StandardOutput=append:${LOG_DIR}/cakebox.service.log
StandardError=append:${LOG_DIR}/cakebox.err.log

[Install]
WantedBy=multi-user.target
EOF
  systemctl daemon-reload
  ok "已写入 systemd 服务 ${SERVICE_FILE}"
}

# 注册独立于 cakebox.service 的特权网页更新代理（systemd-path）。
# cakebox.service 使用 KillMode=control-group，无法在自身进程组内重启自己；
# 通过独立 oneshot 单元监听 ${STATE_DIR}/upgrade/request.json，可在下载、SHA-256 校验、
# 原子替换、重启与 15 秒稳定性检查全程存活，并在异常时自动回滚到旧版本。
configure_web_updater() {
  [ "${CAKEBOX_ENABLE_WEB_UPDATER:-1}" != "0" ] || return 0
  has_systemd || return 0
  command_exists python3 || { warn "缺少 python3，跳过网页一键更新代理注册"; return 0; }

  local systemd_dir updater_path_file updater_service_file upgrade_dir
  local cached_installer runner_script installer_sha="" tmp_installer=""
  local unit_changed=0 service_tmp path_tmp agent_tmp runner_tmp
  local detected_platform="${RELEASE_PLATFORM:-}"
  if [ -z "${detected_platform}" ]; then
    detected_platform="$(detect_release_platform 2>/dev/null || true)"
  fi
  case "${detected_platform}" in
    linux-amd64|linux-arm64|linux-armv7) ;;
    *)
      warn "当前平台（${detected_platform:-未知}）暂不支持网页一键更新代理，已跳过注册"
      return 0
      ;;
  esac

  systemd_dir="$(dirname -- "${SERVICE_FILE}")"
  updater_path_file="${systemd_dir}/${SERVICE_NAME}-updater.path"
  updater_service_file="${systemd_dir}/${SERVICE_NAME}-updater.service"
  upgrade_dir="${STATE_DIR}/upgrade"
  cached_installer="${INSTALL_DIR}/install.sh"
  runner_script="${INSTALL_DIR}/run-web-upgrade.sh"

  if [ -L "${upgrade_dir}" ]; then
    warn "更新状态目录是符号链接，跳过网页一键更新代理注册：${upgrade_dir}"
    return 0
  fi
  install -d -m 0750 "${upgrade_dir}"
  chown root:root "${upgrade_dir}" 2>/dev/null || true

  if [ -n "${SCRIPT_SOURCE}" ] && [ -f "${SCRIPT_SOURCE}" ] && [ ! -L "${SCRIPT_SOURCE}" ] && [ -r "${SCRIPT_SOURCE}" ]; then
    tmp_installer="$(mktemp "${INSTALL_DIR}/.install.sh.XXXXXX")"
    install -m 0700 "${SCRIPT_SOURCE}" "${tmp_installer}"
    chown root:root "${tmp_installer}" 2>/dev/null || true
    mv -f -- "${tmp_installer}" "${cached_installer}"
  elif command_exists curl; then
    tmp_installer="$(mktemp "${INSTALL_DIR}/.install.sh.XXXXXX")"
    if installer_sha="$(repo_asset_sha256 "install.sh" 2>/dev/null)" \
      && download_repo_file "install.sh" "${tmp_installer}" "${installer_sha}" 2>/dev/null; then
      chmod 0700 "${tmp_installer}"
      chown root:root "${tmp_installer}" 2>/dev/null || true
      mv -f -- "${tmp_installer}" "${cached_installer}"
    else
      rm -f -- "${tmp_installer}"
    fi
  fi
  if [ ! -x "${cached_installer}" ] || [ -L "${cached_installer}" ]; then
    warn "未能缓存本地安装脚本，暂不启用网页一键更新代理"
    return 0
  fi

  runner_tmp="$(mktemp "${INSTALL_DIR}/.run-web-upgrade.XXXXXX")"
  cat > "${runner_tmp}" <<EOF
#!/usr/bin/env bash
set -Eeuo pipefail

SERVICE_NAME='${SERVICE_NAME}'
INSTALL_DIR='${INSTALL_DIR}'
STATE_DIR='${STATE_DIR}'
LOG_DIR='${LOG_DIR}'
BACKUP_DIR='${BACKUP_DIR}'
BIN_PATH='${BIN_PATH}'
RELEASE_REPO='${RELEASE_REPO}'
RELEASE_PLATFORM='${detected_platform}'
CACHED_INSTALLER='${cached_installer}'
EOF
  cat >> "${runner_tmp}" <<'EOF'
UPGRADE_DIR="${STATE_DIR}/upgrade"
REQUEST_FILE="${UPGRADE_DIR}/request.json"
STATUS_FILE="${UPGRADE_DIR}/status.json"
LOCK_FILE="${STATE_DIR}/web-upgrade.lock"
LOG_FILE="${LOG_DIR}/web-upgrade.log"
ROLLBACK_BIN="${BACKUP_DIR}/web-upgrade-rollback.bin"
STABLE_SECS="${CAKEBOX_UPGRADE_STABLE_SECS:-15}"

if command -v flock >/dev/null 2>&1; then
  exec 9>"${LOCK_FILE}"
  flock -n 9 || exit 0
fi

[ -f "${REQUEST_FILE}" ] && [ ! -L "${REQUEST_FILE}" ] || exit 0
[ ! -L "${UPGRADE_DIR}" ] || exit 1

PARSED="$(python3 - "${REQUEST_FILE}" <<'PY'
import json, re, sys
from pathlib import Path

req_path = Path(sys.argv[1])
if req_path.is_symlink() or not req_path.is_file() or req_path.stat().st_size > 32768:
    raise SystemExit("invalid request file")
data = json.loads(req_path.read_text(encoding="utf-8"))
if data.get("schema_version") != 1:
    raise SystemExit("unsupported schema_version")
req_id = str(data.get("request_id", ""))
target = str(data.get("target_version", ""))
current = str(data.get("current_version", ""))
use_mirror = bool(data.get("use_mirror", False))
if not re.fullmatch(r"[A-Za-z0-9_-]{4,64}", req_id):
    raise SystemExit("invalid request_id")
if not re.fullmatch(r"(0|[1-9][0-9]{0,4})\.(0|[1-9][0-9]{0,4})\.(0|[1-9][0-9]{0,4})", target):
    raise SystemExit("invalid target_version")
print(f"{req_id}\t{target}\t{current}\t{'1' if use_mirror else '0'}")
PY
)" || {
  rm -f -- "${REQUEST_FILE}"
  exit 0
}

# 立即消费 request.json，防止 systemd.path 在失败场景下反复触发循环。
rm -f -- "${REQUEST_FILE}"
IFS=$'\t' read -r REQ_ID TARGET_VER FROM_VER USE_MIRROR <<< "${PARSED}"
STARTED_AT="$(date -u +%Y-%m-%dT%H:%M:%SZ)"
mkdir -p "${LOG_DIR}" "${BACKUP_DIR}"
: > "${LOG_FILE}"
chmod 0600 "${LOG_FILE}"

write_status() {
  local state="$1" progress="$2" message="$3" error_msg="${4:-}" finished="${5:-0}"
  python3 - "${STATUS_FILE}" \
    "${REQ_ID}" "${state}" "${progress}" "${FROM_VER}" "${TARGET_VER}" "${USE_MIRROR}" \
    "${STARTED_AT}" "${message}" "${error_msg}" "${finished}" "${LOG_FILE}" <<'PY'
import datetime, json, os, sys, tempfile
from pathlib import Path

(
    status_path_s, req_id, state, progress_s,
    from_ver, target_ver, use_mirror_s, started_at, message, error_msg, finished_s, log_path_s
) = sys.argv[1:13]
status_path = Path(status_path_s)
if status_path.is_symlink() or status_path.parent.is_symlink():
    raise SystemExit(1)

now = datetime.datetime.now(datetime.timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ")
log_tail = []
log_path = Path(log_path_s)
if log_path.is_file():
    lines = log_path.read_text(encoding="utf-8", errors="replace").splitlines()
    log_tail = [line[:280] for line in lines[-35:] if line.strip()]

payload = {
    "schema_version": 1,
    "request_id": req_id,
    "state": state,
    "progress": max(0, min(100, int(progress_s))),
    "from_version": from_ver or None,
    "target_version": target_ver,
    "use_mirror": use_mirror_s == "1",
    "started_at": started_at,
    "updated_at": now,
    "finished_at": now if finished_s == "1" else None,
    "message": message,
    "error": error_msg or None,
    "log_tail": log_tail,
}
fd, tmp_name = tempfile.mkstemp(prefix=".status.json.tmp.", dir=str(status_path.parent))
try:
    with os.fdopen(fd, "w", encoding="utf-8") as fh:
        json.dump(payload, fh, ensure_ascii=False, indent=2)
        fh.write("\n")
        fh.flush()
        os.fsync(fh.fileno())
    os.chmod(tmp_name, 0o640)
    os.replace(tmp_name, status_path)
except Exception:
    try:
        os.unlink(tmp_name)
    except OSError:
        pass
    raise
PY
}

append_log() {
  printf '[%s] %s\n' "$(date -u +%H:%M:%SZ)" "$*" >> "${LOG_FILE}"
}

file_sha256() {
  if command -v sha256sum >/dev/null 2>&1; then
    sha256sum "$1" | awk '{print $1}'
  else
    shasum -a 256 "$1" | awk '{print $1}'
  fi
}

rollback_to_backup() {
  local reason="$1" restore_tmp=""
  append_log "触发自动回滚：${reason}"
  write_status "restarting" 88 "新版本稳定性检查未通过，正在自动回滚至 v${FROM_VER}..." "${reason}" 0
  systemctl stop "${SERVICE_NAME}.service" >/dev/null 2>&1 || true
  if [ -f "${ROLLBACK_BIN}" ] && [ ! -L "${ROLLBACK_BIN}" ]; then
    restore_tmp="$(mktemp "${INSTALL_DIR}/.cakebox-rollback.XXXXXX")"
    cp -f -- "${ROLLBACK_BIN}" "${restore_tmp}"
    chmod 0755 "${restore_tmp}"
    chown root:root "${restore_tmp}" 2>/dev/null || true
    mv -f -- "${restore_tmp}" "${BIN_PATH}"
    systemctl reset-failed "${SERVICE_NAME}.service" >/dev/null 2>&1 || true
    if systemctl start "${SERVICE_NAME}.service" >/dev/null 2>&1 \
      && sleep "${CAKEBOX_UPGRADE_ROLLBACK_WAIT:-2}" \
      && systemctl is-active --quiet "${SERVICE_NAME}.service"; then
      append_log "已成功回滚至旧版本并恢复服务运行"
      write_status "rolled_back" 100 "更新失败，已自动回滚并恢复旧版本运行。" "${reason}" 1
      return 0
    fi
  fi
  append_log "自动回滚未能恢复服务，请立即人工排查"
  write_status "failed" 100 "更新失败且自动回滚未能恢复服务，请检查系统日志。" "${reason}" 1
  return 1
}

if [ ! -x "${BIN_PATH}" ] || [ -L "${BIN_PATH}" ]; then
  write_status "failed" 100 "当前二进制路径无效，已中止更新。" "missing or symlink binary: ${BIN_PATH}" 1
  exit 1
fi

ACTUAL_INSTALLED_VER="$("${BIN_PATH}" --version 2>/dev/null | awk '$1 == "cakebox" && NF == 2 { print $2; exit }' || true)"
if [ -n "${ACTUAL_INSTALLED_VER}" ]; then
  if ! python3 - "${ACTUAL_INSTALLED_VER}" "${TARGET_VER}" <<'PY'
import sys
def parse(v):
    core = v.strip().lstrip("v").split("-", 1)[0]
    parts = [int(x) for x in core.split(".")[:3]]
    while len(parts) < 3:
        parts.append(0)
    return tuple(parts)
raise SystemExit(0 if parse(sys.argv[2]) > parse(sys.argv[1]) else 1)
PY
  then
    append_log "拒绝降级或重复安装：当前实装 ${ACTUAL_INSTALLED_VER}，请求目标 ${TARGET_VER}"
    write_status "failed" 100 "目标版本不高于本机已安装版本，已拒绝执行。" "target ${TARGET_VER} <= installed ${ACTUAL_INSTALLED_VER}" 1
    exit 1
  fi
fi

cp -f -- "${BIN_PATH}" "${ROLLBACK_BIN}"
chmod 0755 "${ROLLBACK_BIN}"
chown root:root "${ROLLBACK_BIN}" 2>/dev/null || true
OLD_SHA="$(file_sha256 "${BIN_PATH}" 2>/dev/null || true)"

append_log "开始在线更新 ${FROM_VER} -> ${TARGET_VER}（mirror=${USE_MIRROR}）"
write_status "downloading" 20 "正在下载 v${TARGET_VER} 并核对 SHA256SUMS 校验和..." "" 0

env_args=(
  "NO_COLOR=1"
  "CAKEBOX_VERSION=v${TARGET_VER}"
  "CAKEBOX_SERVICE=${SERVICE_NAME}"
  "CAKEBOX_HOME=${INSTALL_DIR}"
  "CAKEBOX_STATE_DIR=${STATE_DIR}"
  "CAKEBOX_LOG_DIR=${LOG_DIR}"
  "CAKEBOX_BACKUP_DIR=${BACKUP_DIR}"
  "CAKEBOX_START_AFTER_INSTALL=1"
  "CAKEBOX_ENABLE_WEB_UPDATER=0"
)
if [ "${USE_MIRROR}" = "1" ]; then
  env_args+=(
    "CAKEBOX_RELEASE_MIRROR_BASE=https://cdn.jsdmirror.com/gh/${RELEASE_REPO}@main"
    "CAKEBOX_GH_PROXY_BASE=https://gh-proxy.com/"
  )
fi

set +e
env "${env_args[@]}" bash "${CACHED_INSTALLER}" update >> "${LOG_FILE}" 2>&1 &
UPD_PID=$!
while kill -0 "${UPD_PID}" 2>/dev/null; do
  if grep -q "已写入 systemd 服务" "${LOG_FILE}" 2>/dev/null; then
    write_status "restarting" 82 "新版本已替换完成，正在重启 CakeBox 服务..." "" 0
  elif grep -q "已安装下载的二进制\|已安装二进制" "${LOG_FILE}" 2>/dev/null; then
    write_status "installing" 70 "校验通过，正在替换程序并检查隧道组件..." "" 0
  elif grep -q "校验\|SHA\|sidecar" "${LOG_FILE}" 2>/dev/null; then
    write_status "verifying" 50 "正在校验下载文件摘要与组件兼容性..." "" 0
  fi
  sleep 1
done
wait "${UPD_PID}"
UPD_RC=$?
set -e

if [ "${UPD_RC}" -ne 0 ]; then
  ERR_LINE="$(grep -E '错误:|FAIL' "${LOG_FILE}" | tail -n 1 || true)"
  [ -n "${ERR_LINE}" ] || ERR_LINE="安装脚本退出码 ${UPD_RC}"
  NEW_SHA="$(file_sha256 "${BIN_PATH}" 2>/dev/null || true)"
  if [ -n "${OLD_SHA}" ] && [ "${NEW_SHA}" = "${OLD_SHA}" ] && systemctl is-active --quiet "${SERVICE_NAME}.service"; then
    append_log "下载或校验阶段中止，旧版本保持在线：${ERR_LINE}"
    write_status "failed" 100 "更新未应用，旧版本保持正常运行。" "${ERR_LINE}" 1
  else
    rollback_to_backup "${ERR_LINE}" || true
  fi
  exit 1
fi

write_status "verifying_health" 90 "新版本已启动，正在执行 ${STABLE_SECS} 秒连续稳定性检查..." "" 0
append_log "进入 ${STABLE_SECS} 秒稳定性检查窗口"

VER_CHECK="$("${BIN_PATH}" --version 2>/dev/null || true)"
if ! printf '%s\n' "${VER_CHECK}" | grep -Fq "cakebox ${TARGET_VER}"; then
  rollback_to_backup "安装后版本校验不符（实际：${VER_CHECK:-空}，期望：cakebox ${TARGET_VER}）" || true
  exit 1
fi

PID_BASELINE="$(systemctl show "${SERVICE_NAME}.service" -p MainPID --value 2>/dev/null || echo 0)"
if ! [[ "${PID_BASELINE}" =~ ^[0-9]+$ ]] || [ "${PID_BASELINE}" -le 0 ]; then
  rollback_to_backup "新版本服务未获得有效 MainPID" || true
  exit 1
fi

elapsed=0
while [ "${elapsed}" -lt "${STABLE_SECS}" ]; do
  sleep 1
  elapsed=$((elapsed + 1))
  if ! systemctl is-active --quiet "${SERVICE_NAME}.service"; then
    rollback_to_backup "新版本在第 ${elapsed} 秒退出（非 active 状态）" || true
    exit 1
  fi
  CUR_RESTARTS="$(systemctl show "${SERVICE_NAME}.service" -p NRestarts --value 2>/dev/null || echo 1)"
  CUR_PID="$(systemctl show "${SERVICE_NAME}.service" -p MainPID --value 2>/dev/null || echo 0)"
  if [ "${CUR_RESTARTS}" != "0" ] || [ "${CUR_PID}" != "${PID_BASELINE}" ]; then
    rollback_to_backup "新版本在第 ${elapsed} 秒发生重启（NRestarts=${CUR_RESTARTS}）" || true
    exit 1
  fi
done

append_log "更新成功并通过 ${STABLE_SECS} 秒连续稳定运行检查（PID=${PID_BASELINE}）"
write_status "succeeded" 100 "已成功更新至 v${TARGET_VER} 并通过稳定性检查。" "" 1
EOF
  chmod 0700 "${runner_tmp}"
  chown root:root "${runner_tmp}" 2>/dev/null || true
  mv -f -- "${runner_tmp}" "${runner_script}"

  service_tmp="$(mktemp "${systemd_dir}/.${SERVICE_NAME}-updater.XXXXXX.service")"
  cat > "${service_tmp}" <<EOF
[Unit]
Description=CakeBox Privileged Web Self-Updater
After=network-online.target
Wants=network-online.target

[Service]
Type=oneshot
User=root
Group=root
ExecStart=${runner_script}
TimeoutStartSec=900
EOF
  chmod 0644 "${service_tmp}"
  chown root:root "${service_tmp}" 2>/dev/null || true
  if [ ! -f "${updater_service_file}" ] || ! cmp -s "${service_tmp}" "${updater_service_file}"; then
    mv -f -- "${service_tmp}" "${updater_service_file}"
    unit_changed=1
  else
    rm -f -- "${service_tmp}"
  fi

  path_tmp="$(mktemp "${systemd_dir}/.${SERVICE_NAME}-updater.XXXXXX.path")"
  cat > "${path_tmp}" <<EOF
[Unit]
Description=Watch CakeBox Web Self-Upgrade Requests

[Path]
PathExists=${upgrade_dir}/request.json
PathChanged=${upgrade_dir}/request.json
Unit=${SERVICE_NAME}-updater.service

[Install]
WantedBy=multi-user.target
EOF
  chmod 0644 "${path_tmp}"
  chown root:root "${path_tmp}" 2>/dev/null || true
  if [ ! -f "${updater_path_file}" ] || ! cmp -s "${path_tmp}" "${updater_path_file}"; then
    mv -f -- "${path_tmp}" "${updater_path_file}"
    unit_changed=1
  else
    rm -f -- "${path_tmp}"
  fi

  if [ "${unit_changed}" = "1" ]; then
    systemctl daemon-reload >/dev/null 2>&1 || true
  fi
  if ! systemctl enable --now "${SERVICE_NAME}-updater.path" >/dev/null 2>&1; then
    warn "未能启动 ${SERVICE_NAME}-updater.path，网页一键更新暂不可用"
    return 0
  fi

  agent_tmp="$(mktemp "${upgrade_dir}/.agent.json.XXXXXX")"
  python3 - "${agent_tmp}" "${detected_platform}" <<'PY'
import datetime, json, sys
payload = {
    "schema_version": 1,
    "platform": sys.argv[2],
    "mode": "systemd-path",
    "mirror_supported": True,
    "installed_at": datetime.datetime.now(datetime.timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ"),
}
with open(sys.argv[1], "w", encoding="utf-8") as fh:
    json.dump(payload, fh, indent=2)
    fh.write("\n")
PY
  chmod 0640 "${agent_tmp}"
  chown root:root "${agent_tmp}" 2>/dev/null || true
  mv -f -- "${agent_tmp}" "${upgrade_dir}/agent.json"
  ok "已启用网页一键安全更新代理（${SERVICE_NAME}-updater.path）"
}

print_install_result() {
  local token_file="${STATE_DIR}/web-token"
  cat <<EOF

========== CakeBox 安装结果 ==========
当前版本: $([ -x "${BIN_PATH}" ] && "${BIN_PATH}" --version 2>/dev/null || printf '未知')
流量混淆: CakeBox 内置，在本地后台开启或关闭
隧道 sidecar: $([ -x "${SIDECAR_PATH}" ] && sidecar_version "${SIDECAR_PATH}" || printf '未安装或版本不可识别')（要求 ${SING_BOX_VERSION}）
CakeBox 后台地址: $(web_url)
Web访问令牌: 已隐藏；需要时执行本脚本 show-web-token 查看
Web访问令牌文件: ${token_file}
安全访问路径: /${URL_PREFIX}/
安装目录: ${INSTALL_DIR}
状态目录: ${STATE_DIR}
日志目录: ${LOG_DIR}
矿机入口: 由隧道加密令牌决定
提示: 已尝试关闭系统防火墙；云厂商安全组或局域网路由仍需自行确认端口 $(bind_port "${WEB_BIND}") 是否放行。
EOF
}

install_service() {
  parse_token_options "$@"
  need_root
  is_installed && die "检测到已安装 CakeBox，请使用 update 更新程序"
  check_no_running_conflict
  ensure_dirs
  migrate_legacy_account
  configure_web_defaults_for_install
  validate_web_bind_for_install
  disable_firewall
  ensure_web_token
  install_binary
  install_sidecar
  write_service
  configure_web_updater
  systemctl enable "${SERVICE_NAME}.service"

  # 同一次安装可导入令牌；留空仍启动 web-only 后台，矿机入口保持关闭。
  install_initial_token

  if [ "${START_AFTER_INSTALL}" = "1" ]; then
    restart_service
  else
    ok "已安装，未自动启动"
  fi
  print_install_result
}

# setup 是网页提供的一键入口；已有安装不自动升级，也不静默替换站点身份。
setup_service() {
  parse_token_options "$@"
  if ! is_installed; then
    install_service
    return
  fi
  need_root
  load_install_env
  if [ -s "${STATE_DIR}/state.json" ]; then
    if has_token_input; then
      replace_token
    else
      ok "检测到已安装 CakeBox；保留现有程序和隧道加密令牌。更新程序请使用 update"
    fi
  else
    install_initial_token
    start_after_token_import
  fi
  print_install_result
}

update_service() {
  need_root
  is_installed || die "未检测到已安装 CakeBox，请先执行 install 首次安装"
  ensure_dirs
  migrate_legacy_account
  configure_web_defaults_for_update
  ensure_web_token
  install_binary
  install_sidecar
  write_service
  configure_web_updater
  systemctl enable "${SERVICE_NAME}.service"

  # 同 install：缺令牌时仍以 web-only first-run 模式启动后台，供网页补令牌。
  if [ ! -s "${STATE_DIR}/state.json" ]; then
    warn "还没有安装隧道加密令牌；先启动后台，请在网页里粘贴隧道加密令牌完成接入"
  fi

  if [ "${START_AFTER_INSTALL}" = "1" ]; then
    restart_service
  else
    ok "已更新，未自动启动"
  fi
  cat <<EOF

========== CakeBox 更新结果 ==========
当前版本: $([ -x "${BIN_PATH}" ] && "${BIN_PATH}" --version 2>/dev/null || printf '未知')
流量混淆: CakeBox 内置，在本地后台开启或关闭
隧道 sidecar: $([ -x "${SIDECAR_PATH}" ] && sidecar_version "${SIDECAR_PATH}" || printf '未安装或版本不可识别')（要求 ${SING_BOX_VERSION}）
CakeBox 后台地址: $(web_url)
安全访问路径: /${URL_PREFIX}/
提示: 更新已保留 Web 端口、安全访问路径、Web访问令牌、隧道加密令牌和状态目录。
EOF
}

start_service() {
  need_root
  has_systemd || die "当前系统没有可用 systemd"
  # 没有 state.json 也允许启动：二进制会进入 web-only first-run 模式，把后台
  # 开起来让用户在网页里补令牌；矿机入口在此之前保持关闭。
  [ -s "${STATE_DIR}/state.json" ] \
    || warn "还没有安装隧道加密令牌；将以 web-only first-run 模式启动，矿机入口保持关闭"
  systemctl start "${SERVICE_NAME}.service"
  sleep 2
  status_service
}

stop_service() {
  need_root
  has_systemd || die "当前系统没有可用 systemd"
  systemctl stop "${SERVICE_NAME}.service" || true
  ok "已停止 ${SERVICE_NAME}"
}

restart_service() {
  need_root
  has_systemd || die "当前系统没有可用 systemd"
  # 同 start_service：缺令牌时按 web-only first-run 启动，不阻止后台起来。
  [ -s "${STATE_DIR}/state.json" ] \
    || warn "还没有安装隧道加密令牌；将以 web-only first-run 模式启动，矿机入口保持关闭"
  systemctl daemon-reload
  systemctl restart "${SERVICE_NAME}.service"
  sleep 2
  status_service
}

enable_service() {
  need_root
  systemctl enable "${SERVICE_NAME}.service"
  ok "已设置开机启动"
}

disable_service() {
  need_root
  systemctl disable "${SERVICE_NAME}.service" || true
  ok "已关闭开机启动"
}

status_service() {
  if has_systemd; then
    systemctl --no-pager --full status "${SERVICE_NAME}.service" || true
  else
    pgrep -af "${BIN_PATH}" || true
  fi
  pgrep -af "$(basename "${SIDECAR_PATH}")" || true
  show_paths
}

log_files() {
  shopt -s nullglob
  local files=(
    "${LOG_DIR}/cakebox.service.log"
    "${LOG_DIR}/cakebox.err.log"
  )
  shopt -u nullglob
  printf '%s\n' "${files[@]}"
}

show_logs() {
  local lines="${LINES:-120}"
  local files
  mapfile -t files < <(log_files)
  [ "${#files[@]}" -gt 0 ] || die "还没有日志文件：${LOG_DIR}"
  tail -n "${lines}" "${files[@]}"
}

follow_logs() {
  local files
  mapfile -t files < <(log_files)
  [ "${#files[@]}" -gt 0 ] || die "还没有日志文件：${LOG_DIR}"
  tail -F "${files[@]}"
}

clear_logs() {
  need_root
  mkdir -p "${LOG_DIR}"
  find "${LOG_DIR}" -maxdepth 1 -type f -name '*.log*' -exec sh -c ': > "$1"' _ {} \;
  ok "已清空 ${LOG_DIR} 下的日志文件"
}

show_web_token() {
  local token_file="${STATE_DIR}/web-token"
  [ -s "${token_file}" ] || die "Web访问令牌文件不存在：${token_file}"
  printf 'CakeBox Web访问令牌:\n%s\n' "$(cat "${token_file}")"
}

show_paths() {
  load_install_env
  cat <<EOF

安装目录: ${INSTALL_DIR}
状态目录: ${STATE_DIR}
日志目录: ${LOG_DIR}
二进制:   ${BIN_PATH}
流量混淆: CakeBox 内置，在本地后台开启或关闭
Sidecar:  ${SIDECAR_PATH}
服务名:   ${SERVICE_NAME}
Web UI:   ${WEB_BIND:-未设置}
访问地址: $([ -n "${WEB_BIND:-}" ] && [ -n "${URL_PREFIX:-}" ] && web_url || printf '未设置')
安全访问路径: $([ -n "${URL_PREFIX:-}" ] && printf '/%s/' "${URL_PREFIX}" || printf '未设置')
矿机入口: 由隧道加密令牌决定；如需覆盖，用 CAKEBOX_MINER_LISTEN
发布仓库: https://github.com/${RELEASE_REPO}
EOF
  [ -s "${STATE_DIR}/web-token" ] && printf 'Web访问令牌文件: %s\n' "${STATE_DIR}/web-token"
  return 0
}

change_web_settings() {
  need_root
  ensure_dirs
  configure_web_defaults_for_update
  local current_port new_port new_prefix
  current_port="$(bind_port "${WEB_BIND}")"
  if [ -t 0 ]; then
    read -r -p "Web 端口 [${current_port}]: " new_port
    read -r -p "安全访问路径 [/${URL_PREFIX}/]: " new_prefix
  else
    new_port="${CAKEBOX_WEB_PORT:-}"
    new_prefix="${CAKEBOX_URL_PREFIX:-}"
  fi
  if [ -n "${new_port}" ]; then
    validate_port_value "${new_port}"
    if [ "${new_port}" != "${current_port}" ] && port_in_use "${new_port}"; then
      die "CakeBox Web 端口 ${new_port} 已被占用，请换一个端口"
    fi
    WEB_BIND="$(host_from_bind "${WEB_BIND}"):${new_port}"
  fi
  [ -n "${new_prefix}" ] && URL_PREFIX="$(normalize_url_prefix "${new_prefix}")"
  write_service
  if [ -s "${STATE_DIR}/state.json" ]; then
    restart_service
  fi
  show_paths
}

change_limit() {
  need_root
  log "设置 Linux 文件句柄上限"
  grep -q 'root soft nofile 1048576' /etc/security/limits.conf 2>/dev/null || echo 'root soft nofile 1048576' >> /etc/security/limits.conf
  grep -q 'root hard nofile 1048576' /etc/security/limits.conf 2>/dev/null || echo 'root hard nofile 1048576' >> /etc/security/limits.conf
  grep -q 'DefaultLimitNOFILE=1048576' /etc/systemd/system.conf 2>/dev/null || echo 'DefaultLimitNOFILE=1048576' >> /etc/systemd/system.conf
  systemctl daemon-reexec || true
  ok "已设置连接数上限，完整生效可能需要重启服务器"
}

uninstall() {
  need_root
  local confirm="${CONFIRM_UNINSTALL:-}"
  if [ "${confirm}" != "yes" ]; then
    if [ -t 0 ]; then
      read -r -p "确认卸载并删除 ${INSTALL_DIR}？输入 yes 继续: " confirm
    else
      die "非交互卸载需要设置 CONFIRM_UNINSTALL=yes"
    fi
  fi
  [ "${confirm}" = "yes" ] || die "已取消卸载"
  systemctl stop "${SERVICE_NAME}-updater.path" "${SERVICE_NAME}-updater.service" "${SERVICE_NAME}.service" 2>/dev/null || true
  systemctl disable "${SERVICE_NAME}-updater.path" "${SERVICE_NAME}.service" 2>/dev/null || true
  rm -f "${SERVICE_FILE}" "$(dirname -- "${SERVICE_FILE}")/${SERVICE_NAME}-updater.service" "$(dirname -- "${SERVICE_FILE}")/${SERVICE_NAME}-updater.path"
  systemctl daemon-reload 2>/dev/null || true
  rm -rf "${INSTALL_DIR}"
  ok "已卸载 ${APP_NAME}"
}

menu() {
  clear || true
  cat <<EOF
========== ${APP_NAME} 一键安装管理 ==========
安装目录: ${INSTALL_DIR}
服务名:   ${SERVICE_NAME}

1. 首次安装
2. 更新程序
3. 安装隧道加密令牌
4. 替换隧道加密令牌
5. 启动
6. 停止
7. 重启
8. 查看运行状态
9. 查看最近日志
10. 实时跟随日志
11. 清空日志
12. 设置开机启动
13. 关闭开机启动
14. 查看路径和访问地址
15. 修改 Web 访问设置
16. 显示 Web访问令牌
17. 关闭系统防火墙
18. 解除系统连接数限制
19. 卸载
0. 退出
EOF
  # 与 scripts/hashcake-install.sh 的 read_menu_choice 一致：EOF / 非交互输入时
  # 直接退出，而不是把空选择当无效选择 die（进程替换、管道、自动化终端启动时
  # stdin 可能立刻 EOF）。回车与 0 退出，主菜单保持退出语义。
  if ! IFS= read -r -p "请选择 [0-19]: " choice; then
    printf '\n'
    exit 0
  fi
  case "${choice}" in
    0|q|Q|"") exit 0 ;;
    1) install_service ;;
    2) update_service ;;
    3) shift || true; install_token ;;
    4) shift || true; replace_token ;;
    5) start_service ;;
    6) stop_service ;;
    7) restart_service ;;
    8) status_service ;;
    9) show_logs ;;
    10) follow_logs ;;
    11) clear_logs ;;
    12) enable_service ;;
    13) disable_service ;;
    14) show_paths ;;
    15) change_web_settings ;;
    16) show_web_token ;;
    17) disable_firewall ;;
    18) change_limit ;;
    19) uninstall ;;
    *) die "无效选择" ;;
  esac
}

if [ "${CAKEBOX_INSTALLER_SOURCE_ONLY:-0}" = "1" ]; then
  # shellcheck disable=SC2317
  return 0 2>/dev/null || exit 0
fi

# 校验国内镜像/代理配置并推导默认代理前缀（不写文件、不联网），再按命令分派。
init_release_sources
cmd="${1:-menu}"
case "${cmd}" in
  setup) shift; setup_service "$@" ;;
  install) shift; install_service "$@" ;;
  update) update_service ;;
  install-token) shift; install_token "$@" ;;
  replace-token) shift; replace_token "$@" ;;
  start) start_service ;;
  stop) stop_service ;;
  restart) restart_service ;;
  status) status_service ;;
  logs) show_logs ;;
  follow-logs) follow_logs ;;
  clear-logs) clear_logs ;;
  enable) enable_service ;;
  disable) disable_service ;;
  paths|show-url) show_paths ;;
  web-settings|configure-web) change_web_settings ;;
  web-token|show-web-token) show_web_token ;;
  disable-firewall) disable_firewall ;;
  limit) change_limit ;;
  write-service) ensure_dirs; configure_web_defaults_for_update; write_service ;;
  uninstall) uninstall ;;
  menu|"") menu ;;
  *) die "未知命令；使用 setup、install、update 或 menu" ;;
esac
