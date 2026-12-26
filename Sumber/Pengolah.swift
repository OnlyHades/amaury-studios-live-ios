import AVFoundation
import VideoToolbox

/// Memampatkan gambar menjadi H.264. Hasilnya dipakai bersama oleh semua tujuan dan rekaman.
final class PengolahVideo {
    var hasil: ((CMSampleBuffer) -> Void)?

    private let lebar: Int32
    private let tinggi: Int32
    private let fps: Int
    private var bitrate: Int
    private var sesi: VTCompressionSession?
    private var mintaUtuh = true
    private let kunci = NSLock()

    init(lebar: Int, tinggi: Int, fps: Int, bitrate: Int) {
        self.lebar = Int32(lebar)
        self.tinggi = Int32(tinggi)
        self.fps = fps
        self.bitrate = bitrate
    }

    deinit { tutup() }

    /// Mencoba membuka pengolah video. false berarti HP tidak mendukung ukuran ini.
    @discardableResult
    func siapkan() -> Bool {
        kunci.lock()
        defer { kunci.unlock() }
        return buka() != nil
    }

    private func buka() -> VTCompressionSession? {
        if let sesi { return sesi }
        var s: VTCompressionSession?
        let status = VTCompressionSessionCreate(
            allocator: nil, width: lebar, height: tinggi, codecType: kCMVideoCodecType_H264, encoderSpecification: nil,
            imageBufferAttributes: nil, compressedDataAllocator: nil, outputCallback: nil, refcon: nil, compressionSessionOut: &s)
        guard status == noErr, let s else {
            NSLog("Pengolah video tidak bisa dibuka (%d)", status)
            return nil
        }
        func atur(_ k: CFString, _ v: CFTypeRef) { VTSessionSetProperty(s, key: k, value: v) }
        atur(kVTCompressionPropertyKey_RealTime, kCFBooleanTrue)
        atur(kVTCompressionPropertyKey_ProfileLevel, kVTProfileLevel_H264_Main_AutoLevel)
        // Gambar tidak boleh saling mendahului, karena siaran langsung mengirimnya sesuai urutan waktu.
        atur(kVTCompressionPropertyKey_AllowFrameReordering, kCFBooleanFalse)
        // Jangan menahan gambar terlalu lama sebelum dikirim.
        atur(kVTCompressionPropertyKey_MaxFrameDelayCount, 3 as CFNumber)
        atur(kVTCompressionPropertyKey_MaxKeyFrameInterval, (fps * 2) as CFNumber)
        atur(kVTCompressionPropertyKey_MaxKeyFrameIntervalDuration, 2 as CFNumber)
        atur(kVTCompressionPropertyKey_ExpectedFrameRate, fps as CFNumber)
        terapkan(s)
        VTCompressionSessionPrepareToEncodeFrames(s)
        sesi = s
        mintaUtuh = true
        return s
    }

    private func terapkan(_ s: VTCompressionSession) {
        VTSessionSetProperty(s, key: kVTCompressionPropertyKey_AverageBitRate, value: bitrate as CFNumber)
        // Paling banyak 1,5 kali rata-rata dalam satu detik, supaya gambar ramai tidak membanjiri internet.
        VTSessionSetProperty(s, key: kVTCompressionPropertyKey_DataRateLimits, value: [bitrate * 3 / 16, 1] as CFArray)
    }

    func aturBitrate(_ b: Int) {
        kunci.lock()
        defer { kunci.unlock() }
        bitrate = b
        if let sesi { terapkan(sesi) }
    }

    func mintaGambarUtuh() {
        kunci.lock()
        mintaUtuh = true
        kunci.unlock()
    }

    func olah(_ gambar: CVPixelBuffer, waktu: CMTime) {
        kunci.lock()
        defer { kunci.unlock() }
        guard let s = buka() else { return }
        let khusus = mintaUtuh ? [kVTEncodeFrameOptionKey_ForceKeyFrame: true] as CFDictionary : nil
        mintaUtuh = false
        let status = VTCompressionSessionEncodeFrame(
            s, imageBuffer: gambar, presentationTimeStamp: waktu, duration: CMTime(value: 1, timescale: CMTimeScale(fps)),
            frameProperties: khusus, infoFlagsOut: nil) { [weak self] st, _, sb in
                guard st == noErr, let sb, CMSampleBufferDataIsReady(sb) else { return }
                self?.hasil?(sb)
            }
        // iOS menutup pengolah video saat aplikasi pindah ke latar belakang. Buka yang baru di gambar berikutnya.
        if status == kVTInvalidSessionErr {
            VTCompressionSessionInvalidate(s)
            sesi = nil
        }
    }

    func tutup() {
        kunci.lock()
        defer { kunci.unlock() }
        if let s = sesi { VTCompressionSessionInvalidate(s) }
        sesi = nil
    }
}

extension CMSampleBuffer {
    /// true jika gambar ini lengkap sendiri, bukan hanya berisi perubahan.
    var gambarUtuh: Bool {
        guard let a = CMSampleBufferGetSampleAttachmentsArray(self, createIfNecessary: false) as? [[CFString: Any]],
              let biasa = a.first?[kCMSampleAttachmentKey_NotSync] as? Bool else { return true }
        return !biasa
    }

    var isiMampat: Data? {
        guard let b = CMSampleBufferGetDataBuffer(self) else { return nil }
        let n = CMBlockBufferGetDataLength(b)
        var d = Data(count: n)
        let st = d.withUnsafeMutableBytes { CMBlockBufferCopyDataBytes(b, atOffset: 0, dataLength: n, destination: $0.baseAddress!) }
        return st == noErr ? d : nil
    }

    var avcC: Data? {
        guard let f = CMSampleBufferGetFormatDescription(self),
              let a = CMFormatDescriptionGetExtension(f, extensionKey: kCMFormatDescriptionExtension_SampleDescriptionExtensionAtoms) as? [String: Any]
        else { return nil }
        return a["avcC"] as? Data
    }
}

/// Memampatkan suara menjadi AAC 128 kbps, dua saluran, 44100 Hz.
final class PengolahSuara {
    static let laju = 44100.0
    static let format = AVAudioFormat(standardFormatWithSampleRate: laju, channels: 2)!
    /// Satu paket AAC selalu berisi 1024 contoh suara.
    static let sepaket = 1024
    /// Pengolah AAC menambahkan jeda sepanjang ini di awal.
    static let jedaAwal = 2112

    struct Paket {
        let isi: Data
        /// Letak awal paket ini dalam detik, dihitung dari awal suara yang baru saja dimasukkan.
        let geser: Double
    }

    private let pengubah: AVAudioConverter
    private let keluaran: AVAudioFormat
    private var masuk = 0
    private var keluar = 0

    init?() {
        guard let k = AVAudioFormat(settings: [
            AVFormatIDKey: kAudioFormatMPEG4AAC, AVSampleRateKey: Self.laju, AVNumberOfChannelsKey: 2
        ]), let p = AVAudioConverter(from: Self.format, to: k) else { return nil }
        p.bitRate = 128_000
        pengubah = p
        keluaran = k
    }

    func olah(_ pcm: AVAudioPCMBuffer) -> [Paket] {
        var sudah = false
        var hasil: [Paket] = []
        // Paket keluar beberapa saat setelah suaranya masuk, jadi waktunya dihitung dari jumlah contoh suara.
        defer { masuk += Int(pcm.frameLength) }
        while true {
            let b = AVAudioCompressedBuffer(format: keluaran, packetCapacity: 4, maximumPacketSize: pengubah.maximumOutputPacketSize)
            var salah: NSError?
            let st = pengubah.convert(to: b, error: &salah) { _, keadaan in
                if sudah {
                    keadaan.pointee = .noDataNow
                    return nil
                }
                sudah = true
                keadaan.pointee = .haveData
                return pcm
            }
            guard let paket = b.packetDescriptions else { return hasil }
            for i in 0..<Int(b.packetCount) {
                let p = paket[i]
                let geser = Double(keluar * Self.sepaket - Self.jedaAwal - masuk) / Self.laju
                keluar += 1
                hasil.append(Paket(isi: Data(bytes: b.data + Int(p.mStartOffset), count: Int(p.mDataByteSize)), geser: geser))
            }
            if st != .haveData || b.packetCount == 0 { return hasil }
        }
    }
}

/// Mencampur suara mikrofon dan suara aplikasi menjadi satu, dengan jam yang selalu jalan.
/// Kalau sumbernya diam atau terlambat, bagian itu diisi hening supaya siaran tidak putus.
final class PencampurSuara {
    enum Sumber: Int { case mik, dalam }

    /// Simpanan kecil supaya kiriman yang sedikit terlambat tidak terdengar putus-putus.
    static let simpanan = 0.1

    private final class Jalur {
        var kiri: [Float] = []
        var kanan: [Float] = []
        var berjalan = false
        var volume: Float = 1
        var pengubah: AVAudioConverter?
    }

    private let jalur = [Jalur(), Jalur()]
    private let kunci = NSLock()
    private var puncak: Float = 0

    func aturVolume(_ s: Sumber, _ v: Float) {
        kunci.lock()
        jalur[s.rawValue].volume = v
        kunci.unlock()
    }

    /// Suara paling keras sejak terakhir ditanya, 0 sampai 1.
    func ambilPuncak() -> Float {
        kunci.lock()
        defer {
            puncak = 0
            kunci.unlock()
        }
        return min(1, puncak)
    }

    func terima(_ s: Sumber, _ masuk: AVAudioPCMBuffer) {
        guard masuk.frameLength > 0 else { return }
        kunci.lock()
        defer { kunci.unlock() }
        let j = jalur[s.rawValue]
        if j.pengubah?.inputFormat != masuk.format {
            j.pengubah = AVAudioConverter(from: masuk.format, to: PengolahSuara.format)
        }
        let muat = AVAudioFrameCount(Double(masuk.frameLength) * PengolahSuara.laju / masuk.format.sampleRate) + 256
        guard let p = j.pengubah, let hasil = AVAudioPCMBuffer(pcmFormat: PengolahSuara.format, frameCapacity: muat) else { return }
        var sudah = false
        var salah: NSError?
        p.convert(to: hasil, error: &salah) { _, keadaan in
            if sudah {
                keadaan.pointee = .noDataNow
                return nil
            }
            sudah = true
            keadaan.pointee = .haveData
            return masuk
        }
        guard let d = hasil.floatChannelData else { return }
        let n = Int(hasil.frameLength)
        j.kiri.append(contentsOf: UnsafeBufferPointer(start: d[0], count: n))
        j.kanan.append(contentsOf: UnsafeBufferPointer(start: d[1], count: n))
        // Jam sumber bisa lebih cepat dari jam siaran. Kelebihannya dibuang supaya suara tidak makin tertinggal.
        let lebih = j.kiri.count - Int(PengolahSuara.laju * 0.5)
        if lebih > 0 {
            let buang = lebih + Int(PengolahSuara.laju * 0.35)
            j.kiri.removeFirst(buang)
            j.kanan.removeFirst(buang)
        }
    }

    func terima(_ s: Sumber, _ sb: CMSampleBuffer) {
        guard let f = CMSampleBufferGetFormatDescription(sb) else { return }
        let n = CMSampleBufferGetNumSamples(sb)
        let format = AVAudioFormat(cmAudioFormatDescription: f)
        guard n > 0, let b = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(n)) else { return }
        b.frameLength = AVAudioFrameCount(n)
        guard CMSampleBufferCopyPCMDataIntoAudioBufferList(sb, at: 0, frameCount: Int32(n), into: b.mutableAudioBufferList) == noErr else { return }
        terima(s, b)
    }

    /// `tertinggal` adalah berapa detik yang lalu suara ini seharusnya ditarik. Lebih dari nol kalau HP sempat tersendat.
    func tarik(_ n: Int, tertinggal: Double = 0) -> AVAudioPCMBuffer? {
        guard let hasil = AVAudioPCMBuffer(pcmFormat: PengolahSuara.format, frameCapacity: AVAudioFrameCount(n)),
              let d = hasil.floatChannelData else { return nil }
        hasil.frameLength = AVAudioFrameCount(n)
        for c in 0..<2 { d[c].update(repeating: 0, count: n) }
        kunci.lock()
        defer { kunci.unlock() }
        let pas = Int(PengolahSuara.laju * (Self.simpanan + tertinggal))
        for j in jalur {
            let lebih = j.kiri.count - pas
            // Mulai tepat dari `simpanan` yang lalu, karena waktu suara dihitung dari situ.
            // Diluruskan lagi kalau jam sumbernya lama-lama lebih cepat dari jam HP.
            if j.berjalan ? lebih > Int(PengolahSuara.laju * 0.15) : lebih >= 0 {
                j.kiri.removeFirst(lebih)
                j.kanan.removeFirst(lebih)
                j.berjalan = true
            }
            guard j.berjalan else { continue }
            let ada = min(n, j.kiri.count)
            for i in 0..<ada {
                d[0][i] += j.kiri[i] * j.volume
                d[1][i] += j.kanan[i] * j.volume
            }
            j.kiri.removeFirst(ada)
            j.kanan.removeFirst(ada)
            if ada < n { j.berjalan = false }
        }
        for c in 0..<2 {
            for i in 0..<n {
                let v = max(-1, min(1, d[c][i]))
                d[c][i] = v
                puncak = max(puncak, abs(v))
            }
        }
        return hasil
    }
}

/// Menyimpan siaran ke berkas MP4 tanpa memampatkan gambarnya dua kali.
final class Perekam {
    let berkas: URL
    private let penulis: AVAssetWriter
    private var video: AVAssetWriterInput?
    private let suara: AVAssetWriterInput
    private let antrean = DispatchQueue(label: "perekam")
    private var mulai = false
    #if DEBUG
    static var awalUji = 0.0
    #endif

    init?(berkas: URL) {
        guard let p = try? AVAssetWriter(outputURL: berkas, fileType: .mp4) else { return nil }
        self.berkas = berkas
        penulis = p
        suara = AVAssetWriterInput(mediaType: .audio, outputSettings: [
            AVFormatIDKey: kAudioFormatMPEG4AAC, AVSampleRateKey: PengolahSuara.laju, AVNumberOfChannelsKey: 2, AVEncoderBitRateKey: 128_000
        ])
        suara.expectsMediaDataInRealTime = true
    }

    func tambahVideo(_ sb: CMSampleBuffer) {
        antrean.async {
            if !self.mulai {
                guard sb.gambarUtuh else { return }
                let v = AVAssetWriterInput(mediaType: .video, outputSettings: nil, sourceFormatHint: CMSampleBufferGetFormatDescription(sb))
                v.expectsMediaDataInRealTime = true
                self.penulis.add(v)
                self.penulis.add(self.suara)
                guard self.penulis.startWriting() else { return }
                self.penulis.startSession(atSourceTime: CMSampleBufferGetPresentationTimeStamp(sb))
                #if DEBUG
                Self.awalUji = CMSampleBufferGetPresentationTimeStamp(sb).seconds
                #endif
                self.video = v
                self.mulai = true
            }
            if let v = self.video, v.isReadyForMoreMediaData { v.append(sb) }
        }
    }

    func tambahSuara(_ pcm: AVAudioPCMBuffer, waktu: CMTime) {
        antrean.async {
            guard self.mulai, self.suara.isReadyForMoreMediaData, let sb = Self.sampel(pcm, waktu) else { return }
            self.suara.append(sb)
        }
    }

    /// Hasilnya nil jika tidak ada yang sempat terekam.
    func selesai(_ kabar: @escaping (URL?) -> Void) {
        antrean.async {
            guard self.mulai, self.penulis.status == .writing else { return kabar(nil) }
            self.video?.markAsFinished()
            self.suara.markAsFinished()
            self.penulis.finishWriting { kabar(self.penulis.status == .completed ? self.berkas : nil) }
        }
    }

    private static func sampel(_ pcm: AVAudioPCMBuffer, _ waktu: CMTime) -> CMSampleBuffer? {
        var t = CMSampleTimingInfo(
            duration: CMTime(value: 1, timescale: CMTimeScale(PengolahSuara.laju)), presentationTimeStamp: waktu, decodeTimeStamp: .invalid)
        var sb: CMSampleBuffer?
        guard CMSampleBufferCreate(
            allocator: nil, dataBuffer: nil, dataReady: false, makeDataReadyCallback: nil, refcon: nil,
            formatDescription: pcm.format.formatDescription, sampleCount: CMItemCount(pcm.frameLength), sampleTimingEntryCount: 1,
            sampleTimingArray: &t, sampleSizeEntryCount: 0, sampleSizeArray: nil, sampleBufferOut: &sb) == noErr, let sb,
            CMSampleBufferSetDataBufferFromAudioBufferList(
                sb, blockBufferAllocator: nil, blockBufferMemoryAllocator: nil, flags: 0, bufferList: pcm.audioBufferList) == noErr
        else { return nil }
        return sb
    }
}
