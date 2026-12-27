import SwiftUI

enum Warna {
    static let tinta = Color(hex: 0x101418)
    static let panel = Color(hex: 0x1A2027)
    static let panelTerang = Color(hex: 0x262F39)
    static let garis = Color(hex: 0x5E6C79)
    static let teks = Color(hex: 0xF1F4F6)
    static let redup = Color(hex: 0x9AA7B3)
    static let kuning = Color(hex: 0xFFB020)
    static let merah = Color(hex: 0xFF4438)
    static let hijau = Color(hex: 0x3DDC84)

    static func keadaan(_ k: Keadaan) -> Color {
        switch k {
        case .tersiar: return hijau
        case .menyambung, .menyambungUlang: return kuning
        case .gagal: return merah
        case .dihentikan: return redup
        }
    }
}

extension Color {
    init(hex: UInt32) {
        self.init(red: Double(hex >> 16 & 255) / 255, green: Double(hex >> 8 & 255) / 255, blue: Double(hex & 255) / 255)
    }
}

extension StatusTujuan {
    var ringkas: String {
        switch keadaan {
        case .menyambung: return "menyambung"
        case .tersiar: return bitrate > 0 ? "\(angka(Double(bitrate) / 1_000_000, 1)) Mbps" : "tersambung"
        case .menyambungUlang: return "menyambung lagi"
        case .gagal: return "gagal"
        case .dihentikan: return "dihentikan"
        }
    }
}

/// Menulis angka dengan koma, sesuai kebiasaan di Indonesia.
func angka(_ v: Double, _ desimal: Int) -> String { String(format: "%.\(desimal)f", locale: Locale(identifier: "id_ID"), v) }

/// 950, lalu 1,2 rb, lalu 3,4 jt.
func angkaSingkat(_ n: Int) -> String {
    if n < 1000 { return "\(n)" }
    let juta = n >= 999_950
    let t = angka(Double(n) / (juta ? 1_000_000 : 1000), 1)
    return (t.hasSuffix(",0") ? String(t.dropLast(2)) : t) + (juta ? " jt" : " rb")
}

func lamaWaktu(_ detik: TimeInterval) -> String {
    let d = max(0, Int(detik))
    return d >= 3600 ? String(format: "%d:%02d:%02d", d / 3600, d / 60 % 60, d % 60) : String(format: "%02d:%02d", d / 60, d % 60)
}

/// Bingkai semua lembar: judul, tombol kembali atau tutup, dan isi yang bisa digulir.
struct BingkaiLembar<Isi: View>: View {
    @EnvironmentObject private var studio: Studio
    let judul: String
    @ViewBuilder let isi: () -> Isi

    init(_ judul: String, @ViewBuilder isi: @escaping () -> Isi) {
        self.judul = judul
        self.isi = isi
    }

    var body: some View {
        let kembali = studio.tumpukan.count > 1
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                HStack(alignment: .top, spacing: 12) {
                    Text(judul)
                        .font(.title2.weight(.semibold))
                        .foregroundColor(Warna.teks)
                        .accessibilityAddTraits(.isHeader)
                        .padding(.top, 9)
                    Spacer(minLength: 0)
                    Button { studio.tutup() } label: {
                        Image(systemName: kembali ? "chevron.backward" : "xmark")
                            .font(.body.weight(.semibold))
                            .foregroundColor(Warna.teks)
                            .frame(width: 44, height: 44)
                            .background(Warna.panelTerang, in: Circle())
                    }
                    .accessibilityLabel(kembali ? "Kembali" : "Tutup")
                }
                .padding(.bottom, 4)
                isi()
            }
            .padding(20)
            .frame(maxWidth: 640, alignment: .leading)
            .frame(maxWidth: .infinity)
        }
        .scrollDismissesKeyboard(.interactively)
        .background(Warna.panel.ignoresSafeArea())
    }
}

struct Keterangan: View {
    let teks: String
    var penting = false
    var warna: Color?

    init(_ teks: String, penting: Bool = false, warna: Color? = nil) {
        self.teks = teks
        self.penting = penting
        self.warna = warna
    }

    var body: some View {
        Text(teks)
            .font(penting ? .body : .subheadline)
            .foregroundColor(warna ?? (penting ? Warna.teks : Warna.redup))
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
    }
}

struct Subjudul: View {
    let teks: String
    init(_ teks: String) { self.teks = teks }

    var body: some View {
        Text(teks)
            .font(.subheadline.weight(.semibold))
            .foregroundColor(Warna.kuning)
            .accessibilityAddTraits(.isHeader)
            .padding(.top, 8)
    }
}

struct GayaTombol: ButtonStyle {
    enum Jenis { case utama, biasa, hapus }
    var jenis = Jenis.utama
    @Environment(\.isEnabled) private var aktif

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.body.weight(.semibold))
            .multilineTextAlignment(.center)
            .foregroundColor(jenis == .utama ? Warna.tinta : jenis == .hapus ? Warna.merah : Warna.teks)
            .padding(.horizontal, 16)
            .padding(.vertical, 12)
            .frame(maxWidth: .infinity, minHeight: 48)
            .background {
                if jenis == .utama { Capsule().fill(Warna.kuning) } else { Capsule().strokeBorder(jenis == .hapus ? Warna.merah.opacity(0.6) : Warna.garis, lineWidth: 1) }
            }
            .contentShape(Capsule())
            .opacity(!aktif ? 0.5 : configuration.isPressed ? 0.7 : 1)
    }
}

struct Tombol: View {
    let teks: String
    var jenis = GayaTombol.Jenis.utama
    let tekan: () -> Void

    init(_ teks: String, _ jenis: GayaTombol.Jenis = .utama, tekan: @escaping () -> Void) {
        self.teks = teks
        self.jenis = jenis
        self.tekan = tekan
    }

    var body: some View { Button(teks, action: tekan).buttonStyle(GayaTombol(jenis: jenis)) }
}

/// Satu baris daftar: titik warna, judul, keterangan, dan tombol di kanan.
struct Baris<Kanan: View>: View {
    let judul: String
    let keterangan: String
    var titik: Color?
    let tekan: () -> Void
    @ViewBuilder let kanan: () -> Kanan

    var body: some View {
        HStack(spacing: 0) {
            Button(action: tekan) { IsiBaris(judul: judul, keterangan: keterangan, titik: titik) }
                .buttonStyle(.plain)
            kanan()
        }
        .padding(.trailing, 4)
        .background(Warna.panelTerang, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
    }
}

struct IsiBaris: View {
    let judul: String
    let keterangan: String
    var titik: Color?

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 8) {
                if let titik { Circle().fill(titik).frame(width: 9, height: 9) }
                Text(judul).font(.body).foregroundColor(Warna.teks)
            }
            Text(keterangan).font(.footnote).foregroundColor(Warna.redup)
        }
        .multilineTextAlignment(.leading)
        .frame(maxWidth: .infinity, minHeight: 36, alignment: .leading)
        .padding(.vertical, 13)
        .padding(.leading, 14)
        .contentShape(Rectangle())
    }
}

struct TombolIkon: View {
    let ikon: String
    let nama: String
    var aktif = true
    let tekan: () -> Void

    var body: some View {
        Button(action: tekan) { GambarIkon(ikon: ikon) }
            .disabled(!aktif)
            .opacity(aktif ? 1 : 0.35)
            .accessibilityLabel(nama)
    }
}

struct GambarIkon: View {
    let ikon: String

    var body: some View {
        Image(systemName: ikon)
            .font(.system(size: 18, weight: .semibold))
            .foregroundColor(Warna.teks)
            .frame(width: 44, height: 44)
            .contentShape(Rectangle())
    }
}

struct Isian: View {
    let label: String
    @Binding var nilai: String
    var bantuan = ""
    var salah: String?
    var rahasia = false
    var alamat = false
    var banyakBaris = false
    @State private var terlihat = false
    @FocusState private var aktif: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(label).font(.footnote.weight(.medium)).foregroundColor(salah != nil ? Warna.merah : aktif ? Warna.kuning : Warna.redup)
            HStack(spacing: 0) {
                Group {
                    if rahasia && !terlihat {
                        SecureField("", text: $nilai)
                    } else if banyakBaris {
                        TextField("", text: $nilai, axis: .vertical).lineLimit(1...5)
                    } else {
                        TextField("", text: $nilai)
                    }
                }
                .focused($aktif)
                .font(.body)
                .foregroundColor(Warna.teks)
                .tint(Warna.kuning)
                .textInputAutocapitalization(rahasia || alamat ? .never : .sentences)
                .autocorrectionDisabled(rahasia || alamat)
                .keyboardType(alamat ? .URL : .default)
                .accessibilityLabel(label)
                .padding(.leading, 14)
                .padding(.vertical, 13)
                if rahasia {
                    TombolIkon(ikon: terlihat ? "eye.slash" : "eye", nama: terlihat ? "Sembunyikan isi" : "Tampilkan isi") { terlihat.toggle() }
                } else {
                    Spacer(minLength: 14)
                }
            }
            .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous)
                .strokeBorder(salah != nil ? Warna.merah : aktif ? Warna.kuning : Warna.garis, lineWidth: aktif || salah != nil ? 2 : 1))
            if let t = salah ?? (bantuan.isEmpty ? nil : bantuan) {
                Text(t).font(.footnote).foregroundColor(salah != nil ? Warna.merah : Warna.redup)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}

/// Pilihan yang turun ke baris berikutnya kalau tidak muat.
struct Pilihan<T: Hashable>: View {
    let semua: [T]
    @Binding var nilai: T
    let label: (T) -> String

    var body: some View {
        BarisLipat(jarak: 8) {
            ForEach(semua, id: \.self) { x in
                let terpilih = x == nilai
                Button { nilai = x } label: {
                    Text(label(x))
                        .font(.subheadline)
                        .foregroundColor(terpilih ? Warna.tinta : Warna.teks)
                        .padding(.horizontal, 14)
                        .frame(minHeight: 44)
                        .background(terpilih ? Warna.kuning : Warna.panelTerang, in: Capsule())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(terpilih ? .isSelected : [])
            }
        }
    }
}

struct BarisLipat: Layout {
    var jarak: CGFloat

    private func susun(_ lebar: CGFloat, _ isi: Subviews) -> (CGSize, [CGPoint]) {
        var x: CGFloat = 0, y: CGFloat = 0, tinggi: CGFloat = 0, terlebar: CGFloat = 0
        var titik: [CGPoint] = []
        for v in isi {
            let u = v.sizeThatFits(ProposedViewSize(width: lebar, height: nil))
            // Kelonggaran kecil untuk pembulatan, supaya hasil ukur dan hasil pasang selalu sama.
            if x > 0, x + u.width > lebar + 1 {
                x = 0
                y += tinggi + jarak
                tinggi = 0
            }
            titik.append(CGPoint(x: x, y: y))
            x += u.width + jarak
            terlebar = max(terlebar, x - jarak)
            tinggi = max(tinggi, u.height)
        }
        return (CGSize(width: terlebar, height: y + tinggi), titik)
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        susun(proposal.width ?? .infinity, subviews).0
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        for (v, t) in zip(subviews, susun(bounds.width, subviews).1) {
            v.place(at: CGPoint(x: bounds.minX + t.x, y: bounds.minY + t.y), proposal: ProposedViewSize(width: bounds.width, height: nil))
        }
    }
}

struct Saklar: View {
    let label: String
    var keterangan = ""
    @Binding var nyala: Bool

    var body: some View {
        Toggle(isOn: $nyala) {
            VStack(alignment: .leading, spacing: 3) {
                Text(label).font(.body).foregroundColor(Warna.teks)
                if !keterangan.isEmpty { Text(keterangan).font(.footnote).foregroundColor(Warna.redup) }
            }
            .fixedSize(horizontal: false, vertical: true)
        }
        .tint(Warna.hijau)
        .padding(.vertical, 4)
    }
}

struct Geser: View {
    let label: String
    @Binding var nilai: Int
    let batas: ClosedRange<Int>
    let langkah: Int
    let tulis: (Int) -> String

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(label).foregroundColor(Warna.teks)
                Spacer()
                Text(tulis(nilai)).foregroundColor(Warna.redup).monospacedDigit()
            }
            .font(.body)
            Slider(value: Binding(get: { Double(nilai) }, set: { nilai = Int($0) }),
                   in: Double(batas.lowerBound)...Double(batas.upperBound), step: Double(langkah))
                .tint(Warna.kuning)
                .accessibilityLabel(label)
                .accessibilityValue(tulis(nilai))
        }
        .padding(.vertical, 4)
    }
}
