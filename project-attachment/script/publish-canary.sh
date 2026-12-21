#!/bin/bash

# canary 채널 배포. 다음 버전을 만든 뒤 publish-prerelease.sh 로 위임합니다.
#
# Usage
# - bash ./project-attachment/script/publish-canary.sh <package> <branch>
#
# Input (arguments)
# - package: 패키지 짧은 이름 또는 전체 이름
# - branch: 버전 이름에 넣을 ref. 소문자로 바꾸고, 숫자·영문·- 외의 문자는 - 로 바꿉니다.
#
# Output (stdout)
# - 성공 시 마지막 줄 publish-prerelease-result-tag=@scope/pkg@version

set -e

script_dir="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
root_dir="$(cd "$script_dir/../.." && pwd)"

package_name="${1:-}"
raw_branch="${2:-}"

full_package_name=""
short_name=""
current_version=""

# 공통함수를 불러옵니다.
source "$script_dir/prerelease-utils.sh"

resolve_canary_version() {
  local base_version="$1"
  local name="$2"
  local branch_name
  local version_prefix
  local versions_json
  local next_canary_num

  branch_name="$(printf '%s' "$3" | tr '[:upper:]' '[:lower:]' | sed -E 's/[^0-9a-z-]+/-/g; s/^-+//; s/-+$//')"
  if [ -z "$branch_name" ]; then
    echo "❌ 오류: 브랜치 이름이 필요합니다." >&2
    return 1
  fi
  echo "🌿 브랜치: $branch_name" >&2

  echo "🔍 기존 canary 버전을 조회합니다..." >&2
  version_prefix="${base_version}-canary.${branch_name}."
  versions_json="$(fetch_npm_versions_json "$name" canary)"
  next_canary_num="$(next_prerelease_index_for_prefix "$versions_json" "$version_prefix")" || return $?
  echo "🏷️  canary #${next_canary_num}" >&2
  echo "${base_version}-canary.${branch_name}.${next_canary_num}"
}

if [ -z "$package_name" ] || [ -z "$raw_branch" ]; then
  echo "사용법: bash ./project-attachment/script/publish-canary.sh <package> <branch>" >&2
  exit 1
fi

cd "$root_dir"
resolve_package "$root_dir" "$package_name"
version="$(resolve_canary_version "$current_version" "$full_package_name" "$raw_branch")"
bash "$script_dir/publish-prerelease.sh" canary "$package_name" "$version" true
