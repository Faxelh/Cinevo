(function(dir, auto, ads){
  var R = window.__cinevoReels;
  if (R && R.version !== 2) { if (R.timer) clearInterval(R.timer); R = null; }
  if (!R) {
    R = window.__cinevoReels = { version: 2, auto: false, ads: false, timer: null, last: 0, lastAuto: 0, lastAd: 0, skipped: 0 };
    R.videos = function () {
      return Array.prototype.slice.call(document.querySelectorAll('video')).filter(function (v) {
        var r = v.getBoundingClientRect(); return r.width > 80 && r.height > 80;
      });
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
    R.scroller = function (from) {
      var el = from;
      while (el && el !== document.body && el !== document.documentElement) {
        var s = getComputedStyle(el);
        if ((s.overflowY === 'auto' || s.overflowY === 'scroll') && el.scrollHeight > el.clientHeight + 20) return el;
        el = el.parentElement;
      }
      return document.scrollingElement || document.documentElement;
    };
    R.step = function (d) {
      var now = Date.now();
      if (now - R.last < 450) return 'busy';
      R.last = now;
      if (R.click(d)) return 'click';
      var list = R.videos(), cur = R.current(list);
      if (cur) {
        var i = list.indexOf(cur), target = list[i + d];
        if (target && Math.abs(target.getBoundingClientRect().top - cur.getBoundingClientRect().top) > 20) {
          try { cur.pause(); } catch (e) {}
          target.scrollIntoView({ behavior: 'smooth', block: 'center' });
          setTimeout(function () { try { target.muted = cur.muted; target.play(); } catch (e) {} }, 650);
          return 'video';
        }
      }
      var sc = R.scroller(cur || document.body);
      if (sc.scrollHeight > sc.clientHeight + 20) {
        sc.scrollBy({ top: d * sc.clientHeight * 0.92, behavior: 'smooth' });
        return 'scroll';
      }
      var key = d > 0 ? 'ArrowDown' : 'ArrowUp';
      document.dispatchEvent(new KeyboardEvent('keydown', { key: key, code: key, keyCode: d > 0 ? 40 : 38, bubbles: true }));
      return 'key';
    };
    // Publicités et vidéos de vente : mention « Sponsorisé » ou bouton d'achat dans le bloc du reel.
    // Seuls les petits textes isolés comptent (étiquette, bouton) : une légende qui parle d'« acheter »
    // ne fait pas passer un reel normal pour une pub.
    R.adWords = /^(sponsoris[ée]e?|sponsored|publicit[ée]|pub|annonce|commandit[ée]e?|contenu sponsoris[ée]|partenariat r[ée]mun[ée]r[ée]|paid partnership|patrocinado|publicidad|gesponsert|anzeige|реклама|acheter|achetez|acheter maintenant|achetez maintenant|buy now|shop now|order now|commander|commandez|voir l.offre|obtenir l.offre|get offer|en savoir plus|learn more|book now|réserver|install now|installer)$/i;
    R.card = function (video) {
      var el = video;
      for (var i = 0; i < 12 && el && el.parentElement; i++) {
        var parent = el.parentElement, r = parent.getBoundingClientRect();
        if (parent.querySelectorAll('video').length > 1 || r.height > innerHeight * 1.5 || parent.scrollHeight > parent.clientHeight + 20) break;
        el = parent;
      }
      return el;
    };
    R.isAd = function (video) {
      var card = R.card(video);
      if (!card || !card.querySelectorAll) return false;
      if (card.querySelector('ytm-promoted-sparkles-web-renderer,ytm-ad-slot-renderer,ytd-ad-slot-renderer,[class*="ad-badge"],[data-ad-preview],a[href*="/ads/"],a[href*="ad_id="]')) return true;
      var labelled = card.querySelectorAll('[aria-label]');
      for (var a = 0; a < labelled.length && a < 300; a++) {
        if (R.adWords.test((labelled[a].getAttribute('aria-label') || '').trim())) return true;
      }
      var nodes = card.querySelectorAll('span,a,div,b,strong');
      for (var n = 0; n < nodes.length && n < 600; n++) {
        if (nodes[n].childElementCount > 0) continue;
        var t = (nodes[n].textContent || '').trim();
        if (t.length > 0 && t.length < 40 && R.adWords.test(t)) return true;
      }
      return false;
    };
    R.tick = function () {
      var cur = R.current(R.videos());
      // Pub ou vidéo de vente : on passe tout de suite à la suivante.
      if (R.ads && cur && Date.now() - R.lastAd > 1500 && R.isAd(cur)) {
        R.lastAd = Date.now();
        R.last = 0;
        R.skipped++;
        try { cur.pause(); } catch (e) {}
        R.step(1);
        return;
      }
      if (!R.auto || Date.now() - R.lastAuto < 2500) return;
      if (cur && cur.duration > 1 && !cur.paused && cur.currentTime > cur.duration - 0.6) {
        R.lastAuto = Date.now();
        R.step(1);
      }
    };
  }
  if (auto !== null || ads !== null) {
    if (auto !== null) R.auto = auto;
    if (ads !== null) R.ads = ads;
    var on = R.auto || R.ads;
    if (on && !R.timer) R.timer = setInterval(R.tick, 400);
    if (!on && R.timer) { clearInterval(R.timer); R.timer = null; }
    if (ads === true) { var c = R.current(R.videos()); if (c && R.isAd(c)) { R.last = 0; R.skipped++; R.step(1); } }
    return 'auto:' + R.auto + ' ads:' + R.ads + ' skipped:' + R.skipped;
  }
  if (dir === 0) return 'skipped:' + R.skipped;
  return R.step(dir);
})(__DIR__, __AUTO__, __ADS__)
