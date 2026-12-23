#!/bin/bash

# bistro-house용 create-package preset.
#
# Usage
# - bash ./project-attachment/script/add-package.sh <type> <project-name> <project-description> [options...]
# - bash ./project-attachment/script/add-package.sh lib my-pkg "패키지 설명"
# - bash ./project-attachment/script/add-package.sh lib my-pkg "패키지 설명" --without-install
#
# Input (arguments)
# - type: lib | react | react-vite
# - project-name: 패키지 폴더 이름
# - project-description: 패키지 설명
# - options: 네 번째 인자부터 create-package에 그대로 전달합니다.
#
# 고정 옵션
# - author, can-publish, dest-dir(=packages/<name>), license (mit), license-holder, project-git-url, project-organization, project-homepage, --yes
#
# Return
# - 1: 인자가 3개보다 적음

set -e

repo_git_url="https://github.com/frograms/bistro-house"

usage() {
  echo "Usage: bash ./project-attachment/script/add-package.sh <type> <project-name> <project-description> [options...]"
  echo "  type: lib | react | react-vite"
  exit 1
}

[[ $# -ge 3 ]] || usage

package_type="$1"
project_name="$2"
project_description="$3"
shift 3

project_homepage="${repo_git_url}/tree/master/packages/${project_name}#readme"

pnpm --filter=@watcha-authentic/common-cli dev create-package \
  --author-email=web-dev-group@watcha.com \
  --author-name=web-dev-group \
  --author-url=https://github.com/frograms \
  --can-publish \
  --dest-dir="./packages/${project_name}" \
  --license=mit \
  --license-holder='Watcha, Inc.' \
  --project-description="$project_description" \
  --project-git-url="$repo_git_url" \
  --project-homepage="$project_homepage" \
  --project-name="$project_name" \
  --project-organization=watcha-authentic \
  --react-vite-mode=library-only \
  --type="$package_type" \
  --yes \
  "$@"

# 각 패키지에 추가되는 gitignore 는 제거 합니다. (루트에서 관리)
rm -f "./packages/${project_name}/.gitignore"

# 워크스페이스 exports 는 src, 배포용 dist 맵은 publishConfig.exports 에 둡니다.
node ./project-attachment/script/patch-workspace-exports.mjs "${project_name}"

# 패치가 exports 를 복사한 뒤, 워크스페이스 exports 에만 ./README.md 를 둡니다.
node ./project-attachment/script/add-workspace-readme-export.mjs "${project_name}"