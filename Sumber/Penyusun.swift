import CoreImage
import CoreImage.CIFilterBuiltins
import CoreVideo
import Metal
import UIKit

/// Menyusun gambar utama dan semua lapisan menjadi satu gambar siaran.
final class Penyusun {
    /// Latar polos kalau tidak ada gambar.
    static let warnaLatar = CIColor(red: 16 / 255, green: 20 / 255, blue: 24 / 255)

    struct Bahan {
        var adegan: Adegan
        var kamera: CVPixelBuffer?
        var layar: CVPixelBuffer?
        var arahLayar = CGImagePropertyOrientation.up
        /// Gambar yang sudah dibuka: nama lapisan atau "latar".
        var gambar: [String: CIImage] = [:]
    }

    let lebar: Int
    let tinggi: Int
    private let konteks: CIContext
    private var kolam: CVPixelBufferPool?
    private var teks: [String: CIImage] = [:]
    private var kanvas: CGRect { CGRect(x: 0, y: 0, width: lebar, height: tinggi) }

    init(lebar: Int, tinggi: Int) {
        self.lebar = lebar
        self.tinggi = tinggi
        let pilihan: [CIContextOption: Any] = [
            // Tanpa simpanan antara, memorinya jauh lebih kecil. Siaran layar hanya diberi sekitar 50 MB oleh iOS.
            .cacheIntermediates: false, .workingColorSpace: NSNull(), .outputColorSpace: NSNull()
        ]
        konteks = MTLCreateSystemDefaultDevice().map { CIContext(mtlDevice: $0, options: pilihan) } ?? CIContext(options: pilihan)
        let isi: [String: Any] = [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
            kCVPixelBufferWidthKey as String: lebar, kCVPixelBufferHeightKey as String: tinggi,
            kCVPixelBufferIOSurfacePropertiesKey as String: [String: Any](), kCVPixelBufferMetalCompatibilityKey as String: true
        ]
        CVPixelBufferPoolCreate(nil, nil, isi as CFDictionary, &kolam)
    }

    func susun(_ b: Bahan) -> CVPixelBuffer? {
        guard let kolam else { return nil }
        var hasil: CVPixelBuffer?
        guard CVPixelBufferPoolCreatePixelBuffer(nil, kolam, &hasil) == kCVReturnSuccess, let hasil else { return nil }
        var g = CIImage(color: Self.warnaLatar).cropped(to: kanvas)
        if let utama = utama(b) { g = utama.composited(over: g) }
        for l in b.adegan.lapisan where l.tampil {
            if let x = lapisan(l, b) { g = x.composited(over: g) }
        }
        // Ditunggu sampai selesai dilukis. Kalau tidak, pengolah video bisa membaca isi lama dari tempat gambar ini.
        let tempat = CIRenderDestination(pixelBuffer: hasil)
        tempat.colorSpace = nil
        guard let tugas = try? konteks.startTask(toRender: g.cropped(to: kanvas), to: tempat),
              (try? tugas.waitUntilCompleted()) != nil else { return nil }
        return hasil
    }

    private func utama(_ b: Bahan) -> CIImage? {
        switch b.adegan.sumber {
        case .kameraDepan, .kameraBelakang: return b.kamera.map { penuh(CIImage(cvPixelBuffer: $0), kanvas) }
        // Layar HP jarang sebentuk dengan siaran. Dimuat utuh supaya tombol game di pinggir tidak terpotong.
        case .layar: return b.layar.map { muat(CIImage(cvPixelBuffer: $0).oriented(b.arahLayar), kanvas) }
        case .gambar: return b.gambar["latar"].map { penuh($0, kanvas) }
        }
    }

    private func lapisan(_ l: Lapisan, _ b: Bahan) -> CIImage? {
        // Titik awal Core Image ada di kiri bawah.
        let k = CGRect(
            x: l.x * CGFloat(lebar), y: (1 - l.y - l.tinggi) * CGFloat(tinggi),
            width: l.lebar * CGFloat(lebar), height: l.tinggi * CGFloat(tinggi))
        guard k.width >= 1, k.height >= 1 else { return nil }
        switch l.jenis {
        case .streamelements, .web, .gambar: return b.gambar[l.id].map { pas($0, k) }
        case .teks: return gambarTeks(l, k.size).map { $0.transformed(by: CGAffineTransform(translationX: k.minX, y: k.minY)) }
        case .kamera:
            guard !b.adegan.sumber.kamera, let kamera = b.kamera else { return nil }
            let bentuk = CIFilter.roundedRectangleGenerator()
            bentuk.extent = k
            bentuk.radius = Float(min(k.width, k.height) * (l.bulat ? 0.5 : 0.12))
            bentuk.color = .white
            let potong = CIFilter.blendWithAlphaMask()
            potong.inputImage = penuh(CIImage(cvPixelBuffer: kamera), k)
            potong.backgroundImage = CIImage.empty()
            potong.maskImage = bentuk.outputImage
            return potong.outputImage?.cropped(to: k)
        }
    }

    private func pindah(_ g: CIImage, _ k: CGRect, _ sx: CGFloat, _ sy: CGFloat) -> CIImage {
        let e = g.extent
        return g.transformed(by: CGAffineTransform(translationX: -e.midX, y: -e.midY)
            .concatenating(CGAffineTransform(scaleX: sx, y: sy))
            .concatenating(CGAffineTransform(translationX: k.midX, y: k.midY)))
    }

    /// Memenuhi kotak, kelebihannya dipotong.
    private func penuh(_ g: CIImage, _ k: CGRect) -> CIImage {
        let s = max(k.width / g.extent.width, k.height / g.extent.height)
        return pindah(g, k, s, s).cropped(to: k)
    }

    /// Terlihat utuh di dalam kotak.
    private func muat(_ g: CIImage, _ k: CGRect) -> CIImage {
        let s = min(k.width / g.extent.width, k.height / g.extent.height)
        return pindah(g, k, s, s)
    }

    private func pas(_ g: CIImage, _ k: CGRect) -> CIImage {
        pindah(g, k, k.width / g.extent.width, k.height / g.extent.height)
    }

    // MARK: Teks

    private func gambarTeks(_ l: Lapisan, _ ukuran: CGSize) -> CIImage? {
        guard !l.isi.isEmpty else { return nil }
        let kunci = "\(l.isi)|\(l.warna)|\(l.latar)|\(Int(ukuran.width))x\(Int(ukuran.height))"
        if let g = teks[kunci] { return g }
        // Setiap geseran ukuran menghasilkan gambar baru, jadi yang lama tidak disimpan terus.
        if teks.count > 12 { teks.removeAll() }
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = false
        format.preferredRange = .standard
        let g = UIGraphicsImageRenderer(size: ukuran, format: format).image { c in
            let kotak = CGRect(origin: .zero, size: ukuran)
            let tepi = min(ukuran.width, ukuran.height) * 0.12
            if l.latar {
                UIColor(red: 16 / 255, green: 20 / 255, blue: 24 / 255, alpha: 0.72).setFill()
                UIBezierPath(roundedRect: kotak, cornerRadius: tepi * 1.4).fill()
            } else {
                // Tanpa kotak, tulisan putih hilang di atas gambar terang.
                c.cgContext.setShadow(offset: CGSize(width: 0, height: 2), blur: tepi * 0.5, color: UIColor.black.withAlphaComponent(0.7).cgColor)
            }
            let ruang = kotak.insetBy(dx: tepi, dy: tepi * 0.6)
            let (tulisan, tinggi) = Self.paskan(l.isi, l.warna, ruang.size)
            tulisan.draw(with: CGRect(x: ruang.minX, y: ruang.midY - tinggi / 2, width: ruang.width, height: tinggi),
                         options: [.usesLineFragmentOrigin, .usesFontLeading], context: nil)
        }
        let hasil = g.cgImage.map { CIImage(cgImage: $0) }
        teks[kunci] = hasil
        return hasil
    }

    /// Mencari ukuran huruf terbesar yang masih muat.
    private static func paskan(_ isi: String, _ warna: UInt32, _ ruang: CGSize) -> (NSAttributedString, CGFloat) {
        let gaya = NSMutableParagraphStyle()
        gaya.alignment = .center
        func buat(_ u: CGFloat) -> NSAttributedString {
            NSAttributedString(string: isi, attributes: [
                .font: UIFont.systemFont(ofSize: u, weight: .bold), .foregroundColor: UIColor(argb: warna), .paragraphStyle: gaya
            ])
        }
        func tinggi(_ a: NSAttributedString) -> CGFloat {
            ceil(a.boundingRect(with: CGSize(width: ruang.width, height: .greatestFiniteMagnitude),
                                options: [.usesLineFragmentOrigin, .usesFontLeading], context: nil).height)
        }
        // Kata terpanjang harus muat di satu baris, supaya tidak terpotong di tengah kata.
        let kata = isi.components(separatedBy: .whitespacesAndNewlines).max { $0.count < $1.count } ?? isi
        func lebarKata(_ u: CGFloat) -> CGFloat {
            (kata as NSString).size(withAttributes: [.font: UIFont.systemFont(ofSize: u, weight: .bold)]).width
        }
        var bawah: CGFloat = 6
        var atas: CGFloat = max(7, ruang.height)
        for _ in 0..<12 {
            let u = (bawah + atas) / 2
            if tinggi(buat(u)) <= ruang.height && lebarKata(u) <= ruang.width { bawah = u } else { atas = u }
        }
        let a = buat(bawah)
        return (a, tinggi(a))
    }
}

extension UIColor {
    convenience init(argb: UInt32) {
        self.init(red: CGFloat(argb >> 16 & 255) / 255, green: CGFloat(argb >> 8 & 255) / 255,
                  blue: CGFloat(argb & 255) / 255, alpha: CGFloat(argb >> 24) / 255)
    }
}
