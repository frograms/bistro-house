#!/bin/bash

# 전달받은 패키지에 test, lint, build, typecheck를 실행합니다.
# 각 패키지 package.json에 그 네 스크립트가 있어야 합니다.
#
# Usage
# - bash ./project-attachment/script/target/validate-targets.sh [package-root ...]
# - bash ./project-attachment/script/get-changed-targets-by-latest.sh | bash ./project-attachment/script/target/validate-targets.sh
#
# Input (arguments)
# - package-root: 패키지 절대 경로. 없으면 stdin에서 한 줄에 하나씩 읽습니다.
#
# Input (stdin)
# - 패키지 절대 경로. 인자가 있으면 읽지 않습니다.
#
# Return
# - 0: 성공, 또는 대상이 비어 있음
# - 1: 필수 스크립트 없음, 또는 검사 실패
# - 2: 인자와 stdin이 모두 없음

set -e

echo "밸리데이션을 진행합니다..."

if [ "$#" -gt 0 ]; then
  CHANGED_PACKAGES=$(printf '%s\n' "$@")
elif [ -t 0 ]; then
  echo "대상 패키지 경로가 없습니다. stdin 또는 인자로 절대 경로를 전달하세요." >&2
  exit 2
else
  CHANGED_PACKAGES=$(cat)
fi

if [ -z "$CHANGED_PACKAGES" ]; then
  echo "✅ 변경된 패키지가 없습니다. 파이프라인 작업을 건너 뜁니다."
  exit 0
fi

echo "다음 대상에 밸리데이션을 진행합니다..."
echo "$CHANGED_PACKAGES"

FILTER_ARGS=()
while IFS= read -r PACKAGE_PATH; do
  [ -z "$PACKAGE_PATH" ] && continue

  PACKAGE_NAME=$(node -p "require('$PACKAGE_PATH/package.json').name")
  echo "👉 $PACKAGE_NAME ($(basename "$PACKAGE_PATH"))"

  HAS_LINT=$(node -p "require('$PACKAGE_PATH/package.json').scripts?.lint ? 'yes' : 'no'")
  HAS_TEST=$(node -p "require('$PACKAGE_PATH/package.json').scripts?.test ? 'yes' : 'no'")
  HAS_BUILD=$(node -p "require('$PACKAGE_PATH/package.json').scripts?.build ? 'yes' : 'no'")
  HAS_TYPECHECK=$(node -p "require('$PACKAGE_PATH/package.json').scripts?.typecheck ? 'yes' : 'no'")
  if [ "$HAS_LINT" = "yes" ] && [ "$HAS_TEST" = "yes" ] && [ "$HAS_BUILD" = "yes" ] && [ "$HAS_TYPECHECK" = "yes" ]; then
    FILTER_ARGS+=("--filter=$PACKAGE_NAME")
  else
    echo "⛔️ $PACKAGE_NAME 패키지에 밸리데이션 필수 스크립트(test, lint, build, typecheck)가 없습니다. 스크립트를 구성해주세요."
    exit 1
  fi
done <<< "$CHANGED_PACKAGES"

if [ ${#FILTER_ARGS[@]} -eq 0 ]; then
  echo "❌ 검증할 패키지가 없습니다."
  exit 1
fi

if ! pnpm exec turbo run test lint build typecheck "${FILTER_ARGS[@]}"; then
  echo "❌ 밸리데이션 검사에 실패 했습니다."
  exit 1
fi

echo "✅ 밸리데이션 검사에 성공 했습니다."
