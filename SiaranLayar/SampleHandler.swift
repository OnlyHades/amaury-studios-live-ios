import CoreImage
import CoreMedia
import ReplayKit
#if UJI
@testable import AmauryStudiosLive
#endif

/// Menyiarkan layar HP, termasuk saat pengguna membuka game.
///
/// iOS menjalankannya sebagai program terpisah dengan memori sekitar 50 MB. Karena itu teks dan gambar
/// tetap tampil, tetapi halaman web seperti overlay StreamElements tidak bisa.
final class SampleHandler: RPBroadcastSampleHandler {
    private var mesin: MesinSiaran?
    private let gudang = Gudang()
    private var status: [StatusTujuan] = []
    private var mulai = Date()

    override func broadcastStarted(withSetupInfo setupInfo: [String: NSObject]?) {
        let tujuan = gudang.tujuanLayar
        guard !tujuan.isEmpty else {
            return akhiri("Buka Amaury Studio's Live, pilih adegan Layar HP, lalu tekan Mulai siaran.")
        }
        // Kabar pertama ditulis sebelum titipannya diambil, supaya aplikasi tidak mengira siarannya batal.
        mulai = Date()
        gudang.kabarLayar = KabarLayar(mulai: mulai, diperbarui: mulai, status: [], target: gudang.setelan.bitrate * 1000)
        gudang.tujuanLayar = []
        let semua = gudang.adegan
        var adegan = semua.first { $0.id == gudang.adeganAktif && $0.sumber == .layar } ?? Adegan(nama: "Layar HP", sumber: .layar)
        adegan.lapisan.removeAll { $0.jenis.halamanWeb || $0.jenis == .kamera }

        let m = MesinSiaran(setelan: gudang.setelan.untukLayar, adegan: adegan)
        for l in adegan.lapisan where l.jenis == .gambar {
            m.pasang(Gudang.bukaGambar(l.isi, sisi: 1280), untuk: l.id)
        }
        aturVolume(m)
        m.statusBerubah = { [weak self] s in
            guard let self else { return }
            self.status = s
            if !s.isEmpty, s.allSatisfy({ $0.keadaan == .gagal }) {
                self.akhiri(s.map { "\($0.nama): \($0.pesan ?? "gagal")" }.joined(separator: "\n"))
            }
        }
        m.tiapDetik = { [weak self] target, _ in
            guard let self, let m = self.mesin else { return }
            if self.gudang.hentikanLayar {
                self.gudang.hentikanLayar = false
                return self.akhiri("Siaran sudah dihentikan dari aplikasi.")
            }
            // Volume boleh diubah dari aplikasi selama siaran layar berjalan.
            self.aturVolume(m)
            self.gudang.kabarLayar = KabarLayar(mulai: self.mulai, diperbarui: Date(), status: self.status, target: target)
        }
        mesin = m
        m.nyalakan()
        m.mulaiSiaran(tujuan)
    }

    override func broadcastFinished() { bereskan() }

    private func bereskan() {
        gudang.kabarLayar = nil
        guard let m = mesin else { return }
        mesin = nil
        m.hentikanSiaran()
        m.padamkan()
        // Beri waktu sebentar supaya kabar "siaran selesai" sampai ke server.
        Thread.sleep(forTimeInterval: 0.6)
    }

    private func aturVolume(_ m: MesinSiaran) {
        let suara = gudang.suara
        m.pencampur.aturVolume(.mik, suara.mikBisu ? 0 : Float(suara.mik) / 100)
        m.pencampur.aturVolume(.dalam, Float(suara.dalam) / 100)
    }

    override func processSampleBuffer(_ sampleBuffer: CMSampleBuffer, with sampleBufferType: RPSampleBufferType) {
        switch sampleBufferType {
        case .video:
            guard let g = CMSampleBufferGetImageBuffer(sampleBuffer) else { return }
            let arah = (CMGetAttachment(sampleBuffer, key: RPVideoSampleOrientationKey as CFString, attachmentModeOut: nil) as? NSNumber)
                .flatMap { CGImagePropertyOrientation(rawValue: $0.uint32Value) } ?? .up
            mesin?.terimaLayar(g, arah: arah, waktu: CMSampleBufferGetPresentationTimeStamp(sampleBuffer).seconds)
        case .audioApp: mesin?.pencampur.terima(.dalam, sampleBuffer)
        case .audioMic: mesin?.pencampur.terima(.mik, sampleBuffer)
        @unknown default: break
        }
    }

    private func akhiri(_ pesan: String) {
        bereskan()
        finishBroadcastWithError(NSError(domain: "AmauryStudiosLive", code: 1, userInfo: [NSLocalizedDescriptionKey: pesan]))
    }
}
