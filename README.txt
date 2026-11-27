VERDANT 3.0 — iOS hybrid app source

This is an Xcode project, not a signed IPA. It uses a native iOS container with WKWebView for Verdant's hosted interface and a native VisionKit barcode scanner. iOS 16+; native scanner requires a supported device. No account or payment in Verdant. Internet is required to load the hosted interface and search online. This is not a fully native SwiftUI rewrite.

1. Upload the V3 website update to the existing GitHub repository and confirm https://jglis.github.io/verdant-app/ opens.
2. On a Mac, install Xcode from the Mac App Store. Open Verdant.xcodeproj.
3. In Xcode Settings > Accounts, add your Apple Account. Under the Verdant target > Signing & Capabilities, choose your Personal Team and enable Automatically manage signing. If needed, change the bundle identifier to a unique identifier.
4. Connect your iPhone, trust the Mac, select the iPhone as the run destination, and press Run. Follow prompts to enable Developer Mode if necessary. Free personal signing expires after seven days; rebuild/re-sign with Xcode to keep using it.
5. Export your old diary backup in the web app, save to Files, then import it in native Verdant Settings. Separate app storage does not automatically transfer. Native backups are exported via iOS share sheet.

The Xcode project has not been compiled or run on iOS in this environment. Native barcode scanning, file import/export and signing need device testing. To test web version first, use Safari or the existing home-screen app.
