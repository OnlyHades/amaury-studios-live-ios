@testable import AmauryStudiosLive
import Network
import XCTest

/// Server komentar tiruan yang terus tersambung, seperti EventSub milik Twitch.
final class ServerSoket {
    private let pintu: NWListener
    private let antrean = DispatchQueue(label: "server-soket")
    private var daftar: [NWConnection] = []
    private(set) var alamat = ""
    var batasDiam = 100

    init() {
        let p = NWParameters.tcp
        p.defaultProtocolStack.applicationProtocols.insert(NWProtocolWebSocket.Options(), at: 0)
        pintu = try! NWListener(using: p, on: .any)
        let siap = DispatchSemaphore(value: 0)
        pintu.stateUpdateHandler = { if case .ready = $0 { siap.signal() } }
        pintu.newConnectionHandler = { [weak self] c in
            guard let self else { return }
            self.daftar.append(c)
            let nomor = self.daftar.count
            c.stateUpdateHandler = { [weak self] s in
                guard let self, case .ready = s else { return }
                self.tulis(c, "session_welcome", ["session": ["id": "sesi-\(nomor)", "keepalive_timeout_seconds": self.batasDiam] as Kamus])
            }
            c.start(queue: self.antrean)
        }
        pintu.start(queue: antrean)
        _ = siap.wait(timeout: .now() + 5)
        alamat = "ws://localhost:\(pintu.port?.rawValue ?? 0)/ws"
    }

    private func tulis(_ c: NWConnection, _ jenis: String, _ isi: Kamus) {
        let d = try! JSONSerialization.data(withJSONObject: ["metadata": ["message_type": jenis], "payload": isi] as Kamus)
        let k = NWConnection.ContentContext(identifier: "teks", metadata: [NWProtocolWebSocket.Metadata(opcode: .text)])
        c.send(content: d, contentContext: k, isComplete: true, completion: .contentProcessed { _ in })
    }

    func kirim(_ jenis: String, _ isi: Kamus = [:]) { antrean.sync { if let c = daftar.last { tulis(c, jenis, isi) } } }

    func komentar(_ nomor: String, _ nama: String, _ isi: String, bit: Int = 0) {
        var e: Kamus = ["message_id": nomor, "chatter_user_name": nama, "message": ["text": isi]]
        if bit > 0 { e["cheer"] = ["bits": bit] }
        kirim("notification", ["event": e])
    }

    func putus() { antrean.sync { daftar.last?.forceCancel() } }

    func tutup() {
        antrean.sync { daftar.forEach { $0.forceCancel() } }
        pintu.cancel()
    }
}

/// YouTube tiruan, hanya untuk penonton dan komentar.
final class YoutubeRamai {
    let server = ServerWeb()
    var penonton: Int? = 128
    var obrolan: String? = "obrolan-1"
    var komentar: [Kamus] = []
    var nomor = 1
    var tolak = ""
    var mati = false

    lazy var layanan = LayananYoutube(idKlien: "1.apps", pintu: server.alamat + "/g", api: server.alamat + "/yt")

    var ditanya: Int { server.masuk.filter { $0.jalur == "/yt/liveChat/messages" }.count }

    init() {
        server.jawab = { [unowned self] p in
            func salah(_ kode: Int, _ sebab: String) -> (Int, Any) { (kode, ["error": ["errors": [["reason": sebab]]]]) }
            if self.mati { return jawaban(503) }
            if p.jalur == "/g/token" {
                self.nomor += 1
                return jawaban(200, ["access_token": "google-\(self.nomor)"])
            }
            if p.token != "google-\(self.nomor)" { return salah(401, "authError") }
            switch p.jalur {
            case "/yt/videos":
                var r = Kamus()
                if let n = self.penonton { r["concurrentViewers"] = "\(n)" }
                if let o = self.obrolan { r["activeLiveChatId"] = o }
                return jawaban(200, ["items": [["id": p.isian["id"] ?? "", "liveStreamingDetails": r] as Kamus]])
            case "/yt/liveChat/messages":
                if !self.tolak.isEmpty { return salah(403, self.tolak) }
                guard p.isian["liveChatId"] == self.obrolan else { return salah(404, "liveChatNotFound") }
                let semua = self.komentar
                return jawaban(200, ["nextPageToken": "\(semua.count)", "pollingIntervalMillis": 1000,
                                     "items": Array(semua.dropFirst(Int(p.isian["pageToken"] ?? "0") ?? 0))])
            default: return jawaban(200)
            }
        }
    }

    func tulis(_ nomor: String, _ nama: String, _ isi: String, dukungan: String? = nil) {
        let s: Kamus = dukungan == nil ? ["displayMessage": isi]
            : ["displayMessage": "\(dukungan!) from \(nama)", "superChatDetails": ["amountDisplayString": dukungan!, "userComment": isi]]
        komentar.append(["id": nomor, "authorDetails": ["displayName": nama], "snippet": s])
    }
}

/// Penonton dan komentar, dibaca dari server tiruan yang mengikuti dokumen resmi tiap platform. Satu detik dipercepat menjadi 50 milidetik.
@MainActor
final class PenontonTest: XCTestCase {
    private var gudang: Gudang!
    private var p: PengelolaAkun!
    private var pantau: Pemantau!
    private var server: ServerWeb!

    override func setUp() async throws {
        gudang = gudangUji()
        pantau = Pemantau(jedaUlang: 0.1)
        server = ServerWeb()
    }

    override func tearDown() async throws {
        pantau.berhenti()
        server.tutup()
    }

    private func mulai(_ l: Layanan..., akses: String) {
        l.forEach { $0.detik = 0.05 }
        p = PengelolaAkun(gudang: gudang, layanan: l)
        gudang.tujuan = l.map {
            Tujuan(id: $0.jenis.rawValue, jenis: $0.jenis, nama: $0.jenis.label, server: "", kunci: "",
                   akun: Akun(nama: "adit", id: "77", akses: akses, segar: "segar-0"), idSiaran: "siaran-1")
        }
        gudang.tujuan.forEach { pantau.tersiar($0, p) }
    }

    private var r: Ramai { pantau.ramai }
    private var komentar: [String] { r.komentar.map { "\($0.nama): \($0.isi)" } }
    private func catatan(_ j: JenisTujuan) -> String { r.tujuan[j.rawValue]?.catatan ?? "" }

    private func sampai(_ apa: String, _ baris: UInt = #line, _ syarat: () -> Bool) {
        XCTAssertTrue(tunggu(10, syarat), "\(apa). Sekarang: \(r)", line: baris)
    }

    func testYoutubePenontonKomentarDanDukungan() {
        let s = YoutubeRamai()
        defer { s.server.tutup() }
        s.tulis("a", "Rina", "Halo kak")
        mulai(s.layanan, akses: "google-1")
        sampai("Penonton dan komentar pertama") { r.total == 128 && komentar == ["Rina: Halo kak"] }
        s.tulis("b", "Budi", "Semangat", dukungan: "Rp20.000")
        s.penonton = 131
        sampai("Komentar baru saja yang ditambahkan") { r.komentar.count == 2 && r.total == 131 }
        XCTAssertEqual(r.komentar.last?.hadiah, "Rp20.000")
        XCTAssertEqual(r.komentar.last?.isi, "Semangat")
        // Izin Google habis di tengah siaran.
        s.nomor = 5
        s.tulis("c", "Sari", "Masih jalan")
        sampai("Lanjut dengan izin baru") { komentar.last == "Sari: Masih jalan" }
        XCTAssertEqual(r.komentar.count, 3)
        XCTAssertEqual(gudang.tujuan[0].akun?.akses, "google-6")
        // Server bermasalah: angka lama tidak dibiarkan seolah-olah masih benar.
        s.mati = true
        sampai("Angka lama dihapus") { r.total == nil && catatan(.youtube).contains("Dicoba lagi") }
        s.mati = false
        sampai("Pulih sendiri") { r.total == 131 && catatan(.youtube).isEmpty }
        pantau.berhenti()
        XCTAssertNil(r.total)
        XCTAssertEqual(r.komentar.count, 3, "Komentar terakhir masih bisa dibaca")
        let banyak = s.server.masuk.count
        tunggu(1.5)
        XCTAssertLessThanOrEqual(s.server.masuk.count, banyak + 1, "Berhenti bertanya setelah siaran selesai")
        XCTAssertNil(r.total)
        pantau.mulai()
        XCTAssertTrue(r.komentar.isEmpty)
    }

    func testYoutubeMenghematJatah() {
        let s = YoutubeRamai()
        defer { s.server.tutup() }
        s.obrolan = nil
        mulai(s.layanan, akses: "google-1")
        sampai("Alasan komentar kosong") { r.total == 128 && catatan(.youtube).contains("belum membuka komentar") }
        s.obrolan = "obrolan-2"
        s.tulis("a", "Rina", "Halo")
        sampai("Komentar dibuka belakangan") { r.komentar.count == 1 && catatan(.youtube).isEmpty }
        func ditanya(_ detik: TimeInterval) -> Int {
            let awal = s.ditanya
            tunggu(detik)
            return s.ditanya - awal
        }
        _ = ditanya(3)
        // Obrolan sepi: paling cepat sekali tiap 20 detik, yaitu 1 detik uji.
        let sepi = ditanya(4)
        XCTAssertTrue((1...5).contains(sepi), "Sepi: \(sepi)")
        pantau.dilihat = false
        _ = ditanya(1.5)
        let ditinggal = ditanya(4.5)
        XCTAssertTrue((1...4).contains(ditinggal), "Ditinggal: \(ditinggal)")
        s.tolak = "quotaExceeded"
        sampai("Jatah habis dijelaskan") { catatan(.youtube).contains("siarannya tetap jalan") }
        let banyak = s.server.masuk.count
        tunggu(1.5)
        XCTAssertEqual(s.server.masuk.count, banyak, "Tidak bertanya terus setelah jatah habis")
    }

    private func twitch(_ s: ServerSoket) -> LayananTwitch {
        LayananTwitch(idKlien: "klien", pintu: server.alamat + "/oauth2", api: server.alamat + "/helix", obrolan: s.alamat)
    }

    func testTwitchKomentarLangsung() {
        let s = ServerSoket()
        defer { s.tutup() }
        var penonton: Int?, nomor = 0, boleh = true, dicabut = false, langganan: [String] = []
        server.jawab = { p in
            if p.jalur == "/oauth2/token" {
                guard !dicabut, p.formulir["refresh_token"] == "segar-\(nomor)" else { return jawaban(400) }
                nomor += 1
                return jawaban(200, ["access_token": "akses-\(nomor)", "refresh_token": "segar-\(nomor)"])
            }
            guard !dicabut, p.token == "akses-\(nomor)", p.kepala["client-id"] == "klien" else { return jawaban(401) }
            if p.jalur == "/helix/streams" {
                XCTAssertEqual(p.isian["user_id"], "77")
                return jawaban(200, ["data": penonton.map { [["viewer_count": $0]] } ?? []])
            }
            guard p.jalur == "/helix/eventsub/subscriptions", p.json["type"].teks == "channel.chat.message",
                  p.json["condition"]["user_id"].teks == "77", p.json["transport"]["method"].teks == "websocket" else { return jawaban(404) }
            if !boleh { return jawaban(403) }
            langganan.append(p.json["transport"]["session_id"].teks)
            return jawaban(202, ["data": [Kamus]()])
        }
        mulai(twitch(s), akses: "akses-0")
        sampai("Berlangganan") { langganan == ["sesi-1"] }
        XCTAssertNil(r.total, "Belum masuk daftar Twitch")
        penonton = 42
        s.komentar("1", "Budi", "Gas")
        s.komentar("2", "Rina", "Cheer100 mantap", bit: 100)
        sampai("Komentar langsung") { komentar == ["Budi: Gas", "Rina: Cheer100 mantap"] && r.total == 42 }
        XCTAssertEqual(r.komentar.last?.hadiah, "100 Bits")
        s.kirim("session_reconnect")
        sampai("Pindah sambungan") { langganan.count == 2 }
        // Sambungan putus dan token habis bersamaan. Penonton dan komentar sama-sama butuh token baru.
        nomor = 1
        gudang.ubahTujuan("twitch") { $0.akun?.segar = "segar-1" }
        s.putus()
        sampai("Tersambung lagi") { langganan.count == 3 }
        s.komentar("2", "Rina", "Cheer100 mantap", bit: 100)
        s.komentar("3", "Sari", "Balik lagi")
        penonton = 43
        sampai("Tidak ada komentar ganda") { komentar.last == "Sari: Balik lagi" && r.total == 43 }
        XCTAssertEqual(r.komentar.count, 3)
        XCTAssertEqual(server.masuk.filter { $0.formulir["grant_type"] == "refresh_token" }.count, 1, "Token penyegar hanya dipakai sekali")
        XCTAssertEqual(gudang.tujuan[0].akun?.segar, "segar-2")
        // Login lama belum punya izin komentar: jumlah penonton tetap jalan.
        boleh = false
        s.putus()
        sampai("Alasan") { catatan(.twitch).contains("masuk lagi") }
        penonton = 9
        sampai("Penonton terus diperbarui") { r.total == 9 }
        dicabut = true
        sampai("Izin dicabut") { catatan(.twitch).contains("sudah habis") && r.total == nil }
        XCTAssertEqual(gudang.tujuan[0].akun?.habis, true)
    }

    func testTwitchDiamTerlaluLamaDisambungUlang() {
        let s = ServerSoket()
        defer { s.tutup() }
        s.batasDiam = 10
        var langganan = 0
        server.jawab = { p in
            if p.jalur.hasSuffix("subscriptions") { langganan += 1 }
            return jawaban(200, ["data": [Kamus]()])
        }
        mulai(twitch(s), akses: "akses-0")
        sampai("Disambung ulang sendiri") { langganan >= 2 }
    }

    func testFacebookUrutanKomentar() {
        var penonton: Int?, tolak: Int?, isi: [Kamus] = []
        func tulis(_ nomor: String, _ nama: String?, _ teks: String) {
            var k: Kamus = ["id": nomor, "message": teks]
            if let nama { k["from"] = ["name": nama] }
            isi.insert(k, at: 0)
        }
        server.jawab = { p in
            if p.jalur == "/fb/siaran-1" { return jawaban(200, penonton.map { ["live_views": $0] } ?? [:]) }
            guard p.jalur == "/fb/siaran-1/comments", p.isian["order"] == "reverse_chronological" else { return jawaban(404) }
            if let tolak { return jawaban(400, ["error": ["code": tolak]]) }
            return jawaban(200, ["data": isi])
        }
        tulis("1", "Rina", "Pertama")
        tulis("2", nil, "Kedua")
        mulai(LayananFacebook(idAplikasi: "1", tokenKlien: "k", api: server.alamat + "/fb"), akses: "fb")
        sampai("Urut dari yang lama") { komentar == ["Rina: Pertama", "Penonton: Kedua"] }
        XCTAssertNil(r.total, "Facebook tidak memberi angka")
        penonton = 12
        tulis("3", "Budi", "Ketiga")
        sampai("Angka muncul") { r.total == 12 && komentar.last == "Budi: Ketiga" }
        tolak = 4
        tunggu(1)
        tolak = nil
        tulis("4", "Sari", "Setelah dibatasi")
        sampai("Lanjut setelah dibatasi") { komentar.last == "Sari: Setelah dibatasi" }
        XCTAssertEqual(r.komentar.count, 4)
        tolak = 200
        sampai("Izin kurang dijelaskan") { catatan(.facebook).contains("belum memberi izin membaca komentar") }
    }

    func testBeberapaTujuanDijumlahkan() {
        let yt = YoutubeRamai()
        defer { yt.server.tutup() }
        server.jawab = { _ in jawaban(200, ["data": [["slug": "adit", "stream": ["is_live": true, "viewer_count": 20] as Kamus] as Kamus]]) }
        let kick = LayananKick(idKlien: "k", rahasia: "r", pintu: server.alamat, api: server.alamat)
        mulai(yt.layanan, kick, akses: "google-1")
        sampai("Semua terbaca") { r.total == 148 }
        pantau.lepas("youtube")
        XCTAssertEqual(r.total, 20)
        yt.tulis("z", "Rina", "Tidak terbaca")
        tunggu(1)
        XCTAssertTrue(r.komentar.isEmpty)
        XCTAssertEqual(r.total, 20)
        // YouTube membuat siaran baru: dipantau dari awal.
        var baru = gudang.tujuan[0]
        baru.idSiaran = "siaran-2"
        pantau.tersiar(baru, p)
        sampai("Siaran baru dipantau") { r.total == 148 && r.komentar.count == 1 }
        // Siaran yang sama tersambung lagi: angkanya tidak dihapus dulu.
        pantau.tersiar(baru, p)
        XCTAssertEqual(r.total, 148)
        // Tujuan dengan stream key tidak bisa dibaca, dan tidak menampilkan angka palsu.
        pantau.tersiar(Tujuan(id: "x", jenis: .tiktok, nama: "TikTok", server: "rtmp://a/b", kunci: "k"), p)
        XCTAssertNil(r.tujuan["x"])
    }
}
