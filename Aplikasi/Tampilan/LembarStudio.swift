import PhotosUI
import SwiftUI

/// Tombol pemilih foto. Hanya foto yang dipilih yang bisa dibaca aplikasi ini.
private struct PemilihFoto<Label: View>: View {
    @EnvironmentObject private var studio: Studio
    @State private var pilihan: PhotosPickerItem?
    let terima: (String) -> Void
    @ViewBuilder let label: () -> Label

    var body: some View {
        PhotosPicker(selection: $pilihan, matching: .images) { label() }
            .onChange(of: pilihan) { p in
                guard let p else { return }
                pilihan = nil
                Task {
                    if let d = try? await p.loadTransferable(type: Data.self), let nama = studio.simpanGambar(d) {
                        terima(nama)
                    } else {
                        studio.pesan = "Foto itu tidak bisa dibuka. Pilih foto lain."
                    }
                }
            }
    }
}

// MARK: Adegan

struct LembarAdegan: View {
    @EnvironmentObject private var studio: Studio
    let lama: Adegan?
    @State private var nama: String
    @State private var sumber: SumberUtama
    @State private var gambar: String
    @State private var gantiGambar = false
    @State private var salah: String?

    init(lama: Adegan?) {
        self.lama = lama
        _nama = State(initialValue: lama?.nama ?? "")
        _sumber = State(initialValue: lama?.sumber ?? .kameraDepan)
        _gambar = State(initialValue: lama?.gambar ?? "")
    }

    var body: some View {
        BingkaiLembar(lama == nil ? "Adegan baru" : "Ubah adegan") {
            if lama == nil { Keterangan("Adegan adalah susunan tampilan yang bisa diganti di tengah siaran.") }
            Isian(label: "Nama adegan", nilai: $nama, salah: salah)
            Subjudul("Gambar utama")
            Pilihan(semua: SumberUtama.allCases, nilai: $sumber) { $0.label }
            if sumber == .gambar {
                PemilihFoto(terima: { gambar = $0; gantiGambar = true }) {
                    Text(gantiGambar ? "Gambar latar terpilih" : gambar.isEmpty ? "Pilih gambar latar" : "Ganti gambar latar")
                }
                .buttonStyle(GayaTombol(jenis: .biasa))
                Keterangan("Tanpa gambar, latarnya gelap polos.")
            }
            if sumber == .layar { Keterangan("Layar HP disiarkan lewat iOS, jadi hanya bisa dipilih sebelum siaran dimulai.") }
            Tombol("Simpan", tekan: simpan)
            if let lama, studio.daftarAdegan.count > 1 {
                Tombol("Hapus adegan", .hapus) {
                    studio.hapusAdegan(lama.id)
                    studio.tutup()
                }
            }
        }
    }

    private func simpan() {
        let n = nama.trimmingCharacters(in: .whitespacesAndNewlines)
        if n.isEmpty { return salah = "Beri nama dulu." }
        if studio.siaran, sumber == .layar, lama?.sumber != .layar { return salah = "Layar HP hanya bisa dipilih saat tidak siaran." }
        var a = lama ?? Adegan(nama: n, sumber: sumber)
        a.nama = n
        a.sumber = sumber
        a.gambar = gambar
        studio.simpanAdegan(a)
        if lama == nil { studio.pakaiAdegan(a.id) }
        studio.tutup()
    }
}

// MARK: Lapisan

struct LembarLapisan: View {
    @EnvironmentObject private var studio: Studio

    var body: some View {
        let a = studio.adegan
        // Yang paling atas di layar tampil paling atas di daftar, sama seperti OBS.
        let urut = Array((a?.lapisan ?? []).reversed())
        BingkaiLembar("Lapisan di \(a?.nama ?? "")") {
            Keterangan("Lapisan tampil di atas gambar utama. Geser dan cubit langsung di pratinjau untuk mengatur letaknya.")
            ForEach(Array(urut.enumerated()), id: \.element.id) { i, x in
                Baris(judul: x.nama, keterangan: x.jenis.label, tekan: { studio.buka(.ubahLapisan(x, baru: false)) }) {
                    TombolIkon(ikon: "chevron.up", nama: "Naikkan \(x.nama)", aktif: i > 0) { tukar(urut, i, -1) }
                    TombolIkon(ikon: "chevron.down", nama: "Turunkan \(x.nama)", aktif: i < urut.count - 1) { tukar(urut, i, 1) }
                    TombolIkon(ikon: x.tampil ? "eye" : "eye.slash", nama: x.tampil ? "Sembunyikan \(x.nama)" : "Tampilkan \(x.nama)") {
                        var y = x
                        y.tampil.toggle()
                        studio.simpanLapisan(y)
                    }
                }
            }
            Subjudul("Tambah lapisan")
            if a?.sumber == .layar { Keterangan("Saat menyiarkan layar, iOS hanya mengizinkan teks dan gambar ikut tampil.") }
            ForEach(tersedia(a)) { j in
                if j == .gambar {
                    PemilihFoto(terima: { nama in
                        studio.simpanLapisan(Self.ukurGambar(Self.awal(j, studio.setelan, isi: nama), studio.setelan))
                        studio.tutup()
                    }) {
                        HStack(spacing: 0) {
                            IsiBaris(judul: j.label, keterangan: Self.keterangan(j))
                            GambarIkon(ikon: "plus")
                        }
                        .padding(.trailing, 4)
                        .background(Warna.panelTerang, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                    }
                    .buttonStyle(.plain)
                } else {
                    let tambah = { studio.buka(.ubahLapisan(Self.awal(j, studio.setelan), baru: true)) }
                    Baris(judul: j.label, keterangan: Self.keterangan(j), tekan: tambah) {
                        TombolIkon(ikon: "plus", nama: "Tambah \(j.label)", tekan: tambah)
                    }
                }
            }
            if urut.contains(where: \.jenis.halamanWeb) {
                Tombol("Muat ulang semua overlay", .biasa) {
                    studio.muatUlangOverlay()
                    studio.tutup()
                }
            }
        }
    }

    private func tersedia(_ a: Adegan?) -> [JenisLapisan] {
        switch a?.sumber {
        case .layar: return [.teks, .gambar]
        // Kamera kecil dan kamera utama tidak boleh berebut kamera yang sama.
        case .gambar: return JenisLapisan.allCases
        default: return JenisLapisan.allCases.filter { $0 != .kamera }
        }
    }

    private func tukar(_ urut: [Lapisan], _ i: Int, _ arah: Int) {
        guard var a = studio.adegan, urut.indices.contains(i + arah) else { return }
        var baru = urut
        baru.swapAt(i, i + arah)
        a.lapisan = baru.reversed()
        studio.simpanAdegan(a)
    }

    static func keterangan(_ j: JenisLapisan) -> String {
        switch j {
        case .streamelements: return "Alert, target, dan bingkai dari akun StreamElements Anda"
        case .web: return "TikFinity, TokElements, Streamlabs, dan lainnya"
        case .teks: return "Judul, info, atau nama akun"
        case .gambar: return "Logo atau bingkai dari galeri"
        case .kamera: return "Wajah Anda di atas gambar"
        }
    }

    static func awal(_ j: JenisLapisan, _ s: Setelan, isi: String = "") -> Lapisan {
        switch j {
        case .streamelements: return Lapisan(jenis: j, nama: "StreamElements", mendatar: s.bentuk == .mendatar)
        case .web: return Lapisan(jenis: j, nama: "Overlay web", mendatar: s.bentuk == .mendatar)
        case .teks: return Lapisan(jenis: j, nama: "Teks", x: 0.1, y: 0.08, lebar: 0.8, tinggi: 0.08)
        case .gambar: return Lapisan(jenis: j, nama: "Gambar", x: 0.3, y: 0.3, lebar: 0.4, tinggi: 0.4, isi: isi)
        case .kamera:
            let l: CGFloat = s.bentuk == .tegak ? 0.36 : 0.2
            return Lapisan(jenis: j, nama: "Kamera kecil", x: 0.04, y: 0.04, lebar: l, tinggi: l * s.rasio, bulat: true)
        }
    }

    /// Mengatur kotak gambar sesuai bentuk aslinya supaya tidak gepeng.
    static func ukurGambar(_ l: Lapisan, _ s: Setelan) -> Lapisan {
        guard let g = Gudang.bukaGambar(l.isi, sisi: 256), g.extent.height > 0 else { return l }
        let bentuk = g.extent.width / g.extent.height
        var h = l
        h.lebar = 0.4
        h.tinggi = h.lebar * s.rasio / bentuk
        if h.tinggi > 0.6 {
            h.lebar *= 0.6 / h.tinggi
            h.tinggi = 0.6
        }
        h.x = (1 - h.lebar) / 2
        h.y = (1 - h.tinggi) / 2
        return h
    }

    /// Membuat overlay selebar kanvas dengan bentuk aslinya, menempel di atas.
    static func paskanOverlay(_ l: Lapisan, _ s: Setelan) -> Lapisan {
        let halaman: CGFloat = l.mendatar ? 16 / 9 : 9 / 16
        var h = l
        h.y = 0
        if halaman >= s.rasio {
            h.x = 0
            h.lebar = 1
            h.tinggi = s.rasio / halaman
        } else {
            h.lebar = halaman / s.rasio
            h.x = (1 - h.lebar) / 2
            h.tinggi = 1
        }
        return h
    }
}

struct LembarUbahLapisan: View {
    @EnvironmentObject private var studio: Studio
    @Environment(\.openURL) private var bukaAlamat
    let awal: Lapisan
    let baru: Bool
    @State private var x: Lapisan
    @State private var salah: String?

    private static let warna: [(nama: String, nilai: UInt32)] = [
        ("Putih", 0xFFFF_FFFF), ("Kuning", 0xFFFF_D166), ("Merah", 0xFFFF_5A4F), ("Hijau", 0xFF5B_E49B), ("Biru", 0xFF6E_C1FF), ("Hitam", 0xFF10_1418)
    ]

    init(x: Lapisan, baru: Bool) {
        awal = x
        self.baru = baru
        _x = State(initialValue: x)
    }

    var body: some View {
        BingkaiLembar(baru ? awal.jenis.label : awal.nama) {
            switch awal.jenis {
            case .streamelements:
                Keterangan("1. Buka StreamElements dan masuk ke akun Anda.\n2. Di daftar overlay, tekan tombol salin tautan.\n3. Kembali ke sini dan tekan Tempel.")
                Tombol("Buka StreamElements", .biasa) {
                    if let u = URL(string: "https://streamelements.com/dashboard/overlays") { bukaAlamat(u) }
                }
                isianWeb
                Keterangan("Overlay tampil di semua tujuan, termasuk TikTok. Tetapi hadiah dan follow dari TikTok belum terbaca oleh StreamElements. Untuk itu, tambah Halaman web lain dari layanan khusus TikTok.")
            case .web:
                Keterangan("Tempel alamat overlay yang biasanya dipasang sebagai Browser Source di OBS.")
                isianWeb
            case .teks:
                Isian(label: "Tulisan", nilai: $x.isi, salah: salah, banyakBaris: true)
                Subjudul("Warna tulisan")
                Pilihan(semua: Self.warna.map(\.nilai), nilai: $x.warna) { w in Self.warna.first { $0.nilai == w }?.nama ?? "" }
                Saklar(label: "Kotak gelap di belakang tulisan", nyala: $x.latar)
            case .gambar:
                PemilihFoto(terima: { nama in
                    var y = x
                    y.isi = nama
                    x = LembarLapisan.ukurGambar(y, studio.setelan)
                }) { Text(x.isi == awal.isi ? "Ganti gambar" : "Gambar baru terpilih") }
                    .buttonStyle(GayaTombol(jenis: .biasa))
            case .kamera:
                Keterangan("Kamera depan tampil kecil di atas gambar.")
                Pilihan(semua: [true, false], nilai: $x.bulat) { $0 ? "Bulat" : "Persegi" }
            }
            Tombol(baru ? "Tambahkan" : "Simpan", tekan: simpan)
            if !baru {
                if awal.lebar < 0.98 || awal.tinggi < 0.98 || awal.x != 0 || awal.y != 0 {
                    Tombol("Taruh di tengah", .biasa) {
                        var y = awal
                        y.x = (1 - y.lebar) / 2
                        y.y = (1 - y.tinggi) / 2
                        studio.simpanLapisan(y)
                        studio.tutup()
                    }
                }
                Tombol("Hapus lapisan", .hapus) {
                    studio.hapusLapisan(awal.id)
                    studio.tutup()
                }
            }
        }
    }

    @ViewBuilder private var isianWeb: some View {
        Isian(label: "Alamat overlay", nilai: $x.isi, bantuan: "Jangan dibagikan. Alamat ini memuat akses ke akun Anda.", salah: salah, rahasia: true, alamat: true)
        Tombol("Tempel", .biasa) {
            guard let t = UIPasteboard.general.string?.trimmingCharacters(in: .whitespacesAndNewlines), !t.isEmpty else { return salah = "Belum ada yang disalin." }
            x.isi = t
            salah = kesalahanOverlay(x.jenis, t)
        }
        Subjudul("Ukuran overlay")
        Pilihan(semua: [false, true], nilai: $x.mendatar) { $0 ? "Mendatar 1920x1080" : "Tegak 1080x1920" }
    }

    private func simpan() {
        var h = x
        h.isi = x.isi.trimmingCharacters(in: .whitespacesAndNewlines)
        switch x.jenis {
        case .streamelements, .web:
            if let s = kesalahanOverlay(x.jenis, h.isi) { return salah = s }
            if awal.isi.isEmpty || awal.mendatar != h.mendatar { h = LembarLapisan.paskanOverlay(h, studio.setelan) }
        case .teks:
            if h.isi.isEmpty { return salah = "Tulis sesuatu dulu." }
            h.nama = String(h.isi.prefix(24))
        case .gambar, .kamera: break
        }
        studio.simpanLapisan(h)
        // Lapisan baru langsung terlihat di pratinjau, jadi daftar di belakangnya ikut ditutup.
        if baru { studio.tumpukan = [] } else { studio.tutup() }
    }
}

// MARK: Suara

struct LembarSuara: View {
    @EnvironmentObject private var studio: Studio

    var body: some View {
        BingkaiLembar("Suara") {
            Saklar(label: "Mikrofon", nyala: ikat({ !$0.mikBisu }, { $0.mikBisu = !$1 }))
            Geser(label: "Volume mikrofon", nilai: ikat({ $0.mik }, { $0.mik = $1 }), batas: 0...200, langkah: 5) { "\($0)%" }
            Subjudul("Saat menyiarkan layar HP")
            Geser(label: "Volume suara HP", nilai: ikat({ $0.dalam }, { $0.dalam = $1 }), batas: 0...150, langkah: 5) { "\($0)%" }
            Keterangan("Suara game dan musik ikut terkirim. Beberapa aplikasi melarang suaranya disiarkan. Pakai earphone supaya suaranya tidak masuk dua kali lewat mikrofon.")
            Subjudul("Bunyi alert overlay")
            Keterangan("Di iPhone, bunyi alert keluar lewat speaker dan terdengar penonton lewat mikrofon. Jadi jangan pakai earphone kalau bunyinya ingin ikut terdengar.")
        }
    }

    private func ikat<T>(_ baca: @escaping (Suara) -> T, _ tulis: @escaping (inout Suara, T) -> Void) -> Binding<T> {
        Binding(get: { baca(studio.suara) }, set: { v in
            var s = studio.suara
            tulis(&s, v)
            studio.aturSuara(s)
        })
    }
}

// MARK: Setelan

struct LembarSetelan: View {
    @EnvironmentObject private var studio: Studio
    @State var s: Setelan

    var body: some View {
        BingkaiLembar("Setelan") {
            if studio.tayang || studio.rekam {
                Keterangan("Setelan video hanya bisa diubah saat tidak siaran dan tidak merekam.", penting: true)
            } else {
                Subjudul("Bentuk siaran")
                Pilihan(semua: Bentuk.allCases, nilai: $s.bentuk) { $0.label }
                Keterangan("Tegak cocok untuk TikTok. Bentuknya sama di semua tujuan.")
                Subjudul("Kualitas gambar")
                Pilihan(semua: Kualitas.allCases, nilai: Binding(get: { s.kualitas }, set: {
                    s.kualitas = $0
                    s.bitrate = $0.bitrateSaran
                })) { $0.label }
                Subjudul("Gerakan")
                Pilihan(semua: [30, 60], nilai: $s.fps) { "\($0) fps" }
                Geser(label: "Kecepatan kirim", nilai: $s.bitrate, batas: 1000...8000, langkah: 250) { angka(Double($0) / 1000, 2) + " Mbps" }
                Saklar(label: "Turunkan otomatis saat internet lambat", keterangan: "Lebih baik gambar sedikit buram daripada siaran putus-putus.", nyala: $s.bitrateOtomatis)
                Tombol("Simpan") {
                    studio.tutup()
                    studio.aturSetelan(s)
                }
            }
            Tombol("Tentang aplikasi", .biasa) { studio.buka(.tentang) }
        }
    }
}

struct LembarTentang: View {
    private var versi: String { Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "" }

    var body: some View {
        BingkaiLembar("Tentang aplikasi") {
            Image("Banner").resizable().scaledToFit()
                .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                .accessibilityLabel("Banner Amaury Studio's")
            Keterangan("Amaury Studio's Live \(versi)", penting: true)
            Keterangan("Studio siaran langsung untuk iPhone. Cara kerjanya terinspirasi dari OBS Studio: adegan, lapisan, dan pengatur suara. Aplikasi ini tidak memakai kode OBS Studio.")
            Keterangan("Aplikasi ini dibuat terpisah dan tidak berafiliasi dengan OBS, StreamElements, TikTok, Restream, YouTube, Facebook, Twitch, atau Kick. Nama-nama itu milik pemiliknya masing-masing.")
            Subjudul("Data Anda")
            Keterangan("Stream key, izin login, dan alamat overlay disimpan terkunci di HP ini. Password Anda tidak pernah masuk ke aplikasi ini, karena login dilakukan di halaman resmi tiap platform. Aplikasi hanya mengirim siaran ke tujuan yang Anda pilih dan membuka overlay yang Anda pasang. Komentar penonton hanya ditampilkan, tidak disimpan.")
        }
    }
}
