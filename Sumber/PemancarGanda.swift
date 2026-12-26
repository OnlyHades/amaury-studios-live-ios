import Foundation

/// Menyesuaikan kualitas dengan internet.
///
/// Semua tujuan memakai satu video yang sama, jadi kalau satu jalur menumpuk, kualitas diturunkan
/// untuk semuanya. Ada batas bawah supaya satu tujuan yang lambat tidak merusak tujuan lain.
struct PengaturBitrate {
    let maksimum: Int
    private let minimum: Int
    private var jeda = 0
    private var lancar = 0
    private(set) var target: Int

    init(maksimum: Int) {
        self.maksimum = maksimum
        minimum = Int(Double(maksimum) * 0.4)
        target = maksimum
    }

    /// Hasilnya target baru dalam bit per detik, atau nil jika tidak berubah.
    mutating func tiapDetik(menumpuk: Bool) -> Int? {
        if jeda > 0 { jeda -= 1 }
        let sebelum = target
        if menumpuk {
            lancar = 0
            if jeda == 0 {
                target = max(minimum, Int(Double(target) * 0.75))
                jeda = 4
            }
        } else {
            lancar += 1
            if lancar >= 10 {
                target = min(maksimum, Int(Double(target) * 1.1))
                lancar = 0
            }
        }
        return target == sebelum ? nil : target
    }
}

/// Mengirim satu video dan suara yang sama ke beberapa tujuan sekaligus.
///
/// Tiap tujuan punya sambungan dan antrean sendiri. Kalau satu putus, yang lain tetap siaran,
/// dan yang putus mencoba menyambung lagi sendiri.
final class PemancarGanda {
    /// Dipanggil di thread utama setiap ada tujuan yang berubah keadaan.
    var statusBerubah: (([StatusTujuan]) -> Void)?
    /// Tujuan baru tersambung dan butuh gambar utuh supaya penonton langsung melihat video.
    var butuhGambarUtuh: (() -> Void)?

    private let antrean = DispatchQueue(label: "pemancar", qos: .userInitiated)
    private var jalur: [Jalur] = []
    private var info: InfoSiaran

    static let batasCobaLagi = 20
    let jedaCobaLagi: Double

    init(info: InfoSiaran, jedaCobaLagi: Double = 3) {
        self.info = info
        self.jedaCobaLagi = jedaCobaLagi
    }

    private final class Jalur {
        let tujuan: Tujuan
        var klien: KlienRtmp?
        var status: StatusTujuan
        var pernahTersiar = false
        var sisaCoba = PemancarGanda.batasCobaLagi

        init(_ t: Tujuan) {
            tujuan = t
            status = StatusTujuan(id: t.id, nama: t.nama)
        }

        var selesai: Bool { status.keadaan == .gagal || status.keadaan == .dihentikan }

        func putus() {
            guard status.keadaan != .dihentikan else { return }
            status = StatusTujuan(id: tujuan.id, nama: tujuan.nama, keadaan: .dihentikan)
            klien?.putus()
            klien = nil
        }
    }

    func mulai(_ tujuan: [Tujuan]) {
        antrean.async {
            self.jalur.forEach { $0.putus() }
            self.jalur = tujuan.map(Jalur.init)
            self.jalur.forEach(self.sambung)
            self.lapor()
        }
    }

    /// Menyambungkan lagi satu tujuan tanpa mengganggu yang lain. Tujuan baru juga boleh.
    func sambungkan(_ tujuan: Tujuan) {
        antrean.async {
            let baru = Jalur(tujuan)
            if let i = self.jalur.firstIndex(where: { $0.tujuan.id == tujuan.id }) {
                self.jalur[i].putus()
                self.jalur[i] = baru
            } else {
                self.jalur.append(baru)
            }
            self.sambung(baru)
            self.lapor()
        }
    }

    func putuskan(_ id: String) {
        antrean.async {
            self.jalur.first { $0.tujuan.id == id }?.putus()
            self.lapor()
        }
    }

    func berhenti() {
        antrean.async {
            self.jalur.forEach { $0.putus() }
            self.jalur = []
        }
    }

    func aturVideo(_ avcC: Data) {
        antrean.async {
            self.info.avcC = avcC
            self.jalur.forEach { $0.klien?.aturVideo(avcC) }
        }
    }

    func kirimVideo(_ isi: Data, utuh: Bool, waktu: Int64) {
        antrean.async { self.jalur.forEach { $0.klien?.kirimVideo(isi, utuh: utuh, waktu: waktu) } }
    }

    func kirimAudio(_ isi: Data, waktu: Int64) {
        antrean.async { self.jalur.forEach { $0.klien?.kirimAudio(isi, waktu: waktu) } }
    }

    /// true jika ada tujuan yang antreannya mulai menumpuk karena internet kurang cepat.
    func menumpuk() -> Bool { antrean.sync { jalur.contains { $0.klien?.menumpuk == true } } }

    private func sambung(_ j: Jalur) {
        guard !j.selesai else { return }
        if let salah = j.tujuan.kesalahan {
            j.status.keadaan = .gagal
            j.status.pesan = salah
            return
        }
        guard let alamat = AlamatRtmp(server: j.tujuan.server, kunci: j.tujuan.kunci) else { return }
        var klien: KlienRtmp?
        klien = KlienRtmp(alamat: alamat, info: info, antrean: antrean) { [weak self, weak j] k in
            // Kabar dari sambungan lama yang sudah diganti tidak dipakai.
            guard let self, let j, !j.selesai, j.klien === klien else { return }
            self.terima(k, j)
        }
        j.klien = klien
        klien?.sambung()
    }

    private func terima(_ k: KlienRtmp.Kabar, _ j: Jalur) {
        switch k {
        case .tersiar:
            j.sisaCoba = Self.batasCobaLagi
            j.pernahTersiar = true
            j.status.keadaan = .tersiar
            j.status.pesan = nil
            butuhGambarUtuh?()
        case .bitrate(let b):
            guard j.status.keadaan == .tersiar else { return }
            j.status.bitrate = b
        case .gagal(let s):
            j.klien = nil
            j.status.bitrate = 0
            j.status.pesan = s.pesan(pernahTersiar: j.pernahTersiar)
            if s.tetap || j.sisaCoba == 0 {
                j.status.keadaan = .gagal
            } else {
                j.sisaCoba -= 1
                j.status.keadaan = .menyambungUlang
                antrean.asyncAfter(deadline: .now() + jedaCobaLagi) { [weak self, weak j] in
                    guard let self, let j, j.klien == nil, self.jalur.contains(where: { $0 === j }) else { return }
                    self.sambung(j)
                }
            }
        }
        lapor()
    }

    private func lapor() {
        let s = jalur.map(\.status)
        DispatchQueue.main.async { self.statusBerubah?(s) }
    }
}
