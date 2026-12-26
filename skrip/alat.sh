#!/bin/bash
# Mengambil XcodeGen dan server siaran penguji. Sidik jarinya diperiksa supaya berkasnya tidak bisa diganti orang lain.
set -euo pipefail
mkdir -p Hasil/alat
cd Hasil/alat

ambil() {
  curl -fsSL --retry 3 -o "$2" "$1"
  echo "$3  $2" | shasum -a 256 -c -
}

ambil https://github.com/yonaskolb/XcodeGen/releases/download/2.49.1/xcodegen.zip xcodegen.zip \
  85a9fc411a8d0c1679093b9cd56f6cc4d6b360758eb8a0819cc730e10730f63b
unzip -q -o xcodegen.zip
ambil https://github.com/bluenviron/mediamtx/releases/download/v1.23.0/mediamtx_v1.23.0_darwin_arm64.tar.gz mediamtx.tar.gz \
  b1de2d7b13fa7c902c1bbd484f8ac90ff2b53cade58b1b893192aa734914b80a
tar -xzf mediamtx.tar.gz mediamtx
