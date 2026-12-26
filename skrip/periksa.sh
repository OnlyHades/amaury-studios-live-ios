#!/bin/bash
# Memeriksa semua kode tanpa membuat aplikasinya, lalu menampilkan seluruh kesalahannya.
SDK=$(xcrun --sdk iphonesimulator --show-sdk-path)
ALAS=$(xcrun --sdk iphonesimulator --show-sdk-platform-path)/Developer
periksa() {
  xcrun swiftc -sdk "$SDK" -target arm64-apple-ios16.0-simulator -swift-version 5 -D DEBUG -module-cache-path Hasil/modul/simpan "$@" 2>&1 \
    | grep -E '(error|warning):' | sort -u
}
mkdir -p Hasil/modul
APLIKASI=$(find Sumber Aplikasi -name '*.swift')
periksa -wmo -parse-as-library -enable-testing -emit-module -module-name AmauryStudiosLive -emit-module-path Hasil/modul/AmauryStudiosLive.swiftmodule $APLIKASI
periksa -typecheck -parse-as-library -application-extension -module-name SiaranLayar Sumber/*.swift SiaranLayar/*.swift
periksa -typecheck -parse-as-library -D UJI -module-name Uji -I Hasil/modul -I "$ALAS/usr/lib" -F "$ALAS/Library/Frameworks" Uji/*.swift SiaranLayar/*.swift
