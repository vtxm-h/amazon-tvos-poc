#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
mkdir -p .build
plutil -lint FairPlayPOC.xcodeproj/project.pbxproj
xmllint --noout FairPlayPOC.xcodeproj/xcshareddata/xcschemes/FairPlayPOC.xcscheme
xcrun swiftc -parse App/FairPlayPOCApp.swift
xcrun swiftc -swift-version 5 -warnings-as-errors -module-cache-path .build/ModuleCache \
    App/Playback/*.swift Tests/{EngineProbe,AmazonContextChecks}.swift -o .build/engine-probe
.build/engine-probe "${1:-unit}"

if [[ ${1:-unit} == unit ]]; then
    xcrun swiftc -swift-version 5 -warnings-as-errors -module-cache-path .build/ModuleCache \
        App/Library/{LibraryCatalog,LibraryRepository}.swift Tests/LibraryCatalogChecks.swift -o .build/library-checks
    .build/library-checks
    xcrun swiftc -swift-version 5 -warnings-as-errors -module-cache-path .build/ModuleCache \
        App/Library/{LibraryCatalog,LibraryRepository}.swift App/Library/Import/{PurchaseImport,PurchaseImportStore,PurchaseSnapshotCache}.swift \
        Tests/PurchaseImportChecks.swift -o .build/purchase-import-checks
    .build/purchase-import-checks
    xcrun swiftc -swift-version 5 -warnings-as-errors -module-cache-path .build/ModuleCache \
        App/Library/{LibraryCatalog,LibraryRepository}.swift App/Library/Import/{PurchaseImport,PurchaseImportStore,PurchaseSnapshotCache}.swift \
        Tests/PurchasePersistenceChecks.swift -o .build/purchase-persistence-checks
    .build/purchase-persistence-checks
fi
