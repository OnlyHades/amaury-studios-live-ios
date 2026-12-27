@testable import AmauryStudiosLive
import XCTest

final class DataTest: XCTestCase {
    private func tujuan(_ server: String, _ kunci: String) -> Tujuan { Tujuan(jenis: .lainnya, nama: "x", server: server, kunci: kunci) }

    func testAlamatSiaran() {
        XCTAssertNil(tujuan("rtmps://a.rtmps.youtube.com/live2", "abcd-1234").kesalahan)
        XCTAssertNil(tujuan("rtmp://192.168.1.5/live", "x").kesalahan)
        XCTAssertEqual(tujuan("", "x").kesalahan, "Alamat server masih kosong.")
        XCTAssertEqual(tujuan("https://a.com", "x").kesalahan, "Alamat server harus diawali rtmp:// atau rtmps://")
        XCTAssertEqual(tujuan("rtmp://", "x").kesalahan, "Alamat server tidak lengkap.")
        XCTAssertEqual(tujuan("rtmp://a.com/li ve", "x").kesalahan, "Alamat server tidak boleh berisi spasi.")
        XCTAssertEqual(tujuan("rtmp://a.com/live", " ").kesalahan, "Stream key masih kosong.")
        XCTAssertEqual(tujuan("rtmp://a.com/live", "a b").kesalahan, "Stream key tidak boleh berisi spasi.")

        // Key TikTok memuat tanda tanya, dan harus terkirim apa adanya.
        let a = AlamatRtmp(server: " rtmps://push.tiktok.com/game/ ", kunci: " stream-1?expire=9&sign=ab== ")
        XCTAssertEqual(a?.kunci, "stream-1?expire=9&sign=ab==")
        XCTAssertEqual(a?.aplikasi, "game")
        XCTAssertEqual(a?.server, "rtmps://push.tiktok.com/game")
        XCTAssertEqual(a?.port, 443)
        XCTAssertEqual(AlamatRtmp(server: "rtmp://a.com/x/y", kunci: "k")?.aplikasi, "x/y")
        XCTAssertEqual(AlamatRtmp(server: "rtmp://a.com:1936/x", kunci: "k")?.port, 1936)
    }

    func testAlamatOverlay() {
        XCTAssertNil(kesalahanOverlay(.streamelements, "https://streamelements.com/overlay/abc/token"))
        XCTAssertNotNil(kesalahanOverlay(.streamelements, "https://streamelements.com/dashboard/overlays"))
        XCTAssertNotNil(kesalahanOverlay(.streamelements, "https://palsu-streamelements.com/overlay/a"))
        XCTAssertNil(kesalahanOverlay(.web, "https://tikfinity.zerody.one/widget/x?cid=1"))
        XCTAssertEqual(kesalahanOverlay(.web, "http://a.com/x"), "Alamat harus diawali https://")
        XCTAssertEqual(kesalahanOverlay(.web, " "), "Tempel dulu alamat overlay-nya.")
    }

    func testYangDisalinDikenaliSendiri() {
        func urai(_ s: String) -> [String?] { [Salinan(s).server, Salinan(s).kunci] }
        XCTAssertEqual(urai("re_12345_abcdef"), [nil, "re_12345_abcdef"])
        XCTAssertEqual(urai(" RTMPS://push.contoh.com/game "), ["RTMPS://push.contoh.com/game", nil])
        XCTAssertEqual(urai("Server URL: rtmp://push.contoh.com/live\nStream key: stream-1?expire=9&sign=ab=="), ["rtmp://push.contoh.com/live", "stream-1?expire=9&sign=ab=="])
        XCTAssertEqual(urai("Halo semuanya, selamat datang teman-teman!"), [nil, nil])
        XCTAssertEqual(urai("abcd-efgh-ijkl-mnop-qrst"), [nil, "abcd-efgh-ijkl-mnop-qrst"])
        XCTAssertEqual(urai("https://app.restream.io/home"), [nil, nil])
        XCTAssertEqual(urai(""), [nil, nil])
        XCTAssertNil(tujuan(JenisTujuan.restream.serverBawaan, "re_1").kesalahan)
        XCTAssertEqual(AlamatRtmp(server: JenisTujuan.restream.serverBawaan, kunci: "k")?.port, 1937)
    }

    func testDataTersimpanTerkunci() {
        let p = UserDefaults(suiteName: "uji")!
        let g = gudangUji(BrankasHp())
        var t = tujuan("rtmp://a.com/live", "kunci-rahasia")
        t.akun = Akun(nama: "Adit", id: "1", akses: "token-akses", segar: "token-segar")
        g.tujuan = [t]
        var a = Adegan(nama: "Kamera", sumber: .kameraDepan)
        a.lapisan = [Lapisan(jenis: .streamelements, nama: "SE", isi: "https://streamelements.com/overlay/1/rahasia-overlay")]
        g.adegan = [a]
        g.tujuanLayar = [t]
        let mentah = ["tujuan", "adegan", "tujuanLayar"].map { String(decoding: p.data(forKey: $0) ?? Data(), as: UTF8.self) }.joined()
        XCTAssertTrue(mentah.contains("Adit"))
        for r in ["kunci-rahasia", "token-akses", "token-segar", "rahasia-overlay"] { XCTAssertFalse(mentah.contains(r), r) }
        let lagi = Gudang(pref: p, rahasia: BrankasHp())
        XCTAssertEqual(lagi.tujuan, [t])
        XCTAssertEqual(lagi.adegan, [a])
        XCTAssertEqual(lagi.tujuanLayar, [t])
        XCTAssertNotNil(FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: Gudang.grup), "Tempat bersama harus tersedia")
    }

    func testLapisanTidakGepeng() {
        let tegak = Setelan()
        var mendatar = tegak
        mendatar.bentuk = .mendatar
        let l = Lapisan(jenis: .gambar, nama: "g", x: 0.3, y: 0.3, lebar: 0.4, tinggi: 0.4)
        let h = l.sesuaikan(dari: tegak, ke: mendatar)
        func bentuk(_ l: Lapisan, _ s: Setelan) -> CGFloat { l.lebar * CGFloat(s.lebar) / (l.tinggi * CGFloat(s.tinggi)) }
        XCTAssertEqual(bentuk(l, tegak), bentuk(h, mendatar), accuracy: 0.001)
        XCTAssertTrue(h.x >= 0 && h.x + h.lebar <= 1.0001 && h.y >= 0 && h.y + h.tinggi <= 1.0001)
        XCTAssertEqual(l.sesuaikan(dari: tegak, ke: tegak), l)
    }

    func testKualitasMengikutiInternet() {
        var p = PengaturBitrate(maksimum: 1_000_000)
        XCTAssertEqual(p.tiapDetik(menumpuk: true), 750_000)
        XCTAssertNil(p.tiapDetik(menumpuk: true))
        for _ in 0..<40 { _ = p.tiapDetik(menumpuk: true) }
        XCTAssertEqual(p.target, 400_000)
        for _ in 0..<200 { _ = p.tiapDetik(menumpuk: false) }
        XCTAssertEqual(p.target, 1_000_000)
    }

    func testBahasaRtmp() {
        let d = Amf.tulis([.teks("onStatus"), .angka(5), .kosong, .benar(true)]) + Amf.pasangan([("code", .teks("NetStream.Publish.Start")), ("n", .angka(1.5))])
        let h = Amf.baca([UInt8](d))
        XCTAssertEqual(h.count, 5)
        XCTAssertEqual(h[0].teks, "onStatus")
        XCTAssertEqual(h[4]["code"]?.teks, "NetStream.Publish.Start")
        XCTAssertEqual(h[4]["n"]?.angka, 1.5)
        // Jawaban yang terpotong tidak boleh membuat aplikasi mati.
        for n in 0..<d.count { _ = Amf.baca([UInt8](d.prefix(n))) }
    }

    func testAngkaDanWaktu() {
        XCTAssertEqual(angka(7.884, 1), "7,9")
        XCTAssertEqual([0, 950, 1000, 1240, 15_000, 999_900, 1_000_000, 3_420_000].map(angkaSingkat),
                       ["0", "950", "1 rb", "1,2 rb", "15 rb", "999,9 rb", "1 jt", "3,4 jt"])
        XCTAssertEqual(lamaWaktu(754), "12:34")
        XCTAssertEqual(lamaWaktu(3725), "1:02:05")
    }

    func testGeserDanUkuranLapisan() {
        XCTAssertEqual(KanvasSentuh.lekat(0.01, 0.4), 0)
        XCTAssertEqual(KanvasSentuh.lekat(0.295, 0.4), 0.3, accuracy: 0.0001)
        XCTAssertEqual(KanvasSentuh.lekat(5, 0.4), 0.92)
        let l = Lapisan(jenis: .teks, nama: "t", x: 0.1, y: 0.1, lebar: 0.8, tinggi: 0.1)
        XCTAssertEqual(l.diskala(10).lebar, 1, accuracy: 0.0001)
        XCTAssertEqual(l.diskala(0.01).tinggi, 0.06, accuracy: 0.0001)
        XCTAssertEqual(l.diskalaDariSudut(0.9).x, 0.1)
    }
}
