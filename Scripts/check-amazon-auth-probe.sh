#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
mkdir -p .build
xcrun swiftc -swift-version 5 -warnings-as-errors -module-cache-path .build/ModuleCache \
    App/AmazonService/LoginWithAmazon.swift Tools/AmazonAuthProbe/{AuthorizationEvidence,LWADeviceProbe}.swift Tests/AmazonAuthProbeChecks.swift \
    -o .build/amazon-auth-probe-checks
.build/amazon-auth-probe-checks
