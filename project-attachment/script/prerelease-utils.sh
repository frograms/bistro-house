#!/bin/bash

# prerelease 배포 스크립트가 함께 쓰는 함수.

# 이름, 경로, package.json 버전을 읽습니다.
#
# Input (arguments)
# - root-dir: 저장소 루트
# - package: 패키지 짧은 이름 또는 @scope/이름
#
# Output (variables)
# - full_package_name: package.json의 name
# - short_name: packages/ 아래 디렉터리 이름
# - package_dir, package_json: 패키지 경로
# - current_version: package.json의 version
#
# Return
# - 0: 성공
# - 1: 오류
# - 2: 패키지를 찾지 못함
resolve_package() {
  local root_dir="$1"
  local package_arg="$2"
  local given_name=""

  if [[ "$package_arg" == @*/* ]]; then
    given_name="$package_arg"
    short_name="${package_arg#@*/}"
  else
    short_name="$package_arg"
  fi

  package_dir="packages/${short_name}"
  package_json="${package_dir}/package.json"

  if [ ! -f "$root_dir/$package_json" ]; then
    echo "❌ 오류: ${package_dir} 에서 패키지를 찾을 수 없습니다."
    return 2
  fi

  full_package_name=$(node -p "require('$root_dir/$package_json').name")
  current_version=$(node -p "require('$root_dir/$package_json').version")

  if [ -n "$given_name" ] && [ "$full_package_name" != "$given_name" ]; then
    echo "❌ 오류: package.json의 name이 일치하지 않습니다."
    echo "   기대값: $given_name"
    echo "   실제값: $full_package_name"
    return 1
  fi

  return 0
}

# 레지스트리 versions JSON을 읽습니다.
# dist-tag를 넘기지 않으면 latest가 없을 때 versions가 비어 같은 번호를 다시 씁니다.
#
# Input (arguments)
# - package: npm view에 넘길 패키지 이름
# - tag: 조회할 dist-tag
#
# Output (stdout)
# - versions JSON. 없으면 []
fetch_npm_versions_json() {
  local name="$1"
  local tag="$2"
  local json

  json="$(npm view "$name" versions --json --tag "$tag" 2>/dev/null)" || json="null"
  if [ -z "$json" ] || [ "$json" = "null" ]; then
    echo "[]"
  else
    echo "$json"
  fi
}

# prefix 뒤 번호의 다음 값을 구합니다.
#
# Input (arguments)
# - versions-json: versions JSON 문자열. 버전이 하나면 문자열, 여러 개면 배열
# - prefix: 이 문자열로 시작하는 버전만 번호 계산에 사용
#
# Output (stdout)
# - 다음 번호
#
# Return
# - 1: jq 가 없음
next_prerelease_index_for_prefix() {
  local versions_json="$1"
  local version_prefix="$2"

  if ! command -v jq >/dev/null 2>&1; then
    echo "❌ 오류: 다음 prerelease 번호 계산에 jq 가 필요합니다." >&2
    return 1
  fi

  echo "$versions_json" | jq -r --arg prefix "$version_prefix" '
    (if type == "string" then [.] elif type == "array" then . else [] end)
    | map(select(type == "string" and startswith($prefix)))
    | map(ltrimstr($prefix) | select(test("^[0-9]+$")) | tonumber)
    | if length == 0 then 0 else (max + 1) end
  '
}
