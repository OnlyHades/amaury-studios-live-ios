#!/bin/bash
# Membangun aplikasi, lalu mengujinya di iPhone tiruan dengan server siaran sungguhan di Mac ini.
set -uo pipefail
AKAR=$(pwd)
K="$AKAR/keluaran"
mkdir -p "$K/gambar" "$K/rekaman" "$K/catatan" Hasil/server
sebentar() { printf '\n== %s (%ss)\n' "$1" "$SECONDS"; }

Hasil/alat/xcodegen/bin/xcodegen generate --quiet || exit 1

sebentar "Pilih iPhone tiruan"
UDID=$(xcrun simctl list devices available -j | python3 -c '
import json, sys
semua = json.load(sys.stdin)["devices"]
pilihan = [(k, d["udid"]) for k, v in semua.items() if "iOS" in k for d in v if d["name"] == "iPhone 17"]
print(max(pilihan)[1])')
xcrun simctl boot "$UDID" &

sebentar "Periksa cepat"
SDK=$(xcrun --sdk iphonesimulator --show-sdk-path)
ALAS=$(xcrun --sdk iphonesimulator --show-sdk-platform-path)/Developer
periksa() {
  xcrun swiftc -sdk "$SDK" -target arm64-apple-ios16.0-simulator -swift-version 5 -D DEBUG -module-cache-path Hasil/modul/simpan "$@" 2>&1 \
    | grep -E '(error|warning):' | sort -u
}
mkdir -p Hasil/modul
APLIKASI=$(find Sumber Aplikasi -name '*.swift')
{
  periksa -wmo -parse-as-library -enable-testing -emit-module -module-name AmauryStudiosLive -emit-module-path Hasil/modul/AmauryStudiosLive.swiftmodule $APLIKASI
  periksa -typecheck -parse-as-library -application-extension -module-name SiaranLayar Sumber/*.swift SiaranLayar/*.swift
  periksa -typecheck -parse-as-library -D UJI -module-name Uji -I Hasil/modul -I "$ALAS/usr/lib" -F "$ALAS/Library/Frameworks" Uji/*.swift SiaranLayar/*.swift
} | tee "$K/catatan/periksa.txt" | head -150
if grep -q 'error:' "$K/catatan/periksa.txt"; then exit 1; fi

sebentar "Bangun"
xcodebuild build-for-testing -scheme AmauryStudiosLive -destination "id=$UDID" -derivedDataPath Hasil/xcode \
  -parallel-testing-enabled NO COMPILER_INDEX_STORE_ENABLE=NO > "$K/catatan/bangun.txt" 2>&1
HASIL=$?
grep -E '(error|warning):' "$K/catatan/bangun.txt" | sort -u | head -80
if [ $HASIL -ne 0 ]; then
  tail -30 "$K/catatan/bangun.txt"
  exit $HASIL
fi

sebentar "Server siaran"
sertifikat() { # nama
  openssl req -x509 -newkey rsa:2048 -nodes -days 30 -subj "/CN=Uji $1" -keyout "Hasil/server/$1-ca.key" -out "Hasil/server/$1-ca.crt" \
    -addext "basicConstraints=critical,CA:TRUE" -addext "keyUsage=critical,keyCertSign"
  openssl req -newkey rsa:2048 -nodes -subj "/CN=localhost" -keyout "Hasil/server/$1.key" -out "Hasil/server/$1.csr"
  printf 'subjectAltName=DNS:localhost\nextendedKeyUsage=serverAuth\n' > "Hasil/server/$1.ext"
  openssl x509 -req -in "Hasil/server/$1.csr" -CA "Hasil/server/$1-ca.crt" -CAkey "Hasil/server/$1-ca.key" -CAcreateserial -days 30 \
    -extfile "Hasil/server/$1.ext" -out "Hasil/server/$1.crt"
}
server() { # nama port port-aman sertifikat
  cat > "Hasil/server/$1.yml" <<EOF
logLevel: info
rtsp: no
hls: no
webrtc: no
srt: no
moq: no
rtmp: yes
rtmpAddress: :$2
rtmpEncryption: optional
rtmpsAddress: :$3
rtmpServerKey: $AKAR/Hasil/server/$4.key
rtmpServerCert: $AKAR/Hasil/server/$4.crt
authInternalUsers:
  - user: siar
    pass: rahasia
    permissions:
      - action: publish
pathDefaults:
  record: yes
  recordPath: $K/rekaman/$1/%path/%H-%M-%S-%f
  recordFormat: fmp4
paths:
  all_others:
EOF
  Hasil/alat/mediamtx "Hasil/server/$1.yml" > "$K/catatan/server-$1.txt" 2>&1 &
}
{ sertifikat kenal; sertifikat asing; } > "$K/catatan/sertifikat.txt" 2>&1
server A 19351 19361 kenal
server B 19352 19362 kenal
server C 19353 19363 asing
xcrun simctl bootstatus "$UDID" > /dev/null
xcrun simctl keychain "$UDID" add-root-cert Hasil/server/kenal-ca.crt
xcrun simctl status_bar "$UDID" override --time 9:41 --batteryState charged --batteryLevel 100 --wifiBars 3 --cellularBars 4

# Uji meminta foto layar dengan menaruh berkas "minta-NAMA".
( while true; do
    for f in "$K"/minta-*; do
      [ -e "$f" ] || continue
      xcrun simctl io "$UDID" screenshot "$K/gambar/${f##*/minta-}.png" > /dev/null 2>&1
      rm -f "$f"
    done
    sleep 0.2
  done ) &
PEMOTRET=$!

sebentar "Uji"
TEST_RUNNER_KELUAR="$K" xcodebuild test-without-building -scheme AmauryStudiosLive -destination "id=$UDID" -derivedDataPath Hasil/xcode \
  -parallel-testing-enabled NO -resultBundlePath "Hasil/uji.xcresult" > "$K/catatan/uji.txt" 2>&1
HASIL=$?
kill $PEMOTRET
grep -E "Test Case .*(passed|failed)|error:|\[catat\]|Executed|Restarting|crash" "$K/catatan/uji.txt" | head -120
if [ $HASIL -ne 0 ]; then
  find "$HOME/Library/Logs/DiagnosticReports" -name '*.ips' -newer Hasil/alat/mediamtx.tar.gz -exec cp {} "$K/catatan/" \; 2> /dev/null
fi
pkill -INT -f Hasil/alat/mediamtx
sleep 1
sebentar "Selesai"
exit $HASIL
