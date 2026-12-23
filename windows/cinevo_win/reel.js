(function(dir, auto, ads){
  var R = window.__cinevoReels;
  if (R && R.version !== 3) { if (R.timer) clearInterval(R.timer); R = null; }
  if (!R) {
    R = window.__cinevoReels = { version: 3, auto: false, ads: false, timer: null, last: 0, lastAuto: 0, lastAd: 0, skipped: 0 };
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
    // Publicités et vidéos de vente (Facebook, Instagram, TikTok, YouTube Shorts, Snapchat, X, Threads…).
    // 1. Signaux sûrs : mention « Sponsorisé », bouton d'achat ou de contact (« Discuter sur WhatsApp »,
    //    « Envoyer un message », « Acheter »…), lien vers WhatsApp, Messenger ou une boutique.
    // 2. Sinon, le texte du reel : un prix, un numéro de téléphone et des mots de vente
    //    (livraison, commande, promo…) ensemble font une vidéo de vente.
    R.adWords = /^(sponsoris[ée]e?|sponsored|publicit[ée]|pub|ad|annonce|commandit[ée]e?|contenu sponsoris[ée]|contenu promotionnel|promotional content|partenariat r[ée]mun[ée]r[ée]|paid partnership|patrocinado|publicidad|gesponsert|anzeige|реклама|acheter|achetez|acheter maintenant|achetez maintenant|buy now|shop now|order now|commander|commandez|commander maintenant|voir l.offre|obtenir l.offre|get offer|en savoir plus|learn more|book now|r[ée]server|install now|installer|installer maintenant|discuter sur whatsapp|discuter|chat on whatsapp|whatsapp|envoyer un message|envoyer un message whatsapp|send message|send whatsapp message|contacter|contactez.nous|contact us|appeler|call now|voir le produit|voir les produits|view product|voir la boutique|visit store|visiter la boutique|shop|s.inscrire|sign up|faire un don|donate now|obtenir un devis|get quote|demander un devis)$/i;
    R.adLinks = 'a[href*="wa.me"],a[href*="whatsapp"],a[href*="m.me%2F"],a[href*="m.me/"],a[href*="/ads/"],a[href*="ad_id="],a[href*="/shop/"],a[href*="shop.app"],a[href*="tiktok.com/view/product"],a[href*="instagram.com/p/shop"]';
    R.adTags = 'ytm-promoted-sparkles-web-renderer,ytm-ad-slot-renderer,ytd-ad-slot-renderer,ytm-companion-ad-renderer,ad-badge-view-model,[class*="ad-badge"],[class*="AdBadge"],[class*="ad-slot"],[data-ad-preview],[data-e2e*="ad-tag"],[data-e2e*="sponsor"],[data-testid*="placementTracking"]';
    R.saleWords = ['livraison', 'livré', 'commande', 'commandez', 'en stock', 'disponible', 'promo', 'solde', 'réduction', 'reduction', 'remise', 'boutique', 'magasin', 'whatsapp', 'wa.me', 'inbox', 'en vente', 'à vendre', 'a vendre', 'à saisir', 'prix', 'tarif', 'achat', 'gros et détail', 'pièces', 'paiement', 'delivery', 'order now', 'discount', 'on sale', 'for sale', 'in stock', 'dm us', 'shipping', 'precio', 'envío', 'oferta', 'versand', 'angebot', 'доставка', 'цена'];
    R.saleScore = function (text) {
      var t = (text || '').toLowerCase(), score = 0;
      if (/[0-9]{1,3}(?:[ .,]?[0-9]{3})+ ?(?:f|frs?|fcfa|cfa|xof|xaf|gnf|€|eur|euros?|dh|mad|da|dzd|[$]|usd|naira|ngn|ghs|cedis|ksh)(?![a-z])/.test(t) ||
          /(?:prix|price|precio|preis|цена|tarif)[^a-z0-9]{0,4}[0-9]/.test(t)) score += 2;
      if (/(?:^|[^0-9])[+]?[0-9]{2}(?:[ .-]?[0-9]{2}){3,5}(?:[^0-9]|$)/.test(t)) score += 1;
      var words = 0;
      for (var i = 0; i < R.saleWords.length && words < 3; i++) if (t.indexOf(R.saleWords[i]) >= 0) words++;
      return score + words;
    };
    R.card = function (video) {
      var el = video;
      for (var i = 0; i < 14 && el && el.parentElement; i++) {
        var parent = el.parentElement, r = parent.getBoundingClientRect();
        if (parent.querySelectorAll('video').length > 1 || r.height > innerHeight * 1.5 || parent.scrollHeight > parent.clientHeight + 20) break;
        el = parent;
      }
      return el;
    };
    R.verdicts = typeof WeakMap === 'function' ? new WeakMap() : null;
    R.isAd = function (video) {
      // Le verdict est gardé ~3 s par vidéo : la page n'est pas relue sans arrêt (moins de chauffe).
      var cached = R.verdicts && R.verdicts.get(video);
      if (cached && Date.now() - cached.at < 3000) return cached.ad;
      var ad = R.detect(video);
      if (R.verdicts) R.verdicts.set(video, { ad: ad, at: Date.now() });
      return ad;
    };
    R.detect = function (video) {
      var card = R.card(video);
      if (!card || !card.querySelectorAll) return false;
      if (card.querySelector(R.adTags) || card.querySelector(R.adLinks)) return true;
      var labelled = card.querySelectorAll('[aria-label]');
      for (var a = 0; a < labelled.length && a < 300; a++) {
        if (R.adWords.test((labelled[a].getAttribute('aria-label') || '').trim())) return true;
      }
      var nodes = card.querySelectorAll('span,a,div,b,strong,button,p');
      for (var n = 0; n < nodes.length && n < 800; n++) {
        if (nodes[n].childElementCount > 1) continue;
        var t = (nodes[n].textContent || '').trim();
        if (t.length > 0 && t.length < 40 && R.adWords.test(t)) return true;
      }
      return R.saleScore((card.innerText || card.textContent || '').slice(0, 4000)) >= 3;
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
