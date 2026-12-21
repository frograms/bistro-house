#!/bin/bash

# packages/* 를 빌드합니다. 패키지가 없어도 성공합니다.
#
# Usage
# - bash ./project-attachment/script/build-packages.sh

set -e

shopt -s nullglob
package_jsons=(packages/*/package.json)
shopt -u nullglob

if [ ${#package_jsons[@]} -eq 0 ]; then
  echo "빌드할 packages/* 패키지가 없습니다."
  exit 0
fi

pnpm exec turbo run build --filter='./packages/*'
