#!/bin/bash

# patch 채널 배포. 다음 버전을 만든 뒤 publish-prerelease.sh 로 위임합니다.
#
# Usage
# - bash ./project-attachment/script/publish-patch.sh <package>
#
# Input (arguments)
# - package: 패키지 짧은 이름 또는 전체 이름
#
# Output (stdout)
# - 성공 시 마지막 줄 publish-prerelease-result-tag=@scope/pkg@version

set -e

script_dir="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
root_dir="$(cd "$script_dir/../.." && pwd)"

package_name="${1:-}"

full_package_name=""
short_name=""
current_version=""

# 공통함수를 불러옵니다.
source "$script_dir/prerelease-utils.sh"

resolve_patch_version() {
  local base_version="$1"
  local name="$2"
  local version_prefix="${base_version}-patch."
  local versions_json
  local next_patch_num

  echo "🔍 기존 patch 버전을 조회합니다..." >&2
  versions_json="$(fetch_npm_versions_json "$name" patch)"
  next_patch_num="$(next_prerelease_index_for_prefix "$versions_json" "$version_prefix")" || return $?
  echo "🏷️  patch #${next_patch_num}" >&2
  echo "${version_prefix}${next_patch_num}"
}

cd "$root_dir"
resolve_package "$root_dir" "$package_name"
version="$(resolve_patch_version "$current_version" "$full_package_name")"
bash "$script_dir/publish-prerelease.sh" patch "$package_name" "$version" true
