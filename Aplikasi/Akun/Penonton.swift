import Foundation

/// Satu komentar penonton.
struct Komentar: Equatable, Identifiable {
    /// Nomor komentar di platformnya.
    var nomor: String
    var jenis: JenisTujuan
    var nama: String
    var isi: String
    /// Nilai dukungan yang ikut dikirim, misalnya "Rp20.000". Kosong untuk komentar biasa.
    var hadiah = ""

    var id: String { "\(jenis.rawValue) \(nomor)" }
}

struct PenontonTujuan: Equatable {
    /// nil jika platformnya belum memberi angka.
    var jumlah: Int?
    /// Alasan komentar tidak muncul, untuk dibaca pengguna.
    var catatan: String?
}

/// Penonton dan komentar dari semua tujuan.
struct Ramai: Equatable {
    var tujuan: [String: PenontonTujuan] = [:]
    var komentar: [Komentar] = []

    /// Jumlah dari semua platform yang memberi angkanya, atau nil jika belum ada.
    var total: Int? {
        let angka = tujuan.values.compactMap(\.jumlah)
        return angka.isEmpty ? nil : angka.reduce(0, +)
    }
}

/// Tempat platform melaporkan penonton dan komentar baru.
@MainActor
struct PendengarPenonton {
    /// false selama aplikasi ditinggal, jadi platform yang jatahnya terbatas boleh lebih jarang ditanya.
    let dilihat: @MainActor () -> Bool
    let penonton: @MainActor (Int?) -> Void
    let komentar: @MainActor ([Komentar]) -> Void
    let catatan: @MainActor (String?) -> Void
}

/// Menjalankan satu permintaan dengan token terbaru, dan memperbaruinya kalau sudah kedaluwarsa.
typealias PemakaiToken = (@escaping (String) async throws -> Jawaban) async throws -> Jawaban

/// Sambungan yang terus dikirimi pesan oleh server platform.
final class Soket {
    private static let sesi = URLSession(configuration: .ephemeral)
    private let tugas: URLSessionWebSocketTask
    private let label: String

    init(_ alamat: URL, _ label: String) {
        self.label = label
        tugas = Self.sesi.webSocketTask(with: alamat)
        tugas.resume()
    }

    /// Gagal kalau tidak ada pesan sama sekali selama `batas` detik.
    func terima(batas: Double) async throws -> Isi {
        let tugas = self.tugas
        let penjaga = Task {
            try await Task.sleep(nanoseconds: UInt64(batas * 1_000_000_000))
            tugas.cancel()
        }
        defer { penjaga.cancel() }
        do {
            let pesan = try await withTaskCancellationHandler { try await tugas.receive() } onCancel: { tugas.cancel() }
            guard case .string(let s) = pesan else { return Isi(nil) }
            return Isi(try? JSONSerialization.jsonObject(with: Data(s.utf8)))
        } catch {
            try Task.checkCancellation()
            throw GagalAkun("Sambungan komentar \(label) terputus.", .jaringan)
        }
    }

    func tutup() { tugas.cancel(with: .goingAway, reason: nil) }
}

/// Mengumpulkan jumlah penonton dan komentar dari semua tujuan yang sedang tersiar.
/// Berjalan terpisah dari siarannya, jadi masalah di sini tidak pernah mengganggu siaran.
@MainActor
final class Pemantau {
    static let terbanyak = 200

    private(set) var ramai = Ramai() { didSet { if ramai != oldValue { berubah(ramai) } } }
    var berubah: (Ramai) -> Void = { _ in }
    var dilihat = true

    private let jedaUlang: Double
    private var kerja: [String: (siaran: String, tugas: Task<Void, Never>)] = [:]

    init(jedaUlang: Double = 5) { self.jedaUlang = jedaUlang }

    /// Siaran baru dimulai, jadi komentar lama dibuang.
    func mulai() {
        berhenti()
        ramai = Ramai()
    }

    /// Dipanggil setiap kali satu tujuan tersambung. Yang sudah dipantau tidak diulang.
    func tersiar(_ t: Tujuan, _ akun: PengelolaAkun) {
        if let lama = kerja[t.id] {
            if lama.siaran == t.idSiaran { return }
            lama.tugas.cancel()
            kerja[t.id] = nil
        }
        guard t.akun != nil, let l = akun.untuk(t.jenis) else { return }
        ubah(t.id) { $0 = PenontonTujuan() }
        kerja[t.id] = (t.idSiaran, Task { await pantau(t, l, akun.pemakaiToken(t.id)) })
    }

    private func pantau(_ t: Tujuan, _ l: Layanan, _ token: @escaping PemakaiToken) async {
        // Jawaban yang datang setelah tujuannya dilepas tidak boleh memunculkan angkanya lagi.
        let kabar = PendengarPenonton(
            dilihat: { self.dilihat },
            penonton: { n in if !Task.isCancelled { self.ubah(t.id) { $0.jumlah = n } } },
            komentar: { baru in if !Task.isCancelled { self.terima(baru) } },
            catatan: { s in if !Task.isCancelled { self.ubah(t.id) { $0.catatan = s } } })
        var jeda = jedaUlang
        var gagalBerturut = 0
        while !Task.isCancelled {
            let mulai = Date()
            do {
                try await l.pantau(t, token: token, kabar: kabar)
                return
            } catch let e as GagalAkun where !e.bolehDiulang {
                if !Task.isCancelled { ubah(t.id) { $0 = PenontonTujuan(catatan: e.pesan) } }
                return
            } catch {
                if Task.isCancelled { return }
            }
            // Sempat lancar lama, jadi ini gangguan baru dan boleh dicoba lagi dengan cepat.
            if Date().timeIntervalSince(mulai) > 60 {
                jeda = jedaUlang
                gagalBerturut = 0
            }
            gagalBerturut += 1
            // Angka lama jangan dibiarkan seolah-olah masih benar.
            if gagalBerturut > 1 { ubah(t.id) { $0 = PenontonTujuan(catatan: "Belum terbaca. Dicoba lagi otomatis.") } }
            try? await Task.sleep(nanoseconds: UInt64(jeda * 1_000_000_000))
            jeda = min(jeda * 2, jedaUlang * 12)
        }
    }

    private func terima(_ baru: [Komentar]) {
        // Setelah tersambung ulang, platform bisa mengirim komentar yang sama sekali lagi.
        var sudah = Set(ramai.komentar.map(\.id))
        let tambahan = baru.filter { sudah.insert($0.id).inserted }
        if !tambahan.isEmpty { ramai.komentar = Array((ramai.komentar + tambahan).suffix(Self.terbanyak)) }
    }

    private func ubah(_ id: String, _ f: (inout PenontonTujuan) -> Void) {
        var p = ramai.tujuan[id] ?? PenontonTujuan()
        f(&p)
        ramai.tujuan[id] = p
    }

    /// Satu tujuan berhenti, yang lain tetap dipantau.
    func lepas(_ id: String) {
        kerja.removeValue(forKey: id)?.tugas.cancel()
        ramai.tujuan[id] = nil
    }

    /// Komentar terakhir dibiarkan, supaya masih bisa dibaca setelah siaran selesai.
    func berhenti() {
        kerja.values.forEach { $0.tugas.cancel() }
        kerja = [:]
        ramai.tujuan = [:]
    }
}
