import AVFoundation
import CoreImage
import QuartzCore

/// Jantung siaran: menyusun gambar sesuai irama, mencampur suara, lalu mengirimnya ke semua tujuan.
///
/// Dipakai oleh aplikasi (kamera) dan oleh siaran layar, yang di iOS berjalan sebagai program terpisah.
final class MesinSiaran {
    let setelan: Setelan
    let pencampur = PencampurSuara()

    /// Gambar yang sama persis dengan yang dilihat penonton. Dipanggil di antrean mesin.
    var pratinjau: ((CVPixelBuffer) -> Void)?
    /// Semua kabar di bawah ini datang di thread utama.
    var statusBerubah: (([StatusTujuan]) -> Void)?
    var tiapDetik: ((_ target: Int, _ puncak: Float) -> Void)?

    private let antrean = DispatchQueue(label: "mesin", qos: .userInteractive)
    private let penyusun: Penyusun
    private let video: PengolahVideo
    private let suara = PengolahSuara()
    private let pemancar: PemancarGanda

    private let kunci = NSLock()
    private var bahan: Penyusun.Bahan
    /// Saat gambar terbaru ditangkap, menurut jam HP.
    private var waktuTangkap: Double?

    // Semua di bawah ini hanya disentuh di `antrean`.
    private var irama: DispatchSourceTimer?
    private var perekam: Perekam?
    private var tersiar = false
    private var awalSuara: Double?
    private var paketSuara = 0
    private var pengatur: PengaturBitrate
    private var detikTerakhir = 0.0
    private var latarBelakang = false
    private var utuhTerakhir: Data?
    /// Gambar sebelum saat ini tidak dikirim lagi, dan yang pertama dikirim setelahnya harus gambar utuh.
    private var mulaiLagi: Double?
    private var kirimDiam = 0.0
    /// Rata-rata lama perjalanan gambar dari kamera sampai ke sini. Dikurangkan dari waktunya, supaya pas dengan suara.
    private var umur = 0.0

    init(setelan: Setelan, adegan: Adegan, jedaCobaLagi: Double = 3) {
        self.setelan = setelan
        bahan = Penyusun.Bahan(adegan: adegan)
        penyusun = Penyusun(lebar: setelan.lebar, tinggi: setelan.tinggi)
        video = PengolahVideo(lebar: setelan.lebar, tinggi: setelan.tinggi, fps: setelan.fps, bitrate: setelan.bitrate * 1000)
        pengatur = PengaturBitrate(maksimum: setelan.bitrate * 1000)
        pemancar = PemancarGanda(
            info: InfoSiaran(lebar: setelan.lebar, tinggi: setelan.tinggi, fps: setelan.fps, kbpsVideo: setelan.bitrate),
            jedaCobaLagi: jedaCobaLagi)
        pemancar.statusBerubah = { [weak self] in self?.statusBerubah?($0) }
        pemancar.butuhGambarUtuh = { [weak self] in self?.video.mintaGambarUtuh() }
        video.hasil = { [weak self] sb in self?.antrean.async { self?.gambarJadi(sb) } }
    }

    deinit { irama?.cancel() }

    /// false berarti HP tidak mendukung ukuran gambar ini.
    var didukung: Bool { video.siapkan() }

    func nyalakan() {
        antrean.async {
            guard self.irama == nil else { return }
            let t = DispatchSource.makeTimerSource(flags: .strict, queue: self.antrean)
            t.schedule(deadline: .now(), repeating: 1 / Double(self.setelan.fps), leeway: .milliseconds(2))
            t.setEventHandler { [weak self] in self?.detak() }
            t.resume()
            self.irama = t
        }
    }

    func padamkan() {
        antrean.sync {
            irama?.cancel()
            irama = nil
        }
    }

    // MARK: Bahan gambar

    private func ubahBahan(_ f: (inout Penyusun.Bahan) -> Void) {
        kunci.lock()
        f(&bahan)
        kunci.unlock()
    }

    func pakai(_ a: Adegan) { ubahBahan { $0.adegan = a } }
    func terimaKamera(_ g: CVPixelBuffer?, waktu: Double? = nil) {
        ubahBahan {
            $0.kamera = g
            waktuTangkap = waktu
        }
    }

    func pasang(_ g: CIImage?, untuk nama: String) { ubahBahan { $0.gambar[nama] = g } }

    func terimaLayar(_ g: CVPixelBuffer, arah: CGImagePropertyOrientation, waktu: Double) {
        ubahBahan {
            $0.layar = g
            $0.arahLayar = arah
            waktuTangkap = waktu
        }
    }

    // MARK: Siaran dan rekaman

    func mulaiSiaran(_ tujuan: [Tujuan]) {
        antrean.async {
            self.pengatur = PengaturBitrate(maksimum: self.setelan.bitrate * 1000)
            self.video.aturBitrate(self.setelan.bitrate * 1000)
            self.tersiar = true
        }
        pemancar.mulai(tujuan)
    }

    func hentikanSiaran() {
        antrean.async { self.tersiar = false }
        pemancar.berhenti()
    }

    func sambungkan(_ t: Tujuan) { pemancar.sambungkan(t) }
    func putuskan(_ id: String) { pemancar.putuskan(id) }

    func mulaiRekam(_ berkas: URL) -> Bool {
        guard let p = Perekam(berkas: berkas) else { return false }
        antrean.async {
            self.perekam = p
            self.video.mintaGambarUtuh()
        }
        return true
    }

    func hentikanRekam(_ kabar: @escaping (URL?) -> Void) {
        antrean.async {
            guard let p = self.perekam else { return DispatchQueue.main.async { kabar(nil) } }
            self.perekam = nil
            p.selesai { u in DispatchQueue.main.async { kabar(u) } }
        }
    }

    /// iOS melarang kamera dan kartu grafis dipakai di latar belakang. Selama itu suara tetap jalan,
    /// dan gambar utuh terakhir dikirim berulang supaya siaran tidak dianggap berakhir.
    func keLatarBelakang(_ ya: Bool) {
        antrean.async {
            self.latarBelakang = ya
            if !ya {
                self.mulaiLagi = CACurrentMediaTime() - self.umur
                self.video.mintaGambarUtuh()
            }
        }
    }

    // MARK: Irama

    private func detak() {
        let t = CACurrentMediaTime()
        let bekerja = tersiar || perekam != nil
        // Suara diambil lebih dulu. Mengolah gambar butuh waktu, dan selama itu suara baru terus masuk.
        campurSuara(sampai: t, kirim: bekerja)
        if latarBelakang {
            if tersiar, let u = utuhTerakhir, t - kirimDiam >= 1 {
                kirimDiam = t
                pemancar.kirimVideo(u, utuh: true, waktu: Int64((t - umur) * 1000))
            }
        } else {
            kunci.lock()
            let b = bahan
            let tangkap = waktuTangkap
            kunci.unlock()
            // Berubahnya pelan, supaya jarak antargambar tetap rata. Gambar yang sudah lama diam tidak dihitung.
            if let w = tangkap, t >= w, t - w < 0.25 { umur += (t - w - umur) * 0.05 }
            autoreleasepool {
                guard let g = penyusun.susun(b) else { return }
                pratinjau?(g)
                if bekerja { video.olah(g, waktu: CMTime(seconds: t - umur, preferredTimescale: 90_000)) }
            }
        }
        if t - detikTerakhir >= 1 {
            detikTerakhir = t
            sekaliSedetik()
        }
    }

    private func campurSuara(sampai t: Double, kirim: Bool) {
        // Setelah HP tidur sebentar, jam suara dimulai lagi daripada mengejar ketinggalan yang panjang.
        if let a = awalSuara, t - a - Double(paketSuara * PengolahSuara.sepaket) / PengolahSuara.laju > 1 { awalSuara = nil }
        if awalSuara == nil {
            awalSuara = t
            paketSuara = 0
        }
        guard let awal = awalSuara else { return }
        while Double((paketSuara + 1) * PengolahSuara.sepaket) / PengolahSuara.laju <= t - awal {
            paketSuara += 1
            // Suara yang ditarik sekarang sebenarnya masuk sepanjang `simpanan` yang lalu.
            let waktu = awal + Double(paketSuara * PengolahSuara.sepaket) / PengolahSuara.laju - PencampurSuara.simpanan
            let tertinggal = t - awal - Double(paketSuara * PengolahSuara.sepaket) / PengolahSuara.laju
            guard let pcm = pencampur.tarik(PengolahSuara.sepaket, tertinggal: tertinggal), kirim else { continue }
            perekam?.tambahSuara(pcm, waktu: CMTime(seconds: waktu, preferredTimescale: 90_000))
            guard tersiar, let suara else { continue }
            for p in suara.olah(pcm) { pemancar.kirimAudio(p.isi, waktu: Int64((waktu + p.geser) * 1000)) }
        }
    }

    private func gambarJadi(_ sb: CMSampleBuffer) {
        perekam?.tambahVideo(sb)
        guard tersiar, !latarBelakang, let isi = sb.isiMampat else { return }
        let utuh = sb.gambarUtuh
        let waktu = CMSampleBufferGetPresentationTimeStamp(sb).seconds
        // Pengolah video bisa masih menyimpan beberapa gambar dari sebelum aplikasi ditinggal.
        if let m = mulaiLagi {
            guard utuh, waktu >= m - 0.05 else { return }
            mulaiLagi = nil
        }
        if utuh {
            utuhTerakhir = isi
            if let a = sb.avcC { pemancar.aturVideo(a) }
        }
        pemancar.kirimVideo(isi, utuh: utuh, waktu: Int64(waktu * 1000))
    }

    private func sekaliSedetik() {
        if tersiar, setelan.bitrateOtomatis, !latarBelakang, let b = pengatur.tiapDetik(menumpuk: pemancar.menumpuk()) {
            video.aturBitrate(b)
        }
        let target = pengatur.target
        let puncak = pencampur.ambilPuncak()
        DispatchQueue.main.async { self.tiapDetik?(target, puncak) }
    }
}
