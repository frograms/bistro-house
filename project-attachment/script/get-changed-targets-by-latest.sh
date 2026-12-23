#!/bin/bash

# latest(Lerna-Lite lerna changed) 기준으로 변경된 packages/* 절대 경로를 한 줄에 하나씩 출력합니다.
#
# Usage
# - bash ./project-attachment/script/get-changed-targets-by-latest.sh
#
# Output (stdout)
# - 변경된 패키지마다 절대 경로 한 줄
#   {workspace-path}/packages/<name>

set +e

emit_changed_packages() {
  while read -r PACKAGE_PATH; do
    if [ -d "$PACKAGE_PATH" ] && [ -f "$PACKAGE_PATH/package.json" ]; then
      echo "$(cd "$PACKAGE_PATH" && pwd)"
    fi
  done
}

bash ./project-attachment/script/run-lerna-with-publish-scope.sh changed --parseable | emit_changed_packages

set -e
