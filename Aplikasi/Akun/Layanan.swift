import CryptoKit
import Foundation

/// Kegagalan yang kalimatnya boleh langsung dibaca pengguna.
struct GagalAkun: LocalizedError, Equatable {
    enum Jenis { case biasa, jaringan, tidakAman, perluMasukLagi }
    var pesan: String
    var jenis = Jenis.biasa
    /// Alasan dari daftar resmi platform, kalau ada.
    var sebab = ""

    init(_ pesan: String, _ jenis: Jenis = .biasa, sebab: String = "") {
        self.pesan = pesan
        self.jenis = jenis
        self.sebab = sebab
    }

    /// true jika masalahnya di jaringan atau server, jadi mungkin selesai sendiri.
    var bolehDiulang: Bool { jenis == .jaringan || jenis == .tidakAman }

    var errorDescription: String? { pesan }

    /// Izin dicabut atau habis masa berlakunya.
    static func perluMasukLagi(_ label: String) -> GagalAkun {
        GagalAkun("Izin \(label) sudah habis. Buka tujuan ini lalu masuk lagi.", .perluMasukLagi)
    }
}

/// Yang dibutuhkan proses login dari layar aplikasi.
@MainActor
protocol LayarLogin: AnyObject {
    func buka(_ alamat: URL)
    /// Kode ini harus sama dengan yang tampil di browser.
    func kode(_ kode: String, _ alamat: URL)
    /// Membuka halaman resmi dan menunggu sampai halaman itu kembali ke aplikasi lewat `skema`.
    func mintaIzin(_ alamat: URL, skema: String) async throws -> URL
}

/// Login dan pengambilan alamat siaran di satu platform.
class Layanan {
    typealias Simpan = @MainActor (Akun) -> Void

    let jenis: JenisTujuan
    let jaringan: Jaringan
    var label: String { jenis.label }

    init(_ jenis: JenisTujuan) {
        self.jenis = jenis
        jaringan = Jaringan(jenis.label)
    }

    /// false jika aplikasi ini belum didaftarkan di platform itu.
    var terdaftar: Bool { false }
    /// true jika siaran baru di platform ini butuh judul.
    var pakaiJudul: Bool { false }

    func masuk(_ layar: LayarLogin) async throws -> Akun { throw GagalAkun("Login \(label) belum tersedia.") }

    /// Mengambil alamat dan stream key untuk siaran sekarang.
    /// `simpan` dipanggil begitu token diperbarui, karena token lama langsung tidak berlaku.
    func siapkan(_ t: Tujuan, judul: String, simpan: @escaping Simpan) async throws -> Tujuan { t }

    /// Menutup siaran di platform. `batal` berarti siarannya belum pernah tayang.
    func akhiri(_ t: Tujuan, batal: Bool, simpan: @escaping Simpan) async throws {}

    /// Mencabut izin aplikasi ini dari akun pengguna.
    func keluar(_ akun: Akun) async throws {}

    /// Melaporkan penonton dan komentar sampai dibatalkan. Selesai sendiri jika platform ini tidak menyediakannya.
    func pantau(_ t: Tujuan, token: @escaping PemakaiToken, kabar: PendengarPenonton) async throws {}

    /// Lamanya satu detik. Uji otomatis mempercepatnya.
    var detik = 1.0

    func jeda(_ lama: Double) async throws { try await Task.sleep(nanoseconds: UInt64(max(lama * detik, 0.001) * 1_000_000_000)) }

    /// Hasilnya akun dengan token baru, atau nil jika pengguna harus login ulang.
    func segarkan(_ akun: Akun) async throws -> Akun? { nil }

    /// Menjalankan `panggil`, dan memperbarui token sekali saja kalau sudah kedaluwarsa.
    func denganToken(_ akun: Akun, _ simpan: Simpan, _ panggil: (String) async throws -> Jawaban) async throws -> Jawaban {
        let pertama = try await panggil(akun.akses)
        if pertama.kode != 401 { return pertama }
        guard let baru = try await segarkan(akun) else { throw GagalAkun.perluMasukLagi(label) }
        await simpan(baru)
        let kedua = try await panggil(baru.akses)
        if kedua.kode == 401 { throw GagalAkun.perluMasukLagi(label) }
        return kedua
    }

    /// Menunggu pengguna menyetujui di browser. `tanya` menghasilkan nil selama belum disetujui.
    func tungguSetuju(jeda: Int, berlaku: Int, _ tanya: () async throws -> Akun?) async throws -> Akun {
        let batas = Date().addingTimeInterval(TimeInterval(berlaku))
        while Date() < batas {
            try await Task.sleep(nanoseconds: UInt64(min(max(jeda, 1), 60)) * 1_000_000_000)
            // Selama pengguna ada di browser, internet aplikasi ini bisa terputus sebentar.
            do {
                if let a = try await tanya() { return a }
            } catch let e as GagalAkun where e.jenis == .jaringan {
                continue
            }
        }
        throw GagalAkun("Waktu masuk ke \(label) habis. Coba lagi.")
    }

    func gagal(_ j: Jawaban, _ kegiatan: String) -> GagalAkun {
        if j.kode >= 500 { return GagalAkun("Server \(label) sedang bermasalah (kode \(j.kode)). Coba lagi nanti.", .jaringan) }
        return GagalAkun("\(label) menolak saat \(kegiatan) (kode \(j.kode)). Coba lagi nanti.")
    }

    /// Membaca jawaban token. Server boleh tidak mengirim token penyegar baru, artinya yang lama tetap dipakai.
    func dariToken(_ j: Jawaban, lama: Akun = Akun(nama: "")) throws -> Akun {
        var a = lama
        a.akses = j.isi["access_token"].teks
        if a.akses.isEmpty { throw gagal(j, "memberi izin") }
        let segar = j.isi["refresh_token"].teks
        if !segar.isEmpty { a.segar = segar }
        a.habis = false
        return a
    }
}

/// Isi JSON yang boleh kosong di mana saja, supaya jawaban yang tidak lengkap tidak membuat aplikasi mati.
struct Isi {
    let nilai: Any?

    init(_ nilai: Any?) { self.nilai = nilai }

    subscript(_ k: String) -> Isi { Isi((nilai as? [String: Any])?[k]) }

    var teks: String { nilai as? String ?? (nilai as? NSNumber)?.stringValue ?? "" }
    var angka: Int { (nilai as? NSNumber)?.intValue ?? Int(teks) ?? 0 }
    var daftar: [Isi] { (nilai as? [Any])?.map { Isi($0) } ?? [] }
    var ada: Bool { nilai != nil && !(nilai is NSNull) }
    func angka(kalauKosong n: Int) -> Int { ada ? angka : n }
}

struct Jawaban {
    let kode: Int
    let isi: Isi
    var berhasil: Bool { (200...299).contains(kode) }
}

/// Permintaan ke server platform. Token dan kunci tidak pernah ikut di alamat atau catatan.
final class Jaringan: NSObject, URLSessionTaskDelegate {
    private let label: String
    private lazy var sesi: URLSession = {
        let c = URLSessionConfiguration.ephemeral
        c.timeoutIntervalForRequest = 15
        c.httpShouldSetCookies = false
        return URLSession(configuration: c, delegate: Pengarah(), delegateQueue: nil)
    }()

    init(_ label: String) { self.label = label }

    /// Kalau dialihkan, token bisa terkirim ke alamat lain. Jadi pengalihan tidak diikuti.
    private final class Pengarah: NSObject, URLSessionTaskDelegate {
        func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                        newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
            completionHandler(nil)
        }
    }

    func kirim(_ cara: String, _ alamat: String, token: String? = nil, kepala: [String: String] = [:],
               formulir: [String: String]? = nil, json: [String: Any]? = nil) async throws -> Jawaban {
        guard let u = URL(string: alamat) else { throw GagalAkun("Alamat \(label) salah.") }
        var p = URLRequest(url: u)
        p.httpMethod = cara
        p.setValue("application/json", forHTTPHeaderField: "Accept")
        if let token { p.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization") }
        for (k, v) in kepala { p.setValue(v, forHTTPHeaderField: k) }
        if let json {
            p.setValue("application/json; charset=utf-8", forHTTPHeaderField: "Content-Type")
            p.httpBody = try JSONSerialization.data(withJSONObject: json)
        } else if cara == "POST" {
            p.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
            p.httpBody = Data(Self.susun(formulir ?? [:]).utf8)
        }
        do {
            let (d, r) = try await sesi.data(for: p)
            return Jawaban(kode: (r as? HTTPURLResponse)?.statusCode ?? 0, isi: Isi(try? JSONSerialization.jsonObject(with: d)))
        } catch let e as URLError {
            switch e.code {
            case .cancelled: throw CancellationError()
            case .secureConnectionFailed, .serverCertificateUntrusted, .serverCertificateHasBadDate,
                 .serverCertificateHasUnknownRoot, .serverCertificateNotYetValid:
                throw GagalAkun("\(label) tidak bisa dibuka dengan aman lewat jaringan ini. Mungkin diblokir penyedia internet. Coba jaringan lain.", .tidakAman)
            default: throw GagalAkun("\(label) tidak bisa dihubungi. Periksa internet lalu coba lagi.", .jaringan)
            }
        }
    }

    private static let aman = CharacterSet(charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~")

    static func susun(_ isi: [String: String]) -> String {
        func a(_ s: String) -> String { s.addingPercentEncoding(withAllowedCharacters: aman) ?? "" }
        return isi.sorted { $0.key < $1.key }.map { a($0.key) + "=" + a($0.value) }.joined(separator: "&")
    }

    /// Membaca bagian "a=1&b=2" di alamat.
    static func urai(_ s: String) -> [String: String] {
        s.split(separator: "&").reduce(into: [:]) { h, x in
            let p = x.split(separator: "=", maxSplits: 1, omittingEmptySubsequences: false)
            guard p.count == 2 else { return }
            func b(_ t: Substring) -> String { t.replacingOccurrences(of: "+", with: " ").removingPercentEncoding ?? String(t) }
            h[b(p[0])] = b(p[1])
        }
    }
}

/// Pengaman login (PKCE): kode dari browser hanya bisa ditukar oleh aplikasi yang memulai loginnya.
enum Pengaman {
    static func acak() -> String { rapi(Data((0..<32).map { _ in UInt8.random(in: 0...255) })) }
    static func sidik(_ kata: String) -> String { rapi(Data(SHA256.hash(data: Data(kata.utf8)))) }

    private static func rapi(_ d: Data) -> String {
        d.base64EncodedString().replacingOccurrences(of: "+", with: "-").replacingOccurrences(of: "/", with: "_").replacingOccurrences(of: "=", with: "")
    }
}
