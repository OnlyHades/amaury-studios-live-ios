import Foundation
import Network

/// Alasan siaran ke satu tujuan gagal, beserta kalimatnya untuk pengguna.
enum SebabGagal: Equatable {
    case keyDitolak, ditolakServer, tidakDitemukan, tidakAman, tidakMenjawab, sambunganDitolak, tanpaInternet, ditutup, alamatSalah

    /// Key salah tidak akan membaik dengan mencoba terus, jadi langsung berhenti.
    var tetap: Bool { self == .keyDitolak || self == .ditolakServer || self == .alamatSalah }

    func pesan(pernahTersiar: Bool) -> String {
        switch self {
        case .keyDitolak: return "Stream key ditolak atau sudah tidak berlaku."
        case .ditolakServer: return "Server menolak sambungan. Periksa alamat dan stream key."
        case .tidakDitemukan: return "Server tidak ditemukan. Periksa internet dan alamat server."
        case .tidakAman: return "Sambungan aman ke server gagal. Periksa alamat server."
        case .tidakMenjawab: return "Server tidak menjawab."
        case .sambunganDitolak: return "Server menolak sambungan."
        case .tanpaInternet: return "Internet terputus."
        case .alamatSalah: return "Alamat server salah."
        // Banyak server menutup sambungan tanpa penjelasan kalau stream key-nya salah.
        case .ditutup: return pernahTersiar ? "Sambungan terputus." : "Server menutup sambungan. Periksa stream key."
        }
    }

    init(_ e: NWError) {
        switch e {
        case .dns: self = .tidakDitemukan
        case .tls: self = .tidakAman
        case .posix(let k):
            switch k {
            case .ECONNREFUSED: self = .sambunganDitolak
            case .ETIMEDOUT: self = .tidakMenjawab
            case .ENETDOWN, .ENETUNREACH, .EHOSTUNREACH: self = .tanpaInternet
            default: self = .ditutup
            }
        default: self = .ditutup
        }
    }
}

/// Bentuk data AMF0, bahasa perintah RTMP.
indirect enum Amf: Equatable {
    case angka(Double), benar(Bool), teks(String), objek([String: Amf]), kosong

    var teks: String? { if case .teks(let t) = self { return t } else { return nil } }
    var angka: Double? { if case .angka(let a) = self { return a } else { return nil } }
    subscript(_ k: String) -> Amf? { if case .objek(let o) = self { return o[k] } else { return nil } }

    /// `urut` menulis pasangan sesuai urutan yang diberikan, karena sebagian server mengharapkan "app" lebih dulu.
    static func tulis(_ isi: [Amf]) -> Data { isi.reduce(into: Data()) { $1.tambah(ke: &$0) } }

    static func pasangan(_ isi: [(String, Amf)], larik: Bool = false) -> Data {
        var d = Data([larik ? 8 : 3])
        if larik { d.besar32(UInt32(isi.count)) }
        for (k, v) in isi {
            d.besar16(UInt16(k.utf8.count))
            d.append(contentsOf: k.utf8)
            v.tambah(ke: &d)
        }
        d.append(contentsOf: [0, 0, 9])
        return d
    }

    private func tambah(ke d: inout Data) {
        switch self {
        case .angka(let a):
            d.append(0)
            withUnsafeBytes(of: a.bitPattern.bigEndian) { d.append(contentsOf: $0) }
        case .benar(let b): d.append(contentsOf: [1, b ? 1 : 0])
        case .teks(let t):
            d.append(2)
            d.besar16(UInt16(t.utf8.count))
            d.append(contentsOf: t.utf8)
        case .objek(let o): d.append(Amf.pasangan(o.map { ($0.key, $0.value) }))
        case .kosong: d.append(5)
        }
    }

    static func baca(_ b: [UInt8]) -> [Amf] {
        var i = 0
        var hasil: [Amf] = []
        while i < b.count, let v = satu(b, &i) { hasil.append(v) }
        return hasil
    }

    private static func satu(_ b: [UInt8], _ i: inout Int) -> Amf? {
        guard i < b.count else { return nil }
        let jenis = b[i]
        i += 1
        switch jenis {
        case 0:
            guard i + 8 <= b.count else { return nil }
            let p = b[i..<i + 8].reduce(UInt64(0)) { $0 << 8 | UInt64($1) }
            i += 8
            return .angka(Double(bitPattern: p))
        case 1:
            guard i < b.count else { return nil }
            i += 1
            return .benar(b[i - 1] != 0)
        case 2: return nama(b, &i).map { .teks($0) }
        case 3, 8:
            if jenis == 8 { i += 4 }
            var o: [String: Amf] = [:]
            while let k = nama(b, &i) {
                if k.isEmpty, i < b.count, b[i] == 9 {
                    i += 1
                    break
                }
                guard let v = satu(b, &i) else { break }
                o[k] = v
            }
            return .objek(o)
        case 5, 6: return .kosong
        case 10:
            guard i + 4 <= b.count else { return nil }
            let n = b[i..<i + 4].reduce(0) { $0 << 8 | Int($1) }
            i += 4
            for _ in 0..<min(n, 1000) { if satu(b, &i) == nil { return nil } }
            return .kosong
        case 11:
            i += 10
            return .kosong
        case 12:
            guard i + 4 <= b.count else { return nil }
            let n = b[i..<i + 4].reduce(0) { $0 << 8 | Int($1) }
            i += 4
            guard i + n <= b.count else { return nil }
            defer { i += n }
            return .teks(String(decoding: b[i..<i + n], as: UTF8.self))
        default: return nil
        }
    }

    private static func nama(_ b: [UInt8], _ i: inout Int) -> String? {
        guard i + 2 <= b.count else { return nil }
        let n = Int(b[i]) << 8 | Int(b[i + 1])
        guard i + 2 + n <= b.count else { return nil }
        defer { i += 2 + n }
        return String(decoding: b[i + 2..<i + 2 + n], as: UTF8.self)
    }
}

extension Data {
    mutating func besar16(_ v: UInt16) { append(contentsOf: [UInt8(v >> 8), UInt8(v & 255)]) }
    mutating func besar24(_ v: UInt32) { append(contentsOf: [UInt8(v >> 16 & 255), UInt8(v >> 8 & 255), UInt8(v & 255)]) }
    mutating func besar32(_ v: UInt32) { append(contentsOf: [UInt8(v >> 24), UInt8(v >> 16 & 255), UInt8(v >> 8 & 255), UInt8(v & 255)]) }
    mutating func kecil32(_ v: UInt32) { append(contentsOf: [UInt8(v & 255), UInt8(v >> 8 & 255), UInt8(v >> 16 & 255), UInt8(v >> 24)]) }
}

/// Keterangan video dan suara yang dikirim di awal siaran.
struct InfoSiaran {
    var lebar = 720
    var tinggi = 1280
    var fps = 30
    var kbpsVideo = 2500
    /// Isi kotak "avcC" dari pengolah video.
    var avcC: Data?
    /// AAC-LC, 44100 Hz, dua saluran.
    var aac = Data([0x12, 0x10])
}

/// Mengirim satu siaran ke satu server lewat RTMP atau RTMPS.
///
/// Semua fungsinya dipanggil di `antrean`, dan semua kabarnya juga datang di sana.
final class KlienRtmp {
    enum Kabar { case tersiar, gagal(SebabGagal), bitrate(Int) }

    private let alamat: AlamatRtmp
    private let antrean: DispatchQueue
    private let kabar: (Kabar) -> Void
    private var sambungan: NWConnection?
    private var selesai = false
    private var batasWaktu: DispatchWorkItem?
    private var pengukur: DispatchSourceTimer?

    private enum Tahap { case jabat0, jabat2, perintah, tersiar }
    private var tahap = Tahap.jabat0
    private var masuk: [UInt8] = []
    private var chunkMasuk = 128
    private var chunkKeluar = 128
    private var idAliran: UInt32 = 0
    private var diterima = 0
    private var dilaporkan = 0
    private var batasLapor = 2_500_000

    private struct Kepala {
        var panjang = 0
        var jenis: UInt8 = 0
        var waktuPanjang = false
        var isi: [UInt8] = []
    }
    private var kepala: [Int: Kepala] = [:]

    private(set) var info: InfoSiaran
    private var awal: Int64?
    private var avcTerkirim: Data?
    /// Byte yang sudah diserahkan tetapi belum diterima jaringan. Membesar kalau internet kurang cepat.
    private(set) var tertunda = 0
    private var membuang = false
    private var terkirimDetikIni = 0

    init(alamat: AlamatRtmp, info: InfoSiaran, antrean: DispatchQueue, kabar: @escaping (Kabar) -> Void) {
        self.alamat = alamat
        self.info = info
        self.antrean = antrean
        self.kabar = kabar
    }

    // MARK: Sambungan

    func sambung() {
        let tcp = NWProtocolTCP.Options()
        tcp.noDelay = true
        tcp.connectionTimeout = 10
        tcp.enableKeepalive = true
        tcp.keepaliveIdle = 10
        // Sertifikat server diperiksa oleh iOS. Tanpa itu, stream key bisa terkirim ke server palsu.
        let p = NWParameters(tls: alamat.aman ? NWProtocolTLS.Options() : nil, tcp: tcp)
        guard let port = NWEndpoint.Port(rawValue: alamat.port) else { return gagal(.alamatSalah) }
        let c = NWConnection(host: NWEndpoint.Host(alamat.host), port: port, using: p)
        sambungan = c
        c.stateUpdateHandler = { [weak self] s in
            guard let self, !self.selesai else { return }
            switch s {
            case .ready: self.jabatTangan()
            // iOS mau menunggu sendiri tanpa batas. Di sini jadwal menyambung ulang diatur pemancar.
            case .waiting(let e), .failed(let e): self.gagal(SebabGagal(e))
            default: break
            }
        }
        let w = DispatchWorkItem { [weak self] in self?.gagal(.tidakMenjawab) }
        batasWaktu = w
        antrean.asyncAfter(deadline: .now() + 15, execute: w)
        c.start(queue: antrean)
    }

    func putus() {
        guard !selesai else { return }
        selesai = true
        bersihkan()
        guard let c = sambungan else { return }
        sambungan = nil
        guard tahap == .tersiar else { return c.cancel() }
        var d = perintah("FCUnpublish", [.angka(6), .kosong, .teks(alamat.kunci)])
        d.append(perintah("deleteStream", [.angka(7), .kosong, .angka(Double(idAliran))]))
        c.send(content: d, contentContext: .finalMessage, isComplete: true, completion: .contentProcessed { _ in c.cancel() })
        // Kalau jaringannya macet, jangan menunggu selamanya.
        antrean.asyncAfter(deadline: .now() + 2) { c.cancel() }
    }

    private func bersihkan() {
        batasWaktu?.cancel()
        pengukur?.cancel()
        pengukur = nil
        sambungan?.stateUpdateHandler = nil
    }

    private func gagal(_ s: SebabGagal) {
        guard !selesai else { return }
        selesai = true
        bersihkan()
        sambungan?.cancel()
        sambungan = nil
        kabar(.gagal(s))
    }

    private func kirim(_ d: Data) {
        guard let c = sambungan, !selesai else { return }
        tertunda += d.count
        c.send(content: d, completion: .contentProcessed { [weak self] e in
            guard let self, !self.selesai else { return }
            self.tertunda -= d.count
            self.terkirimDetikIni += d.count
            if let e { self.gagal(SebabGagal(e)) }
        })
    }

    private func terima() {
        sambungan?.receive(minimumIncompleteLength: 1, maximumLength: 65536) { [weak self] d, _, tamat, e in
            guard let self, !self.selesai else { return }
            if let d {
                self.diterima += d.count
                self.masuk.append(contentsOf: d)
                self.olah()
            }
            if self.selesai { return }
            if let e { return self.gagal(SebabGagal(e)) }
            if tamat { return self.gagal(.ditutup) }
            self.terima()
        }
    }

    // MARK: Percakapan RTMP

    private func jabatTangan() {
        var d = Data([3])
        d.append(Data(count: 8))
        d.append(contentsOf: (0..<1528).map { _ in UInt8.random(in: 0...255) })
        kirim(d)
        terima()
    }

    private func olah() {
        if tahap == .jabat0 {
            guard masuk.count >= 1537 else { return }
            kirim(Data(masuk[1..<1537]))
            masuk.removeFirst(1537)
            tahap = .jabat2
        }
        if tahap == .jabat2 {
            guard masuk.count >= 1536 else { return }
            masuk.removeFirst(1536)
            tahap = .perintah
            hubungkan()
        }
        guard tahap == .perintah || tahap == .tersiar else { return }
        while !selesai, bacaChunk() {}
        if diterima - dilaporkan >= batasLapor {
            dilaporkan = diterima
            var d = Data()
            d.besar32(UInt32(truncatingIfNeeded: diterima))
            kirim(pesan(jenis: 3, jalur: 2, aliran: 0, waktu: 0, isi: d))
        }
    }

    private func hubungkan() {
        var ukuran = Data()
        ukuran.besar32(8192)
        kirim(pesan(jenis: 1, jalur: 2, aliran: 0, waktu: 0, isi: ukuran))
        chunkKeluar = 8192
        var d = Amf.tulis([.teks("connect"), .angka(1)])
        d.append(Amf.pasangan([
            ("app", .teks(alamat.aplikasi)), ("type", .teks("nonprivate")),
            ("flashVer", .teks("FMLE/3.0 (compatible; AmauryStudiosLive)")), ("tcUrl", .teks(alamat.server))
        ]))
        kirim(pesan(jenis: 20, jalur: 3, aliran: 0, waktu: 0, isi: d))
    }

    private func perintah(_ nama: String, _ isi: [Amf], aliran: UInt32 = 0) -> Data {
        pesan(jenis: 20, jalur: aliran == 0 ? 3 : 8, aliran: aliran, waktu: 0, isi: Amf.tulis([.teks(nama)] + isi))
    }

    private func proses(_ jenis: UInt8, _ isi: [UInt8]) {
        switch jenis {
        case 1 where isi.count >= 4:
            chunkMasuk = max(1, Int(isi[0] & 0x7F) << 24 | Int(isi[1]) << 16 | Int(isi[2]) << 8 | Int(isi[3]))
        case 4 where isi.count >= 6 && isi[0] == 0 && isi[1] == 6:
            // Server bertanya apakah kita masih ada.
            kirim(pesan(jenis: 4, jalur: 2, aliran: 0, waktu: 0, isi: Data([0, 7] + isi[2..<6])))
        case 5 where isi.count >= 4:
            batasLapor = max(1, (isi[0..<4].reduce(0) { $0 << 8 | Int($1) }) / 2)
        case 20: jawaban(Amf.baca(isi))
        case 17 where isi.count > 1: jawaban(Amf.baca(Array(isi.dropFirst())))
        default: break
        }
    }

    private func jawaban(_ a: [Amf]) {
        guard let nama = a.first?.teks else { return }
        let nomor = a.count > 1 ? a[1].angka : nil
        switch nama {
        case "_result" where nomor == 1:
            var d = perintah("releaseStream", [.angka(2), .kosong, .teks(alamat.kunci)])
            d.append(perintah("FCPublish", [.angka(3), .kosong, .teks(alamat.kunci)]))
            d.append(perintah("createStream", [.angka(4), .kosong]))
            kirim(d)
        case "_result" where nomor == 4:
            idAliran = UInt32(a.last?.angka ?? 1)
            kirim(perintah("publish", [.angka(5), .kosong, .teks(alamat.kunci), .teks("live")], aliran: idAliran))
        case "_error" where nomor == 1: gagal(.ditolakServer)
        case "_error" where nomor == 4: gagal(.ditolakServer)
        case "onStatus":
            let kode = a.last?["code"]?.teks ?? ""
            if kode == "NetStream.Publish.Start" {
                mulaiTersiar()
            } else if a.last?["level"]?.teks == "error" || kode.contains("BadName") || kode.contains("Failed") {
                gagal(kode.contains("Connect") ? .ditolakServer : .keyDitolak)
            }
        case "close": gagal(.ditutup)
        default: break
        }
    }

    private func mulaiTersiar() {
        guard tahap != .tersiar else { return }
        tahap = .tersiar
        batasWaktu?.cancel()
        var d = Amf.tulis([.teks("@setDataFrame"), .teks("onMetaData")])
        d.append(Amf.pasangan([
            ("width", .angka(Double(info.lebar))), ("height", .angka(Double(info.tinggi))),
            ("framerate", .angka(Double(info.fps))), ("videocodecid", .angka(7)),
            ("videodatarate", .angka(Double(info.kbpsVideo))),
            ("audiocodecid", .angka(10)), ("audiodatarate", .angka(128)), ("audiosamplerate", .angka(44100)),
            ("audiosamplesize", .angka(16)), ("stereo", .benar(true)), ("encoder", .teks("Amaury Studio's Live"))
        ], larik: true))
        kirim(pesan(jenis: 18, jalur: 4, aliran: idAliran, waktu: 0, isi: d))
        let t = DispatchSource.makeTimerSource(queue: antrean)
        t.schedule(deadline: .now() + 1, repeating: 1)
        t.setEventHandler { [weak self] in
            guard let self, !self.selesai else { return }
            self.kabar(.bitrate(self.terkirimDetikIni * 8))
            self.terkirimDetikIni = 0
        }
        t.resume()
        pengukur = t
        kabar(.tersiar)
    }

    // MARK: Gambar dan suara

    func aturVideo(_ avcC: Data) { info.avcC = avcC }

    /// Antrean setara lebih dari 0,7 detik siaran berarti internet tidak cukup cepat.
    var menumpuk: Bool { tahap == .tersiar && tertunda > byte(detik: 0.7) }

    private func byte(detik: Double) -> Int { Int(Double(info.kbpsVideo + 128) * 125 * detik) }

    /// `waktu` dalam milidetik menurut jam HP.
    func kirimVideo(_ isi: Data, utuh: Bool, waktu: Int64) {
        guard tahap == .tersiar, let avcC = info.avcC else { return }
        // Gambar biasa hanya berisi perubahan, jadi tidak berarti sebelum ada satu gambar utuh.
        if awal == nil {
            guard utuh else { return }
            awal = waktu
        }
        // Terlalu tertinggal: buang gambar sampai gambar utuh berikutnya. Suara tetap jalan.
        if tertunda > byte(detik: 3) { membuang = true }
        if membuang {
            guard utuh, tertunda < byte(detik: 1) else { return }
            membuang = false
        }
        let t = lama(waktu)
        var d = Data()
        if avcTerkirim != avcC {
            avcTerkirim = avcC
            d.append(pesan(jenis: 9, jalur: 6, aliran: idAliran, waktu: t, isi: Data([0x17, 0, 0, 0, 0]) + avcC))
        }
        d.append(pesan(jenis: 9, jalur: 6, aliran: idAliran, waktu: t, isi: Data([utuh ? 0x17 : 0x27, 1, 0, 0, 0]) + isi))
        kirim(d)
    }

    private var aacTerkirim = false

    func kirimAudio(_ isi: Data, waktu: Int64) {
        guard tahap == .tersiar, let awal, waktu >= awal else { return }
        let t = lama(waktu)
        var d = Data()
        if !aacTerkirim {
            aacTerkirim = true
            d.append(pesan(jenis: 8, jalur: 5, aliran: idAliran, waktu: t, isi: Data([0xAF, 0]) + info.aac))
        }
        d.append(pesan(jenis: 8, jalur: 5, aliran: idAliran, waktu: t, isi: Data([0xAF, 1]) + isi))
        kirim(d)
    }

    private func lama(_ waktu: Int64) -> UInt32 { UInt32(truncatingIfNeeded: max(0, waktu - (awal ?? waktu))) }

    // MARK: Potongan

    private func pesan(jenis: UInt8, jalur: UInt8, aliran: UInt32, waktu: UInt32, isi: Data) -> Data {
        let panjang = waktu >= 0xFF_FFFF
        var d = Data(capacity: isi.count + 24 + isi.count / chunkKeluar * 5)
        d.append(jalur)
        d.besar24(panjang ? 0xFF_FFFF : waktu)
        d.besar24(UInt32(isi.count))
        d.append(jenis)
        d.kecil32(aliran)
        if panjang { d.besar32(waktu) }
        var i = isi.startIndex
        while i < isi.endIndex {
            if i != isi.startIndex {
                d.append(0xC0 | jalur)
                if panjang { d.besar32(waktu) }
            }
            let j = min(i + chunkKeluar, isi.endIndex)
            d.append(isi[i..<j])
            i = j
        }
        return d
    }

    /// Hasilnya false jika potongan berikutnya belum lengkap.
    private func bacaChunk() -> Bool {
        guard let b0 = masuk.first else { return false }
        let bentuk = Int(b0 >> 6)
        var jalur = Int(b0 & 63)
        var i = 1
        if jalur == 0 {
            guard masuk.count >= 2 else { return false }
            jalur = 64 + Int(masuk[1])
            i = 2
        } else if jalur == 1 {
            guard masuk.count >= 3 else { return false }
            jalur = 64 + Int(masuk[1]) + Int(masuk[2]) * 256
            i = 3
        }
        var h = kepala[jalur] ?? Kepala()
        let ukuran = [11, 7, 3, 0][bentuk]
        guard masuk.count >= i + ukuran else { return false }
        func tiga(_ j: Int) -> Int { Int(masuk[j]) << 16 | Int(masuk[j + 1]) << 8 | Int(masuk[j + 2]) }
        if bentuk <= 2 { h.waktuPanjang = tiga(i) == 0xFF_FFFF }
        if bentuk <= 1 {
            h.panjang = tiga(i + 3)
            h.jenis = masuk[i + 6]
        }
        i += ukuran
        if h.waktuPanjang { i += 4 }
        let n = min(h.panjang - h.isi.count, chunkMasuk)
        guard n >= 0, masuk.count >= i + n else { return false }
        h.isi.append(contentsOf: masuk[i..<i + n])
        masuk.removeFirst(i + n)
        if h.isi.count >= h.panjang {
            let isi = h.isi
            h.isi = []
            kepala[jalur] = h
            proses(h.jenis, isi)
        } else {
            kepala[jalur] = h
        }
        return true
    }
}
