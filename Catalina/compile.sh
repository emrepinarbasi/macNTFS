#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
out="$LEGACY_BUILD"
shared="$out/shared"
target=x86_64-apple-macosx10.15
args=(-sdk "$(xcrun --sdk macosx --show-sdk-path)" -warnings-as-errors -target "$target" -swift-version 5 -parse-as-library -O -whole-module-optimization -g -emit-executable -emit-module-path "$out/$1.swiftmodule")
core=("$shared"/{DriveApproval,Volume,MediaIdentity,MountTable,ProcessRunner,DiskIdentity,WritePolicy,EngineStatus,MacFUSEBackend,MountHelperProtocol}.swift Runtime.swift)
case "$1" in
  helper)
    clang -Wall -Wextra -Werror -target "$target" -O2 -c Launch.c -o "$out/Launch.o"
    swiftc -import-objc-header Launch.h "$out/Launch.o" "${args[@]}" "${core[@]}" Target.swift Service.swift Workers.swift -o "$out/Helper"
    ;;
  app) swiftc "${args[@]}" "$shared"/*.swift Runtime.swift Setup.swift Desktop.swift -o "$out/MacNTFS" ;;
  tests) swiftc "${args[@]}" "$shared"/*.swift Runtime.swift Setup.swift Target.swift Tests.swift -o "$out/Checks"
         "$out/Checks" "$out/macfuse-4.10.2.dmg" ;;
  *) exit 2 ;;
esac
