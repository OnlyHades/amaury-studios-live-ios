import AVFoundation
import SwiftUI

/// Menampilkan gambar yang sama persis dengan yang dilihat penonton.
final class Pratinjau {
    let lapis = AVSampleBufferDisplayLayer()
    private var format: CMVideoFormatDescription?

    func tampilkan(_ g: CVPixelBuffer) {
        if format.map({ CMVideoFormatDescriptionMatchesImageBuffer($0, imageBuffer: g) }) != true {
            CMVideoFormatDescriptionCreateForImageBuffer(allocator: nil, imageBuffer: g, formatDescriptionOut: &format)
        }
        guard let format else { return }
        var t = CMSampleTimingInfo(duration: .invalid, presentationTimeStamp: CMClockGetTime(CMClockGetHostTimeClock()), decodeTimeStamp: .invalid)
        var sb: CMSampleBuffer?
        CMSampleBufferCreateReadyWithImageBuffer(allocator: nil, imageBuffer: g, formatDescription: format, sampleTiming: &t, sampleBufferOut: &sb)
        guard let sb else { return }
        if let a = CMSampleBufferGetSampleAttachmentsArray(sb, createIfNecessary: true) as? [NSMutableDictionary] {
            a.first?[kCMSampleAttachmentKey_DisplayImmediately] = true
        }
        // iOS mengosongkan lapisan ini setiap kali aplikasi kembali dari latar belakang.
        if lapis.status == .failed { lapis.flush() }
        lapis.enqueue(sb)
    }
}

private struct TampilanPratinjau: UIViewRepresentable {
    let pratinjau: Pratinjau

    final class Wadah: UIView {
        var lapis: CALayer?
        override func layoutSubviews() {
            super.layoutSubviews()
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            lapis?.frame = bounds
            CATransaction.commit()
        }
    }

    func makeUIView(context: Context) -> Wadah {
        let v = Wadah()
        v.backgroundColor = UIColor(Warna.tinta)
        pratinjau.lapis.videoGravity = .resize
        v.layer.addSublayer(pratinjau.lapis)
        v.lapis = pratinjau.lapis
        return v
    }

    func updateUIView(_ v: Wadah, context: Context) {}
}

/// Wadah pratinjau yang selalu berbentuk sama dengan hasil siaran.
/// Bingkainya mengikuti lampu tanda di studio TV: kuning berarti siap, merah berarti sedang siaran.
struct Kanvas: View {
    @EnvironmentObject private var studio: Studio
    private let tebal: CGFloat = 3

    var body: some View {
        GeometryReader { g in
            let r = studio.setelan.rasio
            let l = max(2, min(g.size.width - tebal * 2, (g.size.height - tebal * 2) * r))
            ZStack {
                TampilanPratinjau(pratinjau: studio.pratinjau)
                if let t = penutup {
                    Warna.panel
                    Text(t)
                        .font(.subheadline)
                        .foregroundColor(Warna.teks)
                        .multilineTextAlignment(.center)
                        .padding(16)
                }
                Sentuh(lapisan: studio.adegan?.lapisan ?? [], bertutup: penutup != nil, studio: studio)
                if studio.tayang, studio.komentarTampil, !studio.ramai.komentar.isEmpty {
                    KomentarMelayang(semua: studio.ramai.komentar, tinggi: l / r / 2)
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomLeading)
                }
            }
            .frame(width: l, height: l / r)
            .clipped()
            .padding(tebal)
            .border(studio.tayang ? Warna.merah : Warna.kuning, width: tebal)
            .position(x: g.size.width / 2, y: g.size.height / 2)
        }
    }

    private var penutup: String? {
        if !studio.izin {
            return "Izinkan kamera dan mikrofon\n\nKeduanya dipakai untuk siaran. Tidak ada yang dikirim sebelum Anda menekan Mulai siaran."
        }
        if studio.layar != nil {
            return "Layar HP sedang disiarkan.\n\nBuka game atau aplikasi yang ingin ditayangkan. Tampilan studio ini juga ikut terlihat penonton."
        }
        if studio.adegan?.sumber == .layar {
            return "Layar HP belum disiarkan.\n\nTekan Mulai siaran, lalu ikuti petunjuknya."
        }
        return nil
    }
}

private struct Sentuh: UIViewRepresentable {
    let lapisan: [Lapisan]
    let bertutup: Bool
    let studio: Studio

    func makeUIView(context: Context) -> KanvasSentuh {
        let v = KanvasSentuh()
        v.digeser = { [weak studio] in studio?.geserLapisan($0) }
        v.selesaiDigeser = { [weak studio] in studio?.simpanLapisan($0) }
        v.diubah = { [weak studio] in studio?.buka(.ubahLapisan($0, baru: false)) }
        return v
    }

    func updateUIView(_ v: KanvasSentuh, context: Context) {
        v.bertutup = bertutup
        v.lapisan = lapisan
    }
}

/// Lembar transparan di atas pratinjau untuk memilih, menggeser, dan mengubah ukuran lapisan.
final class KanvasSentuh: UIView, UIGestureRecognizerDelegate {
    var digeser: ((Lapisan) -> Void)?
    var selesaiDigeser: ((Lapisan) -> Void)?
    var diubah: ((Lapisan) -> Void)?

    var bertutup = false { didSet { setNeedsDisplay() } }

    var lapisan: [Lapisan] = [] {
        didSet {
            // Selagi jari masih menggeser, jangan ditimpa data lama.
            if menggeser, !mengubahSendiri {
                lapisan = oldValue
                return
            }
            if let t = terpilih, !lapisan.contains(where: { $0.id == t }) { terpilih = nil }
            setNeedsDisplay()
        }
    }

    private(set) var terpilih: String? { didSet { setNeedsDisplay() } }
    private var menggeser = false
    private var mengubahSendiri = false
    private var ubahUkuran = false
    private var awal: Lapisan?
    private var pilihan: Lapisan? { lapisan.first { $0.id == terpilih } }

    override init(frame: CGRect) {
        super.init(frame: frame)
        isOpaque = false
        contentMode = .redraw
        isAccessibilityElement = true
        accessibilityLabel = "Pratinjau siaran. Sentuh lapisan untuk menggeser atau mengubah ukurannya."
        let geser = UIPanGestureRecognizer(target: self, action: #selector(saatGeser))
        geser.maximumNumberOfTouches = 1
        let cubit = UIPinchGestureRecognizer(target: self, action: #selector(saatCubit))
        let dua = UITapGestureRecognizer(target: self, action: #selector(saatKetukDua))
        dua.numberOfTapsRequired = 2
        // Ketukan pertama langsung memilih, tanpa menunggu ketukan kedua.
        let satu = UITapGestureRecognizer(target: self, action: #selector(saatKetuk))
        satu.delegate = self
        [geser, cubit, dua, satu].forEach(addGestureRecognizer)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    func gestureRecognizer(_ g: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith lain: UIGestureRecognizer) -> Bool {
        lain is UITapGestureRecognizer
    }

    private func ganti(_ l: Lapisan) {
        mengubahSendiri = true
        lapisan = lapisan.map { $0.id == l.id ? l : $0 }
        mengubahSendiri = false
        digeser?(l)
    }

    private func pecahan(_ p: CGPoint) -> CGPoint { CGPoint(x: p.x / max(1, bounds.width), y: p.y / max(1, bounds.height)) }

    private func kena(_ p: CGPoint) -> Lapisan? {
        let f = pecahan(p)
        // Yang sudah terpilih didahulukan, lalu yang paling atas.
        if let s = pilihan, s.kotak.contains(f), !(s.lebar > 0.98 && s.tinggi > 0.98) { return s }
        return lapisan.last { $0.tampil && $0.kotak.contains(f) }
    }

    @objc private func saatKetuk(_ g: UITapGestureRecognizer) { terpilih = kena(g.location(in: self))?.id }

    @objc private func saatKetukDua(_ g: UITapGestureRecognizer) {
        guard let l = kena(g.location(in: self)) else { return }
        terpilih = l.id
        diubah?(l)
    }

    @objc private func saatGeser(_ g: UIPanGestureRecognizer) {
        let d = g.translation(in: self)
        switch g.state {
        case .began:
            let p = g.location(in: self)
            let mula = CGPoint(x: p.x - d.x, y: p.y - d.y)
            ubahUkuran = pilihan.map { let t = pegangan($0); return hypot(mula.x - t.x, mula.y - t.y) < 26 } ?? false
            awal = ubahUkuran ? pilihan : kena(mula)
            terpilih = awal?.id
            menggeser = awal != nil
        case .changed:
            guard let a = awal else { return }
            let dx = d.x / max(1, bounds.width), dy = d.y / max(1, bounds.height)
            if ubahUkuran {
                ganti(a.diskalaDariSudut(1 + dx / a.lebar))
            } else {
                var l = a
                l.x = Self.lekat(a.x + dx, a.lebar)
                l.y = Self.lekat(a.y + dy, a.tinggi)
                ganti(l)
            }
        case .ended, .cancelled, .failed: selesai()
        default: break
        }
    }

    @objc private func saatCubit(_ g: UIPinchGestureRecognizer) {
        switch g.state {
        case .began:
            awal = pilihan ?? kena(g.location(in: self))
            terpilih = awal?.id
            menggeser = awal != nil
        case .changed: if let a = awal { ganti(a.diskala(g.scale)) }
        case .ended, .cancelled, .failed: selesai()
        default: break
        }
    }

    private func selesai() {
        guard menggeser else { return }
        menggeser = false
        awal = nil
        if let l = pilihan { selesaiDigeser?(l) }
    }

    /// Menempel ke tepi dan tengah kanvas supaya mudah dirapikan dengan jari.
    static func lekat(_ posisi: CGFloat, _ ukuran: CGFloat) -> CGFloat {
        for t in [0, (1 - ukuran) / 2, 1 - ukuran] where abs(posisi - t) < 0.015 { return t }
        // Sisakan sedikit bagian di dalam kanvas supaya tidak hilang.
        return min(max(posisi, -ukuran + 0.08), 0.92)
    }

    private func bingkai(_ l: Lapisan) -> CGRect {
        CGRect(x: l.x * bounds.width, y: l.y * bounds.height, width: l.lebar * bounds.width, height: l.tinggi * bounds.height)
    }

    private func pegangan(_ l: Lapisan) -> CGPoint {
        let k = bingkai(l)
        return CGPoint(x: min(k.maxX, bounds.width - 7), y: min(k.maxY, bounds.height - 7))
    }

    override func draw(_ rect: CGRect) {
        guard let c = UIGraphicsGetCurrentContext() else { return }
        if bertutup {
            for l in lapisan where l.tampil {
                let k = bingkai(l)
                c.setStrokeColor(UIColor.white.withAlphaComponent(0.4).cgColor)
                c.stroke(k, width: 1)
                (l.nama as NSString).draw(at: CGPoint(x: k.minX + 4, y: k.minY + 2), withAttributes: [
                    .font: UIFont.systemFont(ofSize: 12), .foregroundColor: UIColor(Warna.teks)
                ])
            }
        }
        if let l = pilihan, l.tampil {
            let kuning = UIColor(Warna.kuning)
            c.setStrokeColor(kuning.cgColor)
            c.stroke(bingkai(l).insetBy(dx: 0.75, dy: 0.75), width: 1.5)
            let t = pegangan(l)
            c.setFillColor(kuning.cgColor)
            c.fillEllipse(in: CGRect(x: t.x - 7, y: t.y - 7, width: 14, height: 14))
        }
    }
}

extension Lapisan {
    private func batasi(_ f: CGFloat) -> CGFloat {
        let terbesar = 1 / max(lebar, tinggi)
        let terkecil = 0.06 / min(lebar, tinggi)
        return min(max(f, min(terkecil, terbesar)), max(terkecil, terbesar))
    }

    /// Memperbesar atau memperkecil dari tengah, bentuknya tetap.
    func diskala(_ faktor: CGFloat) -> Lapisan {
        let f = batasi(faktor)
        var l = self
        l.lebar = lebar * f
        l.tinggi = tinggi * f
        l.x = x + (lebar - l.lebar) / 2
        l.y = y + (tinggi - l.tinggi) / 2
        return l
    }

    /// Memperbesar atau memperkecil dengan sudut kiri atas tetap di tempatnya.
    func diskalaDariSudut(_ faktor: CGFloat) -> Lapisan {
        let f = batasi(faktor)
        var l = self
        l.lebar = lebar * f
        l.tinggi = tinggi * f
        return l
    }
}

/// Garis yang bergerak mengikuti suara, supaya pengguna tahu mikrofonnya benar-benar terdengar.
struct MeterSuara: View {
    let puncak: Float

    /// Telinga menangkap suara secara logaritmik, jadi meternya memakai desibel: -50 dB kosong, 0 dB penuh.
    static func isi(_ p: Float) -> CGFloat { p <= 0.0001 ? 0 : CGFloat(min(max((20 * log10(p) + 50) / 50, 0), 1)) }

    var body: some View {
        let isi = Self.isi(puncak)
        GeometryReader { g in
            ZStack(alignment: .leading) {
                Capsule().fill(Warna.panelTerang)
                if isi > 0 {
                    Capsule().fill(isi > 0.95 ? Warna.merah : Warna.hijau).frame(width: max(g.size.height, g.size.width * isi))
                }
            }
        }
        .frame(height: 4)
        .animation(.linear(duration: 0.2), value: isi)
        .accessibilityHidden(true)
    }
}
