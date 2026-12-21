// Adapted from tgrozier25/parakeet-keyboard, Copyright (c) 2026 Timothy Grozier,
// MIT License. The full notice is in THIRD_PARTY_NOTICES.md.
//
// iOS won't let a keyboard extension open the microphone. WebKit's media
// process can, under the containing app's microphone permission, so a hidden
// page records and posts the audio back. Apple doesn't document this.

import UIKit
import WebKit

/// getUserMedia in a 2×2 pt, nearly transparent WKWebView. Float32 PCM comes
/// back as base64 through a script message handler. Every recording gets a
/// session number, and messages from an older session are dropped, so a late
/// reply from a stopped recording can't end or feed a newer one.
@MainActor
final class WebMicCapture: NSObject, WKUIDelegate, WKNavigationDelegate, WKScriptMessageHandler {
    enum Event {
        case started(sampleRate: Double, getUserMediaMs: Double)
        case info(String)
        case healthy
        case unhealthy
        case samples([Float])
        case interrupted(String)
        case stopped
        case failed(String)
        case processTerminated
    }

    var onEvent: ((Event) -> Void)?
    private let webView: WKWebView
    private var loaded = false
    private var startWhenLoaded = false
    private var answeredHealthCheck = false
    private var session = 0

    init(host: UIView) {
        let config = WKWebViewConfiguration()
        config.allowsInlineMediaPlayback = true
        config.mediaTypesRequiringUserActionForPlayback = []
        config.websiteDataStore = .nonPersistent()
        webView = WKWebView(frame: CGRect(x: 0, y: 0, width: 2, height: 2), configuration: config)
        super.init()
        config.userContentController.add(WeakHandler(self), name: "mic")
        webView.uiDelegate = self
        webView.navigationDelegate = self
        webView.isUserInteractionEnabled = false
        webView.accessibilityElementsHidden = true
        webView.alpha = 0.02  // must stay in the view hierarchy, so not hidden or 0
        host.addSubview(webView)
        // getUserMedia needs a secure origin; the page is inline, so any
        // https base URL works.
        webView.loadHTMLString(Self.page, baseURL: URL(string: "https://keyboard.local/"))
    }

    func isHosted(in host: UIView) -> Bool { webView.superview === host }

    func start() {
        session += 1
        guard loaded else { startWhenLoaded = true; return }
        webView.evaluateJavaScript("micStart(\(session))")
    }

    func stop() {
        startWhenLoaded = false
        webView.evaluateJavaScript("micStop()")
    }

    func tearDown() {
        onEvent = nil
        startWhenLoaded = false
        webView.stopLoading()
        webView.configuration.userContentController.removeScriptMessageHandler(forName: "mic")
        webView.removeFromSuperview()
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        loaded = true
        // Warm up before the first tap: create the AudioContext and list
        // devices, which starts WebKit's media process without opening the
        // mic. This cut the first getUserMedia from ~1.9 s to ~0.5 s.
        webView.evaluateJavaScript("micWarm(); prewarmDevices()")
        // A page whose device listing doesn't answer within a second was, in
        // testing, the one whose getUserMedia later hung.
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.0) { [weak self] in
            guard let self, !self.answeredHealthCheck, self.onEvent != nil else { return }
            self.onEvent?(.unhealthy)
        }
        if startWhenLoaded { startWhenLoaded = false; webView.evaluateJavaScript("micStart(\(session))") }
    }

    /// The page asks for the mic; grant it. The actual permission check is
    /// the containing app's microphone permission.
    func webView(_ webView: WKWebView, requestMediaCapturePermissionFor origin: WKSecurityOrigin,
                 initiatedByFrame frame: WKFrameInfo, type: WKMediaCaptureType,
                 decisionHandler: @escaping @MainActor (WKPermissionDecision) -> Void) {
        decisionHandler(type == .microphone ? .grant : .deny)
    }

    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
        loaded = false
        onEvent?(.processTerminated)
    }

    func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) {
        guard let body = message.body as? [String: Any], let type = body["type"] as? String else { return }
        // Session-scoped messages from an earlier recording are stale.
        if let from = body["session"] as? Int, from != session { return }
        switch type {
        case "started":
            onEvent?(.started(sampleRate: (body["rate"] as? Double) ?? 48_000,
                              getUserMediaMs: (body["gumMs"] as? Double) ?? -1))
        case "info":
            onEvent?(.info((body["message"] as? String) ?? ""))
        case "devices":
            answeredHealthCheck = true
            onEvent?(.healthy)
        case "pcm":
            guard let b64 = body["data"] as? String, let data = Data(base64Encoded: b64) else { return }
            onEvent?(.samples(data.withUnsafeBytes { Array($0.bindMemory(to: Float.self)) }))
        case "interrupted":
            onEvent?(.interrupted((body["reason"] as? String) ?? "unknown"))
        case "stopped":
            onEvent?(.stopped)
        case "error":
            onEvent?(.failed((body["message"] as? String) ?? "unknown"))
        default:
            break
        }
    }

    private static let page = """
    <!doctype html><meta charset="utf-8"><script>
    let ctx = null, stream, src, node, on = false, session = 0;
    const post = (m) => webkit.messageHandlers.mic.postMessage(m);
    const release = (s) => s.getTracks().forEach((t) => t.stop());
    // A suspended AudioContext doesn't open the mic (no orange dot).
    function micWarm() {
      if (ctx) return;
      try { ctx = new AudioContext(); if (ctx.state === "running") ctx.suspend(); } catch (e) { ctx = null; }
    }
    // A context pre-warmed before AirPods connected or disconnected can come
    // up at 0 Hz and deliver nothing. Rebuild it when devices change.
    function rewarm() {
      if (on || !ctx) return;
      const c = ctx; ctx = null;
      c.close().catch(() => {});
      micWarm();
    }
    navigator.mediaDevices.addEventListener("devicechange", rewarm);
    function rewarm_now() { const c = ctx; ctx = null; c.close().catch(() => {}); }
    function prewarmDevices() {
      navigator.mediaDevices.enumerateDevices()
        .then(() => post({ type: "devices" }))
        .catch((e) => post({ type: "info", message: "enumerateDevices failed: " + e }));
    }
    // The input went away: stop, say why, and let micStop's "stopped"
    // deliver what was captured.
    function interrupted(s, reason) {
      if (!on || session !== s) return;
      post({ type: "interrupted", session: s, reason: reason });
      micStop();
    }
    async function micStart(s) {
      if (on) return;
      on = true; session = s;
      const t0 = performance.now();
      let gumMs = 0;
      try {
        if (ctx && !(ctx.sampleRate > 0)) rewarm_now();
        micWarm();
        // Request the mic and resume the context in parallel.
        const gum = navigator.mediaDevices.getUserMedia({ audio: { channelCount: 1,
          echoCancellation: false, noiseSuppression: false, autoGainControl: false } })
          .then((m) => { gumMs = performance.now() - t0; return m; });
        let m;
        try { [m] = await Promise.all([gum, ctx.resume()]); }
        catch (err) { gum.then(release, () => {}); throw err; }  // never leave a late stream open
        // Stopped (or restarted) while getUserMedia was pending: release it.
        if (!on || session !== s) { release(m); return; }
        stream = m;
        const track = stream.getAudioTracks()[0];
        if (track) track.onended = () => interrupted(s, "track ended");
        // Logged only: stopping on context changes could cut off a recording
        // when the user briefly switches apps.
        ctx.onstatechange = () => { if (ctx && on && session === s) post({ type: "info", session: s, message: "audio context " + ctx.state }); };
        src = ctx.createMediaStreamSource(stream);
        node = ctx.createScriptProcessor(4096, 1, 1);
        node.onaudioprocess = (e) => {
          if (!on || session !== s) return;
          const f = new Float32Array(e.inputBuffer.getChannelData(0));
          const b = new Uint8Array(f.buffer); let str = "";
          for (let i = 0; i < b.length; i += 0x8000) str += String.fromCharCode.apply(null, b.subarray(i, i + 0x8000));
          post({ type: "pcm", session: s, data: btoa(str) });
        };
        src.connect(node); node.connect(ctx.destination);
        post({ type: "started", session: s, rate: ctx.sampleRate, gumMs: gumMs });
      } catch (err) {
        if (!on || session !== s) return;  // stopped while starting: not an error
        on = false;
        post({ type: "error", session: s, message: String(err && (err.name + ": " + err.message) || err) });
      }
    }
    async function micStop() {
      // Only a recording that actually opened the mic reports "stopped".
      const was = on && !!stream, s = session;
      // Take this recording's objects off the globals before awaiting: a
      // start that arrives during close() must get a fresh context, and
      // must not have its stream cleared when this one finishes.
      const c = ctx, st = stream, sr = src, n = node;
      on = false; ctx = null; stream = src = node = null;
      if (c) c.onstatechange = null;
      try { n && n.disconnect(); sr && sr.disconnect(); } catch (e) {}
      if (st) release(st);
      if (c) { try { await c.close(); } catch (e) {} }
      if (was) post({ type: "stopped", session: s });
      micWarm();
    }
    </script>
    """
}

/// WKUserContentController retains its handlers; this breaks the cycle.
private final class WeakHandler: NSObject, WKScriptMessageHandler {
    weak var target: WKScriptMessageHandler?
    init(_ target: WKScriptMessageHandler) { self.target = target }
    func userContentController(_ c: WKUserContentController, didReceive m: WKScriptMessage) {
        target?.userContentController(c, didReceive: m)
    }
}
