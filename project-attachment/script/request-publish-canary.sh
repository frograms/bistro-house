#!/bin/bash

# 현재 브랜치의 canary 게시 워크플로를 실행합니다.
#
# Usage: bash ./project-attachment/script/request-publish-canary.sh <package> [commit]
# commit이 없으면 실행 시점의 HEAD를 넘깁니다.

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

# 비교를 위해 마지막 런 id를 저장합니다.
prev_id="$(gh run list --workflow publish.yml --branch "$branch" --event workflow_dispatch --limit 1 --json databaseId --jq '.[0].databaseId // empty')"

# 새 런을 요청합니다.
gh workflow run publish.yml --ref "$branch" -f "publish_type=canary" -f "package=${package_name}" -f "commit=${commit}"
workflow_requested=1

# 새 런이 생기기를 기다립니다. 2초 간격으로 최대 30번 확인합니다.
for _ in $(seq 1 30); do
  run_id="$(gh run list --workflow publish.yml --branch "$branch" --event workflow_dispatch --limit 1 --json databaseId --jq '.[0].databaseId // empty')"
  if [ -n "$run_id" ] && [ "$run_id" != "$prev_id" ]; then
    break
  fi
  run_id=""
  sleep 2
done

# 새 런을 찾지 못했으면 오류를 반환합니다.
if [ -z "$run_id" ]; then
  echo "❌ 새 canary 워크플로 런을 찾지 못했습니다." >&2
  exit 1
else
  # 관찰 전에 런 주소를 출력합니다.
  run_url="$(gh run view "$run_id" --json url --jq .url)"
  echo "카나리 배포 워크플로: $run_url"

  gh run watch "$run_id" --exit-status
  trap - INT TERM

  # 성공 로그에서 배포된 태그마다 한 줄씩 읽습니다.
  published=""
  for _ in $(seq 1 5); do
    published="$(gh run view "$run_id" --log 2>/dev/null | sed -n 's/.*publish-prerelease-result-tag=//p' || true)"
    if [ -n "$published" ]; then
      break
    fi
    sleep 2
  done
  if [ -z "$published" ]; then
    echo "❌ 배포 버전을 로그에서 찾지 못했습니다." >&2
    exit 1
  fi
  while IFS= read -r published_tag; do
    [ -z "$published_tag" ] && continue
    echo "배포 버전: $published_tag"
  done <<< "$published"
fi
