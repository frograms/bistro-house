#!/bin/bash

# 현재 브랜치의 canary 게시 워크플로를 실행합니다.
#
# Requirement
# - gh: GitHub CLI. 워크플로 실행, 관찰, 로그 조회에 사용합니다.
# - 브랜치가 origin에 푸시되어 있어야 합니다.
#
# Usage
# - bash ./project-attachment/script/request-publish-canary.sh <package> [commit]
#
# Input (arguments)
# - package: 패키지 짧은 이름 또는 전체 이름. 여러 개면 쉼표로 구분합니다.
# - commit: 배포할 커밋. 없으면 실행 시점의 HEAD를 넘깁니다.
#
# Output (stdout)
# - 성공 시 배포된 태그마다 배포 버전: @scope/pkg@version

set -e

script_dir="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
root_dir="$(cd "$script_dir/../.." && pwd)"
package_name="${1:-}"
commit="${2:-}"
workflow_requested=0
run_id=""

# 요청 뒤 런 번호를 알기 전에 끊기면 1, 번호를 알면 취소를 요청하고 0으로 종료합니다.
on_interrupt() {
  trap - INT TERM
  if [ "$workflow_requested" -eq 1 ] && [ -z "$run_id" ]; then
    echo "카나리 배포 워크플로를 취소하지 못했습니다." >&2
    exit 1
  fi

  if [ -n "$run_id" ]; then
    gh run cancel "$run_id" >/dev/null 2>&1 || true
    echo "카나리 배포 워크플로를 취소 요청했습니다."
  fi
  exit 0
}

# 결과가 나올 때까지 명령을 다시 호출합니다.
# 인자는 명령, 반복 횟수, 대기 초입니다. 횟수 기본값 5, 대기 기본값 2.
retry() {
  local command_name="$1"
  local count="${2:-5}"
  local delay="${3:-2}"
  local output=""
  local i
  for i in $(seq 1 "$count"); do
    output="$("$command_name")"
    if [ -n "$output" ]; then
      printf '%s\n' "$output"
      return 0
    fi
    sleep "$delay"
  done
}

# 실패 로그에서 잡, 스텝, 타임스탬프를 뺀 메시지를 읽습니다.
read_failed_log() {
  gh run view "$run_id" --log-failed | sed -n $'s/^[^\t]*\t[^\t]*\t[^ ]* //p' || true
}

# 성공 로그에서 배포 태그를 읽습니다.
# gh 로그는 잡, 스텝, 타임스탬프 다음에 메시지가 옵니다. 메시지가 마커로 시작하는 줄만 읽습니다.
read_published_tags() {
  gh run view "$run_id" --log 2>/dev/null | sed -n $'s/^[^\t]*\t[^\t]*\t[^ ]* publish-prerelease-result-tag=//p' || true
}

trap 'on_interrupt' INT TERM

if [ -z "$package_name" ]; then
  echo "사용법: pnpm publish:canary <package> [commit]"
  echo ""
  echo "packages/ 아래 배포 가능한 패키지:"
  for dir in "$root_dir"/packages/*/; do
    if [ -f "${dir}package.json" ]; then
      node -p "require('${dir}package.json').name" 2>/dev/null || true
    fi
  done
  exit 1
fi

branch="$(git rev-parse --abbrev-ref HEAD)"

git fetch --quiet origin "$branch"
if [ -n "$commit" ]; then
  # 로컬 기준으로 커밋을 전체 SHA로 고정합니다.
  if ! commit="$(git rev-parse --verify "${commit}^{commit}")"; then
    exit 1
  fi
  # origin 브랜치에 있는 커밋만 배포합니다.
  if ! git merge-base --is-ancestor "$commit" "origin/$branch"; then
    echo "❌ $commit 은 origin/$branch 에 없습니다." >&2
    exit 1
  fi
else
  # 로컬 HEAD와 origin 브랜치 끝이 같은지 확인합니다.
  if [ "$(git rev-parse HEAD)" != "$(git rev-parse "origin/$branch")" ]; then
    echo "❌ 로컬 HEAD가 origin/$branch와 다릅니다. 푸시한 뒤 다시 실행해 주세요." >&2
    exit 1
  fi
  # 확인한 HEAD를 배포 커밋으로 고정합니다.
  commit="$(git rev-parse HEAD)"
fi

# 새 런을 요청하고 이 요청의 런 번호와 주소를 받습니다.
dispatch_fields="$(
  gh api --method POST "repos/{owner}/{repo}/actions/workflows/publish.yml/dispatches" \
    -f ref="$branch" \
    -f "inputs[canary]=true" \
    -f "inputs[canary_package]=${package_name}" \
    -f "inputs[canary_commit]=${commit}" \
    -F return_run_details=true \
    --jq '"\(.workflow_run_id)\n\(.html_url)"'
)"
workflow_requested=1
run_id="${dispatch_fields%%$'\n'*}"
run_url="${dispatch_fields#*$'\n'}"

# 런 번호를 받지 못했으면 오류를 반환합니다.
if [ -z "$run_id" ]; then
  echo "❌ 새 canary 워크플로 런 번호를 받지 못했습니다." >&2
  exit 1
fi

# 관찰 전에 런 주소를 출력합니다.
echo "카나리 배포 워크플로: $run_url"

# 런이 끝날 때까지 봅니다. 실패하면 실패 로그를 남기고 끝냅니다.
watch_status=0
gh run watch "$run_id" --exit-status || watch_status=$?
trap - INT TERM

if [ "$watch_status" -ne 0 ]; then
  failed_log="$(retry read_failed_log)"
  if [ -n "$failed_log" ]; then
    printf '%s\n' "$failed_log"
  fi
  exit "$watch_status"
fi

# 성공 로그에서 배포된 태그마다 한 줄씩 읽습니다.
published="$(retry read_published_tags)"

if [ -z "$published" ]; then
  echo "❌ 배포 버전을 로그에서 찾지 못했습니다." >&2
  exit 1
fi
while IFS= read -r published_tag; do
  [ -z "$published_tag" ] && continue
  echo "배포 버전: $published_tag"
done <<< "$published"
