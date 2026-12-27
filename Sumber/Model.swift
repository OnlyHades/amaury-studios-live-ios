import CoreGraphics
import Foundation

/// Tempat siaran dikirim. Server kosong berarti pengguna harus menyalinnya dari platform itu.
enum JenisTujuan: String, Codable, CaseIterable, Identifiable {
    case tiktok, restream, youtube, facebook, twitch, kick, lainnya

    var id: String { rawValue }

    var label: String {
        switch self {
        case .tiktok: return "TikTok"
        case .restream: return "TikTok lewat Restream"
        case .youtube: return "YouTube"
        case .facebook: return "Facebook"
        case .twitch: return "Twitch"
        case .kick: return "Kick"
        case .lainnya: return "Lainnya"
        }
    }

    var serverBawaan: String {
        switch self {
        case .restream: return "rtmps://live.restream.io:1937/live"
        case .youtube: return "rtmps://a.rtmps.youtube.com/live2"
        case .facebook: return "rtmps://live-api-s.facebook.com:443/rtmp"
        case .twitch: return "rtmp://live.twitch.tv/app"
        case .tiktok, .kick, .lainnya: return ""
        }
    }

    var petunjuk: String {
        switch self {
        case .tiktok:
            return "Alamat server dan stream key ada di livecenter.tiktok.com/producer, dibuka lewat browser. "
                + "TikTok hanya memberikannya ke sebagian akun, dan key biasanya baru untuk setiap siaran."
        case .restream:
            return "Restream punya izin resmi dari TikTok. Anda login TikTok di sana sekali saja, lalu setiap siaran dari aplikasi ini diteruskan ke TikTok."
        case .youtube: return "Buka studio.youtube.com, pilih Buat lalu Mulai live, dan salin stream key."
        case .facebook: return "Buka facebook.com/live/producer, pilih Software streaming, dan salin stream key."
        case .twitch: return "Buka dashboard.twitch.tv, pilih Settings lalu Stream, dan salin Primary Stream key."
        case .kick: return "Buka dashboard Kick, pilih Stream URL & Key, dan salin keduanya."
        case .lainnya: return "Isi alamat RTMP atau RTMPS dan stream key dari platform tujuan."
        }
    }
}

/// Akun platform yang terhubung lewat login.
struct Akun: Codable, Equatable {
    var nama: String
    var id = ""
    var akses = ""
    /// Dipakai untuk meminta token akses baru tanpa login ulang.
    var segar = ""
    /// true jika platform menolak izinnya, jadi pengguna harus masuk lagi.
    var habis = false
}

enum Privasi: String, Codable, CaseIterable, Identifiable {
    case publik = "public", tautan = "unlisted", pribadi = "private"

    var id: String { rawValue }

    var label: String {
        switch self {
        case .publik: return "Semua orang"
        case .tautan: return "Yang punya tautan"
        case .pribadi: return "Hanya saya"
        }
    }
}

struct Tujuan: Codable, Equatable, Identifiable {
    var id = idBaru()
    var jenis: JenisTujuan
    var nama: String
    var server: String
    var kunci: String
    var aktif = true
    /// Kalau terisi, `server` dan `kunci` diambil sendiri setiap kali mulai siaran.
    var akun: Akun?
    /// Siaran yang sedang berjalan di platform itu, menurut nomornya di sana.
    var idSiaran = ""
    var privasi = Privasi.publik
    var untukAnak = false
}

enum Bentuk: String, Codable, CaseIterable, Identifiable {
    case tegak, mendatar
    var id: String { rawValue }
    var label: String { self == .tegak ? "Tegak 9:16" : "Mendatar 16:9" }
}

enum Kualitas: String, Codable, CaseIterable, Identifiable {
    case hemat, standar, tinggi

    var id: String { rawValue }

    var label: String {
        switch self {
        case .hemat: return "Hemat 540p"
        case .standar: return "Standar 720p"
        case .tinggi: return "Tinggi 1080p"
        }
    }

    var sisiPanjang: Int { [.hemat: 960, .standar: 1280, .tinggi: 1920][self]! }
    var sisiPendek: Int { [.hemat: 540, .standar: 720, .tinggi: 1080][self]! }
    var bitrateSaran: Int { [.hemat: 1500, .standar: 2500, .tinggi: 4500][self]! }
}

struct Setelan: Codable, Equatable {
    var bentuk = Bentuk.tegak
    var kualitas = Kualitas.standar
    var fps = 30
    /// kilobit per detik
    var bitrate = Kualitas.standar.bitrateSaran
    var bitrateOtomatis = true

    var lebar: Int { bentuk == .tegak ? kualitas.sisiPendek : kualitas.sisiPanjang }
    var tinggi: Int { bentuk == .tegak ? kualitas.sisiPanjang : kualitas.sisiPendek }
    var rasio: CGFloat { CGFloat(lebar) / CGFloat(tinggi) }

    /// iOS menutup siaran layar yang memakai memori lebih dari sekitar 50 MB, jadi ukurannya dibatasi.
    var untukLayar: Setelan {
        var s = self
        if s.kualitas == .tinggi { s.kualitas = .standar }
        s.fps = 30
        return s
    }
}

struct Suara: Codable, Equatable {
    var mik = 100
    var mikBisu = false
    /// Suara game dan aplikasi lain. Di iOS hanya tersedia saat menyiarkan layar.
    var dalam = 70
}

enum SumberUtama: String, Codable, CaseIterable, Identifiable {
    case kameraDepan, kameraBelakang, layar, gambar

    var id: String { rawValue }
    var kamera: Bool { self == .kameraDepan || self == .kameraBelakang }

    var label: String {
        switch self {
        case .kameraDepan: return "Kamera depan"
        case .kameraBelakang: return "Kamera belakang"
        case .layar: return "Layar HP"
        case .gambar: return "Gambar atau warna"
        }
    }
}

enum JenisLapisan: String, Codable, CaseIterable, Identifiable {
    case streamelements, web, teks, gambar, kamera

    var id: String { rawValue }
    var halamanWeb: Bool { self == .streamelements || self == .web }

    var label: String {
        switch self {
        case .streamelements: return "Overlay StreamElements"
        case .web: return "Halaman web lain"
        case .teks: return "Teks"
        case .gambar: return "Gambar"
        case .kamera: return "Kamera kecil"
        }
    }
}

/// Satu benda di atas gambar utama, sama seperti "source" di OBS.
/// Posisi dan ukuran dalam pecahan kanvas (0..1), titik awal di kiri atas.
struct Lapisan: Codable, Equatable, Identifiable {
    var id = idBaru()
    var jenis: JenisLapisan
    var nama: String
    var tampil = true
    var x: CGFloat = 0
    var y: CGFloat = 0
    var lebar: CGFloat = 1
    var tinggi: CGFloat = 1
    /// Alamat web, isi teks, atau nama berkas gambar, tergantung jenisnya.
    var isi = ""
    /// ARGB
    var warna: UInt32 = 0xFFFF_FFFF
    /// Teks: pakai kotak gelap di belakang tulisan.
    var latar = true
    /// Halaman web: true jika overlay dibuat untuk 1920x1080, false untuk 1080x1920.
    var mendatar = false
    /// Kamera kecil: true untuk bulat, false untuk persegi bersudut halus.
    var bulat = false

    var kotak: CGRect { CGRect(x: x, y: y, width: lebar, height: tinggi) }

    /// Menjaga bentuk lapisan saat kanvas berganti dari tegak ke mendatar atau sebaliknya.
    func sesuaikan(dari lama: Setelan, ke baru: Setelan) -> Lapisan {
        guard lama.bentuk != baru.bentuk else { return self }
        let bentukAsli = lebar * CGFloat(lama.lebar) / (tinggi * CGFloat(lama.tinggi))
        var l = lebar
        var t = l * CGFloat(baru.lebar) / (bentukAsli * CGFloat(baru.tinggi))
        let batas = max(tinggi, 0.2)
        if t > batas {
            t = batas
            l = t * CGFloat(baru.tinggi) * bentukAsli / CGFloat(baru.lebar)
        }
        if l > 1 {
            t /= l
            l = 1
        }
        var h = self
        h.lebar = l
        h.tinggi = t
        h.x = min(max(x + lebar / 2 - l / 2, 0), 1 - l)
        h.y = min(max(y + tinggi / 2 - t / 2, 0), 1 - t)
        return h
    }
}

/// Susunan gambar utama dan lapisan, sama seperti "scene" di OBS.
struct Adegan: Codable, Equatable, Identifiable {
    var id = idBaru()
    var nama: String
    var sumber: SumberUtama
    /// Nama berkas gambar latar. Dipakai hanya jika sumber = gambar.
    var gambar = ""
    var lapisan: [Lapisan] = []

    static func bawaan() -> [Adegan] {
        [
            Adegan(nama: "Kamera", sumber: .kameraDepan),
            Adegan(nama: "Layar HP", sumber: .layar),
            Adegan(nama: "Jeda", sumber: .gambar, lapisan: [
                Lapisan(jenis: .teks, nama: "Teks jeda", x: 0.1, y: 0.42, lebar: 0.8, tinggi: 0.12,
                        isi: "Sebentar ya, segera kembali", latar: false)
            ])
        ]
    }
}

func idBaru() -> String { UUID().uuidString }

/// Keadaan satu tujuan saat siaran.
enum Keadaan: String, Codable { case menyambung, tersiar, menyambungUlang, gagal, dihentikan }

struct StatusTujuan: Codable, Equatable, Identifiable {
    var id: String
    var nama: String
    var keadaan = Keadaan.menyambung
    /// bit per detik yang benar-benar terkirim
    var bitrate = 0
    var pesan: String?
}
