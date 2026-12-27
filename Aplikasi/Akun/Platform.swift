import Foundation
import Network

/// Twitch memakai login dengan kode perangkat, jadi aplikasi tidak perlu menyimpan rahasia apa pun.
/// Lihat dev.twitch.tv/docs/authentication/getting-tokens-oauth
final class LayananTwitch: Layanan {
    private let idKlien: String
    private let pintu: String
    private let api: String
    private let server: String
    private let obrolan: String
    private static let izin = "channel:read:stream_key user:read:chat"

    init(idKlien: String, pintu: String = "https://id.twitch.tv/oauth2", api: String = "https://api.twitch.tv/helix",
         server: String = JenisTujuan.twitch.serverBawaan, obrolan: String = "wss://eventsub.wss.twitch.tv/ws") {
        self.obrolan = obrolan
        self.idKlien = idKlien
        self.pintu = pintu
        self.api = api
        self.server = server
        super.init(.twitch)
    }

    override var terdaftar: Bool { !idKlien.isEmpty }
    private var kepala: [String: String] { ["Client-Id": idKlien] }

    override func masuk(_ layar: LayarLogin) async throws -> Akun {
        let awal = try await jaringan.kirim("POST", "\(pintu)/device", formulir: ["client_id": idKlien, "scopes": Self.izin])
        guard awal.berhasil, let alamat = URL(string: awal.isi["verification_uri"].teks) else { throw gagal(awal, "memulai login") }
        let perangkat = awal.isi["device_code"].teks
        await layar.kode(awal.isi["user_code"].teks, alamat)
        await layar.buka(alamat)
        return try await tungguSetuju(jeda: awal.isi["interval"].angka(kalauKosong: 5), berlaku: awal.isi["expires_in"].angka(kalauKosong: 1800)) {
            let j = try await jaringan.kirim("POST", "\(pintu)/token", formulir: [
                "client_id": idKlien, "scopes": Self.izin, "device_code": perangkat,
                "grant_type": "urn:ietf:params:oauth:grant-type:device_code"
            ])
            if j.berhasil { return try await lengkapi(try dariToken(j)) }
            if j.kode >= 500 || j.isi["message"].teks.lowercased().contains("authorization_pending") { return nil }
            throw GagalAkun("Login Twitch tidak disetujui atau kodenya habis. Coba lagi.")
        }
    }

    private func lengkapi(_ akun: Akun) async throws -> Akun {
        let j = try await jaringan.kirim("GET", "\(api)/users", token: akun.akses, kepala: kepala)
        guard let saya = j.isi["data"].daftar.first else { throw gagal(j, "membaca nama akun") }
        var a = akun
        a.id = saya["id"].teks
        a.nama = saya["display_name"].teks.isEmpty ? saya["login"].teks : saya["display_name"].teks
        return a
    }

    override func siapkan(_ t: Tujuan, judul: String, simpan: @escaping Simpan) async throws -> Tujuan {
        guard let akun = t.akun else { return t }
        let j = try await denganToken(akun, simpan) {
            try await jaringan.kirim("GET", "\(api)/streams/key?" + Jaringan.susun(["broadcaster_id": akun.id]), token: $0, kepala: kepala)
        }
        if j.kode == 403 { throw GagalAkun("Akun Twitch ini belum boleh siaran. Periksa pengaturan akun di dashboard.twitch.tv.") }
        let kunci = j.isi["data"].daftar.first?["stream_key"].teks ?? ""
        if kunci.isEmpty { throw gagal(j, "mengambil stream key") }
        var h = t
        h.server = server
        h.kunci = kunci
        return h
    }

    override func segarkan(_ akun: Akun) async throws -> Akun? {
        if akun.segar.isEmpty { return nil }
        let j = try await jaringan.kirim("POST", "\(pintu)/token", formulir: [
            "client_id": idKlien, "grant_type": "refresh_token", "refresh_token": akun.segar
        ])
        // Selain 400 dan 401, masalahnya ada di server Twitch dan token lama masih berlaku.
        if j.kode == 400 || j.kode == 401 { return nil }
        if !j.berhasil { throw gagal(j, "memperbarui izin") }
        return try dariToken(j, lama: akun)
    }

    override func keluar(_ akun: Akun) async throws {
        _ = try await jaringan.kirim("POST", "\(pintu)/revoke", formulir: ["client_id": idKlien, "token": akun.akses])
    }

    override func pantau(_ t: Tujuan, token: @escaping PemakaiToken, kabar: PendengarPenonton) async throws {
        let id = t.akun?.id ?? ""
        try await withThrowingTaskGroup(of: Void.self) { g in
            g.addTask { try await self.hitungPenonton(id, token, kabar) }
            g.addTask {
                do {
                    while true { try await self.dengarObrolan(id, token, kabar) }
                } catch let e as GagalAkun where e.jenis == .biasa {
                    // Jumlah penonton tetap bisa dibaca walaupun komentarnya belum diizinkan.
                    await kabar.catatan(e.pesan)
                }
            }
            // Bukan waitForAll: itu baru selesai setelah semuanya berhenti, jadi sambungan yang putus tidak pernah diulang.
            while try await g.next() != nil {}
        }
    }

    private func hitungPenonton(_ id: String, _ token: PemakaiToken, _ kabar: PendengarPenonton) async throws {
        while true {
            let j = try await token { [self] in
                try await jaringan.kirim("GET", "\(api)/streams?" + Jaringan.susun(["user_id": id]), token: $0, kepala: kepala)
            }
            if !j.berhasil { throw gagal(j, "membaca jumlah penonton") }
            // Beberapa saat setelah mulai, siarannya belum masuk daftar Twitch.
            await kabar.penonton(j.isi["data"].daftar.first?["viewer_count"].angka)
            try await jeda(30)
        }
    }

    /// Selesai kalau Twitch meminta pindah sambungan. Lihat dev.twitch.tv/docs/eventsub/handling-websocket-events
    private func dengarObrolan(_ id: String, _ token: PemakaiToken, _ kabar: PendengarPenonton) async throws {
        guard let u = URL(string: obrolan) else { return }
        let soket = Soket(u, label)
        defer { soket.tutup() }
        var batas = 20 * detik
        while true {
            let pesan = try await soket.terima(batas: batas)
            let isi = pesan["payload"]
            switch pesan["metadata"]["message_type"].teks {
            case "session_welcome":
                batas = Double(isi["session"]["keepalive_timeout_seconds"].angka(kalauKosong: 10) + 5) * detik
                try await mintaObrolan(id, isi["session"]["id"].teks, token)
                await kabar.catatan(nil)
            case "notification":
                let e = isi["event"]
                let teks = e["message"]["text"].teks
                let bit = e["cheer"]["bits"].angka
                if !teks.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    await kabar.komentar([Komentar(nomor: e["message_id"].teks, jenis: jenis, nama: e["chatter_user_name"].teks, isi: teks,
                                                   hadiah: bit > 0 ? "\(bit) Bits" : "")])
                }
            case "session_reconnect": return
            case "revocation": throw GagalAkun("Izin membaca komentar Twitch dicabut. Keluar dari akun ini lalu masuk lagi.")
            default: break
            }
        }
    }

    private func mintaObrolan(_ id: String, _ sesi: String, _ token: PemakaiToken) async throws {
        let j = try await token { [self] in
            try await jaringan.kirim("POST", "\(api)/eventsub/subscriptions", token: $0, kepala: kepala, json: [
                "type": "channel.chat.message", "version": "1",
                "condition": ["broadcaster_user_id": id, "user_id": id],
                "transport": ["method": "websocket", "session_id": sesi]
            ])
        }
        if j.kode == 403 { throw GagalAkun("Akun ini masuk sebelum komentar bisa dibaca. Keluar dari akun Twitch lalu masuk lagi.") }
        if j.kode == 429 { throw GagalAkun("Twitch sedang membatasi sambungan komentar.", .jaringan) }
        if !j.berhasil { throw gagal(j, "membuka komentar") }
    }
}

/// Facebook Login untuk Perangkat, lalu Live Video API untuk membuat siaran di profil pengguna.
/// Lihat developers.facebook.com/docs/facebook-login/for-devices dan /docs/live-video-api/getting-started
final class LayananFacebook: Layanan {
    private let idAplikasi: String
    private let tokenKlien: String
    private let api: String

    private static let masihMenunggu: Set<Int> = [1_349_174, 1_349_172]
    private static let kodeHabis = 1_349_152
    /// UNPUBLISHED berarti siaran sudah dibuat, tetapi videonya belum masuk.
    private static let masihHidup: Set<String> = ["LIVE", "UNPUBLISHED"]
    /// Terlalu sering bertanya. Lihat developers.facebook.com/docs/graph-api/guides/error-handling
    private static let dibatasi: Set<Int> = [4, 17, 32, 341, 613]

    init(idAplikasi: String, tokenKlien: String, api: String = "https://graph.facebook.com/v27.0") {
        self.idAplikasi = idAplikasi
        self.tokenKlien = tokenKlien
        self.api = api
        super.init(.facebook)
    }

    override var terdaftar: Bool { !idAplikasi.isEmpty && !tokenKlien.isEmpty }
    override var pakaiJudul: Bool { true }
    private var tokenAplikasi: String { "\(idAplikasi)|\(tokenKlien)" }

    override func masuk(_ layar: LayarLogin) async throws -> Akun {
        let awal = try await jaringan.kirim("POST", "\(api)/device/login", formulir: ["access_token": tokenAplikasi, "scope": "public_profile,publish_video"])
        if !awal.berhasil { throw periksa(awal, "memulai login") }
        let kode = awal.isi["user_code"].teks
        guard let alamat = URL(string: "https://www.facebook.com/device?" + Jaringan.susun(["user_code": kode])) else { throw gagal(awal, "memulai login") }
        await layar.kode(kode, alamat)
        await layar.buka(alamat)
        return try await tungguSetuju(jeda: awal.isi["interval"].angka(kalauKosong: 5), berlaku: awal.isi["expires_in"].angka(kalauKosong: 420)) {
            let j = try await jaringan.kirim("POST", "\(api)/device/login_status", formulir: ["access_token": tokenAplikasi, "code": awal.isi["code"].teks])
            if j.berhasil { return try await lengkapi(try dariToken(j)) }
            let sebab = j.isi["error"]["error_subcode"].angka
            if j.kode >= 500 || Self.masihMenunggu.contains(sebab) { return nil }
            throw GagalAkun(sebab == Self.kodeHabis ? "Kode Facebook sudah habis. Coba lagi." : "Login Facebook tidak disetujui. Coba lagi.")
        }
    }

    private func lengkapi(_ akun: Akun) async throws -> Akun {
        let j = try await jaringan.kirim("GET", "\(api)/me?fields=id,name", token: akun.akses)
        if !j.berhasil { throw periksa(j, "membaca nama akun") }
        var a = akun
        a.id = j.isi["id"].teks
        a.nama = j.isi["name"].teks.isEmpty ? label : j.isi["name"].teks
        return a
    }

    override func siapkan(_ t: Tujuan, judul: String, simpan: @escaping Simpan) async throws -> Tujuan {
        guard let token = t.akun?.akses else { return t }
        if !t.idSiaran.isEmpty, !t.kunci.isEmpty {
            let j = try await jaringan.kirim("GET", "\(api)/\(t.idSiaran)?fields=status", token: token)
            if j.berhasil, Self.masihHidup.contains(j.isi["status"].teks) { return t }
        }
        let j = try await jaringan.kirim("POST", "\(api)/me/live_videos", token: token, formulir: [
            "status": "LIVE_NOW", "title": String(judul.prefix(254)), "description": judul
        ])
        if !j.berhasil { throw periksa(j, "membuat siaran") }
        guard let (server, kunci) = Self.pisahAlamat(j.isi["secure_stream_url"].teks) else {
            throw GagalAkun("Facebook tidak memberi alamat siaran. Coba lagi.")
        }
        var h = t
        h.server = server
        h.kunci = kunci
        h.idSiaran = j.isi["id"].teks
        return h
    }

    override func akhiri(_ t: Tujuan, batal: Bool, simpan: @escaping Simpan) async throws {
        let token = t.akun?.akses
        let j = batal
            ? try await jaringan.kirim("DELETE", "\(api)/\(t.idSiaran)", token: token)
            : try await jaringan.kirim("POST", "\(api)/\(t.idSiaran)", token: token, formulir: ["end_live_video": "true"])
        if !j.berhasil { throw gagal(j, "menutup siaran") }
    }

    override func keluar(_ akun: Akun) async throws {
        _ = try await jaringan.kirim("DELETE", "\(api)/me/permissions", token: akun.akses)
    }

    override func pantau(_ t: Tujuan, token: @escaping PemakaiToken, kabar: PendengarPenonton) async throws {
        let siaran = "\(api)/\(t.idSiaran)"
        let komentar = "\(siaran)/comments?" + Jaringan.susun([
            "order": "reverse_chronological", "filter": "stream", "live_filter": "no_filter", "fields": "id,message,from{name}", "limit": "50"
        ])
        var sudah = Set<String>()
        var putaran = 0
        while true {
            if putaran % 3 == 0 {
                let n = try await token { [self] in try await jaringan.kirim("GET", siaran + "?fields=live_views", token: $0) }
                    .isi["live_views"].angka(kalauKosong: -1)
                await kabar.penonton(n < 0 ? nil : n)
            }
            putaran += 1
            let j = try await token { [self] in try await jaringan.kirim("GET", komentar, token: $0) }
            if !j.berhasil {
                let kode = j.isi["error"]["code"].angka
                if kode == 10 || kode == 200 { throw GagalAkun("Facebook belum memberi izin membaca komentar untuk aplikasi ini.") }
                if Self.dibatasi.contains(kode) { throw GagalAkun("Facebook sedang membatasi pembacaan komentar.", .jaringan) }
                throw periksa(j, "membaca komentar")
            }
            // Facebook mengirim yang terbaru lebih dulu.
            let baru = j.isi["data"].daftar.reversed().filter {
                !$0["message"].teks.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && sudah.insert($0["id"].teks).inserted
            }
            if !baru.isEmpty {
                await kabar.komentar(baru.map {
                    let nama = $0["from"]["name"].teks
                    return Komentar(nomor: $0["id"].teks, jenis: jenis, nama: nama.isEmpty ? "Penonton" : nama, isi: $0["message"].teks)
                })
            }
            await kabar.catatan(nil)
            let dilihat = await kabar.dilihat()
            try await jeda(dilihat ? 8 : 20)
        }
    }

    private func periksa(_ j: Jawaban, _ kegiatan: String) -> GagalAkun {
        let e = j.isi["error"]
        switch e["error_subcode"].angka {
        case 1_363_120: return GagalAkun("Facebook belum mengizinkan akun ini siaran, karena umurnya belum 60 hari.")
        case 1_363_144: return GagalAkun("Facebook belum mengizinkan akun ini siaran, karena pengikutnya belum 100.")
        default: break
        }
        switch e["code"].angka {
        case 190: return .perluMasukLagi(label)
        case 10, 200:
            return GagalAkun("Facebook belum memberi izin siaran untuk aplikasi ini. Masuk lagi dan setujui izin video, atau pakai stream key.")
        default: return gagal(j, kegiatan)
        }
    }

    /// Facebook memberi satu alamat utuh. Bagian setelah /rtmp/ adalah stream key-nya.
    static func pisahAlamat(_ alamat: String) -> (String, String)? {
        let tengah: String.Index
        if let r = alamat.range(of: "/rtmp/") {
            tengah = alamat.index(before: r.upperBound)
        } else {
            guard let i = (alamat.split(separator: "?", maxSplits: 1).first ?? "").lastIndex(of: "/") else { return nil }
            tengah = i
        }
        let server = String(alamat[..<tengah])
        let kunci = String(alamat[alamat.index(after: tengah)...])
        return server.count < 10 || kunci.isEmpty ? nil : (server, kunci)
    }
}

/// Kick mengembalikan pengguna ke alamat localhost di HP ini setelah login, sesuai saran di dokumennya.
/// Lihat github.com/KickEngineering/KickDevDocs, bagian OAuth 2.1.
final class LayananKick: Layanan {
    private let idKlien: String
    private let rahasia: String
    private let pintu: String
    private let api: String
    private let port: UInt16

    init(idKlien: String, rahasia: String, pintu: String = "https://id.kick.com/oauth",
         api: String = "https://api.kick.com/public/v1", port: UInt16 = 18080) {
        self.idKlien = idKlien
        self.rahasia = rahasia
        self.pintu = pintu
        self.api = api
        self.port = port
        super.init(.kick)
    }

    override var terdaftar: Bool { !idKlien.isEmpty && !rahasia.isEmpty }
    private var alamatKembali: String { "http://localhost:\(port)/kick" }
    private var pengenal: [String: String] { ["client_id": idKlien, "client_secret": rahasia] }

    override func masuk(_ layar: LayarLogin) async throws -> Akun {
        let kataKunci = Pengaman.acak()
        let penanda = Pengaman.acak()
        let alamat = "\(pintu)/authorize?" + Jaringan.susun([
            "response_type": "code", "client_id": idKlien, "redirect_uri": alamatKembali,
            "scope": "user:read channel:read streamkey:read", "state": penanda,
            "code_challenge": Pengaman.sidik(kataKunci), "code_challenge_method": "S256"
        ])
        guard let u = URL(string: alamat) else { throw GagalAkun("Login Kick belum bisa dimulai.") }
        var kode = ""
        for try await k in PintuPulang.buka(port: port, penanda: penanda) {
            switch k {
            case .siap: await layar.buka(u)
            case .pulang(let isi):
                guard let x = isi["code"] else { throw GagalAkun("Login Kick tidak disetujui. Coba lagi.") }
                kode = x
            }
            if !kode.isEmpty { break }
        }
        if kode.isEmpty { throw CancellationError() }
        let j = try await jaringan.kirim("POST", "\(pintu)/token", formulir: pengenal.merging([
            "grant_type": "authorization_code", "redirect_uri": alamatKembali, "code_verifier": kataKunci, "code": kode
        ]) { $1 })
        if !j.berhasil { throw gagal(j, "menyelesaikan login") }
        var akun = try dariToken(j)
        let kanal = try await jaringan.kirim("GET", "\(api)/channels", token: akun.akses)
        guard let saya = kanal.isi["data"].daftar.first else { throw gagal(kanal, "membaca nama akun") }
        akun.id = saya["broadcaster_user_id"].teks
        akun.nama = saya["slug"].teks.isEmpty ? label : saya["slug"].teks
        return akun
    }

    override func siapkan(_ t: Tujuan, judul: String, simpan: @escaping Simpan) async throws -> Tujuan {
        guard let akun = t.akun else { return t }
        let j = try await denganToken(akun, simpan) { try await jaringan.kirim("GET", "\(api)/channels", token: $0) }
        let siaran = j.isi["data"].daftar.first?["stream"]
        let server = siaran?["url"].teks ?? ""
        let kunci = siaran?["key"].teks ?? ""
        if server.isEmpty || kunci.isEmpty {
            if !j.berhasil { throw gagal(j, "mengambil stream key") }
            throw GagalAkun("Kick belum memberi stream key untuk akun ini. Buka dashboard Kick, lalu coba lagi.")
        }
        var h = t
        h.server = Self.lengkapi(server)
        h.kunci = kunci
        return h
    }

    override func segarkan(_ akun: Akun) async throws -> Akun? {
        if akun.segar.isEmpty { return nil }
        let j = try await jaringan.kirim("POST", "\(pintu)/token", formulir: pengenal.merging([
            "grant_type": "refresh_token", "refresh_token": akun.segar
        ]) { $1 })
        if j.kode == 400 || j.kode == 401 { return nil }
        if !j.berhasil { throw gagal(j, "memperbarui izin") }
        return try dariToken(j, lama: akun)
    }

    override func keluar(_ akun: Akun) async throws {
        let dasar = Data("\(idKlien):\(rahasia)".utf8).base64EncodedString()
        _ = try await jaringan.kirim("POST", "\(pintu)/revoke", kepala: ["Authorization": "Basic \(dasar)"],
                                     formulir: ["token": akun.segar.isEmpty ? akun.akses : akun.segar])
    }

    /// Kick hanya mengirim komentar ke server web milik aplikasi, jadi di HP komentarnya dibuka lewat halaman Kick.
    override func pantau(_ t: Tujuan, token: @escaping PemakaiToken, kabar: PendengarPenonton) async throws {
        while true {
            let j = try await token { [self] in try await jaringan.kirim("GET", "\(api)/channels", token: $0) }
            if !j.berhasil { throw gagal(j, "membaca jumlah penonton") }
            let siaran = j.isi["data"].daftar.first?["stream"] ?? Isi(nil)
            await kabar.penonton(siaran["is_live"].angka == 1 ? siaran["viewer_count"].angka : nil)
            try await jeda(30)
        }
    }

    /// Server video yang dipakai Kick butuh akhiran /app, yang kadang tidak ditulis.
    static func lengkapi(_ server: String) -> String {
        var s = server.trimmingCharacters(in: .whitespacesAndNewlines)
        while s.hasSuffix("/") { s.removeLast() }
        return (URLComponents(string: s)?.path ?? "").isEmpty ? s + "/app" : s
    }
}

/// Pintu kecil di HP ini yang menunggu browser kembali setelah login. Tidak bisa dijangkau dari luar HP.
enum PintuPulang {
    enum Kejadian { case siap, pulang([String: String]) }

    static func buka(port: UInt16, penanda: String, batas: TimeInterval = 600) -> AsyncThrowingStream<Kejadian, Error> {
        AsyncThrowingStream { kabar in
            let antrean = DispatchQueue(label: "pintu-pulang")
            let p = NWParameters.tcp
            p.allowLocalEndpointReuse = true
            p.requiredLocalEndpoint = .hostPort(host: "127.0.0.1", port: NWEndpoint.Port(rawValue: port) ?? .any)
            guard let pintu = try? NWListener(using: p) else {
                return kabar.finish(throwing: GagalAkun("Login Kick belum bisa dimulai. Tutup aplikasi lain, lalu coba lagi."))
            }
            pintu.stateUpdateHandler = { s in
                switch s {
                case .ready: kabar.yield(.siap)
                case .failed: kabar.finish(throwing: GagalAkun("Login Kick belum bisa dimulai. Tutup aplikasi lain, lalu coba lagi."))
                default: break
                }
            }
            pintu.newConnectionHandler = { c in
                c.start(queue: antrean)
                baca(c, Data()) { baris in
                    let isi = layani(c, baris, penanda)
                    if let isi { kabar.yield(.pulang(isi)) }
                }
            }
            kabar.onTermination = { _ in pintu.cancel() }
            antrean.asyncAfter(deadline: .now() + batas) { kabar.finish(throwing: GagalAkun("Waktu masuk ke Kick habis. Coba lagi.")) }
            pintu.start(queue: antrean)
        }
    }

    private static func baca(_ c: NWConnection, _ sudah: Data, _ selesai: @escaping (String) -> Void) {
        c.receive(minimumIncompleteLength: 1, maximumLength: 8192) { d, _, tamat, e in
            var semua = sudah
            if let d { semua.append(d) }
            let teks = String(decoding: semua, as: UTF8.self)
            if teks.contains("\r\n\r\n") { return selesai(teks.components(separatedBy: "\r\n")[0]) }
            if tamat || e != nil || semua.count > 16384 { return c.cancel() }
            baca(c, semua, selesai)
        }
    }

    /// Hasilnya isi alamat kembali, atau nil jika permintaan ini bukan jawaban dari login yang sedang berjalan.
    private static func layani(_ c: NWConnection, _ baris: String, _ penanda: String) -> [String: String]? {
        let bagian = baris.components(separatedBy: " ")
        let u = bagian.count > 1 ? URLComponents(string: bagian[1]) : nil
        let isi = Jaringan.urai(u?.percentEncodedQuery ?? "")
        let sah = bagian[0] == "GET" && u?.path == "/kick" && isi["state"] == penanda
        let pesan = sah ? "Selesai. Silakan kembali ke aplikasi." : "Halaman ini tidak dipakai."
        let badan = Data(("<!doctype html><html lang=\"id\"><meta charset=\"utf-8\"><meta name=\"viewport\" content=\"width=device-width\">"
            + "<body style=\"font:18px sans-serif;background:#101418;color:#f1f4f6;padding:15vh 24px;text-align:center\">\(pesan)</body></html>").utf8)
        let kepala = "HTTP/1.1 \(sah ? "200 OK" : "404 Not Found")\r\nContent-Type: text/html; charset=utf-8\r\n"
            + "Content-Length: \(badan.count)\r\nCache-Control: no-store\r\nConnection: close\r\n\r\n"
        c.send(content: Data(kepala.utf8) + badan, contentContext: .finalMessage, isComplete: true, completion: .contentProcessed { _ in
            DispatchQueue.global().asyncAfter(deadline: .now() + 1) { c.cancel() }
        })
        return sah ? isi : nil
    }
}

/// YouTube Live Streaming API. Setiap mulai siaran dibuat satu siaran baru, lalu dihubungkan dengan
/// satu jalur video yang dipakai berulang. Lihat developers.google.com/youtube/v3/live
final class LayananYoutube: Layanan {
    private let idKlien: String
    private let halaman: String
    private let pintu: String
    private let api: String

    private static let izin = "https://www.googleapis.com/auth/youtube"
    private static let namaJalur = "Amaury Studio's Live iPhone"
    private static let belumTayang: Set<String> = ["created", "ready", "testing", "testStarting"]
    private static let masihHidup = belumTayang.union(["live", "liveStarting"])

    init(idKlien: String, halaman: String = "https://accounts.google.com/o/oauth2/v2/auth",
         pintu: String = "https://oauth2.googleapis.com", api: String = "https://youtube.googleapis.com/youtube/v3") {
        self.idKlien = idKlien
        self.halaman = halaman
        self.pintu = pintu
        self.api = api
        super.init(.youtube)
    }

    override var terdaftar: Bool { !idKlien.isEmpty }
    override var pakaiJudul: Bool { true }

    /// Google meminta ID klien iOS ditulis terbalik sebagai alamat kembali ke aplikasi.
    private var skema: String { idKlien.split(separator: ".").reversed().joined(separator: ".") }

    override func masuk(_ layar: LayarLogin) async throws -> Akun {
        let kataKunci = Pengaman.acak()
        let penanda = Pengaman.acak()
        let kembali = "\(skema):/oauth2redirect"
        guard let u = URL(string: "\(halaman)?" + Jaringan.susun([
            "client_id": idKlien, "redirect_uri": kembali, "response_type": "code", "scope": Self.izin, "state": penanda,
            "code_challenge": Pengaman.sidik(kataKunci), "code_challenge_method": "S256"
        ])) else { throw GagalAkun("Login YouTube belum bisa dimulai.") }
        let pulang = try await layar.mintaIzin(u, skema: skema)
        let isi = Jaringan.urai(URLComponents(url: pulang, resolvingAgainstBaseURL: false)?.percentEncodedQuery ?? "")
        guard isi["state"] == penanda, let kode = isi["code"] else { throw GagalAkun("Login YouTube tidak disetujui. Coba lagi.") }
        let j = try await jaringan.kirim("POST", "\(pintu)/token", formulir: [
            "client_id": idKlien, "code": kode, "code_verifier": kataKunci, "grant_type": "authorization_code", "redirect_uri": kembali
        ])
        if !j.berhasil { throw gagal(j, "menyelesaikan login") }
        // Google memperbolehkan pengguna mematikan centang izin YouTube, tetapi tetap melanjutkan login.
        let disetujui = j.isi["scope"].teks
        if !disetujui.isEmpty, !disetujui.split(separator: " ").contains(Substring(Self.izin)) {
            throw GagalAkun("Izin YouTube belum disetujui. Masuk lagi dan centang izin YouTube.")
        }
        var akun = try dariToken(j)
        let kanal = try await panggil("GET", "channels", ["part": "snippet", "mine": "true"], akun, { _ in }, "membaca nama channel")
        guard let saya = kanal.isi["items"].daftar.first else { throw GagalAkun("Akun Google ini belum punya channel YouTube.") }
        akun.id = saya["id"].teks
        akun.nama = saya["snippet"]["title"].teks.isEmpty ? label : saya["snippet"]["title"].teks
        return akun
    }

    override func siapkan(_ t: Tujuan, judul: String, simpan: @escaping Simpan) async throws -> Tujuan {
        guard let akun = t.akun else { return t }
        // Token baru langsung dipakai oleh langkah berikutnya di bawah.
        var kini = akun
        let simpanKini: Simpan = { kini = $0; simpan($0) }
        func p(_ cara: String, _ jalur: String, _ isian: [String: String], _ kegiatan: String, _ json: [String: Any]? = nil) async throws -> Jawaban {
            try await panggil(cara, jalur, isian, kini, simpanKini, kegiatan, json)
        }

        if !t.idSiaran.isEmpty, !t.kunci.isEmpty {
            let j = try await p("GET", "liveBroadcasts", ["part": "status", "id": t.idSiaran], "memeriksa siaran")
            if Self.masihHidup.contains(j.isi["items"].daftar.first?["status"]["lifeCycleStatus"].teks ?? "") { return t }
        }
        let siaran = try await p("POST", "liveBroadcasts", ["part": "snippet,status,contentDetails"], "membuat siaran", [
            // YouTube menolak waktu yang sudah lewat. Siaran tetap mulai begitu videonya masuk.
            "snippet": ["title": String(judul.prefix(100)), "scheduledStartTime": ISO8601DateFormatter().string(from: Date().addingTimeInterval(60))],
            "status": ["privacyStatus": t.privasi.rawValue, "selfDeclaredMadeForKids": t.untukAnak],
            "contentDetails": ["enableAutoStart": true, "enableAutoStop": true, "monitorStream": ["enableMonitorStream": false]] as [String: Any]
        ]).isi["id"].teks
        do {
            let lama = try await p("GET", "liveStreams", ["part": "id,snippet,cdn", "mine": "true", "maxResults": "50"], "mencari jalur video")
                .isi["items"].daftar.first { $0["snippet"]["title"].teks == Self.namaJalur && $0["cdn"]["ingestionInfo"].ada }
            var jalur = lama ?? Isi(nil)
            if lama == nil {
                jalur = try await p("POST", "liveStreams", ["part": "snippet,cdn,contentDetails"], "membuat jalur video", [
                    "snippet": ["title": Self.namaJalur],
                    // Bentuk dan kecepatan gambar mengikuti setelan aplikasi, jadi dibiarkan bebas.
                    "cdn": ["frameRate": "variable", "ingestionType": "rtmp", "resolution": "variable"],
                    "contentDetails": ["isReusable": true]
                ]).isi
            }
            _ = try await p("POST", "liveBroadcasts/bind", ["id": siaran, "streamId": jalur["id"].teks, "part": "id"], "menghubungkan siaran")
            let masuk = jalur["cdn"]["ingestionInfo"]
            var h = t
            h.akun = kini
            h.server = masuk["rtmpsIngestionAddress"].teks.isEmpty ? masuk["ingestionAddress"].teks : masuk["rtmpsIngestionAddress"].teks
            h.kunci = masuk["streamName"].teks
            h.idSiaran = siaran
            return h
        } catch {
            // Jangan tinggalkan siaran kosong di channel pengguna.
            _ = try? await p("DELETE", "liveBroadcasts", ["id": siaran], "membatalkan")
            throw error
        }
    }

    override func akhiri(_ t: Tujuan, batal: Bool, simpan: @escaping Simpan) async throws {
        guard var kini = t.akun else { return }
        let simpanKini: Simpan = { kini = $0; simpan($0) }
        if !batal {
            if (try? await panggil("POST", "liveBroadcasts/transition", ["broadcastStatus": "complete", "id": t.idSiaran, "part": "id"],
                                   kini, simpanKini, "mengakhiri siaran")) != nil { return }
            // Siaran yang sudah tayang jangan sampai terhapus rekamannya.
            let j = try await panggil("GET", "liveBroadcasts", ["part": "status", "id": t.idSiaran], kini, simpanKini, "memeriksa siaran")
            guard Self.belumTayang.contains(j.isi["items"].daftar.first?["status"]["lifeCycleStatus"].teks ?? "") else { return }
        }
        _ = try await panggil("DELETE", "liveBroadcasts", ["id": t.idSiaran], kini, simpanKini, "membatalkan")
    }

    override func segarkan(_ akun: Akun) async throws -> Akun? {
        if akun.segar.isEmpty { return nil }
        let j = try await jaringan.kirim("POST", "\(pintu)/token", formulir: [
            "client_id": idKlien, "grant_type": "refresh_token", "refresh_token": akun.segar
        ])
        if j.kode == 400 || j.kode == 401 { return nil }
        if !j.berhasil { throw gagal(j, "memperbarui izin") }
        return try dariToken(j, lama: akun)
    }

    override func keluar(_ akun: Akun) async throws {
        _ = try await jaringan.kirim("POST", "\(pintu)/revoke", formulir: ["token": akun.segar.isEmpty ? akun.akses : akun.segar])
    }

    /// Jarak antar pembacaan komentar, dalam detik.
    private static let jedaCepat = 8.0, jedaLambat = 20.0, jedaDitinggal = 30.0

    /// Jatah gratis Google 10.000 per hari untuk semua pengguna aplikasi ini. Membaca komentar memakai 5,
    /// dan jumlah penonton 1. Karena itu komentar dibaca lebih jarang saat obrolan sepi atau aplikasi ditinggal.
    override func pantau(_ t: Tujuan, token: @escaping PemakaiToken, kabar: PendengarPenonton) async throws {
        func baca(_ jalur: String, _ isian: [String: String], _ kegiatan: String) async throws -> Isi {
            let j = try await token { [self] in try await jaringan.kirim("GET", "\(api)/\(jalur)?" + Jaringan.susun(isian), token: $0) }
            return try periksa(j, kegiatan, membaca: true).isi
        }
        func sekarang() -> Double { ProcessInfo.processInfo.systemUptime / detik }

        var obrolan = "", halaman = "", jedaKini = Self.jedaCepat, tanpaObrolan = 0
        var cekPenonton = 0.0, cekObrolan = 0.0
        while true {
            if sekarang() >= cekPenonton {
                let rincian = try await baca("videos", ["part": "liveStreamingDetails", "id": t.idSiaran], "membaca jumlah penonton")["items"]
                    .daftar.first?["liveStreamingDetails"] ?? Isi(nil)
                // YouTube tidak mengirim angkanya selama belum ada yang menonton.
                await kabar.penonton(rincian.ada ? rincian["concurrentViewers"].angka : nil)
                obrolan = rincian["activeLiveChatId"].teks
                tanpaObrolan = obrolan.isEmpty ? tanpaObrolan + 1 : 0
                await kabar.catatan(tanpaObrolan == 0 ? nil
                    : t.untukAnak ? "YouTube mematikan komentar di siaran untuk anak-anak."
                    : tanpaObrolan > 4 ? "YouTube belum membuka komentar di siaran ini." : nil)
                cekPenonton = sekarang() + ((1...4).contains(tanpaObrolan) ? 15 : 30)
            }
            if !obrolan.isEmpty, sekarang() >= cekObrolan {
                var tunggu = 0.0
                do {
                    var isian = ["liveChatId": obrolan, "part": "snippet,authorDetails", "maxResults": "200"]
                    if !halaman.isEmpty { isian["pageToken"] = halaman }
                    let j = try await baca("liveChat/messages", isian, "membaca komentar")
                    if !j["nextPageToken"].teks.isEmpty { halaman = j["nextPageToken"].teks }
                    let baru = j["items"].daftar.compactMap(keKomentar)
                    if !baru.isEmpty { await kabar.komentar(baru) }
                    jedaKini = baru.isEmpty ? min(jedaKini * 1.5, Self.jedaLambat) : Self.jedaCepat
                    tunggu = Double(j["pollingIntervalMillis"].angka) / 1000
                } catch let e as GagalAkun {
                    switch e.sebab {
                    case "rateLimitExceeded": jedaKini = Self.jedaLambat
                    case "pageTokenInvalid": halaman = ""
                    case "liveChatEnded", "liveChatDisabled", "liveChatNotFound": obrolan = ""
                    default: throw e
                    }
                }
                let dilihat = await kabar.dilihat()
                cekObrolan = sekarang() + max(tunggu, dilihat ? jedaKini : Self.jedaDitinggal)
            }
            try await jeda((obrolan.isEmpty ? cekPenonton : min(cekPenonton, cekObrolan)) - sekarang())
        }
    }

    private func keKomentar(_ o: Isi) -> Komentar? {
        let s = o["snippet"]
        let dukungan = s["superChatDetails"].ada ? s["superChatDetails"] : s["superStickerDetails"]
        let isi = dukungan.ada ? dukungan["userComment"].teks : s["displayMessage"].teks
        if isi.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, !dukungan.ada { return nil }
        let nama = o["authorDetails"]["displayName"].teks
        return Komentar(nomor: o["id"].teks, jenis: jenis, nama: nama.isEmpty ? "Penonton" : nama, isi: isi, hadiah: dukungan["amountDisplayString"].teks)
    }

    private func panggil(_ cara: String, _ jalur: String, _ isian: [String: String], _ akun: Akun, _ simpan: Simpan,
                         _ kegiatan: String, _ json: [String: Any]? = nil) async throws -> Jawaban {
        let j = try await denganToken(akun, simpan) {
            try await jaringan.kirim(cara, "\(api)/\(jalur)?" + Jaringan.susun(isian), token: $0, json: json)
        }
        return try periksa(j, kegiatan)
    }

    /// `membaca` berarti untuk penonton dan komentar, yang boleh gagal tanpa mengganggu siaran.
    private func periksa(_ j: Jawaban, _ kegiatan: String, membaca: Bool = false) throws -> Jawaban {
        if j.berhasil { return j }
        if j.kode >= 500 { throw gagal(j, kegiatan) }
        let sebab = j.isi["error"]["errors"].daftar.first?["reason"].teks ?? ""
        switch sebab {
        case "liveStreamingNotEnabled":
            throw GagalAkun("Channel ini belum bisa siaran langsung. Aktifkan dulu di studio.youtube.com, lalu coba lagi setelah disetujui YouTube.")
        case "livePermissionBlocked":
            throw GagalAkun("YouTube sedang melarang channel ini siaran langsung. Alasannya ada di studio.youtube.com.")
        case "quotaExceeded", "dailyLimitExceeded":
            throw GagalAkun(membaca ? "Jatah harian YouTube untuk aplikasi ini habis. Komentar dan jumlah penonton berhenti, siarannya tetap jalan."
                : "Jatah harian aplikasi ini di YouTube sudah habis. Untuk hari ini, pakai stream key.")
        case "accessNotConfigured": throw GagalAkun("YouTube Data API v3 belum diaktifkan di Google Cloud untuk aplikasi ini.")
        case "insufficientPermissions": throw GagalAkun("Izin YouTube belum disetujui. Masuk lagi dan centang izin YouTube.")
        case "invalidTitle": throw GagalAkun("Judul siaran tidak diterima YouTube. Ganti judulnya.")
        case "userRequestsExceedRateLimit": throw GagalAkun("Terlalu sering membuat siaran di YouTube. Tunggu beberapa menit.")
        default: throw GagalAkun("YouTube menolak saat \(kegiatan) (\(sebab.isEmpty ? "kode \(j.kode)" : sebab)). Coba lagi nanti.", sebab: sebab)
        }
    }
}
