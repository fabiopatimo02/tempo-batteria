// Tempo Batteria: testo nella barra dei menu, senza icona.
// - A batteria: solo l'autonomia stimata (es. 3:45).
// - Col caricatore attaccato: solo la potenza che entra (es. 19 W), in font condensed.
//   Se la batteria scende apposta verso il limite, quanto manca (es. ~10 min): "0 W" sembrava un guasto.
//
// Come calcola l'autonomia: energia rimasta nella batteria (mAh x volt) diviso il
// consumo medio del Mac negli ultimi 10 minuti. Il consumo lo legge dal Mac
// (AppleSmartBattery > PowerTelemetryData > SystemLoad, in milliwatt), che vale
// anche con l'alimentatore attaccato. Quindi in carica dice "quanto durerebbe se
// staccassi adesso", usando il Mac come lo stai usando.
//
// La potenza in ingresso la legge da PowerTelemetryData > SystemPowerIn (milliwatt).
//
// Clic sul testo: tempo alla carica completa (se in carica), autonomia stimata,
// percentuale e consumo medio, dati del caricatore, da quanto il Mac è in uso
// dopo l'ultimo stop, app aperta da più tempo, "Esci".

import Cocoa
import IOKit
import IOKit.ps
import CoreText

// Avvisi sonori durante la carica: all'80% un suono, al 100% un altro suono.
final class Avvisi {
    var ultimaPercentuale: Int?

    func controlla(pct: Int, attaccato: Bool, pieno: Bool) {
        defer { ultimaPercentuale = attaccato ? pct : nil }
        // Suona solo quando la soglia viene superata mentre è in carica,
        // non all'avvio del Mac né se attacchi il caricatore oltre la soglia.
        guard attaccato, let prima = ultimaPercentuale else { return }
        if prima < 80 && pct >= 80 && pct < 100 { suono80() }
        if prima < 100 && (pct >= 100 || pieno) { suono100() }
    }

    func suono80() { NSSound(named: "Glass")?.play() }

    func suono100() { NSSound(named: "Hero")?.play() }
}

struct Risultato {
    var potenza: String? = nil    // "19 W": se c'è, nella barra va questo al posto dell'autonomia
    var carica: String? = nil     // riga "Carica completa tra …", solo col caricatore
    var autonomia = "–:––"
    var dettagli: String? = nil   // solo se la batteria non si trova
    var consumo: String? = nil    // riga "Consumo medio: 15,1 W"
    var fonte = ""                // riga "A batteria · 55%"
    var iconaFonte = "battery.50percent"
    var entrano: String? = nil    // riga "Entrano 48,3 W", solo se attaccato
    var caricatore: String? = nil // riga "Caricatore da 96 W", solo se attaccato
    var pct = 0
    var attaccato = false
    var pieno = false
    var siScarica = false         // caricatore attaccato ma la batteria cala: watt in arancione
    var ottimizzato = false       // il Mac tiene ferma la carica apposta (caricamento ottimizzato o limite di carica): watt in verde
    var intermittenza: String? = nil // riga "il caricatore va e viene", se succede
    var andamento: String? = nil     // riga "Ricarica in aumento / stabile / in calo / ferma", solo col caricatore
    var iconaAndamento = "chart.line.flattrend.xyaxis"
}

// Andamento della ricarica: quanta potenza entra nella batteria adesso rispetto a qualche minuto fa.
// Guarda la batteria e non il caricatore, perché i watt in ingresso cambiano anche solo se il Mac lavora di più.
struct Andamento {
    struct Punto { let quando: Date, batteria, ingresso, consumo: Double }   // milliwatt
    var punti: [Punto] = []

    mutating func aggiungi(_ p: Punto) {
        // Dopo uno stop o una pausa del Mac i valori vecchi non valgono più.
        if let u = punti.last, p.quando.timeIntervalSince(u.quando) > 90 { punti.removeAll() }
        punti.append(p)
        punti.removeAll { p.quando.timeIntervalSince($0.quando) > 10 * 60 }
    }

    // Confronta la media dei primi 90 secondi con quella degli ultimi 90, su un massimo di 10 minuti.
    func riga(pct: Int, gradi: () -> Double) -> String {
        guard let primo = punti.first, let ultimo = punti.last,
              ultimo.quando.timeIntervalSince(primo.quando) >= 4 * 60 else { return "Andamento ricarica: lo sto misurando" }
        func media(_ v: [Punto], _ k: KeyPath<Punto, Double>) -> Double { v.map { $0[keyPath: k] }.reduce(0, +) / Double(v.count) }
        let a = punti.filter { $0.quando.timeIntervalSince(primo.quando) <= 90 }
        let b = punti.filter { ultimo.quando.timeIntervalSince($0.quando) <= 90 }
        let prima = media(a, \.batteria), ora = media(b, \.batteria), cambio = ora - prima
        func w(_ mW: Double) -> String { String(Int((mW / 1000).rounded())) }
        // Sotto i 3 W o il 15% è il normale su e giù: la ricarica è stabile.
        guard abs(cambio) >= max(3000, prima * 0.15) else { return "Ricarica stabile: \(w(ora)) W alla batteria" }
        let valori = "\(w(prima)) → \(w(ora)) W alla batteria"
        if cambio > 0 { return "Ricarica in aumento: \(valori)" }
        let motivo: String
        if pct >= 80 { motivo = "normale sopra l'80%" }
        else if case let g = gradi(), g >= 40 { motivo = "batteria calda, \(Int(g.rounded()))°" }
        else if media(b, \.consumo) - media(a, \.consumo) >= -cambio * 0.6 { motivo = "il Mac consuma di più" }
        else if media(a, \.ingresso) - media(b, \.ingresso) >= -cambio * 0.6 { motivo = "arriva meno corrente, batteria al \(pct)%" }
        else { motivo = "batteria al \(pct)%" }
        return "Ricarica in calo: \(valori) · \(motivo)"
    }
}

// Da quanto il Mac è in uso dopo l'ultimo stop.
// Conta solo i risvegli veri: quelli brevi a schermo spento, che macOS fa da solo per posta e aggiornamenti, no.
final class Uso {
    let pref = UserDefaults.standard
    var risveglio: Date?          // nil = nessuno stop da quando il Mac è acceso
    var pronto = false

    static func orarioDiSistema(_ nome: String) -> Date? {
        var t = timeval(), n = MemoryLayout<timeval>.size
        guard sysctlbyname(nome, &t, &n, nil, 0) == 0, t.tv_sec > 0 else { return nil }
        return Date(timeIntervalSince1970: Double(t.tv_sec))
    }
    static var acceso: Date { orarioDiSistema("kern.boottime") ?? Date() }

    func svegliato(_ d: Date = Date()) { risveglio = d; pronto = true; pref.set(d.timeIntervalSince1970, forKey: "risveglio") }

    // All'avvio dell'app: vale l'orario già segnato, se dopo non c'è stato un altro risveglio.
    // Altrimenti lo cerca una volta sola nel registro di macOS, senza bloccare la barra.
    func avvia(_ fatto: @escaping () -> Void) {
        let acceso = Self.acceso, ultimo = Self.orarioDiSistema("kern.waketime"), segnato = Date(timeIntervalSince1970: pref.double(forKey: "risveglio"))
        guard let ultimo, ultimo > acceso else { pronto = true; return fatto() }
        if segnato >= ultimo.addingTimeInterval(-5) { risveglio = segnato; pronto = true; return fatto() }
        DispatchQueue.global(qos: .utility).async {
            let d = Self.dalRegistro().flatMap { $0 > acceso ? $0 : nil }
            DispatchQueue.main.async {
                if !self.pronto { if let d { self.svegliato(d) } else { self.pronto = true } }
                fatto()
            }
        }
    }

    static func dalRegistro() -> Date? {
        let c = Process(), t = Pipe(); c.executableURL = URL(fileURLWithPath: "/bin/sh")
        c.arguments = ["-c", "/usr/bin/pmset -g log | /usr/bin/grep -E '^[0-9-]+ [0-9:]+ [+-][0-9]+ Wake[[:space:]]' | /usr/bin/grep -v 'Wake Requests' | /usr/bin/tail -1"]
        c.standardOutput = t; c.standardError = FileHandle.nullDevice
        guard (try? c.run()) != nil else { return nil }
        let riga = String(decoding: t.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self); c.waitUntilExit()
        return data(riga)
    }
    static func data(_ riga: String) -> Date? {
        let f = DateFormatter(); f.locale = Locale(identifier: "en_US_POSIX"); f.dateFormat = "yyyy-MM-dd HH:mm:ss Z"
        return f.date(from: String(riga.prefix(25)))
    }

    /// "26m", "2h 26m"; oltre un giorno "2g 10h 5m".
    static func durata(_ m: Int) -> String {
        (m >= 1440 ? "\(m / 1440)g " : "") + (m >= 60 ? "\(m % 1440 / 60)h " : "") + "\(m % 60)m"
    }

    static func riga(da: Date, stop: Bool, ora: Date = Date()) -> (uso: String, risveglio: String) {
        let m = max(0, Int(ora.timeIntervalSince(da) / 60)), f = DateFormatter(); f.locale = Locale(identifier: "it_IT")
        f.dateFormat = Calendar.current.isDate(da, inSameDayAs: ora) ? "'alle' H:mm" : "EEEE 'alle' H:mm"
        if ora.timeIntervalSince(da) > 6 * 86400 { f.dateFormat = "'il' d MMMM 'alle' H:mm" }
        return ("In uso da \(durata(m))", (stop ? "Riattivato " : "Acceso ") + f.string(from: da))
    }
    var testo: (uso: String, risveglio: String)? { pronto ? Self.riga(da: risveglio ?? Self.acceso, stop: risveglio != nil) : nil }
}

// L'app aperta da più tempo, tra quelle con un'icona nel Dock. Il Finder non conta: è sempre aperto.
enum AppAperte {
    static func inizio(_ pid: pid_t) -> Date? {
        var i = proc_bsdinfo(); let n = Int32(MemoryLayout<proc_bsdinfo>.size)
        guard proc_pidinfo(pid, PROC_PIDTBSDINFO, 0, &i, n) == n else { return nil }
        return Date(timeIntervalSince1970: Double(i.pbi_start_tvsec))
    }
    typealias App = (nome: String, da: Date, app: NSRunningApplication?)
    static func elenco() -> [App] {
        NSWorkspace.shared.runningApplications.compactMap { a in
            guard a.activationPolicy == .regular, !a.isTerminated, a.bundleIdentifier != "com.apple.finder", let n = a.localizedName, let d = inizio(a.processIdentifier) ?? a.launchDate else { return nil }
            return (n, d, a)
        }.sorted { $0.da < $1.da }
    }
    static func tempo(_ x: App, ora: Date = Date()) -> String { Uso.durata(max(0, Int(ora.timeIntervalSince(x.da) / 60))) }

    /// Come nel menu Batteria di macOS: icona, nome e, in grigio, da quanto è aperta.
    static func titolo(_ x: App, ora: Date = Date()) -> NSAttributedString {
        let f = NSFont.menuFont(ofSize: 0), t = NSMutableAttributedString(string: x.nome, attributes: [.font: f, .foregroundColor: NSColor.labelColor])
        t.append(NSAttributedString(string: "   " + tempo(x, ora: ora), attributes: [.font: f, .foregroundColor: NSColor.secondaryLabelColor]))
        return t
    }
    static func icona(_ x: App) -> NSImage? {
        guard let i = x.app?.icon?.copy() as? NSImage else { return nil }
        i.size = NSSize(width: 20, height: 20); return i
    }
}

// L'app che consuma di più: somma l'energia di tutti i suoi processi negli ultimi 1-2 minuti (il conto lo tiene macOS).
// È l'energia del processore: quella della scheda grafica macOS non la divide per app.
final class Consumi {
    typealias Foto = (quando: TimeInterval, energia: [pid_t: UInt64])
    var vecchia: Foto?, nuova: Foto?
    static func energia(_ p: pid_t) -> UInt64? {
        var u = rusage_info_v6()
        let e = withUnsafeMutablePointer(to: &u) { $0.withMemoryRebound(to: rusage_info_t?.self, capacity: 1) { proc_pid_rusage(p, RUSAGE_INFO_V6, $0) } }
        return e == 0 ? u.ri_energy_nj : nil
    }
    static func foto() -> Foto {
        var v = [pid_t](repeating: 0, count: 4096); let n = proc_listallpids(&v, Int32(v.count * MemoryLayout<pid_t>.size))
        var e: [pid_t: UInt64] = [:]; for p in v.prefix(Int(max(0, n))) { if let x = energia(p) { e[p] = x } }
        return (ProcessInfo.processInfo.systemUptime, e)
    }
    /// Una volta al minuto, dal timer che c'è già.
    func segna() { if let n = nuova, ProcessInfo.processInfo.systemUptime - n.quando < 60 { return }; vecchia = nuova; nuova = Self.foto() }

    // Le pagine di Safari e i comandi lanciati da un'app sono processi a parte: macOS sa di chi sono.
    static let padrone: (pid_t) -> pid_t = {
        guard let s = dlsym(UnsafeMutableRawPointer(bitPattern: -2), "responsibility_get_pid_responsible_for_pid") else { return { $0 } }
        let f = unsafeBitCast(s, to: (@convention(c) (pid_t) -> pid_t).self); return { let q = f($0); return q > 0 ? q : $0 }
    }()
    static func app(_ p: pid_t) -> String? {
        var b = [CChar](repeating: 0, count: 4096); guard proc_pidpath(p, &b, 4096) > 0 else { return nil }
        let q = String(cString: b); return q.range(of: ".app/").map { String(q[..<$0.lowerBound]) + ".app" }
    }
    static func somma(_ a: Foto, _ b: Foto, app: (pid_t) -> String?) -> [(app: String, watt: Double)] {
        let s = b.quando - a.quando; guard s > 0.5 else { return [] }
        var t: [String: Double] = [:]
        for (p, y) in b.energia { let x = a.energia[p] ?? 0; if y > x, let n = app(p) { t[n, default: 0] += Double(y - x) / 1e9 / s } }
        return t.map { ($0.key, $0.value) }.sorted { $0.watt > $1.watt }
    }
    /// La prima, se consuma davvero qualcosa: sotto 0,05 W il Mac è tranquillo e la riga non serve.
    func prima() -> (nome: String, percorso: String, watt: Double)? {
        guard let a = vecchia ?? nuova, let x = Self.somma(a, Self.foto(), app: { Self.app(Self.padrone($0)) ?? Self.app($0) }).first, x.watt >= 0.05 else { return nil }
        let n = FileManager.default.displayName(atPath: x.app); return (n.hasSuffix(".app") ? String(n.dropLast(4)) : n, x.app, x.watt)
    }
}

struct Campione {
    let accumulato: Double   // AccumulatedSystemLoad
    let conteggio: Double    // SystemLoadAccumulatorCount
    let quando: Date
}

// Da macOS 27 le icone nei menu sono nascoste, se l'app non chiede di mostrarle (preferredImageVisibility = visibile).
// Chiesto per nome, così si compila anche con gli strumenti dei macOS precedenti, dove non serve.
func mostraIcona(_ v: NSMenuItem) {
    if v.responds(to: NSSelectorFromString("setPreferredImageVisibility:")) { v.setValue(1, forKey: "preferredImageVisibility") }
}

// Icona del menu: un riquadro di 20 punti, come l'icona dell'app, col simbolo al centro.
// La grandezza segue l'area del simbolo: così quelli larghi e quelli alti sembrano grandi uguali.
// Il simbolo si misura sul disegno vero, perché i margini di Apple cambiano da uno all'altro.
func simboloMenu(_ nome: String) -> NSImage? {
    // sui macOS più vecchi il nome delle batterie è senza "percent"
    guard let i = (NSImage(systemSymbolName: nome, accessibilityDescription: nil) ?? NSImage(systemSymbolName: nome.replacingOccurrences(of: "percent", with: ""), accessibilityDescription: nil))?
        .withSymbolConfiguration(.init(pointSize: 40, weight: .medium)) else { return nil }
    let L = 120
    guard let r = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: L, pixelsHigh: L, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                                   colorSpaceName: .deviceRGB, bytesPerRow: L * 4, bitsPerPixel: 32), let d = r.bitmapData else { return nil }
    NSGraphicsContext.saveGraphicsState(); NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: r)
    i.draw(in: NSRect(origin: .zero, size: i.size)); NSGraphicsContext.restoreGraphicsState()
    var sx = L, dx = 0, giu = L, su = 0
    for y in 0..<L { for x in 0..<L where d[(y * L + x) * 4 + 3] > 25 { sx = min(sx, x); dx = max(dx, x + 1); giu = min(giu, L - y - 1); su = max(su, L - y) } }
    guard dx > sx else { return nil }
    let e = NSRect(x: sx, y: giu, width: dx - sx, height: su - giu), z = min(14 / (e.width * e.height).squareRoot(), 19 / e.width, 16 / e.height), w = e.width * z, h = e.height * z
    let img = NSImage(size: NSSize(width: 20, height: 20), flipped: false) { _ in
        i.draw(in: NSRect(x: 10 - w / 2, y: 10 - h / 2, width: w, height: h), from: e, operation: .sourceOver, fraction: 1); return true
    }
    img.isTemplate = true      // prende da solo il colore del testo, col tema chiaro e scuro
    return img
}

/// Il limite di ricarica di macOS (quello di Impostazioni > Batteria), acceso e spento da qui: lo tiene macOS, quindi vale anche a Mac in stop o con l'app chiusa.
/// Non serve la password. Sui Mac dove non c'è (macOS vecchi o processori Intel) `leggi` dà nil e l'opzione non compare.
enum Limite {
    /// Tempo Batteria e i Riquadri si avvisano, così il tasto è giusto in tutti e due.
    static let cambiato = Notification.Name("com.tempobatteria.limite")
    static let scelto = 80, coda = DispatchQueue(label: "limite", qos: .utility)
    private static let cliente: NSObject? = {
        guard dlopen("/System/Library/PrivateFrameworks/PowerUI.framework/PowerUI", RTLD_LAZY) != nil, let c = NSClassFromString("PowerUISmartChargeClient") as? NSObject.Type,
              let v = (c as AnyObject).perform(NSSelectorFromString("alloc"))?.takeUnretainedValue().perform(NSSelectorFromString("initWithClientName:"), with: "Tempo Batteria")?.takeRetainedValue() as? NSObject,
              ["isMCLSupported", "isMCLCurrentlyEnabled:", "getMCLLimitWithError:", "setMCLLimit:error:"].allSatisfy({ v.responds(to: NSSelectorFromString($0)) }) else { return nil }
        typealias F = @convention(c) (NSObject, Selector) -> Bool; let s = NSSelectorFromString("isMCLSupported")
        return unsafeBitCast(v.method(for: s), to: F.self)(v, s) ? v : nil
    }()
    /// 100 = nessun limite, 80 = si ferma all'80%, nil = questo Mac non lo permette. Aspetta la risposta di macOS: si chiama fuori dal filo principale.
    static func leggi() -> Int? {
        guard let c = cliente else { return nil }; var e: NSError?
        typealias S = @convention(c) (NSObject, Selector, UnsafeMutablePointer<NSError?>) -> UInt64; typealias L = @convention(c) (NSObject, Selector, UnsafeMutablePointer<NSError?>) -> UInt8
        let s = NSSelectorFromString("isMCLCurrentlyEnabled:"), l = NSSelectorFromString("getMCLLimitWithError:")
        let stato = unsafeBitCast(c.method(for: s), to: S.self)(c, s, &e); guard e == nil else { return nil }
        let q = Int(unsafeBitCast(c.method(for: l), to: L.self)(c, l, &e)); guard e == nil else { return nil }
        return stato == 1 && (50..<100).contains(q) ? q : 100
    }
    @discardableResult static func metti(_ q: Int) -> Bool {
        guard let c = cliente else { return false }; var e: NSError?; typealias F = @convention(c) (NSObject, Selector, UInt8, UnsafeMutablePointer<NSError?>) -> Bool
        let s = NSSelectorFromString("setMCLLimit:error:"); let ok = unsafeBitCast(c.method(for: s), to: F.self)(c, s, UInt8(q), &e) && e == nil
        DistributedNotificationCenter.default().postNotificationName(cambiato, object: nil, userInfo: nil, deliverImmediately: true); return ok
    }
    /// Sopra il limite macOS fa scendere la batteria anche col caricatore attaccato, e poi la tiene lì. Minuti che mancano (0 = pochi dati), nil se non sta scendendo per questo.
    static func discesa(pct: Int, limite: Int?, attaccato: Bool, inCarica: Bool, corrente: Double, media: Double = 0, capacita: Double) -> Int? {
        guard attaccato, !inCarica, let q = limite, q < 100, pct > q, corrente < -50 else { return nil }
        let m = Double(pct - q) / 100 * capacita / (media > 50 ? media : -corrente) * 60      // col consumo medio: quello del momento fa ballare il numero
        return capacita > 0 && m < 24 * 60 ? max(1, Int(m.rounded())) : 0
    }
    /// "all'80%", "al 90%".
    static func al(_ q: Int) -> String { ([1, 8, 11].contains(q) || (80...89).contains(q) ? "all'" : "al ") + "\(q)%" }
    /// A passi di 5 minuti: il consumo cambia di continuo e il numero non deve ballare.
    static func circa(_ m: Int) -> String { let x = m < 10 ? m : Int((Double(m) / 5).rounded()) * 5; return x < 60 ? "circa \(x) min" : "circa \(x / 60):" + (x % 60 < 10 ? "0" : "") + "\(x % 60)" }
    /// Nella barra, al posto dei watt: "~10 min". Con pochi dati solo il traguardo.
    static func barra(_ m: Int, _ q: Int) -> String { m > 0 ? circa(m).replacingOccurrences(of: "circa ", with: "~") : "→ \(q)%" }
    /// L'ultimo valore letto: durante la discesa si ricontrolla ogni minuto, perché il limite si cambia anche da Impostazioni o dai Riquadri.
    static var ultimo: Int?, chiesto = Date.distantPast, saputo: () -> Void = {}
    static func ricontrolla() {
        guard Date().timeIntervalSince(chiesto) > 60 else { return }; chiesto = Date()
        coda.async { let q = leggi(); DispatchQueue.main.async { if ultimo != q { ultimo = q; saputo() } } }
    }
}

/// La salute della batteria: la capacità massima ufficiale di macOS, la stessa di Impostazioni > Batteria. Cambia in mesi, quindi si legge una volta al giorno.
struct Salute: Equatable { var pct = 0, normale = true
    static let coda = DispatchQueue(label: "salute", qos: .utility), pref = UserDefaults.standard
    static func ricordata() -> Salute? { let p = pref.integer(forKey: "salute"); return p > 0 ? Salute(pct: p, normale: !pref.bool(forKey: "saluteDaVedere")) : nil }
    static func vecchia(_ ora: Date = Date()) -> Bool { let t = pref.double(forKey: "saluteAlle"); return ora.timeIntervalSince1970 - t > 86400 || ora.timeIntervalSince1970 < t }
    static func capisci(_ d: Data) -> Salute? {
        func cerca(_ v: Any) -> [String: Any]? { if let m = v as? [String: Any] { if let x = m["sppower_battery_health_info"] as? [String: Any] { return x }; for y in m.values { if let x = cerca(y) { return x } } }; if let a = v as? [Any] { for y in a { if let x = cerca(y) { return x } } }; return nil }
        guard let j = try? JSONSerialization.jsonObject(with: d), let m = cerca(j), let c = m["sppower_battery_health_maximum_capacity"] as? String, let p = Int(c.filter(\.isNumber)), (1...100).contains(p) else { return nil }
        let s = (m["sppower_battery_health"] as? String ?? "").lowercased(); return Salute(pct: p, normale: s.isEmpty || s.contains("good") || s.contains("normal"))
    }
    /// Un controllo leggero: chiede a macOS solo se l'ultimo valore ha più di un giorno.
    static func aggiorna(_ fatto: @escaping (Salute) -> Void) {
        guard vecchia() else { return }; pref.set(Date().timeIntervalSince1970, forKey: "saluteAlle")
        coda.async { let c = Process(), t = Pipe(); c.executableURL = URL(fileURLWithPath: "/usr/sbin/system_profiler"); c.arguments = ["SPPowerDataType", "-json"]; c.standardOutput = t; c.standardError = FileHandle.nullDevice
            guard (try? c.run()) != nil else { return }; let d = t.fileHandleForReading.readDataToEndOfFile(); c.waitUntilExit(); guard let s = capisci(d) else { return }
            pref.set(s.pct, forKey: "salute"); pref.set(!s.normale, forKey: "saluteDaVedere"); DispatchQueue.main.async { fatto(s) } }
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
    let menu = NSMenu()
    let rigaCarica = NSMenuItem(title: "", action: nil, keyEquivalent: "")
    let rigaAutonomia = NSMenuItem(title: "", action: nil, keyEquivalent: "")
    let rigaDettagli = NSMenuItem(title: "", action: nil, keyEquivalent: "")
    let rigaConsumo = NSMenuItem(title: "", action: nil, keyEquivalent: "")
    let rigaFonte = NSMenuItem(title: "", action: nil, keyEquivalent: "")
    let rigaRisveglio = NSMenuItem(title: "", action: nil, keyEquivalent: "")
    let rigaEntrano = NSMenuItem(title: "", action: nil, keyEquivalent: "")
    let rigaCaricatore = NSMenuItem(title: "", action: nil, keyEquivalent: "")
    let rigaIntermittenza = NSMenuItem(title: "", action: nil, keyEquivalent: "")
    let rigaAndamento = NSMenuItem(title: "", action: nil, keyEquivalent: "")
    let rigaUso = NSMenuItem(title: "", action: nil, keyEquivalent: "")
    let titoloApp = NSMenuItem(title: "App aperta da più tempo", action: nil, keyEquivalent: "")
    let rigaApp = NSMenuItem(title: "", action: #selector(mostraApp), keyEquivalent: "")
    let rigaSalute = NSMenuItem(title: "", action: nil, keyEquivalent: "")
    let rigaLimite = NSMenuItem(title: "", action: #selector(cambiaLimite), keyEquivalent: "")
    let spazioLimite = NSMenuItem.separator()
    var limite: Int?
    var appVecchia: NSRunningApplication?
    let titoloConsuma = NSMenuItem(title: "App che consuma di più", action: nil, keyEquivalent: "")
    let rigaConsuma = NSMenuItem(title: "", action: #selector(mostraConsuma), keyEquivalent: "")
    let spazioConsuma = NSMenuItem.separator()
    let consumi = Consumi()
    let uso = Uso()
    var timer: Timer?
    let stima = Stima()
    let avvisi = Avvisi()
    var ultimoCalcolo: Date?
    var disegnato = ""            // testo e colore già in barra

    func applicationDidFinishLaunching(_ notification: Notification) {
        Limite.saputo = { [weak self] in self?.update(subito: true) }
        // Righe solo da leggere, ma a colore pieno: spente, le icone quasi non si vedrebbero.
        for v in [rigaCarica, rigaAndamento, rigaAutonomia, rigaDettagli, rigaConsumo, rigaFonte, rigaSalute, rigaEntrano, rigaCaricatore, rigaIntermittenza, rigaUso, rigaRisveglio] {
            v.target = self; v.action = #selector(soloDaLeggere)
        }
        titoloApp.isEnabled = false
        rigaApp.target = self
        menu.addItem(rigaCarica)
        menu.addItem(rigaAutonomia)
        menu.addItem(rigaDettagli)
        menu.addItem(rigaConsumo)
        menu.addItem(rigaFonte)
        metti("heart", rigaSalute); mostraSalute(Salute.ricordata())
        menu.addItem(rigaSalute)
        menu.addItem(rigaEntrano)
        menu.addItem(rigaCaricatore)
        menu.addItem(rigaAndamento)
        menu.addItem(rigaIntermittenza)
        menu.addItem(spazioLimite)
        rigaLimite.target = self; metti("arrow.up.to.line", rigaLimite); mostraLimite(nil)
        menu.addItem(rigaLimite)
        menu.addItem(.separator())
        menu.addItem(rigaUso)
        menu.addItem(rigaRisveglio)
        menu.addItem(.separator())
        titoloConsuma.isEnabled = false; rigaConsuma.target = self
        menu.addItem(titoloConsuma)
        menu.addItem(rigaConsuma)
        menu.addItem(spazioConsuma)
        menu.addItem(titoloApp)
        menu.addItem(rigaApp)
        menu.addItem(.separator())
        let esci = NSMenuItem(title: "Esci da Tempo Batteria", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        metti("xmark", esci)
        menu.addItem(esci)
        for (v, n) in [(rigaCarica, "battery.100percent.bolt"), (rigaAutonomia, "hourglass"), (rigaConsumo, "gauge.with.dots.needle.50percent"),
                       (rigaEntrano, "bolt"), (rigaCaricatore, "powerplug"), (rigaIntermittenza, "exclamationmark.triangle"), (rigaUso, "laptopcomputer")] { metti(n, v) }
        menu.delegate = self
        item.menu = menu
        update()
        Salute.aggiorna { [weak self] in self?.mostraSalute($0) }
        uso.avvia { [weak self] in self?.mostraUso() }
        NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.didWakeNotification, object: nil, queue: .main) { [weak self] _ in
            self?.uso.svegliato(); self?.mostraUso()
        }

        // Aggiorna ogni 10 secondi e subito quando si attacca/stacca l'alimentatore.
        timer = Timer.scheduledTimer(withTimeInterval: 10, repeats: true) { [weak self] _ in
            self?.update(); self?.consumi.segna()
        }
        timer?.tolerance = 2      // macOS può unire questo risveglio ad altri
        consumi.segna()
        let ctx = UnsafeMutableRawPointer(Unmanaged.passUnretained(self).toOpaque())
        if let src = IOPSNotificationCreateRunLoopSource({ ctx in
            guard let ctx else { return }
            Unmanaged<AppDelegate>.fromOpaque(ctx).takeUnretainedValue().update(subito: true)
        }, ctx)?.takeRetainedValue() {
            CFRunLoopAddSource(CFRunLoopGetMain(), src, .defaultMode)
        }
    }

    func update(subito: Bool = false) {
        // Al massimo un calcolo ogni 5 secondi, anche se macOS avvisa più spesso
        // (tranne quando si attacca o stacca il caricatore).
        if !subito, let ultimo = ultimoCalcolo, Date().timeIntervalSince(ultimo) < 5 { return }
        ultimoCalcolo = Date()
        let r = stima.calcola()
        avvisi.controlla(pct: r.pct, attaccato: r.attaccato, pieno: r.pieno)
        // Ridisegno solo se cambia il testo o il colore, per non far lavorare la barra dei menu.
        let testo = titoloBarra(r)
        let chiave = testo.string + (r.siScarica ? "!" : r.ottimizzato ? "+" : "")
        if chiave != disegnato { disegnato = chiave; item.button?.attributedTitle = testo }
        let riga = "Autonomia stimata: \(r.autonomia)"
        if rigaAutonomia.title != riga { rigaAutonomia.title = riga }
        imposta(rigaDettagli, r.dettagli)
        imposta(rigaConsumo, r.consumo)
        imposta(rigaFonte, r.fonte.isEmpty ? nil : r.fonte)
        metti(r.iconaFonte, rigaFonte)
        imposta(rigaCarica, r.carica)
        imposta(rigaEntrano, r.entrano)
        imposta(rigaCaricatore, r.caricatore)
        imposta(rigaIntermittenza, r.intermittenza)
        imposta(rigaAndamento, r.andamento)
        // su macOS 13 la linea piatta può mancare
        metti(NSImage(systemSymbolName: r.iconaAndamento, accessibilityDescription: nil) == nil ? "chart.xyaxis.line" : r.iconaAndamento, rigaAndamento)
    }

    // Uso e app si calcolano solo quando apri il menu: da chiuso non costano niente.
    func menuWillOpen(_ m: NSMenu) {
        mostraUso()
        Salute.aggiorna { [weak self] in self?.mostraSalute($0) }
        // macOS risponde in meno di un millesimo; se non risponde, il menu si apre lo stesso con l'ultimo valore.
        let pronto = DispatchSemaphore(value: 0); var q: Int?
        Limite.coda.async { q = Limite.leggi(); pronto.signal() }
        if pronto.wait(timeout: .now() + 0.3) == .success { mostraLimite(q); update(subito: true) }
        let c = consumi.prima()
        for v in [titoloConsuma, rigaConsuma, spazioConsuma] { v.isHidden = c == nil }
        if let c {
            rigaConsuma.title = c.nome; rigaConsuma.representedObject = c.percorso; rigaConsuma.toolTip = "Clicca per aprire \(c.nome)"
            let i = NSWorkspace.shared.icon(forFile: c.percorso).copy() as? NSImage; i?.size = NSSize(width: 20, height: 20); rigaConsuma.image = i; mostraIcona(rigaConsuma)
        }
        let x = AppAperte.elenco().first
        titoloApp.isHidden = x == nil; rigaApp.isHidden = x == nil
        guard let x else { return }
        rigaApp.attributedTitle = AppAperte.titolo(x); rigaApp.image = AppAperte.icona(x); mostraIcona(rigaApp); appVecchia = x.app
        rigaApp.toolTip = "Clicca per aprire \(x.nome)"
    }
    // Il limite di ricarica: un clic lo accende all'80%, un altro lo spegne.
    static func titoloLimite(_ q: Int) -> NSAttributedString {
        let f = NSFont.menuFont(ofSize: 0), t = NSMutableAttributedString(string: "Limite di ricarica all'80%", attributes: [.font: f])
        if q < 100, q != 80 { t.mutableString.setString("Limite di ricarica al \(q)%") }
        t.append(NSAttributedString(string: q < 100 ? "   attivo" : "   spento", attributes: [.font: f, .foregroundColor: q < 100 ? NSColor.systemGreen : NSColor.secondaryLabelColor]))
        return t
    }
    func mostraSalute(_ s: Salute?) { imposta(rigaSalute, s.map { "Salute della batteria: \($0.pct)% · \($0.normale ? "normale" : "da controllare")" }) }
    func mostraLimite(_ q: Int?) {
        limite = q; if q != nil { Limite.ultimo = q }; rigaLimite.isHidden = q == nil; spazioLimite.isHidden = q == nil
        guard let q else { return }
        rigaLimite.attributedTitle = Self.titoloLimite(q)
        rigaLimite.toolTip = q < 100 ? "Se la batteria è sopra, scende \(Limite.al(q)) e resta lì. Clicca per caricare fino al 100%" : "Clicca per tenere la batteria all'80%: se è sopra, scende anche col caricatore attaccato"
    }
    @objc func cambiaLimite() {
        guard let q = limite else { return }; let n = q < 100 ? 100 : Limite.scelto
        mostraLimite(n); Limite.coda.async { Limite.metti(n) }
    }
    @objc func soloDaLeggere() {}
    @objc func mostraApp() { appVecchia?.activate() }
    @objc func mostraConsuma() {
        let p = rigaConsuma.representedObject as? String
        NSWorkspace.shared.runningApplications.first { $0.bundleURL?.path == p }?.activate()
    }

    func mostraUso() {
        imposta(rigaUso, uso.testo?.uso ?? "In uso: lo sto leggendo"); imposta(rigaRisveglio, uso.testo?.risveglio)
        metti(uso.risveglio == nil ? "power" : "sunrise", rigaRisveglio)      // acceso, o riattivato dopo uno stop
    }

    // Simbolo davanti alla riga, ridisegnato solo se cambia.
    func metti(_ nome: String, _ v: NSMenuItem) {
        guard v.representedObject as? String != nome else { return }
        v.representedObject = nome
        v.image = simboloMenu(nome); mostraIcona(v)
    }

    // Riga del menu facoltativa: nascosta se non c'è niente da dire.
    func imposta(_ voce: NSMenuItem, _ testo: String?) {
        if voce.title != (testo ?? "") { voce.title = testo ?? "" }
        if voce.isHidden != (testo == nil) { voce.isHidden = testo == nil }
    }
}

final class Stima {
    var campioni: [Campione] = []
    var storicoIngresso: [(quando: Date, mW: Double)] = []   // ultimi 5 minuti col caricatore
    var andamento = Andamento()
    let finestra: TimeInterval = 10 * 60   // media dei consumi sugli ultimi 10 minuti

    // Tutte le proprietà della batteria dal registro di sistema.
    func proprietaBatteria() -> [String: Any]? {
        let service = IOServiceGetMatchingService(kIOMainPortDefault,
                                                  IOServiceMatching("AppleSmartBattery"))
        guard service != 0 else { return nil }
        defer { IOObjectRelease(service) }
        var props: Unmanaged<CFMutableDictionary>?
        guard IORegistryEntryCreateCFProperties(service, &props, kCFAllocatorDefault, 0) == KERN_SUCCESS,
              let dict = props?.takeRetainedValue() as? [String: Any] else { return nil }
        return dict
    }

    // Temperatura della batteria: sui Mac recenti sta nel blocco AppleSmartBatteryPack. 0 = non si legge.
    func gradiBatteria() -> Double {
        for nome in ["AppleSmartBatteryPack", "AppleSmartBattery"] {
            let s = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching(nome))
            guard s != 0 else { continue }
            defer { IOObjectRelease(s) }
            func leggi(_ k: String) -> Any? { IORegistryEntryCreateCFProperty(s, k as CFString, kCFAllocatorDefault, 0)?.takeRetainedValue() }
            if let t = numero((leggi("BatteryData") as? [String: Any])?["Temperature"]) ?? numero(leggi("Temperature")), t > 0 { return t / 100 }
        }
        return 0
    }

    func numero(_ v: Any?) -> Double? { (v as? NSNumber)?.doubleValue }

    // Consumo medio in milliwatt sugli ultimi 10 minuti (o quello del momento, all'avvio).
    func consumoMedio(_ tele: [String: Any]) -> Double? {
        let adesso = Date()
        if let acc = numero(tele["AccumulatedSystemLoad"]),
           let cnt = numero(tele["SystemLoadAccumulatorCount"]) {
            // Se i contatori ripartono da zero, ricomincio la media.
            if let ultimo = campioni.last, acc < ultimo.accumulato || cnt < ultimo.conteggio {
                campioni.removeAll()
            }
            campioni.append(Campione(accumulato: acc, conteggio: cnt, quando: adesso))
            campioni.removeAll { adesso.timeIntervalSince($0.quando) > finestra }
            if let primo = campioni.first, let ultimo = campioni.last,
               ultimo.conteggio > primo.conteggio {
                let media = (ultimo.accumulato - primo.accumulato) / (ultimo.conteggio - primo.conteggio)
                if media > 300 { return media }
            }
        }
        if let istantaneo = numero(tele["SystemLoad"]), istantaneo > 300 { return istantaneo }
        return nil
    }

    func calcola() -> Risultato {
        var r = Risultato()
        guard let p = proprietaBatteria() else {
            r.dettagli = "Nessuna batteria trovata"
            return r
        }
        let dati = p["BatteryData"] as? [String: Any] ?? [:]
        let tele = p["PowerTelemetryData"] as? [String: Any] ?? [:]
        let mAh = numero(dati["RemainingCapacity"]) ?? numero(dati["AppleRawCurrentCapacity"])
            ?? numero(p["AppleRawCurrentCapacity"]) ?? 0
        let mV = numero(p["Voltage"]) ?? 0
        let pct = Int(numero(p["CurrentCapacity"]) ?? 0)
        let attaccato = (p["ExternalConnected"] as? Bool) ?? false
        let inCarica = (p["IsCharging"] as? Bool) ?? false
        let pieno = (p["FullyCharged"] as? Bool) ?? false
        r.pct = pct
        r.attaccato = attaccato
        r.pieno = pieno
        let energia = mAh * mV / 1000        // milliwattora rimasti

        r.fonte = (attaccato ? (inCarica ? "In carica" : "Con l'alimentatore") : "A batteria") + " · \(pct)%"
        r.iconaFonte = "battery.\(pct >= 88 ? 100 : pct >= 63 ? 75 : pct >= 38 ? 50 : pct >= 13 ? 25 : 0)percent"
        let media = consumoMedio(tele)
        if let mW = media, energia > 0 {
            let minuti = min(Int((energia / mW * 60).rounded()), 99 * 60 + 59)
            r.autonomia = hm(minuti)
            r.consumo = "Consumo medio: \(watt(mW, decimali: 1)) W"
        }

        // Col caricatore attaccato: potenza in ingresso (milliwatt) e tempo alla carica completa.
        let ingresso = numero(tele["SystemPowerIn"]) ?? 0
        let consumoOra = numero(tele["SystemLoad"]) ?? 0
        // Corrente della batteria in mA: negativa = si sta scaricando.
        // Il Mac la dà come numero senza segno a 64 bit, quindi la riconverto.
        var corrente = 0.0
        if let n = p["Amperage"] as? NSNumber { corrente = Double(Int64(bitPattern: n.uint64Value)) }
        r.siScarica = attaccato && !pieno && pct < 100 && (corrente < -50 || consumoOra > ingresso + 1000)
        // Sopra il limite di ricarica: scende apposta, quindi niente arancione e niente allarmi sul caricatore.
        var scende: Int?
        if attaccato, !inCarica, corrente < -50, caricaLimitata(p) {
            Limite.ricontrolla()
            scende = Limite.discesa(pct: pct, limite: Limite.ultimo, attaccato: attaccato, inCarica: inCarica, corrente: corrente, media: mV > 0 ? (media ?? 0) / mV * 1000 : 0, capacita: numero(dati["FullChargeCapacity"]) ?? numero(dati["AppleRawMaxCapacity"]) ?? numero(p["AppleRawMaxCapacity"]) ?? 0)
            if scende != nil { r.siScarica = false }
        }
        let nominale = numero((p["AdapterDetails"] as? [String: Any])?["Watts"]) ?? 0
        let daCaricatore = nominale > 0 ? "Caricatore da \(Int(nominale)) W" : "Caricatore attaccato"
        if attaccato {
            // Il valore vero di adesso: se il caricatore non dà corrente, è 0 W.
            r.potenza = scende.flatMap { m in Limite.ultimo.map { Limite.barra(m, $0) } } ?? "\(watt(ingresso, decimali: 0)) W"
            let daCorrente = ingresso >= 500
            // Carica ferma apposta: attaccato, corrente che arriva, batteria né in carica né in scarica.
            let ferma = daCorrente && !inCarica && !pieno && pct < 100 && abs(corrente) < 50
            r.ottimizzato = scende != nil || ferma && !r.siScarica && caricaLimitata(p)
            if let m = scende, let q = Limite.ultimo {
                r.carica = m > 0 ? "\(Limite.al(q).prefix(1).uppercased() + Limite.al(q).dropFirst()) tra \(Limite.circa(m))" : "Scende \(Limite.al(q))"
            } else if r.ottimizzato {
                r.carica = "Carica in pausa: caricamento ottimizzato"
            } else if pieno || pct >= 100 {
                r.carica = "Batteria carica"
            } else if !daCorrente {
                r.carica = "Carica completa: ora il caricatore non dà corrente"
            } else if let m = minutiAllaCarica(p) {
                r.carica = "Carica completa tra \(hm(m))"
            } else if consumoOra > ingresso + 1000 {
                r.carica = "Carica completa: mai, il caricatore non basta"
            } else {
                r.carica = "Carica completa: sto calcolando"
            }
            r.entrano = "Entrano \(watt(ingresso, decimali: 1)) W"
            r.caricatore = daCaricatore + (scende != nil ? "" : !daCorrente ? " · ora non dà corrente" : consumoOra > ingresso + 1000 ? " · non basta" : "")

            // Il caricatore va e viene? Guardo gli ultimi 5 minuti.
            let adesso = Date()
            if scende != nil { storicoIngresso.removeAll() }      // durante la discesa il caricatore è a riposo: non è un guasto
            storicoIngresso.append((adesso, ingresso))
            storicoIngresso.removeAll { adesso.timeIntervalSince($0.quando) > 5 * 60 }
            r.intermittenza = vaEViene(storicoIngresso.map { ($0.quando.timeIntervalSince(adesso), $0.mW) })
        } else {
            storicoIngresso.removeAll()
        }

        // Andamento: solo mentre carica davvero. Se il caricatore va e viene lo dice già l'altra riga.
        if attaccato, inCarica, !pieno, corrente > 0 {
            andamento.aggiungi(.init(quando: Date(), batteria: corrente * mV / 1000, ingresso: ingresso, consumo: consumoOra))
            if r.intermittenza == nil { r.andamento = andamento.riga(pct: pct, gradi: gradiBatteria) }
        } else {
            andamento.punti.removeAll()
            if attaccato { r.andamento = scende != nil ? "Scende apposta, poi resta \(Limite.al(Limite.ultimo ?? 80))" : r.siScarica ? "Ricarica assente: la batteria cala" : pieno || pct >= 100 ? "Ricarica finita" : "Ricarica ferma \([1, 8, 11].contains(pct) || (80...89).contains(pct) ? "all'" : "al ")\(pct)%" }
        }
        if let t = r.andamento {
            r.iconaAndamento = t.contains("in aumento") ? "chart.line.uptrend.xyaxis" : t.contains("in calo") || t.contains("cala") || t.contains("Scende") ? "chart.line.downtrend.xyaxis" : "chart.line.flattrend.xyaxis"
        }
        return r
    }

    // letture = (secondi, milliwatt). Appena attaccato il caricatore parte da 0 W per qualche secondo: è normale,
    // quindi si contano solo le letture da quando arriva corrente.
    func vaEViene(_ letture: [(Double, Double)]) -> String? {
        let v = Array(letture.drop { $0.1 < 500 })
        guard let primo = v.first, let ultimo = v.last, ultimo.0 - primo.0 >= 60 else { return nil }
        let con = v.filter { $0.1 >= 500 }.count
        guard con < v.count else { return nil }
        let quota = Int((Double(con) / Double(v.count) * 100).rounded()), media = v.map { $0.1 }.reduce(0, +) / Double(v.count)
        return "Va e viene: corrente per il \(quota)% del tempo negli ultimi \(max(1, Int(((ultimo.0 - primo.0) / 60).rounded()))) min, in media \(watt(media, decimali: 1)) W"
    }

    // Il motivo per cui la batteria non carica: il segnale 0x1000000 è il limite deciso da macOS.
    // Se manca, lo chiedo a macOS (pmset -g battlimit), al massimo ogni 5 minuti e solo a carica ferma.
    static let segnaleLimite: UInt64 = 0x1000000
    private var limiteChiesto = Date.distantPast, limiteAttivo = false
    func caricaLimitata(_ p: [String: Any]) -> Bool {
        if let n = (p["ChargerData"] as? [String: Any])?["NotChargingReason"] as? NSNumber, n.uint64Value & Self.segnaleLimite != 0 { return true }
        if Date().timeIntervalSince(limiteChiesto) > 300 {
            limiteChiesto = Date(); limiteAttivo = false
            let c = Process(), t = Pipe(); c.executableURL = URL(fileURLWithPath: "/usr/bin/pmset"); c.arguments = ["-g", "battlimit"]
            c.standardOutput = t; c.standardError = FileHandle.nullDevice
            if (try? c.run()) != nil {
                limiteAttivo = String(decoding: t.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self).contains("chargeSocLimitReason")
                c.waitUntilExit()
            }
        }
        return limiteAttivo
    }

    // Minuti alla carica completa: la stima di macOS (la stessa di Monitoraggio Attività),
    // altrimenti quella della batteria (AvgTimeToFull). nil se nessuna delle due c'è.
    func minutiAllaCarica(_ p: [String: Any]) -> Int? {
        let blob = IOPSCopyPowerSourcesInfo().takeRetainedValue()
        let lista = IOPSCopyPowerSourcesList(blob).takeRetainedValue() as [CFTypeRef]
        if let ps = lista.first,
           let d = IOPSGetPowerSourceDescription(blob, ps)?.takeUnretainedValue() as? [String: Any],
           let m = d[kIOPSTimeToFullChargeKey] as? Int, m > 0 {
            return m
        }
        if let m = numero(p["AvgTimeToFull"]), m > 0, m < 65535 { return Int(m) }
        return nil
    }

    func watt(_ mW: Double, decimali: Int) -> String {
        String(format: "%.\(decimali)f", mW / 1000).replacingOccurrences(of: ".", with: ",")
    }

    func hm(_ m: Int) -> String { String(format: "%d:%02d", m / 60, m % 60) }
}

// Testo della barra: a batteria l'autonomia, col caricatore solo i watt,
// tutti e due nel font condensed. Cifre a larghezza fissa, così il testo non balla.
func titoloBarra(_ r: Risultato) -> NSAttributedString {
    let dimensione = NSFont.menuBarFont(ofSize: 0).pointSize
    let cifreFisse: [NSFontDescriptor.AttributeName: Any] = [.featureSettings: [[
        NSFontDescriptor.FeatureKey.typeIdentifier: kNumberSpacingType,
        NSFontDescriptor.FeatureKey.selectorIdentifier: kMonospacedNumbersSelector]]]
    let base = NSFont.systemFont(ofSize: dimensione, weight: .regular, width: .condensed)
    let condensato = NSFont(descriptor: base.fontDescriptor.addingAttributes(cifreFisse),
                            size: dimensione) ?? base
    if let p = r.potenza {
        // Caricatore che non basta: i watt diventano arancioni, senza simboli, per risparmiare spazio.
        return NSAttributedString(string: p, attributes: [.font: condensato,
                                                          .foregroundColor: r.siScarica ? NSColor.systemOrange : r.ottimizzato ? NSColor.systemGreen : NSColor.labelColor])
    }
    return NSAttributedString(string: r.autonomia,
                              attributes: [.font: condensato, .foregroundColor: NSColor.labelColor])
}

// Anteprima per controllo: disegna il testo della barra su sfondo chiaro e scuro, ingrandito.
func salvaAnteprima(_ testo: NSAttributedString, in percorso: String) {
    let scala: CGFloat = 6
    let sz = testo.size()
    let riga = sz.height + 10
    let punti = NSSize(width: sz.width + 20, height: riga * 2)
    guard let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(punti.width * scala),
                                     pixelsHigh: Int(punti.height * scala), bitsPerSample: 8,
                                     samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                                     colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)
    else { return }
    rep.size = punti
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    NSColor(white: 0.92, alpha: 1).setFill()
    NSRect(x: 0, y: riga, width: punti.width, height: riga).fill()
    NSAppearance(named: .aqua)?.performAsCurrentDrawingAppearance {
        testo.draw(at: NSPoint(x: 10, y: riga + 5))
    }
    NSColor(white: 0.12, alpha: 1).setFill()
    NSRect(x: 0, y: 0, width: punti.width, height: riga).fill()
    NSAppearance(named: .darkAqua)?.performAsCurrentDrawingAppearance {
        testo.draw(at: NSPoint(x: 10, y: 5))
    }
    NSGraphicsContext.restoreGraphicsState()
    try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: percorso))
}

// Prova grafica del triangolo: --anteprima-scarica file.png
if let i = CommandLine.arguments.firstIndex(of: "--anteprima-scarica"), i + 1 < CommandLine.arguments.count {
    var r = Stima().calcola()
    r.potenza = r.potenza ?? "0 W"
    r.siScarica = true
    salvaAnteprima(titoloBarra(r), in: CommandLine.arguments[i + 1])
    exit(0)
}

if let i = CommandLine.arguments.firstIndex(of: "--anteprima"), i + 1 < CommandLine.arguments.count {
    salvaAnteprima(titoloBarra(Stima().calcola()), in: CommandLine.arguments[i + 1])
    exit(0)
}

// Prova del menu vero, con le righe e le icone che disegna macOS: --foto-menu file.png
if let i = CommandLine.arguments.firstIndex(of: "--foto-menu"), i + 1 < CommandLine.arguments.count {
    let app = NSApplication.shared, d = AppDelegate(); app.setActivationPolicy(.accessory); app.delegate = d; let dove = CommandLine.arguments[i + 1]
    let t = Timer(timeInterval: 2, repeats: false) { _ in
        let w = NSApp.windows.first { String(describing: type(of: $0)).contains("Menu") }
        if let v = w?.contentView, let b = v.bitmapImageRepForCachingDisplay(in: v.bounds) {
            v.cacheDisplay(in: v.bounds, to: b)
            let z = NSImage(size: v.bounds.size, flipped: false) { q in NSColor(white: 0.16, alpha: 1).setFill(); q.fill(); return b.draw(in: q, from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil) }
            if let y = z.tiffRepresentation, let r = NSBitmapImageRep(data: y) { try? r.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: dove)) }
        } else { print("menu non trovato:", NSApp.windows.map { String(describing: type(of: $0)) }) }
        exit(0)
    }
    RunLoop.main.add(t, forMode: .common); RunLoop.main.add(t, forMode: .eventTracking)
    DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) { d.menu.appearance = NSAppearance(named: .darkAqua); d.menu.popUp(positioning: nil, at: NSPoint(x: 300, y: 800), in: nil); print("menu chiuso subito"); exit(1) }
    app.run()
}

// Prova dei suoni: --prova-suoni fa sentire l'avviso dell'80% e poi quello del 100%.
if CommandLine.arguments.contains("--prova-suoni") {
    let a = Avvisi()
    a.suono80()
    DispatchQueue.main.asyncAfter(deadline: .now() + 3) { a.suono100() }
    RunLoop.main.run(until: Date().addingTimeInterval(9))
    exit(0)
}

// Prova dell'andamento con dati finti: --prova-andamento
if CommandLine.arguments.contains("--prova-andamento") {
    func prova(_ nome: String, _ atteso: String, minuti: Double = 10, da: (Double, Double, Double), a: (Double, Double, Double), pct: Int = 45, gradi: Double = 30, buco: Bool = false) {
        var x = Andamento(); let t0 = Date(timeIntervalSince1970: 0), n = Int(minuti * 6)
        for k in 0...n {
            let f = Double(k) / Double(n), balla = k % 2 == 0 ? 600.0 : -600
            func v(_ p: Double, _ q: Double) -> Double { (p + (q - p) * f) * 1000 }
            x.aggiungi(.init(quando: t0.addingTimeInterval(Double(k) * 10 + (buco && k > n / 2 ? 600 : 0)), batteria: v(da.0, a.0) + balla, ingresso: v(da.1, a.1), consumo: v(da.2, a.2)))
        }
        let r = x.riga(pct: pct, gradi: { gradi }); print(r.contains(atteso) ? "OK  " : "ERR ", nome, "→", r)
    }
    func scesa(_ n: String, _ atteso: Int?, _ p: Int, _ q: Int?, _ att: Bool = true, _ car: Bool = false, _ c: Double = -930) { let r = Limite.discesa(pct: p, limite: q, attaccato: att, inCarica: car, corrente: c, capacita: 4720); print(r == atteso ? "OK  " : "ERR ", n, "→", r as Any) }
    for (m, v) in [(4, "~4 min"), (12, "~10 min"), (33, "~35 min"), (80, "~1:20"), (63, "~1:05"), (58, "~1:00"), (0, "→ 80%")] { let r = Limite.barra(m, 80); print(r == v ? "OK  " : "ERR ", "barra con \(m) min", "→", r) }
    do { let r = Limite.discesa(pct: 90, limite: 80, attaccato: true, inCarica: false, corrente: -2716, media: 1000, capacita: 4720); print(r == 28 ? "OK  " : "ERR ", "un picco di consumo non fa saltare la stima", "→", r ?? -1) }
    scesa("91% col limite: scende", 33, 91, 80); scesa("arrivata all'80%: ferma", nil, 80, 80); scesa("limite spento", nil, 91, 100); scesa("limite non leggibile", nil, 91, nil)
    scesa("senza caricatore", nil, 91, 80, false); scesa("sta caricando", nil, 91, 80, true, true, 900); scesa("batteria ferma", nil, 91, 80, true, false, 0); scesa("quasi arrivata", 3, 81, 80)
    for (x, y) in [(3, "circa 3 min"), (33, "circa 35 min"), (58, "circa 1:00"), (73, "circa 1:15")] { print(Limite.circa(x) == y ? "OK  " : "ERR ", "tempo", x, "→", Limite.circa(x)) }
    prova("appena attaccato", "misurando", minuti: 3, da: (40, 60, 12), a: (40, 60, 12))
    prova("stabile", "stabile", da: (40, 60, 12), a: (41, 60, 12))
    prova("in aumento", "aumento", da: (25, 40, 12), a: (45, 60, 12))
    prova("in calo sopra l'80%", "normale", da: (45, 60, 12), a: (22, 38, 12), pct: 84)
    prova("caricatore debole", "meno corrente", da: (45, 60, 12), a: (20, 35, 12))
    prova("il Mac lavora", "consuma di più", da: (45, 60, 12), a: (20, 60, 37))
    prova("batteria calda", "calda", da: (45, 60, 12), a: (20, 35, 12), gradi: 41.4)
    prova("cambio piccolo a bassa potenza", "stabile", da: (8, 12, 4), a: (6, 10, 4))
    prova("Mac in stop a metà", "stabile", da: (45, 60, 12), a: (45, 60, 12), buco: true)
    func va(_ nome: String, _ atteso: Bool, _ w: [Double]) { let r = Stima().vaEViene(w.enumerated().map { (Double($0.offset) * 10, $0.element * 1000) }); print((r != nil) == atteso ? "OK  " : "ERR ", nome, "→", r ?? "-") }
    va("0 W appena attaccato: non va e viene", false, [0, 0] + Array(repeating: 60, count: 20))
    va("si stacca davvero", true, Array(repeating: 60, count: 10) + [0, 0] + Array(repeating: 60, count: 5))
    va("sempre senza corrente", false, Array(repeating: 0, count: 20))
    prova("poco dopo lo stop", "misurando", minuti: 6, da: (45, 60, 12), a: (20, 35, 12), buco: true)
    exit(0)
}

// Prova: --osserva N fa N calcoli a 10 secondi di distanza e stampa barra e intermittenza.
if let i = CommandLine.arguments.firstIndex(of: "--osserva"), i + 1 < CommandLine.arguments.count,
   let volte = Int(CommandLine.arguments[i + 1]) {
    let stima = Stima()
    for n in 1...volte {
        let r = stima.calcola()
        print("\(n)/\(volte)  \(titoloBarra(r).string)  |  \(r.carica ?? "")  |  \(r.andamento ?? "-")  |  \(r.intermittenza ?? "-")")
        fflush(stdout)
        if n < volte { sleep(10) }
    }
    exit(0)
}

// Prova del tempo in uso: --prova-uso
if CommandLine.arguments.contains("--prova-uso") {
    func ok(_ n: String, _ b: Bool, _ v: String) { print(b ? "OK  " : "ERR ", n, "→", v) }
    let c = Calendar.current, ora = c.date(from: DateComponents(year: 2026, month: 12, day: 29, hour: 4, minute: 25))!
    func t(_ s: Double, _ stop: Bool = true) -> String { let x = Uso.riga(da: ora.addingTimeInterval(-s), stop: stop, ora: ora); return x.uso + " · " + x.risveglio }
    ok("stesso giorno", t(7320) == "In uso da 2h 2m · Riattivato alle 2:23", t(7320))
    ok("appena sveglio", t(20).hasPrefix("In uso da 0m"), t(20)); ok("orologio spostato indietro", t(-300).hasPrefix("In uso da 0m"), t(-300))
    ok("ieri", t(30000) == "In uso da 8h 20m · Riattivato lunedì alle 20:05", t(30000))
    ok("mai in stop", t(7320, false) == "In uso da 2h 2m · Acceso alle 2:23", t(7320, false)); ok("una settimana", t(8 * 86400).contains("21 dicembre"), t(8 * 86400))
    func sal(_ h: String, _ c: String) -> Salute? { Salute.capisci(Data("{\"SPPowerDataType\":[{\"_name\":\"x\",\"sppower_battery_health_info\":{\"sppower_battery_health\":\"\(h)\",\"sppower_battery_health_maximum_capacity\":\"\(c)\"}}]}".utf8)) }
    ok("salute normale", sal("Good", "80%") == Salute(pct: 80, normale: true), "80%"); ok("salute da controllare", sal("Service Recommended", "71%") == Salute(pct: 71, normale: false), "71%"); ok("salute assente", Salute.capisci(Data("{}".utf8)) == nil, "-")
    ok("riga del registro", Uso.data("2026-12-29 02:23:39 +0100 Wake   ")?.timeIntervalSince1970 == 1798507419, "\(Uso.data("2026-12-29 02:23:39 +0100 Wake   ")?.timeIntervalSince1970 ?? 0)")
    ok("durate", [0, 26, 146, 1439, 1440, 3490].map(Uso.durata) == ["0m", "26m", "2h 26m", "23h 59m", "1g 0h 0m", "2g 10h 10m"], [0, 26, 146, 1439, 1440, 3490].map(Uso.durata).joined(separator: ", "))
    let nomi = ["hourglass", "gauge.with.dots.needle.50percent", "powerplug", "chart.line.uptrend.xyaxis", "exclamationmark.triangle", "laptopcomputer", "sunrise", "power", "xmark", "battery.100percent.bolt"] + [0, 25, 50, 75, 100].map { "battery.\($0)percent" }
    ok("icone tutte uguali", nomi.allSatisfy { simboloMenu($0)?.size == NSSize(width: 20, height: 20) }, "\(nomi.count) icone da 20 punti")
    let finta: AppAperte.App = ("Final Cut Pro", ora.addingTimeInterval(-9000), nil); ok("app e tempo", AppAperte.titolo(finta, ora: ora).string == "Final Cut Pro   2h 30m", AppAperte.titolo(finta, ora: ora).string)
    let fa: Consumi.Foto = (0, [1: 1_000_000_000, 2: 5_000_000_000, 3: 0, 9: 9_000_000_000]), fb: Consumi.Foto = (10, [1: 11_000_000_000, 2: 25_000_000_000, 3: 15_000_000_000, 4: 10_000_000_000])
    let sm = Consumi.somma(fa, fb, app: { [1: "A", 2: "B", 3: "A", 4: "A"][$0] }); ok("somma i processi della stessa app", sm.first?.app == "A" && abs(sm[0].watt - 3.5) < 0.001 && abs(sm[1].watt - 2) < 0.001, "\(sm)")
    let cc = Consumi(); cc.segna(); let j0 = clock(); _ = Consumi.foto(); let j1 = clock(); Thread.sleep(forTimeInterval: 2); print("consuma di più adesso:", cc.prima().map { "\($0.nome) \(String(format: "%.2f", $0.watt)) W" } ?? "nessuna", String(format: "(lettura %.1f ms)", Double(j1 - j0) / 1000))
    let j = Date(), v = AppAperte.elenco(); print("app aperte adesso:", v.map { "\($0.nome) \(AppAperte.tempo($0))" }.joined(separator: ", "), String(format: "(%.1f ms)", Date().timeIntervalSince(j) * 1000))
    let i = Date(), d = Uso.dalRegistro(); print("dal registro di questo Mac:", d.map { Uso.riga(da: $0, stop: true).uso } ?? "-", String(format: "(%.1f s)", Date().timeIntervalSince(i)))
    exit(0)
}

// Prova grafica delle righe del menu, con le icone vere: --anteprima-menu file.png
if let i = CommandLine.arguments.firstIndex(of: "--anteprima-menu"), i + 1 < CommandLine.arguments.count {
    let v = [("battery.100percent.bolt", "Carica completa tra 0:42"), ("hourglass", "Autonomia stimata: 5:10"), ("gauge.with.dots.needle.50percent", "Consumo medio: 15,1 W"), ("battery.75percent", "In carica · 68%"), ("heart", "Salute della batteria: 92% · normale"),
             ("bolt", "Entrano 48,3 W"), ("powerplug", "Caricatore da 96 W"), ("chart.line.uptrend.xyaxis", "Ricarica in aumento: 21 → 33 W alla batteria"), ("chart.line.flattrend.xyaxis", "Ricarica stabile: 33 W alla batteria"), ("chart.line.downtrend.xyaxis", "Ricarica in calo: 33 → 12 W alla batteria"), ("arrow.up.to.line", "Limite di ricarica all'80%")]
    let img = NSImage(size: NSSize(width: 340, height: CGFloat(v.count) * 26 + 16), flipped: true) { q in
        NSColor(white: 0.16, alpha: 1).setFill(); q.fill()
        for (k, x) in v.enumerated() { let y = 8 + CGFloat(k) * 26
            if let s = simboloMenu(x.0) { let t = NSImage(size: s.size, flipped: false) { z in s.draw(in: z); NSColor.white.set(); z.fill(using: .sourceAtop); return true }; t.draw(in: NSRect(x: 12, y: y + 3, width: 20, height: 20), from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil) } else { print("manca", x.0) }
            (x.1 as NSString).draw(at: NSPoint(x: 40, y: y + 5), withAttributes: [.font: NSFont.menuFont(ofSize: 13), .foregroundColor: NSColor.white])
            if x.0 == "arrow.up.to.line" { ("attivo" as NSString).draw(at: NSPoint(x: 52 + (x.1 as NSString).size(withAttributes: [.font: NSFont.menuFont(ofSize: 13)]).width, y: y + 5), withAttributes: [.font: NSFont.menuFont(ofSize: 13), .foregroundColor: NSColor.systemGreen]) } }
        return true }
    if let b = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(img.size.width) * 2, pixelsHigh: Int(img.size.height) * 2, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0) {
        b.size = img.size; NSGraphicsContext.saveGraphicsState(); NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: b); img.draw(in: NSRect(origin: .zero, size: img.size)); NSGraphicsContext.restoreGraphicsState()
        try? b.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: CommandLine.arguments[i + 1])) }
    exit(0)
}

if CommandLine.arguments.contains("--stampa") {
    let r = Stima().calcola()
    print(titoloBarra(r).string)
    if let c = r.carica { print("  \(c)") }
    print("  Temperatura batteria: \(Stima().gradiBatteria())°")
    print("  Autonomia stimata: \(r.autonomia)")
    for c in [r.dettagli, r.consumo, r.fonte].compactMap({ $0 }) { print("  \(c)") }
    for c in [r.entrano, r.caricatore, r.andamento].compactMap({ $0 }) { print("  \(c)") }
    if let c = r.intermittenza { print("  \(c)") }
    exit(0)
}

let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
app.setActivationPolicy(.accessory)
app.run()
