import SwiftUI

/// Satu-satunya layar aplikasi. Pengaturan lain muncul sebagai lembar di atasnya.
struct LayarStudio: View {
    @EnvironmentObject private var studio: Studio

    var body: some View {
        Group {
            if studio.setelan.bentuk == .tegak { tegak } else { mendatar }
        }
        .padding(12)
        .background(Warna.tinta.ignoresSafeArea())
        .overlay(alignment: .bottom) { PesanSingkat().padding(.bottom, 84) }
        .sheet(isPresented: Binding(get: { !studio.tumpukan.isEmpty }, set: { if !$0 { studio.tumpukan = [] } }), onDismiss: { studio.lembarTertutup() }) {
            IsiLembar()
                .environmentObject(studio)
                .preferredColorScheme(.dark)
        }
        .background {
            Color.clear.sheet(item: $studio.halamanBawah, onDismiss: { studio.lembarTertutup() }) { h in
                Peramban(alamat: h.alamat)
                    .ignoresSafeArea()
                    .presentationDetents([.medium, .large])
                    .modifier(StudioTetapBisaDisentuh())
            }
        }
    }

    private var tegak: some View {
        VStack(spacing: 8) {
            BarisStatus()
            BarisTujuan()
            HStack(spacing: 12) {
                Kanvas()
                VStack(spacing: 8) { ForEach(0..<6, id: \.self) { alat($0) } }.frame(width: 80)
            }
            BarisAdegan()
            TombolSiaran()
        }
    }

    private var mendatar: some View {
        HStack(spacing: 12) {
            VStack(spacing: 8) {
                Kanvas()
                BarisAdegan()
            }
            VStack(spacing: 8) {
                BarisStatus()
                BarisTujuan()
                HStack(spacing: 8) {
                    VStack(spacing: 8) { ForEach([0, 1, 3], id: \.self) { alat($0) } }
                    VStack(spacing: 8) { ForEach([2, 4, 5], id: \.self) { alat($0) } }
                }
                TombolSiaran()
            }
            .frame(width: 210)
        }
    }

    @ViewBuilder private func alat(_ n: Int) -> some View {
        switch n {
        case 0: TombolAlat(ikon: "text.bubble", nama: "Komentar") { studio.buka(.komentar) }
        case 1: TombolAlat(ikon: "square.3.layers.3d", nama: "Lapisan") { studio.buka(.lapisan) }
        case 2:
            TombolAlat(ikon: studio.suara.mikBisu ? "mic.slash" : "mic", nama: studio.suara.mikBisu ? "Mik mati" : "Suara", menyala: studio.suara.mikBisu) {
                studio.buka(.suara)
            }
        case 3:
            TombolAlat(ikon: "arrow.triangle.2.circlepath", nama: "Balik kamera") { studio.balikKamera() }
                .opacity(studio.adegan?.sumber.kamera == true ? 1 : 0.4)
        case 4: TombolAlat(ikon: "record.circle", nama: studio.rekam ? "Stop rekam" : "Rekam", menyala: studio.rekam) { studio.tekanRekam() }
        default: TombolAlat(ikon: "slider.horizontal.3", nama: "Setelan") { studio.buka(.setelan) }
        }
    }
}

/// Selama halaman platform menutupi separuh bawah layar, studio di atasnya tetap bisa dipakai.
private struct StudioTetapBisaDisentuh: ViewModifier {
    func body(content: Content) -> some View {
        if #available(iOS 16.4, *) { content.presentationBackgroundInteraction(.enabled(upThrough: .medium)) } else { content }
    }
}

private struct TombolAlat: View {
    let ikon: String
    let nama: String
    var menyala = false
    let tekan: () -> Void

    var body: some View {
        Button(action: tekan) {
            VStack(spacing: 6) {
                Image(systemName: ikon).font(.system(size: 20, weight: .medium)).frame(height: 24)
                Text(nama).font(.caption).multilineTextAlignment(.center).lineLimit(2).minimumScaleFactor(0.8)
            }
            .foregroundColor(menyala ? Warna.merah : Warna.teks)
            .padding(4)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(Warna.panel, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        }
        .buttonStyle(.plain)
    }
}

private struct BarisStatus: View {
    @EnvironmentObject private var studio: Studio

    var body: some View {
        let s = studio.setelan
        let tersambung = studio.status.contains { $0.keadaan == .tersiar }
        let penonton = studio.tayang ? studio.ramai.total : nil
        let lambat = studio.tayang && studio.target > 0 && studio.target < s.bitrate * 1000
        // Di layar mendatar tempatnya sempit. Peringatan internet lambat tetap ditampilkan, di baris sendiri.
        let sempit = penonton != nil && s.bentuk == .mendatar
        let kualitas = Text(lambat ? "Internet lambat, kualitas diturunkan" : "\(s.kualitas.sisiPendek)p \(s.fps) fps")
            .font(.footnote).foregroundColor(Warna.redup)
        VStack(spacing: 8) {
            HStack(spacing: 8) {
                HStack(spacing: 8) {
                    Circle().fill(!studio.tayang ? Warna.redup : tersambung ? Warna.merah : Warna.kuning).frame(width: 10, height: 10)
                    TimelineView(.periodic(from: studio.mulai, by: 1)) { t in
                        let lengkap = tulisan(tersambung, t.date)
                        // Waktunya jangan sampai terpotong. Titik merah sudah menandakan siaran.
                        Text(sempit && tersambung ? lamaWaktu(t.date.timeIntervalSince(studio.mulai)) : lengkap)
                            .font(.body.weight(.semibold)).monospacedDigit().foregroundColor(Warna.teks).lineLimit(1)
                            .accessibilityLabel(lengkap)
                    }
                }
                .accessibilityElement(children: .combine)
                if let penonton { TombolPenonton(jumlah: penonton) }
                Spacer(minLength: 4)
                if !sempit { kualitas.multilineTextAlignment(.trailing) }
            }
            if sempit, lambat { kualitas.frame(maxWidth: .infinity, alignment: .leading) }
            MeterSuara(puncak: studio.puncak).opacity(studio.siaran || studio.rekam ? 1 : 0)
        }
        .padding(.horizontal, 4)
    }

    private func tulisan(_ tersambung: Bool, _ sekarang: Date) -> String {
        if studio.tayang { return tersambung ? "Siaran " + lamaWaktu(sekarang.timeIntervalSince(studio.mulai)) : "Menyambung" }
        return studio.rekam ? "Merekam" : "Siap"
    }
}

/// Jumlah penonton dari semua tujuan. Ditekan untuk melihat rinciannya.
private struct TombolPenonton: View {
    @EnvironmentObject private var studio: Studio
    let jumlah: Int

    var body: some View {
        Button { studio.buka(.komentar) } label: {
            HStack(spacing: 5) {
                Image(systemName: "eye.fill").font(.caption)
                Text(angkaSingkat(jumlah)).font(.subheadline.weight(.semibold)).monospacedDigit().lineLimit(1)
            }
            .foregroundColor(Warna.teks)
            .padding(.horizontal, 10)
            .padding(.vertical, 4)
            .background(Warna.panelTerang, in: Capsule())
            // Bidang sentuhnya lebih besar daripada gambarnya, supaya mudah ditekan.
            .padding(8)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .padding(-8)
        .fixedSize()
        .accessibilityLabel("\(jumlah) penonton. Ketuk untuk melihat komentar.")
    }
}

/// Tombol kecil berbentuk pil, dipakai di baris tujuan dan adegan.
private struct Pil: View {
    let teks: String
    var titik: Color?
    var ikon: String?
    var terpilih = false

    var body: some View {
        HStack(spacing: 8) {
            if let titik { Circle().fill(titik).frame(width: 9, height: 9) }
            if let ikon { Image(systemName: ikon).font(.footnote.weight(.semibold)) }
            Text(teks).font(.subheadline).monospacedDigit().lineLimit(1)
        }
        .foregroundColor(terpilih ? Warna.tinta : Warna.teks)
        .padding(.horizontal, 14)
        .frame(minHeight: 40)
        .background(terpilih ? Warna.kuning : Warna.panel, in: Capsule())
        .contentShape(Capsule())
    }
}

private struct BarisTujuan: View {
    @EnvironmentObject private var studio: Studio

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                if studio.tayang {
                    ForEach(studio.status) { s in
                        Button { studio.buka(.status(s.id)) } label: { Pil(teks: s.nama + "  " + s.ringkas, titik: Warna.keadaan(s.keadaan)) }
                    }
                } else {
                    let aktif = studio.tujuan.filter(\.aktif)
                    ForEach(aktif) { t in
                        let siap = t.belumSiap == nil
                        Button { studio.buka(.ubah(t)) } label: { Pil(teks: t.nama + (siap ? "" : t.akun == nil ? "  perlu key" : "  masuk lagi"), titik: siap ? Warna.hijau : Warna.kuning) }
                    }
                    Button { studio.buka(.tujuan) } label: { Pil(teks: aktif.isEmpty ? "Pilih tujuan siaran" : "Tujuan", ikon: "plus") }
                }
            }
            .buttonStyle(.plain)
        }
    }
}

private struct BarisAdegan: View {
    @EnvironmentObject private var studio: Studio

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(studio.daftarAdegan) { a in
                    let terpilih = a.id == studio.adegan?.id
                    Pil(teks: a.nama, terpilih: terpilih)
                        .onTapGesture { if terpilih { studio.buka(.adegan(a)) } else { studio.pakaiAdegan(a.id) } }
                        .onLongPressGesture { studio.buka(.adegan(a)) }
                        .accessibilityElement(children: .ignore)
                        .accessibilityLabel(terpilih ? "Adegan \(a.nama), sedang tayang. Ketuk untuk mengubah." : "Adegan \(a.nama)")
                        .accessibilityAddTraits(.isButton)
                }
                Button { studio.buka(.adegan(nil)) } label: { Pil(teks: "Adegan", ikon: "plus") }.buttonStyle(.plain)
            }
        }
    }
}

private struct TombolSiaran: View {
    @EnvironmentObject private var studio: Studio

    var body: some View {
        Button {
            if !studio.izin { studio.mintaIzin() } else { studio.buka(studio.tayang ? .hentikan : studio.tujuan.contains(where: \.aktif) ? .mulai : .tujuan) }
        } label: {
            Text(!studio.izin ? "Izinkan" : studio.tayang ? "Hentikan siaran" : "Mulai siaran")
                .font(.body.weight(.semibold))
                .foregroundColor(studio.tayang ? Warna.teks : Warna.tinta)
                .frame(maxWidth: .infinity, minHeight: 54)
                .background(studio.tayang ? Warna.merah : Warna.kuning, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        }
        .buttonStyle(.plain)
    }
}

/// Pemberitahuan singkat yang hilang sendiri.
private struct PesanSingkat: View {
    @EnvironmentObject private var studio: Studio

    var body: some View {
        if let p = studio.pesan {
            Text(p)
                .font(.subheadline)
                .foregroundColor(Warna.teks)
                .padding(14)
                .frame(maxWidth: 520, alignment: .leading)
                .background(Warna.panelTerang, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                .shadow(color: .black.opacity(0.4), radius: 8, y: 3)
                .padding(.horizontal, 16)
                .onTapGesture { studio.pesan = nil }
                .task(id: p) {
                    UIAccessibility.post(notification: .announcement, argument: p)
                    try? await Task.sleep(nanoseconds: 5_000_000_000)
                    if !Task.isCancelled { studio.pesan = nil }
                }
                .transition(.opacity)
        }
    }
}

extension Lembar {
    /// Tujuan yang sudah terhubung dengan akun punya lembar sendiri.
    static func ubah(_ t: Tujuan) -> Lembar { t.akun != nil ? .akun(t) : .ubahTujuan(t, t.jenis, pakaiKunci: false) }

    fileprivate var pendek: Bool {
        switch self {
        case .hentikan, .status: return true
        default: return false
        }
    }
}

private struct IsiLembar: View {
    @EnvironmentObject private var studio: Studio
    /// Lembar terakhir tetap tampil selagi lembarnya bergerak menutup.
    @State private var terakhir: Lembar?
    @State private var kedalaman = 1

    var body: some View {
        let l = studio.tumpukan.last ?? terakhir
        Group {
            switch l {
            case .tujuan: LembarTujuan()
            case .ubahTujuan(let t, let j, let kunci): LembarUbahTujuan(lama: t, jenis: j, pakaiKunci: kunci)
            case .masuk(let j, let t): LembarMasuk(jenis: j, lama: t)
            case .akun(let t): LembarAkun(t: t)
            case .status(let id): LembarStatus(id: id)
            case .komentar: LembarKomentar()
            case .mulai: LembarMulai(studio: studio)
            case .hentikan: LembarHentikan()
            case .adegan(let a): LembarAdegan(lama: a)
            case .lapisan: LembarLapisan()
            case .ubahLapisan(let x, let baru): LembarUbahLapisan(x: x, baru: baru)
            case .suara: LembarSuara()
            case .setelan: LembarSetelan(s: studio.setelan)
            case .tentang: LembarTentang()
            case nil: Warna.panel.ignoresSafeArea()
            }
        }
        // Setiap lembar punya nomor sendiri, supaya isian lembar sebelumnya tidak terbawa.
        .id("\(studio.tumpukan.isEmpty ? kedalaman : studio.tumpukan.count) \(String(describing: l))")
        .presentationDetents(l?.pendek == true ? [.medium, .large] : [.large])
        .presentationDragIndicator(.visible)
        .onAppear { terakhir = studio.tumpukan.last }
        .onChange(of: studio.tumpukan) { t in
            guard let x = t.last else { return }
            terakhir = x
            kedalaman = t.count
        }
    }
}
