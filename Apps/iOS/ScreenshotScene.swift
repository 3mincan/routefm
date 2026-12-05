import AICore
import Foundation
import RemoteCore

/// Marketing screenshots (`scripts/screenshots`): `ROUTEFM_SCREENSHOT_SCENE` names what the app shows
/// at launch, with demo data in place of a live Mac, server or AI provider. Debug builds only; in a
/// release build `current` is always nil.
enum ScreenshotScene: String {
    /// Downloads (and Documents beside it on iPad).
    case files
    /// The AI bar with a typed request.
    case ai
    /// The plan the AI proposed for that request, ready to review.
    case plan
    /// Mac Access while a Mac copies photos.
    case mac
    /// Locations with folders and servers.
    case servers

    static var current: ScreenshotScene? {
        #if DEBUG
        ProcessInfo.processInfo.environment["ROUTEFM_SCREENSHOT_SCENE"].flatMap(ScreenshotScene.init)
        #else
        nil
        #endif
    }

    /// App preview recordings (`ROUTEFM_SCREENSHOT_MOTION`): the request is typed, the plan opens a
    /// moment later and the Mac's copy advances, instead of each scene starting in its final state.
    static var isMotion: Bool {
        #if DEBUG
        current != nil && ProcessInfo.processInfo.environment["ROUTEFM_SCREENSHOT_MOTION"] != nil
        #else
        false
        #endif
    }

    /// The Mac shown as connected in the `mac` scene, and its copy in progress.
    static let macName = "MacBook Pro"
    static let macTransfer = (sent: 18, total: 42)

    // MARK: AI request and plan, in the app's language

    private static var language: String {
        let code = Bundle.main.preferredLocalizations.first ?? "en"
        return code.hasPrefix("zh") ? "zh" : String(code.prefix(2))
    }

    private static let texts: [String: (request: String, summary: String, screenshots: String, sorted: String, invoice: String)] = [
        "en": ("Put the screenshots in a folder and trash the old invoices", "Tidy up Downloads",
               "Screenshots", "Screenshot, grouped in one folder", "Invoice older than three months"),
        "tr": ("Ekran görüntülerini bir klasöre topla, eski faturaları çöpe at", "İndirilenler'i düzenle",
               "Ekran Görüntüleri", "Ekran görüntüsü, tek klasörde toplanıyor", "Üç aydan eski fatura"),
        "de": ("Leg die Bildschirmfotos in einen Ordner und lösch die alten Rechnungen", "Downloads aufräumen",
               "Bildschirmfotos", "Bildschirmfoto, in einem Ordner gesammelt", "Rechnung älter als drei Monate"),
        "fr": ("Range les captures dans un dossier et jette les vieilles factures", "Ranger Téléchargements",
               "Captures d’écran", "Capture d’écran, regroupée dans un dossier", "Facture de plus de trois mois"),
        "es": ("Pon las capturas en una carpeta y tira las facturas antiguas", "Ordenar Descargas",
               "Capturas de pantalla", "Captura de pantalla, agrupada en una carpeta", "Factura de hace más de tres meses"),
        "ja": ("スクリーンショットをフォルダにまとめて、古い請求書はゴミ箱へ", "ダウンロードを整理",
               "スクリーンショット", "スクリーンショットを1つのフォルダにまとめます", "3か月以上前の請求書"),
        "zh": ("把截图放进一个文件夹，旧发票移到废纸篓", "整理下载",
               "截图", "截图，集中到一个文件夹", "超过三个月的发票"),
    ]

    private static var text: (request: String, summary: String, screenshots: String, sorted: String, invoice: String) {
        texts[language] ?? texts["en"]!
    }

    static var aiRequest: String { text.request }

    /// What the AI would propose for `aiRequest` in the demo Downloads folder.
    static func plan(for items: [URL], in folder: URL) -> OperationPlan {
        let target = folder.appending(path: text.screenshots, directoryHint: .isDirectory)
        var steps = [PlanStep(id: 0, operation: .createDirectory(target), reason: text.screenshots)]
        for url in items.sorted(by: { $0.lastPathComponent < $1.lastPathComponent }) {
            let name = url.lastPathComponent
            if name.hasPrefix("Screenshot") {
                steps.append(PlanStep(id: steps.count, operation: .move(from: url, toFolder: target), reason: text.sorted))
            } else if name.hasPrefix("Invoice") {
                steps.append(PlanStep(id: steps.count, operation: .moveToTrash(url), reason: text.invoice))
            }
        }
        return OperationPlan(summary: text.summary, steps: steps)
    }

    // MARK: Servers

    /// Writes the demo servers where `RemoteConnections` reads them; call before it is created. Only
    /// their settings: the unsigned simulator build has no Keychain, and nothing connects to them.
    static func seedDemoServers(defaults: UserDefaults = .standard, key: String = "remoteConnections") {
        var web = RemoteConnection(name: "Web server", kind: .sftp)
        web.host = "web.northwind.dev"
        web.username = "deploy"
        var photos = RemoteConnection(name: "Photo archive", kind: .webdav)
        photos.url = "https://nas.local/remote.php/dav/files/alex/"
        var backups = RemoteConnection(name: "Backups", kind: .s3)
        backups.endpoint = "https://s3.eu-central-1.amazonaws.com"
        backups.region = "eu-central-1"
        backups.bucket = "northwind-backups"
        let connections = [web, photos, backups]
        defaults.set(try? JSONEncoder().encode(connections), forKey: key)
    }
}
