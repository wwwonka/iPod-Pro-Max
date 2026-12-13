#!/bin/sh
set -eu
cd "$(dirname "$0")/../../.."
check_binary="${TMPDIR:-/tmp}/ippm-window-reopen-check"
xcrun swiftc -parse-as-library -o "$check_binary" 'Sources/Platforms/Mac/System/MacWindowLifecycle.swift' Tools/Checks/WindowReopenCheck/main.swift
"$check_binary"
