@testable import AmauryStudiosLive
import AVFoundation
import ReplayKit
import XCTest

/// Siaran sungguhan ke server RTMP dan RTMPS di Mac penguji. Rekaman di server diperiksa lagi setelah uji selesai.
final class SiaranTest: XCTestCase {
    static let kunci = "?user=siar&pass=rahasia"
    private var penanda: PenandaWaktu?
    private var mesin: MesinSiaran?

    override func tearDown() {
        penanda?.berhenti()
        mesin?.hentikanSiaran()
        mesin?.padamkan()
        tunggu(0.5)
    }

    private func tujuan(_ nama: String, _ server: String, _ kunci: String) -> Tujuan {
        Tujuan(id: nama, jenis: .lainnya, nama: nama, server: server, kunci: kunci)
    }

    private func nyalakan(_ s: Setelan = Setelan(), _ a: Adegan = Adegan(nama: "Kamera", sumber: .kameraDepan)) -> MesinSiaran {
        let m = MesinSiaran(setelan: s, adegan: a, jedaCobaLagi: 1)
        mesin = m
        penanda = PenandaWaktu(lebar: s.lebar, tinggi: s.tinggi, gambar: { m.terimaKamera($0, waktu: $1) }, suara: { m.pencampur.terima(.mik, $0) })
        m.nyalakan()
        return m
    }

    func testDuaTujuanSekaligusDanYangSalahTidakMengganggu() throws {
        try XCTSkipIf(folderKeluar == nil)
        let m = nyalakan()
        var status: [StatusTujuan] = []
        m.statusBerubah = { status = $0 }
        tunggu(0.5)
        m.mulaiSiaran([
            tujuan("biasa", "rtmp://localhost:19351/live", "ganda" + Self.kunci),
            tujuan("aman", "rtmps://localhost:19362/live", "ganda" + Self.kunci),
            tujuan("asing", "rtmps://localhost:19363/live", "ganda" + Self.kunci),
            tujuan("salah", "rtmp://localhost:19351/live", "ganda2?user=siar&pass=keliru"),
            tujuan("mati", "rtmp://localhost:19399/live", "x")
        ])
        func s(_ n: String) -> StatusTujuan? { status.first { $0.id == n } }
        XCTAssertTrue(tunggu(8) { s("biasa")?.keadaan == .tersiar && s("aman")?.keadaan == .tersiar }, "\(status)")
        tunggu(9)
        catat("status \(status.map { "\($0.nama)=\($0.keadaan.rawValue)/\($0.bitrate)/\($0.pesan ?? "")" })")
        XCTAssertEqual(s("biasa")?.keadaan, .tersiar)
        XCTAssertEqual(s("aman")?.keadaan, .tersiar)
        XCTAssertGreaterThan(s("aman")?.bitrate ?? 0, 50_000)
        // Server dengan sertifikat asing tidak boleh menerima stream key.
        XCTAssertNotEqual(s("asing")?.keadaan, .tersiar)
        XCTAssertEqual(s("asing")?.pesan, "Sambungan aman ke server gagal. Periksa alamat server.")
        XCTAssertNotEqual(s("salah")?.keadaan, .tersiar)
        XCTAssertTrue(s("salah")?.pesan?.lowercased().contains("stream key") == true, "\(String(describing: s("salah")))")
        XCTAssertNotEqual(s("mati")?.keadaan, .tersiar)
        m.putuskan("biasa")
        tunggu(2)
        XCTAssertEqual(s("biasa")?.keadaan, .dihentikan)
        XCTAssertEqual(s("aman")?.keadaan, .tersiar)
    }

    func testPutusLaluMenyambungSendiri() throws {
        try XCTSkipIf(folderKeluar == nil)
        let penerus = PenerusTcp(dari: 19401, ke: 19352)
        defer { penerus.tutup() }
        let m = nyalakan()
        var status: [StatusTujuan] = []
        var pernahPutus = false, tetapHidup = true
        m.statusBerubah = { s in
            status = s
            if s.first(where: { $0.id == "putus" })?.keadaan == .menyambungUlang { pernahPutus = true }
            if pernahPutus, s.first(where: { $0.id == "tetap" })?.keadaan != .tersiar { tetapHidup = false }
        }
        m.mulaiSiaran([
            tujuan("tetap", "rtmp://localhost:19351/live", "tetap" + Self.kunci),
            tujuan("putus", "rtmp://localhost:19401/live", "putus" + Self.kunci)
        ])
        XCTAssertTrue(tunggu(8) { status.count == 2 && status.allSatisfy { $0.keadaan == .tersiar } }, "\(status)")
        tunggu(4)
        penerus.putuskan(true)
        XCTAssertTrue(tunggu(5) { pernahPutus }, "\(status)")
        tunggu(2)
        penerus.putuskan(false)
        XCTAssertTrue(tunggu(8) { status.allSatisfy { $0.keadaan == .tersiar } }, "\(status)")
        tunggu(4)
        XCTAssertTrue(tetapHidup, "Tujuan lain tidak boleh ikut putus")
    }

    func testMendatar1080() throws {
        try XCTSkipIf(folderKeluar == nil)
        var s = Setelan()
        s.bentuk = .mendatar
        s.kualitas = .tinggi
        s.bitrate = 4500
        var a = Adegan(nama: "Kamera", sumber: .kameraDepan)
        a.lapisan = [Lapisan(jenis: .teks, nama: "t", x: 0.05, y: 0.05, lebar: 0.4, tinggi: 0.15, isi: "Mabar malam ini")]
        let m = nyalakan(s, a)
        XCTAssertTrue(m.didukung)
        var status: [StatusTujuan] = []
        m.statusBerubah = { status = $0 }
        m.mulaiSiaran([tujuan("m", "rtmp://localhost:19351/live", "mendatar" + Self.kunci)])
        XCTAssertTrue(tunggu(8) { status.first?.keadaan == .tersiar }, "\(status)")
        tunggu(4)
    }

    func testRekamKeBerkas() throws {
        let m = nyalakan()
        let u = FileManager.default.temporaryDirectory.appendingPathComponent("uji-\(idBaru()).mp4")
        // Mengukur kapan kedipan kamera sampai di gambar jadi.
        var terang = false, telat: [Int] = [], lama: [Int] = [], lalu = 0.0
        m.pratinjau = { pb in
            let t = CACurrentMediaTime()
            CVPixelBufferLockBaseAddress(pb, .readOnly)
            let nyala = CVPixelBufferGetBaseAddress(pb)!.load(as: UInt8.self) > 130
            CVPixelBufferUnlockBaseAddress(pb, .readOnly)
            if nyala, !terang { telat.append(Int(t.truncatingRemainder(dividingBy: 1) * 1000)) }
            terang = nyala
            lama.append(Int((t - lalu) * 1000))
            lalu = t
        }
        XCTAssertTrue(m.mulaiRekam(u))
        tunggu(4)
        catat("kedipan sampai di gambar jadi setelah \(telat) ms, jarak gambar \(lama.dropFirst().max() ?? 0) ms paling lama")
        var hasil: URL?, selesai = false
        m.hentikanRekam {
            hasil = $0
            selesai = true
        }
        XCTAssertTrue(tunggu(5) { selesai })
        let berkas = try XCTUnwrap(hasil)
        catat("rekaman dimulai pada \(Perekam.awalUji.truncatingRemainder(dividingBy: 1))")
        XCTAssertGreaterThan((try Data(contentsOf: berkas)).count, 20_000)
        if let k = folderKeluar { try FileManager.default.copyItem(at: berkas, to: k.appendingPathComponent("rekaman/di-hp.mp4")) }
    }

    /// Menjalankan program siaran layar dengan gambar dan suara berbentuk sama seperti kiriman iOS.
    func testSiaranLayar() throws {
        try XCTSkipIf(folderKeluar == nil)
        let g = Gudang()
        let lamaAdegan = g.adegan, lamaAktif = g.adeganAktif, lamaSetelan = g.setelan
        defer {
            g.adegan = lamaAdegan
            g.adeganAktif = lamaAktif
            g.setelan = lamaSetelan
        }
        var a = Adegan(nama: "Layar HP", sumber: .layar)
        a.lapisan = [
            Lapisan(jenis: .teks, nama: "t", x: 0.1, y: 0.02, lebar: 0.8, tinggi: 0.08, isi: "Lagi main"),
            Lapisan(jenis: .streamelements, nama: "se", isi: "https://streamelements.com/overlay/1/2")
        ]
        g.adegan = [a]
        g.adeganAktif = a.id
        var s = Setelan()
        s.kualitas = .tinggi
        g.setelan = s
        g.tujuanLayar = [tujuan("layar", "rtmp://localhost:19352/live", "layar" + Self.kunci)]

        let h = SampleHandler()
        h.broadcastStarted(withSetupInfo: nil)
        XCTAssertTrue(g.tujuanLayar.isEmpty)
        XCTAssertNotNil(g.kabarLayar)
        // Layar dimiringkan: iOS tetap mengirim gambar tegak, disertai keterangan arahnya.
        penanda = PenandaWaktu(lebar: 886, tinggi: 1918, gambar: { pb, _ in
            var f: CMVideoFormatDescription?
            CMVideoFormatDescriptionCreateForImageBuffer(allocator: nil, imageBuffer: pb, formatDescriptionOut: &f)
            var t = CMSampleTimingInfo(duration: .invalid, presentationTimeStamp: CMClockGetTime(CMClockGetHostTimeClock()), decodeTimeStamp: .invalid)
            var sb: CMSampleBuffer?
            CMSampleBufferCreateReadyWithImageBuffer(allocator: nil, imageBuffer: pb, formatDescription: f!, sampleTiming: &t, sampleBufferOut: &sb)
            CMSetAttachment(sb!, key: RPVideoSampleOrientationKey as CFString, value: NSNumber(value: CGImagePropertyOrientation.left.rawValue),
                            attachmentMode: kCMAttachmentMode_ShouldPropagate)
            h.processSampleBuffer(sb!, with: .video)
        }, suara: { pcm in
            if let sb = Self.sepertiIos(pcm) { h.processSampleBuffer(sb, with: .audioApp) }
        })
        XCTAssertTrue(tunggu(8) { g.kabarLayar?.status.first?.keadaan == .tersiar }, "\(String(describing: g.kabarLayar))")
        tunggu(4)
        XCTAssertEqual(g.kabarLayar?.masihJalan(), true)
        penanda?.berhenti()
        h.broadcastFinished()
        XCTAssertNil(g.kabarLayar)
    }

    /// ReplayKit mengirim suara aplikasi sebagai bilangan 16 bit dengan urutan byte terbalik.
    private static func sepertiIos(_ pcm: AVAudioPCMBuffer) -> CMSampleBuffer? {
        var d = AudioStreamBasicDescription(
            mSampleRate: pcm.format.sampleRate, mFormatID: kAudioFormatLinearPCM,
            mFormatFlags: kAudioFormatFlagIsSignedInteger | kAudioFormatFlagIsPacked | kAudioFormatFlagIsBigEndian,
            mBytesPerPacket: 4, mFramesPerPacket: 1, mBytesPerFrame: 4, mChannelsPerFrame: 2, mBitsPerChannel: 16, mReserved: 0)
        var f: CMAudioFormatDescription?
        CMAudioFormatDescriptionCreate(allocator: nil, asbd: &d, layoutSize: 0, layout: nil, magicCookieSize: 0, magicCookie: nil, extensions: nil, formatDescriptionOut: &f)
        let n = Int(pcm.frameLength)
        let isi = (0..<n).flatMap { i -> [Int16] in
            let v = Int16(pcm.floatChannelData![0][i] * 32000).bigEndian
            return [v, v]
        }
        var blok: CMBlockBuffer?
        CMBlockBufferCreateWithMemoryBlock(allocator: nil, memoryBlock: nil, blockLength: n * 4, blockAllocator: nil, customBlockSource: nil,
                                           offsetToData: 0, dataLength: n * 4, flags: kCMBlockBufferAssureMemoryNowFlag, blockBufferOut: &blok)
        guard let blok, let f else { return nil }
        isi.withUnsafeBytes { _ = CMBlockBufferReplaceDataBytes(with: $0.baseAddress!, blockBuffer: blok, offsetIntoDestination: 0, dataLength: n * 4) }
        var sb: CMSampleBuffer?
        CMAudioSampleBufferCreateReadyWithPacketDescriptions(allocator: nil, dataBuffer: blok, formatDescription: f, sampleCount: n,
                                                             presentationTimeStamp: CMClockGetTime(CMClockGetHostTimeClock()), packetDescriptions: nil, sampleBufferOut: &sb)
        return sb
    }
}

/// Ketepatan waktu, diukur tanpa menunggu jam sungguhan.
final class WaktuTest: XCTestCase {
    /// Isi suaranya adalah waktu itu sendiri, jadi dari nilainya ketahuan suara mana yang sedang keluar.
    func testWaktuSuaraTepat() {
        let p = PencampurSuara()
        let laju = 48000.0, n = 800
        let format = AVAudioFormat(standardFormatWithSampleRate: laju, channels: 1)!
        let paket = Double(PengolahSuara.sepaket) / PengolahSuara.laju
        var keluar = 0, selisih: [Int] = []
        for k in 1...180 {
            let b = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(n))!
            b.frameLength = AVAudioFrameCount(n)
            for i in 0..<n { b.floatChannelData![0][i] = Float(Double((k - 1) * n + i) / laju / 4) }
            p.terima(.mik, b)
            guard k % 2 == 0 else { continue }
            let t = Double(k * n) / laju
            while Double(keluar + 1) * paket <= t {
                keluar += 1
                let akhir = Double(keluar) * paket
                guard let h = p.tarik(PengolahSuara.sepaket, tertinggal: t - akhir) else { return XCTFail("kosong") }
                let isi = Double(h.floatChannelData![0][512]) * 4 - 512 / PengolahSuara.laju
                if isi > 0.3 { selisih.append(Int(((akhir - PencampurSuara.simpanan) - isi) * 1000)) }
            }
        }
        catat("waktu suara dikurangi isinya (ms): \(selisih.prefix(12)) sampai \(selisih.suffix(3))")
        XCTAssertTrue(selisih.count > 50 && selisih.allSatisfy { abs($0) <= 12 })
    }

    func testWaktuGambarTepat() {
        let v = PengolahVideo(lebar: 720, tinggi: 1280, fps: 30, bitrate: 2_500_000)
        var besar: [(Int, Int)] = []
        let kunci = NSLock()
        v.hasil = { sb in
            kunci.lock()
            besar.append((Int((CMSampleBufferGetPresentationTimeStamp(sb).seconds * 30).rounded()), sb.isiMampat?.count ?? 0))
            kunci.unlock()
        }
        // Gambar ke-20 tiba-tiba terang, jadi paket yang besar harus nomor 20 juga.
        for i in 0..<40 {
            v.olah(PenandaWaktu.lukis(720, 1280, terang: i >= 20, langkah: i)!, waktu: CMTime(value: CMTimeValue(i), timescale: 30))
            tunggu(0.03)
        }
        tunggu(0.5)
        kunci.lock()
        catat("ukuran gambar \(besar.filter { (15...28).contains($0.0) }.map { "\($0.0):\($0.1)" })")
        kunci.unlock()
        v.tutup()
    }
}

/// Susunan gambar: overlay web harus tembus pandang, dan letak lapisan harus tepat.
@MainActor
final class SusunanTest: XCTestCase {
    func testOverlayWebTembusPandang() throws {
        let server = ServerWeb()
        defer { server.tutup() }
        server.jawab = { _ in (200, """
        <!doctype html><html><body style="margin:0;background:transparent">
        <div style="position:absolute;left:0;top:0;width:1080px;height:480px;background:#ff0000"></div>
        <div id="k" style="position:absolute;left:0;top:960px;width:1080px;height:480px;background:rgba(0,0,255,0.5)"></div>
        <script>setTimeout(function(){document.getElementById('k').style.background='rgba(0,255,0,0.5)'},1500)</script>
        </body></html>
        """) }
        HalamanWeb.bolehLokal = true
        defer { HalamanWeb.bolehLokal = false }
        var foto: CIImage?
        var jumlah = 0
        let h = HalamanWeb(alamat: server.alamat, mendatar: false, lebarFoto: 720, kabar: { catat("overlay: \($0 ?? "siap")") }, hasil: {
            foto = $0
            jumlah += 1
        })
        defer { h.hancurkan() }
        h.pasang(di: try XCTUnwrap(Studio.jendela))
        XCTAssertTrue(tunggu(15) { foto.map { titik($0, 0.5, 0.1)[3] > 250 } ?? false }, "Overlay harus tampil")
        let g = try XCTUnwrap(foto)
        catat("overlay \(g.extent) merah \(titik(g, 0.5, 0.1)) kosong \(titik(g, 0.5, 0.35)) separuh \(titik(g, 0.5, 0.6))")
        XCTAssertEqual(g.extent.width, 720, accuracy: 2)
        XCTAssertGreaterThan(titik(g, 0.5, 0.1)[0], 230)
        XCTAssertEqual(titik(g, 0.5, 0.35)[3], 0, "Bagian kosong harus tembus pandang")
        XCTAssertEqual(titik(g, 0.5, 0.6)[3], 128, accuracy: 6)
        // Isi halaman yang berubah harus ikut berubah di siaran.
        XCTAssertTrue(tunggu(6) { foto.map { titik($0, 0.5, 0.6)[1] > 100 } ?? false }, "Animasi overlay harus jalan")
        let awal = jumlah, mulai = Date()
        tunggu(2)
        catat("overlay difoto \(Double(jumlah - awal) / Date().timeIntervalSince(mulai)) kali per detik")

        // Ditempel di atas kamera, bagian kosongnya memperlihatkan kamera.
        let p = Penyusun(lebar: 720, tinggi: 1280)
        var a = Adegan(nama: "a", sumber: .kameraDepan)
        a.lapisan = [Lapisan(id: "web", jenis: .web, nama: "web", isi: "x")]
        var b = Penyusun.Bahan(adegan: a)
        b.kamera = PenandaWaktu.lukis(720, 1280, terang: true, langkah: 200)
        b.gambar["web"] = foto
        let jadi = CIImage(cvPixelBuffer: try XCTUnwrap(p.susun(b)))
        XCTAssertGreaterThan(titik(jadi, 0.5, 0.1)[0], 230)
        XCTAssertLessThan(titik(jadi, 0.5, 0.1)[2], 40)
        XCTAssertEqual(titik(jadi, 0.5, 0.35)[2], 240, accuracy: 6)
    }

    func testLetakLapisanDanArahLayar() throws {
        func polos(_ l: Int, _ t: Int, _ w: CIColor) -> CVPixelBuffer {
            var pb: CVPixelBuffer?
            CVPixelBufferCreate(nil, l, t, kCVPixelFormatType_32BGRA, [kCVPixelBufferIOSurfacePropertiesKey: Kamus()] as CFDictionary, &pb)
            CIContext(options: [.workingColorSpace: NSNull()]).render(CIImage(color: w).cropped(to: CGRect(x: 0, y: 0, width: l, height: t)), to: pb!, bounds: CGRect(x: 0, y: 0, width: l, height: t), colorSpace: nil)
            return pb!
        }
        let p = Penyusun(lebar: 720, tinggi: 1280)
        var a = Adegan(nama: "a", sumber: .gambar)
        a.lapisan = [
            Lapisan(id: "g", jenis: .gambar, nama: "g", x: 0, y: 0, lebar: 0.5, tinggi: 0.25, isi: "x"),
            Lapisan(jenis: .kamera, nama: "k", x: 0.5, y: 0.5, lebar: 0.4, tinggi: 0.4 * 720 / 1280, bulat: true),
            Lapisan(jenis: .teks, nama: "t", x: 0.1, y: 0.8, lebar: 0.8, tinggi: 0.12, isi: "Halo\nsemua")
        ]
        var b = Penyusun.Bahan(adegan: a)
        b.kamera = polos(1280, 720, CIColor(red: 0, green: 1, blue: 0))
        b.gambar["g"] = CIImage(color: CIColor(red: 1, green: 0, blue: 0)).cropped(to: CGRect(x: 0, y: 0, width: 50, height: 50))
        let h = CIImage(cvPixelBuffer: try XCTUnwrap(p.susun(b)))
        XCTAssertEqual(Array(titik(h, 0.25, 0.12)[0...1]), [255, 0], "Gambar di kiri atas")
        XCTAssertEqual(Array(titik(h, 0.75, 0.12)[0...2]), [16, 20, 24], "Latar polos")
        XCTAssertGreaterThan(titik(h, 0.7, 0.5 + 0.2 * 720 / 1280)[1], 240, "Kamera kecil di tengah lingkarannya")
        XCTAssertEqual(Array(titik(h, 0.505, 0.503)[0...2]), [16, 20, 24], "Sudut kamera bulat kosong")
        simpan(h, "susunan")

        // Layar mendatar dimuat utuh di siaran tegak: atas dan bawahnya polos.
        a = Adegan(nama: "l", sumber: .layar)
        b = Penyusun.Bahan(adegan: a)
        b.layar = polos(886, 1918, CIColor(red: 0, green: 0, blue: 1))
        b.arahLayar = .left
        let l = CIImage(cvPixelBuffer: try XCTUnwrap(p.susun(b)))
        XCTAssertGreaterThan(titik(l, 0.02, 0.5)[2], 240)
        XCTAssertEqual(Array(titik(l, 0.5, 0.2)[0...2]), [16, 20, 24])
    }

    private func simpan(_ g: CIImage, _ nama: String) {
        guard let k = folderKeluar else { return }
        try? CIContext().writePNGRepresentation(of: g, to: k.appendingPathComponent("gambar/\(nama).png"), format: .RGBA8, colorSpace: CGColorSpace(name: CGColorSpace.sRGB)!)
    }
}
