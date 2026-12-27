import Foundation

/// Menghubungkan tujuan siaran dengan akun platformnya, dan menyimpan hasilnya di `Gudang`.
@MainActor
final class PengelolaAkun {
    private let gudang: Gudang
    private let layanan: [Layanan]

    /// Token penyegar hanya berlaku sekali, jadi satu tujuan dikerjakan satu per satu.
    private var antre: [String: Task<Void, Never>] = [:]

    init(gudang: Gudang, layanan: [Layanan]? = nil) {
        self.gudang = gudang
        self.layanan = layanan ?? Self.bawaan()
    }

    /// ID pendaftaran aplikasi ini di tiap platform, diisi saat aplikasi dibuat. Lihat Akun.xcconfig.
    private static func bawaan() -> [Layanan] {
        func id(_ nama: String) -> String {
            (Bundle.main.object(forInfoDictionaryKey: nama) as? String)?.trimmingCharacters(in: .whitespaces) ?? ""
        }
        return [
            LayananYoutube(idKlien: id("GOOGLE_IOS_ID")),
            LayananTwitch(idKlien: id("TWITCH_ID")),
            LayananFacebook(idAplikasi: id("FACEBOOK_ID"), tokenKlien: id("FACEBOOK_TOKEN")),
            LayananKick(idKlien: id("KICK_ID"), rahasia: id("KICK_RAHASIA"))
        ]
    }

    /// Hasilnya nil jika platform ini tidak menyediakan login, misalnya TikTok.
    func untuk(_ jenis: JenisTujuan) -> Layanan? { layanan.first { $0.jenis == jenis } }

    private func cari(_ id: String) -> Tujuan? { gudang.tujuan.first { $0.id == id } }

    private func simpan(_ id: String) -> Layanan.Simpan {
        { [gudang] akun in gudang.ubahTujuan(id) { $0.akun = akun } }
    }

    /// Mengambil alamat dan stream key terbaru untuk tujuan yang memakai login.
    /// Kalau siaran sebelumnya di platform itu masih hidup, siaran itu yang dilanjutkan.
    ///
    /// Sekali dimulai, pekerjaan ini diselesaikan walaupun lembarnya ditutup. Kalau tidak, siaran yang
    /// terlanjur dibuat di platform tidak tercatat, dan token baru yang hanya dikirim sekali bisa hilang.
    func siapkan(_ id: String) async throws -> Tujuan {
        let sebelum = antre[id]
        let kerja = Task { () async throws -> Tujuan in
            await sebelum?.value
            guard let t = cari(id) else { throw GagalAkun("Tujuan ini sudah dihapus.") }
            guard t.akun != nil, let l = untuk(t.jenis) else { return t }
            do {
                let siap = try await l.siapkan(t, judul: gudang.judul, simpan: simpan(id))
                gudang.ubahTujuan(id) {
                    $0.server = siap.server
                    $0.kunci = siap.kunci
                    $0.idSiaran = siap.idSiaran
                }
                return cari(id) ?? siap
            } catch let e as GagalAkun where e.jenis == .perluMasukLagi {
                gudang.ubahTujuan(id) { $0.akun?.habis = true }
                throw e
            }
        }
        antre[id] = Task { _ = try? await kerja.value }
        return try await kerja.value
    }

    /// Untuk pekerjaan yang berjalan selama siaran. Token dibaca ulang setiap kali, karena bisa saja
    /// sudah diperbarui oleh pekerjaan lain, dan token penyegar yang lama hanya berlaku sekali.
    func pemakaiToken(_ id: String) -> PemakaiToken {
        { panggil in try await self.kirim(id, panggil) }
    }

    private func kirim(_ id: String, _ panggil: @escaping (String) async throws -> Jawaban) async throws -> Jawaban {
        let dilepas = GagalAkun("Tujuan ini sudah dilepas.")
        guard let dipakai = cari(id)?.akun else { throw dilepas }
        let pertama = try await panggil(dipakai.akses)
        if pertama.kode != 401 { return pertama }
        let sebelum = antre[id]
        let kerja = Task { () async throws -> Jawaban in
            await sebelum?.value
            guard let t = cari(id), let kini = t.akun, let l = untuk(t.jenis) else { throw dilepas }
            if kini.akses != dipakai.akses { return try await panggil(kini.akses) }
            do {
                return try await l.denganToken(kini, simpan(id), panggil)
            } catch let e as GagalAkun where e.jenis == .perluMasukLagi {
                gudang.ubahTujuan(id) { $0.akun?.habis = true }
                throw e
            }
        }
        antre[id] = Task { _ = try? await kerja.value }
        return try await kerja.value
    }

    /// Menutup siaran di platformnya. Berjalan sendiri walaupun lembarnya sudah ditutup.
    @discardableResult
    func akhiri(_ id: String, batal: Bool) -> Task<Void, Never>? {
        guard let t = cari(id), t.akun != nil, !t.idSiaran.isEmpty, let l = untuk(t.jenis) else { return nil }
        // Dilupakan lebih dulu, supaya siaran berikutnya tidak memakai yang sedang ditutup.
        gudang.ubahTujuan(id) { $0.idSiaran = "" }
        let sebelum = antre[id]
        let kerja = Task {
            await sebelum?.value
            var kini = t
            // Sementara mengantre, token bisa saja sudah diperbarui.
            if let akun = cari(id)?.akun { kini.akun = akun }
            do {
                try await l.akhiri(kini, batal: batal, simpan: simpan(id))
            } catch {
                NSLog("%@: siaran tidak bisa ditutup dari aplikasi", t.jenis.label)
            }
        }
        antre[id] = kerja
        return kerja
    }

    /// Melupakan akun di HP ini, lalu mencabut izinnya di platform.
    @discardableResult
    func keluar(_ id: String) -> Task<Void, Never>? {
        guard let t = cari(id), let akun = t.akun else { return nil }
        gudang.ubahTujuan(id) {
            $0.akun = nil
            $0.server = $0.jenis.serverBawaan
            $0.kunci = ""
            $0.idSiaran = ""
        }
        let l = untuk(t.jenis)
        // Izin yang dicabut di sini berlaku untuk semua tujuan dengan akun yang sama, jadi jangan dicabut kalau masih dipakai.
        if gudang.tujuan.contains(where: { $0.jenis == t.jenis && $0.akun?.id == akun.id }) { return nil }
        return Task {
            do {
                try await l?.keluar(akun)
            } catch {
                NSLog("%@: izin tidak bisa dicabut dari aplikasi", t.jenis.label)
            }
        }
    }
}
