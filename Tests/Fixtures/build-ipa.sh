#!/usr/bin/env bash
# A private scratch directory is supplied by FixtureSupport. Never build in the checkout.
set -euo pipefail
export COPYFILE_DISABLE=1
cd "$(dirname "$0")"
work="${1:?Expected a fresh absolute scratch directory}"
[[ "$work" = /* && -d "$work" ]]
mkdir "$work/projects"
for name in OrchardProbe OrchardVariant; do
    source_dir="$work/projects/$name"
    cp -R ProbeSource "$source_dir"
    if [[ "$name" = OrchardVariant ]]; then
        sed -i '' -e 's/OrchardCatalog/OrchardBasket/g' -e 's/countOrchardPebbles/countBasketPebbles/g' \
            "$source_dir/main.m" "$source_dir/references.json" "$source_dir/probe.js"
        cp ../../Resources/VisualAssets/Brand/app_logo.png "$source_dir/pebble.png"
    fi

    products="$work/products/$name"
    xcrun xcodebuild -quiet -project "$source_dir/OrchardProbe.xcodeproj" \
        -scheme OrchardProbe -configuration Release -sdk iphoneos ARCHS=arm64 \
        -destination 'generic/platform=iOS' -derivedDataPath "$work/derived/$name" \
        CODE_SIGNING_ALLOWED=NO CODE_SIGNING_REQUIRED=NO CODE_SIGN_IDENTITY= \
        "CONFIGURATION_BUILD_DIR=$products" COMPRESS_PNG_FILES=YES \
        COPY_PHASE_STRIP=NO STRIP_INSTALLED_PRODUCT=NO ENABLE_DEBUG_DYLIB=NO build

    mkdir -p "$work/$name/Payload"
    cp -R "$products/OrchardProbe.app" "$work/$name/Payload/"
    (cd "$work/$name" && /usr/bin/zip -q -r "$work/$name.ipa" Payload)
done
