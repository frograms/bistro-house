#!/bin/bash

# 전달받은 패키지에 build를 실행합니다.
# 각 패키지 package.json에 build 스크립트가 있어야 합니다.
#
# Usage
# - bash ./project-attachment/script/target/build-targets.sh [package-root ...]
# - bash ./project-attachment/script/get-changed-targets-by-latest.sh | bash ./project-attachment/script/target/build-targets.sh
#
# Input (arguments)
# - package-root: 패키지 절대 경로. 없으면 stdin에서 한 줄에 하나씩 읽습니다.
#
# Input (stdin)
# - 패키지 절대 경로. 인자가 있으면 읽지 않습니다.
#
# Return
# - 0: 성공, 또는 대상이 비어 있음
# - 1: build 스크립트 없음, 또는 빌드 실패
# - 2: 인자와 stdin이 모두 없음

set -e

echo "빌드를 진행합니다..."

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

echo "다음 대상에 빌드를 진행합니다..."
echo "$CHANGED_PACKAGES"

FILTER_ARGS=()
while IFS= read -r PACKAGE_PATH; do
  [ -z "$PACKAGE_PATH" ] && continue

  PACKAGE_NAME=$(node -p "require('$PACKAGE_PATH/package.json').name")
  echo "👉 $PACKAGE_NAME ($(basename "$PACKAGE_PATH"))"

  HAS_BUILD=$(node -p "require('$PACKAGE_PATH/package.json').scripts?.build ? 'yes' : 'no'")
  if [ "$HAS_BUILD" = "yes" ]; then
    FILTER_ARGS+=("--filter=$PACKAGE_NAME")
  else
    echo "⛔️ $PACKAGE_NAME 패키지에 빌드(build) 스크립트가 없습니다. 스크립트를 구성해주세요."
    exit 1
  fi
done <<< "$CHANGED_PACKAGES"

pnpm build "${FILTER_ARGS[@]}"

echo "✅ 빌드에 성공 했습니다."
