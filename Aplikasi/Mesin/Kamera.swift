import AVFoundation
import CoreImage
import UIKit

/// Kamera dan mikrofon HP.
///
/// Keduanya dipisah, karena iOS mematikan kamera saat aplikasi ditinggal, sedangkan mikrofon boleh tetap jalan.
final class Kamera: NSObject {
    /// Gambar dan saat ditangkapnya. Dipanggil di antrean kamera. nil berarti kameranya sedang tidak ada.
    var gambar: ((CVPixelBuffer?, Double?) -> Void)?
    var suara: ((CMSampleBuffer) -> Void)?
    /// Dipanggil di thread utama.
    var masalah: ((String) -> Void)?

    private let antrean = DispatchQueue(label: "kamera", qos: .userInteractive)
    private let sesiGambar = AVCaptureSession()
    private let sesiSuara = AVCaptureSession()
    private let keluaranGambar = AVCaptureVideoDataOutput()
    private let keluaranSuara = AVCaptureAudioDataOutput()
    private var terpasang = ""
    private var tiruan: KameraTiruan?

    override init() {
        super.init()
        keluaranGambar.videoSettings = [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange]
        keluaranGambar.alwaysDiscardsLateVideoFrames = true
        keluaranGambar.setSampleBufferDelegate(self, queue: antrean)
        keluaranSuara.setSampleBufferDelegate(self, queue: antrean)
        // Pengaturan suara dipegang aplikasi, supaya bunyi overlay tetap terdengar selagi mikrofon jalan.
        sesiSuara.automaticallyConfiguresApplicationAudioSession = false
    }

    /// `sisi` nil berarti kamera dimatikan.
    func pakai(_ sisi: AVCaptureDevice.Position?, _ s: Setelan) {
        antrean.async { self.pasang(sisi, s) }
    }

    private func pasang(_ sisi: AVCaptureDevice.Position?, _ s: Setelan) {
        let tanda = sisi.map { "\($0.rawValue)-\(s.lebar)x\(s.tinggi)-\(s.fps)" } ?? ""
        if tanda == terpasang {
            if sisi != nil, tiruan == nil, !sesiGambar.isRunning { sesiGambar.startRunning() }
            return
        }
        terpasang = tanda
        tiruan?.berhenti()
        tiruan = nil
        if sesiGambar.isRunning { sesiGambar.stopRunning() }
        gambar?(nil, nil)
        guard let sisi else { return }
        guard let alat = AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: sisi) else {
            #if targetEnvironment(simulator)
            tiruan = KameraTiruan(lebar: s.lebar, tinggi: s.tinggi, depan: sisi == .front) { [weak self] in self?.gambar?($0, CACurrentMediaTime()) }
            #else
            kabari("Kamera tidak bisa dibuka.")
            #endif
            return
        }
        sesiGambar.beginConfiguration()
        sesiGambar.inputs.forEach(sesiGambar.removeInput)
        guard let masukan = try? AVCaptureDeviceInput(device: alat), sesiGambar.canAddInput(masukan) else {
            sesiGambar.commitConfiguration()
            terpasang = ""
            return kabari("Kamera tidak bisa dibuka.")
        }
        sesiGambar.addInput(masukan)
        if !sesiGambar.outputs.contains(keluaranGambar), sesiGambar.canAddOutput(keluaranGambar) { sesiGambar.addOutput(keluaranGambar) }
        let preset: AVCaptureSession.Preset = s.kualitas == .tinggi ? .hd1920x1080 : .hd1280x720
        sesiGambar.sessionPreset = sesiGambar.canSetSessionPreset(preset) ? preset : .high
        if s.fps > 30 { percepat(alat, s) }
        if let c = keluaranGambar.connection(with: .video) {
            // Tampilan aplikasi dikunci sesuai bentuk siaran, jadi arah kamera sudah pasti.
            if c.isVideoOrientationSupported { c.videoOrientation = s.bentuk == .tegak ? .portrait : .landscapeRight }
            // Tidak dibalik seperti cermin, supaya tulisan yang ditunjukkan ke kamera terbaca oleh penonton.
            if c.isVideoMirroringSupported {
                c.automaticallyAdjustsVideoMirroring = false
                c.isVideoMirrored = false
            }
        }
        sesiGambar.commitConfiguration()
        sesiGambar.startRunning()
    }

    /// Bawaan iOS hanya 30 gambar per detik. Untuk 60, formatnya harus dipilih sendiri.
    private func percepat(_ alat: AVCaptureDevice, _ s: Setelan) {
        let lebar = Int32(s.kualitas == .tinggi ? 1920 : 1280)
        let format = alat.formats.first { f in
            let d = CMVideoFormatDescriptionGetDimensions(f.formatDescription)
            return d.width == lebar && d.height == lebar * 9 / 16
                && CMFormatDescriptionGetMediaSubType(f.formatDescription) == kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange
                && f.videoSupportedFrameRateRanges.contains { $0.maxFrameRate >= Double(s.fps) }
        }
        guard let format, (try? alat.lockForConfiguration()) != nil else {
            return kabari("Kamera ini tidak mendukung \(s.fps) fps. Gambarnya tetap 30 fps.")
        }
        alat.activeFormat = format
        alat.activeVideoMinFrameDuration = CMTime(value: 1, timescale: CMTimeScale(s.fps))
        alat.activeVideoMaxFrameDuration = CMTime(value: 1, timescale: CMTimeScale(s.fps))
        alat.unlockForConfiguration()
    }

    func mikrofon(_ nyala: Bool) {
        antrean.async {
            guard nyala, AVCaptureDevice.authorizationStatus(for: .audio) == .authorized else {
                if self.sesiSuara.isRunning { self.sesiSuara.stopRunning() }
                return
            }
            let a = AVAudioSession.sharedInstance()
            try? a.setCategory(.playAndRecord, mode: .default, options: [.mixWithOthers, .defaultToSpeaker, .allowBluetoothHFP, .allowBluetoothA2DP])
            try? a.setActive(true)
            if self.sesiSuara.inputs.isEmpty {
                guard let alat = AVCaptureDevice.default(for: .audio), let m = try? AVCaptureDeviceInput(device: alat),
                      self.sesiSuara.canAddInput(m) else {
                    return self.kabari("Mikrofon tidak bisa dibuka.")
                }
                self.sesiSuara.beginConfiguration()
                self.sesiSuara.addInput(m)
                if self.sesiSuara.canAddOutput(self.keluaranSuara) { self.sesiSuara.addOutput(self.keluaranSuara) }
                self.sesiSuara.commitConfiguration()
            }
            if !self.sesiSuara.isRunning { self.sesiSuara.startRunning() }
        }
    }

    private func kabari(_ s: String) { DispatchQueue.main.async { self.masalah?(s) } }
}

extension Kamera: AVCaptureVideoDataOutputSampleBufferDelegate, AVCaptureAudioDataOutputSampleBufferDelegate {
    func captureOutput(_ output: AVCaptureOutput, didOutput sampleBuffer: CMSampleBuffer, from connection: AVCaptureConnection) {
        if output === keluaranSuara {
            suara?(sampleBuffer)
        } else if let g = CMSampleBufferGetImageBuffer(sampleBuffer) {
            gambar?(g, CMSampleBufferGetPresentationTimeStamp(sampleBuffer).seconds)
        }
    }
}

/// iPhone tiruan di dalam Mac tidak punya kamera, jadi di sana dipakai gambar uji yang bergerak.
final class KameraTiruan {
    private var jam: DispatchSourceTimer?

    init(lebar: Int, tinggi: Int, depan: Bool, _ kirim: @escaping (CVPixelBuffer) -> Void) {
        let konteks = CIContext(options: [.workingColorSpace: NSNull()])
        let kotak = CGRect(x: 0, y: 0, width: lebar, height: tinggi)
        let warna = depan ? (CIColor(red: 0.16, green: 0.32, blue: 0.5), CIColor(red: 0.5, green: 0.3, blue: 0.42))
            : (CIColor(red: 0.14, green: 0.4, blue: 0.34), CIColor(red: 0.5, green: 0.44, blue: 0.24))
        var n = 0
        let t = DispatchSource.makeTimerSource(queue: DispatchQueue(label: "kamera-tiruan"))
        t.schedule(deadline: .now(), repeating: 1.0 / 30)
        t.setEventHandler {
            n += 1
            var pb: CVPixelBuffer?
            CVPixelBufferCreate(nil, lebar, tinggi, kCVPixelFormatType_32BGRA,
                                [kCVPixelBufferIOSurfacePropertiesKey: [String: Any]()] as CFDictionary, &pb)
            guard let pb else { return }
            let latar = CIFilter(name: "CILinearGradient", parameters: [
                "inputPoint0": CIVector(x: 0, y: 0), "inputPoint1": CIVector(x: CGFloat(lebar), y: CGFloat(tinggi)),
                "inputColor0": warna.0, "inputColor1": warna.1
            ])?.outputImage?.cropped(to: kotak) ?? CIImage(color: warna.0).cropped(to: kotak)
            let sisi = CGFloat(min(lebar, tinggi)) * 0.22
            let sudut = Double(n) / 45
            let bola = CGRect(x: CGFloat(lebar) / 2 + CGFloat(cos(sudut)) * sisi - sisi / 2, y: CGFloat(tinggi) / 2 + CGFloat(sin(sudut)) * sisi - sisi / 2,
                              width: sisi, height: sisi)
            let g = CIImage(color: CIColor(red: 1, green: 0.85, blue: 0.7)).cropped(to: bola).composited(over: latar)
            konteks.render(g, to: pb, bounds: kotak, colorSpace: nil)
            kirim(pb)
        }
        t.resume()
        jam = t
    }

    func berhenti() {
        jam?.cancel()
        jam = nil
    }

    deinit { jam?.cancel() }
}
