import UIKit
import WebKit

/// Halaman web transparan untuk siaran, sama seperti "browser source" di OBS.
///
/// Halamannya dipasang di balik tampilan aplikasi, lalu difoto terus-menerus dan ditempel ke video.
/// Halaman tetap hidup saat pengguna berpindah adegan, supaya alert tidak hilang.
@MainActor
final class HalamanWeb: NSObject, WKNavigationDelegate {
    let alamat: String
    let mendatar: Bool
    private let lebarFoto: CGFloat
    private let kabar: (String?) -> Void
    private let hasil: (CIImage?) -> Void
    private let web: WKWebView
    private var hancur = false
    private var gagal = false
    private var memotret = false

    /// Overlay memotret paling banyak sekian kali per detik. Animasi alert tetap mulus, HP tidak cepat panas.
    private static let perDetik = 20.0

    init(alamat: String, mendatar: Bool, lebarFoto: Int, kabar: @escaping (String?) -> Void, hasil: @escaping (CIImage?) -> Void) {
        self.alamat = alamat
        self.mendatar = mendatar
        self.lebarFoto = CGFloat(lebarFoto)
        self.kabar = kabar
        self.hasil = hasil
        let c = WKWebViewConfiguration()
        // Alert harus bisa berbunyi tanpa disentuh.
        c.mediaTypesRequiringUserActionForPlayback = []
        c.allowsInlineMediaPlayback = true
        web = WKWebView(frame: CGRect(x: 0, y: 0, width: mendatar ? 1920 : 1080, height: mendatar ? 1080 : 1920), configuration: c)
        super.init()
        web.isOpaque = false
        web.backgroundColor = .clear
        web.scrollView.backgroundColor = .clear
        web.underPageBackgroundColor = .clear
        web.scrollView.contentInsetAdjustmentBehavior = .never
        web.isUserInteractionEnabled = false
        web.accessibilityElementsHidden = true
        web.navigationDelegate = self
        muatUlang()
    }

    /// Halaman yang tidak terpasang di jendela dianggap tersembunyi, dan animasinya berhenti.
    func pasang(di jendela: UIWindow) {
        guard web.window !== jendela else { return }
        jendela.insertSubview(web, at: 0)
        potret()
    }

    func muatUlang() {
        guard let u = URL(string: alamat) else { return }
        web.load(URLRequest(url: u))
    }

    func hancurkan() {
        hancur = true
        web.stopLoading()
        web.navigationDelegate = nil
        web.removeFromSuperview()
        hasil(nil)
    }

    private func potret() {
        guard !hancur, !memotret, web.window != nil else { return }
        memotret = true
        let mulai = CACurrentMediaTime()
        let c = WKSnapshotConfiguration()
        c.rect = web.bounds
        c.snapshotWidth = NSNumber(value: Double(lebarFoto / (web.window?.screen.scale ?? 1)))
        c.afterScreenUpdates = false
        web.takeSnapshot(with: c) { [weak self] g, _ in
            guard let self else { return }
            self.memotret = false
            guard !self.hancur else { return }
            if !self.gagal, let cg = g?.cgImage { self.hasil(CIImage(cgImage: cg)) }
            let sisa = 1 / Self.perDetik - (CACurrentMediaTime() - mulai)
            DispatchQueue.main.asyncAfter(deadline: .now() + max(0.005, sisa)) { [weak self] in self?.potret() }
        }
    }

    private func cobaLagi() {
        gagal = true
        hasil(nil)
        kabar("Overlay belum bisa dimuat. Dicoba lagi otomatis.")
        DispatchQueue.main.asyncAfter(deadline: .now() + 8) { [weak self] in
            if let self, !self.hancur { self.muatUlang() }
        }
    }

    func webView(_ webView: WKWebView, decidePolicyFor aksi: WKNavigationAction, decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
        let s = aksi.request.url?.scheme
        decisionHandler(s == "https" || s == "about" || s == "blob" || s == "data" || Self.bolehLokal ? .allow : .cancel)
    }

    /// Hanya menyala saat uji otomatis, supaya halaman contoh bisa dibuka dari Mac penguji.
    static var bolehLokal = false

    func webView(_ webView: WKWebView, didStartProvisionalNavigation navigation: WKNavigation!) { gagal = false }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        if !gagal { kabar(nil) }
    }

    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
        if (error as NSError).code != NSURLErrorCancelled { cobaLagi() }
    }

    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
        if (error as NSError).code != NSURLErrorCancelled { cobaLagi() }
    }

    /// Memori HP penuh dan iOS menutup halamannya. Buka lagi, jangan ikut mati.
    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) { cobaLagi() }
}
