@testable import AmauryStudiosLive
import XCTest

/// Memotret aplikasi yang sedang berjalan di iPhone tiruan, untuk diperiksa mata.
@MainActor
final class FotoTest: XCTestCase {
    private var studio: Studio!

    override func setUp() async throws {
        try XCTSkipIf(folderKeluar == nil)
        studio = try XCTUnwrap(AplikasiLive.studioUji)
    }

    private func foto(_ nama: String, _ jeda: TimeInterval = 1.1) {
        tunggu(jeda)
        let minta = folderKeluar!.appendingPathComponent("minta-\(nama)")
        FileManager.default.createFile(atPath: minta.path, contents: nil)
        XCTAssertTrue(tunggu(15) { !FileManager.default.fileExists(atPath: minta.path) }, nama)
    }

    private func lembar(_ nama: String, _ l: Lembar...) {
        studio.tumpukan = l
        foto(nama)
    }

    func testSemuaTampilan() {
        let akun = Akun(nama: "Kanal Adit", id: "UC1", akses: "a", segar: "b")
        let tiktok = Tujuan(id: "tt", jenis: .tiktok, nama: "TikTok", server: "rtmps://push.contoh.com/game", kunci: "kunci")
        let youtube = Tujuan(id: "yt", jenis: .youtube, nama: "YouTube", server: JenisTujuan.youtube.serverBawaan, kunci: "", akun: akun)
        var twitch = Tujuan(id: "tw", jenis: .twitch, nama: "Twitch", server: JenisTujuan.twitch.serverBawaan, kunci: "", akun: Akun(nama: "adit", id: "7", habis: true))
        studio.pasangLayananUji([LayananYoutube(idKlien: "uji"), LayananTwitch(idKlien: "uji"), LayananFacebook(idAplikasi: "", tokenKlien: ""), LayananKick(idKlien: "", rahasia: "")])
        studio.simpanTujuan([])
        studio.tumpukan = []
        foto("01-pertama", 2.5)
        lembar("02-pilih-platform", .tujuan)
        lembar("03-tambah-youtube", .tujuan, .ubahTujuan(nil, .youtube, pakaiKunci: false))
        lembar("04-tambah-tiktok", .tujuan, .ubahTujuan(nil, .tiktok, pakaiKunci: false))
        lembar("04b-tiktok-restream", .tujuan, .ubahTujuan(nil, .tiktok, pakaiKunci: false), .ubahTujuan(nil, .restream, pakaiKunci: false))
        lembar("04c-tiktok-key", .tujuan, .ubahTujuan(nil, .tiktok, pakaiKunci: false), .ubahTujuan(nil, .tiktok, pakaiKunci: true))
        lembar("05-kick-belum-aktif", .tujuan, .ubahTujuan(nil, .kick, pakaiKunci: false))

        studio.simpanTujuan([tiktok, youtube, twitch])
        studio.simpanAdegan({
            var a = studio.daftarAdegan[0]
            a.lapisan = [
                Lapisan(jenis: .teks, nama: "Mabar malam ini", x: 0.1, y: 0.06, lebar: 0.8, tinggi: 0.08, isi: "Mabar malam ini")
            ]
            return a
        }())
        studio.tumpukan = []
        foto("06-siap")
        lembar("07-tujuan", .tujuan)
        lembar("08-akun-youtube", .tujuan, .akun(youtube))
        lembar("09-izin-habis", .tujuan, .akun(twitch))
        twitch.aktif = false
        studio.simpanTujuan([tiktok, youtube, twitch])
        lembar("10-mulai", .mulai)
        lembar("10b-komentar-belum-siaran", .komentar)
        lembar("11-lapisan", .lapisan)
        lembar("12-streamelements", .lapisan, .ubahLapisan(LembarLapisan.awal(.streamelements, studio.setelan), baru: true))
        lembar("13-teks", .lapisan, .ubahLapisan(studio.adegan!.lapisan[0], baru: false))
        lembar("14-suara", .suara)
        lembar("15-setelan", .setelan)
        lembar("16-tentang", .setelan, .tentang)
        lembar("17-adegan", .adegan(studio.daftarAdegan[2]))
        studio.tumpukan = []
        studio.pakaiAdegan(studio.daftarAdegan[1].id)
        foto("18-adegan-layar")
        lembar("19-mulai-layar", .mulai)
        studio.tumpukan = []
        studio.pakaiAdegan(studio.daftarAdegan[2].id)
        foto("20-jeda")
        studio.pakaiAdegan(studio.daftarAdegan[0].id)

        // Kode login, dari server Twitch tiruan yang tidak pernah selesai.
        let s = ServerWeb()
        s.jawab = { p in
            p.jalur == "/device"
                ? jawaban(200, ["device_code": "d", "user_code": "ABCDEFGH", "interval": 1, "expires_in": 60, "verification_uri": "http://localhost:1/"])
                : jawaban(400, ["message": "authorization_pending"])
        }
        studio.pasangLayananUji([LayananTwitch(idKlien: "uji", pintu: s.alamat, api: s.alamat)])
        lembar("21-kode-login", .masuk(.twitch, nil))
        studio.tumpukan = []
        s.tutup()
        tunggu(1.5)

        // Siaran sungguhan dari aplikasi ke dua server, salah satunya mati.
        let yt = YoutubeRamai()
        defer { yt.server.tutup() }
        yt.tulis("1", "Rina Putri", "Halo kak, akhirnya live juga")
        studio.pasangLayananUji([yt.layanan])
        let hidup = Tujuan(id: "a", jenis: .youtube, nama: "YouTube", server: "rtmp://localhost:19351/live", kunci: "aplikasi" + SiaranTest.kunci,
                           akun: Akun(nama: "Kanal Adit", id: "UC1", akses: "google-1", segar: "s"), idSiaran: "siaran-1")
        let mati = Tujuan(id: "b", jenis: .tiktok, nama: "TikTok", server: "rtmp://localhost:19399/live", kunci: "x")
        studio.simpanTujuan([hidup, mati])
        XCTAssertNil(studio.mulaiSiaran([hidup, mati]))
        XCTAssertTrue(tunggu(8) { self.studio.status.first?.keadaan == .tersiar }, "\(studio.status)")
        // Penonton dan komentar dibaca sungguhan dari server YouTube tiruan.
        XCTAssertTrue(tunggu(8) { self.studio.ramai.total == 128 && self.studio.ramai.komentar.count == 1 }, "\(studio.ramai)")
        foto("22-siaran", 3)
        lembar("23-status", .status("b"))
        lembar("24-hentikan", .hentikan)
        lembar("24b-komentar", .komentar)
        studio.tumpukan = []
        tunggu(1.5)
        let ramai = Ramai(tujuan: ["a": PenontonTujuan(jumlah: 1204)], komentar: [
            Komentar(nomor: "1", jenis: .youtube, nama: "Rina Putri", isi: "Halo kak, akhirnya live juga"),
            Komentar(nomor: "2", jenis: .twitch, nama: "budi_gaming", isi: "gas ranked"),
            Komentar(nomor: "3", jenis: .youtube, nama: "Sari", isi: "Semangat ya, aku nonton dari Surabaya sambil nunggu hujan reda, seru banget mainnya malam ini", hadiah: "Rp20.000"),
            Komentar(nomor: "4", jenis: .twitch, nama: "adit77", isi: "itu pakai HP apa?"),
            Komentar(nomor: "5", jenis: .youtube, nama: "Dewi", isi: "🔥🔥🔥"),
            Komentar(nomor: "6", jenis: .youtube, nama: "Rina Putri", isi: "keren"),
            Komentar(nomor: "7", jenis: .twitch, nama: "budi_gaming", isi: "Cheer100 mantap", hadiah: "100 Bits")
        ])
        studio.pasangRamaiUji(ramai)
        foto("24c-siaran-ramai")
        studio.pasangRamaiUji(ramai)
        lembar("24d-komentar-ramai", .komentar)
        // Halaman platform terbuka di separuh bawah, dan studio di atasnya tetap bisa dipakai.
        studio.pasangRamaiUji(ramai)
        studio.bukaDiBawah("http://localhost:1/")
        XCTAssertTrue(tunggu(5) { self.studio.halamanBawah != nil })
        foto("24e-halaman-bawah", 2)
        studio.buka(.hentikan)
        XCTAssertTrue(tunggu(5) { self.studio.tumpukan == [.hentikan] })
        foto("24f-hentikan-dari-halaman-bawah", 1.5)
        studio.tumpukan = []
        // Aplikasi ditinggal sebentar lalu dibuka lagi: siarannya tidak boleh putus.
        studio.ditinggal()
        tunggu(4)
        XCTAssertEqual(studio.status.first?.keadaan, .tersiar)
        studio.dibuka()
        tunggu(2)
        XCTAssertEqual(studio.status.first?.keadaan, .tersiar)
        studio.hentikanSiaran()
        XCTAssertFalse(studio.tayang)
        XCTAssertNil(studio.ramai.total)
        XCTAssertFalse(studio.ramai.komentar.isEmpty, "Komentar terakhir masih bisa dibaca")

        var m = studio.setelan
        m.bentuk = .mendatar
        studio.aturSetelan(m)
        foto("25-mendatar", 3)
        lembar("26-mendatar-mulai", .mulai)
        studio.tumpukan = []
        XCTAssertNil(studio.mulaiSiaran([hidup]))
        XCTAssertTrue(studio.ramai.komentar.isEmpty, "Siaran baru mulai dengan komentar kosong")
        XCTAssertTrue(tunggu(10) { self.studio.ramai.total == 128 }, "\(studio.ramai) \(studio.status)")
        studio.pasangRamaiUji(ramai)
        foto("26b-mendatar-siaran", 1.5)
        studio.hentikanSiaran()
        m.bentuk = .tegak
        studio.aturSetelan(m)
        foto("27-tegak-lagi", 3)
        studio.simpanTujuan([])
    }
}
