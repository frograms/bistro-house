# @watcha-authentic/publish-check

배포 경로 확인용 패키지입니다. patch 배포를 다시 확인합니다.

릴리즈: [GitHub Releases](https://github.com/frograms/bistro-house/releases?q=publish-check)

## Table of contents

- [Dependencies](#dependencies)
- [Installation](#installation)
- [Usage](#usage)
- [API](#api)

## Dependencies

### Runtime dependencies

함께 설치되는 패키지는 없습니다.

### Peer dependencies

함께 설치해야 하는 패키지는 없습니다.

## Installation

```bash
pnpm add @watcha-authentic/publish-check
```

## Usage

```ts
import { getPublishCheckLabel } from "@watcha-authentic/publish-check";

getPublishCheckLabel();
// "publish-check"
```

## API

### getPublishCheckLabel

배포 확인용 문자열 `"publish-check"`를 반환합니다.
