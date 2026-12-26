import SwiftUI

@main
struct AplikasiLive: App {
    @UIApplicationDelegateAdaptor(AppDelegate.self) private var utusan
    @StateObject private var studio = AplikasiLive.buat()
    @Environment(\.scenePhase) private var fase

    #if DEBUG
    /// Dipakai uji otomatis untuk mengatur studio yang sedang tampil.
    static weak var studioUji: Studio?
    #endif

    private static func buat() -> Studio {
        let s = Studio()
        #if DEBUG
        studioUji = s
        #endif
        return s
    }

    var body: some Scene {
        WindowGroup {
            LayarStudio()
                .environmentObject(studio)
                .preferredColorScheme(.dark)
                .onAppear {
                    AppDelegate.aturArah(studio.setelan.bentuk)
                    studio.pasangKeJendela()
                    if !studio.izin { studio.mintaIzin() }
                }
        }
        .onChange(of: fase) { f in
            if f == .background { studio.ditinggal() } else if f == .active { studio.dibuka() }
        }
    }
}

final class AppDelegate: NSObject, UIApplicationDelegate {
    private static var arah = UIInterfaceOrientationMask.portrait

    func application(_ application: UIApplication, supportedInterfaceOrientationsFor window: UIWindow?) -> UIInterfaceOrientationMask { Self.arah }

    /// Tampilan dikunci sesuai bentuk siaran, supaya arah kamera selalu benar.
    static func aturArah(_ b: Bentuk) {
        arah = b == .tegak ? .portrait : .landscapeRight
        for s in UIApplication.shared.connectedScenes.compactMap({ $0 as? UIWindowScene }) {
            for w in s.windows {
                var v = w.rootViewController
                while let x = v {
                    x.setNeedsUpdateOfSupportedInterfaceOrientations()
                    v = x.presentedViewController
                }
            }
            s.requestGeometryUpdate(.iOS(interfaceOrientations: arah))
        }
    }
}
