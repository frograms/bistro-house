#!/bin/bash

# lerna-publish-scope.txt가 있으면 --scope를 붙여 pnpm lerna를 실행합니다.
#
# Usage
# - bash ./project-attachment/script/run-lerna-with-publish-scope.sh changed --parseable
# - bash ./project-attachment/script/run-lerna-with-publish-scope.sh publish --yes --conventional-commits --no-push
#
# Input (arguments)
# - lerna 하위 명령과 옵션. 그대로 pnpm lerna에 넘깁니다.
#
# Input (files)
# - lerna-publish-scope.txt: 저장소 루트. 없어도 됩니다.
#   - npm package name을 한 줄에 하나 적습니다. 예: @watcha-authentic/eslint-config
#   - lerna list에 없는 줄이면 종료 코드 1
#   - 빈 파일이거나 없으면 scope 없이 실행합니다.
#
# Output (stdout)
# - pnpm lerna의 stdout. changed --parseable이면 패키지 경로

set -e

SCOPE_ARGS=()

if [ -f lerna-publish-scope.txt ]; then
  mapfile -t LERNA_PACKAGE_NAMES < <(
    pnpm lerna list -pl 2>/dev/null | awk -F: '/^\// {print $2}'
  )

  while IFS= read -r line || [ -n "$line" ]; do
    if ! printf '%s\n' "${LERNA_PACKAGE_NAMES[@]}" | grep -qxF "$line"; then
      echo "❌ lerna workspace에 없는 package: $line" >&2
      exit 1
    fi

    SCOPE_ARGS+=(--scope "$line")
  done < lerna-publish-scope.txt
fi

pnpm lerna "$@" "${SCOPE_ARGS[@]}"
