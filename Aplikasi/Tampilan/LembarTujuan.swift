import AuthenticationServices
import ReplayKit
import SafariServices
import SwiftUI

// MARK: Tujuan siaran

struct LembarTujuan: View {
    @EnvironmentObject private var studio: Studio

    var body: some View {
        BingkaiLembar("Tujuan siaran") {
            Keterangan("Nyalakan dua tujuan atau lebih untuk siaran ke semuanya sekaligus.")
            ForEach(studio.tujuan) { t in
                Baris(judul: t.nama, keterangan: t.belumSiap ?? t.akun.map { "Masuk sebagai \($0.nama)" } ?? "Siap dipakai", tekan: { studio.buka(.ubah(t)) }) {
                    TombolIkon(ikon: "pencil", nama: "Ubah \(t.nama)") { studio.buka(.ubah(t)) }
                    Toggle("Pakai \(t.nama)", isOn: Binding(get: { t.aktif }, set: { v in
                        var x = t
                        x.aktif = v
                        studio.tambahAtauUbah(x)
                    }))
                    .labelsHidden().tint(Warna.hijau).padding(.trailing, 8)
                }
            }
            Subjudul(studio.tujuan.isEmpty ? "Pilih platform" : "Tambah tujuan")
            // Restream ditawarkan di dalam TikTok, karena gunanya memang untuk itu.
            ForEach(JenisTujuan.allCases.filter { $0 != .restream }) { j in
                let tekan = { studio.buka(.ubahTujuan(nil, j, pakaiKunci: false)) }
                Baris(judul: j.label, keterangan: j == .tiktok ? "Login lewat Restream, atau pakai stream key"
                      : studio.akun.untuk(j)?.terdaftar == true ? "Masuk dengan akun, atau pakai stream key" : "Pakai stream key", tekan: tekan) {
                    TombolIkon(ikon: "plus", nama: "Tambah \(j.label)", tekan: tekan)
                }
            }
        }
    }
}

struct LembarUbahTujuan: View {
    @EnvironmentObject private var studio: Studio
    @Environment(\.openURL) private var bukaAlamat
    let lama: Tujuan?
    let jenis: JenisTujuan
    let pakaiKunci: Bool
    @State private var nama: String
    @State private var server: String
    @State private var kunci: String
    @State private var salahServer: String?
    @State private var salahKunci: String?

    init(lama: Tujuan?, jenis: JenisTujuan, pakaiKunci: Bool) {
        self.lama = lama
        self.jenis = jenis
        self.pakaiKunci = pakaiKunci
        _nama = State(initialValue: lama?.nama ?? (jenis == .restream ? JenisTujuan.tiktok : jenis).label)
        _server = State(initialValue: lama?.server ?? jenis.serverBawaan)
        _kunci = State(initialValue: lama?.kunci ?? "")
    }

    private var layanan: Layanan? { pakaiKunci ? nil : studio.akun.untuk(jenis) }

    var body: some View {
        BingkaiLembar(lama?.nama ?? "Tambah \(jenis.label)") {
            if jenis == .tiktok, lama == nil, !pakaiKunci {
                pilihanTiktok
            } else if let layanan, layanan.terdaftar {
                Keterangan("Masuk cukup sekali. Setiap mulai siaran, alamat dan stream key diambil sendiri.")
                Tombol("Masuk dengan \(jenis.label)") { studio.ganti(.masuk(jenis, lama)) }
                if lama == nil {
                    Tombol("Pakai stream key", .biasa) { studio.ganti(.ubahTujuan(nil, jenis, pakaiKunci: true)) }
                } else {
                    Subjudul("Atau pakai stream key")
                    isian
                }
            } else {
                if layanan != nil {
                    Keterangan("Masuk dengan akun \(jenis.label) belum aktif, karena aplikasi ini belum didaftarkan ke \(jenis.label). Untuk sekarang, pakai stream key.")
                }
                isian
            }
        }
    }

    /// TikTok tidak punya login siaran untuk aplikasi umum, jadi jalannya hanya dua ini.
    @ViewBuilder private var pilihanTiktok: some View {
        Keterangan("TikTok hanya membuka login siaran untuk beberapa layanan yang diberi izin khusus. Restream salah satunya, dan bisa dipakai dari aplikasi ini.")
        Tombol("Login lewat Restream") { studio.buka(.ubahTujuan(nil, .restream, pakaiKunci: false)) }
        Keterangan("Tanpa stream key TikTok. Disiapkan sekali, lalu langsung siaran. Restream punya paket gratis, tetapi syaratnya bisa berubah.")
        Tombol("Pakai stream key TikTok", .biasa) { studio.buka(.ubahTujuan(nil, .tiktok, pakaiKunci: true)) }
        Keterangan("Stream key biasanya harus disalin ulang setiap kali siaran.")
    }

    @ViewBuilder private var isian: some View {
        Keterangan(jenis.petunjuk)
        if jenis == .restream {
            Keterangan("1. Buka Restream, lalu buat akun atau masuk.\n2. Tekan Add channel, pilih TikTok, dan login di sana.\n"
                       + "3. Buat New Stream, pilih Encoder, dan salin stream key.\n4. Kembali ke sini dan tekan Tempel.")
            Tombol("Buka Restream", .biasa) { if let u = URL(string: "https://app.restream.io") { bukaAlamat(u) } }
            Keterangan("Key ini milik Restream dan tidak berubah, jadi cukup diisi sekali. TikTok tetap harus menyetujui akun Anda dulu. Judul siaran diatur di Restream.")
        }
        if jenis == .tiktok {
            Keterangan("Kalau halaman itu tidak menampilkan stream key, akun Anda belum diberi akses oleh TikTok. Aplikasi ini tidak bisa membukanya.")
            Tombol("Buka halaman TikTok", .biasa) {
                if let u = URL(string: "https://livecenter.tiktok.com/producer") { bukaAlamat(u) }
            }
        }
        Isian(label: "Nama", nilai: $nama)
        Isian(label: "Alamat server", nilai: $server, bantuan: "Contoh: rtmps://alamat-server/live", salah: salahServer, alamat: true)
        Isian(label: "Stream key", nilai: $kunci, bantuan: "Rahasia, seperti kata sandi. Disimpan terkunci di HP ini.", salah: salahKunci, rahasia: true)
        Tombol("Tempel", .biasa) { tempel(UIPasteboard.general.string ?? "") }
        Tombol("Simpan", tekan: simpan)
        if let lama {
            Tombol("Hapus tujuan", .hapus) {
                studio.simpanTujuan(studio.tujuan.filter { $0.id != lama.id })
                studio.tutup()
            }
        }
    }

    private func tempel(_ teks: String) {
        let s = Salinan(teks)
        if let x = s.server { server = x }
        if let x = s.kunci { kunci = x }
        salahServer = nil
        salahKunci = s.server == nil && s.kunci == nil ? "Belum ada alamat server atau stream key yang disalin." : nil
    }

    private func simpan() {
        var t = lama ?? Tujuan(jenis: jenis, nama: "", server: "", kunci: "")
        let n = nama.trimmingCharacters(in: .whitespacesAndNewlines)
        t.nama = n.isEmpty ? jenis.label : n
        t.server = server.trimmingCharacters(in: .whitespacesAndNewlines)
        t.kunci = kunci.trimmingCharacters(in: .whitespacesAndNewlines)
        // Key TikTok sering diisi belakangan, jadi tujuan tanpa key tetap boleh disimpan.
        var periksa = t
        if t.kunci.isEmpty { periksa.kunci = "x" }
        salahServer = nil
        salahKunci = nil
        if let s = periksa.kesalahan {
            if s.hasPrefix("Stream key") { salahKunci = s } else { salahServer = s }
            return
        }
        studio.tambahAtauUbah(t)
        // Lembar pilihan TikTok tidak perlu muncul lagi setelah tujuannya tersimpan.
        if lama == nil { studio.tumpukan.removeAll { $0 == .ubahTujuan(nil, .tiktok, pakaiKunci: false) } }
        // Key diperbaiki di tengah siaran: langsung dicoba, tujuan lain tidak terganggu.
        if studio.siaran, studio.status.contains(where: { $0.id == t.id && $0.keadaan != .tersiar }) { studio.sambungkanUlang(t.id) }
        studio.tutup()
    }
}

struct LembarStatus: View {
    @EnvironmentObject private var studio: Studio
    let id: String

    var body: some View {
        let s = studio.status.first { $0.id == id }
        let t = studio.tujuan.first { $0.id == id }
        BingkaiLembar(s?.nama ?? "Tujuan siaran") {
            if let s {
                Keterangan(s.pesan ?? s.ringkas.prefix(1).uppercased() + s.ringkas.dropFirst(), penting: true)
                if studio.layar != nil {
                    Keterangan("Tujuan ini dikirim oleh siaran layar. Untuk mengubahnya, hentikan siaran dulu.")
                } else if s.keadaan == .gagal || s.keadaan == .dihentikan {
                    Keterangan("Tujuan lain tetap berjalan.")
                    Tombol("Sambungkan lagi") {
                        studio.tutup()
                        studio.sambungkanUlang(id)
                    }
                    ubahKey(t)
                } else {
                    if s.keadaan == .menyambungUlang {
                        Keterangan("Dicoba lagi otomatis. Tujuan lain tetap berjalan.")
                        ubahKey(t)
                    }
                    Tombol("Putuskan tujuan ini saja", .hapus) {
                        studio.putuskan(id)
                        studio.tutup()
                    }
                }
            }
        }
    }

    @ViewBuilder private func ubahKey(_ t: Tujuan?) -> some View {
        if let t, t.akun == nil { Tombol("Ubah stream key", .biasa) { studio.ganti(.ubah(t)) } }
    }
}

// MARK: Masuk ke akun

struct LembarMasuk: View {
    @EnvironmentObject private var studio: Studio
    @StateObject private var kendali = PengendaliMasuk()
    let jenis: JenisTujuan
    let lama: Tujuan?

    var body: some View {
        BingkaiLembar("Masuk dengan \(jenis.label)") {
            if let s = kendali.salah {
                Keterangan(s, penting: true)
                Tombol("Coba lagi", tekan: mulai)
                Tombol("Pakai stream key", .biasa) { studio.ganti(.ubahTujuan(lama, jenis, pakaiKunci: true)) }
            } else if let k = kendali.kode {
                // Kodenya paling atas, supaya tetap terlihat di atas halaman login yang terbuka sebagian.
                Text(k)
                    .font(.system(.largeTitle, design: .monospaced).weight(.bold))
                    .foregroundColor(Warna.kuning)
                    .minimumScaleFactor(0.5).lineLimit(1)
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 18)
                    .background(Warna.panelTerang, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                Keterangan("Pastikan kode di halaman \(jenis.label) sama dengan ini, lalu setujui. Halamannya tertutup sendiri setelah itu.")
                bukaLagi
            } else if kendali.alamat != nil {
                Keterangan("Setujui di halaman \(jenis.label). Halamannya tertutup sendiri setelah itu.")
                bukaLagi
            } else {
                Keterangan("Membuka halaman login \(jenis.label).")
            }
        }
        .sheet(item: $kendali.halaman) { h in
            Peramban(alamat: h.alamat)
                .ignoresSafeArea()
                .presentationDetents(kendali.kode == nil ? [.large] : [.fraction(0.62), .large])
        }
        .onAppear(perform: mulai)
        .onDisappear { kendali.berhenti() }
    }

    private var bukaLagi: some View {
        Tombol("Buka lagi halaman \(jenis.label)", .biasa) { if let a = kendali.alamat { kendali.buka(a) } }
    }

    private func mulai() {
        guard let l = studio.akun.untuk(jenis) else { return }
        kendali.mulai(l) { a in
            // Satu channel YouTube hanya punya satu jalur video, jadi tidak bisa dipakai dua tujuan sekaligus.
            if studio.tujuan.contains(where: { $0.jenis == jenis && $0.id != lama?.id && $0.akun?.id == a.id }) {
                throw GagalAkun("Akun \(a.nama) sudah terhubung di tujuan lain. Pakai akun lain, atau ubah tujuan yang sudah ada.")
            }
            var t = lama ?? Tujuan(jenis: jenis, nama: jenis.label, server: jenis.serverBawaan, kunci: "")
            t.akun = a
            t.kunci = ""
            t.idSiaran = ""
            studio.tambahAtauUbah(t)
            studio.ganti(.akun(t))
        }
    }
}

@MainActor
final class PengendaliMasuk: NSObject, ObservableObject, LayarLogin, ASWebAuthenticationPresentationContextProviding {
    struct Halaman: Identifiable {
        let alamat: URL
        var id: String { alamat.absoluteString }
    }

    @Published private(set) var kode: String?
    @Published private(set) var alamat: URL?
    @Published private(set) var salah: String?
    @Published var halaman: Halaman?
    private var kerja: Task<Void, Never>?
    private var sesi: ASWebAuthenticationSession?

    func mulai(_ l: Layanan, selesai: @escaping @MainActor (Akun) throws -> Void) {
        berhenti()
        kode = nil
        alamat = nil
        salah = nil
        kerja = Task {
            do {
                let a = try await l.masuk(self)
                halaman = nil
                try selesai(a)
            } catch {
                guard !Task.isCancelled else { return }
                halaman = nil
                salah = Studio.jelaskan(error, l.label)
            }
        }
    }

    func berhenti() {
        kerja?.cancel()
        kerja = nil
    }

    func buka(_ alamat: URL) {
        self.alamat = alamat
        halaman = Halaman(alamat: alamat)
    }

    func kode(_ kode: String, _ alamat: URL) {
        self.kode = kode
        self.alamat = alamat
    }

    func mintaIzin(_ alamat: URL, skema: String) async throws -> URL {
        try await withCheckedThrowingContinuation { k in
            let s = ASWebAuthenticationSession(url: alamat, callbackURLScheme: skema) { u, _ in
                if let u { k.resume(returning: u) } else { k.resume(throwing: GagalAkun("Login dibatalkan.")) }
            }
            s.presentationContextProvider = self
            sesi = s
            s.start()
        }
    }

    func presentationAnchor(for session: ASWebAuthenticationSession) -> ASPresentationAnchor { Studio.jendela ?? ASPresentationAnchor() }
}

/// Browser di dalam aplikasi, supaya proses login tidak terputus karena berpindah aplikasi.
struct Peramban: UIViewControllerRepresentable {
    let alamat: URL

    func makeUIViewController(context: Context) -> SFSafariViewController { SFSafariViewController(url: alamat) }
    func updateUIViewController(_ c: SFSafariViewController, context: Context) {}
}

/// Tujuan yang sudah terhubung dengan akun.
struct LembarAkun: View {
    @EnvironmentObject private var studio: Studio
    let t: Tujuan
    @State private var nama: String
    @State private var privasi: Privasi
    @State private var untukAnak: Bool

    init(t: Tujuan) {
        self.t = t
        _nama = State(initialValue: t.nama)
        _privasi = State(initialValue: t.privasi)
        _untukAnak = State(initialValue: t.untukAnak)
    }

    var body: some View {
        let habis = t.akun?.habis == true
        BingkaiLembar(t.nama) {
            if habis {
                Keterangan("Izin untuk \(t.akun?.nama ?? t.nama) sudah habis.", penting: true, warna: Warna.kuning)
                Tombol("Masuk lagi") { studio.ganti(.masuk(t.jenis, t)) }
            } else {
                Keterangan("Terhubung sebagai \(t.akun?.nama ?? "")", penting: true)
                Keterangan("Setiap mulai siaran, alamat dan stream key diambil sendiri.")
            }
            if t.jenis == .facebook { Keterangan("Siaran tampil di profil Facebook Anda.") }
            Isian(label: "Nama", nilai: $nama)
            if t.jenis == .youtube {
                Subjudul("Siapa yang bisa menonton")
                Pilihan(semua: Privasi.allCases, nilai: $privasi) { $0.label }
                Saklar(label: "Dibuat untuk anak-anak",
                       keterangan: "YouTube mewajibkan jawaban ini. Nyalakan hanya kalau siarannya memang ditujukan untuk anak-anak.", nyala: $untukAnak)
            }
            Tombol("Simpan", habis ? .biasa : .utama) {
                let n = nama.trimmingCharacters(in: .whitespacesAndNewlines)
                studio.gudang.ubahTujuan(t.id) {
                    $0.nama = n.isEmpty ? t.jenis.label : n
                    $0.privasi = privasi
                    $0.untukAnak = untukAnak
                }
                studio.perbaruiTujuan()
                studio.tutup()
            }
            Tombol("Keluar dari akun", .biasa) {
                studio.akun.keluar(t.id)
                studio.perbaruiTujuan()
                studio.tutup()
                studio.pesan = "Akun \(t.jenis.label) sudah dilepas dari aplikasi ini."
            }
            Tombol("Hapus tujuan", .hapus) {
                studio.akun.keluar(t.id)
                studio.simpanTujuan(studio.gudang.tujuan.filter { $0.id != t.id })
                studio.tutup()
            }
        }
    }
}

// MARK: Mulai dan berhenti

/// Menyiapkan tujuan yang memakai login, bersamaan, sebelum siaran dimulai.
@MainActor
final class PersiapanSiaran: ObservableObject {
    @Published private(set) var sibuk = false
    @Published var masalah: String?
    @Published private(set) var siap: [String: Tujuan] = [:]
    @Published private(set) var pernahGagal = false
    /// true jika semua sudah siap, dan tinggal menekan tombol siaran layar milik iOS.
    @Published private(set) var menungguLayar = false
    private var dimulai = false
    private var ditutup = false
    private let studio: Studio

    init(studio: Studio) { self.studio = studio }

    func siapkan(_ aktif: [Tujuan]) async {
        sibuk = true
        masalah = nil
        let gagal = await withTaskGroup(of: String?.self) { g in
            for t in aktif where t.akun != nil && siap[t.id] == nil { g.addTask { await self.satu(t) } }
            var h: [String] = []
            for await x in g { if let x { h.append(x) } }
            return h
        }
        sibuk = false
        guard !ditutup else { return }
        if gagal.isEmpty {
            mulai(aktif)
        } else {
            masalah = gagal.sorted().joined(separator: "\n\n")
            pernahGagal = true
            studio.perbaruiTujuan()
        }
    }

    private func satu(_ t: Tujuan) async -> String? {
        do {
            let x = try await studio.akun.siapkan(t.id)
            if ditutup { studio.akun.akhiri(t.id, batal: true) } else { siap[t.id] = x }
            return nil
        } catch {
            return "\(t.nama): \(Studio.jelaskan(error, t.jenis.label))"
        }
    }

    func mulai(_ daftar: [Tujuan]) {
        let d = daftar.map { siap[$0.id] ?? $0 }
        if studio.adegan?.sumber == .layar {
            for t in d { if let s = t.kesalahan { return masalah = "\(t.nama): \(s)" } }
            studio.titipkanLayar(d)
            menungguLayar = true
            return
        }
        if let salah = studio.mulaiSiaran(d) { return masalah = salah }
        dimulai = true
        studio.tumpukan = []
    }

    /// Batal siaran: yang terlanjur dibuat di platform dihapus lagi.
    func tutup() {
        guard !ditutup else { return }
        ditutup = true
        if menungguLayar { dimulai = !studio.batalkanLayar() }
        if !dimulai { siap.keys.forEach { studio.akun.akhiri($0, batal: true) } }
        studio.perbaruiTujuan()
    }
}

struct LembarMulai: View {
    @EnvironmentObject private var studio: Studio
    @StateObject private var persiapan: PersiapanSiaran
    @State private var judul: String
    @State private var salahJudul: String?

    init(studio: Studio) {
        _persiapan = StateObject(wrappedValue: PersiapanSiaran(studio: studio))
        _judul = State(initialValue: studio.gudang.judul)
    }

    private var aktif: [Tujuan] { studio.tujuan.filter(\.aktif) }
    private var berjudul: [Tujuan] { aktif.filter { $0.akun != nil && studio.akun.untuk($0.jenis)?.pakaiJudul == true } }
    private var layar: Bool { studio.adegan?.sumber == .layar }

    var body: some View {
        Group {
            if persiapan.menungguLayar { langkahLayar } else { daftar }
        }
        .interactiveDismissDisabled(persiapan.sibuk)
        .onDisappear { persiapan.tutup() }
    }

    private var daftar: some View {
        BingkaiLembar("Mulai siaran") {
            ForEach(aktif) { t in
                let salah = t.belumSiap
                Baris(judul: t.nama, keterangan: salah ?? t.akun.map { "Masuk sebagai \($0.nama)" } ?? "Siap",
                      titik: salah == nil ? Warna.hijau : Warna.kuning, tekan: { studio.buka(.ubah(t)) }) {
                    TombolIkon(ikon: "pencil", nama: "Ubah \(t.nama)") { studio.buka(.ubah(t)) }
                }
            }
            if !berjudul.isEmpty {
                Isian(label: "Judul siaran", nilai: $judul, bantuan: "Tampil di " + berjudul.map(\.nama).joined(separator: " dan ") + ".", salah: salahJudul)
            }
            if aktif.contains(where: { $0.jenis == .tiktok }) {
                Keterangan("Stream key TikTok biasanya baru untuk setiap siaran. Pastikan yang dipakai adalah key hari ini.")
            }
            if aktif.count > 1 {
                Keterangan("Di layar siaran TikTok, jangan tampilkan nama atau tautan platform lain. Pedoman TikTok melarangnya.")
            }
            if layar, studio.adegan?.lapisan.contains(where: { $0.tampil && ($0.jenis.halamanWeb || $0.jenis == .kamera) }) == true {
                Keterangan("Overlay StreamElements, halaman web, dan kamera kecil tidak ikut tampil saat menyiarkan layar. iOS membatasinya. Teks dan gambar tetap tampil.",
                           penting: true, warna: Warna.kuning)
            }
            if layar, studio.setelan != studio.setelan.untukLayar {
                Keterangan("Siaran layar memakai paling tinggi 720p 30 fps, karena iOS membatasi memorinya.")
            }
            Keterangan(kebutuhan)
            if studio.hematData { Keterangan("HP sedang memakai kuota data, bukan Wi-Fi.", penting: true) }
            if let m = persiapan.masalah { Keterangan(m, penting: true, warna: Warna.kuning) }
            Tombol(persiapan.sibuk ? "Menyiapkan siaran" : persiapan.pernahGagal ? "Coba lagi" : aktif.count > 1 ? "Siarkan ke \(aktif.count) tujuan" : "Siarkan ke \(aktif.first?.nama ?? "")",
                   tekan: tekan)
                .disabled(persiapan.sibuk || aktif.isEmpty)
            let bisa = aktif.filter { $0.belumSiap == nil && ($0.akun == nil || persiapan.siap[$0.id] != nil) }
            if persiapan.pernahGagal, !persiapan.sibuk, !bisa.isEmpty, bisa.count < aktif.count {
                Tombol("Siarkan ke " + bisa.map(\.nama).joined(separator: " dan ") + " saja", .biasa) { persiapan.mulai(bisa) }
            }
            Tombol("Atur tujuan", .biasa) { studio.ganti(.tujuan) }.disabled(persiapan.sibuk)
        }
    }

    private var kebutuhan: String {
        let kbps = (studio.setelan.bitrate + 128) * aktif.count
        return "Butuh internet unggah sekitar \(angka(Double(kbps) / 1000, 1)) Mbps, atau \(kbps * 60 / 8 / 1000) MB per menit."
    }

    private func tekan() {
        // Semua yang bisa menggagalkan siaran diperiksa dulu, sebelum ada yang dibuat di platform.
        for t in aktif { if let s = t.belumSiap { return persiapan.masalah = "\(t.nama): \(s)" } }
        if let h = studio.halangan() { return persiapan.masalah = h }
        if !berjudul.isEmpty {
            let j = judul.trimmingCharacters(in: .whitespacesAndNewlines)
            if j.isEmpty { return salahJudul = "Isi judulnya dulu." }
            salahJudul = nil
            studio.gudang.judul = j
        }
        Task { await persiapan.siapkan(aktif) }
    }

    private var langkahLayar: some View {
        BingkaiLembar("Satu langkah lagi") {
            Keterangan("Tujuan sudah siap. Tekan tombol di bawah, lalu di kotak yang muncul:", penting: true)
            Keterangan("1. Pilih Amaury Studio's Live.\n2. Nyalakan Mikrofon kalau suara Anda ingin ikut terdengar.\n3. Tekan Mulai Siaran.")
            if let m = persiapan.masalah { Keterangan(m, penting: true, warna: Warna.kuning) }
            ZStack {
                Text("Siarkan layar HP")
                    .font(.body.weight(.semibold))
                    .foregroundColor(Warna.tinta)
                    .frame(maxWidth: .infinity, minHeight: 48)
                    .background(Warna.kuning, in: Capsule())
                    .accessibilityHidden(true)
                TombolSiaranLayar().accessibilityLabel("Siarkan layar HP")
            }
            .frame(height: 48)
            Keterangan("Setelah hitungan mundur, semua yang tampil di HP ikut terlihat penonton, termasuk notifikasi. Nyalakan mode Fokus dulu kalau perlu.")
            Tombol("Batal", .biasa) { studio.tumpukan = [] }
        }
    }
}

/// iOS hanya mengizinkan siaran layar dimulai lewat tombol buatannya sendiri. Tombol itu ditaruh di atas tombol kuning.
private struct TombolSiaranLayar: UIViewRepresentable {
    final class Tombol: RPSystemBroadcastPickerView {
        override func layoutSubviews() {
            super.layoutSubviews()
            for b in subviews.compactMap({ $0 as? UIButton }) {
                b.frame = bounds
                b.setImage(nil, for: .normal)
            }
        }
    }

    func makeUIView(context: Context) -> Tombol {
        let v = Tombol(frame: CGRect(x: 0, y: 0, width: 200, height: 48))
        v.preferredExtension = (Bundle.main.bundleIdentifier ?? "") + ".siaranlayar"
        v.showsMicrophoneButton = true
        return v
    }

    func updateUIView(_ v: Tombol, context: Context) {}
}

struct LembarHentikan: View {
    @EnvironmentObject private var studio: Studio

    var body: some View {
        BingkaiLembar("Hentikan siaran?") {
            Keterangan("Siaran di semua tujuan akan berakhir.")
            Tombol("Hentikan siaran") {
                studio.tutup()
                studio.hentikanSiaran()
            }
            Tombol("Lanjut siaran", .biasa) { studio.tutup() }
        }
    }
}
