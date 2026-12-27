import CoreImage
import CryptoKit
import Foundation
import ImageIO
import Security

/// Membungkus isi yang tidak boleh tersimpan terbuka: stream key, token login, dan alamat overlay.
protocol Rahasia {
    func tutup(_ terbuka: String) -> String
    func buka(_ tertutup: String) -> String
}

/// Kunci pembukanya ada di Keychain HP. Aplikasi dan siaran layar memakai kunci yang sama.
struct BrankasHp: Rahasia {
    private static let kunci: SymmetricKey = {
        let cari: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: "com.amaurystudios.live",
            kSecAttrAccount as String: "kunci-brankas"
        ]
        var hasil: CFTypeRef?
        let ambil = cari.merging([kSecReturnData as String: true]) { $1 }
        if SecItemCopyMatching(ambil as CFDictionary, &hasil) == errSecSuccess, let d = hasil as? Data {
            return SymmetricKey(data: d)
        }
        let baru = SymmetricKey(size: .bits256)
        let isi = baru.withUnsafeBytes { Data($0) }
        let simpan = cari.merging([
            kSecValueData as String: isi,
            // Siaran layar berjalan saat HP dipakai main, jadi harus terbaca setelah HP pernah dibuka sekali.
            kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        ]) { $1 }
        let status = SecItemAdd(simpan as CFDictionary, nil)
        if status != errSecSuccess { NSLog("Keychain menolak menyimpan kunci (%d)", status) }
        return baru
    }()

    func tutup(_ terbuka: String) -> String {
        guard !terbuka.isEmpty, let k = try? AES.GCM.seal(Data(terbuka.utf8), using: Self.kunci).combined else { return "" }
        return k.base64EncodedString()
    }

    func buka(_ tertutup: String) -> String {
        guard let d = Data(base64Encoded: tertutup), !d.isEmpty, let k = try? AES.GCM.SealedBox(combined: d),
              let isi = try? AES.GCM.open(k, using: Self.kunci) else { return "" }
        return String(decoding: isi, as: UTF8.self)
    }
}

private extension Tujuan {
    func ubahRahasia(_ f: (String) -> String) -> Tujuan {
        var t = self
        t.kunci = f(kunci)
        t.akun?.akses = f(akun?.akses ?? "")
        t.akun?.segar = f(akun?.segar ?? "")
        return t
    }
}

private extension Adegan {
    /// Alamat overlay web memuat token akun, jadi ikut dirahasiakan.
    func ubahRahasia(_ f: (String) -> String) -> Adegan {
        var a = self
        a.lapisan = lapisan.map { l in
            var x = l
            if l.jenis.halamanWeb { x.isi = f(l.isi) }
            return x
        }
        return a
    }
}

/// Semua yang diingat aplikasi. Disimpan di tempat bersama supaya siaran layar bisa membacanya.
final class Gudang {
    static let grup = "group.com.amaurystudios.live"

    private let pref: UserDefaults
    private let rahasia: Rahasia

    init(pref: UserDefaults? = nil, rahasia: Rahasia = BrankasHp()) {
        self.pref = pref ?? UserDefaults(suiteName: Gudang.grup) ?? .standard
        self.rahasia = rahasia
    }

    var tujuan: [Tujuan] {
        get { baca("tujuan", [Tujuan].self)?.map { $0.ubahRahasia(rahasia.buka) } ?? [] }
        set { tulis("tujuan", newValue.map { $0.ubahRahasia(rahasia.tutup) }) }
    }

    func ubahTujuan(_ id: String, _ ubah: (inout Tujuan) -> Void) {
        tujuan = tujuan.map { t in
            guard t.id == id else { return t }
            var x = t
            ubah(&x)
            return x
        }
    }

    var adegan: [Adegan] {
        get {
            let a = baca("adegan", [Adegan].self)?.map { $0.ubahRahasia(rahasia.buka) } ?? []
            return a.isEmpty ? Adegan.bawaan() : a
        }
        set { tulis("adegan", newValue.map { $0.ubahRahasia(rahasia.tutup) }) }
    }

    var adeganAktif: String {
        get { pref.string(forKey: "adeganAktif") ?? "" }
        set { pref.set(newValue, forKey: "adeganAktif") }
    }

    var setelan: Setelan {
        get { baca("setelan", Setelan.self) ?? Setelan() }
        set { tulis("setelan", newValue) }
    }

    var suara: Suara {
        get { baca("suara", Suara.self) ?? Suara() }
        set { tulis("suara", newValue) }
    }

    /// Judul siaran terakhir, dipakai platform yang membuat siaran baru lewat login.
    var judul: String {
        get { pref.string(forKey: "judul").flatMap { $0.isEmpty ? nil : $0 } ?? "Siaran langsung" }
        set { pref.set(newValue, forKey: "judul") }
    }

    /// Komentar penonton tampil di atas pratinjau.
    var komentarTampil: Bool {
        get { pref.object(forKey: "komentarTampil") as? Bool ?? true }
        set { pref.set(newValue, forKey: "komentarTampil") }
    }

    // MARK: Titipan untuk siaran layar

    /// Tujuan yang alamatnya sudah siap, ditinggalkan aplikasi untuk siaran layar.
    var tujuanLayar: [Tujuan] {
        get { baca("tujuanLayar", [Tujuan].self)?.map { $0.ubahRahasia(rahasia.buka) } ?? [] }
        set { tulis("tujuanLayar", newValue.map { $0.ubahRahasia(rahasia.tutup) }) }
    }

    /// Tujuan yang sedang dipakai siaran layar, supaya siarannya bisa ditutup di platform setelah selesai.
    var idLayar: [String] {
        get { pref.stringArray(forKey: "idLayar") ?? [] }
        set { pref.set(newValue, forKey: "idLayar") }
    }

    /// Permintaan dari aplikasi supaya siaran layar berhenti.
    var hentikanLayar: Bool {
        get { pref.bool(forKey: "hentikanLayar") }
        set { pref.set(newValue, forKey: "hentikanLayar") }
    }

    var kabarLayar: KabarLayar? {
        get { baca("kabarLayar", KabarLayar.self) }
        set {
            if let newValue { tulis("kabarLayar", newValue) } else { pref.removeObject(forKey: "kabarLayar") }
        }
    }

    /// Gambar yang dipilih pengguna disalin ke sini, supaya siaran layar juga bisa membukanya.
    static var folderGambar: URL {
        let fm = FileManager.default
        let dasar = fm.containerURL(forSecurityApplicationGroupIdentifier: grup)
            ?? fm.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        let f = dasar.appendingPathComponent("gambar", isDirectory: true)
        try? fm.createDirectory(at: f, withIntermediateDirectories: true)
        return f
    }

    /// Membuka gambar yang sudah dipilih pengguna. Isinya langsung dibaca penuh, supaya tidak dibuka ulang di setiap gambar siaran.
    static func bukaGambar(_ nama: String, sisi: Int = 1920) -> CIImage? {
        guard !nama.isEmpty, let s = CGImageSourceCreateWithURL(folderGambar.appendingPathComponent(nama) as CFURL, nil),
              let g = CGImageSourceCreateThumbnailAtIndex(s, 0, [
                  kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceCreateThumbnailWithTransform: true,
                  kCGImageSourceShouldCacheImmediately: true, kCGImageSourceThumbnailMaxPixelSize: sisi
              ] as CFDictionary) else { return nil }
        return CIImage(cgImage: g)
    }

    private func baca<T: Decodable>(_ nama: String, _ jenis: T.Type) -> T? {
        guard let d = pref.data(forKey: nama) else { return nil }
        return try? JSONDecoder().decode(T.self, from: d)
    }

    private func tulis<T: Encodable>(_ nama: String, _ isi: T) {
        if let d = try? JSONEncoder().encode(isi) { pref.set(d, forKey: nama) }
    }
}

/// Laporan dari siaran layar, yang berjalan di luar aplikasi.
struct KabarLayar: Codable, Equatable {
    var mulai: Date
    var diperbarui: Date
    var status: [StatusTujuan]
    var target: Int

    /// Siaran layar melapor setiap detik. Kalau lama diam, berarti sudah ditutup iOS.
    func masihJalan(_ sekarang: Date = Date()) -> Bool { sekarang.timeIntervalSince(diperbarui) < 6 }
}
