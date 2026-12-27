@testable import AmauryStudiosLive
import XCTest

typealias Kamus = [String: Any]

func jawaban(_ kode: Int, _ isi: Kamus = [:]) -> (Int, Any) { (kode, isi) }

/// Layar tiruan: "pengguna" langsung menyetujui.
@MainActor
final class LayarTiruan: LayarLogin {
    var dibuka: URL?
    var kodeTampil = ""
    var saatBuka: (URL) -> Void = { _ in }
    /// Jawaban halaman login Google, sebagai isi alamat kembali.
    var pulang: ([String: String]) -> [String: String] = { ["code": "kode-google", "state": $0["state"] ?? ""] }

    func buka(_ alamat: URL) {
        dibuka = alamat
        saatBuka(alamat)
    }

    func kode(_ kode: String, _ alamat: URL) { kodeTampil = kode }

    func mintaIzin(_ alamat: URL, skema: String) async throws -> URL {
        dibuka = alamat
        let isi = Jaringan.urai(URLComponents(url: alamat, resolvingAgainstBaseURL: false)!.percentEncodedQuery!)
        XCTAssertEqual(isi["redirect_uri"], "\(skema):/oauth2redirect")
        return URL(string: "\(skema):/oauth2redirect?" + Jaringan.susun(pulang(isi)))!
    }
}

/// Login dan pengambilan alamat siaran, diuji ke server tiruan yang mengikuti dokumen resmi tiap platform.
@MainActor
final class LoginTest: XCTestCase {
    private var gudang: Gudang!
    private var server: ServerWeb!
    private let layar = LayarTiruan()

    override func setUp() async throws {
        gudang = gudangUji()
        server = ServerWeb()
    }

    override func tearDown() async throws { server.tutup() }

    private func masuk(_ l: Layanan) async throws -> PengelolaAkun {
        let a = try await l.masuk(layar)
        gudang.tujuan = [Tujuan(id: "t", jenis: l.jenis, nama: l.jenis.label, server: l.jenis.serverBawaan, kunci: "", akun: a)]
        return PengelolaAkun(gudang: gudang, layanan: [l])
    }

    private func gagal(_ jalan: () async throws -> Void) async -> GagalAkun {
        do {
            try await jalan()
            XCTFail("Seharusnya gagal")
        } catch let e as GagalAkun {
            return e
        } catch {
            XCTFail("\(error)")
        }
        return GagalAkun("")
    }

    func testTwitchMasukLaluTokenDiperbarui() async throws {
        var menunggu = 3, nomor = 0, dicabut = false, bolehSiaran = true, habis = false
        func token() -> Kamus { ["access_token": "akses-\(nomor)", "refresh_token": "segar-\(nomor)", "expires_in": 14000] }
        server.jawab = { p in
            let f = p.formulir
            switch p.jalur {
            case "/oauth2/device":
                guard f["client_id"] == "klien", f["scopes"] == "channel:read:stream_key user:read:chat" else { return jawaban(400) }
                return jawaban(200, ["device_code": "perangkat", "user_code": "ABCDEFGH", "interval": 1, "expires_in": 20,
                              "verification_uri": "https://www.twitch.tv/activate?public=true&device-code=ABCDEFGH"] as Kamus)
            case "/oauth2/token" where f["grant_type"] == "refresh_token":
                guard !dicabut, f["refresh_token"] == "segar-\(nomor)" else { return jawaban(400, ["message": "Invalid refresh token"]) }
                nomor += 1
                habis = false
                return jawaban(200, token())
            case "/oauth2/token":
                menunggu -= 1
                // Pertanyaan pertama dijawab "server bermasalah", dan login tetap harus berlanjut.
                if menunggu == 2 { return jawaban(503) }
                return menunggu > 0 ? jawaban(400, ["message": "authorization_pending"]) : jawaban(200, token())
            case "/oauth2/revoke": return jawaban(200)
            default:
                guard p.token == "akses-\(nomor)", !dicabut, !habis, p.kepala["client-id"] == "klien" else { return jawaban(401) }
                if p.jalur == "/helix/users" { return jawaban(200, ["data": [["id": "77", "login": "adit", "display_name": "Adit"]]]) }
                guard p.jalur == "/helix/streams/key", p.isian["broadcaster_id"] == "77" else { return jawaban(404) }
                return bolehSiaran ? jawaban(200, ["data": [["stream_key": "live_123"]]]) : jawaban(403)
            }
        }
        let l = LayananTwitch(idKlien: "klien", pintu: server.alamat + "/oauth2", api: server.alamat + "/helix")
        let p = try await masuk(l)
        XCTAssertEqual(gudang.tujuan[0].akun?.nama, "Adit")
        XCTAssertEqual(layar.kodeTampil, "ABCDEFGH")
        XCTAssertEqual(layar.dibuka?.host, "www.twitch.tv")
        var t = try await p.siapkan("t")
        XCTAssertEqual(t.kunci, "live_123")
        XCTAssertNil(t.kesalahan)
        // Token habis dua kali. Token penyegar hanya berlaku sekali, jadi yang baru harus ikut tersimpan.
        for n in 1...2 {
            habis = true
            t = try await p.siapkan("t")
            XCTAssertEqual(gudang.tujuan[0].akun?.segar, "segar-\(n)")
        }
        // Dua permintaan bersamaan tidak boleh memakai token penyegar yang sama.
        habis = true
        async let a = p.siapkan("t")
        async let b = p.siapkan("t")
        let dua = try await [a, b]
        XCTAssertEqual(dua.map(\.kunci), ["live_123", "live_123"])
        bolehSiaran = false
        var e = await gagal { _ = try await p.siapkan("t") }
        XCTAssertTrue(e.pesan.contains("belum boleh siaran"))
        dicabut = true
        e = await gagal { _ = try await p.siapkan("t") }
        XCTAssertEqual(e.jenis, .perluMasukLagi)
        XCTAssertEqual(gudang.tujuan[0].belumSiap, "Izin sudah habis. Masuk lagi dulu.")
        await p.keluar("t")?.value
        XCTAssertNil(gudang.tujuan[0].akun)
        XCTAssertEqual(server.masuk.last?.jalur, "/oauth2/revoke")
        for r in server.masuk { XCTAssertFalse(r.isian.values.contains { $0.contains("akses-") || $0.contains("segar-") }, r.tulisan) }
    }

    func testYoutubeMembuatMelanjutkanDanMenutupSiaran() async throws {
        var tantangan = "", nomor = 1, dibuat = 0
        var status: [String: String] = [:], terhubung: [String: String] = [:]
        var kiriman: Isi?, jalurVideo: [Kamus] = [], tolak: (String, String)?, izinDicentang = true
        func salah(_ kode: Int, _ sebab: String) -> (Int, Any) { (kode, ["error": ["code": kode, "errors": [["reason": sebab]]] as Kamus]) }
        layar.pulang = { q in
            XCTAssertEqual(q["code_challenge_method"], "S256")
            XCTAssertEqual(q["scope"], "https://www.googleapis.com/auth/youtube")
            tantangan = q["code_challenge"] ?? ""
            return ["code": "kode-google", "state": q["state"] ?? ""]
        }
        server.jawab = { p in
            let f = p.formulir, id = p.isian["id"] ?? ""
            let jalur = p.jalur.replacingOccurrences(of: "/yt/", with: "")
            if p.jalur == "/g/token" {
                guard f["client_id"] == "123-abc.apps.googleusercontent.com", f["client_secret"] == nil else { return jawaban(401, ["error": "invalid_client"]) }
                if f["grant_type"] == "refresh_token" {
                    guard f["refresh_token"] == "segar" else { return jawaban(400, ["error": "invalid_grant"]) }
                    nomor += 1
                    return jawaban(200, ["access_token": "google-\(nomor)", "expires_in": 3599])
                }
                guard f["code"] == "kode-google", Pengaman.sidik(f["code_verifier"] ?? "") == tantangan,
                      f["redirect_uri"] == "com.googleusercontent.apps.123-abc:/oauth2redirect" else { return jawaban(400, ["error": "invalid_grant"]) }
                return jawaban(200, ["access_token": "google-\(nomor)", "refresh_token": "segar",
                              "scope": izinDicentang ? "openid https://www.googleapis.com/auth/youtube" : "openid"])
            }
            if p.jalur == "/g/revoke" { return jawaban(200) }
            if p.token != "google-\(nomor)" { return salah(401, "authError") }
            if let t = tolak, t.0 == "\(p.cara) \(jalur)" { return salah(403, t.1) }
            switch "\(p.cara) \(jalur)" {
            case "GET channels": return jawaban(200, ["items": [["id": "UC1", "snippet": ["title": "Kanal Adit"]] as Kamus]])
            case "POST liveBroadcasts":
                guard let mulai = ISO8601DateFormatter().date(from: p.json["snippet"]["scheduledStartTime"].teks), mulai > Date() else {
                    return salah(400, "invalidScheduledStartTime")
                }
                kiriman = p.json
                dibuat += 1
                status["siaran-\(dibuat)"] = "created"
                return jawaban(200, ["id": "siaran-\(dibuat)"])
            case "GET liveBroadcasts": return jawaban(200, ["items": status[id].map { [["id": id, "status": ["lifeCycleStatus": $0]] as Kamus] } ?? [Kamus]()])
            case "DELETE liveBroadcasts": return status.removeValue(forKey: id) != nil ? jawaban(204) : salah(404, "liveBroadcastNotFound")
            case "POST liveBroadcasts/bind":
                terhubung[id] = p.isian["streamId"]
                status[id] = "ready"
                return jawaban(200, ["id": id])
            case "POST liveBroadcasts/transition":
                guard status[id] == "live" else { return salah(403, "invalidTransition") }
                status[id] = "complete"
                return jawaban(200, ["id": id])
            case "GET liveStreams": return jawaban(200, ["items": jalurVideo])
            case "POST liveStreams":
                guard p.json["cdn"]["resolution"].teks == "variable" else { return salah(400, "invalidResolution") }
                let j: Kamus = ["id": "jalur-1", "snippet": ["title": p.json["snippet"]["title"].teks], "cdn": ["ingestionInfo": [
                    "streamName": "yt-key", "ingestionAddress": "rtmp://a.rtmp.youtube.com/live2", "rtmpsIngestionAddress": "rtmps://a.rtmps.youtube.com/live2"
                ]]]
                jalurVideo.append(j)
                return jawaban(200, j)
            default: return jawaban(404)
            }
        }
        let l = LayananYoutube(idKlien: "123-abc.apps.googleusercontent.com", pintu: server.alamat + "/g", api: server.alamat + "/yt")
        izinDicentang = false
        var e = await gagal { _ = try await self.masuk(l) }
        XCTAssertTrue(e.pesan.contains("centang izin YouTube"))
        izinDicentang = true
        let p = try await masuk(l)
        XCTAssertEqual(gudang.tujuan[0].akun?.nama, "Kanal Adit")
        gudang.ubahTujuan("t") { $0.privasi = .tautan }
        gudang.judul = "Mabar \"seru\" & santai"
        var t = try await p.siapkan("t")
        XCTAssertNil(t.kesalahan)
        XCTAssertEqual([t.server, t.kunci, t.idSiaran], ["rtmps://a.rtmps.youtube.com/live2", "yt-key", "siaran-1"])
        XCTAssertEqual(kiriman?["snippet"]["title"].teks, "Mabar \"seru\" & santai")
        XCTAssertEqual(kiriman?["status"]["privacyStatus"].teks, "unlisted")
        XCTAssertEqual(kiriman?["contentDetails"]["enableAutoStart"].angka, 1)

        // Aplikasi tertutup di tengah siaran, lalu dibuka lagi: siaran yang sama dilanjutkan, walaupun tokennya habis.
        status["siaran-1"] = "live"
        nomor += 1
        t = try await p.siapkan("t")
        XCTAssertEqual(t.idSiaran, "siaran-1")
        XCTAssertEqual(gudang.tujuan[0].akun?.segar, "segar")
        await p.akhiri("t", batal: false)?.value
        XCTAssertEqual(status["siaran-1"], "complete")
        XCTAssertEqual(gudang.tujuan[0].idSiaran, "")

        // Siaran berikutnya baru, tetapi jalur videonya tetap satu.
        t = try await p.siapkan("t")
        XCTAssertEqual(t.idSiaran, "siaran-2")
        XCTAssertEqual(jalurVideo.count, 1)
        XCTAssertEqual(terhubung["siaran-2"], "jalur-1")
        // Dihentikan sebelum videonya sempat masuk: tidak ada sisa di channel.
        await p.akhiri("t", batal: false)?.value
        XCTAssertEqual(Array(status.keys), ["siaran-1"])

        // Gagal di tengah jalan juga tidak meninggalkan siaran kosong.
        tolak = ("POST liveBroadcasts/bind", "backendError")
        e = await gagal { _ = try await p.siapkan("t") }
        XCTAssertTrue(e.pesan.contains("backendError"))
        XCTAssertEqual(Array(status.keys), ["siaran-1"])
        tolak = ("POST liveBroadcasts", "liveStreamingNotEnabled")
        e = await gagal { _ = try await p.siapkan("t") }
        XCTAssertTrue(e.pesan.contains("belum bisa siaran langsung"))
        tolak = nil
        gudang.ubahTujuan("t") { $0.akun?.segar = "sudah-dicabut"; $0.akun?.akses = "lama" }
        e = await gagal { _ = try await p.siapkan("t") }
        XCTAssertEqual(e.jenis, .perluMasukLagi)
        XCTAssertEqual(gudang.tujuan[0].akun?.habis, true)
    }

    func testFacebookMasukMembuatDanMenutupSiaran() async throws {
        var menunggu = 3, tolak: Kamus?, status: [String: String] = [:]
        server.jawab = { p in
            let jalur = p.jalur.replacingOccurrences(of: "/fb/", with: ""), f = p.formulir
            if jalur == "device/login" {
                guard f["access_token"] == "111|klien", f["scope"] == "public_profile,publish_video" else { return jawaban(400) }
                return jawaban(200, ["code": "panjang", "user_code": "A1NWZ9", "expires_in": 20, "interval": 1] as Kamus)
            }
            if jalur == "device/login_status" {
                menunggu -= 1
                if menunggu > 0 { return jawaban(400, ["error": ["code": 31, "error_subcode": menunggu == 2 ? 1_349_174 : 1_349_172]]) }
                return jawaban(200, ["access_token": "akses-fb"])
            }
            guard p.token == "akses-fb" else { return jawaban(400, ["error": ["code": 190]]) }
            if jalur == "me" { return jawaban(200, ["id": "9", "name": "Adit Nugraha"]) }
            if jalur == "me/live_videos" {
                if let tolak { return jawaban(400, ["error": tolak]) }
                status["video1"] = f["status"] == "LIVE_NOW" ? "UNPUBLISHED" : "?"
                return jawaban(200, ["id": "video1", "secure_stream_url": "rtmps://live-api-s.facebook.com:443/rtmp/FB-1-0-Ab?s_bl=1&s_sw=0"])
            }
            guard let s = status[jalur] else { return jawaban(404) }
            if p.cara == "GET" { return jawaban(200, ["id": jalur, "status": s]) }
            status[jalur] = p.cara == "DELETE" ? nil : f["end_live_video"] == "true" ? "VOD" : "?"
            return jawaban(200, ["success": true])
        }
        let p = try await masuk(LayananFacebook(idAplikasi: "111", tokenKlien: "klien", api: server.alamat + "/fb"))
        XCTAssertEqual(gudang.tujuan[0].akun?.nama, "Adit Nugraha")
        XCTAssertEqual(layar.dibuka?.absoluteString, "https://www.facebook.com/device?user_code=A1NWZ9")
        let t = try await p.siapkan("t")
        XCTAssertNil(t.kesalahan)
        XCTAssertEqual([t.server, t.kunci], ["rtmps://live-api-s.facebook.com:443/rtmp", "FB-1-0-Ab?s_bl=1&s_sw=0"])
        status["video1"] = "LIVE"
        await p.akhiri("t", batal: false)?.value
        XCTAssertEqual(status["video1"], "VOD")
        tolak = ["code": 200, "error_subcode": 1_363_144]
        let e = await gagal { _ = try await p.siapkan("t") }
        XCTAssertTrue(e.pesan.contains("pengikutnya belum 100"))
        XCTAssertNil(LayananFacebook.pisahAlamat(""))
        XCTAssertNil(LayananFacebook.pisahAlamat("rtmps://a/rtmp/"))
    }

    func testKickMasukLewatAlamatLocalhost() async throws {
        var tantangan = "", nomor = 0
        server.jawab = { p in
            let f = p.formulir
            func token() -> Kamus { ["access_token": "kick-\(nomor)", "refresh_token": "kick-segar-\(nomor)"] }
            switch p.jalur {
            case "/oauth/token":
                guard f["client_id"] == "klien", f["client_secret"] == "rahasia" else { return jawaban(401) }
                if f["grant_type"] == "refresh_token" {
                    guard f["refresh_token"] == "kick-segar-\(nomor)" else { return jawaban(400) }
                    nomor += 1
                    return jawaban(200, token())
                }
                guard f["code"] == "kode-sah", Pengaman.sidik(f["code_verifier"] ?? "") == tantangan,
                      f["redirect_uri"] == "http://localhost:18091/kick" else { return jawaban(400) }
                return jawaban(200, token())
            case "/oauth/revoke": return jawaban(200)
            default:
                guard p.token == "kick-\(nomor)" else { return jawaban(401) }
                return jawaban(200, ["data": [["broadcaster_user_id": 5, "slug": "adit",
                                        "stream": ["url": "rtmps://fa723.global-contribute.live-video.net", "key": "sk_kick"]] as Kamus]])
            }
        }
        var balasan: [Int] = []
        layar.saatBuka = { u in
            let q = Jaringan.urai(URLComponents(url: u, resolvingAgainstBaseURL: false)!.percentEncodedQuery!)
            XCTAssertEqual(q["scope"], "user:read channel:read streamkey:read")
            tantangan = q["code_challenge"]!
            Task { @MainActor in
                // Ikon halaman dan kode kiriman pihak lain harus diabaikan.
                for a in ["favicon.ico", "kick?code=kode-palsu&state=salah", "kick?code=kode-sah&state=" + q["state"]!] {
                    let r = try? await URLSession.shared.data(from: URL(string: "http://localhost:18091/" + a)!).1
                    balasan.append((r as? HTTPURLResponse)?.statusCode ?? 0)
                }
            }
        }
        let p = try await masuk(LayananKick(idKlien: "klien", rahasia: "rahasia", pintu: server.alamat + "/oauth", api: server.alamat + "/api", port: 18091))
        XCTAssertEqual(gudang.tujuan[0].akun?.nama, "adit")
        let t = try await p.siapkan("t")
        XCTAssertEqual([t.server, t.kunci], ["rtmps://fa723.global-contribute.live-video.net/app", "sk_kick"])
        XCTAssertEqual(balasan, [404, 404, 200])
        XCTAssertEqual(LayananKick.lengkapi("rtmps://x.live-video.net:443/app/"), "rtmps://x.live-video.net:443/app")
        gudang.ubahTujuan("t") { $0.akun?.akses = "lama" }
        _ = try await p.siapkan("t")
        XCTAssertEqual(gudang.tujuan[0].akun?.segar, "kick-segar-1")
        await p.keluar("t")?.value
        XCTAssertTrue(server.masuk.last?.kepala["authorization"]?.hasPrefix("Basic ") == true)
    }

    func testMasalahJaringanDijelaskan() async throws {
        let mati = LayananTwitch(idKlien: "x", pintu: "http://localhost:1", api: "http://localhost:1")
        var e = await gagal { _ = try await mati.masuk(self.layar) }
        XCTAssertTrue(e.pesan.contains("tidak bisa dihubungi"), e.pesan)
        // Server dengan sertifikat yang tidak dikenal, seperti halaman pemblokiran penyedia internet.
        try XCTSkipIf(folderKeluar == nil)
        let palsu = LayananTwitch(idKlien: "x", pintu: "https://localhost:19363", api: "https://localhost:19363")
        e = await gagal { _ = try await palsu.masuk(self.layar) }
        XCTAssertTrue(e.pesan.contains("diblokir"), e.pesan)
    }
}
