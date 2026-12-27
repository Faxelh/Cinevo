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
