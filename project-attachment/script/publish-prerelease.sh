#!/bin/bash

# 패키지를 prerelease 채널로 배포합니다.
#
# Usage
# - bash ./project-attachment/script/publish-prerelease.sh <channel> <package> <version> <cleanup>
#
# Input (arguments)
# - channel: canary | patch. dist-tag 로 사용합니다.
# - package: 패키지 짧은 이름 또는 전체 이름
# - version: 게시할 시맨틱 버전
# - cleanup: true | false
#   - true면 EXIT 시 이 스크립트에서 수정한 내용을 복원합니다.
#
# Input (variables)
# - NPM_PUBLISH_USERCONFIG: npm publish 에 사용할 userconfig(.npmrc) 경로
# - NPM_PUBLISH_ACCESS: npm publish --access 값 (예: public)
#
# 배포 전 package.json 변경 (cleanup=true 면 EXIT 시 복원):
#   - workspace: 의존성 치환
#   - publishConfig 오버레이 (exports 등). npm publish 는 이 필드를 적용하지 않음
#
# Output (stdout)
# - 성공 시 마지막 줄 publish-prerelease-result-tag=@scope/pkg@version (태그 결과 grep용)

set -e

script_dir="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
root_dir="$(cd "$script_dir/../.." && pwd)"

channel=""
cleanup_on=""

full_package_name=""
short_name=""
package_dir=""
package_json=""
current_version=""
publish_version=""
cleanup_pending=0

# 백업 목록: 원본 경로 / 임시 파일 (같은 인덱스로 짝)
backup_paths=()
backup_files=()

# 공통함수를 불러옵니다.
source "$script_dir/prerelease-utils.sh"

# --- usage ---

usage() {
  echo "사용법:"
  echo "  bash ./project-attachment/script/publish-prerelease.sh <channel> <package> <version> <cleanup>"
  echo ""
  echo "  <version>  게시할 시맨틱 버전 (필수)"
  echo "  <cleanup>  true | false (필수)"
  echo "    true     EXIT 시 이 스크립트에서 수정한 내용을 복원"
  echo "    false    EXIT 복원 없음"
  echo ""
  echo "  <channel>  canary | patch. dist-tag 로 사용합니다."
  echo ""
  echo "  <package>  패키지 짧은 이름 또는 전체 이름"
  echo "             예: example-package, @scope/example-package"
  echo ""
  echo "packages/ 아래 배포 가능한 패키지:"
  for dir in "$root_dir"/packages/*/; do
    if [ -f "${dir}package.json" ]; then
      node -p "require('${dir}package.json').name" 2>/dev/null || true
    fi
  done
}

# --- validation ---

validate_channel() {
  case "$channel" in
    canary | patch) return 0 ;;
    *)
      echo "❌ 오류: 알 수 없는 channel 입니다: $channel"
      echo "   사용 가능: canary, patch"
      return 1
      ;;
  esac
}

validate_package_build() {
  local has_build
  has_build=$(node -p "require('$root_dir/$package_json').scripts?.build ? 'yes' : 'no'")
  if [ "$has_build" != "yes" ]; then
    echo "❌ 오류: ${full_package_name} 의 package.json에 build 스크립트가 없습니다."
    return 1
  fi
  return 0
}

validate_git_clean() {
  echo "🔍 Git 수정 파일 여부를 확인합니다..."
  local modified_files
  modified_files=$(git status --porcelain | grep -E '^[ M]M|MM' || true)
  if [ -n "$modified_files" ]; then
    echo "❌ 오류: 커밋되지 않은 변경 사항이 있습니다!"
    echo "배포 전에 수정된 파일을 커밋해 주세요."
    echo "수정된 파일:"
    echo "$modified_files"
    return 1
  fi
  echo "✅ 커밋되지 않은 변경 없음 (삭제/untracked 파일은 무시)"
  return 0
}

validate() {
  local package_arg="$1"

  resolve_package "$root_dir" "$package_arg" || return $?

  validate_package_build || return $?
  validate_git_clean || return $?

  echo "📝 현재 버전 (package.json): $current_version"
  echo "🏷️  배포 버전: $publish_version (dist-tag: ${channel})"
}

# --- build & publish ---

run_validate_targets() {
  local package_path
  package_path="$(cd "$root_dir/$package_dir" && pwd)"
  bash "$script_dir/target/validate-targets.sh" "$package_path"
}

build_package() {
  echo "🔨 ${full_package_name} 빌드 중..."
  pnpm build --filter="$full_package_name"
}

backup_file() {
  local path="$1"
  local backup

  backup="$(mktemp)"
  cp "$path" "$backup"
  backup_paths+=("$path")
  backup_files+=("$backup")
}

find_backup_file() {
  local path="$1"
  local i

  for i in "${!backup_paths[@]}"; do
    if [ "${backup_paths[$i]}" = "$path" ]; then
      echo "${backup_files[$i]}"
      return 0
    fi
  done
  return 1
}

clear_file_backups() {
  local backup
  for backup in "${backup_files[@]}"; do
    rm -f "$backup"
  done
  backup_paths=()
  backup_files=()
}

rewrite_workspace_deps() {
  echo "🔗 workspace: 의존성 치환 중..."
  node "$script_dir/rewrite-workspace-deps-for-publish.mjs" "$short_name"
}

apply_publish_config() {
  echo "📝 publishConfig 오버레이 적용 중..."
  node "$script_dir/apply-publish-config-for-publish.mjs" "$short_name"
}

publish_package() {
  echo "📦 npm publish (dist-tag: ${channel})..."

  backup_file "$root_dir/$package_json"
  cleanup_pending=1

  rewrite_workspace_deps
  apply_publish_config

  (
    cd "$root_dir/$package_dir"
    npm version "$publish_version" --no-git-tag-version
  )

  (
    cd "$root_dir/$package_dir"
    publish_args=(--tag "$channel")
    if [ -n "${NPM_PUBLISH_ACCESS:-}" ]; then
      publish_args+=(--access "$NPM_PUBLISH_ACCESS")
    fi

    if [ -n "${NPM_PUBLISH_USERCONFIG:-}" ]; then
      NPM_CONFIG_USERCONFIG="$NPM_PUBLISH_USERCONFIG" npm publish "${publish_args[@]}"
    else
      npm publish "${publish_args[@]}"
    fi
  )
}

restore_package_json() {
  local path="$root_dir/$package_json"
  local backup

  echo ""
  echo "↩️  package.json 을 복원합니다..."
  if backup="$(find_backup_file "$path")" && [ -f "$backup" ]; then
    cp "$backup" "$path"
    echo "✅ package.json 복원 완료"
  else
    echo "❌ package.json 복원에 실패했습니다. ${package_json} 을 수동으로 확인해 주세요."
  fi
}

# --- cleanup (EXIT trap) ---

cleanup() {
  if [ "$cleanup_on" = "true" ] && [ "$cleanup_pending" = "1" ]; then
    restore_package_json
  fi

  clear_file_backups
  cleanup_pending=0
}

# --- run ---

run() {
  local package_arg="$1"

  cd "$root_dir"

  validate_channel || return $?
  validate "$package_arg" || return $?

  echo "🔥 ${full_package_name} — channel: ${channel}"
  run_validate_targets || return $?
  build_package
  publish_package

  echo "✅ 배포 완료 (channel: ${channel})"
  echo "📦 pnpm add ${full_package_name}@${publish_version}"
  echo "📦 pnpm add ${full_package_name}@${channel}"
  echo "publish-prerelease-result-tag=${full_package_name}@${publish_version}"
}

# --- main ---

trap cleanup EXIT

channel="${1:-}"
package_name="${2:-}"
publish_version="${3:-}"
cleanup_on="${4:-}"

if [ "$channel" = "-h" ] || [ "$channel" = "--help" ]; then
  usage
  exit 0
fi

if [ "$package_name" = "-h" ] || [ "$package_name" = "--help" ]; then
  usage
  exit 0
fi

if [ -z "$channel" ] || [ -z "$package_name" ] || [ -z "$publish_version" ]; then
  echo "❌ 오류: channel, package, version 인자가 필요합니다."
  echo ""
  usage
  exit 1
fi

if [ -z "$cleanup_on" ]; then
  echo "❌ 오류: cleanup 인자(true|false)가 필요합니다."
  echo ""
  usage
  exit 1
fi

if [ $# -gt 4 ]; then
  echo "❌ 오류: 알 수 없는 인자가 있습니다: ${*:5}"
  echo ""
  usage
  exit 1
fi

run "$package_name"
