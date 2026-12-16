#!/bin/bash
set -eu
cd "$(dirname "$0")"
mkdir -p build
xcrun swiftc -target "$(uname -m)-apple-macos14.0" Sources/{Domain,AutoDL,Monitor,Delivery,Servers,Workspace}.swift Tests/MonitorTests.swift -o build/MonitorTests
build/MonitorTests
xcrun swiftc -target "$(uname -m)-apple-macos14.0" Sources/{Domain,SignIn}.swift Tests/SignInTests.swift -o build/SignInTests
build/SignInTests
