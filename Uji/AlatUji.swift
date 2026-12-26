@testable import AmauryStudiosLive
import AVFoundation
import Network
import XCTest

/// Folder di Mac penguji. Kosong jika uji dijalankan langsung dari Xcode.
var folderKeluar: URL? { ProcessInfo.processInfo.environment["KELUAR"].map { URL(fileURLWithPath: $0) } }

func catat(_ s: String) { print("[catat] \(s)") }

struct RahasiaUji: Rahasia {
    func tutup(_ terbuka: String) -> String { terbuka.isEmpty ? "" : Data(terbuka.utf8).base64EncodedString() }
    func buka(_ tertutup: String) -> String { Data(base64Encoded: tertutup).map { String(decoding: $0, as: UTF8.self) } ?? "" }
}

func gudangUji(_ rahasia: Rahasia = RahasiaUji()) -> Gudang {
    let p = UserDefaults(suiteName: "uji")!
    p.removePersistentDomain(forName: "uji")
    return Gudang(pref: p, rahasia: rahasia)
}

extension XCTestCase {
    /// Menunggu sampai `syarat` benar, sambil tetap menjalankan thread utama.
    @discardableResult
    func tunggu(_ detik: TimeInterval, _ syarat: () -> Bool = { false }) -> Bool {
        let batas = Date().addingTimeInterval(detik)
        while Date() < batas {
            if syarat() { return true }
            RunLoop.main.run(until: Date().addingTimeInterval(0.02))
        }
        return syarat()
    }
}

/// Server web kecil di dalam uji.
final class ServerWeb {
    struct Permintaan {
        let cara: String
        let jalur: String
        let isian: [String: String]
        let kepala: [String: String]
        let badan: Data
        var token: String { kepala["authorization"]?.replacingOccurrences(of: "Bearer ", with: "") ?? "" }
        var formulir: [String: String] { Jaringan.urai(String(decoding: badan, as: UTF8.self)) }
        var json: Isi { Isi(try? JSONSerialization.jsonObject(with: badan)) }
        var tulisan: String { "\(cara) \(jalur)" }
    }

    private let pintu: NWListener
    private let antrean = DispatchQueue(label: "server-web")
    private let kunci = NSLock()
    private var daftar: [Permintaan] = []
    private(set) var alamat = ""
    /// Isi berupa kamus dikirim sebagai JSON, dan teks dikirim sebagai halaman web.
    var jawab: (Permintaan) -> (Int, Any) = { _ in (404, [String: Any]()) }

    var masuk: [Permintaan] {
        kunci.lock()
        defer { kunci.unlock() }
        return daftar
    }

    init() {
        pintu = try! NWListener(using: .tcp, on: .any)
        let siap = DispatchSemaphore(value: 0)
        pintu.stateUpdateHandler = { if case .ready = $0 { siap.signal() } }
        pintu.newConnectionHandler = { [weak self] c in
            guard let self else { return }
            c.start(queue: self.antrean)
            self.baca(c, Data())
        }
        pintu.start(queue: antrean)
        _ = siap.wait(timeout: .now() + 5)
        alamat = "http://localhost:\(pintu.port?.rawValue ?? 0)"
    }

    func tutup() { pintu.cancel() }

    private func baca(_ c: NWConnection, _ sudah: Data) {
        c.receive(minimumIncompleteLength: 1, maximumLength: 65536) { [weak self] d, _, tamat, e in
            guard let self else { return }
            var semua = sudah
            if let d { semua.append(d) }
            if let batas = semua.range(of: Data("\r\n\r\n".utf8)) {
                let baris = String(decoding: semua[..<batas.lowerBound], as: UTF8.self).components(separatedBy: "\r\n")
                let kepala = baris.dropFirst().reduce(into: [String: String]()) { h, b in
                    let p = b.split(separator: ":", maxSplits: 1)
                    if p.count == 2 { h[p[0].lowercased()] = p[1].trimmingCharacters(in: .whitespaces) }
                }
                let badan = semua[batas.upperBound...]
                if badan.count >= Int(kepala["content-length"] ?? "0")! {
                    let awal = baris[0].components(separatedBy: " ")
                    let u = URLComponents(string: awal[1])
                    let p = Permintaan(cara: awal[0], jalur: u?.path ?? "", isian: Jaringan.urai(u?.percentEncodedQuery ?? ""), kepala: kepala, badan: Data(badan))
                    self.kunci.lock()
                    self.daftar.append(p)
                    self.kunci.unlock()
                    let (kode, isi) = self.jawab(p)
                    let web = isi as? String
                    let b = kode == 204 ? Data() : web.map { Data($0.utf8) } ?? (try? JSONSerialization.data(withJSONObject: isi)) ?? Data()
                    let k = "HTTP/1.1 \(kode) Uji\r\nContent-Type: \(web == nil ? "application/json" : "text/html; charset=utf-8")\r\nContent-Length: \(b.count)\r\nConnection: close\r\n\r\n"
                    c.send(content: Data(k.utf8) + b, contentContext: .finalMessage, isComplete: true, completion: .contentProcessed { _ in })
                    return
                }
            }
            if tamat || e != nil { return c.cancel() }
            self.baca(c, semua)
        }
    }
}

/// Meneruskan sambungan ke server lain, dan bisa diputus tiba-tiba seperti internet yang hilang.
final class PenerusTcp {
    private let pintu: NWListener
    private let antrean = DispatchQueue(label: "penerus")
    private var pasangan: [(NWConnection, NWConnection)] = []
    private var tertutup = false

    init(dari: UInt16, ke: UInt16) {
        let p = NWParameters.tcp
        p.allowLocalEndpointReuse = true
        pintu = try! NWListener(using: p, on: NWEndpoint.Port(rawValue: dari)!)
        pintu.newConnectionHandler = { [weak self] a in
            guard let self, !self.tertutup else { return a.cancel() }
            let b = NWConnection(host: "127.0.0.1", port: NWEndpoint.Port(rawValue: ke)!, using: .tcp)
            self.pasangan.append((a, b))
            a.start(queue: self.antrean)
            b.start(queue: self.antrean)
            self.alirkan(a, b)
            self.alirkan(b, a)
        }
        pintu.start(queue: antrean)
    }

    private func alirkan(_ a: NWConnection, _ b: NWConnection) {
        a.receive(minimumIncompleteLength: 1, maximumLength: 65536) { [weak self] d, _, tamat, e in
            if let d { b.send(content: d, completion: .contentProcessed { _ in }) }
            if tamat || e != nil {
                a.cancel()
                return b.cancel()
            }
            self?.alirkan(a, b)
        }
    }

    func putuskan(_ ya: Bool) {
        antrean.sync {
            tertutup = ya
            guard ya else { return }
            pasangan.forEach { $0.0.forceCancel(); $0.1.forceCancel() }
            pasangan = []
        }
    }

    func tutup() {
        putuskan(true)
        pintu.cancel()
    }
}

/// Kamera dan mikrofon buatan. Setiap detik gambarnya berkedip putih dan suaranya berbunyi pada saat yang sama,
/// jadi dari rekamannya bisa diukur apakah gambar dan suara tetap selaras.
final class PenandaWaktu {
    private let jam: DispatchSourceTimer
    private var nomor = 0
    private var terakhir = CACurrentMediaTime()
    private var fasa = 0.0

    static func menyala(_ t: Double) -> Bool { t.truncatingRemainder(dividingBy: 1) < 0.1 }

    init(lebar: Int, tinggi: Int, gambar: @escaping (CVPixelBuffer, Double) -> Void, suara: @escaping (AVAudioPCMBuffer) -> Void) {
        let j = DispatchSource.makeTimerSource(flags: .strict, queue: DispatchQueue(label: "penanda", qos: .userInteractive))
        jam = j
        j.schedule(deadline: .now(), repeating: 1.0 / 60, leeway: .milliseconds(1))
        let laju = 48000.0
        let format = AVAudioFormat(standardFormatWithSampleRate: laju, channels: 1)!
        j.setEventHandler { [weak self] in
            guard let self else { return }
            let t = CACurrentMediaTime()
            self.nomor += 1
            if self.nomor % 2 == 0, let g = Self.lukis(lebar, tinggi, terang: Self.menyala(t), langkah: self.nomor) { gambar(g, t) }
            let n = Int((t - self.terakhir) * laju)
            guard n > 0, let b = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(n)) else { return }
            b.frameLength = AVAudioFrameCount(n)
            for i in 0..<n {
                self.fasa += 2 * .pi * 880 / laju
                b.floatChannelData![0][i] = Self.menyala(self.terakhir + Double(i) / laju) ? Float(sin(self.fasa)) * 0.5 : 0
            }
            self.terakhir += Double(n) / laju
            suara(b)
        }
        j.resume()
    }

    func berhenti() { jam.cancel() }

    static func lukis(_ lebar: Int, _ tinggi: Int, terang: Bool, langkah: Int) -> CVPixelBuffer? {
        var pb: CVPixelBuffer?
        CVPixelBufferCreate(nil, lebar, tinggi, kCVPixelFormatType_32BGRA, [kCVPixelBufferIOSurfacePropertiesKey: [String: Any]()] as CFDictionary, &pb)
        guard let pb else { return nil }
        CVPixelBufferLockBaseAddress(pb, [])
        let dasar = CVPixelBufferGetBaseAddress(pb)!
        let baris = CVPixelBufferGetBytesPerRow(pb)
        memset(dasar, terang ? 240 : 40, baris * tinggi)
        // Kotak yang bergerak, supaya gambarnya tidak pernah sama.
        let y0 = langkah * 6 % max(1, tinggi - 80)
        for y in y0..<y0 + 80 { memset(dasar + y * baris + 200, 150, 320) }
        CVPixelBufferUnlockBaseAddress(pb, [])
        return pb
    }
}

/// Warna satu titik di gambar, sebagai (merah, hijau, biru, tembus) 0 sampai 255.
func titik(_ g: CIImage, _ x: CGFloat, _ y: CGFloat) -> [Int] {
    var h = [UInt8](repeating: 0, count: 4)
    // x dan y dalam pecahan, dihitung dari kiri atas.
    let p = CGRect(x: floor(g.extent.minX + g.extent.width * x), y: floor(g.extent.minY + g.extent.height * (1 - y)), width: 1, height: 1)
    CIContext(options: [.workingColorSpace: NSNull()]).render(g, toBitmap: &h, rowBytes: 4, bounds: p, format: .RGBA8, colorSpace: nil)
    return h.map(Int.init)
}
