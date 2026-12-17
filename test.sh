#!/bin/zsh
set -euo pipefail
cd "${0:A:h}"
mkdir -p build.noindex/module-cache
swiftc -module-cache-path "$PWD/build.noindex/module-cache" Sources/Core.swift Sources/PeerDiscovery.swift Tests/main.swift -o build.noindex/core-tests
./build.noindex/core-tests
