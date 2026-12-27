import SwiftUI

extension Komentar {
    /// Nama, dukungan, dan isi komentar dengan warna yang berbeda. `denganPlatform` dipakai kalau komentarnya dari beberapa platform.
    func tulisan(denganPlatform: Bool) -> Text {
        var t = Text("")
        if denganPlatform { t = t + Text(verbatim: jenis.label + "  ").foregroundColor(Warna.redup) }
        t = t + Text(verbatim: nama).foregroundColor(Warna.kuning).fontWeight(.semibold)
        if !hadiah.isEmpty { t = t + Text(verbatim: "  " + hadiah).foregroundColor(Warna.hijau).fontWeight(.semibold) }
        if !isi.isEmpty { t = t + Text(verbatim: "  " + isi).foregroundColor(Warna.teks) }
        return t
    }
}

private extension Collection where Element == Komentar {
    var campur: Bool { Set(map(\.jenis)).count > 1 }
}

/// Komentar terbaru di kiri bawah pratinjau, seperti di TikTok. Hanya untuk penyiar: tidak ikut ke video,
/// dan sentuhan jari diteruskan ke lapisan di bawahnya.
struct KomentarMelayang: View {
    let semua: [Komentar]
    /// Separuh atas pratinjau dibiarkan bersih, supaya wajah penyiar tetap terlihat.
    let tinggi: CGFloat

    var body: some View {
        let akhir = Array(semua.suffix(6))
        // Yang tidak muat dibuang dari yang paling lama, tidak pernah terpotong di tengah tulisan.
        ViewThatFits(in: .vertical) {
            ForEach(Array(akhir.indices), id: \.self) { i in daftar(akhir[i...], akhir.campur) }
            Color.clear.frame(height: 0)
        }
        .frame(maxWidth: .infinity, maxHeight: tinggi, alignment: .bottomLeading)
        .allowsHitTesting(false)
        // Isinya bisa dibaca di lembar Komentar.
        .accessibilityHidden(true)
    }

    private func daftar(_ isi: ArraySlice<Komentar>, _ campur: Bool) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            ForEach(isi) { k in
                k.tulisan(denganPlatform: campur)
                    .font(.system(size: 13))
                    .lineLimit(3)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, 7)
                    .padding(.vertical, 4)
                    .background(Warna.tinta.opacity(0.7), in: RoundedRectangle(cornerRadius: 7, style: .continuous))
            }
        }
        .padding(8)
        .padding(.trailing, 28)
    }
}

/// Jumlah penonton tiap tujuan dan daftar komentar, dengan yang terbaru di atas.
struct LembarKomentar: View {
    @EnvironmentObject private var studio: Studio

    /// Halaman resmi TikTok yang menampilkan penonton dan komentar siaran pemiliknya.
    private static let pantauTiktok = "https://livecenter.tiktok.com/live_monitor"

    var body: some View {
        let tujuan = studio.tujuan.filter { t in studio.tayang ? studio.status.contains { $0.id == t.id } : t.aktif }
        BingkaiLembar("Penonton dan komentar") {
            if tujuan.isEmpty {
                Keterangan("Pilih tujuan siaran dulu. Setelah siaran mulai, jumlah penonton dan komentarnya tampil di sini.")
                Tombol("Pilih tujuan siaran") { studio.ganti(.tujuan) }
            } else {
                ForEach(tujuan) { t in
                    jumlah(t)
                    jalanLain(t)
                }
                Subjudul("Komentar")
                komentar
                Saklar(label: "Tampilkan di atas pratinjau",
                       keterangan: "Hanya Anda yang melihatnya. Penonton ikut melihat kalau layar HP sedang disiarkan dan studio ini terbuka.",
                       nyala: $studio.komentarTampil)
            }
        }
    }

    @ViewBuilder private func jumlah(_ t: Tujuan) -> some View {
        if t.akun != nil, studio.akun.untuk(t.jenis) != nil {
            let p = studio.ramai.tujuan[t.id]
            Keterangan(p?.jumlah.map { "\(t.nama): \($0) penonton" } ?? t.nama, penting: true)
            if let c = p?.catatan ?? menunggu(t, p) { Keterangan(c) }
        } else {
            Keterangan(t.nama, penting: true)
        }
    }

    private func menunggu(_ t: Tujuan, _ p: PenontonTujuan?) -> String? {
        if !studio.tayang { return "Tampil di sini setelah siaran mulai." }
        guard let p else { return "Menunggu siarannya tersambung." }
        return p.jumlah == nil ? "Menunggu angka dari \(t.jenis.label)." : nil
    }

    /// Untuk platform yang tidak mengirim komentarnya ke aplikasi ini.
    @ViewBuilder private func jalanLain(_ t: Tujuan) -> some View {
        if t.jenis == .tiktok || t.jenis == .restream {
            Keterangan("TikTok belum mengizinkan aplikasi lain membaca penonton dan komentarnya. Keduanya ada di LIVE Monitor, halaman resmi TikTok. Masuk di sana dengan akun TikTok Anda.")
            Tombol("Buka LIVE Monitor TikTok", .biasa) { studio.bukaDiBawah(Self.pantauTiktok) }
        } else if t.jenis == .kick, let a = t.akun {
            Keterangan("Kick hanya menampilkan komentar di halamannya sendiri.")
            Tombol("Buka komentar Kick", .biasa) { studio.bukaDiBawah("https://kick.com/popout/\(a.nama)/chat") }
        } else if t.akun == nil {
            Keterangan(studio.akun.untuk(t.jenis)?.terdaftar == true
                       ? "Pakai login \(t.jenis.label), bukan stream key, supaya penonton dan komentarnya tampil di sini."
                       : "Penonton dan komentarnya hanya bisa dilihat di aplikasi atau halaman \(t.jenis.label).")
        }
    }

    @ViewBuilder private var komentar: some View {
        let terbaru = Array(studio.ramai.komentar.suffix(100).reversed())
        if terbaru.isEmpty {
            Keterangan("Belum ada komentar.")
        } else {
            LazyVStack(alignment: .leading, spacing: 12) {
                ForEach(terbaru) { k in
                    k.tulisan(denganPlatform: terbaru.campur)
                        .font(.body)
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityElement(children: .combine)
                }
            }
        }
    }
}
