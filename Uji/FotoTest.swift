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
        let hidup = Tujuan(id: "a", jenis: .youtube, nama: "YouTube", server: "rtmp://localhost:19351/live", kunci: "aplikasi" + SiaranTest.kunci)
        let mati = Tujuan(id: "b", jenis: .tiktok, nama: "TikTok", server: "rtmp://localhost:19399/live", kunci: "x")
        studio.simpanTujuan([hidup, mati])
        XCTAssertNil(studio.mulaiSiaran([hidup, mati]))
        XCTAssertTrue(tunggu(8) { self.studio.status.first?.keadaan == .tersiar }, "\(studio.status)")
        foto("22-siaran", 3)
        lembar("23-status", .status("b"))
        lembar("24-hentikan", .hentikan)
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

        var m = studio.setelan
        m.bentuk = .mendatar
        studio.aturSetelan(m)
        foto("25-mendatar", 3)
        lembar("26-mendatar-mulai", .mulai)
        studio.tumpukan = []
        m.bentuk = .tegak
        studio.aturSetelan(m)
        foto("27-tegak-lagi", 3)
        studio.simpanTujuan([])
    }
}
