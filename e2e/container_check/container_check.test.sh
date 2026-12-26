#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
BIN_PATH="$SCRIPT_DIR/codespacegen"
IMAGE_CONFIG="$SCRIPT_DIR/codespacegen.json"

if [[ $# -ne 1 ]]; then
	echo "Usage: $0 <profile>"
	exit 1
fi
PROFILE="$1"

if [[ ! -x "$BIN_PATH" ]]; then
	echo "[e2e] binary not found: $BIN_PATH"
	echo "[e2e] run 'make e2e-container PROFILE=<profile>' from repository root"
	exit 1
fi

if ! command -v docker >/dev/null 2>&1; then
	echo "[e2e] docker not found"
	exit 1
fi

WORK_DIR="$(mktemp -d)"
IMAGE_TAG="codespacegen-container-check:$PROFILE"
trap 'rm -rf "$WORK_DIR"; docker image rm -f "$IMAGE_TAG" >/dev/null 2>&1 || true' EXIT

"$BIN_PATH" \
	-name sample \
	-language "$PROFILE" \
	-service app \
	-workspace-folder /workspace \
	-compose-file docker-compose.yaml \
	-image-config "$IMAGE_CONFIG" \
	-output "$WORK_DIR" \
	</dev/null >/dev/null

echo "[e2e] building: $PROFILE"
docker build -t "$IMAGE_TAG" "$WORK_DIR"

# codespacegen.json の locale.lang と timezone (Asia/Tokyo) に合わせた期待値
expected_lang="ja_JP.UTF-8"
expected_tz_abbr="JST"

failures=0

run_in_container() {
	docker run --rm "$IMAGE_TAG" bash -c "$1"
}

check() {
	local name="$1"
	local script="$2"
	if output="$(run_in_container "$script" 2>&1)"; then
		echo "[e2e] ok: $name"
	else
		echo "[e2e] failed: $name"
		echo "$output"
		failures=$((failures + 1))
	fi
}

# glibcの locale -a は ja_JP.utf8、musl-locales (alpine) は ja_JP と文字コード無しで出すため、
# 小文字化・ハイフン除去したうえで alpine では文字コード部分を外して比較する
normalize='tr "[:upper:]" "[:lower:]" | tr -d "-"'
check "locale $expected_lang is available" \
	"want='$expected_lang'; [ -f /etc/alpine-release ] && want=\"\${want%%.*}\"; locale -a | $normalize | grep -qx \"\$(echo \"\$want\" | $normalize)\" || { echo 'locale -a:'; locale -a; exit 1; }"

check "timezone is $expected_tz_abbr" \
	"tz=\"\$(date +%Z)\"; test \"\$tz\" = '$expected_tz_abbr' || { echo \"date +%Z: \$tz\"; exit 1; }"

check "git lfs works" \
	"git lfs version"

# 初回コミット前のリポジトリでは GIT_PS1_SHOWDIRTYSTATE により "main #" のように記号が付くため、先頭のブランチ名で確認する
check "__git_ps1 works in interactive bash" \
	"cd \"\$(mktemp -d)\" && git init -q -b main && ps1=\"\$(bash -ic '__git_ps1 %s' 2>/dev/null)\"; case \"\$ps1\" in main*) ;; *) echo \"__git_ps1: \$ps1\"; exit 1 ;; esac"

if [[ $failures -gt 0 ]]; then
	echo "[e2e] $PROFILE failed with $failures check(s)"
	exit 1
fi

echo "[e2e] $PROFILE all container checks passed"
