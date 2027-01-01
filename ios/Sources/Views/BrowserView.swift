import SwiftUI
import WebKit

struct BrowserSite: Identifiable, Hashable {
    let name: String
    let link: String
    var id: String { name }

    /// Icône du site (comme dans un navigateur), servie par le service d'icônes de Google.
    var iconURL: URL? {
        var host = URL(string: link)?.host ?? ""
        for prefix in ["m.", "www."] where host.hasPrefix(prefix) { host = String(host.dropFirst(prefix.count)) }
        return URL(string: "https://www.google.com/s2/favicons?domain=\(host)&sz=128")
    }

    /// Couleur de repli (avant le chargement de l'icône, ou hors connexion).
    var tint: Color {
        switch name {
        case "YouTube": return Color(red: 1, green: 0, blue: 0)
        case "Facebook": return Color(red: 0.09, green: 0.47, blue: 0.95)
        case "Instagram": return Color(red: 0.87, green: 0.16, blue: 0.48)
        default: return Color(white: 0.2)
        }
    }
}

/// Tuile d'un site : son icône, ou sa première lettre sur sa couleur.
struct SiteIcon: View {
    let site: BrowserSite
    var size: CGFloat = 30

    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: size * 0.26, style: .continuous).fill(site.tint)
            Text(String(site.name.prefix(1)))
                .font(.system(size: size * 0.5, weight: .black))
                .foregroundColor(.white)
            AsyncImage(url: site.iconURL) { phase in
                if let image = phase.image {
                    image.resizable().scaledToFit()
                        .padding(size * 0.12)
                        .background(Color.white)
                        .clipShape(RoundedRectangle(cornerRadius: size * 0.26, style: .continuous))
                }
            }
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }
}

/// Choix de la page d'accueil du navigateur, avec l'icône de chaque site.
struct HomePagePicker: View {
    @Binding var selection: String

    var body: some View {
        List {
            ForEach(browserSites) { site in
                Button {
                    selection = site.link
                } label: {
                    HStack(spacing: 14) {
                        SiteIcon(site: site, size: 34)
                        Text(site.name).foregroundColor(.primary)
                        Spacer()
                        if selection == site.link {
                            Image(systemName: "checkmark").foregroundColor(.brand).font(.ui(size: 16, weight: .semibold))
                        }
                    }
                    .padding(.vertical, 4)
                }
            }
        }
        .dockClearance()
        .navigationTitle(L("Page d'accueil"))
        .navigationBarTitleDisplayMode(.inline)
    }
}

let browserSites: [BrowserSite] = [
    BrowserSite(name: "YouTube", link: "https://m.youtube.com/"),
    BrowserSite(name: "Facebook", link: "https://m.facebook.com/watch/"),
    BrowserSite(name: "Instagram", link: "https://www.instagram.com/"),
    BrowserSite(name: "X", link: "https://x.com/"),
    BrowserSite(name: "Threads", link: "https://www.threads.com/"),
]

/// Le lien ressemble-t-il à une vidéo (ou une publication) téléchargeable ?
func looksLikeVideo(_ link: String) -> Bool {
    let lower = link.lowercased()
    guard lower.hasPrefix("http") else { return false }
    let markers = ["/video/", "/photo/", "/reel/", "/reels/", "/videos/", "watch?v=", "/watch/", "youtu.be/",
                   "/shorts/", "/status/", "fb.watch", "/p/", "/tv/", "/post/", "dailymotion.com/video", "vimeo.com/",
                   "/share/v/", "/share/r/", "story.php", "/playlist?list="]
    return markers.contains { lower.contains($0) }
}

/// Une page du navigateur (historique ou signet).
struct BrowserEntry: Identifiable, Codable, Equatable {
    var id = UUID().uuidString
    var title: String
    var url: String
    var date = Date()
    var visits = 1

    var host: String {
        URL(string: url)?.host ?? url
    }
}

/// Un onglet du navigateur (comme dans Amerigo ou Safari).
final class BrowserTab: Identifiable {
    let id = UUID()
    let webView: WKWebView
    var snapshot: UIImage?
    /// Version ordinateur du site demandée pour cet onglet.
    var desktop = false
    /// Zoom du texte de la page (1 = normal).
    var zoom: CGFloat = 1
    /// Adresse à charger quand l'onglet sera affiché (onglets retrouvés au lancement).
    var pending: URL?

    init(webView: WKWebView, pending: URL? = nil) {
        self.webView = webView
        self.pending = pending
    }

    var title: String {
        let text = webView.title ?? ""
        if !text.isEmpty { return text }
        return webView.url?.host ?? pending?.host ?? L("Nouvel onglet")
    }

    var link: String {
        webView.url?.absoluteString ?? pending?.absoluteString ?? ""
    }
}

/// Navigateur intégré : onglets, signets, historique, sites les plus visités,
/// et transmission des connexions (cookies) au moteur pour les contenus réservés.
/// Relais sans cycle de mémoire entre la page et le navigateur.
final class WeakScriptHandler: NSObject, WKScriptMessageHandler {
    weak var target: WKScriptMessageHandler?

    init(_ target: WKScriptMessageHandler) {
        self.target = target
    }

    func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) {
        target?.userContentController(controller, didReceive: message)
    }
}

final class BrowserModel: NSObject, ObservableObject, WKNavigationDelegate, WKUIDelegate, WKScriptMessageHandler {
    @Published private(set) var tabs: [BrowserTab] = []
    @Published private(set) var currentIndex = 0
    @Published var address = ""
    @Published private(set) var currentURL = ""
    @Published private(set) var pageTitle = ""
    @Published private(set) var canGoBack = false
    @Published private(set) var canGoForward = false
    @Published private(set) var loading = false
    @Published private(set) var progress: Double = 0
    /// Navigation privée : rien n'est gardé (ni historique, ni cookies, ni cache).
    @Published private(set) var privateMode = false
    @Published private(set) var history: [BrowserEntry] = BrowserModel.loadEntries("browserHistory")
    @Published private(set) var bookmarks: [BrowserEntry] = BrowserModel.loadEntries("browserBookmarks")
    /// Une vidéo vient de démarrer : on propose de la télécharger (comme Amerigo).
    @Published var mediaPrompt = false
    private var promptedKeys = Set<String>()
    private var promptWork: DispatchWorkItem?

    /// Prévient Faxel quand une vidéo se met à jouer dans la page.
    static let mediaWatch = """
    (function () {
      if (window.__faxelMedia) return; window.__faxelMedia = true;
      document.addEventListener('play', function (e) {
        var v = e.target;
        if (!v || v.tagName !== 'VIDEO') return;
        try {
          var r = v.getBoundingClientRect();
          if (r.width < 120 || r.height < 80) return;
          window.webkit.messageHandlers.faxelMedia.postMessage({
            src: String(v.currentSrc || v.src || ''), muted: !!v.muted,
            duration: isFinite(v.duration) ? v.duration : 0, page: location.href
          });
        } catch (err) {}
      }, true);
    })();
    """
    /// Signale si une vidéo joue dans la page (reels, YouTube…) : l'écran reste allumé.
    static let awakeWatch = """
    (function () {
      if (window.__faxelAwake) return; window.__faxelAwake = true;
      var id = Math.random().toString(36).slice(2), last = null;
      function videos(root, out) {
        var list = root.querySelectorAll('video');
        for (var i = 0; i < list.length; i++) out.push(list[i]);
        return out;
      }
      function playing() {
        var list = videos(document, []);
        for (var i = 0; i < list.length; i++) {
          var v = list[i];
          if (!v.paused && !v.ended && v.readyState >= 2) return true;
        }
        return false;
      }
      function send(now) {
        try { window.webkit.messageHandlers.faxelAwake.postMessage({ id: id, playing: now }); } catch (e) {}
      }
      // Vérifié toutes les 2 s (reels qui défilent, lecteurs qui démarrent sans événement),
      // et renvoyé à chaque fois pendant la lecture : l'app sait que la page est toujours là.
      function report() {
        var now = playing();
        if (now || now !== last) send(now);
        last = now;
      }
      ['play', 'playing', 'pause', 'ended', 'emptied', 'abort'].forEach(function (name) {
        document.addEventListener(name, function () { setTimeout(report, 50); }, true);
      });
      document.addEventListener('visibilitychange', report);
      window.addEventListener('pagehide', function () { last = false; send(false); });
      setInterval(report, 2000);
      report();
    })();
    """
    private var observations: [NSKeyValueObservation] = []
    private var exportWork: DispatchWorkItem?
    private var saveWork: DispatchWorkItem?

    var webView: WKWebView {
        tabs[min(max(0, currentIndex), tabs.count - 1)].webView
    }

    var currentTab: BrowserTab {
        tabs[min(max(0, currentIndex), tabs.count - 1)]
    }

    static var homeLink: String {
        UserDefaults.standard.string(forKey: "homePage") ?? browserSites[0].link
    }
    static let touchFix = """
    (function () {
      try {
        if (document.getElementById('nyx-touch-fix')) return;
        var style = document.createElement('style');
        style.id = 'nyx-touch-fix';
        // Ne pas imposer touch-action à chaque élément : cela désactivait des
        // gestes et rendait les contrôles des Reels difficiles à toucher.
        style.textContent = 'html, body { touch-action: manipulation !important; -webkit-tap-highlight-color: transparent; }';
        (document.head || document.documentElement).appendChild(style);
      } catch (e) {}
    })();
    """

    /// Reels intégrés : garder l'image entière dans la fenêtre du site au lieu
    /// de laisser certains CSS `object-fit: cover` couper le haut et le bas.
    static let videoFrameFix = """
    (function () {
      if (window.__faxelFrameFix) return; window.__faxelFrameFix = true;
      // Seulement sur les sites de reels, et seulement le cadrage : les anciennes retouches
      // (transform, tailles maximales) cassaient certains lecteurs (écran noir, image figée).
      var host = location.hostname || '';
      if (!/(facebook\\.com|instagram\\.com|fb\\.watch|tiktok\\.com)$/.test(host)) return;
      function fix() {
        var videos = document.getElementsByTagName('video');
        for (var i = 0; i < videos.length; i++) {
          var v = videos[i];
          if (v.__faxelFit) continue;
          v.__faxelFit = true;
          v.style.setProperty('object-fit', 'contain', 'important');
          v.style.setProperty('object-position', 'center center', 'important');
        }
      }
      fix();
      // Regroupé : au plus une passe toutes les 400 ms, au lieu d'une à chaque changement de la page.
      var pending = false;
      new MutationObserver(function () {
        if (pending) return;
        pending = true;
        setTimeout(function () { pending = false; fix(); }, 400);
      }).observe(document.documentElement, { childList: true, subtree: true });
    })();
    """

    /// Reels Facebook / Instagram : quand le site ajoute un bandeau en haut (« Ouvrir l'app », barre Reels),
    /// il décale tout le reel vers le bas et le nom du compte, la légende et les boutons passent sous
    /// la barre d'outils. On remonte le reel de la hauteur qui dépasse pour que tout reste visible.
    static let reelFit = """
    (function () {
      if (window.__faxelReelFit) return; window.__faxelReelFit = true;
      var host = location.hostname || '';
      if (host.indexOf('facebook.com') < 0 && host.indexOf('instagram.com') < 0 && host.indexOf('fb.watch') < 0) return;
      var shifted = [];
      function release() {
        for (var i = 0; i < shifted.length; i++) { try { shifted[i].style.removeProperty('translate'); } catch (e) {} }
        shifted = [];
      }
      function fit() {
        try {
          var vh = window.innerHeight || document.documentElement.clientHeight;
          if (!vh) return;
          var videos = document.querySelectorAll('video');
          var seen = [];
          for (var i = 0; i < videos.length; i++) {
            var v = videos[i];
            var r = v.getBoundingClientRect();
            if (r.width < 60 || r.height < 40 || r.bottom <= 0 || r.top >= vh) continue;
            // Le conteneur du reel : le plus grand parent dont la hauteur est proche de celle de l'écran.
            var box = null, el = v.parentElement, depth = 0;
            while (el && el !== document.body && depth < 14) {
              var h = el.getBoundingClientRect().height;
              if (h > vh * 1.45) break;
              if (h >= vh * 0.85) box = el;
              el = el.parentElement; depth++;
            }
            if (!box) continue;
            var current = 0;
            var inline = box.style.getPropertyValue('translate');
            if (inline) { var last = String(inline).trim().split(' ').pop(); var n = parseFloat(last); if (!isNaN(n)) current = -n; }
            var br = box.getBoundingClientRect();
            var natural = br.bottom + current;      // position du bas sans notre décalage
            var overflow = natural - vh;
            if (overflow > 6 && overflow < 280) {
              if (Math.abs(overflow - current) > 12) box.style.setProperty('translate', '0 ' + (-overflow) + 'px', 'important');
              if (seen.indexOf(box) < 0) seen.push(box);
            }
          }
          for (var j = 0; j < shifted.length; j++) {
            if (seen.indexOf(shifted[j]) < 0) { try { shifted[j].style.removeProperty('translate'); } catch (e) {} }
          }
          shifted = seen;
        } catch (e) {}
      }
      // Recalé seulement quand le défilement s'arrête : plus de va-et-vient pendant la lecture.
      var timer = null;
      function later() { clearTimeout(timer); timer = setTimeout(fit, 350); }
      window.addEventListener('scroll', later, true);
      window.addEventListener('resize', later);
      setTimeout(fit, 600);
    })();
    """

    /// Retient les vidéos des fils (TikTok…) au fur et à mesure qu'ils se chargent,
    /// pour retrouver le lien exact de la vidéo affichée.
    static let feedHook = """
    (function () {
      if (window.__faxelHook) return; window.__faxelHook = true;
      // Utile à TikTok seulement : ailleurs, relire chaque réponse ralentissait le fil.
      if (!/(^|\\.)tiktok\\.com$/.test(location.hostname || '')) return;
      window.__faxelItems = [];
      function keyOf(u) { try { var x = new URL(u, location.href); return x.host + x.pathname; } catch (e) { return ''; } }
      function collect(obj, depth) {
        if (!obj || typeof obj !== 'object' || depth > 9) return;
        if (Array.isArray(obj)) { for (var i = 0; i < obj.length; i++) collect(obj[i], depth + 1); return; }
        var id = obj.id || obj.aweme_id || obj.itemId;
        var video = obj.video;
        if (id && video && typeof video === 'object' && /^\\d{10,}$/.test(String(id))) {
          var keys = [];
          ['playAddr', 'downloadAddr', 'cover', 'originCover', 'dynamicCover'].forEach(function (k) {
            var u = video[k]; if (typeof u === 'string') keys.push(keyOf(u));
            if (u && u.url_list) u.url_list.forEach(function (x) { keys.push(keyOf(x)); });
          });
          if (video.PlayAddrStruct && video.PlayAddrStruct.UrlList) video.PlayAddrStruct.UrlList.forEach(function (x) { keys.push(keyOf(x)); });
          if (video.bitrateInfo) video.bitrateInfo.forEach(function (b) { if (b.PlayAddr && b.PlayAddr.UrlList) b.PlayAddr.UrlList.forEach(function (x) { keys.push(keyOf(x)); }); });
          var author = obj.author ? (obj.author.uniqueId || obj.author.unique_id || '') : '';
          window.__faxelItems.push({ id: String(id), author: author, keys: keys });
          if (window.__faxelItems.length > 400) window.__faxelItems.shift();
        }
        for (var k in obj) { if (Object.prototype.hasOwnProperty.call(obj, k)) { var v = obj[k]; if (v && typeof v === 'object') collect(v, depth + 1); } }
      }
      var pattern = /item_list|recommend|feed|aweme|preload|related|explore/;
      function inspect(url, text) { if (!pattern.test(url || '')) return; try { collect(JSON.parse(text), 0); } catch (e) {} }
      var originalFetch = window.fetch;
      if (originalFetch) {
        window.fetch = function () {
          var args = arguments;
          return originalFetch.apply(this, args).then(function (response) {
            try {
              var url = (args[0] && args[0].url) || String(args[0]);
              if (pattern.test(url)) response.clone().text().then(function (t) { inspect(url, t); });
            } catch (e) {}
            return response;
          });
        };
      }
      var open = XMLHttpRequest.prototype.open, send = XMLHttpRequest.prototype.send;
      XMLHttpRequest.prototype.open = function (m, u) { this.__faxelUrl = u; return open.apply(this, arguments); };
      XMLHttpRequest.prototype.send = function () {
        var x = this;
        x.addEventListener('load', function () {
          try { if (x.responseType === '' || x.responseType === 'text') inspect(String(x.__faxelUrl), x.responseText); } catch (e) {}
        });
        return send.apply(this, arguments);
      };
      document.addEventListener('DOMContentLoaded', function () {
        try {
          ['__UNIVERSAL_DATA_FOR_REHYDRATION__', 'SIGI_STATE', '__NEXT_DATA__'].forEach(function (name) {
            var node = document.getElementById(name); if (node) collect(JSON.parse(node.textContent), 0);
          });
        } catch (e) {}
      });
    })();
    """

    /// Cherche le lien de la vidéo visible à l'écran (même dans un fil qui défile).
    // MARK: - Bouton magique des reels (Facebook, Instagram, YouTube Shorts)

    /// Passe au reel ou à la vidéo suivante (ou précédente) dans la page : bouton « suivant » du
    /// site s'il existe, sinon la vidéo suivante de la page, sinon un défilement d'un écran.
    /// Mode automatique : à la fin de chaque reel, le suivant démarre tout seul.
    static let reelScript = """
    (function(dir, auto, ads){
      var R = window.__cinevoReels;
      if (R && R.version !== 6) { if (R.timer) clearInterval(R.timer); if (R.off) R.off(); R = null; }
      if (!R) {
        R = window.__cinevoReels = { version: 6, auto: false, ads: false, timer: null, last: 0, lastAuto: 0, lastAd: 0, skipped: 0,
          dir: 1, touch: 0, rest: null, quiet: 0, born: Date.now(), finger: false, dirty: true, looked: 0,
          here: null, sig: '', since: 0, travel: 0, done: false, row: 0, leaving: null, left: null, kept: [],
          beat: 0, woke: 0, played: 0, bad: 0, nudged: false, traffic: Date.now(), clock: null, owners: {}, pathAt: 0, movedAt: 0, goal: null, wait: 0, allowed: null };
        R.videos = function () {
          return Array.prototype.slice.call(document.querySelectorAll('video')).filter(function (v) {
            var r = v.getBoundingClientRect(); return r.width > 80 && r.height > 80;
          });
        };
        R.play = function (v) { try { var p = v.play(); if (p && p.catch) p.catch(function () {}); } catch (e) {} };
        // Une vidéo sortie de l'écran se tait, sans arrêter celle qu'on regarde encore.
        R.hush = function (v) {
          setTimeout(function () {
            var r = v.getBoundingClientRect();
            if (r.bottom < innerHeight * 0.3 || r.top > innerHeight * 0.7) { try { v.pause(); } catch (e) {} }
          }, 700);
        };
        R.current = function (list) {
          var best = null, area = 0, h = innerHeight, w = innerWidth;
          list.forEach(function (v) {
            var r = v.getBoundingClientRect();
            var vis = Math.max(0, Math.min(r.bottom, h) - Math.max(r.top, 0)) * Math.max(0, Math.min(r.right, w) - Math.max(r.left, 0));
            if (vis > area) { area = vis; best = v; }
          });
          return best;
        };
        R.click = function (d) {
          var labels = d > 0
            ? ['Next card', 'Carte suivante', 'Next reel', 'Reel suivant', 'Next video', 'Vidéo suivante', 'Suivant', 'Next']
            : ['Previous card', 'Carte précédente', 'Previous reel', 'Reel précédent', 'Previous video', 'Vidéo précédente', 'Précédent', 'Previous'];
          for (var i = 0; i < labels.length; i++) {
            var list = document.querySelectorAll('[aria-label="' + labels[i] + '"]');
            for (var j = 0; j < list.length; j++) {
              var el = list[j], r = el.getBoundingClientRect();
              if (r.width > 0 && r.height > 0) { el.click(); return true; }
            }
          }
          return false;
        };
        R.scrolls = function (el) {
          if (el.scrollHeight <= el.clientHeight + 20) return false;
          var s = getComputedStyle(el).overflowY;
          return s === 'auto' || s === 'scroll';
        };
        R.scroller = function (from) {
          var el = from;
          while (el && el !== document.body && el !== document.documentElement) {
            if (R.scrolls(el)) return el;
            el = el.parentElement;
          }
          return document.scrollingElement || document.documentElement;
        };
        // La « fiche » d'un reel : du morceau touché (vidéo, image, texte) jusqu'au plus grand bloc qui ne contient que lui.
        R.card = function (from) {
          var el = from, good = null, base = 0;
          for (var i = 0; i < 40 && el && el !== document.body && el !== document.documentElement; i++) {
            var r = el.getBoundingClientRect();
            if (r.height > innerHeight * 1.6 || R.scrolls(el) || el.querySelectorAll('video').length > 1) break;
            if (r.height >= innerHeight * 0.4 && r.width >= Math.min(innerWidth * 0.5, 280)) {
              if (!base) base = r.width;
              if (r.width > base * 1.35) break;
              good = el;
            } else if (good) break;
            el = el.parentElement;
          }
          return good || from;
        };
        R.covers = function (el, y) { var r = el.getBoundingClientRect(); return r.top <= y && r.bottom >= y; };
        // La fiche au milieu de l'écran, même si ce n'est qu'une image.
        R.middle = function () {
          var x = innerWidth / 2, points = [0.5, 0.38, 0.62], spare = null;
          for (var p = 0; p < points.length; p++) {
            var stack = document.elementsFromPoint(x, innerHeight * points[p]);
            for (var i = 0; i < stack.length && i < 12; i++) {
              if (stack[i] === document.body || stack[i] === document.documentElement) break;
              var card = R.card(stack[i]);
              if (card.getBoundingClientRect().height >= innerHeight * 0.4 && R.covers(card, innerHeight / 2)) {
                if (card.querySelector('video,img') || (card.textContent || '').trim().length >= 12) return card;
                spare = spare || card;
              }
            }
          }
          return spare;
        };
        // Position réelle d'un bloc : sans le décalage que Cinevo ajoute lui-même pour garder la légende visible.
        R.topOf = function (el) {
          var top = el.getBoundingClientRect().top;
          for (var n = el; n && n !== document.body && n.style; n = n.parentElement) {
            var own = n.style.getPropertyValue('translate');
            if (own) { var y = parseFloat(String(own).trim().split(' ').pop()); if (!isNaN(y)) top -= y; }
          }
          return top;
        };
        // La fiche voisine dans la page, même si sa vidéo n'est pas encore chargée : { from, to } au même niveau.
        R.beside = function (card, d) {
          var box = card.getBoundingClientRect(), el = card;
          for (var i = 0; i < 6 && el && el !== document.body; i++, el = el.parentElement) {
            var next = d > 0 ? el.nextElementSibling : el.previousElementSibling;
            if (!next) continue;
            var n = next.getBoundingClientRect();
            if (n.height >= innerHeight * 0.4 && Math.abs(d > 0 ? n.top - box.bottom : box.top - n.bottom) < Math.max(90, innerHeight * 0.2)) return { from: el, to: next };
          }
          return null;
        };
        // Amène une fiche à la place habituelle, puis vérifie : la page change souvent de hauteur pendant le trajet.
        R.go = function (target, card, fast) {
          var goal = R.card(target), tall = goal.getBoundingClientRect().height, want = null;
          var pair = card ? R.beside(card, 1) || null : null, back = card ? R.beside(card, -1) : null;
          var from = pair && (pair.to === target || pair.to.contains(target)) ? pair.from : back && (back.to === target || back.to.contains(target)) ? back.from : null;
          if (from) goal = target.tagName === 'VIDEO' ? goal : target;
          tall = goal.getBoundingClientRect().height;
          function near(h) { return Math.abs(h - tall) < 40; }
          if (R.rest !== null && near(R.restTall || 0)) want = R.rest;
          else if (from && near(from.getBoundingClientRect().height)) want = R.topOf(from);
          else if (R.rest !== null) want = R.rest;
          if (want === null || Math.abs(want) > innerHeight * 0.4) want = null;
          // Le bas du reel (compte, légende, boutons) ne doit jamais finir sous le bord de l'écran.
          if (want !== null && tall <= innerHeight + 2 && want + tall > innerHeight + 2) want = innerHeight - tall;
          var sc = R.scroller(goal.parentElement || goal), before = sc.scrollTop, mark = R.goal = { card: goal, until: Date.now() + (fast ? 350 : 900) };
          function there() { return want === null || Math.abs(R.topOf(goal) - want) < 5; }
          if (want !== null) sc.scrollBy({ top: R.topOf(goal) - want, behavior: fast ? 'auto' : 'smooth' });
          else goal.scrollIntoView({ behavior: fast ? 'auto' : 'smooth', block: 'center' });
          function check(last) {
            if (R.goal !== mark || R.finger || R.touch > mark.until - 900 || !document.contains(goal)) return;
            if (Date.now() - R.movedAt < 90 && !last) { setTimeout(function () { check(true); }, 260); return; }
            if (want !== null && Math.abs(sc.scrollTop - before) < 4 && !there()) goal.scrollIntoView({ behavior: 'auto', block: 'center' });
            else if (!there() && Math.abs(R.topOf(goal) - want) < innerHeight * 1.2) sc.scrollBy({ top: R.topOf(goal) - want, behavior: 'auto' });
          }
          setTimeout(function () { check(false); }, fast ? 160 : 620);
        };
        // Les pubs déjà chargées juste après sont sautées d'avance : on ne les voit même pas passer.
        R.past = function (target, d) {
          if (!R.ads) return target;
          for (var i = 0; i < 4 && target; i++) {
            var card = target.tagName === 'VIDEO' ? R.card(target) : target;
            if (!R.reelPage(card) || R.detect(card) !== 'sponsor') return target;
            var next = R.beside(card, d);
            if (!next) return target;
            R.skipped++;
            target = next.to;
          }
          return target;
        };
        R.step = function (d) {
          var now = Date.now();
          // Deux appuis rapprochés : le deuxième est gardé et part juste après, il n'est plus perdu.
          if (now - R.last < 450) {
            clearTimeout(R.wait);
            R.wait = setTimeout(function () { R.last = 0; R.step(d); }, 460 - (now - R.last));
            return 'wait';
          }
          R.last = now;
          R.dir = d;
          R.touch = 0;
          R.leaving = null;
          if (R.click(d)) return 'click';
          // Trajet encore en cours : on part du reel visé, pas de celui qui défile au milieu.
          var card = R.goal && now < R.goal.until && document.contains(R.goal.card) ? R.goal.card : R.middle(), cur = R.current(R.videos());
          if (!card && cur) card = R.card(cur);
          if (!card) {
            var sc = R.scroller(cur || document.body);
            if (sc.scrollHeight > sc.clientHeight + 20) { sc.scrollBy({ top: d * sc.clientHeight * 0.92, behavior: 'smooth' }); return 'scroll'; }
            return R.key(d);
          }
          var muted = cur ? cur.muted : null;
          if (cur) R.hush(cur);
          return R.leave(card, d, false, muted);
        };
        R.key = function (d) {
          var key = d > 0 ? 'ArrowDown' : 'ArrowUp';
          document.dispatchEvent(new KeyboardEvent('keydown', { key: key, code: key, keyCode: d > 0 ? 40 : 38, bubbles: true }));
          return 'key';
        };
        // Quitte une fiche vers la suivante (ou la précédente), quel que soit son contenu.
        R.leave = function (card, d, fast, muted) {
          var box = card.getBoundingClientRect(), pair = R.beside(card, d), target = pair ? pair.to : null;
          if (!target) {
            var gap = innerHeight * 1.3;
            R.videos().forEach(function (v) {
              if (card.contains(v)) return;
              var r = v.getBoundingClientRect(), space = d > 0 ? r.top - box.bottom : box.top - r.bottom;
              if (space > -60 && space < gap) { gap = space; target = v; }
            });
          }
          if (target) {
            target = R.past(target, d);
            R.go(target, card, fast);
            setTimeout(function () {
              var v = target.tagName === 'VIDEO' ? target : target.querySelector('video');
              if (!v) return;
              if (muted !== null && muted !== undefined) v.muted = muted;
              R.play(v);
            }, fast ? 200 : 650);
            return 'card';
          }
          var sc = R.scroller(card.parentElement || card);
          if (sc.scrollHeight > sc.clientHeight + 20) { sc.scrollBy({ top: d * Math.max(box.height, innerHeight * 0.6), behavior: fast ? 'auto' : 'smooth' }); return 'scroll'; }
          return R.key(d);
        };
        // Publicités et vidéos de vente (Facebook, Instagram, TikTok, YouTube Shorts, Snapchat, X, Threads…), en vidéo ou en image.
        // 1. La mention « Sponsorisé » ou une étiquette publicitaire : c'est une pub, sans discussion.
        // 2. Sinon il faut plusieurs preuves de vente ensemble (R.proof) : un simple bouton « Envoyer un message »
        //    ou « En savoir plus » ne suffit pas, beaucoup de créateurs en ont un.
        R.sponsor = /^(sponsoris[ée]e?s?|sponsored|publicit[ée]|pub|ad|annonce|commandit[ée]e?|contenu sponsoris[ée]|contenu promotionnel|promotional content|partenariat r[ée]mun[ée]r[ée]|paid partnership|promoted|patrocinad[oa]|publicidad|promocionado|colaboraci[óo]n pagada|gesponsert|anzeige|werbung|bezahlte partnerschaft|реклама|спонсируется)$/i;
        R.buy = /^(acheter|achetez|acheter maintenant|achetez maintenant|buy now|shop now|order now|commander|commandez|commander maintenant|commandez maintenant|passer commande|voir l.offre|profiter de l.offre|obtenir l.offre|get offer|voir le produit|voir les produits|view product|voir la boutique|visit store|visiter la boutique|obtenir un devis|get quote|demander un devis|comprar|comprar ahora|jetzt kaufen|jetzt einkaufen|купить)$/i;
        R.contact = /^(discuter sur whatsapp|chat on whatsapp|envoyer un message whatsapp|send whatsapp message|install now|installer maintenant)$/i;
        R.soft = /^(en savoir plus|learn more|book now|r[ée]server|installer|discuter|whatsapp|envoyer un message|send message|contacter|contactez.nous|contact us|discuter avec nous|chat with us|obtenir des infos|plus d.infos|appeler|appeler maintenant|call now|shop|s.inscrire|sign up|faire un don|donate now)$/i;
        R.adLinks = 'a[href*="/ads/"],a[href*="ad_id="]';
        R.shopLinks = 'a[href*="/shop/"],a[href*="shop.app"],a[href*="tiktok.com/view/product"]';
        R.chatLinks = 'a[href*="wa.me"],a[href*="api.whatsapp.com"],a[href*="whatsapp.com/send"]';
        R.adTags = 'ytm-promoted-sparkles-web-renderer,ytm-ad-slot-renderer,ytd-ad-slot-renderer,ytm-companion-ad-renderer,ad-badge-view-model,[class*="ad-badge"],[class*="AdBadge"],[class*="ad-slot"],[data-ad-preview],[data-e2e*="ad-tag"],[data-e2e*="sponsor"],[data-testid*="placementTracking"]';
        R.saleWords = ['livraison', 'livré', 'commande', 'commandez', 'en stock', 'disponible', 'promo', 'solde', 'réduction', 'reduction', 'remise', 'boutique', 'magasin', 'shop', 'whatsapp', 'wa.me', 'inbox', 'en vente', 'à vendre', 'a vendre', 'à saisir', 'offre spéciale', 'offre de', 'prix', 'tarif', 'achat', 'garantie', 'gros et détail', 'pièces', 'paiement', 'delivery', 'order now', 'discount', 'special offer', 'on sale', 'for sale', 'in stock', 'dm us', 'shipping', 'precio', 'envío', 'oferta', 'versand', 'angebot', 'доставка', 'цена'];
        R.saleScore = function (text) {
          var t = (text || '').toLowerCase(), score = 0;
          if (/[0-9]{1,3}(?:[ .,]?[0-9]{3})+ ?(?:f|frs?|fcfa|cfa|xof|xaf|gnf|€|eur|euros?|dh|mad|da|dzd|[$]|usd|naira|ngn|ghs|cedis|ksh)(?![a-z])/.test(t) ||
              /(?:prix|price|precio|preis|цена|tarif)[^a-z0-9]{0,4}[0-9]/.test(t)) score += 2;
          if (/(?:^|[^0-9])[+]?[0-9]{2}(?:[ .-]?[0-9]{2}){3,5}(?:[^0-9]|$)/.test(t)) score += 1;
          var words = 0;
          for (var i = 0; i < R.saleWords.length && words < 3; i++) if (t.indexOf(R.saleWords[i]) >= 0) words++;
          return score + words;
        };
        // Le site écrit parfois sa mention avec des accents séparés, des caractères invisibles ou des lettres cyrilliques
        // identiques aux nôtres : on remet tout au propre avant de comparer.
        R.plain = function (text) {
          var t = String(text || ''), nbsp = String.fromCharCode(160), twin = { 'а': 'a', 'е': 'e', 'о': 'o', 'р': 'p', 'с': 'c', 'у': 'y', 'х': 'x', 'і': 'i' };
          if (t.normalize) t = t.normalize('NFC');
          t = t.split(nbsp).join(' ').replace(/[^0-9A-Za-zÀ-ÿА-яёі·•|.,' ’-]/g, '');
          if (/[A-Za-z]/.test(t)) t = t.replace(/[аеорсухі]/g, function (c) { return twin[c]; });
          return t;
        };
        // « 📣 Sponsorisée · 🌐 » : les pictogrammes autour du mot ne comptent pas, chaque partie est lue à part.
        R.says = function (text, words) {
          if (!text || text.length > 90) return false;
          var parts = R.plain(text).split(/[·•|]/);
          for (var i = 0; i < parts.length; i++) {
            var t = parts[i].replace(/^[^0-9A-Za-zÀ-ÿА-яё]+|[^0-9A-Za-zÀ-ÿА-яё]+$/g, '');
            if (t && t.length < 40 && words.test(t)) return true;
          }
          return false;
        };
        // Lettres éparpillées dans la page puis remises en ordre à l'écran : on les lit comme l'œil, de gauche à droite.
        R.seen = function (el) {
          var letters = [], list = el.children;
          for (var i = 0; i < list.length; i++) {
            var t = (list[i].textContent || '').trim(), r = list[i].getBoundingClientRect();
            if (!t || t.length > 2 || r.width < 1 || r.height < 1) continue;
            var s = getComputedStyle(list[i]);
            if (s.visibility === 'hidden' || s.opacity === '0' || s.position === 'absolute' && r.top > el.getBoundingClientRect().bottom) continue;
            letters.push([r.left, t]);
          }
          return letters.sort(function (a, b) { return a[0] - b[0]; }).map(function (l) { return l[1]; }).join('');
        };
        // Ce que dit la fiche : { sponsor, proof } (proof : force des boutons de vente ou de contact).
        R.read = function (card) {
          var found = { sponsor: false, proof: 0 }, n = 0;
          function test(t) {
            if (!t) return;
            if (R.says(t, R.sponsor)) found.sponsor = true;
            else if (R.says(t, R.buy)) found.proof = 4;
            else if (R.says(t, R.contact)) found.proof = Math.max(found.proof, 3);
            else if (R.says(t, R.soft)) found.proof = Math.max(found.proof, 1);
          }
          var labelled = card.querySelectorAll('[aria-label],[aria-labelledby]');
          for (var a = 0; a < labelled.length && a < 300 && !found.sponsor; a++) {
            test(labelled[a].getAttribute('aria-label'));
            var by = (labelled[a].getAttribute('aria-labelledby') || '').split(' ')[0], other = by ? document.getElementById(by) : null;
            if (other) test(other.textContent);
          }
          var walker = document.createTreeWalker(card, NodeFilter.SHOW_TEXT, null), node;
          while (!found.sponsor && n++ < 1500 && (node = walker.nextNode())) test(node.nodeValue);
          // Texte dessiné ailleurs et rappelé par un pictogramme.
          var uses = card.querySelectorAll('use');
          for (var u = 0; u < uses.length && u < 60 && !found.sponsor; u++) {
            var id = (uses[u].getAttribute('href') || uses[u].getAttribute('xlink:href') || '').slice(1), drawn = id ? document.getElementById(id) : null;
            if (drawn) test(drawn.textContent);
          }
          // Mot coupé en plusieurs morceaux (« Spons » + « orisée »), ou lettre par lettre.
          if (!found.sponsor) {
            var small = card.querySelectorAll('span,a,div,b,strong,button,p');
            for (var s = 0; s < small.length && s < 900 && !found.sponsor; s++) {
              var el = small[s], count = el.childElementCount;
              if (count < 2 || count > 80 || (el.textContent || '').length > 160) continue;
              if (el.textContent.length < 60) { test(el.innerText); if (!found.sponsor) test((el.innerText || '').split(String.fromCharCode(10)).join('')); }
              if (!found.sponsor && count > 5) test(R.seen(el));
            }
          }
          return found;
        };
        // 'sponsor' (pub déclarée), 'sale' (vente, plusieurs preuves) ou '' (reel normal).
        R.detect = function (card, settled) {
          if (!card || !card.querySelectorAll) return '';
          if (card.querySelector(R.adTags) || card.querySelector(R.adLinks)) return 'sponsor';
          var found = R.read(card);
          if (found.sponsor) return 'sponsor';
          // Facebook donne une adresse à chaque reel, jamais à ses pubs : un bouton de contact sous l'adresse d'un autre reel en est une.
          if (found.proof && settled && R.homeless()) return 'sponsor';
          var proof = found.proof;
          if (card.querySelector(R.shopLinks)) proof += 3;
          if (card.querySelector(R.chatLinks)) proof += 2;
          return proof + R.saleScore((card.innerText || card.textContent || '').slice(0, 4000)) >= 4 ? 'sale' : '';
        };
        // À qui est l'adresse affichée : au premier reel vu avec elle.
        R.own = function (now) {
          var path = location.pathname;
          if (path !== R.lastPath) { R.lastPath = path; R.pathAt = now; }
          if (R.sig && !R.owners[path] && now - R.since > 350 && now - R.pathAt < Math.max(1500, now - R.since + 900)) R.owners[path] = R.sig;
        };
        R.homeless = function () {
          var path = location.pathname, owner = R.owners[path], now = Date.now();
          return R.dir > 0 && /(^|[.])facebook[.]com$/.test(location.hostname) && /[/]reels?[/][0-9]/.test(path) &&
            !!owner && !!R.sig && owner !== R.sig && now - R.since > 1000 && R.pathAt < R.since - 900;
        };
        R.reelPage = function (card) {
          if (/[/](reel|reels|shorts|stories|spotlight|foryou|explore|video|videos|watch)([/?]|$)/.test(location.pathname + location.search)) return true;
          if (/(^|[.])tiktok[.]com$/.test(location.hostname)) return true;
          var type = getComputedStyle(R.scroller(card)).scrollSnapType || '';
          return /mandatory/.test(type);
        };
        // Ce qui identifie le contenu d'une fiche : les sites réutilisent les mêmes blocs pour d'autres reels.
        R.sign = function (card) {
          var v = card.tagName === 'VIDEO' ? card : card.querySelector('video');
          var src = v ? (v.currentSrc || v.src || v.poster || '') : '';
          if (src) return src;
          var list = card.querySelectorAll('img');
          for (var i = 0; i < list.length && i < 30; i++) {
            if (list[i].getBoundingClientRect().width > innerWidth * 0.4) return list[i].currentSrc || list[i].src || '';
          }
          return '';
        };
        R.same = function (card, sig, other) {
          if (!other || !other.card) return false;
          if (sig && other.sig) return sig === other.sig;
          return card === other.card || card.contains(other.card) || other.card.contains(card);
        };
        R.remembered = function (card, sig) {
          for (var i = 0; i < R.kept.length; i++) if (R.same(card, sig, R.kept[i])) return true;
          return false;
        };
        // Le reel au milieu de l'écran, et depuis quand il y est.
        R.follow = function (now) {
          if (!R.dirty && R.done && now - R.looked < 1200) return;
          R.dirty = false;
          R.looked = now;
          var cur = R.current(R.videos()), card = cur ? R.card(cur) : null;
          if (cur && !cur.paused) R.played = now;
          if (!card || !R.covers(card, innerHeight / 2)) card = R.middle();
          if (!card) return;
          var sig = R.sign(card), near = R.here && (card === R.here || card.contains(R.here) || R.here.contains(card));
          // Même reel : la page a pu l'entourer autrement ou changer sa qualité, on ne recommence pas l'examen.
          if (R.here && ((sig && sig === R.sig && R.travel < innerHeight * 1.5) || (near && (sig === R.sig || (R.sig && R.travel < innerHeight * 0.5 && location.pathname === R.path))))) {
            R.here = card;
            R.path = location.pathname;
            return;
          }
          if (R.leaving && !R.same(card, sig, R.leaving)) { R.left = { card: R.leaving.card, sig: R.leaving.sig, at: now, tries: R.leaving.tries }; R.leaving = null; }
          // Un vrai reel vient d'être vu : le compteur de pubs à la suite repart de zéro.
          if (R.here && !R.ad) R.row = 0;
          R.ad = false;
          R.here = card;
          R.sig = sig;
          R.path = location.pathname;
          R.since = now;
          R.travel = 0;
          R.done = false;
          // Passée puis redemandée avec « Revoir » : elle reste. Les autres sont passées à nouveau si le site les déclare.
          if (R.allowed && R.same(card, sig, R.allowed)) R.done = true;
          R.again = R.remembered(card, sig);
        };
        // Une pub se décide à l'arrivée sur le reel. Passé ce délai, il n'est plus jamais quitté tout seul.
        R.filter = function (now) {
          if (!R.here || R.done || R.finger) return;
          // Page encore en mouvement : un saut maintenant serait annulé par le défilement.
          if (now - R.movedAt < 110) return;
          if (R.leaving) {
            if (now - R.leaving.at < 700) return;
            if (++R.leaving.tries > 3) { R.leaving = null; R.done = true; return; }
            return R.leaveAd(R.here, R.leaving.tries);
          }
          if (!R.reelPage(R.here)) { R.done = true; return; }
          if (!R.sig && (R.here.textContent || '').trim().length < 12) { R.since = now; return; }
          var age = now - R.since, why = R.detect(R.here, true);
          if (why === 'sponsor' || (why === 'sale' && age < 2000 && !R.again && now >= R.quiet)) return R.skip(R.here, why);
          if (age > 6000) { R.done = true; R.row = 0; }
        };
        R.word = function (fr, en, es, de, ru) {
          return { fr: fr, es: es, de: de, ru: ru }[(navigator.language || 'fr').slice(0, 2)] || en;
        };
        // Petit message en haut de la page, avec un bouton si besoin.
        R.note = function (text, label, action, time) {
          var el = document.getElementById('cinevo-ad-note');
          if (!el) {
            el = document.createElement('div');
            el.id = 'cinevo-ad-note';
            el.style.cssText = 'position:fixed;left:50%;top:132px;transform:translateX(-50%);z-index:2147483647;' +
              'background:rgba(20,184,166,.96);color:#fff;font:600 14px -apple-system,Segoe UI,Roboto,sans-serif;padding:9px 16px;' +
              'border-radius:999px;box-shadow:0 4px 16px rgba(0,0,0,.35);transition:opacity .25s;white-space:nowrap';
            (document.body || document.documentElement).appendChild(el);
          }
          el.textContent = text;
          if (label) {
            var more = document.createElement('span');
            more.textContent = label;
            more.style.cssText = 'margin-left:12px;padding:4px 10px;border-radius:999px;background:rgba(255,255,255,.24)';
            el.appendChild(more);
          }
          el.onclick = label ? function (e) { e.stopPropagation(); e.preventDefault(); el.style.opacity = '0'; el.style.pointerEvents = 'none'; action(); } : null;
          el.style.pointerEvents = label ? 'auto' : 'none';
          el.style.opacity = '1';
          clearTimeout(R.noteTimer);
          R.noteTimer = setTimeout(function () { el.style.opacity = '0'; el.style.pointerEvents = 'none'; }, time || 1300);
        };
        R.skip = function (card, why) {
          var now = Date.now(), item = { card: card, sig: R.sig };
          // Tout serait une vente ? Le filtre se trompe sans doute : il se tait un moment. Une mention « Sponsorisé » ne trompe pas.
          if (++R.row > (why === 'sponsor' ? 15 : 5)) { R.row = 0; R.quiet = now + 20000; R.done = true; return; }
          R.ad = true;
          var again = R.again;
          if (!again) R.kept.push(item);
          if (R.kept.length > 150) R.kept.shift();
          if (!again) R.skipped++;
          R.leaving = { card: card, sig: R.sig, tries: 0, at: now };
          R.leaveAd(card, 0);
          if (!again) R.note(R.word('Publicité ignorée', 'Ad skipped', 'Anuncio omitido', 'Werbung übersprungen', 'Реклама пропущена') + (R.skipped > 1 ? ' · ' + R.skipped : ''),
            R.word('Revoir', 'Go back', 'Volver', 'Zurück', 'Вернуть'), function () {
              R.leaving = R.left = null;
              R.allowed = item;
              if (document.contains(card)) R.go(card, null, false); else R.step(-1);
            }, 2600);
        };
        // La page n'a pas bougé : on essaie autrement, puis on laisse la main au lieu d'insister.
        R.leaveAd = function (card, tries) {
          var now = Date.now(), d = tries > 1 ? 1 : R.dir;
          R.leaving.at = now;
          R.lastAd = now;
          R.last = now;
          R.dirty = true;
          Array.prototype.forEach.call(card.querySelectorAll('video'), function (v) { try { v.pause(); } catch (e) {} });
          if (tries === 0 && R.click(d)) return;
          if (tries < 2) R.leave(card, d, true);
          else if (tries === 2) R.scroller(card.parentElement || card).scrollBy({ top: innerHeight, behavior: 'auto' });
          else R.key(1);
        };
        // Enchaînement : seulement quand le reel est vraiment fini. La durée annoncée d'une vidéo qui charge encore grandit :
        // elle doit être stable avant qu'on s'y fie.
        R.chain = function (now) {
          var v = R.current(R.videos());
          if (!v || now - R.lastAuto < 1500) return;
          var src = v.currentSrc || v.src || '', d = v.duration, t = v.currentTime, f = R.film;
          if (!f || f.v !== v || f.src !== src) { R.film = { v: v, src: src, d: d, at: now, top: t }; return; }
          if (!(d > 1) || !isFinite(d)) return;
          if (Math.abs(d - f.d) > 0.25) { f.d = d; f.at = now; return; }
          if (now - R.touch < 1500) { f.top = t; return; }
          var looped = f.top > d * 0.85 && t < Math.min(1.5, d * 0.3);
          var over = v.ended || looped || (now - f.at > 1500 && !v.paused && !v.seeking && d - t < 0.45);
          f.top = Math.max(f.top, t);
          var typing = document.activeElement && (/^(INPUT|TEXTAREA)$/.test(document.activeElement.tagName) || document.activeElement.isContentEditable);
          if (over && !R.finger && !typing) { R.lastAuto = now; R.film = null; R.step(1); }
        };
        // Page noire : ni vidéo prête, ni image, ni texte au milieu de l'écran.
        R.broken = function (now) {
          if (!document.body) return '';
          var seen = false, list = R.videos(), cur = R.current(list), size = innerWidth * innerHeight;
          function area(el) {
            var r = el.getBoundingClientRect();
            return Math.max(0, Math.min(r.bottom, innerHeight) - Math.max(r.top, 0)) * Math.max(0, Math.min(r.right, innerWidth) - Math.max(r.left, 0));
          }
          list.forEach(function (v) { if ((v.readyState >= 2 || v.poster) && area(v) > size * 0.12) seen = true; });
          if (!seen) {
            var images = document.images;
            for (var i = 0; i < images.length && i < 400 && !seen; i++) if (images[i].complete && images[i].naturalWidth > 0 && area(images[i]) > size * 0.12) seen = true;
          }
          if (!seen) {
            var el = document.elementFromPoint(innerWidth / 2, innerHeight / 2);
            for (var n = 0; n < 12 && el && el !== document.body && el !== document.documentElement; n++, el = el.parentElement) {
              var r = el.getBoundingClientRect();
              if (r.height > innerHeight * 1.2) break;
              if (/^(CANVAS|IFRAME)$/.test(el.tagName) || (el.innerText || '').trim().length > 24) seen = true;
              if (r.width > innerWidth * 0.3 && r.height > innerHeight * 0.2 && getComputedStyle(el).backgroundImage.indexOf('url(') >= 0) seen = true;
              if (seen) break;
            }
          }
          if (!seen) return 'blank';
          // La vidéo devrait jouer mais n'avance plus, faute de données.
          if (!cur || cur.paused || cur.ended || cur.readyState >= 3) { R.clock = null; return ''; }
          if (!R.clock || R.clock.v !== cur || R.clock.t !== cur.currentTime) { R.clock = { v: cur, t: cur.currentTime, at: now }; return ''; }
          return now - R.clock.at > 4000 ? 'frozen' : '';
        };
        R.guard = function (now) {
          if (now - (R.guarded || 0) < 900) return;
          R.guarded = now;
          if (!/[/](reel|reels|shorts|watch|foryou|spotlight|stories)([/?]|$)/.test(location.pathname + location.search)) { R.bad = 0; return; }
          if (R.finger || !R.broken(now)) { R.bad = 0; R.nudged = false; return; }
          if (!R.bad) { R.bad = now; return; }
          var wait = now - R.bad, woke = now - R.woke < 30000;
          if (!R.nudged && wait > 2500) { R.nudged = true; R.nudge(true); }
          // Rien n'arrive plus du réseau, ou c'est bien trop long : on relance la page, sur le même reel.
          if ((wait > (woke ? 6000 : 10000) && now - R.traffic > 3500) || wait > (woke ? 13000 : 22000)) { R.bad = now; R.revive(); }
        };
        // Réveille la page : elle croit parfois être encore en arrière-plan ou sans réseau.
        R.nudge = function (scroll) {
          R.nudging = true;
          try {
            window.dispatchEvent(new Event('online'));
            window.dispatchEvent(new Event('focus'));
            document.dispatchEvent(new Event('visibilitychange'));
          } catch (e) {}
          R.nudging = false;
          if (!scroll) return;
          var sc = R.scroller(document.elementFromPoint(innerWidth / 2, innerHeight / 2) || document.body);
          sc.scrollBy(0, -2);
          setTimeout(function () { sc.scrollBy(0, 2); }, 60);
        };
        R.revive = function () {
          var now = Date.now(), times = [], retry = function () { try { sessionStorage.removeItem('cinevo-revive'); } catch (e) {} location.reload(); };
          try { times = JSON.parse(sessionStorage.getItem('cinevo-revive') || '[]').filter(function (t) { return now - t < 180000; }); } catch (e) {}
          // Deux relances de suite n'ont rien donné : le réseau manque, on laisse la personne décider.
          if (times.length >= 2) {
            R.note(R.word('La suite ne charge pas', 'Nothing is loading', 'No se carga nada', 'Es lädt nichts', 'Ничего не загружается'), R.word('Réessayer', 'Retry', 'Reintentar', 'Erneut', 'Повторить'), retry, 9000);
            return;
          }
          times.push(now);
          try { sessionStorage.setItem('cinevo-revive', JSON.stringify(times)); } catch (e) { return; }
          R.note(R.word('Page relancée', 'Page restarted', 'Página reiniciada', 'Seite neu gestartet', 'Страница перезапущена'), '', null, 2000);
          setTimeout(function () { location.reload(); }, 250);
        };
        // Retour dans l'app : la vidéo qui jouait reprend et son image est redessinée (elle restait noire).
        R.wake = function () {
          var now = Date.now();
          if (now - R.woke < 1500) return;
          R.woke = now;
          R.bad = 0;
          R.nudged = false;
          R.dirty = true;
          var v = R.current(R.videos()), was = R.slept ? R.slept - R.played < 2500 : false;
          R.slept = 0;
          if (!v) return;
          var before = v.style.opacity;
          v.style.opacity = '0.99';
          setTimeout(function () { v.style.opacity = before; }, 160);
          if (was) setTimeout(function () { if (v.paused && !document.hidden) R.play(v); }, 300);
        };
        R.shown = function () { if (R.nudging) return; if (document.hidden) R.slept = R.slept || Date.now(); else R.wake(); };
        R.tick = function () {
          var now = Date.now(), gap = R.beat && now - R.beat > 4000;
          if (document.hidden) return;
          if (gap) { R.slept = R.slept || R.beat; R.wake(); }
          R.beat = now;
          R.follow(now);
          R.own(now);
          if (R.ads) R.filter(now);
          // Position habituelle d'un reel : relevée à l'ouverture, puis après un geste de la personne, page immobile.
          var calm = R.touch ? now - R.touch > 900 && now - R.touch < 6000 : R.rest === null && now - R.born > 800;
          if (calm && now - R.lastAd > 2500 && now - R.last > 2500) {
            var still = R.middle();
            if (still) { var top = R.topOf(still); if (Math.abs(top) < innerHeight * 0.4) { R.rest = top; R.restTall = still.getBoundingClientRect().height; } }
            if (now - R.touch > 5000) R.touch = 0; else if (R.touch) R.touch = now - 6000;
          }
          if (R.auto) R.chain(now);
          R.guard(now);
        };
        // Dès que la page défile, on regarde (sans attendre le prochain passage), et on retient le sens du geste.
        R.tops = typeof WeakMap === 'function' ? new WeakMap() : null;
        R.moved = function (event) {
          var el = event.target === document ? (document.scrollingElement || document.documentElement) : event.target;
          if (!el || typeof el.scrollTop !== 'number' || el.clientHeight < innerHeight * 0.5) return;
          var before = R.tops ? R.tops.get(el) : undefined, now = Date.now();
          if (R.tops) R.tops.set(el, el.scrollTop);
          if (before !== undefined) R.travel += Math.abs(el.scrollTop - before);
          R.dirty = true;
          R.movedAt = now;
          if (before !== undefined && now - R.last > 900 && Math.abs(el.scrollTop - before) > 2) R.dir = el.scrollTop > before ? 1 : -1;
          if (R.ads && !R.soon) R.soon = setTimeout(function () { R.soon = 0; R.tick(); }, 130);
        };
        R.gesture = function () { R.touch = Date.now(); R.goal = null; };
        R.down = function () { R.finger = true; };
        R.up = function (e) { R.finger = !!(e.touches && e.touches.length); };
        // Un toucher dans le reel (son, commentaires, J'aime) : la personne le regarde, il ne sera pas quitté.
        R.tap = function (e) { if (R.here && !R.leaving && R.here.contains(e.target)) R.done = true; };
        var heard = [['scroll', 'moved'], ['touchmove', 'gesture'], ['wheel', 'gesture'], ['touchstart', 'down'], ['touchend', 'up'],
          ['touchcancel', 'up'], ['click', 'tap'], ['visibilitychange', 'shown']];
        heard.forEach(function (h) { document.addEventListener(h[0], R[h[1]], { capture: true, passive: true }); });
        try {
          R.net = new PerformanceObserver(function () { R.traffic = Date.now(); });
          R.net.observe({ type: 'resource' });
        } catch (e) {}
        R.off = function () {
          heard.forEach(function (h) { document.removeEventListener(h[0], R[h[1]], true); });
          if (R.net) R.net.disconnect();
        };
      }
      // Toujours en veille sur une page de reels : c'est ce qui relance une page restée noire.
      if (!R.timer) R.timer = setInterval(R.tick, 400);
      if (auto !== null || ads !== null) {
        if (auto !== null) R.auto = auto;
        if (ads !== null) {
          // Bouton allumé à l'instant : le reel affiché est examiné tout de suite.
          if (ads && !R.ads) { R.quiet = 0; R.done = false; R.since = Date.now(); R.dirty = true; }
          R.ads = ads;
        }
        return 'auto:' + R.auto + ' ads:' + R.ads + ' skipped:' + R.skipped;
      }
      if (dir === 0) return 'skipped:' + R.skipped;
      return R.step(dir);
    })(__DIR__, __AUTO__, __ADS__)
    """

    /// Mode automatique du bouton magique (gardé quand la page change).
    @Published var reelAuto = UserDefaults.standard.bool(forKey: "reelAuto")

    /// Le site affiché a des reels ou des vidéos verticales.
    var isReelSite: Bool {
        guard let url = URL(string: currentURL), let host = url.host?.lowercased() else { return false }
        let sites = ["facebook.com", "fb.watch", "instagram.com", "tiktok.com", "snapchat.com", "threads.net", "threads.com",
                     "x.com", "twitter.com", "kwai.com", "likee.video", "pinterest."]
        if sites.contains(where: { host == $0 || host.hasSuffix("." + $0) || ($0.hasSuffix(".") && host.contains($0)) }) { return true }
        return host.contains("youtube.com") && url.path.hasPrefix("/shorts")
    }

    /// La page affichée est un fil de reels ou de vidéos plein écran (pas l'accueil du site).
    var isReelPage: Bool {
        guard isReelSite, let url = URL(string: currentURL) else { return false }
        if url.host?.lowercased().hasSuffix("tiktok.com") == true { return true }
        let first = url.path.split(separator: "/").first.map(String.init) ?? ""
        return ["reel", "reels", "shorts", "watch", "stories", "spotlight", "video", "videos"].contains(first)
            || url.path.contains("/reel/") || url.path.contains("/videos/")
    }

    private static let reelReady = "!!(window.__cinevoReels && window.__cinevoReels.version === 6)"

    private func runReels(_ direction: Int, auto: Bool? = nil, ads: Bool? = nil) {
        func word(_ value: Bool?) -> String { value.map { $0 ? "true" : "false" } ?? "null" }
        let view = webView
        // Déjà dans la page : un appel court, au lieu de renvoyer tout le script à chaque toucher.
        view.evaluateJavaScript(Self.reelReady) { result, _ in
            if (result as? Bool) == true, direction != 0 {
                view.evaluateJavaScript("window.__cinevoReels.step(\(direction))", completionHandler: nil)
                return
            }
            let script = Self.reelScript.replacingOccurrences(of: "__DIR__", with: "\(direction)")
                .replacingOccurrences(of: "__AUTO__", with: word(auto)).replacingOccurrences(of: "__ADS__", with: word(ads))
            view.evaluateJavaScript(script, completionHandler: nil)
        }
    }

    /// Installe le script sur une page de reels s'il n'y est pas : réglages, et relance d'une page restée noire.
    private func restoreReels() {
        guard isReelSite else { return }
        let view = webView
        view.evaluateJavaScript(Self.reelReady) { [weak self] result, _ in
            guard let self, view === self.webView, (result as? Bool) != true else { return }
            self.runReels(0, auto: self.reelAuto, ads: self.reelSkipAds)
        }
    }

    func reelStep(_ direction: Int) {
        runReels(direction)
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
    }

    func setReelAuto(_ on: Bool) {
        reelAuto = on
        UserDefaults.standard.set(on, forKey: "reelAuto")
        runReels(0, auto: on)
    }

    /// Pubs et vidéos de vente ignorées automatiquement dans les reels (gardé quand la page change).
    @Published var reelSkipAds = UserDefaults.standard.bool(forKey: "reelSkipAds")

    func setReelSkipAds(_ on: Bool) {
        reelSkipAds = on
        UserDefaults.standard.set(on, forKey: "reelSkipAds")
        runReels(0, ads: on)
    }

    static let probe = """
    (function () {
      function meta(sel) { var e = document.querySelector(sel); return e ? (e.content || e.href || '') : ''; }
      function keyOf(u) { try { var x = new URL(u, location.href); return x.host + x.pathname; } catch (e) { return ''; } }
      var out = { href: location.href, og: meta('meta[property="og:url"]'), canonical: meta('link[rel="canonical"]'),
                  visible: '', src: '', title: document.title || '' };
      try {
        var best = null, bestScore = 0, videos = document.querySelectorAll('video');
        for (var i = 0; i < videos.length; i++) {
          var r = videos[i].getBoundingClientRect();
          var w = Math.max(0, Math.min(r.right, innerWidth) - Math.max(r.left, 0));
          var h = Math.max(0, Math.min(r.bottom, innerHeight) - Math.max(r.top, 0));
          var score = w * h + (videos[i].paused ? 0 : 1e7);
          if (w * h > 0 && score > bestScore) { bestScore = score; best = videos[i]; }
        }
        if (best) {
          var src = best.currentSrc || best.src || '';
          out.src = src;
          var keys = [keyOf(src), keyOf(best.poster || '')].filter(function (k) { return k; });
          var items = window.__faxelItems || [];
          for (var j = items.length - 1; j >= 0 && !out.visible; j--) {
            for (var q = 0; q < keys.length; q++) {
              if (items[j].keys.indexOf(keys[q]) >= 0) {
                out.visible = 'https://www.tiktok.com/@' + items[j].author + '/video/' + items[j].id; break;
              }
            }
          }
          // YouTube (page vidéo ou aperçu qui se lance tout seul dans le fil) : le lecteur connaît son identifiant.
          var player = best;
          for (var y = 0; player && y < 16 && !out.visible; y++, player = player.parentElement) {
            try {
              if (typeof player.getVideoData === 'function') {
                var data = player.getVideoData();
                if (data && data.video_id) { out.visible = 'https://www.youtube.com/watch?v=' + data.video_id; }
              }
            } catch (e) {}
          }
          var node = best;
          for (var d = 0; node && d < 14 && !out.visible; d++, node = node.parentElement) {
            var ident = (node.id || '') + ' ' + (node.getAttribute ? (node.getAttribute('data-video-id') || node.getAttribute('data-id') || '') : '');
            var m = ident.match(/(\\d{15,22})/);
            if (m && location.host.indexOf('tiktok') >= 0) { out.visible = 'https://www.tiktok.com/@/video/' + m[1]; break; }
            // Un conteneur qui renferme plusieurs vidéos mélange les liens de plusieurs publications.
            if (node.querySelectorAll && node.querySelectorAll('video').length > 1) break;
            if (d < 8 && node.querySelector) {
              // Seulement des liens web (pas « vnd.youtube:// » du bouton « Ouvrir app »).
              var links = node.querySelectorAll('a[href*="/video/"], a[href*="/reel/"], a[href*="/reels/"], a[href*="/p/"], a[href*="/shorts/"], a[href*="watch?v="], a[href*="/status/"]');
              for (var l = 0; l < links.length && !out.visible; l++) {
                var h = links[l].href;
                if (typeof h === 'string' && h.indexOf('http') === 0) { out.visible = h; }
              }
              if (out.visible) break;
            }
          }
        }
      } catch (e) {}
      return JSON.stringify(out);
    })()
    """


    override init() {
        super.init()
        let saved = UserDefaults.standard.stringArray(forKey: "browserTabs") ?? []
        let links = saved.compactMap { URL(string: $0) }
        if links.isEmpty {
            tabs = [BrowserTab(webView: makeWebView())]
            currentIndex = 0
            bind()
            load(BrowserModel.homeLink)
        } else {
            tabs = links.map { BrowserTab(webView: makeWebView(), pending: $0) }
            currentIndex = min(max(0, UserDefaults.standard.integer(forKey: "browserTabIndex")), tabs.count - 1)
            bind()
            loadPendingIfNeeded()
        }
        NotificationCenter.default.addObserver(self, selector: #selector(revivePage),
                                               name: UIApplication.willEnterForegroundNotification, object: nil)
    }

    private func makeWebView(configuration given: WKWebViewConfiguration? = nil) -> WKWebView {
        let configuration: WKWebViewConfiguration
        if let given = given {
            configuration = given
        } else {
            configuration = WKWebViewConfiguration()
            configuration.applicationNameForUserAgent = BrowserModel.agentEnd
            configuration.allowsInlineMediaPlayback = true
            configuration.allowsPictureInPictureMediaPlayback = true
            // Les reels démarrent seuls, comme dans Safari ; sans cela certains restaient figés sur la première image.
            configuration.mediaTypesRequiringUserActionForPlayback = []
            configuration.websiteDataStore = privateMode ? .nonPersistent() : .default()
            WebShield.apply(to: configuration)
            let script = WKUserScript(source: BrowserModel.touchFix, injectionTime: .atDocumentEnd, forMainFrameOnly: true)
            configuration.userContentController.addUserScript(script)
            let frameFix = WKUserScript(source: BrowserModel.videoFrameFix, injectionTime: .atDocumentEnd, forMainFrameOnly: true)
            configuration.userContentController.addUserScript(frameFix)
            let reelFit = WKUserScript(source: BrowserModel.reelFit, injectionTime: .atDocumentEnd, forMainFrameOnly: true)
            configuration.userContentController.addUserScript(reelFit)
            let hook = WKUserScript(source: BrowserModel.feedHook, injectionTime: .atDocumentStart, forMainFrameOnly: true)
            configuration.userContentController.addUserScript(hook)
            let watch = WKUserScript(source: BrowserModel.mediaWatch, injectionTime: .atDocumentStart, forMainFrameOnly: true)
            configuration.userContentController.addUserScript(watch)
            configuration.userContentController.add(WeakScriptHandler(self), name: "faxelMedia")
            let awake = WKUserScript(source: BrowserModel.awakeWatch, injectionTime: .atDocumentEnd, forMainFrameOnly: false)
            configuration.userContentController.addUserScript(awake)
            configuration.userContentController.add(WeakScriptHandler(self), name: "faxelAwake")
        }
        let view = WKWebView(frame: .zero, configuration: configuration)
        view.allowsBackForwardNavigationGestures = true
        view.scrollView.contentInsetAdjustmentBehavior = .never
        view.navigationDelegate = self
        view.uiDelegate = self
        return view
    }

    /// Fin de l'identité du navigateur ; le début est donné par iOS. Une version figée (iOS 17.5) ne correspondait plus
    /// au téléphone : des sites affichaient une ancienne page ou se méfiaient.
    static let agentEnd: String = {
        let system = ProcessInfo.processInfo.operatingSystemVersion
        return "Version/\(system.majorVersion).\(system.minorVersion) Mobile/15E148 Safari/604.1"
    }()
    static let desktopAgent = "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 "
        + "(KHTML, like Gecko) Version/17.5 Safari/605.1.15"

    @Published private(set) var desktopMode = false
    @Published private(set) var pageZoom: CGFloat = 1

    /// Version ordinateur ↔ version mobile du site, pour l'onglet affiché.
    func toggleDesktopSite() {
        let tab = currentTab
        tab.desktop.toggle()
        tab.webView.customUserAgent = tab.desktop ? Self.desktopAgent : nil
        desktopMode = tab.desktop
        if tab.webView.url != nil { tab.webView.reload() }
    }

    /// Taille du texte de la page (75 % à 150 %).
    func setPageZoom(_ value: CGFloat) {
        let tab = currentTab
        tab.zoom = min(max(value, 0.5), 2)
        tab.webView.pageZoom = tab.zoom
        pageZoom = tab.zoom
    }

    /// Barre « Rechercher dans la page » d'iOS.
    func findInPage() {
        if #available(iOS 16.0, *) {
            webView.isFindInteractionEnabled = true
            webView.findInteraction?.presentFindNavigator(showingReplace: false)
        }
    }

    /// Suit l'onglet affiché (adresse, progression, retour…).
    private func bind() {
        observations = []
        let view = webView
        observations = [
            view.observe(\.url, options: [.new]) { [weak self] view, _ in
                DispatchQueue.main.async { self?.sync(view) }
            },
            view.observe(\.title, options: [.new]) { [weak self] view, _ in
                DispatchQueue.main.async { self?.sync(view) }
            },
            view.observe(\.estimatedProgress, options: [.new]) { [weak self] view, _ in
                DispatchQueue.main.async {
                    guard let self = self, view === self.webView else { return }
                    self.progress = view.estimatedProgress
                }
            },
            view.observe(\.isLoading, options: [.new]) { [weak self] view, _ in
                DispatchQueue.main.async {
                    guard let self = self, view === self.webView else { return }
                    self.loading = view.isLoading
                }
            },
        ]
        sync(view)
        progress = view.estimatedProgress
        loading = view.isLoading
        desktopMode = currentTab.desktop
        pageZoom = currentTab.zoom
    }

    private func sync(_ view: WKWebView) {
        guard view === webView else { return }
        let link = view.url?.absoluteString ?? currentTab.pending?.absoluteString ?? ""
        if link != currentURL {
            currentURL = link
            if !link.isEmpty && !link.hasPrefix("about:") { address = link }
        }
        pageTitle = currentTab.title
        canGoBack = view.canGoBack
        canGoForward = view.canGoForward
        restoreReels()
    }

    private func loadPendingIfNeeded() {
        let tab = currentTab
        if tab.webView.url == nil, let url = tab.pending {
            tab.webView.load(URLRequest(url: url))
            tab.pending = nil
        }
    }

    func load(_ text: String) {
        let clean = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty else { return }
        var link = clean
        if !clean.lowercased().hasPrefix("http") {
            if clean.contains(".") && !clean.contains(" ") {
                link = "https://" + clean
            } else {
                let query = clean.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? clean
                link = "https://duckduckgo.com/?q=" + query
            }
        }
        guard let url = URL(string: link) else { return }
        address = link
        currentTab.pending = nil
        webView.load(URLRequest(url: url))
    }

    func goBack() { if webView.canGoBack { webView.goBack() } }
    func goForward() { if webView.canGoForward { webView.goForward() } }
    func reload() { if webView.isLoading { webView.stopLoading() } else { webView.reload() } }

    // MARK: Onglets

    func newTab(_ link: String? = nil) {
        captureSnapshot()
        let tab = BrowserTab(webView: makeWebView())
        tabs.append(tab)
        currentIndex = tabs.count - 1
        bind()
        load(link ?? BrowserModel.homeLink)
        saveTabs()
    }

    func select(_ id: UUID) {
        guard let index = tabs.firstIndex(where: { $0.id == id }) else { return }
        if index != currentIndex { captureSnapshot() }
        currentIndex = index
        bind()
        loadPendingIfNeeded()
        saveTabs()
    }

    func close(_ id: UUID) {
        guard let index = tabs.firstIndex(where: { $0.id == id }) else { return }
        let closing = tabs[index].webView
        ScreenAwake.clear(prefix: "web:\(ObjectIdentifier(closing).hashValue):")
        closing.stopLoading()
        closing.navigationDelegate = nil
        closing.uiDelegate = nil
        let wasCurrent = index == currentIndex
        tabs.remove(at: index)
        if tabs.isEmpty {
            tabs = [BrowserTab(webView: makeWebView())]
            currentIndex = 0
            bind()
            load(BrowserModel.homeLink)
        } else {
            if index < currentIndex {
                currentIndex -= 1
            } else if wasCurrent {
                currentIndex = min(index, tabs.count - 1)
            }
            bind()
            loadPendingIfNeeded()
        }
        saveTabs()
    }

    func closeAllTabs() {
        for tab in tabs {
            tab.webView.stopLoading()
            tab.webView.navigationDelegate = nil
            tab.webView.uiDelegate = nil
        }
        tabs = [BrowserTab(webView: makeWebView())]
        currentIndex = 0
        bind()
        load(BrowserModel.homeLink)
        saveTabs()
    }

    /// Image de la page affichée (pour la vue des onglets).
    func captureSnapshot(completion: (() -> Void)? = nil) {
        let tab = currentTab
        let configuration = WKSnapshotConfiguration()
        configuration.snapshotWidth = 360
        tab.webView.takeSnapshot(with: configuration) { [weak self] image, _ in
            if let image = image { tab.snapshot = image }
            self?.objectWillChange.send()
            completion?()
        }
    }

    private func saveTabs() {
        UserDefaults.standard.set(tabs.map { $0.link }.filter { !$0.isEmpty }, forKey: "browserTabs")
        UserDefaults.standard.set(currentIndex, forKey: "browserTabIndex")
    }

    // MARK: Signets et historique

    private static func loadEntries(_ key: String) -> [BrowserEntry] {
        guard let data = UserDefaults.standard.data(forKey: key),
              let list = try? JSONDecoder().decode([BrowserEntry].self, from: data) else { return [] }
        return list
    }

    private func saveEntries() {
        saveWork?.cancel()
        let history = self.history
        let bookmarks = self.bookmarks
        let work = DispatchWorkItem {
            if let data = try? JSONEncoder().encode(history) { UserDefaults.standard.set(data, forKey: "browserHistory") }
            if let data = try? JSONEncoder().encode(bookmarks) { UserDefaults.standard.set(data, forKey: "browserBookmarks") }
        }
        saveWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.8, execute: work)
    }

    private func remember(_ view: WKWebView) {
        guard let url = view.url, let scheme = url.scheme?.lowercased(), scheme == "http" || scheme == "https" else { return }
        let link = url.absoluteString
        let title = (view.title ?? "").isEmpty ? (url.host ?? link) : (view.title ?? link)
        if let index = history.firstIndex(where: { $0.url == link }) {
            var entry = history.remove(at: index)
            entry.visits += 1
            entry.date = Date()
            entry.title = title
            history.insert(entry, at: 0)
        } else {
            history.insert(BrowserEntry(title: title, url: link), at: 0)
            if history.count > 600 { history.removeLast(history.count - 600) }
        }
        saveEntries()
    }

    var isBookmarked: Bool {
        bookmarks.contains { $0.url == currentURL }
    }

    func toggleBookmark() {
        guard !currentURL.isEmpty else { return }
        if let index = bookmarks.firstIndex(where: { $0.url == currentURL }) {
            bookmarks.remove(at: index)
        } else {
            let title = pageTitle.isEmpty ? (URL(string: currentURL)?.host ?? currentURL) : pageTitle
            bookmarks.insert(BrowserEntry(title: title, url: currentURL), at: 0)
        }
        saveEntries()
    }

    func removeBookmarks(at offsets: IndexSet) {
        bookmarks.remove(atOffsets: offsets)
        saveEntries()
    }

    func moveBookmarks(from source: IndexSet, to destination: Int) {
        bookmarks.move(fromOffsets: source, toOffset: destination)
        saveEntries()
    }

    func removeHistory(_ ids: [String]) {
        history.removeAll { ids.contains($0.id) }
        saveEntries()
    }

    func clearHistory() {
        history = []
        saveEntries()
    }

    /// Passe en navigation privée (ou en revient) : les onglets repartent à neuf.
    func setPrivateMode(_ on: Bool) {
        guard privateMode != on else { return }
        privateMode = on
        // Les connexions de l'ancienne session privée sont oubliées (les téléchargements lancés gardent les leurs).
        PythonEngine.shared.run("private_cookies", ["forget": true])
        let addresses = tabs.map { $0.webView.url?.absoluteString ?? "" }
        for tab in tabs { tab.webView.stopLoading() }
        tabs = []
        for address in addresses {
            let tab = BrowserTab(webView: makeWebView())
            tabs.append(tab)
            if !address.isEmpty, let url = URL(string: address) { tab.webView.load(URLRequest(url: url)) }
        }
        if tabs.isEmpty { newTab() }
        currentIndex = min(currentIndex, max(0, tabs.count - 1))
        bind()
    }

    /// Remet le bouclier à jour sur les pages ouvertes (après avoir changé le réglage).
    func refreshShield() {
        for tab in tabs {
            WebShield.apply(to: tab.webView.configuration) {
                tab.webView.reload()
            }
        }
    }

    /// Efface cookies, caches et stockage laissés par les sites, plus l'historique.
    func clearSiteData(completion: @escaping () -> Void) {
        WebShield.clearSiteData { [weak self] in
            self?.clearHistory()
            completion()
        }
    }

    /// Les sites les plus visités (par domaine).
    var mostVisited: [BrowserEntry] {
        var byHost: [String: BrowserEntry] = [:]
        for entry in history {
            let host = entry.host
            if var known = byHost[host] {
                known.visits += entry.visits
                byHost[host] = known
            } else {
                var first = entry
                first.title = host
                first.url = (URL(string: entry.url)?.scheme ?? "https") + "://" + host
                byHost[host] = first
            }
        }
        return byHost.values.sorted { $0.visits > $1.visits }.prefix(8).map { $0 }
    }

    /// Suggestions pendant la saisie : signets puis historique.
    func suggestions(for text: String) -> [BrowserEntry] {
        let query = text.trimmingCharacters(in: .whitespaces).lowercased()
        guard !query.isEmpty, query != currentURL.lowercased() else { return [] }
        var seen = Set<String>()
        var result: [BrowserEntry] = []
        for entry in bookmarks + history {
            guard entry.title.lowercased().contains(query) || entry.url.lowercased().contains(query) else { continue }
            if seen.insert(entry.url).inserted { result.append(entry) }
            if result.count >= 10 { break }
        }
        return result
    }

    /// Meilleure adresse de vidéo pour la page affichée (la vidéo visible d'abord).
    func pageAddress(completion: @escaping (String, String) -> Void) {
        let fallback = webView.url?.absoluteString ?? ""
        webView.evaluateJavaScript(BrowserModel.probe) { result, _ in
            var object: [String: Any] = [:]
            if let text = result as? String, let data = text.data(using: .utf8),
               let parsed = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
                object = parsed
            }
            func value(_ key: String) -> String { (object[key] as? String) ?? "" }
            let title = value("title")
            let visible = value("visible")
            let href = value("href").isEmpty ? fallback : value("href")
            // Page vidéo YouTube : l'adresse affichée est la bonne (la vidéo principale).
            if let host = URL(string: href)?.host?.lowercased(), host.contains("youtube") || host.contains("youtu.be"),
               looksLikeVideo(href) {
                completion(href, title)
                return
            }
            // Facebook / Instagram : l'adresse de la page est celle de la publication affichée
            // (elle change quand on fait défiler les reels), plus fiable qu'un lien voisin.
            if let host = URL(string: href)?.host?.lowercased(),
               host.contains("facebook") || host.contains("fb.watch") || host.contains("instagram"),
               ["/reel/", "/reels/", "/videos/", "watch/?v=", "watch?v=", "/p/", "/tv/", "/share/v/", "/share/r/"]
                .contains(where: { href.lowercased().contains($0) }) {
                completion(href, title)
                return
            }
            if visible.lowercased().hasPrefix("http") {
                completion(visible, title)
                return
            }
            for candidate in [value("href"), value("og"), value("canonical"), fallback] where looksLikeVideo(candidate) {
                completion(candidate, title)
                return
            }
            let source = value("src")
            if source.lowercased().hasPrefix("http") {
                completion(source, title)
                return
            }
            completion(fallback, title)
        }
    }

    // MARK: Proposition de téléchargement

    func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) {
        if message.name == "faxelAwake", let body = message.body as? [String: Any] {
            // Vidéo en lecture dans une page : pas de mise en veille de l'écran.
            let view = message.webView.map { "\(ObjectIdentifier($0).hashValue)" } ?? "?"
            let frame = body["id"] as? String ?? "?"
            ScreenAwake.set("web:" + view + ":" + frame, body["playing"] as? Bool ?? false, ttl: 7)
            return
        }
        guard message.name == "faxelMedia", let body = message.body as? [String: Any] else { return }
        DispatchQueue.main.async { [weak self] in
            self?.videoStarted(body, in: message.webView)
        }
    }

    private func videoStarted(_ body: [String: Any], in view: WKWebView?) {
        let enabled = UserDefaults.standard.object(forKey: "askDownload") as? Bool ?? true
        guard enabled, let view = view, view === webView else { return }
        let page = body["page"] as? String ?? ""
        let source = body["src"] as? String ?? ""
        let muted = body["muted"] as? Bool ?? false
        let duration = (body["duration"] as? Double) ?? Double(body["duration"] as? Int ?? 0)
        // Aperçus muets du fil (YouTube, Facebook…) et très courtes animations : on ne dérange pas.
        if muted && !looksLikeVideo(page) { return }
        if duration > 0 && duration < 4 { return }
        let key = page + "|" + source
        guard !promptedKeys.contains(key) else { return }
        promptedKeys.insert(key)
        if promptedKeys.count > 300 { promptedKeys.removeAll() }
        mediaPrompt = true
        promptWork?.cancel()
        let work = DispatchWorkItem { [weak self] in self?.mediaPrompt = false }
        promptWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 9, execute: work)
    }

    func dismissPrompt() {
        promptWork?.cancel()
        mediaPrompt = false
    }

    // MARK: WKNavigationDelegate / WKUIDelegate

    /// iOS arrête parfois la page quand Cinevo passe en arrière-plan (mémoire) : elle revenait blanche.
    /// On la recharge aussitôt, à la même adresse.
    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
        if let tab = tabs.first(where: { $0.webView === webView }) {
            tab.snapshot = nil
        }
        if webView.url != nil { webView.reload() } else if let link = URL(string: currentURL), !currentURL.isEmpty {
            webView.load(URLRequest(url: link))
        }
    }

    /// Au retour dans l'app : si la page est vide (blanche), on la recharge.
    @objc private func revivePage() {
        let view = webView
        guard view.url != nil, !view.isLoading else { return }
        view.evaluateJavaScript("document.body ? document.body.childElementCount : 0") { result, error in
            let count = (result as? Int) ?? 0
            if error != nil || count == 0 { view.reload() }
        }
        // La vidéo qui jouait reprend ; si la suite du fil ne charge plus, la page est relancée.
        view.evaluateJavaScript("window.__cinevoReels && window.__cinevoReels.wake()", completionHandler: nil)
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        sync(webView)
        remember(webView)
        saveTabs()
        scheduleCookieExport()
        // Aperçu à jour pour la vue des onglets, une fois la page dessinée.
        if webView === self.webView {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) { [weak self] in
                guard let self, webView === self.webView else { return }
                self.captureSnapshot()
            }
        }
    }

    func webView(_ webView: WKWebView, didCommit navigation: WKNavigation!) {
        // Nouvelle page : les vidéos de l'ancienne ne comptent plus.
        ScreenAwake.clear(prefix: "web:\(ObjectIdentifier(webView).hashValue):")
        sync(webView)
    }

    /// Liens « nouvelle fenêtre » : ouverts dans un nouvel onglet.
    func webView(_ webView: WKWebView, createWebViewWith configuration: WKWebViewConfiguration,
                 for navigationAction: WKNavigationAction, windowFeatures: WKWindowFeatures) -> WKWebView? {
        guard navigationAction.targetFrame == nil else { return nil }
        captureSnapshot()
        let view = makeWebView(configuration: configuration)
        tabs.append(BrowserTab(webView: view))
        currentIndex = tabs.count - 1
        bind()
        saveTabs()
        return view
    }

    func webViewDidClose(_ webView: WKWebView) {
        if let tab = tabs.first(where: { $0.webView === webView }) {
            close(tab.id)
        }
    }

    // MARK: Connexions -> moteur (cookies.txt)

    func scheduleCookieExport() {
        exportWork?.cancel()
        let work = DispatchWorkItem { [weak self] in self?.exportCookies() }
        exportWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 2, execute: work)
    }

    /// Donne les connexions de l'onglet au moteur, puis appelle `completion` (toujours, sur le fil principal).
    /// Onglet normal : cookies.txt. Onglet privé : seulement pour `links`, gardées en mémoire, jamais écrites.
    func exportCookies(for links: [String] = [], completion: (() -> Void)? = nil) {
        let enabled = UserDefaults.standard.object(forKey: "useCookies") as? Bool ?? true
        let store = webView.configuration.websiteDataStore
        let isPrivate = !store.isPersistent
        guard enabled, !(isPrivate && links.isEmpty) else {
            completion?()
            return
        }
        let host = webView.url?.host?.lowercased() ?? ""
        store.httpCookieStore.getAllCookies { cookies in
            var lines = ["# Netscape HTTP Cookie File", "# Exporté par Cinevo", ""]
            for cookie in cookies where WebAccount.shareable(cookie.domain, page: host) {
                let domain = cookie.domain
                let flag = domain.hasPrefix(".") ? "TRUE" : "FALSE"
                let secure = cookie.isSecure ? "TRUE" : "FALSE"
                let expiry = Int(cookie.expiresDate?.timeIntervalSince1970 ?? 0)
                let name = cookie.name.replacingOccurrences(of: "\t", with: " ")
                let value = cookie.value.replacingOccurrences(of: "\t", with: " ")
                lines.append([domain, flag, cookie.path, secure, String(expiry), name, value].joined(separator: "\t"))
            }
            let text = lines.joined(separator: "\n") + "\n"
            if isPrivate {
                PythonEngine.shared.run("private_cookies", ["urls": links, "text": text]) { _ in completion?() }
                return
            }
            let target = PythonEngine.dataURL.appendingPathComponent("cookies.txt")
            DispatchQueue.global(qos: .userInitiated).async {
                try? text.write(to: target, atomically: true, encoding: .utf8)
                DispatchQueue.main.async { completion?() }
            }
        }
    }
}

/// Affiche la page de l'onglet en cours (change de vue quand on change d'onglet).
struct WebViewContainer: UIViewRepresentable {
    let webView: WKWebView

    func makeUIView(context: Context) -> UIView {
        let host = UIView()
        host.backgroundColor = .systemBackground
        attach(webView, to: host)
        return host
    }

    func updateUIView(_ host: UIView, context: Context) {
        if host.subviews.first !== webView {
            host.subviews.forEach { $0.removeFromSuperview() }
            attach(webView, to: host)
        }
    }

    private func attach(_ view: WKWebView, to host: UIView) {
        view.removeFromSuperview()
        view.translatesAutoresizingMaskIntoConstraints = false
        host.addSubview(view)
        NSLayoutConstraint.activate([
            view.leadingAnchor.constraint(equalTo: host.leadingAnchor),
            view.trailingAnchor.constraint(equalTo: host.trailingAnchor),
            view.topAnchor.constraint(equalTo: host.topAnchor),
            view.bottomAnchor.constraint(equalTo: host.bottomAnchor),
        ])
    }
}

/// Navigateur intégré (façon Amerigo) : onglets, signets, historique, sites les
/// plus visités ; le bouton envoie la vidéo affichée à Faxel.
struct BrowserView: View {
    @AppStorage("blockAds") private var blockAds = true
    @EnvironmentObject var model: AppModel
    @EnvironmentObject var browser: BrowserModel
    @Environment(\.dismiss) private var dismiss
    /// Seulement les compteurs : la barre du navigateur ne se redessine plus à chaque pourcentage.
    @ObservedObject private var counts = JobCounts.shared
    @FocusState private var editing: Bool
    @State private var quick: QuickLink?
    @State private var showTabs = false
    @State private var showBookmarks = false

    var body: some View {
        VStack(spacing: 0) {
            addressBar
            // Dans les reels, la page prend cette place ; les sites reviennent en touchant l'adresse.
            if editing || !browser.isReelPage {
                siteChips
            }
            ZStack(alignment: .top) {
                WebViewContainer(webView: browser.webView)
                if browser.loading && browser.progress < 1 {
                    ProgressView(value: browser.progress)
                        .tint(.brand)
                }
                if editing {
                    suggestions
                        .transition(.opacity)
                }
            }
            .overlay(alignment: .top) {
                if browser.mediaPrompt && !editing && !browser.isReelSite {
                    downloadPrompt
                        .padding(.horizontal, 14)
                        .padding(.top, 10)
                        .transition(.move(edge: .top).combined(with: .opacity))
                }
            }
            .animation(.spring(response: 0.4, dampingFraction: 0.85), value: browser.mediaPrompt)
            .overlay(alignment: .leading) {
                // Le bouton flotte sur le bord gauche : la page (reel, vidéo) garde toute sa hauteur,
                // nom du compte et légende compris.
                if !editing && !browser.isReelSite { floatingDownload }
            }
            if !editing && browser.isReelSite {
                reelBar
            }
            if !editing {
                toolbar
            }
        }
        .animation(.easeInOut(duration: 0.2), value: editing)
        .sheet(item: $quick) { link in
            QuickDownloadSheet(link: link)
                .environmentObject(model)
        }
        .fullScreenCover(isPresented: $showTabs) {
            BrowserTabsView()
                .environmentObject(browser)
        }
        .sheet(isPresented: $showBookmarks) {
            BookmarksHistoryView()
                .environmentObject(browser)
        }
    }

    // MARK: Barre des reels

    /// Sous la page et jamais dessus : le compte, la légende et les boutons du site restent visibles.
    private var reelBar: some View {
        HStack(spacing: 2) {
            // Toucher : téléchargé tout de suite ; appui long : choisir la qualité.
            Menu {
                Button {
                    downloadPage()
                } label: {
                    Label(L("Choisir la qualité…"), systemImage: "slider.horizontal.3")
                }
            } label: {
                reelItem("arrow.down.to.line", L("Télécharger"), tint: .brand)
                    .overlay(alignment: .topTrailing) {
                        if counts.active > 0 {
                            Text("\(counts.active)")
                                .font(.system(size: 10, weight: .bold).monospacedDigit())
                                .foregroundColor(.white)
                                .padding(.horizontal, 4)
                                .frame(minWidth: 16, minHeight: 16)
                                .background(Color.red, in: Capsule())
                                .offset(x: -12, y: 0)
                        }
                    }
            } primaryAction: {
                browser.dismissPrompt()
                downloadPage(queueNow: true)
            }
            Button {
                browser.setReelAuto(!browser.reelAuto)
                model.show(browser.reelAuto ? L("À la fin de chaque reel, le suivant démarre.") : L("Enchaînement arrêté."))
            } label: {
                reelItem("infinity", L("Enchaîner"), on: browser.reelAuto)
            }
            .accessibilityLabel(L("Enchaîner les reels automatiquement"))
            Button {
                browser.setReelSkipAds(!browser.reelSkipAds)
                model.show(browser.reelSkipAds ? L("Les publicités seront ignorées.") : L("Les publicités ne sont plus ignorées."))
            } label: {
                reelItem("hand.raised.slash", L("Sans pub"), on: browser.reelSkipAds)
            }
            .accessibilityLabel(L("Ignorer les publicités et vidéos de vente"))
            Button { browser.reelStep(-1) } label: {
                reelItem("chevron.up", L("Précédent"))
            }
            .accessibilityLabel(L("Reel précédent"))
            Button { browser.reelStep(1) } label: {
                reelItem("wand.and.stars", L("Suivant"), tint: .white)
                    .background(
                        RoundedRectangle(cornerRadius: 13, style: .continuous)
                            .fill(LinearGradient(colors: [Color.brand, Color.purple], startPoint: .topLeading, endPoint: .bottomTrailing))
                    )
            }
            .accessibilityLabel(L("Reel suivant"))
        }
        .buttonStyle(.plain)
        .padding(.horizontal, 8)
        .padding(.top, 5)
        .background(.bar)
    }

    private func reelItem(_ icon: String, _ title: String, on: Bool = false, tint: Color = .primary) -> some View {
        VStack(spacing: 3) {
            Image(systemName: icon)
                .font(.system(size: 16, weight: .bold))
                .frame(height: 18)
            Text(title)
                .font(.system(size: 10.5, weight: .semibold))
                .lineLimit(1)
                .minimumScaleFactor(0.7)
        }
        .foregroundColor(on ? .brand : tint)
        .frame(maxWidth: .infinity)
        .frame(height: 44)
        .background(RoundedRectangle(cornerRadius: 13, style: .continuous).fill(on ? Color.brand.opacity(0.18) : Color.clear))
        .contentShape(Rectangle())
    }

    // MARK: Barre d'adresse

    private var addressBar: some View {
        HStack(spacing: 8) {
            if !editing {
                Button {
                    browser.exportCookies()
                    model.showBrowser = false
                } label: {
                    Text(L("OK"))
                        .font(.ui(size: 16, weight: .semibold))
                        .frame(height: 36)
                }
            }
            HStack(spacing: 6) {
                Image(systemName: browser.currentURL.hasPrefix("https") && !editing ? "lock.fill" : "magnifyingglass")
                    .font(.ui(size: 12))
                    .foregroundColor(.secondary)
                TextField(L("Chercher ou saisir le nom du site…"), text: $browser.address)
                    .keyboardType(.webSearch)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled(true)
                    .submitLabel(.go)
                    .focused($editing)
                    .onSubmit {
                        browser.load(browser.address)
                        editing = false
                    }
                if editing && !browser.address.isEmpty {
                    Button {
                        browser.address = ""
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .foregroundColor(.secondary)
                    }
                } else if !editing {
                    Button {
                        browser.toggleBookmark()
                    } label: {
                        Image(systemName: browser.isBookmarked ? "star.fill" : "star")
                            .font(.ui(size: 14))
                            .foregroundColor(browser.isBookmarked ? .yellow : .secondary)
                    }
                    Button {
                        browser.reload()
                    } label: {
                        Image(systemName: browser.loading ? "xmark" : "arrow.clockwise")
                            .font(.ui(size: 14, weight: .semibold))
                            .foregroundColor(.brand)
                    }
                }
            }
            .padding(.horizontal, 10)
            .frame(height: 38)
            .background(RoundedRectangle(cornerRadius: 11, style: .continuous).fill(Color(.tertiarySystemFill)))
            if editing {
                Button(L("Annuler")) {
                    editing = false
                    browser.address = browser.currentURL
                }
                .font(.ui(size: 16))
            }
        }
        .padding(.horizontal, 10)
        .padding(.top, 6)
        .padding(.bottom, 4)
    }

    private var siteChips: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(browserSites) { site in
                    Button {
                        editing = false
                        browser.load(site.link)
                    } label: {
                        HStack(spacing: 6) {
                            SiteIcon(site: site, size: 20)
                            Text(site.name)
                        }
                    }
                    .font(.ui(size: 14, weight: .medium))
                    .foregroundColor(.primary)
                    .padding(.leading, 6)
                    .padding(.trailing, 14)
                    .frame(height: 30)
                    .background(Capsule().fill(Color(.tertiarySystemFill)))
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 6)
        }
    }

    // MARK: Suggestions (les plus visités, signets, historique)

    private var suggestions: some View {
        let typed = browser.address.trimmingCharacters(in: .whitespaces)
        let matches = browser.suggestions(for: typed)
        return List {
            if !matches.isEmpty {
                Section(L("Suggestions")) {
                    ForEach(matches) { entry in
                        entryRow(entry, icon: browser.bookmarks.contains(where: { $0.url == entry.url }) ? "star.fill" : "clock")
                    }
                }
            }
            if !typed.isEmpty && typed != browser.currentURL {
                Section {
                    Button {
                        browser.load(typed)
                        editing = false
                    } label: {
                        Label(L("Rechercher « {text} »", ["text": typed]), systemImage: "magnifyingglass")
                            .foregroundColor(.primary)
                    }
                }
            }
            let top = browser.mostVisited
            if !top.isEmpty {
                Section(L("Les plus visités")) {
                    ForEach(top) { entry in
                        entryRow(entry, icon: "globe")
                    }
                }
            }
            if !browser.bookmarks.isEmpty && typed.isEmpty {
                Section(L("Signets")) {
                    ForEach(browser.bookmarks.prefix(8)) { entry in
                        entryRow(entry, icon: "star.fill")
                    }
                }
            }
        }
        .listStyle(.insetGrouped)
        .scrollDismissesKeyboard(.immediately)
    }

    private func entryRow(_ entry: BrowserEntry, icon: String) -> some View {
        Button {
            browser.load(entry.url)
            editing = false
        } label: {
            HStack(spacing: 12) {
                SiteBadge(host: entry.host, size: 30)
                    .overlay(alignment: .bottomTrailing) {
                        if icon == "star.fill" {
                            Image(systemName: "star.fill")
                                .font(.system(size: 9))
                                .foregroundColor(.yellow)
                                .offset(x: 3, y: 3)
                        }
                    }
                VStack(alignment: .leading, spacing: 2) {
                    Text(entry.title)
                        .font(.ui(size: 15))
                        .foregroundColor(.primary)
                        .lineLimit(1)
                    Text(entry.url)
                        .font(.ui(size: 12))
                        .foregroundColor(.secondary)
                        .lineLimit(1)
                }
            }
        }
    }

    /// « Voulez-vous télécharger ce contenu ? » ✓ / ✗ (comme Amerigo).
    private var downloadPrompt: some View {
        HStack(spacing: 10) {
            Image(systemName: "arrow.down.circle.fill")
                .font(.ui(size: 18, weight: .semibold))
                .foregroundColor(.brand)
            Text(L("Télécharger cette vidéo ?"))
                .font(.ui(size: 14, weight: .semibold))
                .foregroundColor(.white)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
            Spacer(minLength: 6)
            Button {
                browser.dismissPrompt()
                downloadPage(queueNow: true)
            } label: {
                Image(systemName: "checkmark")
                    .font(.ui(size: 13, weight: .heavy))
                    .foregroundColor(.white)
                    .frame(width: 32, height: 32)
                    .background(Circle().fill(Color.green))
            }
            Button {
                browser.dismissPrompt()
            } label: {
                Image(systemName: "xmark")
                    .font(.ui(size: 13, weight: .heavy))
                    .foregroundColor(.white.opacity(0.9))
                    .frame(width: 32, height: 32)
                    .background(Circle().fill(Color.white.opacity(0.18)))
            }
        }
        .padding(.leading, 14)
        .padding(.trailing, 8)
        .padding(.vertical, 7)
        .background(
            Capsule()
                .fill(.ultraThinMaterial)
                .overlay(Capsule().fill(Color.black.opacity(0.55)))
                .overlay(Capsule().stroke(Color.white.opacity(0.12), lineWidth: 1))
                .shadow(color: .black.opacity(0.35), radius: 10, y: 3)
        )
        .frame(maxWidth: 360)
    }

    // MARK: Téléchargement et barre d'outils

    private var floatingDownload: some View {
        let active = counts.active
        return Button {
            downloadPage()
        } label: {
            ZStack {
                Circle().fill(Color.brand)
                    .shadow(color: .black.opacity(0.35), radius: 8, y: 3)
                Image(systemName: "arrow.down.to.line")
                    .font(.ui(size: 19, weight: .bold))
                    .foregroundColor(.white)
            }
            .frame(width: 50, height: 50)
            .overlay(alignment: .topTrailing) {
                if active > 0 {
                    Text("\(active)")
                        .font(.system(size: 11, weight: .bold).monospacedDigit())
                        .foregroundColor(.white)
                        .padding(.horizontal, 5)
                        .frame(minWidth: 18, minHeight: 18)
                        .background(Color.red, in: Capsule())
                        .offset(x: 4, y: -4)
                }
            }
        }
        .buttonStyle(.plain)
        .padding(.leading, 10)
        .opacity(0.92)
        .accessibilityLabel(L("Télécharger cette vidéo"))
    }

    private var downloadBar: some View {
        let active = counts.active
        return HStack(spacing: 10) {
            Button {
                downloadPage()
            } label: {
                HStack(spacing: 8) {
                    Image(systemName: "arrow.down.to.line")
                        .font(.ui(size: 14, weight: .bold))
                    Text(L("Télécharger cette vidéo"))
                        .font(.ui(size: 14, weight: .semibold))
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                }
                .foregroundColor(.white)
                .frame(maxWidth: .infinity)
                .frame(height: 38)
                .background(Capsule().fill(Color.brand))
            }
            .buttonStyle(.plain)
            if active > 0 {
                HStack(spacing: 5) {
                    ProgressView().scaleEffect(0.65)
                    Text("\(active)")
                        .font(.system(size: 13, weight: .semibold).monospacedDigit())
                }
                .padding(.horizontal, 10)
                .frame(height: 38)
                .background(Capsule().fill(Color.secondary.opacity(0.15)))
                .accessibilityLabel(L("{count} téléchargement(s) en cours", ["count": "\(active)"]))
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 6)
        .background(.bar)
    }

    private var toolbar: some View {
        HStack {
            toolButton("chevron.left", enabled: browser.canGoBack) { browser.goBack() }
            Spacer()
            toolButton("chevron.right", enabled: browser.canGoForward) { browser.goForward() }
            Spacer()
            pageMenu
            Spacer()
            toolButton("book", enabled: true) { showBookmarks = true }
            Spacer()
            Button {
                browser.captureSnapshot {
                    showTabs = true
                }
            } label: {
                ZStack {
                    RoundedRectangle(cornerRadius: 5, style: .continuous)
                        .stroke(Color.brand, lineWidth: 2)
                        .frame(width: 24, height: 24)
                    Text("\(browser.tabs.count)")
                        .font(.ui(size: 12, weight: .bold))
                        .foregroundColor(.brand)
                }
                .frame(width: 44, height: 40)
            }
            .contentShape(.contextMenuPreview, RoundedRectangle(cornerRadius: 12, style: .continuous))
            .contextMenu {
                Button {
                    browser.newTab()
                } label: {
                    Label(L("Nouvel onglet"), systemImage: "plus.square.on.square")
                }
                Button(role: .destructive) {
                    browser.close(browser.currentTab.id)
                } label: {
                    Label(L("Fermer cet onglet"), systemImage: "xmark")
                }
                Divider()
                Button {
                    browser.setPrivateMode(!browser.privateMode)
                } label: {
                    Label(browser.privateMode ? L("Quitter la navigation privée") : L("Navigation privée"),
                          systemImage: browser.privateMode ? "eye" : "eye.slash")
                }
                Button {
                    blockAds.toggle()
                    browser.refreshShield()
                } label: {
                    Label(blockAds ? L("Ne plus bloquer les pubs") : L("Bloquer les pubs et les traqueurs"),
                          systemImage: blockAds ? "shield.slash" : "shield.lefthalf.filled")
                }
                Button(role: .destructive) {
                    browser.clearSiteData {}
                } label: {
                    Label(L("Effacer les données de navigation"), systemImage: "trash")
                }
            }
        }
        .foregroundColor(.brand)
        .padding(.horizontal, 22)
        .padding(.vertical, 4)
        .background(.bar)
    }

    /// Menu « Plus » : partage, recherche dans la page, version ordinateur, taille du texte…
    private var pageMenu: some View {
        let url = URL(string: browser.currentURL)
        let hasPage = url != nil && !browser.currentURL.isEmpty && !browser.currentURL.hasPrefix("about:")
        return Menu {
            if let url, hasPage {
                ShareLink(item: url) {
                    Label(L("Partager"), systemImage: "square.and.arrow.up")
                }
                Button {
                    UIPasteboard.general.string = url.absoluteString
                    model.show(L("Lien copié."), .ok)
                } label: {
                    Label(L("Copier le lien"), systemImage: "doc.on.doc")
                }
            }
            Button {
                browser.findInPage()
            } label: {
                Label(L("Rechercher dans la page"), systemImage: "doc.text.magnifyingglass")
            }
            .disabled(!hasPage)
            Button {
                browser.toggleDesktopSite()
            } label: {
                Label(browser.desktopMode ? L("Version mobile du site") : L("Version ordinateur du site"),
                      systemImage: browser.desktopMode ? "iphone" : "desktopcomputer")
            }
            .disabled(!hasPage)
            Menu {
                ForEach([0.75, 0.9, 1.0, 1.15, 1.3, 1.5], id: \.self) { value in
                    Button {
                        browser.setPageZoom(CGFloat(value))
                    } label: {
                        if abs(browser.pageZoom - CGFloat(value)) < 0.01 {
                            Label("\(Int(value * 100)) %", systemImage: "checkmark")
                        } else {
                            Text("\(Int(value * 100)) %")
                        }
                    }
                }
            } label: {
                Label(L("Taille du texte") + " · \(Int((browser.pageZoom * 100).rounded())) %", systemImage: "textformat.size")
            }
            Divider()
            Button {
                browser.toggleBookmark()
            } label: {
                Label(browser.isBookmarked ? L("Retirer des signets") : L("Ajouter aux signets"),
                      systemImage: browser.isBookmarked ? "star.slash" : "star")
            }
            .disabled(!hasPage)
            Button {
                browser.newTab()
            } label: {
                Label(L("Nouvel onglet"), systemImage: "plus.square.on.square")
            }
        } label: {
            Image(systemName: "ellipsis.circle")
                .font(.ui(size: 20))
                .frame(width: 44, height: 40)
        }
    }

    private func toolButton(_ icon: String, enabled: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: icon)
                .font(.ui(size: 20, weight: .medium))
                .frame(width: 44, height: 40)
        }
        .disabled(!enabled)
    }

    /// `queueNow` : ajouté tout de suite à la file avec la qualité par défaut,
    /// on reste dans le navigateur pour continuer à défiler et en ajouter d'autres.
    private func downloadPage(queueNow: Bool = false) {
        editing = false
        browser.pageAddress { link, title in
            guard link.lowercased().hasPrefix("http") else {
                model.show(L("Aucune page ouverte."), .warn)
                return
            }
            if !looksLikeVideo(link), let host = URL(string: link)?.host?.lowercased(),
               ["youtube", "youtu.be", "tiktok", "facebook", "fb.watch", "instagram", "twitter", "x.com", "threads.net", "threads.com"]
                .contains(where: { host.contains($0) }) {
                model.show(L("Aucune vidéo trouvée sur cette page : ouvrez la vidéo (touchez-la), puis touchez à nouveau le bouton."),
                           .warn)
                return
            }
            // Les connexions d'abord (compte connecté ou onglet privé), l'analyse ou la file ensuite.
            browser.exportCookies(for: [link]) {
                if queueNow {
                    let media = UserDefaults.standard.string(forKey: "defaultMedia") ?? "video"
                    let quality = UserDefaults.standard.string(forKey: "defaultQuality") ?? "Meilleure"
                    let clean = title.replacingOccurrences(of: " - YouTube", with: "")
                    model.quickDownload([["url": link, "title": clean]], media: media,
                                        quality: media == "audio" ? "Meilleure" : quality)
                    return
                }
                quick = QuickLink(url: link, title: title)
            }
        }
    }
}

// MARK: - Vue des onglets

struct BrowserTabsView: View {
    @EnvironmentObject var browser: BrowserModel
    @Environment(\.dismiss) private var dismiss
    @State private var confirmCloseAll = false
    @State private var query = ""

    private var shown: [BrowserTab] {
        let text = query.trimmingCharacters(in: .whitespaces).lowercased()
        guard !text.isEmpty else { return browser.tabs }
        return browser.tabs.filter { $0.title.lowercased().contains(text) || $0.link.lowercased().contains(text) }
    }

    var body: some View {
        NavigationStack {
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVGrid(columns: [GridItem(.flexible(), spacing: 14), GridItem(.flexible(), spacing: 14)],
                              spacing: 18) {
                        ForEach(shown) { tab in
                            card(tab).id(tab.id)
                        }
                    }
                    .padding(.horizontal, 16)
                    .padding(.vertical, 12)
                    .padding(.bottom, 20)
                }
                .onAppear { proxy.scrollTo(browser.currentTab.id, anchor: .center) }
            }
            .background(Color(.systemGroupedBackground).ignoresSafeArea())
            .topSearch($query, L("Chercher dans les onglets"))
            .navigationTitle(L("{count} onglet(s)", ["count": "\(browser.tabs.count)"]))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarLeading) {
                    Button(L("Tout fermer")) { confirmCloseAll = true }
                        .foregroundColor(.red)
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(L("OK")) { dismiss() }
                }
                ToolbarItemGroup(placement: .bottomBar) {
                    Button {
                        browser.setPrivateMode(!browser.privateMode)
                    } label: {
                        Image(systemName: browser.privateMode ? "eye.slash.fill" : "eye.slash")
                            .font(.ui(size: 18))
                    }
                    Spacer()
                    Button {
                        browser.newTab()
                        dismiss()
                    } label: {
                        Image(systemName: "plus.circle.fill").font(.ui(size: 30))
                    }
                    Spacer()
                    Text(browser.privateMode ? L("Privée") : " ")
                        .font(.ui(.footnote))
                        .foregroundColor(.secondary)
                }
            }
            .confirmationDialog(L("Fermer tous les onglets ?"), isPresented: $confirmCloseAll, titleVisibility: .visible) {
                Button(L("Tout fermer"), role: .destructive) {
                    browser.closeAllTabs()
                    dismiss()
                }
            }
        }
    }

    private func card(_ tab: BrowserTab) -> some View {
        let isCurrent = tab.id == browser.currentTab.id
        let host = URL(string: tab.link)?.host ?? ""
        return VStack(alignment: .leading, spacing: 6) {
            ZStack(alignment: .topTrailing) {
                Button {
                    browser.select(tab.id)
                    dismiss()
                } label: {
                    Group {
                        if let image = tab.snapshot {
                            Image(uiImage: image).resizable().scaledToFill()
                        } else {
                            ZStack {
                                LinearGradient(colors: SiteBadge.colors(for: host).map { $0.opacity(0.35) },
                                               startPoint: .topLeading, endPoint: .bottomTrailing)
                                SiteBadge(host: host, size: 54)
                            }
                        }
                    }
                    .frame(maxWidth: .infinity)
                    .frame(height: 230, alignment: .top)
                    .clipped()
                    .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: 16, style: .continuous)
                            .stroke(isCurrent ? Color.brand : Color.primary.opacity(0.12), lineWidth: isCurrent ? 3 : 1)
                    )
                }
                .buttonStyle(.plain)
                Button {
                    withAnimation(.spring(response: 0.35, dampingFraction: 0.8)) {
                        browser.close(tab.id)
                    }
                } label: {
                    Image(systemName: "xmark")
                        .font(.ui(size: 11, weight: .bold))
                        .foregroundColor(.white)
                        .frame(width: 26, height: 26)
                        .background(Circle().fill(Color.black.opacity(0.65)))
                }
                .padding(8)
            }
            HStack(spacing: 6) {
                SiteBadge(host: host, size: 18)
                VStack(alignment: .leading, spacing: 1) {
                    Text(tab.title)
                        .font(.ui(size: 13, weight: .semibold))
                        .lineLimit(1)
                    if !host.isEmpty {
                        Text(host)
                            .font(.ui(size: 11))
                            .foregroundColor(.secondary)
                            .lineLimit(1)
                    }
                }
            }
            .padding(.horizontal, 2)
        }
        .contextMenu {
            Button {
                UIPasteboard.general.string = tab.link
            } label: {
                Label(L("Copier le lien"), systemImage: "doc.on.doc")
            }
            Button {
                browser.newTab(tab.link)
            } label: {
                Label(L("Dupliquer l'onglet"), systemImage: "plus.square.on.square")
            }
            Button(role: .destructive) {
                browser.close(tab.id)
            } label: {
                Label(L("Fermer cet onglet"), systemImage: "xmark")
            }
        }
    }
}

/// Pastille d'un site : initiale sur une couleur propre au site (sans rien télécharger).
struct SiteBadge: View {
    let host: String
    var size: CGFloat = 28

    static func colors(for host: String) -> [Color] {
        let palette: [[Color]] = [[.red, .orange], [.blue, .cyan], [.purple, .pink], [.green, .mint],
                                  [.indigo, .blue], [.orange, .yellow], [.teal, .green], [.pink, .red]]
        let seed = host.unicodeScalars.reduce(0) { ($0 &* 31 &+ Int($1.value)) & 0x7fffffff }
        return palette[seed % palette.count]
    }

    private var letter: String {
        var clean = host
        for prefix in ["www.", "m.", "mobile."] where clean.hasPrefix(prefix) {
            clean = String(clean.dropFirst(prefix.count))
        }
        return clean.first.map { String($0).uppercased() } ?? "•"
    }

    var body: some View {
        Text(letter)
            .font(.system(size: size * 0.5, weight: .bold, design: .rounded))
            .foregroundColor(.white)
            .frame(width: size, height: size)
            .background(
                RoundedRectangle(cornerRadius: size * 0.28, style: .continuous)
                    .fill(LinearGradient(colors: Self.colors(for: host), startPoint: .topLeading, endPoint: .bottomTrailing))
            )
    }
}

// MARK: - Signets et historique

struct BookmarksHistoryView: View {
    @EnvironmentObject var browser: BrowserModel
    @Environment(\.dismiss) private var dismiss
    @State private var section = "bookmarks"
    @State private var confirmClear = false
    @State private var query = ""

    private func matches(_ entry: BrowserEntry) -> Bool {
        let text = query.trimmingCharacters(in: .whitespaces).lowercased()
        return text.isEmpty || entry.title.lowercased().contains(text) || entry.url.lowercased().contains(text)
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                Picker("", selection: $section) {
                    Text(L("Signets")).tag("bookmarks")
                    Text(L("Historique")).tag("history")
                }
                .pickerStyle(.segmented)
                .padding(.horizontal, 16)
                .padding(.vertical, 10)
                if section == "bookmarks" {
                    bookmarksList
                } else {
                    historyList
                }
            }
            .searchable(text: $query, placement: .navigationBarDrawer(displayMode: .always),
                        prompt: L("Chercher dans les signets et l'historique"))
            .navigationTitle(L("Signets et historique"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button(L("OK")) { dismiss() }
                }
                ToolbarItem(placement: .navigationBarLeading) {
                    if section == "bookmarks" && !browser.bookmarks.isEmpty {
                        EditButton()
                    } else if section == "history" && !browser.history.isEmpty {
                        Button(L("Effacer")) { confirmClear = true }
                            .foregroundColor(.red)
                    }
                }
            }
            .confirmationDialog(L("Effacer tout l'historique ?"), isPresented: $confirmClear, titleVisibility: .visible) {
                Button(L("Effacer l'historique"), role: .destructive) { browser.clearHistory() }
            }
        }
    }

    @ViewBuilder
    private var bookmarksList: some View {
        if browser.bookmarks.isEmpty {
            VStack(spacing: 10) {
                Spacer()
                Image(systemName: "star")
                    .font(.ui(size: 40))
                    .foregroundColor(.brand)
                Text(L("Aucun signet"))
                    .font(.ui(size: 17, weight: .semibold))
                    .foregroundColor(.brand)
                Text(L("Touchez l'étoile dans la barre d'adresse pour garder une page."))
                    .font(.ui(size: 14))
                    .foregroundColor(.secondary)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 40)
                Spacer()
                Spacer()
            }
        } else {
            List {
                if query.isEmpty {
                    ForEach(browser.bookmarks) { entry in
                        row(entry, icon: "star.fill")
                    }
                    .onDelete { browser.removeBookmarks(at: $0) }
                    .onMove { browser.moveBookmarks(from: $0, to: $1) }
                } else {
                    ForEach(browser.bookmarks.filter(matches)) { entry in
                        row(entry, icon: "star.fill")
                    }
                }
            }
            .listStyle(.plain)
        }
    }

    @ViewBuilder
    private var historyList: some View {
        if browser.history.isEmpty {
            VStack(spacing: 10) {
                Spacer()
                Image(systemName: "clock")
                    .font(.ui(size: 40))
                    .foregroundColor(.brand)
                Text(L("Aucun historique"))
                    .font(.ui(size: 17, weight: .semibold))
                    .foregroundColor(.brand)
                Spacer()
                Spacer()
            }
        } else {
            let groups = grouped(browser.history.filter(matches))
            List {
                ForEach(groups, id: \.title) { group in
                    Section(group.title) {
                        ForEach(group.items) { entry in
                            row(entry, icon: "clock")
                                .swipeActions {
                                    Button(role: .destructive) {
                                        browser.removeHistory([entry.id])
                                    } label: {
                                        Label(L("Supprimer"), systemImage: "trash")
                                    }
                                }
                        }
                    }
                }
            }
            .listStyle(.plain)
        }
    }

    private func grouped(_ entries: [BrowserEntry]) -> [(title: String, items: [BrowserEntry])] {
        let calendar = Calendar.current
        let formatter = DateFormatter()
        formatter.locale = Lang.locale
        formatter.dateStyle = .full
        var order: [String] = []
        var map: [String: [BrowserEntry]] = [:]
        for entry in entries {
            let title: String
            if calendar.isDateInToday(entry.date) {
                title = L("Aujourd'hui")
            } else if calendar.isDateInYesterday(entry.date) {
                title = L("Hier")
            } else {
                title = formatter.string(from: entry.date)
            }
            if map[title] == nil { order.append(title) }
            map[title, default: []].append(entry)
        }
        return order.map { ($0, map[$0] ?? []) }
    }

    private func row(_ entry: BrowserEntry, icon: String) -> some View {
        Button {
            browser.load(entry.url)
            dismiss()
        } label: {
            HStack(spacing: 12) {
                SiteBadge(host: entry.host, size: 30)
                    .overlay(alignment: .bottomTrailing) {
                        if icon == "star.fill" {
                            Image(systemName: "star.fill")
                                .font(.system(size: 9))
                                .foregroundColor(.yellow)
                                .offset(x: 3, y: 3)
                        }
                    }
                VStack(alignment: .leading, spacing: 2) {
                    Text(entry.title)
                        .font(.ui(size: 15))
                        .foregroundColor(.primary)
                        .lineLimit(1)
                    Text(entry.url)
                        .font(.ui(size: 12))
                        .foregroundColor(.secondary)
                        .lineLimit(1)
                }
            }
        }
        .contentShape(.contextMenuPreview, RoundedRectangle(cornerRadius: 12, style: .continuous))
        .contextMenu {
            Button {
                browser.newTab(entry.url)
                dismiss()
            } label: {
                Label(L("Ouvrir dans un nouvel onglet"), systemImage: "plus.square.on.square")
            }
            Button {
                UIPasteboard.general.string = entry.url
            } label: {
                Label(L("Copier le lien"), systemImage: "doc.on.doc")
            }
        }
    }
}
