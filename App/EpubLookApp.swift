import SwiftUI

@main
struct EpubLookApp: App {
    var body: some Scene {
        WindowGroup("EpubLook") {
            ContentView()
        }
        .windowResizability(.contentSize)
    }
}

struct ContentView: View {
    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 12) {
                Image(systemName: "book.closed.fill")
                    .font(.system(size: 34))
                    .foregroundStyle(.tint)
                VStack(alignment: .leading) {
                    Text("EpubLook").font(.title.bold())
                    Text("Quick Look pre knihy EPUB").foregroundStyle(.secondary)
                }
            }
            Text("Vo Finderi označ súbor .epub a stlač medzerník – uvidíš obálku, údaje o knihe, obsah aj text. Finder zobrazí obálky kníh aj ako ikony.")
                .fixedSize(horizontal: false, vertical: true)
            Text("Rozšírenia fungujú aj bez spustenej aplikácie, toto okno môžeš zavrieť.")
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            Divider()
            Text("Ak náhľad nefunguje, zapni EpubLook v **System Settings → General → Login Items & Extensions → Quick Look** (Systémové nastavenia → Všeobecné → Položky po prihlásení a rozšírenia → Rýchly náhľad).")
                .font(.callout)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(24)
        .frame(width: 480)
    }
}
