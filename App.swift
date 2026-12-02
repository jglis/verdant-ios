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

final class VerdantController: UIViewController, WKNavigationDelegate, WKUIDelegate, WKScriptMessageHandler, WKScriptMessageHandlerWithReply, DataScannerViewControllerDelegate {
    private var web: WKWebView!
    private let home = URL(string: "https://jglis.github.io/verdant-app/")!
    private var scanner: DataScannerViewController?
    private var inlineToken: Int?
    private var inlineScanner: DataScannerViewController?
    private lazy var databaseSession: URLSession = {
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = 15
        config.timeoutIntervalForResource = 17
        config.httpShouldSetCookies = false
        config.httpCookieStorage = nil
        config.urlCredentialStorage = nil
        config.requestCachePolicy = .reloadIgnoringLocalCacheData
        return URLSession(configuration: config, delegate: DatabaseRedirectGuard(), delegateQueue: nil)
    }()
    private static let databaseBridge = #"""
    (() => {
      if (location.origin !== 'https://jglis.github.io' || !/^\/verdant-app(?:\/|$)/.test(location.pathname)) return;
      const handler = window.webkit?.messageHandlers?.verdantDatabase;
      if (!handler) return;
      const originalFetch = window.fetch.bind(window);
      function allowed(url) {
        if (url.protocol !== 'https:' || url.username || url.password || (url.port && url.port !== '443')) return false;
        if (url.hostname === 'api.nal.usda.gov') return url.pathname === '/fdc/v1/foods/search';
        if (!['uk.openfoodfacts.org','pl.openfoodfacts.org','world.openfoodfacts.org'].includes(url.hostname)) return false;
        return url.pathname === '/cgi/search.pl' || /^\/api\/v2\/product\/[0-9]{8,14}\.json$/.test(url.pathname);
      }
      window.fetch = async (input, options) => {
        const url = new URL(input instanceof Request ? input.url : String(input), location.href);
        const method = (options?.method || (input instanceof Request ? input.method : 'GET')).toUpperCase();
        if (method !== 'GET' || !allowed(url)) return originalFetch(input, options);
        const signal = options?.signal || (input instanceof Request ? input.signal : null);
        if (signal?.aborted) throw new DOMException('Aborted', 'AbortError');
        let abort;
        const native = Promise.resolve(handler.postMessage(url.href));
        try {
          const result = await (signal ? Promise.race([native, new Promise((_, reject) => {
            abort = () => reject(new DOMException('Aborted', 'AbortError'));
            signal.addEventListener('abort', abort, {once:true});
          })]) : native);
          if (result?.error) throw new Error('Native network: ' + result.error);
          if (!Number.isInteger(result?.status) || typeof result.body !== 'string') throw new Error('Invalid native network response');
          return new Response([204,205,304].includes(result.status) ? null : result.body, {status:result.status,headers:{'Content-Type':'application/json'}});
        } finally { if (abort) signal.removeEventListener('abort',abort); }
      };
    })();
    """#

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = UIColor(red: 0.96, green: 0.97, blue: 0.94, alpha: 1)
        let c = WKWebViewConfiguration()
        c.websiteDataStore = .default()
        c.allowsInlineMediaPlayback = true
        c.userContentController.add(self, name: "verdantScan")
        c.userContentController.add(self, name: "verdantBackup")
        c.userContentController.addScriptMessageHandler(self, contentWorld: .page, name: "verdantDatabase")
        c.userContentController.addUserScript(WKUserScript(source: Self.databaseBridge, injectionTime: .atDocumentStart, forMainFrameOnly: true))
        c.userContentController.addUserScript(WKUserScript(source: "window.verdantInlineCamera = true;", injectionTime: .atDocumentStart, forMainFrameOnly: true))
        web = WKWebView(frame: .zero, configuration: c)
        web.navigationDelegate = self
        web.uiDelegate = self
        web.translatesAutoresizingMaskIntoConstraints = false
        web.isOpaque = false
        web.backgroundColor = .clear
        web.scrollView.backgroundColor = .clear
        web.underPageBackgroundColor = .clear
        web.scrollView.contentInsetAdjustmentBehavior = .never
        view.addSubview(web)
        NSLayoutConstraint.activate([web.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor), web.bottomAnchor.constraint(equalTo: view.safeAreaLayoutGuide.bottomAnchor), web.leadingAnchor.constraint(equalTo: view.leadingAnchor), web.trailingAnchor.constraint(equalTo: view.trailingAnchor)])
        NotificationCenter.default.addObserver(self, selector: #selector(cameraBackgrounded), name: UIApplication.didEnterBackgroundNotification, object: nil)
        loadFreshHome()
    }
    private func loadFreshHome() {
        var parts = URLComponents(url: home, resolvingAgainstBaseURL: false)!
        parts.queryItems = [URLQueryItem(name: "launch", value: UUID().uuidString)]
        web.load(URLRequest(url: parts.url ?? home, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 30))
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
        let a = UIAlertController(title: "Could not open Verdant", message: "Check your internet connection and confirm Verdant is deployed on GitHub Pages.", preferredStyle: .alert)
        a.addAction(UIAlertAction(title: "Retry", style: .default) { [weak self] _ in if let self { self.loadFreshHome() } })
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
        if message.name == "verdantScan", let command = message.body as? String {
            if command == "scan" { stopInlineScanner(); requestScanner() }
            else if command.hasPrefix("inline-start:"), let token = Int(command.dropFirst(13)) { requestInlineScanner(token: token) }
            else if command.hasPrefix("inline-stop:"), let token = Int(command.dropFirst(12)), inlineToken == token { stopInlineScanner() }
        }
        if message.name == "verdantBackup", let text = message.body as? String { shareBackup(text) }
    }
    func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage, replyHandler: @escaping (Any?, String?) -> Void) {
        guard message.name == "verdantDatabase", message.frameInfo.isMainFrame,
              allowed(web.url), allowed(message.frameInfo.request.url),
              message.frameInfo.securityOrigin.host == home.host,
              message.frameInfo.securityOrigin.protocol == "https",
              let raw = message.body as? String, raw.utf8.count <= 8192,
              let url = URL(string: raw), DatabaseRedirectGuard.allowed(url) else {
            replyHandler(["error": "Database request refused"], nil); return
        }
        var request = URLRequest(url: url)
        request.httpMethod = "GET"
        request.setValue("Verdant/6.5 (https://github.com/jglis/verdant-app)", forHTTPHeaderField: "User-Agent")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        databaseSession.dataTask(with: request) { data, response, error in
            var result: [String: Any]
            if let error = error as NSError? {
                // Do not return error.userInfo or full URL; it could contain an API key.
                let description: String
                switch error.code {
                case NSURLErrorNotConnectedToInternet: description = "No internet connection"
                case NSURLErrorTimedOut: description = "Request timed out"
                case NSURLErrorCannotFindHost, NSURLErrorDNSLookupFailed: description = "Database DNS lookup failed"
                case NSURLErrorCannotConnectToHost: description = "Cannot connect to database server"
                case NSURLErrorSecureConnectionFailed, NSURLErrorServerCertificateUntrusted: description = "Secure connection failed"
                default: description = "Connection failed (\(error.domain) \(error.code))"
                }
                result = ["error": description]
            } else if let response = response as? HTTPURLResponse, let data = data, data.count <= 8_000_000,
                      let body = String(data: data, encoding: .utf8) {
                result = ["status": response.statusCode, "body": body]
            } else {
                result = ["error": "Invalid or oversized database response"]
            }
            DispatchQueue.main.async { replyHandler(result, nil) }
        }.resume()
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
    // Place the camera behind the transparent web view. The web UI remains interactive.
    private func inlineEvent(_ token: Int, status: String, code: String? = nil, message: String? = nil) {
        var payload: [String: Any] = ["id": token, "status": status]
        if let code { payload["code"] = code }; if let message { payload["message"] = message }
        guard allowed(web.url), let data = try? JSONSerialization.data(withJSONObject: payload), let json = String(data: data, encoding: .utf8) else { return }
        web.evaluateJavaScript("window.verdantInlineCameraEvent?.(\(json))", completionHandler: nil)
    }
    private func requestInlineScanner(token: Int) {
        stopInlineScanner()
        guard scanner == nil, presentedViewController == nil, DataScannerViewController.isSupported else {
            inlineEvent(token, status: "error", message: "Camera unavailable. Use Search to enter a barcode."); return
        }
        inlineToken = token
        switch AVCaptureDevice.authorizationStatus(for: .video) {
        case .authorized: showInlineScanner(token: token)
        case .notDetermined: AVCaptureDevice.requestAccess(for: .video) { [weak self] granted in
            DispatchQueue.main.async {
                guard let self, self.inlineToken == token else { return }
                if granted { self.showInlineScanner(token: token) }
                else { self.stopInlineScanner(); self.inlineEvent(token, status: "error", message: "Camera access denied. Enable camera in iPhone Settings.") }
            }
        }
        default: stopInlineScanner(); inlineEvent(token, status: "error", message: "Enable camera access in iPhone Settings.")
        }
    }
    private func showInlineScanner(token: Int) {
        guard inlineToken == token else { return }
        guard DataScannerViewController.isAvailable else { stopInlineScanner(); inlineEvent(token, status: "error", message: "Camera unavailable. Enter a barcode in Search."); return }
        let s = DataScannerViewController(recognizedDataTypes: [.barcode(symbologies: [.ean8, .ean13, .upce, .itf14])], qualityLevel: .balanced, recognizesMultipleItems: false, isHighFrameRateTrackingEnabled: true, isGuidanceEnabled: false, isHighlightingEnabled: false)
        s.delegate = self; inlineScanner = s
        addChild(s)
        s.view.translatesAutoresizingMaskIntoConstraints = false
        view.insertSubview(s.view, belowSubview: web)
        NSLayoutConstraint.activate([s.view.topAnchor.constraint(equalTo: web.topAnchor), s.view.bottomAnchor.constraint(equalTo: web.bottomAnchor), s.view.leadingAnchor.constraint(equalTo: web.leadingAnchor), s.view.trailingAnchor.constraint(equalTo: web.trailingAnchor)])
        s.didMove(toParent: self)
        view.layoutIfNeeded()
        do { try s.startScanning(); inlineEvent(token, status: "ready") }
        catch { stopInlineScanner(); inlineEvent(token, status: "error", message: "Could not start camera. Use Search or try again.") }
    }
    private func stopInlineScanner() {
        inlineToken = nil
        guard let s = inlineScanner else { return }
        inlineScanner = nil; s.stopScanning(); s.delegate = nil
        s.willMove(toParent: nil); s.view.removeFromSuperview(); s.removeFromParent()
    }
    @objc private func cameraBackgrounded() {
        if let token = inlineToken { stopInlineScanner(); inlineEvent(token, status: "stopped") }
    }
    func webView(_ webView: WKWebView, didStartProvisionalNavigation navigation: WKNavigation!) { stopInlineScanner() }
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
        for item in addedItems {
            guard case .barcode(let b) = item, let code = b.payloadStringValue, code.range(of: "^[0-9]{8,14}$", options: .regularExpression) != nil else { continue }
            if dataScanner === inlineScanner, let token = inlineToken { stopInlineScanner(); inlineEvent(token, status: "found", code: code); return }
            if dataScanner === scanner { finishScanner(code: code); return }
        }
    }
    func dataScanner(_ dataScanner: DataScannerViewController, becameUnavailableWithError error: DataScannerViewController.ScanningUnavailable) {
        if dataScanner === inlineScanner, let token = inlineToken { stopInlineScanner(); inlineEvent(token, status: "error", message: "Camera interrupted. Tap Scan to try again.") }
        else if dataScanner === scanner { finishScanner(code: nil) }
    }
}

// Only the read-only database endpoints can be accessed by the JavaScript bridge.
private final class DatabaseRedirectGuard: NSObject, URLSessionTaskDelegate {
    static func allowed(_ url: URL) -> Bool {
        guard url.scheme == "https", url.user == nil, url.password == nil,
              url.port == nil || url.port == 443, let host = url.host else { return false }
        if host == "api.nal.usda.gov" { return url.path == "/fdc/v1/foods/search" }
        guard ["uk.openfoodfacts.org", "pl.openfoodfacts.org", "world.openfoodfacts.org"].contains(host) else { return false }
        return url.path == "/cgi/search.pl" || url.path.range(of: #"^/api/v2/product/[0-9]{8,14}\.json$"#, options: .regularExpression) != nil
    }
    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
        // Never forward requests (including query-string keys) to a different host.
        guard let target = request.url, Self.allowed(target), target.host == task.originalRequest?.url?.host else { completionHandler(nil); return }
        completionHandler(request)
    }
}
