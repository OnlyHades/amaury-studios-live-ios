import AVFoundation
import Network
import Photos
import SwiftUI

/// Lembar yang terbuka di atas studio. Ditumpuk, jadi tombol kembali selalu tahu tujuannya.
enum Lembar: Equatable {
    case tujuan
    case ubahTujuan(Tujuan?, JenisTujuan, pakaiKunci: Bool)
    case masuk(JenisTujuan, Tujuan?)
    case akun(Tujuan)
    case status(String)
    case komentar
    case mulai
    case hentikan
    case adegan(Adegan?)
    case lapisan
    case ubahLapisan(Lapisan, baru: Bool)
    case suara
    case setelan
    case tentang
}

struct HalamanBawah: Identifiable, Equatable {
    let alamat: URL
    var id: String { alamat.absoluteString }
}

/// Pengendali studio: menyatukan kamera, overlay, mesin siaran, dan data yang tersimpan.
@MainActor
final class Studio: ObservableObject {
    let gudang: Gudang
    private(set) var akun: PengelolaAkun
    let kamera = Kamera()

    @Published private(set) var siaran = false
    @Published private(set) var mulai = Date()
    @Published private(set) var rekam = false
    @Published private(set) var status: [StatusTujuan] = []
    @Published private(set) var daftarAdegan: [Adegan]
    @Published private(set) var adeganAktif: String
    @Published private(set) var setelan: Setelan
    @Published private(set) var suara: Suara
    /// Target kualitas sekarang dalam bit per detik. Turun kalau internet melambat.
    @Published private(set) var target = 0
    @Published private(set) var puncak: Float = 0
    @Published private(set) var tujuan: [Tujuan]
    @Published private(set) var izin: Bool
    /// Siaran layar yang sedang berjalan di luar aplikasi.
    @Published private(set) var layar: KabarLayar?
    @Published private(set) var hematData = false
    @Published var pesan: String?
    @Published var tumpukan: [Lembar] = []
    /// Penonton dan komentar dari tujuan yang memakai login.
    @Published private(set) var ramai = Ramai()
    @Published var komentarTampil: Bool { didSet { gudang.komentarTampil = komentarTampil } }
    /// Halaman resmi platform yang terbuka di separuh bawah layar.
    @Published var halamanBawah: HalamanBawah?

    private let pemantau = Pemantau()
    /// iOS hanya bisa menampilkan satu lembar, jadi yang berikutnya menunggu yang lama selesai menutup.
    private var halamanBerikut: HalamanBawah?
    private var lembarBerikut: Lembar?

    private(set) var mesin: MesinSiaran
    /// Gambar jadi untuk pratinjau. Dipanggil di antrean mesin.
    let pratinjau = Pratinjau()

    private var halaman: [String: HalamanWeb] = [:]
    private var gambarTerpasang: [String: String] = [:]
    private var berkasRekaman: URL?
    private var didepan = true
    private var detikTanpaKabar = 0
    private var jaringan = NWPathMonitor()
    private var jam: Timer?
    private var tugasLatar = UIBackgroundTaskIdentifier.invalid

    var adegan: Adegan? { daftarAdegan.first { $0.id == adeganAktif } ?? daftarAdegan.first }
    /// Siaran apa pun, dari kamera maupun dari layar HP.
    var tayang: Bool { siaran || layar != nil }

    init(gudang: Gudang = Gudang(), akun: PengelolaAkun? = nil) {
        self.gudang = gudang
        self.akun = akun ?? PengelolaAkun(gudang: gudang)
        let a = gudang.adegan
        daftarAdegan = a
        let aktif = gudang.adeganAktif
        adeganAktif = a.contains { $0.id == aktif } ? aktif : a[0].id
        setelan = gudang.setelan
        suara = gudang.suara
        tujuan = gudang.tujuan
        izin = Self.punyaIzin
        komentarTampil = gudang.komentarTampil
        mesin = MesinSiaran(setelan: gudang.setelan, adegan: a[0])
        // Adegan bawaan dibuat baru setiap kali dibaca, jadi disimpan supaya nomornya tetap.
        gudang.adegan = a
        gudang.adeganAktif = adeganAktif
        kamera.masalah = { [weak self] in self?.pesan = $0 }
        pemantau.berubah = { [weak self] in self?.ramai = $0 }
        pasangMesin()
        jaringan.pathUpdateHandler = { [weak self] p in
            let mahal = p.isExpensive
            DispatchQueue.main.async { self?.hematData = mahal }
        }
        jaringan.start(queue: DispatchQueue(label: "jaringan"))
        jam = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.periksaLayar() }
        }
        periksaLayar()
        // Aplikasi tertutup sebelum siaran layarnya sempat dimulai.
        let titipan = gudang.idLayar
        if batalkanLayar() { titipan.forEach { self.akun.akhiri($0, batal: true) } }
    }

    // MARK: Mesin dan bahan gambar

    private func pasangMesin() {
        let m = mesin
        m.pratinjau = { [pratinjau] in pratinjau.tampilkan($0) }
        m.statusBerubah = { [weak self] in self?.statusBerubah($0) }
        m.tiapDetik = { [weak self] target, puncak in
            guard let self else { return }
            if self.siaran, self.target != target { self.target = target }
            self.puncak = self.siaran || self.rekam ? puncak : 0
        }
        kamera.gambar = { [weak m] in m?.terimaKamera($0, waktu: $1) }
        kamera.suara = { [weak m] in m?.pencampur.terima(.mik, $0) }
        aturVolume()
        gambarTerpasang = [:]
        halaman.values.forEach { $0.hancurkan() }
        halaman = [:]
        terapkan()
    }

    private func aturVolume() {
        mesin.pencampur.aturVolume(.mik, suara.mikBisu ? 0 : Float(suara.mik) / 100)
    }

    /// Menyalakan atau mematikan kamera, mikrofon, dan mesin sesuai keadaan sekarang.
    private func terapkan() {
        guard let a = adegan else { return }
        mesin.pakai(a)
        pasangGambar(a)
        pasangHalaman()
        // Selama layar HP disiarkan, kamera dan mikrofon dilepas supaya tidak berebut.
        let hidup = izin && layar == nil && (didepan || siaran)
        guard hidup else {
            kamera.pakai(nil, setelan)
            kamera.mikrofon(false)
            mesin.padamkan()
            return
        }
        let sisi: AVCaptureDevice.Position?
        switch a.sumber {
        case .kameraDepan: sisi = .front
        case .kameraBelakang: sisi = .back
        case .layar, .gambar: sisi = a.lapisan.contains { $0.jenis == .kamera && $0.tampil } ? .front : nil
        }
        if didepan { kamera.pakai(sisi, setelan) }
        kamera.mikrofon(true)
        mesin.nyalakan()
    }

    private func pasangGambar(_ a: Adegan) {
        var perlu = [String: String]()
        if a.sumber == .gambar, !a.gambar.isEmpty { perlu["latar"] = a.gambar }
        for l in a.lapisan where l.jenis == .gambar { perlu[l.id] = l.isi }
        for (k, v) in gambarTerpasang where perlu[k] != v { mesin.pasang(nil, untuk: k) }
        for (k, v) in perlu where gambarTerpasang[k] != v {
            mesin.pasang(Gudang.bukaGambar(v), untuk: k)
        }
        gambarTerpasang = perlu
    }

    private func pasangHalaman() {
        let perlu = daftarAdegan.flatMap(\.lapisan).filter { $0.jenis.halamanWeb && $0.tampil && !$0.isi.isEmpty }
        for (id, h) in halaman where !perlu.contains(where: { $0.id == id && $0.isi == h.alamat && $0.mendatar == h.mendatar }) {
            h.hancurkan()
            halaman[id] = nil
        }
        for l in perlu where halaman[l.id] == nil {
            let id = l.id, nama = l.nama
            halaman[id] = HalamanWeb(
                alamat: l.isi, mendatar: l.mendatar, lebarFoto: min(l.mendatar ? 1920 : 1080, max(setelan.lebar, 720)),
                kabar: { [weak self] in if let s = $0 { self?.pesan = "\(nama): \(s)" } },
                hasil: { [mesin] in mesin.pasang($0, untuk: id) })
        }
        pasangKeJendela()
    }

    /// Dipanggil lagi setelah jendela aplikasi siap.
    func pasangKeJendela() {
        guard let j = Self.jendela else { return }
        halaman.values.forEach { $0.pasang(di: j) }
    }

    static var jendela: UIWindow? {
        UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.flatMap(\.windows).first { $0.windowLevel == .normal }
    }

    func muatUlangOverlay() { halaman.values.forEach { $0.muatUlang() } }

    // MARK: Izin

    static var punyaIzin: Bool {
        #if targetEnvironment(simulator)
        return true
        #else
        return AVCaptureDevice.authorizationStatus(for: .video) == .authorized && AVCaptureDevice.authorizationStatus(for: .audio) == .authorized
        #endif
    }

    /// Kalau pengguna pernah menolak, iOS tidak lagi menampilkan pertanyaannya. Jalannya lewat Pengaturan.
    func mintaIzin() {
        let ditolak = [AVMediaType.video, .audio].contains { [.denied, .restricted].contains(AVCaptureDevice.authorizationStatus(for: $0)) }
        if ditolak {
            if let u = URL(string: UIApplication.openSettingsURLString) { UIApplication.shared.open(u) }
            return
        }
        Task {
            _ = await AVCaptureDevice.requestAccess(for: .video)
            _ = await AVCaptureDevice.requestAccess(for: .audio)
            izin = Self.punyaIzin
            terapkan()
        }
    }

    // MARK: Adegan dan lapisan

    func pakaiAdegan(_ id: String) {
        guard id != adeganAktif else { return }
        if siaran, daftarAdegan.first(where: { $0.id == id })?.sumber == .layar {
            pesan = "Layar HP disiarkan lewat iOS. Hentikan siaran ini dulu, lalu mulai lagi dari adegan Layar HP."
            return
        }
        adeganAktif = id
        gudang.adeganAktif = id
        terapkan()
    }

    func simpanAdegan(_ a: Adegan) {
        if let i = daftarAdegan.firstIndex(where: { $0.id == a.id }) { daftarAdegan[i] = a } else { daftarAdegan.append(a) }
        gudang.adegan = daftarAdegan
        terapkan()
    }

    func hapusAdegan(_ id: String) {
        guard daftarAdegan.count > 1 else { return }
        daftarAdegan.removeAll { $0.id == id }
        gudang.adegan = daftarAdegan
        if !daftarAdegan.contains(where: { $0.id == adeganAktif }) {
            adeganAktif = daftarAdegan[0].id
            gudang.adeganAktif = adeganAktif
        }
        terapkan()
    }

    func simpanLapisan(_ l: Lapisan) {
        guard var a = adegan else { return }
        if let i = a.lapisan.firstIndex(where: { $0.id == l.id }) { a.lapisan[i] = l } else { a.lapisan.append(l) }
        simpanAdegan(a)
    }

    func hapusLapisan(_ id: String) {
        guard var a = adegan else { return }
        a.lapisan.removeAll { $0.id == id }
        simpanAdegan(a)
    }

    /// Memindahkan lapisan selagi jari masih menyentuh layar. Belum disimpan.
    func geserLapisan(_ l: Lapisan) {
        guard var a = adegan, let i = a.lapisan.firstIndex(where: { $0.id == l.id }) else { return }
        a.lapisan[i] = l
        mesin.pakai(a)
    }

    func balikKamera() {
        guard var a = adegan, a.sumber.kamera else {
            pesan = "Adegan ini tidak memakai kamera."
            return
        }
        a.sumber = a.sumber == .kameraDepan ? .kameraBelakang : .kameraDepan
        simpanAdegan(a)
    }

    func simpanGambar(_ d: Data) -> String? {
        // Foto dikecilkan sekali di sini, supaya hemat memori selama siaran.
        guard let g = UIImage(data: d) else { return nil }
        let skala = min(1, 1920 / max(g.size.width, g.size.height))
        let ukuran = CGSize(width: max(1, g.size.width * skala), height: max(1, g.size.height * skala))
        let f = UIGraphicsImageRendererFormat()
        f.scale = 1
        let png = UIGraphicsImageRenderer(size: ukuran, format: f).pngData { _ in g.draw(in: CGRect(origin: .zero, size: ukuran)) }
        let nama = idBaru() + ".png"
        do {
            try png.write(to: Gudang.folderGambar.appendingPathComponent(nama))
            return nama
        } catch {
            return nil
        }
    }

    // MARK: Setelan

    func aturSetelan(_ baru: Setelan) {
        let lama = setelan
        guard baru != lama, !tayang, !rekam else { return }
        let m = MesinSiaran(setelan: baru, adegan: daftarAdegan[0])
        guard m.didukung else {
            pesan = "HP ini tidak mendukung \(baru.kualitas.label) \(baru.fps) fps. Pilih kualitas lain."
            return
        }
        daftarAdegan = daftarAdegan.map { a in
            var x = a
            x.lapisan = a.lapisan.map { $0.sesuaikan(dari: lama, ke: baru) }
            return x
        }
        gudang.adegan = daftarAdegan
        gudang.setelan = baru
        setelan = baru
        mesin.padamkan()
        mesin = m
        pasangMesin()
        AppDelegate.aturArah(baru.bentuk)
    }

    func aturSuara(_ s: Suara) {
        suara = s
        gudang.suara = s
        aturVolume()
    }

    // MARK: Tujuan

    func simpanTujuan(_ baru: [Tujuan]) {
        gudang.tujuan = baru
        tujuan = baru
    }

    func perbaruiTujuan() { tujuan = gudang.tujuan }

    func tambahAtauUbah(_ t: Tujuan) {
        var semua = gudang.tujuan
        if let i = semua.firstIndex(where: { $0.id == t.id }) { semua[i] = t } else { semua.append(t) }
        simpanTujuan(semua)
    }

    // MARK: Siaran dari aplikasi

    /// Diperiksa sebelum siaran dibuat di platform, supaya tidak ada siaran kosong yang tertinggal di sana.
    func halangan() -> String? {
        if tayang { return "Siaran sudah berjalan." }
        if !izin { return "Izinkan kamera dan mikrofon dulu." }
        if !mesin.didukung { return "Kualitas ini tidak didukung HP." }
        return nil
    }

    /// Hasilnya kalimat kesalahan, atau nil jika siaran dimulai.
    func mulaiSiaran(_ daftar: [Tujuan]) -> String? {
        if daftar.isEmpty { return "Pilih minimal satu tujuan siaran." }
        for t in daftar { if let s = t.kesalahan { return "\(t.nama): \(s)" } }
        if let h = halangan() { return h }
        siaran = true
        mulai = Date()
        target = setelan.bitrate * 1000
        status = daftar.map { StatusTujuan(id: $0.id, nama: $0.nama) }
        UIApplication.shared.isIdleTimerDisabled = true
        pemantau.mulai()
        terapkan()
        mesin.mulaiSiaran(daftar)
        return nil
    }

    func hentikanSiaran() {
        if layar != nil {
            gudang.hentikanLayar = true
            pesan = "Siaran layar sedang dihentikan."
            return
        }
        guard siaran else { return }
        let yangTayang = status
        mesin.hentikanSiaran()
        pemantau.berhenti()
        siaran = false
        status = []
        target = 0
        yangTayang.forEach { akun.akhiri($0.id, batal: false) }
        perbaruiTujuan()
        UIApplication.shared.isIdleTimerDisabled = false
        terapkan()
    }

    func putuskan(_ id: String) {
        mesin.putuskan(id)
        pemantau.lepas(id)
        akun.akhiri(id, batal: false)
        perbaruiTujuan()
    }

    /// Menyambungkan lagi satu tujuan. Yang memakai login diperiksa dulu, karena siarannya bisa sudah ditutup platform.
    func sambungkanUlang(_ id: String) {
        guard let t = gudang.tujuan.first(where: { $0.id == id }) else { return }
        if t.akun == nil {
            if siaran { mesin.sambungkan(t) }
            return
        }
        Task {
            do {
                let baru = try await akun.siapkan(id)
                if siaran { mesin.sambungkan(baru) } else { akun.akhiri(id, batal: true) }
            } catch {
                pesan = "\(t.nama): \(Self.jelaskan(error, t.jenis.label))"
            }
            perbaruiTujuan()
        }
    }

    /// Selama sambungan putus, platform bisa saja menutup siarannya. Kalau begitu, dibuatkan yang baru.
    private func pastikanMasihTayang(_ id: String) {
        guard let lama = gudang.tujuan.first(where: { $0.id == id }), lama.akun != nil, !lama.idSiaran.isEmpty else { return }
        Task {
            guard let baru = try? await akun.siapkan(id), baru.idSiaran != lama.idSiaran else { return }
            if siaran { mesin.sambungkan(baru) } else { akun.akhiri(id, batal: true) }
        }
    }

    private func statusBerubah(_ semua: [StatusTujuan]) {
        guard siaran else { return }
        let sebelum = Dictionary(status.map { ($0.id, $0.keadaan) }) { $1 }
        if status != semua { status = semua }
        pantau(semua)
        for s in semua {
            if s.keadaan == .gagal, sebelum[s.id] != .gagal { pesan = "\(s.nama): \(s.pesan ?? "gagal")" }
            if s.keadaan == .tersiar, sebelum[s.id] == .menyambungUlang { pastikanMasihTayang(s.id) }
        }
    }

    /// Penonton dan komentar hanya dibaca dari tujuan yang videonya sudah sampai.
    private func pantau(_ semua: [StatusTujuan]) {
        for s in semua {
            switch s.keadaan {
            case .tersiar: if let t = gudang.tujuan.first(where: { $0.id == s.id }) { pemantau.tersiar(t, akun) }
            case .gagal, .dihentikan: if ramai.tujuan[s.id] != nil { pemantau.lepas(s.id) }
            default: break
            }
        }
    }

    static func jelaskan(_ e: Error, _ nama: String) -> String {
        (e as? GagalAkun)?.pesan ?? "\(nama) memberi jawaban yang tidak dikenal. Coba lagi nanti."
    }

    // MARK: Siaran layar

    /// Menitipkan tujuan ke siaran layar. Setelah itu pengguna sendiri yang menekan tombol siaran milik iOS.
    func titipkanLayar(_ daftar: [Tujuan]) {
        gudang.hentikanLayar = false
        gudang.idLayar = daftar.map(\.id)
        gudang.tujuanLayar = daftar
    }

    /// Hasilnya false jika titipannya sudah terlanjur diambil siaran layar.
    @discardableResult
    func batalkanLayar() -> Bool {
        guard layar == nil, !gudang.tujuanLayar.isEmpty else { return false }
        gudang.tujuanLayar = []
        gudang.idLayar = []
        return true
    }

    private func periksaLayar() {
        let k = gudang.kabarLayar.flatMap { $0.masihJalan() ? $0 : nil }
        if k == nil, layar == nil, !gudang.idLayar.isEmpty, gudang.tujuanLayar.isEmpty {
            // Siaran layar selesai selagi aplikasi ini tertutup. Ditunggu beberapa detik, karena bisa juga baru akan mulai.
            detikTanpaKabar += 1
            if detikTanpaKabar >= 5 { tutupSiaranLayar() }
        } else {
            detikTanpaKabar = 0
        }
        guard k != layar else { return }
        let berubah = (k == nil) != (layar == nil)
        layar = k
        if berubah { if k == nil { pemantau.berhenti() } else { pemantau.mulai() } }
        if let k {
            if status != k.status { status = k.status }
            if target != k.target { target = k.target }
            pantau(k.status)
        }
        guard berubah else { return }
        if let k {
            mulai = k.mulai
            tumpukan = []
        } else {
            status = []
            target = 0
            tutupSiaranLayar()
        }
        terapkan()
    }

    private func tutupSiaranLayar() {
        gudang.idLayar.forEach { akun.akhiri($0, batal: false) }
        gudang.idLayar = []
        perbaruiTujuan()
    }

    // MARK: Rekam

    func tekanRekam() {
        if rekam { return hentikanRekam() }
        guard izin else { return pesan = "Izinkan kamera dan mikrofon dulu." }
        guard adegan?.sumber != .layar else {
            pesan = "Layar HP tidak bisa direkam dari sini. Pakai perekam layar bawaan iPhone."
            return
        }
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyyMMdd_HHmmss"
        let berkas = FileManager.default.temporaryDirectory.appendingPathComponent("Siar_\(f.string(from: Date())).mp4")
        guard mesin.mulaiRekam(berkas) else { return pesan = "Rekaman gagal dimulai." }
        berkasRekaman = berkas
        rekam = true
        UIApplication.shared.isIdleTimerDisabled = true
    }

    func hentikanRekam() {
        guard rekam else { return }
        rekam = false
        if !siaran { UIApplication.shared.isIdleTimerDisabled = false }
        mesin.hentikanRekam { [weak self] u in
            guard let self else { return }
            guard let u else { return self.pesan = "Rekaman terlalu singkat, jadi tidak tersimpan." }
            Task { await self.simpanKeFoto(u) }
        }
    }

    private func simpanKeFoto(_ u: URL) async {
        let boleh = await PHPhotoLibrary.requestAuthorization(for: .addOnly)
        guard boleh == .authorized || boleh == .limited else {
            pesan = "Rekaman tidak bisa disimpan, karena izin Foto ditolak. Buka Pengaturan iPhone untuk mengizinkannya."
            return
        }
        do {
            try await PHPhotoLibrary.shared().performChanges {
                PHAssetCreationRequest.forAsset().addResource(with: .video, fileURL: u, options: nil)
            }
            try? FileManager.default.removeItem(at: u)
            pesan = "Rekaman tersimpan di aplikasi Foto."
        } catch {
            pesan = "Rekaman gagal disimpan ke aplikasi Foto."
        }
    }

    // MARK: Aplikasi ditinggal dan dibuka lagi

    func ditinggal() {
        didepan = false
        pemantau.dilihat = false
        if rekam || !siaran {
            // Beri waktu untuk menutup berkas rekaman dengan rapi.
            tugasLatar = UIApplication.shared.beginBackgroundTask { [weak self] in self?.selesaiLatar() }
            DispatchQueue.main.asyncAfter(deadline: .now() + 5) { [weak self] in self?.selesaiLatar() }
        }
        hentikanRekam()
        if siaran { mesin.keLatarBelakang(true) } else { terapkan() }
    }

    func dibuka() {
        didepan = true
        pemantau.dilihat = true
        izin = Self.punyaIzin
        mesin.keLatarBelakang(false)
        periksaLayar()
        terapkan()
    }

    private func selesaiLatar() {
        guard tugasLatar != .invalid else { return }
        UIApplication.shared.endBackgroundTask(tugasLatar)
        tugasLatar = .invalid
    }

    // MARK: Lembar

    func buka(_ l: Lembar) {
        if halamanBawah == nil { return tumpukan.append(l) }
        lembarBerikut = l
        halamanBawah = nil
    }

    /// Membuka halaman resmi platform di separuh bawah layar, supaya pratinjau siaran tetap terlihat.
    /// Memakai browser milik iOS, jadi aplikasi ini tidak pernah melihat password yang diketik di sana.
    func bukaDiBawah(_ alamat: String) {
        guard let h = URL(string: alamat).map(HalamanBawah.init) else { return }
        if tumpukan.isEmpty { return halamanBawah = h }
        halamanBerikut = h
        tumpukan = []
    }

    /// Dipanggil setelah satu lembar benar-benar tertutup.
    func lembarTertutup() {
        if let h = halamanBerikut {
            halamanBerikut = nil
            halamanBawah = h
        } else if let l = lembarBerikut {
            lembarBerikut = nil
            tumpukan = [l]
        }
    }

    func ganti(_ l: Lembar) { tumpukan = tumpukan.dropLast() + [l] }
    func tutup() { _ = tumpukan.popLast() }

    #if DEBUG
    /// Mengganti layanan login dengan yang tiruan. Tidak ada di aplikasi yang dibagikan.
    func pasangLayananUji(_ l: [Layanan]) { akun = PengelolaAkun(gudang: gudang, layanan: l) }
    func pasangRamaiUji(_ r: Ramai) { ramai = r }
    #endif
}
