#!/bin/bash
set -eu
cd "$(dirname "$0")"
swiftc -typecheck -warnings-as-errors -swift-version 5 -target x86_64-apple-macosx10.15 -sdk "$(xcrun --sdk macosx --show-sdk-path)" -parse-as-library "$LEGACY_BUILD"/shared/*.swift Runtime.swift "$@"
