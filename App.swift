import UIKit
import WebKit
import VisionKit
import Vision
import AVFoundation

@main
final class AppDelegate: UIResponder, UIApplicationDelegate {
    var window: UIWindow?
    func application(_ application: UIApplication, didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]? = nil) -> Bool {
        let w = UIWindow(frame: UIScreen.main.bounds)
        w.rootViewController = VerdantController()
        w.makeKeyAndVisible()
        window = w
        return true
    }
}

final class VerdantController: UIViewController, WKNavigationDelegate, WKUIDelegate, WKScriptMessageHandler, DataScannerViewControllerDelegate {
    private var web: WKWebView!
    private let home = URL(string: "https://jglis.github.io/verdant-app/")!
    private var scanner: DataScannerViewController?
    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = UIColor(red: 0.96, green: 0.97, blue: 0.94, alpha: 1)
        let c = WKWebViewConfiguration()
        c.websiteDataStore = .default()
        c.allowsInlineMediaPlayback = true
        c.userContentController.add(self, name: "verdantScan")
        c.userContentController.add(self, name: "verdantBackup")
        web = WKWebView(frame: .zero, configuration: c)
        web.navigationDelegate = self
        web.uiDelegate = self
        web.translatesAutoresizingMaskIntoConstraints = false
        web.isOpaque = false
        web.backgroundColor = view.backgroundColor
        web.scrollView.contentInsetAdjustmentBehavior = .never
        view.addSubview(web)
        NSLayoutConstraint.activate([web.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor), web.bottomAnchor.constraint(equalTo: view.safeAreaLayoutGuide.bottomAnchor), web.leadingAnchor.constraint(equalTo: view.leadingAnchor), web.trailingAnchor.constraint(equalTo: view.trailingAnchor)])
        web.load(URLRequest(url: home))
    }
    private func allowed(_ url: URL?) -> Bool {
        guard let u = url else { return false }
        return u.scheme == "https" && u.host == home.host && (u.path == "/verdant-app" || u.path.hasPrefix("/verdant-app/"))
    }
    func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction, decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
        guard let url = action.request.url else { decisionHandler(.cancel); return }
        if allowed(url) || url.scheme == "about" { decisionHandler(.allow) }
        else { decisionHandler(.cancel); if action.navigationType == .linkActivated && url.scheme == "https" { UIApplication.shared.open(url) } }
    }
    func webView(_ webView: WKWebView, createWebViewWith configuration: WKWebViewConfiguration, for navigationAction: WKNavigationAction, windowFeatures: WKWindowFeatures) -> WKWebView? {
        if let url = navigationAction.request.url, url.scheme == "https" { UIApplication.shared.open(url) }
        return nil
    }
    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
        if (error as NSError).code == NSURLErrorCancelled { return }
        let a = UIAlertController(title: "Could not open Verdant", message: "Check your internet connection and confirm V3 is deployed on GitHub Pages.", preferredStyle: .alert)
        a.addAction(UIAlertAction(title: "Retry", style: .default) { [weak self] _ in if let self { self.web.load(URLRequest(url: self.home)) } })
        a.addAction(UIAlertAction(title: "Close", style: .cancel))
        if presentedViewController == nil { present(a, animated: true) }
    }
    func webView(_ webView: WKWebView, runJavaScriptAlertPanelWithMessage message: String, initiatedByFrame frame: WKFrameInfo, completionHandler: @escaping () -> Void) {
        let a = UIAlertController(title: "Verdant", message: message, preferredStyle: .alert)
        a.addAction(UIAlertAction(title: "OK", style: .default) { _ in completionHandler() }); present(a, animated: true)
    }
    func webView(_ webView: WKWebView, runJavaScriptConfirmPanelWithMessage message: String, initiatedByFrame frame: WKFrameInfo, completionHandler: @escaping (Bool) -> Void) {
        let a = UIAlertController(title: "Verdant", message: message, preferredStyle: .alert)
        a.addAction(UIAlertAction(title: "Cancel", style: .cancel) { _ in completionHandler(false) })
        a.addAction(UIAlertAction(title: "Continue", style: .default) { _ in completionHandler(true) }); present(a, animated: true)
    }
    func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) {
        guard message.frameInfo.isMainFrame, allowed(web.url), message.frameInfo.securityOrigin.host == home.host else { return }
        if message.name == "verdantScan" { requestScanner() }
        if message.name == "verdantBackup", let text = message.body as? String { shareBackup(text) }
    }
    private func shareBackup(_ text: String) {
        do {
            let url = FileManager.default.temporaryDirectory.appendingPathComponent("verdant-backup.json")
            try text.write(to: url, atomically: true, encoding: .utf8)
            let a = UIActivityViewController(activityItems: [url], applicationActivities: nil)
            a.popoverPresentationController?.sourceView = view
            a.popoverPresentationController?.sourceRect = CGRect(x: view.bounds.midX, y: view.bounds.midY, width: 1, height: 1)
            present(a, animated: true)
        } catch { notify("Could not export backup.") }
    }
    private func notify(_ message: String) {
        let a = UIAlertController(title: "Verdant", message: message, preferredStyle: .alert)
        a.addAction(UIAlertAction(title: "OK", style: .default)); present(a, animated: true)
    }
    private func requestScanner() {
        guard scanner == nil, presentedViewController == nil else { return }
        guard DataScannerViewController.isSupported else { notify("Native scanning is not supported on this device. Enter the barcode manually."); return }
        switch AVCaptureDevice.authorizationStatus(for: .video) {
        case .authorized: showScanner()
        case .notDetermined: AVCaptureDevice.requestAccess(for: .video) { [weak self] granted in DispatchQueue.main.async { if granted { self?.showScanner() } else { self?.notify("Camera access denied. Enter the barcode manually.") } } }
        default: notify("Enable camera access in iPhone Settings, or enter the barcode manually.")
        }
    }
    private func showScanner() {
        guard DataScannerViewController.isAvailable else { notify("Camera unavailable. Enter the barcode manually."); return }
        let s = DataScannerViewController(recognizedDataTypes: [.barcode(symbologies: [.ean8, .ean13, .upce, .itf14])], qualityLevel: .balanced, recognizesMultipleItems: false, isHighFrameRateTrackingEnabled: true, isHighlightingEnabled: true)
        s.delegate = self; scanner = s
        let nav = UINavigationController(rootViewController: s)
        s.title = "Scan product barcode"
        s.navigationItem.leftBarButtonItem = UIBarButtonItem(barButtonSystemItem: .cancel, target: self, action: #selector(cancelScanner))
        nav.modalPresentationStyle = .fullScreen
        present(nav, animated: true) { [weak self] in
            do { try s.startScanning() } catch { self?.finishScanner(code: nil); }
        }
    }
    @objc private func cancelScanner() { finishScanner(code: nil) }
    private func finishScanner(code: String?) {
        guard let s = scanner else { return }; scanner = nil; s.stopScanning()
        dismiss(animated: true) { [weak self] in
            guard let self, let code, code.range(of: "^[0-9]{8,14}$", options: .regularExpression) != nil else { return }
            self.web.evaluateJavaScript("window.verdantScanned(\"\(code)\")") { _, err in if err != nil { self.notify("Update the hosted app to V3 before scanning.") } }
        }
    }
    func dataScanner(_ dataScanner: DataScannerViewController, didAdd addedItems: [RecognizedItem], allItems: [RecognizedItem]) {
        for item in addedItems { if case .barcode(let b) = item, let code = b.payloadStringValue, code.range(of: "^[0-9]{8,14}$", options: .regularExpression) != nil { finishScanner(code: code); return } }
    }
    func dataScanner(_ dataScanner: DataScannerViewController, becameUnavailableWithError error: DataScannerViewController.ScanningUnavailable) { finishScanner(code: nil) }
}
