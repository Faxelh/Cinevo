(function(dir, auto, ads){
  var R = window.__cinevoReels;
  if (R && R.version !== 4) { if (R.timer) clearInterval(R.timer); if (R.off) R.off(); R = null; }
  if (!R) {
    R = window.__cinevoReels = { version: 4, auto: false, ads: false, timer: null, last: 0, lastAuto: 0, lastAd: 0, skipped: 0,
      dir: 1, touch: 0, rest: null, stuck: 0, node: null, quiet: 0, born: Date.now() };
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
      var x = innerWidth / 2, points = [0.5, 0.38, 0.62];
      for (var p = 0; p < points.length; p++) {
        var stack = document.elementsFromPoint(x, innerHeight * points[p]);
        for (var i = 0; i < stack.length && i < 12; i++) {
          if (stack[i] === document.body || stack[i] === document.documentElement) break;
          var card = R.card(stack[i]);
          if (card.getBoundingClientRect().height >= innerHeight * 0.4 && R.covers(card, innerHeight / 2)) return card;
        }
      }
      return null;
    };
    // Avance d'une fiche exactement, en gardant l'alignement habituel de la page (barre du haut comprise).
    R.go = function (target, card, fast) {
      var goal = R.card(target), top = goal.getBoundingClientRect().top;
      var rest = R.rest !== null ? R.rest : (card ? card.getBoundingClientRect().top : null);
      if (rest === null || Math.abs(rest) > innerHeight * 0.4) rest = null;
      var sc = R.scroller(goal.parentElement || goal), before = sc.scrollTop;
      if (rest !== null) sc.scrollBy({ top: top - rest, behavior: fast ? 'auto' : 'smooth' });
      setTimeout(function () {
        if (rest === null || Math.abs(sc.scrollTop - before) < 4) goal.scrollIntoView({ behavior: fast ? 'auto' : 'smooth', block: 'center' });
      }, rest === null ? 0 : 260);
    };
    R.step = function (d) {
      var now = Date.now();
      if (now - R.last < 450) return 'busy';
      R.last = now;
      if (R.click(d)) return 'click';
      var list = R.videos(), cur = R.current(list), card = R.middle();
      // Une image au milieu (publicité sans vidéo) : on part d'elle, pas de la vidéo d'à côté.
      if (card && !(cur && R.covers(R.card(cur), innerHeight / 2))) return R.leave(card, d, false);
      if (cur) {
        var i = list.indexOf(cur), target = list[i + d];
        if (target && Math.abs(target.getBoundingClientRect().top - cur.getBoundingClientRect().top) > 20) {
          try { cur.pause(); } catch (e) {}
          R.go(target, R.card(cur), false);
          setTimeout(function () { try { target.muted = cur.muted; target.play(); } catch (e) {} }, 650);
          return 'video';
        }
      }
      var sc = R.scroller(cur || document.body);
      if (sc.scrollHeight > sc.clientHeight + 20) {
        sc.scrollBy({ top: d * sc.clientHeight * 0.92, behavior: 'smooth' });
        return 'scroll';
      }
      return R.key(d);
    };
    R.key = function (d) {
      var key = d > 0 ? 'ArrowDown' : 'ArrowUp';
      document.dispatchEvent(new KeyboardEvent('keydown', { key: key, code: key, keyCode: d > 0 ? 40 : 38, bubbles: true }));
      return 'key';
    };
    // Quitte une fiche vers la suivante (ou la précédente), quel que soit son contenu.
    R.leave = function (card, d, fast) {
      var box = card.getBoundingClientRect(), best = null, gap = innerHeight * 1.3;
      R.videos().forEach(function (v) {
        if (card.contains(v)) return;
        var r = v.getBoundingClientRect(), space = d > 0 ? r.top - box.bottom : box.top - r.bottom;
        if (space > -60 && space < gap) { gap = space; best = v; }
      });
      // La fiche voisine, même si sa vidéo n'est pas encore chargée.
      var el = card, near = null;
      for (var i = 0; i < 6 && el && el !== document.body; i++, el = el.parentElement) {
        var next = d > 0 ? el.nextElementSibling : el.previousElementSibling;
        if (!next) continue;
        var n = next.getBoundingClientRect();
        if (n.height >= innerHeight * 0.4 && Math.abs(d > 0 ? n.top - box.bottom : box.top - n.bottom) < 90) { near = next; break; }
      }
      var target = near || best;
      if (target) {
        R.go(target, card, fast);
        setTimeout(function () {
          var v = target.tagName === 'VIDEO' ? target : target.querySelector('video');
          try { if (v) v.play(); } catch (e) {}
        }, fast ? 200 : 650);
        return 'card';
      }
      var sc = R.scroller(card.parentElement || card);
      if (sc.scrollHeight > sc.clientHeight + 20) { sc.scrollBy({ top: d * Math.max(box.height, innerHeight * 0.6), behavior: fast ? 'auto' : 'smooth' }); return 'scroll'; }
      return R.key(d);
    };
    // Publicités et vidéos de vente (Facebook, Instagram, TikTok, YouTube Shorts, Snapchat, X, Threads…), en vidéo ou en image.
    // 1. La mention « Sponsorisé », ou un lien vers WhatsApp, Messenger ou une boutique.
    // 2. Un bouton d'achat ou de contact (« Commander », « Discuter sur WhatsApp »…).
    // 3. Sinon, le texte : un prix, un numéro de téléphone et des mots de vente ensemble font une vente.
    R.sponsor = /^(sponsoris[ée]e?s?|sponsored|publicit[ée]|pub|ad|annonce|commandit[ée]e?|contenu sponsoris[ée]|contenu promotionnel|promotional content|partenariat r[ée]mun[ée]r[ée]|paid partnership|promoted|patrocinad[oa]|publicidad|promocionado|colaboraci[óo]n pagada|gesponsert|anzeige|werbung|bezahlte partnerschaft|реклама|спонсируется)$/i;
    R.action = /^(acheter|achetez|acheter maintenant|achetez maintenant|buy now|shop now|order now|commander|commandez|commander maintenant|commandez maintenant|passer commande|voir l.offre|profiter de l.offre|obtenir l.offre|get offer|en savoir plus|learn more|book now|r[ée]server|install now|installer|installer maintenant|discuter sur whatsapp|discuter|chat on whatsapp|whatsapp|envoyer un message|envoyer un message whatsapp|send message|send whatsapp message|contacter|contactez.nous|contact us|appeler|appeler maintenant|call now|voir le produit|voir les produits|view product|voir la boutique|visit store|visiter la boutique|shop|s.inscrire|sign up|faire un don|donate now|obtenir un devis|get quote|demander un devis|comprar|comprar ahora|jetzt kaufen|jetzt einkaufen|купить)$/i;
    R.adLinks = 'a[href*="wa.me"],a[href*="whatsapp"],a[href*="m.me%2F"],a[href*="m.me/"],a[href*="/ads/"],a[href*="ad_id="],a[href*="/shop/"],a[href*="shop.app"],a[href*="tiktok.com/view/product"],a[href*="instagram.com/p/shop"]';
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
    // « 📣 Sponsorisée · 🌐 » : les pictogrammes autour du mot ne comptent pas, chaque partie est lue à part.
    R.says = function (text, words) {
      if (!text || text.length > 70) return false;
      var parts = text.split(/[·•|]/);
      for (var i = 0; i < parts.length; i++) {
        var t = parts[i].replace(/^[^0-9A-Za-zÀ-ÿА-яё]+|[^0-9A-Za-zÀ-ÿА-яё]+$/g, '');
        if (t && t.length < 40 && words.test(t)) return true;
      }
      return false;
    };
    // Ce que dit la fiche : { sponsor, action }.
    R.read = function (card) {
      var found = { sponsor: false, action: false }, n = 0;
      function test(t) {
        if (R.says(t, R.sponsor)) found.sponsor = true;
        else if (R.says(t, R.action)) found.action = true;
      }
      var labelled = card.querySelectorAll('[aria-label]');
      for (var a = 0; a < labelled.length && a < 300 && !found.sponsor; a++) test(labelled[a].getAttribute('aria-label'));
      var walker = document.createTreeWalker(card, NodeFilter.SHOW_TEXT, null), node;
      while (!found.sponsor && n++ < 1500 && (node = walker.nextNode())) test(node.nodeValue);
      // Mot coupé en plusieurs morceaux (« Spons » + « orisée »).
      if (!found.sponsor) {
        var small = card.querySelectorAll('span,a,div,b,strong,button,p');
        for (var s = 0; s < small.length && s < 900 && !found.sponsor; s++) {
          if (small[s].childElementCount > 1 && small[s].childElementCount < 30 && small[s].textContent.length < 60) test(small[s].innerText);
        }
      }
      return found;
    };
    R.detect = function (card, still) {
      if (!card || !card.querySelectorAll) return false;
      if (card.querySelector(R.adTags) || card.querySelector(R.adLinks)) return true;
      var found = R.read(card);
      if (found.sponsor) return true;
      var score = R.saleScore((card.innerText || card.textContent || '').slice(0, 4000));
      // Une image avec un simple « En savoir plus » n'est pas forcément une pub : il faut aussi un mot de vente.
      return score >= 3 || (found.action && (!still || score >= 1));
    };
    R.verdicts = typeof WeakMap === 'function' ? new WeakMap() : null;
    R.isAd = function (card, still) {
      // Le verdict est gardé un moment par fiche : la page n'est pas relue sans arrêt (moins de chauffe).
      // Les premiers sont relus plus vite, car le texte d'une pub arrive parfois après l'image.
      var now = Date.now(), seen = R.verdicts && R.verdicts.get(card);
      if (seen && now - seen.at < (seen.ad || seen.times > 3 ? 3000 : 700)) return seen.ad;
      var ad = R.detect(card, still);
      if (R.verdicts) R.verdicts.set(card, { ad: ad, at: now, times: seen ? seen.times + 1 : 1 });
      return ad;
    };
    R.reelPage = function (card) {
      if (/[/](reel|reels|shorts|stories|spotlight|foryou|explore|video|videos|watch)([/?]|$)/.test(location.pathname + location.search)) return true;
      if (/(^|[.])tiktok[.]com$/.test(location.hostname)) return true;
      var type = getComputedStyle(R.scroller(card)).scrollSnapType || '';
      return /mandatory/.test(type);
    };
    // La fiche publicitaire à l'écran, s'il y en a une.
    R.adOnScreen = function () {
      var list = R.videos(), cur = R.current(list), mid = innerHeight / 2;
      if (cur) {
        var own = R.card(cur);
        if (R.covers(own, mid)) return R.isAd(own, false) ? own : null;
      }
      var card = R.middle();
      return card && R.reelPage(card) && R.isAd(card, true) ? card : null;
    };
    R.note = function () {
      var words = { fr: 'Publicité ignorée', es: 'Anuncio omitido', de: 'Werbung übersprungen', ru: 'Реклама пропущена' };
      var text = (words[(navigator.language || 'fr').slice(0, 2)] || 'Ad skipped') + (R.skipped > 1 ? ' · ' + R.skipped : '');
      var el = document.getElementById('cinevo-ad-note');
      if (!el) {
        el = document.createElement('div');
        el.id = 'cinevo-ad-note';
        el.setAttribute('aria-hidden', 'true');
        el.style.cssText = 'position:fixed;left:50%;top:84px;transform:translateX(-50%);z-index:2147483647;pointer-events:none;' +
          'background:rgba(20,184,166,.95);color:#fff;font:600 14px -apple-system,Segoe UI,Roboto,sans-serif;padding:9px 16px;' +
          'border-radius:999px;box-shadow:0 4px 16px rgba(0,0,0,.35);transition:opacity .25s;white-space:nowrap';
        (document.body || document.documentElement).appendChild(el);
      }
      el.textContent = text;
      el.style.opacity = '1';
      clearTimeout(R.noteTimer);
      R.noteTimer = setTimeout(function () { el.style.opacity = '0'; }, 1300);
    };
    R.skip = function (card) {
      var now = Date.now();
      if (now < R.quiet) return false;
      var same = R.node === card && now - R.lastAd < 4000;
      R.stuck = same ? R.stuck + 1 : 0;
      R.node = card;
      R.lastAd = now;
      R.last = now;
      if (!same) { R.skipped++; R.note(); }
      Array.prototype.forEach.call(card.querySelectorAll('video'), function (v) { try { v.pause(); } catch (e) {} });
      // La page n'a pas bougé : on essaie autrement, puis on laisse la main au lieu d'insister.
      var d = R.stuck > 1 ? 1 : R.dir, sc = R.scroller(card.parentElement || card);
      if (R.stuck === 0 && R.click(d)) return true;
      if (R.stuck < 2) R.leave(card, d, true);
      else if (R.stuck === 2) sc.scrollBy({ top: innerHeight, behavior: 'auto' });
      else if (R.stuck === 3) R.key(1);
      else { R.quiet = now + 8000; R.stuck = 0; }
      return true;
    };
    R.tick = function () {
      var now = Date.now();
      if (R.ads && now - R.lastAd > 600) {
        var ad = R.adOnScreen();
        if (ad && R.skip(ad)) return;
      }
      // Position habituelle d'un reel : relevée à l'ouverture, puis après un geste de la personne, page immobile.
      var calm = R.touch ? now - R.touch > 900 && now - R.touch < 6000 : R.rest === null && now - R.born > 800;
      if (calm && now - R.lastAd > 2500 && now - R.last > 2500) {
        var still = R.middle();
        if (still) { var top = still.getBoundingClientRect().top; if (Math.abs(top) < innerHeight * 0.4) R.rest = top; }
        R.touch = 0;
      }
      if (!R.auto || now - R.lastAuto < 2500) return;
      var cur = R.current(R.videos());
      if (cur && cur.duration > 1 && !cur.paused && cur.currentTime > cur.duration - 0.6) {
        R.lastAuto = now;
        R.step(1);
      }
    };
    // Dès que la page défile, on regarde (sans attendre le prochain passage), et on retient le sens du geste.
    R.tops = typeof WeakMap === 'function' ? new WeakMap() : null;
    R.moved = function (event) {
      var el = event.target === document ? (document.scrollingElement || document.documentElement) : event.target;
      if (!el || typeof el.scrollTop !== 'number' || el.clientHeight < innerHeight * 0.5) return;
      var before = R.tops ? R.tops.get(el) : undefined, now = Date.now();
      if (R.tops) R.tops.set(el, el.scrollTop);
      if (before !== undefined && now - R.last > 900 && Math.abs(el.scrollTop - before) > 2) R.dir = el.scrollTop > before ? 1 : -1;
      if (R.ads && !R.soon) R.soon = setTimeout(function () { R.soon = 0; R.tick(); }, 130);
    };
    R.gesture = function () { R.touch = Date.now(); };
    document.addEventListener('scroll', R.moved, { capture: true, passive: true });
    document.addEventListener('touchmove', R.gesture, { capture: true, passive: true });
    document.addEventListener('wheel', R.gesture, { capture: true, passive: true });
    R.off = function () {
      document.removeEventListener('scroll', R.moved, true);
      document.removeEventListener('touchmove', R.gesture, true);
      document.removeEventListener('wheel', R.gesture, true);
    };
  }
  if (auto !== null || ads !== null) {
    if (auto !== null) R.auto = auto;
    if (ads !== null) R.ads = ads;
    var on = R.auto || R.ads;
    if (on && !R.timer) R.timer = setInterval(R.tick, 400);
    if (!on && R.timer) { clearInterval(R.timer); R.timer = null; }
    if (ads === true) { R.quiet = 0; var c = R.adOnScreen(); if (c) R.skip(c); }
    return 'auto:' + R.auto + ' ads:' + R.ads + ' skipped:' + R.skipped;
  }
  if (dir === 0) return 'skipped:' + R.skipped;
  return R.step(dir);
})(__DIR__, __AUTO__, __ADS__)
