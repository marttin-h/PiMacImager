#!/bin/bash
set -eu
cd "$(dirname "$0")/.."
mkdir -p .build/check
xcrun clang -Wall -Wextra -c App/Bridge.c -o .build/check/Bridge.o
xcrun swiftc -module-cache-path .build/check/modules -import-objc-header App/Bridge.h App/{Media,Messages,DiskTool,Images,ImageMap,BackupFiles,Transfer}.swift Tests/main.swift .build/check/Bridge.o -o .build/check/run
.build/check/run
