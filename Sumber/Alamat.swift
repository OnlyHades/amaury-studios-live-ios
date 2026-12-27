import Foundation

private extension String {
    var rapi: String { trimmingCharacters(in: .whitespacesAndNewlines) }
    var berspasi: Bool { rangeOfCharacter(from: .whitespacesAndNewlines) != nil }
}

extension Tujuan {
    /// Tujuan yang memakai login belum perlu punya alamat, karena alamatnya diambil saat mulai siaran.
    var belumSiap: String? {
        guard let akun else { return kesalahan }
        return akun.habis ? "Izin sudah habis. Masuk lagi dulu." : nil
    }

    /// Kalimat kesalahan untuk pengguna, atau nil jika alamatnya bisa langsung dipakai siaran.
    var kesalahan: String? {
        let s = server.rapi
        if s.isEmpty { return "Alamat server masih kosong." }
        let skema = s.components(separatedBy: "://").first?.lowercased()
        guard s.contains("://"), skema == "rtmp" || skema == "rtmps" else {
            return "Alamat server harus diawali rtmp:// atau rtmps://"
        }
        if s.berspasi { return "Alamat server tidak boleh berisi spasi." }
        guard AlamatRtmp(server: s, kunci: "x") != nil else { return "Alamat server tidak lengkap." }
        if kunci.rapi.isEmpty { return "Stream key masih kosong." }
        if kunci.rapi.berspasi { return "Stream key tidak boleh berisi spasi." }
        return nil
    }
}

/// Alamat siaran yang sudah dipecah menurut kebutuhan RTMP.
/// Key dari TikTok sering memuat tanda tanya dan tanda sama dengan, jadi key tidak boleh diubah.
struct AlamatRtmp: Equatable {
    let aman: Bool
    let host: String
    let port: UInt16
    let aplikasi: String
    let kunci: String
    let server: String

    init?(server: String, kunci: String) {
        var s = server.rapi
        while s.hasSuffix("/") { s.removeLast() }
        guard let u = URLComponents(string: s), let host = u.host, !host.isEmpty,
              let skema = u.scheme?.lowercased(), skema == "rtmp" || skema == "rtmps" else { return nil }
        if let p = u.port, !(1...65535).contains(p) { return nil }
        aman = skema == "rtmps"
        self.host = host
        port = UInt16(u.port ?? (aman ? 443 : 1935))
        aplikasi = String(u.path.drop { $0 == "/" }) + (u.query.map { "?" + $0 } ?? "")
        self.kunci = String(kunci.rapi.drop { $0 == "/" })
        self.server = s
    }
}

/// Isi papan salin yang dikenali: alamat server, stream key, atau keduanya.
struct Salinan: Equatable {
    var server: String?
    var kunci: String?

    /// Mengenali apa yang disalin dari halaman platform, supaya pengguna tidak perlu tahu mana untuk kotak mana.
    init(_ teks: String) {
        let kata = teks.components(separatedBy: .whitespacesAndNewlines).filter { !$0.isEmpty }
        server = kata.first { $0.lowercased().hasPrefix("rtmp://") || $0.lowercased().hasPrefix("rtmps://") }
        // Sisanya mungkin label seperti "Stream key:" atau kalimat biasa. Stream key panjang, dan berisi angka atau beberapa bagian.
        for k in kata where !k.contains("://") && !k.hasSuffix(":") && k.count >= 8 {
            let miripKunci = k.contains(where: \.isNumber) || k.filter { $0 == "-" || $0 == "_" }.count >= 2
            if miripKunci && k.count > kunci?.count ?? 0 { kunci = k }
        }
    }
}

/// Memeriksa alamat overlay web. Hasilnya kalimat kesalahan, atau nil jika boleh dipakai.
func kesalahanOverlay(_ jenis: JenisLapisan, _ alamat: String) -> String? {
    let a = alamat.rapi
    if a.isEmpty { return "Tempel dulu alamat overlay-nya." }
    guard let u = URLComponents(string: a), let host = u.host?.lowercased(), !host.isEmpty else {
        return "Alamat ini tidak bisa dibaca. Salin ulang dari sumbernya."
    }
    if u.scheme?.lowercased() != "https" { return "Alamat harus diawali https://" }
    if jenis == .streamelements {
        if host != "streamelements.com" && !host.hasSuffix(".streamelements.com") {
            return "Ini bukan alamat StreamElements. Untuk layanan lain, pilih Halaman web lain."
        }
        if u.path.isEmpty || u.path == "/" || u.path.hasPrefix("/dashboard") {
            return "Ini alamat dashboard, bukan overlay. Di daftar overlay, tekan tombol salin tautan."
        }
    }
    return nil
}
