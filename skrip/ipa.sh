#!/bin/bash
# Membuat berkas untuk iPhone asli. Belum ditandatangani, jadi harus ditandatangani dulu dengan akun Apple sebelum dipasang.
set -euo pipefail
K="$(pwd)/keluaran"
mkdir -p "$K/catatan"
xcodebuild build -scheme AmauryStudiosLive -configuration Release -destination 'generic/platform=iOS' -derivedDataPath Hasil/xcode-hp \
  CODE_SIGNING_ALLOWED=NO COMPILER_INDEX_STORE_ENABLE=NO > "$K/catatan/ipa.txt" 2>&1 || { grep -E 'error:' "$K/catatan/ipa.txt" | sort -u; exit 1; }
rm -rf Hasil/paket
mkdir -p Hasil/paket/Payload
cp -R Hasil/xcode-hp/Build/Products/Release-iphoneos/AmauryStudiosLive.app Hasil/paket/Payload/
# Izin khusus aplikasi disertakan supaya alat penandatangan tahu apa yang harus diminta ke Apple.
cp Hasil/*.entitlements "$K/"
( cd Hasil/paket && zip -qry "$K/AmauryStudiosLive-belum-ditandatangani.ipa" Payload )
ls -l "$K"/*.ipa
