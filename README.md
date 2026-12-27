# Amaury Studio's Live untuk iPhone

Studio siaran langsung: dua tujuan atau lebih sekaligus, login ke YouTube, Twitch, Facebook, dan Kick, jumlah penonton dan komentar, overlay StreamElements, siaran layar, dan rekaman. Memakai iOS 16 ke atas, tanpa pustaka pihak ketiga.

## Isi folder

| Folder | Isi |
| --- | --- |
| `Sumber` | Mesin siaran: penyusun gambar, pengolah suara, pengirim RTMP, penyimpanan terkunci. Dipakai aplikasi dan siaran layar. |
| `Aplikasi` | Tampilan, kamera, overlay web, login, serta penonton dan komentar. |
| `SiaranLayar` | Program kecil yang dijalankan iOS saat layar HP disiarkan. |
| `Uji` | Pengujian otomatis. |

## Membuat aplikasi

Tanpa Mac: buka tab **Actions**, pilih **iPhone**, tekan **Run workflow**. Hasilnya ada di bagian **Artifacts**.

Dengan Mac: pasang Xcode dan [XcodeGen](https://github.com/yonaskolb/XcodeGen), jalankan `xcodegen`, buka `AmauryStudiosLive.xcodeproj`, pilih akun Apple Anda di **Signing & Capabilities** untuk kedua target, lalu tekan Run.

## ID platform

Login baru aktif setelah aplikasi ini didaftarkan ke platformnya. Isi ID-nya di **Settings > Secrets and variables > Actions** dengan nama yang ada di `Akun.xcconfig`. Jangan menaruh ID atau kunci asli di dalam berkas yang ikut tersimpan di sini.
