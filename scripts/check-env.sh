#!/usr/bin/env bash
# =============================================================================
# scripts/check-env.sh — spec_dia 本机开发环境自检
# =============================================================================
#
# 检查项：
#   [1/5] 基础工具   git / make / curl
#   [2/5] Go 工具链  go 版本（≥ go.work 要求）/ go.work 模块 / GOPROXY
#                    / go build / go vet / go test / golangci-lint
#   [3/5] 可选依赖   Docker + Compose / Python ≥ 3.11 / Node ≥ 20
#                    （按里程碑需要，缺失只告警不阻断）
#   [4/5] 运行环境   端口占用 / 磁盘 / 文件描述符 / CPU 内存
#   [5/5] 网络       GOPROXY / GitHub / Docker Hub 可达性
#
# 用法：
#   scripts/check-env.sh [选项]      或      make check-env
#
# 选项：
#   --quick       只检查工具存在性与版本（不编译、不测试、不探测网络）
#   --no-network  跳过网络可达性探测
#   --strict      警告也视为失败（退出码 1）
#   --no-color    禁用彩色输出（亦可设置 NO_COLOR=1）
#   -h, --help    显示帮助
#
# 退出码：0 全部通过；1 存在失败项（--strict 下含警告）；2 用法错误
# =============================================================================

set -uo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT" || exit 2

usage() {
  cat <<'EOF'
用法: scripts/check-env.sh [选项]

  --quick       只检查工具存在性与版本（不编译、不测试、不探测网络）
  --no-network  跳过网络可达性探测
  --strict      警告也视为失败（退出码 1）
  --no-color    禁用彩色输出
  -h, --help    显示本帮助

退出码: 0 全部通过；1 存在失败项；2 用法错误
EOF
}

QUICK=0 NO_NETWORK=0 STRICT=0
while [[ $# -gt 0 ]]; do
  case "$1" in
    --quick)      QUICK=1 ;;
    --no-network) NO_NETWORK=1 ;;
    --strict)     STRICT=1 ;;
    --no-color)   NO_COLOR=1 ;;
    -h|--help)    usage; exit 0 ;;
    *) printf '未知参数: %s\n\n' "$1" >&2; usage >&2; exit 2 ;;
  esac
  shift
done
[[ $QUICK -eq 1 ]] && NO_NETWORK=1

# ---------- 输出 ----------
if [[ -t 1 && -z "${NO_COLOR:-}" ]]; then
  C_RED=$'\e[31m'; C_YEL=$'\e[33m'; C_GRN=$'\e[32m'; C_BLU=$'\e[34m'
  C_DIM=$'\e[2m'; C_BOLD=$'\e[1m'; C_RST=$'\e[0m'
else
  C_RED='' C_YEL='' C_GRN='' C_BLU='' C_DIM='' C_BOLD='' C_RST=''
fi

PASS=0 WARN=0 FAIL=0
FAIL_LIST=()

pad_label() {  # 按显示宽度对齐标签（CJK 字符占 2 列，printf 的 %-Ns 只按字节数补齐）
  local bytes chars extra
  bytes=$(wc -c <<<"$1"); chars=$(LC_ALL=C.UTF-8 wc -m <<<"$1" 2>/dev/null || wc -c <<<"$1")
  extra=$(( (bytes - chars) / 2 ))
  printf '%-*s' $((14 + extra)) "$1"
}
section() { printf '\n%s== %s ==%s\n' "$C_BOLD" "$*" "$C_RST"; }
ok()   { PASS=$((PASS + 1)); printf '  %s✓%s %s %s\n' "$C_GRN" "$C_RST" "$(pad_label "$1")" "${2:-}"; }
info() {                  printf '  %sℹ%s %s %s\n' "$C_BLU" "$C_RST" "$(pad_label "$1")" "${2:-}"; }
warn() { WARN=$((WARN + 1)); printf '  %s!%s %s %s\n' "$C_YEL" "$C_RST" "$(pad_label "$1")" "${2:-}"; }
fail() { FAIL=$((FAIL + 1)); FAIL_LIST+=("$1: ${2:-}"); printf '  %s✗%s %s %s\n' "$C_RED" "$C_RST" "$(pad_label "$1")" "${2:-}"; }
hint() { printf '      %s→ %s%s\n' "$C_DIM" "$*" "$C_RST"; }
show_log() {  # 多行输出缩进打印，最多 12 行
  local n=0 line
  while IFS= read -r line; do
    printf '      %s│ %s%s\n' "$C_DIM" "$line" "$C_RST"
    n=$((n + 1))
    if [[ $n -ge 12 ]]; then
      printf '      %s│ ...（已截断）%s\n' "$C_DIM" "$C_RST"
      break
    fi
  done <<<"${1//$'\r'/}"
}

# ---------- 工具函数 ----------
has() { command -v "$1" >/dev/null 2>&1; }

# version_ge A B ⇒ A ≥ B（点分数字逐段比较，忽略前导 v）
version_ge() {
  awk -v a="${1#v}" -v b="${2#v}" 'BEGIN {
    n = split(a, A, "."); m = split(b, B, ".")
    for (i = 1; i <= (n > m ? n : m); i++) {
      x = (i in A) ? A[i] + 0 : 0; y = (i in B) ? B[i] + 0 : 0
      if (x > y) exit 0; if (x < y) exit 1
    }
    exit 0
  }'
}
majmin() { awk -F. '{ print $1 "." $2 }' <<<"${1#v}"; }

os_name() {
  awk -F= '/^PRETTY_NAME=/ { gsub(/"/, "", $2); print $2; exit }' /etc/os-release 2>/dev/null || uname -s
}

with_timeout() {  # 有 timeout(1) 就用，没有就直接执行
  local t="$1"; shift
  if has timeout; then timeout "$t" "$@"; else "$@"; fi
}

# HTTP 探测：输出状态码；连接失败输出 000；无 curl/wget 输出 n/a
http_probe() {
  local code
  if has curl; then
    code="$(curl -sS -o /dev/null -m 5 -w '%{http_code}' "$1" 2>/dev/null)" || true
    echo "${code:-000}"
  elif has wget; then
    wget -q -T 5 -t 1 -O /dev/null "$1" >/dev/null 2>&1 && echo 200 || echo 000
  else
    echo n/a
  fi
}

# 端口是否已被监听
port_in_use() {
  local addrs
  if has ss; then
    addrs="$(ss -ltn 2>/dev/null | awk 'NR > 1 { print $4 }')"
    grep -qE ":$1\$" <<<"$addrs"
  elif has lsof; then
    lsof -nP -iTCP:"$1" -sTCP:LISTEN >/dev/null 2>&1
  else
    (exec 3<>"/dev/tcp/127.0.0.1/$1") 2>/dev/null
  fi
}

START_TS=$(date +%s)
printf '%s spec_dia 本机环境检查 %s\n' "$C_BOLD" "$C_RST"
printf '目录: %s\n平台: %s %s · 用户 %s · %s\n' \
  "$ROOT" "$(os_name)" "$(uname -m)" "$(id -un)" "$(date '+%Y-%m-%d %H:%M:%S')"

# =============================================================================
section "[1/5] 基础工具"

if has git; then
  ok "git" "$(git --version 2>/dev/null | awk '{ print $3 }')"
  if [[ -z "$(git config --get user.name 2>/dev/null)" || -z "$(git config --get user.email 2>/dev/null)" ]]; then
    warn "git 身份" "未配置 user.name / user.email，无法提交"
    hint "git config --global user.name '<名字>'; git config --global user.email '<邮箱>'"
  fi
else
  fail "git" "未找到"
  hint "安装: https://git-scm.com/downloads（apt install git）"
fi

if has make; then
  ok "make" "$(make --version 2>/dev/null | head -1)"
else
  fail "make" "未找到（Makefile 所有目标都依赖它）"
  hint "安装: apt install make / brew install make"
fi

if has curl || has wget; then
  ok "curl/wget" "可用于网络探测"
else
  info "curl/wget" "未找到，网络探测将跳过"
  NO_NETWORK=1
fi

# =============================================================================
section "[2/5] Go 工具链"

# go.work：最低 Go 版本 + 模块列表（纯文本解析，不依赖 go 命令）
WORK_GO="$(awk '/^go [0-9]/ { print $2; exit }' go.work 2>/dev/null)"
WORK_MODULES=()
if [[ -f go.work ]]; then
  while IFS= read -r p; do
    [[ -n "$p" ]] && WORK_MODULES+=("$p")
  done < <(sed -e 's://.*$::' go.work | grep -oE '\./[A-Za-z0-9_./-]+')
fi
GO_REQUIRED="$WORK_GO"
if [[ -z "$GO_REQUIRED" ]]; then  # 没有 go.work 时退回到各 go.mod 中的最高要求
  GO_REQUIRED="$(for f in pkg/*/go.mod services/*/go.mod; do
    awk '/^go [0-9]/ { print $2; exit }' "$f" 2>/dev/null
  done | sort -t. -k1,1n -k2,2n | tail -1)"
fi
GO_REQUIRED="${GO_REQUIRED:-1.24}"

if [[ ! -f go.work ]]; then
  fail "go.work" "文件不存在"
elif [[ ${#WORK_MODULES[@]} -eq 0 ]]; then
  fail "go.work" "没有 use 任何模块"
else
  missing=()
  for m in "${WORK_MODULES[@]}"; do
    [[ -f "$m/go.mod" ]] || missing+=("$m")
  done
  if [[ ${#missing[@]} -gt 0 ]]; then
    fail "go.work" "模块目录缺少 go.mod: ${missing[*]}"
  else
    ok "go.work" "go ${WORK_GO:-?} · ${#WORK_MODULES[@]} 个模块: ${WORK_MODULES[*]}"
  fi
fi

# 注意：不要用 GOPROXY/GOMODCACHE 之类的名字做局部变量——它们在本机往往是已导出的环境变量，
# 重新赋值（哪怕赋空）会继续以导出状态传给子进程，导致 go env 读到错误的值。
GO_OK=0 GO_VER='' PROXY_VAL='' PROXY_URL='' MOD_CACHE=''
if ! has go; then
  fail "go" "未找到（go.work 要求 ≥ $GO_REQUIRED）"
  hint "安装: https://go.dev/dl/（发行版自带的 golang-go 往往偏旧）"
else
  GO_BIN="$(command -v go)"
  GO_VER_RAW="$(go version 2>&1)" || true
  GO_VER="$(awk '{ print $3 }' <<<"$GO_VER_RAW")"; GO_VER="${GO_VER#go}"
  if [[ -z "$GO_VER" ]]; then
    fail "go" "无法获取版本: ${GO_VER_RAW}"
    show_log "$GO_VER_RAW"
  elif version_ge "$GO_VER" "$GO_REQUIRED"; then
    GO_OK=1
    ok "go" "$GO_VER（要求 ≥ $GO_REQUIRED）· $GO_BIN"
  else
    fail "go" "$GO_VER 低于 go.work 要求的 $GO_REQUIRED"
    hint "升级 Go，或 go env -w GOTOOLCHAIN=auto 让 go 自动下载匹配的工具链（当前 GOTOOLCHAIN=$(go env GOTOOLCHAIN 2>/dev/null)）"
  fi
fi

if [[ $GO_OK -eq 1 ]]; then
  # go 命令自身能否解析 workspace
  if ! out="$(go work edit -json 2>&1)"; then
    fail "go work" "go 无法解析 go.work"
    show_log "$out"
  fi

  PROXY_VAL="$(go env GOPROXY 2>/dev/null)"
  PROXY_URL="${PROXY_VAL%%,*}"
  MOD_CACHE="$(go env GOMODCACHE 2>/dev/null)"
  info "go env" "GOPROXY=$PROXY_VAL · GOMODCACHE=$MOD_CACHE · GOTOOLCHAIN=$(go env GOTOOLCHAIN 2>/dev/null)"

  # 本地与 CI 的 Go 主次版本是否一致（不一致时本地通过不代表 CI 能通过）
  CI_GO="$(grep -oE "go-version:[[:space:]]*['\"]?v?[0-9]+(\.[0-9]+)*" .github/workflows/ci.yml 2>/dev/null \
    | head -1 | grep -oE '[0-9]+(\.[0-9]+)*$')"
  if [[ -n "$CI_GO" ]]; then
    if [[ "$(majmin "$GO_VER")" == "$(majmin "$CI_GO")" ]]; then
      info "CI Go" "CI 使用 Go $CI_GO，与本地主次版本一致"
    else
      warn "CI Go" "CI 使用 Go $CI_GO，本地为 $GO_VER，主次版本不同"
      hint "本地通过不代表 CI 能通过，建议对齐版本"
    fi
  fi

  # go test -race 需要 cgo → C 编译器（CI 使用 -race）
  if ! has gcc && ! has cc; then
    warn "C 编译器" "未找到 gcc/cc，go test -race 无法运行（CI 使用 -race）"
    hint "安装: apt install build-essential"
  fi
fi

# ---- 编译 / vet / test / lint ----
if [[ $GO_OK -eq 0 || ${#WORK_MODULES[@]} -eq 0 ]]; then
  info "build/vet/test" "已跳过（Go 或 go.work 不可用）"
elif [[ $QUICK -eq 1 ]]; then
  info "build/vet/test" "已跳过（--quick）"
else
  TMP_OUT="$(mktemp -d)"
  trap 'rm -rf -- "$TMP_OUT"' EXIT

  nfail=0
  for m in "${WORK_MODULES[@]}"; do
    [[ -f "$m/go.mod" ]] || continue
    # 含 main 包的模块按 Makefile 的方式产出到临时目录，避免在源码目录留下二进制
    if (cd "$m" && go list -f '{{if eq .Name "main"}}x{{end}}' ./... 2>/dev/null | grep -qx x); then
      out="$(cd "$m" && go build -o "$TMP_OUT/" ./... 2>&1)" || { nfail=$((nfail + 1)); fail "go build" "$m 编译失败"; show_log "$out"; }
    else
      out="$(cd "$m" && go build ./... 2>&1)" || { nfail=$((nfail + 1)); fail "go build" "$m 编译失败"; show_log "$out"; }
    fi
  done
  if [[ $nfail -eq 0 ]]; then ok "go build" "${#WORK_MODULES[@]} 个模块全部编译通过"; fi

  nfail=0
  for m in "${WORK_MODULES[@]}"; do
    [[ -f "$m/go.mod" ]] || continue
    out="$(cd "$m" && go vet ./... 2>&1)" || { nfail=$((nfail + 1)); warn "go vet" "$m"; show_log "$out"; }
  done
  if [[ $nfail -eq 0 ]]; then ok "go vet" "${#WORK_MODULES[@]} 个模块无告警"; fi

  nfail=0
  for m in "${WORK_MODULES[@]}"; do
    [[ -f "$m/go.mod" ]] || continue
    out="$(cd "$m" && go test ./... 2>&1)" || { nfail=$((nfail + 1)); fail "go test" "$m 测试失败"; show_log "$out"; }
  done
  if [[ $nfail -eq 0 ]]; then
    # 没有 _test.go 时 go test 必然"通过"，要明确说出来
    ntests="$(find "${WORK_MODULES[@]}" -name '*_test.go' -not -path '*/node_modules/*' 2>/dev/null | wc -l)"
    if [[ $ntests -eq 0 ]]; then
      warn "go test" "${#WORK_MODULES[@]} 个模块没有任何 *_test.go 文件，通过只是空跑"
      hint "M1 起 pkg/diameter 用 golden tests 覆盖编解码（docs/02-development-guide.md §4）"
    else
      ok "go test" "${#WORK_MODULES[@]} 个模块全部通过（$ntests 个测试文件）"
    fi
  fi
fi

LINT_VER="$(grep -oE 'golangci-lint@v[0-9.]+' .github/workflows/ci.yml 2>/dev/null | head -1 | cut -d@ -f2)"
if ! has golangci-lint; then
  GO_BIN_DIR="$(go env GOPATH 2>/dev/null)/bin"
  if [[ -x "$GO_BIN_DIR/golangci-lint" ]]; then
    warn "golangci-lint" "已安装在 $GO_BIN_DIR/golangci-lint，但不在 PATH 中"
    hint "在 ~/.bashrc 加一行: export PATH=\"\$GOPATH/bin:\$PATH\"，然后重新打开终端"
  else
    warn "golangci-lint" "未找到（make lint 需要）"
    hint "go install github.com/golangci/golangci-lint/v2/cmd/golangci-lint@${LINT_VER:-latest}，并把 \$(go env GOPATH)/bin 加入 PATH"
  fi
else
  lv="$(golangci-lint version 2>/dev/null | grep -oE 'v?[0-9]+\.[0-9]+(\.[0-9]+)?' | head -1)"
  want="$(awk -F'"' '/^version:/ { print $2; exit }' .golangci.yml 2>/dev/null)"
  if [[ -n "$want" && "${lv#v}" == "$want"* ]]; then
    if [[ $QUICK -eq 0 && $GO_OK -eq 1 && ${#WORK_MODULES[@]} -gt 0 ]]; then
      nfail=0
      for m in "${WORK_MODULES[@]}"; do
        [[ -f "$m/go.mod" ]] || continue
        out="$(cd "$m" && golangci-lint run ./... 2>&1)" || { nfail=$((nfail + 1)); warn "lint" "$m 有问题"; show_log "$out"; }
      done
      if [[ $nfail -eq 0 ]]; then ok "golangci-lint" "v${lv#v}，${#WORK_MODULES[@]} 个模块 run 通过"; fi
    else
      ok "golangci-lint" "v${lv#v}（.golangci.yml 要求 v$want）"
    fi
  else
    warn "golangci-lint" "v${lv#v} 与 .golangci.yml（version: \"$want\"）主版本不匹配"
    hint "重新安装: go install github.com/golangci/golangci-lint/v2/cmd/golangci-lint@${LINT_VER:-latest}"
  fi
fi

# =============================================================================
section "[3/5] 可选依赖（按里程碑需要，缺失只告警）"

DOCKER_UP=0 DOCKER_MIRRORS=''
if has docker; then
  # daemon 不可达时 docker version 仍会先打印客户端版本再以非零退出，所以不能靠 || 兜底
  dv="$(docker version --format '{{.Client.Version}}' 2>/dev/null)"
  [[ -n "$dv" ]] || dv="$(docker --version 2>/dev/null | awk '{ print $3 }')"
  if with_timeout 10 docker info >/dev/null 2>&1; then
    ok "docker" "$dv，daemon 可达"
    DOCKER_UP=1
    DOCKER_MIRRORS="$(with_timeout 10 docker info --format '{{range .RegistryConfig.Mirrors}}{{.}} {{end}}' 2>/dev/null)"
  else
    if getent group docker 2>/dev/null | cut -d: -f4 | tr ',' '\n' | grep -qx "$(id -un)" \
       && ! id -nG | grep -qw docker; then
      warn "docker" "$dv，daemon 在运行，但当前会话没有 docker 组权限"
      hint "usermod -aG 之后要重新登录才生效；VS Code 需整个窗口重开（命令面板: Kill VS Code Server on Host）"
      hint "临时绕过: sg docker -c 'docker ps'"
    else
      warn "docker" "$dv，但 daemon 不可达"
      hint "启动 Docker 服务: sudo systemctl enable --now docker；权限: sudo usermod -aG docker \$USER（重新登录生效）"
    fi
    # 连不上 daemon 时退回到读配置文件
    [[ -r /etc/docker/daemon.json ]] && DOCKER_MIRRORS="$(grep -oE '"registry-mirrors"[^]]*]' /etc/docker/daemon.json | grep -oE 'https?://[^"]+' | tr '\n' ' ')"
  fi
  if docker compose version >/dev/null 2>&1; then
    ok "docker compose" "$(docker compose version --short 2>/dev/null)"
    if [[ $QUICK -eq 0 ]]; then
      if out="$(docker compose -f deploy/docker/docker-compose.yml config -q 2>&1)"; then
        ok "compose 文件" "deploy/docker/docker-compose.yml 配置有效"
      else
        warn "compose 文件" "docker compose config 校验失败"
        show_log "$out"
      fi
    fi
  else
    warn "docker compose" "未找到 Compose v2 插件（make docker-up 需要）"
  fi
  if [[ -f deploy/docker/.env ]]; then
    info ".env" "deploy/docker/.env 已存在"
  else
    info ".env" "未创建（可选，变量都有默认值）: cp deploy/docker/.env.example deploy/docker/.env"
  fi
else
  warn "docker" "未找到 — M3 前需要安装（见 README「基础设施」）"
  if has apt-get; then
    hint "Ubuntu: sudo apt install docker.io docker-compose-v2 && sudo usermod -aG docker \$USER（重新登录生效）"
  fi
fi

if has python3; then
  pv="$(python3 -c 'import sys; print("%d.%d.%d" % sys.version_info[:3])' 2>/dev/null \
    || python3 --version 2>&1 | awk '{ print $2 }')"
  if version_ge "$pv" 3.11; then
    ok "python3" "$pv"
  else
    warn "python3" "$pv，AI 服务（M5）需要 ≥ 3.11"
    if has conda || [[ -x "$HOME/miniconda3/bin/conda" ]]; then
      hint "检测到 conda: conda create -n spec_dia python=3.12 && conda activate spec_dia"
    fi
  fi
  has pip3 || warn "pip3" "未找到（安装 Python 依赖需要）"
else
  warn "python3" "未找到 — AI 服务（M5）需要 Python ≥ 3.11"
fi

if has node; then
  nv="$(node --version 2>/dev/null)"; nv="${nv#v}"
  if version_ge "$nv" 20; then
    ok "node" "v$nv（npm $(npm --version 2>/dev/null)）"
  else
    warn "node" "v$nv，Web 前端（M3）需要 ≥ 20"
    if [[ -n "${NVM_DIR:-}" || -d "$HOME/.nvm" ]]; then
      if [[ -f .nvmrc ]]; then
        hint "检测到 nvm 与 .nvmrc: 在仓库根目录执行 nvm use（或 nvm install 自动按 .nvmrc 安装）"
      else
        hint "检测到 nvm: nvm install --lts && nvm use --lts"
      fi
    fi
  fi
else
  warn "node" "未找到 — Web 前端（M3）需要 Node ≥ 20"
fi

# =============================================================================
section "[4/5] 运行环境"

# 端口被谁占着？是本项目的 compose 容器 → 正常；是别的进程 → docker-up 会冲突
DOCKER_PORTS=''
if [[ $DOCKER_UP -eq 1 ]]; then
  DOCKER_PORTS="$(with_timeout 10 docker ps --format '{{.Ports}}' 2>/dev/null | grep -oE ':[0-9]+->' | tr -d ':>-' | sed 's/^/ /; s/$/ /' | tr -d '\n')"
fi
busy=()
own=()
for spec in 5432:PostgreSQL 4222:NATS 8222:NATS监控; do
  p="${spec%%:*}"; name="${spec#*:}"
  port_in_use "$p" || continue
  if [[ "$DOCKER_PORTS" == *" $p "* ]]; then own+=("$p/$name"); else busy+=("$p/$name"); fi
done
if [[ ${#busy[@]} -gt 0 ]]; then
  if [[ $DOCKER_UP -eq 1 ]]; then
    warn "端口" "被其他进程占用: ${busy[*]}"
    hint "make docker-up 需要绑定这些端口；若本机已运行 PostgreSQL/NATS 可直接复用，或修改 compose 端口映射"
  else
    warn "端口" "已被占用: ${busy[*]}（docker 不可用，无法判断是否为 compose 容器）"
    hint "若已 make docker-up 则属正常；否则用 ss -ltnp | grep -E ':(5432|4222|8222)$' 查看占用进程"
  fi
elif [[ ${#own[@]} -gt 0 ]]; then
  ok "端口" "${own[*]} 已被 compose 容器占用 — 正常（make docker-up 幂等，重复执行只会提示已存在）"
else
  ok "端口" "5432(PostgreSQL) / 4222(NATS) / 8222(NATS 监控) 均空闲"
fi
if port_in_use 8080; then
  info "端口 8080" "已被占用（make run-api 需要它；若 API 已在运行则属正常）"
fi

cache_dir="${MOD_CACHE:-$HOME}"
[[ -d "$cache_dir" ]] || cache_dir="$HOME"
avail_kb="$(df -Pk "$cache_dir" 2>/dev/null | awk 'NR == 2 { print $4 }')"
if [[ -z "$avail_kb" ]]; then
  info "磁盘" "无法获取 $cache_dir 的剩余空间"
else
  avail_gb=$((avail_kb / 1048576))
  if ((avail_gb < 2)); then
    warn "磁盘" "$cache_dir 所在分区仅剩 ${avail_gb}G（模块缓存 + 构建缓存需要空间）"
    hint "清理: go clean -cache && go clean -modcache"
  else
    ok "磁盘" "$cache_dir 所在分区剩余 ${avail_gb}G"
  fi
fi

nofile="$(ulimit -n 2>/dev/null || echo 0)"
if ((nofile < 1024)); then
  warn "ulimit -n" "文件描述符上限 ${nofile}，fuzzer 并发连接可能受限"
  hint "临时: ulimit -n 65536；永久: /etc/security/limits.conf 或 systemd DefaultLimitNOFILE"
else
  ok "ulimit -n" "$nofile"
fi

mem_gb="$(awk '/^MemTotal/ { printf "%.0f", $2 / 1048576 }' /proc/meminfo 2>/dev/null)"
if [[ -z "$mem_gb" ]] && has sysctl; then
  mem_gb="$(( $(sysctl -n hw.memsize 2>/dev/null || echo 0) / 1073741824 ))"
fi
info "硬件" "CPU $(nproc 2>/dev/null || echo '?') 核 · 内存 ${mem_gb:-?}G"

# =============================================================================
section "[5/5] 网络"

if [[ $NO_NETWORK -eq 1 ]]; then
  info "网络" "已跳过（--quick / --no-network / 无 curl）"
else
  case "$PROXY_URL" in
    ''|off)
      info "GOPROXY" "未设置或为 off，跳过探测" ;;
    direct)
      info "GOPROXY" "direct（直连仓库），以下 GitHub 探测即为其可达性" ;;
    *)
      code="$(http_probe "$PROXY_URL/")"
      case "$code" in
        000) warn "GOPROXY" "$PROXY_URL 不可达，拉取模块会失败"
             hint "国内可切换: go env -w GOPROXY=https://goproxy.cn,direct" ;;
        5*)  warn "GOPROXY" "$PROXY_URL 返回 HTTP $code" ;;
        *)   ok "GOPROXY" "$PROXY_URL 可达（HTTP $code）" ;;
      esac
      ;;
  esac

  # GitHub：go install 与 GOPROXY=direct 时需要
  code="$(http_probe "https://github.com")"
  if [[ "$code" == "000" ]]; then
    if [[ "$PROXY_URL" == "direct" ]]; then
      warn "GitHub" "不可达，GOPROXY=direct 时无法拉取模块"
    else
      info "GitHub" "不可达（走 GOPROXY 时不影响拉取模块）"
    fi
  else
    ok "GitHub" "可达（HTTP $code）"
  fi

  if has docker; then
    code="$(http_probe "https://registry-1.docker.io/v2/")"
    if [[ "$code" != "000" ]]; then
      ok "Docker Hub" "可达（HTTP $code，401 为未认证的正常响应）"
    elif [[ -n "$DOCKER_MIRRORS" ]]; then
      first="${DOCKER_MIRRORS%% *}"; first="${first%/}"
      mcode="$(http_probe "$first/v2/")"
      if [[ "$mcode" == "000" ]]; then
        warn "Docker Hub" "直连与镜像 $first 均不可达，docker pull 可能失败"
      else
        ok "Docker Hub" "直连不通，镜像加速可用（$first → HTTP $mcode）"
      fi
    else
      warn "Docker Hub" "直连不可达且未配置镜像加速，docker pull 可能失败"
      hint "sudo tee /etc/docker/daemon.json 写入 registry-mirrors 后 systemctl restart docker（见 docs/02 §3.1）"
    fi
  fi
fi

# =============================================================================
elapsed=$(( $(date +%s) - START_TS ))
printf '\n%s────────────────────────────────────────────────%s\n' "$C_DIM" "$C_RST"
printf '结果: %s✓ %d 通过%s   %s! %d 警告%s   %s✗ %d 失败%s   （耗时 %ds）\n' \
  "$C_GRN" "$PASS" "$C_RST" "$C_YEL" "$WARN" "$C_RST" "$C_RED" "$FAIL" "$C_RST" "$elapsed"
if [[ ${#FAIL_LIST[@]} -gt 0 ]]; then
  printf '%s失败项:%s\n' "$C_RED" "$C_RST"
  for item in "${FAIL_LIST[@]}"; do printf '  - %s\n' "$item"; done
fi
if ((FAIL > 0 || (STRICT == 1 && WARN > 0))); then
  exit 1
fi
exit 0
