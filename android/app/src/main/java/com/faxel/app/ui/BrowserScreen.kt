package com.faxel.app.ui

import android.annotation.SuppressLint
import android.content.Context
import android.graphics.Bitmap
import android.os.Bundle
import android.view.View
import android.view.ViewGroup
import android.webkit.CookieManager
import android.webkit.JavascriptInterface
import android.webkit.WebChromeClient
import android.webkit.WebResourceRequest
import android.webkit.WebView
import android.webkit.WebViewClient
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.aspectRatio
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.statusBarsPadding
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.lazy.grid.GridCells
import androidx.compose.foundation.lazy.grid.GridItemSpan
import androidx.compose.foundation.lazy.grid.LazyVerticalGrid
import androidx.compose.foundation.lazy.grid.items
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.KeyboardActions
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.rounded.ArrowBack
import androidx.compose.material.icons.automirrored.rounded.ArrowForward
import androidx.compose.material.icons.rounded.AllInclusive
import androidx.compose.material.icons.rounded.Block
import androidx.compose.material.icons.rounded.AutoAwesome
import androidx.compose.material.icons.rounded.Bookmark
import androidx.compose.material.icons.rounded.BookmarkBorder
import androidx.compose.material.icons.rounded.Close
import androidx.compose.material.icons.rounded.Download
import androidx.compose.material.icons.rounded.History
import androidx.compose.material.icons.rounded.Home
import androidx.compose.material.icons.rounded.Refresh
import androidx.compose.material3.Button
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.LinearProgressIndicator
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.foundation.layout.WindowInsets
import androidx.compose.foundation.layout.WindowInsetsSides
import androidx.compose.foundation.layout.only
import androidx.compose.foundation.layout.displayCutout
import androidx.compose.foundation.layout.windowInsetsPadding
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.layout.fillMaxHeight
import androidx.compose.ui.draw.clipToBounds
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.foundation.border
import androidx.compose.material.icons.rounded.KeyboardArrowDown
import androidx.compose.material.icons.rounded.KeyboardArrowUp
import androidx.compose.material.icons.rounded.PhoneAndroid
import androidx.compose.material.icons.rounded.Computer
import androidx.compose.material.icons.rounded.ContentCopy
import androidx.compose.material.icons.rounded.Share
import androidx.compose.material.icons.rounded.Search
import androidx.compose.material.icons.rounded.MoreVert
import androidx.compose.material.icons.rounded.Add
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.asImageBitmap
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.foundation.gestures.detectTapGestures
import androidx.compose.ui.platform.LocalFocusManager
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.input.ImeAction
import androidx.compose.ui.text.input.KeyboardType
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.compose.ui.viewinterop.AndroidView
import com.faxel.app.R
import com.faxel.app.data.Prefs
import com.faxel.app.data.WebLink
import com.faxel.app.engine.Engine
import java.net.URLEncoder

data class Site(val name: String, val url: String, val colors: List<Color>)

/** Adresse de l'icône d'un site (service d'icônes de Google, 128 px). */
fun siteIcon(url: String): String {
    val host = runCatching { java.net.URI(url).host }.getOrNull()?.removePrefix("m.")?.removePrefix("www.") ?: url
    return "https://www.google.com/s2/favicons?domain=$host&sz=128"
}

val sites = listOf(
    Site("YouTube", "https://m.youtube.com", listOf(Color(0xFFFF0000), Color(0xFFB00000))),
    Site("Instagram", "https://www.instagram.com", listOf(Color(0xFFF58529), Color(0xFFDD2A7B))),
    Site("Facebook", "https://m.facebook.com", listOf(Color(0xFF1877F2), Color(0xFF0A4CB3))),
    Site("X", "https://x.com", listOf(Color(0xFF333333), Color(0xFF000000))),
    Site("Threads", "https://www.threads.com", listOf(Color(0xFF555555), Color(0xFF111111))),
    Site("Vimeo", "https://vimeo.com", listOf(Color(0xFF1AB7EA), Color(0xFF0E7FA5))),
    Site("Dailymotion", "https://www.dailymotion.com", listOf(Color(0xFF0066DC), Color(0xFF00A3FF))),
    Site("SoundCloud", "https://m.soundcloud.com", listOf(Color(0xFFFF5500), Color(0xFFFF8800))),
)

/** Navigateur intégré : une seule WebView gardée pendant toute la vie de l'app. */
object Browser {
    /** Signale à l'app si une vidéo joue dans la page (reels, YouTube…). */
    /**
     * Bouton magique des reels (Facebook, Instagram, YouTube Shorts) : bouton « suivant » du site
     * s'il existe, sinon la vidéo suivante de la page, sinon un défilement d'un écran.
     * Mode automatique : à la fin de chaque reel, le suivant démarre tout seul.
     */
    private const val REEL_SCRIPT = """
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

    var reelAuto by mutableStateOf(false)
        private set

    fun isReelSite(address: String): Boolean {
        val uri = runCatching { android.net.Uri.parse(address) }.getOrNull() ?: return false
        val host = uri.host?.lowercase() ?: return false
        val reelHosts = listOf(
            "facebook.com", "fb.watch", "instagram.com", "tiktok.com", "snapchat.com", "threads.net", "threads.com",
            "x.com", "twitter.com", "kwai.com", "likee.video",
        )
        if (reelHosts.any { host == it || host.endsWith(".$it") } || "pinterest." in host) return true
        return "youtube.com" in host && (uri.path ?: "").startsWith("/shorts")
    }

    private const val REEL_READY = "!!(window.__cinevoReels && window.__cinevoReels.version === 6)"

    private fun runReels(web: WebView?, direction: Int, auto: Boolean? = null, ads: Boolean? = null) {
        web ?: return
        // Déjà dans la page : un appel court, au lieu de renvoyer tout le script à chaque toucher.
        web.evaluateJavascript(REEL_READY) { ready ->
            if (ready == "true" && direction != 0) {
                web.evaluateJavascript("window.__cinevoReels.step($direction)", null)
            } else {
                web.evaluateJavascript(
                    REEL_SCRIPT.replace("__DIR__", direction.toString())
                        .replace("__AUTO__", auto?.toString() ?: "null").replace("__ADS__", ads?.toString() ?: "null"),
                    null,
                )
            }
        }
    }

    fun reelStep(direction: Int) = runReels(view, direction)

    fun changeReelAuto(on: Boolean) {
        reelAuto = on
        Prefs.prefs.edit().putBoolean("reelAuto", on).apply()
        runReels(view, 0, auto = on)
    }

    /** Pubs et vidéos de vente ignorées automatiquement dans les reels. */
    var reelSkipAds by mutableStateOf(false)
        private set

    fun changeReelSkipAds(on: Boolean) {
        reelSkipAds = on
        Prefs.prefs.edit().putBoolean("reelSkipAds", on).apply()
        runReels(view, 0, ads = on)
    }

    /** Page de reels sans le script : il est remis (réglages, et relance d'une page restée noire). */
    private fun restoreReels(web: WebView, address: String) {
        if (!reelAuto && runCatching { Prefs.prefs.getBoolean("reelAuto", false) }.getOrDefault(false)) reelAuto = true
        if (!reelSkipAds && runCatching { Prefs.prefs.getBoolean("reelSkipAds", false) }.getOrDefault(false)) reelSkipAds = true
        if (!isReelSite(address)) return
        web.evaluateJavascript(REEL_READY) { ready ->
            if (ready != "true") runReels(web, 0, auto = reelAuto, ads = reelSkipAds)
        }
    }

    private const val AWAKE_SCRIPT = """
(function () {
  if (window.__faxelAwake) return; window.__faxelAwake = true;
  var last = null;
  function playing() {
    var list = document.querySelectorAll('video');
    for (var i = 0; i < list.length; i++) {
      var v = list[i];
      if (!v.paused && !v.ended && v.readyState >= 2) return true;
    }
    return false;
  }
  function report() {
    var now = playing();
    if (now || now !== last) { try { FaxelAwake.state(now); } catch (e) {} }
    last = now;
  }
  ['play', 'playing', 'pause', 'ended', 'emptied', 'abort'].forEach(function (name) {
    document.addEventListener(name, function () { setTimeout(report, 50); }, true);
  });
  document.addEventListener('visibilitychange', report);
  window.__faxelAwakeReport = function () { last = null; report(); };
  setInterval(report, 2000);
  report();
})();
"""

    /** Affiche le cadre vidéo complet sur les sites qui utilisent object-fit:cover. */
    private const val VIDEO_FRAME_FIX = """
(function () {
  if (window.__faxelFrameFix) return; window.__faxelFrameFix = true;
  // Seulement sur les sites de reels, et seulement le cadrage : les anciennes retouches
  // (transform, tailles maximales) cassaient certains lecteurs (écran noir, image figée).
  var host = location.hostname || '';
  if (!/(facebook\.com|instagram\.com|fb\.watch|tiktok\.com)${'$'}/.test(host)) return;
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
  var pending = false;
  new MutationObserver(function () {
    if (pending) return;
    pending = true;
    setTimeout(function () { pending = false; fix(); }, 400);
  }).observe(document.documentElement, { childList: true, subtree: true });
})();
"""

    /** Reels Facebook / Instagram : remonte le reel quand un bandeau du site le décale sous la barre du bas. */
    private const val REEL_FIT = """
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

    /** Vidéo en lecture dans la page : l'écran ne se met pas en veille. */
    private class AwakeBridge(private val web: WebView) {
        @JavascriptInterface
        fun state(playing: Boolean) {
            web.post {
                web.removeCallbacks(expire)
                web.keepScreenOn = playing && web.visibility == View.VISIBLE
                // La page redonne des nouvelles toutes les 2 s pendant la lecture ;
                // sans nouvelles depuis 7 s, l'écran peut de nouveau se mettre en veille.
                if (playing) web.postDelayed(expire, 7_000)
            }
        }

        private val expire = Runnable { web.keepScreenOn = false }
    }

    private var view: WebView? = null
    var url by mutableStateOf("")
    var title by mutableStateOf("")
    var progress by mutableIntStateOf(100)
    var canGoBack by mutableStateOf(false)
    var canGoForward by mutableStateOf(false)
    var home by mutableStateOf(true)
    var prompt by mutableStateOf<String?>(null)
    private val dismissed = HashSet<String>()

    // --- Onglets -----------------------------------------------------------------------------
    /** Un onglet : son adresse, son titre et un aperçu (une seule WebView est partagée). */
    data class WebTab(val id: Long, val url: String = "", val title: String = "", val thumb: androidx.compose.ui.graphics.ImageBitmap? = null)

    val tabs = androidx.compose.runtime.mutableStateListOf(WebTab(System.nanoTime()))
    var current by mutableIntStateOf(0)
        private set
    /** Après un changement d'onglet, l'historique Retour de l'onglet précédent est effacé. */
    private var clearHistoryOnLoad = false

    private fun storeCurrent(withThumb: Boolean) {
        val index = current.coerceIn(0, tabs.lastIndex)
        val tab = tabs[index]
        val thumb = if (withThumb && !home) capture() else if (home) null else tab.thumb
        tabs[index] = tab.copy(url = if (home) "" else url, title = if (home) "" else title, thumb = thumb)
    }

    /** Petite image de la page affichée, pour la vue des onglets. */
    private fun capture(): androidx.compose.ui.graphics.ImageBitmap? {
        val web = view ?: return null
        if (web.width <= 0 || web.height <= 0) return null
        return runCatching {
            val scale = 0.35f
            val bitmap = Bitmap.createBitmap((web.width * scale).toInt().coerceAtLeast(1), (web.height * scale).toInt().coerceAtLeast(1), Bitmap.Config.RGB_565)
            val canvas = android.graphics.Canvas(bitmap)
            canvas.scale(scale, scale)
            canvas.translate(-web.scrollX.toFloat(), -web.scrollY.toFloat())
            web.draw(canvas)
            bitmap.asImageBitmap()
        }.getOrNull()
    }

    fun refreshThumb() { if (!home) storeCurrent(true) }

    private var started = false

    /** Première ouverture du navigateur : le site choisi dans les Réglages, s'il y en a un. */
    fun start() {
        if (started) return
        started = true
        if (home && pending == null && url.isBlank() && Prefs.homePage.value.isNotBlank()) load(Prefs.homePage.value)
    }

    fun newTab(link: String? = null) {
        storeCurrent(true)
        tabs.add(WebTab(System.nanoTime()))
        current = tabs.lastIndex
        clearHistoryOnLoad = true
        val target = link?.ifBlank { null } ?: Prefs.homePage.value.ifBlank { null }
        if (target == null) { home = true; url = ""; title = "" } else load(target)
    }

    fun selectTab(index: Int) {
        if (index !in tabs.indices) return
        if (index == current) return
        storeCurrent(true)
        current = index
        val tab = tabs[index]
        clearHistoryOnLoad = true
        if (tab.url.isBlank()) { home = true; url = ""; title = "" } else load(tab.url)
    }

    fun closeTab(index: Int) {
        if (index !in tabs.indices) return
        if (tabs.size == 1) { tabs[0] = WebTab(System.nanoTime()); current = 0; home = true; url = ""; title = ""; return }
        val wasCurrent = index == current
        if (!wasCurrent) storeCurrent(false)
        tabs.removeAt(index)
        if (index < current) current -= 1
        if (wasCurrent) {
            current = current.coerceIn(0, tabs.lastIndex)
            val tab = tabs[current]
            clearHistoryOnLoad = true
            if (tab.url.isBlank()) { home = true; url = ""; title = "" } else load(tab.url)
        }
    }

    fun closeAllTabs() {
        tabs.clear()
        tabs.add(WebTab(System.nanoTime()))
        current = 0
        home = true; url = ""; title = ""
        clearHistoryOnLoad = true
    }

    // --- Version ordinateur, taille du texte, recherche dans la page -----------------------
    private const val DESKTOP_AGENT = "Mozilla/5.0 (X11; Linux x86_64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/124.0 Safari/537.36"
    var desktop by mutableStateOf(false)
        private set
    var zoom by mutableIntStateOf(100)
        private set
    var findMatches by mutableIntStateOf(0)
        private set
    var findActive by mutableIntStateOf(0)
        private set

    fun toggleDesktop() {
        desktop = !desktop
        view?.let {
            it.settings.userAgentString = if (desktop) DESKTOP_AGENT else null
            it.settings.loadWithOverviewMode = true
            it.settings.useWideViewPort = true
            if (!home) it.reload()
        }
    }

    fun setTextZoom(value: Int) {
        zoom = value.coerceIn(50, 200)
        view?.settings?.textZoom = zoom
    }

    fun find(text: String) {
        val web = view ?: return
        if (text.isBlank()) { web.clearMatches(); findMatches = 0; findActive = 0; return }
        web.findAllAsync(text)
    }

    fun findNext(forward: Boolean) { view?.findNext(forward) }

    fun clearFind() {
        view?.clearMatches()
        findMatches = 0
        findActive = 0
    }

    /** État (historique, page) gardé quand la WebView est recréée (rotation, tablette ↔ téléphone). */
    private var saved: Bundle? = null

    /**
     * Crée la WebView de l'écran. Une WebView n'est jamais déplacée d'un écran à l'autre
     * (cela la dessinait par-dessus la barre d'adresse et le menu sur tablette) :
     * on la recrée et on lui rend son historique.
     */
    @SuppressLint("SetJavaScriptEnabled")
    fun create(context: Context): WebView {
        val web = WebView(context)
        web.layoutParams = ViewGroup.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.MATCH_PARENT)
        web.setBackgroundColor(android.graphics.Color.rgb(11, 11, 15))
        web.settings.apply {
            javaScriptEnabled = true
            domStorageEnabled = true
            // Les reels démarrent seuls ; sans cela certains restaient figés sur la première image.
            mediaPlaybackRequiresUserGesture = false
            loadWithOverviewMode = true
            useWideViewPort = true
            builtInZoomControls = true
            displayZoomControls = false
            setSupportMultipleWindows(false)
        }
        web.addJavascriptInterface(AwakeBridge(web), "FaxelAwake")
        if (desktop) web.settings.userAgentString = DESKTOP_AGENT
        web.settings.textZoom = zoom
        web.setFindListener { active, count, _ ->
            findActive = if (count > 0) active + 1 else 0
            findMatches = count
        }
        CookieManager.getInstance().setAcceptCookie(true)
        CookieManager.getInstance().setAcceptThirdPartyCookies(web, true)
        web.webViewClient = object : WebViewClient() {
            override fun shouldOverrideUrlLoading(view: WebView, request: WebResourceRequest): Boolean {
                val scheme = request.url.scheme ?: return false
                return scheme != "http" && scheme != "https"
            }

            override fun onPageStarted(view: WebView, url: String, favicon: Bitmap?) {
                view.keepScreenOn = false
                update(view)
            }

            override fun onPageFinished(view: WebView, url: String) {
                view.evaluateJavascript(AWAKE_SCRIPT, null)
                view.evaluateJavascript(VIDEO_FRAME_FIX, null)
                view.evaluateJavascript(REEL_FIT, null)
                restoreReels(view, url)
                update(view)
                Prefs.visit(url, view.title ?: "")
                if (clearHistoryOnLoad) {
                    view.clearHistory()
                    clearHistoryOnLoad = false
                    update(view)
                }
                // Aperçu de l'onglet une fois la page dessinée.
                view.postDelayed({ if (view === this@Browser.view) refreshThumb() }, 800)
            }

            override fun doUpdateVisitedHistory(view: WebView, url: String, isReload: Boolean) {
                update(view)
                restoreReels(view, url)
            }
        }
        web.webChromeClient = object : WebChromeClient() {
            override fun onProgressChanged(view: WebView, newProgress: Int) {
                progress = newProgress
                // Les sites qui chargent sans fin (fil de reels) : le guetteur est posé tôt.
                if (newProgress >= 60) {
                    view.evaluateJavascript(AWAKE_SCRIPT, null)
                    view.evaluateJavascript(VIDEO_FRAME_FIX, null)
                    view.evaluateJavascript(REEL_FIT, null)
                }
            }

            override fun onReceivedTitle(view: WebView, title: String?) {
                this@Browser.title = title ?: ""
            }
        }
        saved?.let { web.restoreState(it) }
        saved = null
        view = web
        pending?.let {
            web.loadUrl(it)
            pending = null
        }
        return web
    }

    fun release(web: WebView) {
        saved = Bundle().also { web.saveState(it) }
        web.keepScreenOn = false
        web.removeJavascriptInterface("FaxelAwake")
        web.stopLoading()
        web.destroy()
        if (view === web) view = null
    }

    /** URL du Reel/status qui contient la vidéo visible, plutôt que la page du fil. */
    fun videoPageAddress(fallback: String, callback: (String) -> Unit) {
        val script = """(function(){try{var vs=[].slice.call(document.querySelectorAll('video'));var best=null,score=0;vs.forEach(function(v){var r=v.getBoundingClientRect(),w=Math.max(0,Math.min(r.right,innerWidth)-Math.max(r.left,0)),h=Math.max(0,Math.min(r.bottom,innerHeight)-Math.max(r.top,0)),s=w*h+(!v.paused?1e8:0);if(w*h>0&&s>score){score=s;best=v;}});if(best){var n=best;for(var i=0;i<6&&n;i++,n=n.parentElement){var a=n.querySelector&&n.querySelector('a[href*="/reel/"],a[href*="/videos/"],a[href*="/status/"]');if(a)return a.href;}}return location.href;}catch(e){return location.href;}})()"""
        val web = view
        if (web == null) { callback(fallback); return }
        web.evaluateJavascript(script) { raw ->
            val candidate = runCatching { org.json.JSONTokener(raw ?: "").nextValue() as? String }.getOrNull()
            callback(candidate?.takeIf { it.startsWith("http") } ?: fallback)
        }
    }

    fun setVisible(visible: Boolean) {
        val web = view ?: return
        web.visibility = if (visible) View.VISIBLE else View.INVISIBLE
        if (!visible) web.keepScreenOn = false
        else web.evaluateJavascript("window.__faxelAwakeReport && window.__faxelAwakeReport()", null)
        // Onglet caché : la vidéo de la page se met en pause.
        if (visible) web.onResume() else web.onPause()
    }

    fun goForward() {
        view?.goForward()
        home = false
    }

    fun reload() {
        view?.reload()
    }

    private fun update(web: WebView) {
        val current = web.url ?: return
        url = current
        title = web.title ?: ""
        canGoBack = web.canGoBack()
        canGoForward = web.canGoForward()
        val index = this@Browser.current
        tabs.getOrNull(index)?.let { tab ->
            if (tab.url != current || tab.title != title) tabs[index] = tab.copy(url = current, title = title)
        }
        prompt = if (Prefs.askDownload.value && isMediaPage(current) && current !in dismissed) current else null
    }

    fun load(input: String) {
        val text = input.trim()
        if (text.isEmpty()) return
        val target = when {
            text.startsWith("http://") || text.startsWith("https://") -> text
            !text.contains(' ') && text.contains('.') -> "https://$text"
            else -> searchUrl(text)
        }
        home = false
        view?.loadUrl(target) ?: run { pending = target }
    }

    var pending: String? = null

    fun searchUrl(query: String): String {
        val q = URLEncoder.encode(query, "UTF-8")
        return when (Prefs.searchEngine.value) {
            "duckduckgo" -> "https://duckduckgo.com/?q=$q"
            "bing" -> "https://www.bing.com/search?q=$q"
            "youtube" -> "https://m.youtube.com/results?search_query=$q"
            else -> "https://www.google.com/search?q=$q"
        }
    }

    fun back() {
        val web = view ?: return
        if (web.canGoBack()) web.goBack() else home = true
    }

    fun dismiss() {
        prompt?.let { dismissed += it }
        prompt = null
    }

    /** Page d'une vidéo, d'un son ou d'une publication (pas l'accueil d'un site). */
    fun isMediaPage(link: String): Boolean {
        val l = link.lowercase()
        return when {
            "youtube.com/watch" in l || "youtube.com/shorts/" in l || "youtu.be/" in l -> true
            "tiktok.com" in l -> "/video/" in l || "/photo/" in l || "vm.tiktok.com" in l || "vt.tiktok.com" in l
            "instagram.com" in l -> "/p/" in l || "/reel" in l || "/tv/" in l
            "facebook.com" in l || "fb.watch" in l -> "/watch" in l || "/reel" in l || "/videos/" in l || "fb.watch" in l
            "x.com/" in l || "twitter.com/" in l -> "/status/" in l
            "vimeo.com/" in l -> Regex("""vimeo\.com/\d+""").containsMatchIn(l)
            "dailymotion.com/video" in l -> true
            "soundcloud.com/" in l -> l.substringAfter("soundcloud.com/").substringBefore('?').trim('/').count { it == '/' } >= 1
            else -> false
        }
    }
}

@Composable
fun BrowserScreen(onDownload: () -> Unit, visible: Boolean = true) {
    val focus = LocalFocusManager.current
    var address by remember { mutableStateOf("") }
    var editing by remember { mutableStateOf(false) }
    var panel by remember { mutableStateOf<String?>(null) }
    val wide = Layout.wide

    LaunchedEffect(visible) {
        if (visible) Browser.start()
        Browser.setVisible(visible)
    }

    fun sendToDownload(link: String) {
        Browser.videoPageAddress(link) { selected ->
            Engine.pendingAutoDownload = false
            Engine.pendingLink = selected
            Browser.dismiss()
            onDownload()
        }
    }

    val context = LocalContext.current
    val queuedText = stringResource(R.string.browser_queued)

    /** Ajoute directement à la file de téléchargement : on reste dans le navigateur. */
    fun queue(link: String) {
        Browser.videoPageAddress(link) { selected ->
            Browser.dismiss()
            val media = Prefs.defaultMedia.value
            val title = Browser.title.removeSuffix(" - YouTube").trim()
            Engine.download(listOf(Triple(selected, title, null)), media, if (media == "audio") BEST else Prefs.defaultQuality.value)
            android.widget.Toast.makeText(context, queuedText, android.widget.Toast.LENGTH_SHORT).show()
        }
    }

    val canBack = Browser.canGoBack || !Browser.home
    val canDownload = !Browser.home && Browser.url.isNotBlank()
    val reels = !Browser.home && panel == null && !editing && Browser.isReelSite(Browser.url)

    @Composable
    fun BackButton() = IconButton(onClick = { Browser.back() }, enabled = canBack) {
        Icon(Icons.AutoMirrored.Rounded.ArrowBack, null, tint = if (canBack) Ink else Muted)
    }

    @Composable
    fun ForwardButton() = IconButton(onClick = { Browser.goForward() }, enabled = Browser.canGoForward) {
        Icon(Icons.AutoMirrored.Rounded.ArrowForward, null, tint = if (Browser.canGoForward) Ink else Muted)
    }

    @Composable
    fun ReloadButton() = IconButton(onClick = { Browser.reload() }, enabled = !Browser.home) {
        Icon(Icons.Rounded.Refresh, null, tint = if (!Browser.home) Ink else Muted)
    }

    @Composable
    fun HistoryButton() = IconButton(onClick = { panel = if (panel == null) "history" else null }) {
        Icon(Icons.Rounded.History, null, tint = if (panel != null) accent else Ink)
    }

    var finding by remember { mutableStateOf(false) }
    var findText by remember { mutableStateOf("") }
    var moreOpen by remember { mutableStateOf(false) }
    val copiedText = stringResource(R.string.link_copied)

    @Composable
    fun TabsButton() = IconButton(onClick = { Browser.refreshThumb(); panel = if (panel == "tabs") null else "tabs" }) {
        Box(
            Modifier.size(24.dp).border(2.dp, if (panel == "tabs") accent else Ink, RoundedCornerShape(6.dp)),
            contentAlignment = Alignment.Center,
        ) {
            Text("${Browser.tabs.size}", color = if (panel == "tabs") accent else Ink, fontSize = 12.sp, fontWeight = FontWeight.Bold)
        }
    }

    @Composable
    fun MoreButton() = Box {
        IconButton(onClick = { moreOpen = true }) { Icon(Icons.Rounded.MoreVert, null, tint = Ink) }
        androidx.compose.material3.DropdownMenu(moreOpen, onDismissRequest = { moreOpen = false }) {
            @Composable
            fun Item(text: String, icon: androidx.compose.ui.graphics.vector.ImageVector, enabled: Boolean = true, action: () -> Unit) =
                androidx.compose.material3.DropdownMenuItem(
                    text = { Text(text) },
                    leadingIcon = { Icon(icon, null) },
                    enabled = enabled,
                    onClick = { moreOpen = false; action() },
                )
            Item(stringResource(R.string.new_tab), Icons.Rounded.Add) { Browser.newTab(); panel = null }
            Item(stringResource(R.string.reload_page), Icons.Rounded.Refresh, !Browser.home) { Browser.reload() }
            Item(stringResource(R.string.bookmarks_history), Icons.Rounded.History) { panel = "history" }
            Item(stringResource(R.string.find_in_page), Icons.Rounded.Search, !Browser.home) { finding = true; panel = null }
            Item(
                stringResource(if (Browser.desktop) R.string.mobile_site else R.string.desktop_site),
                if (Browser.desktop) Icons.Rounded.PhoneAndroid else Icons.Rounded.Computer,
            ) { Browser.toggleDesktop() }
            androidx.compose.material3.HorizontalDivider()
            Text(
                stringResource(R.string.text_size) + " · ${Browser.zoom} %",
                color = Muted, fontSize = 13.sp, modifier = Modifier.padding(horizontal = 16.dp, vertical = 6.dp),
            )
            Row(Modifier.padding(horizontal = 8.dp), horizontalArrangement = Arrangement.spacedBy(4.dp)) {
                listOf(75, 100, 125, 150).forEach { value ->
                    TextButton(onClick = { Browser.setTextZoom(value) }) {
                        Text("$value", color = if (Browser.zoom == value) accent else Ink, fontWeight = if (Browser.zoom == value) FontWeight.Bold else FontWeight.Normal)
                    }
                }
            }
            androidx.compose.material3.HorizontalDivider()
            Item(stringResource(R.string.share), Icons.Rounded.Share, !Browser.home) {
                val send = android.content.Intent(android.content.Intent.ACTION_SEND).apply {
                    type = "text/plain"
                    putExtra(android.content.Intent.EXTRA_TEXT, Browser.url)
                }
                context.startActivity(android.content.Intent.createChooser(send, null))
            }
            Item(stringResource(R.string.copy_link), Icons.Rounded.ContentCopy, !Browser.home) {
                val clipboard = context.getSystemService(Context.CLIPBOARD_SERVICE) as android.content.ClipboardManager
                clipboard.setPrimaryClip(android.content.ClipData.newPlainText("link", Browser.url))
                android.widget.Toast.makeText(context, copiedText, android.widget.Toast.LENGTH_SHORT).show()
            }
        }
    }

    @Composable
    fun DownloadButton(size: Int) = Box(
        Modifier.padding(vertical = 6.dp).size(size.dp).clip(CircleShape)
            .background(
                if (canDownload) Brush.linearGradient(listOf(accent, Color(0xFFFF2D60)))
                else Brush.linearGradient(listOf(Surface2, Surface2)),
            )
            // Toucher : ajouté à la file (on continue à naviguer) ; appui long : choisir la qualité.
            .pointerInput(canDownload) {
                if (canDownload) {
                    detectTapGestures(
                        onTap = { queue(Browser.url) },
                        onLongPress = { sendToDownload(Browser.url) },
                    )
                }
            },
        contentAlignment = Alignment.Center,
    ) { Icon(Icons.Rounded.Download, null, tint = if (canDownload) Ink else Muted) }

    Column(
        Modifier
            .fillMaxSize()
            .background(Bg)
            .windowInsetsPadding(WindowInsets.displayCutout.only(WindowInsetsSides.Horizontal)),
    ) {
        // Barre d'adresse (sur tablette : tous les boutons sont ici, comme Chrome)
        Row(
            Modifier
                .fillMaxWidth()
                .background(Surface1)
                .statusBarsPadding()
                .padding(horizontal = if (wide) 8.dp else 4.dp, vertical = 6.dp),
            verticalAlignment = Alignment.CenterVertically,
        ) {
            if (wide) {
                BackButton()
                ForwardButton()
                ReloadButton()
            }
            IconButton(onClick = { Browser.home = true; panel = null }) { Icon(Icons.Rounded.Home, null, tint = accent) }
            androidx.compose.foundation.text.BasicTextField(
                value = if (editing) address else (if (Browser.home) "" else Browser.url),
                onValueChange = { address = it; editing = true },
                singleLine = true,
                textStyle = androidx.compose.ui.text.TextStyle(color = Ink, fontSize = 15.sp),
                cursorBrush = androidx.compose.ui.graphics.SolidColor(accent),
                keyboardOptions = KeyboardOptions(keyboardType = KeyboardType.Uri, imeAction = ImeAction.Go),
                keyboardActions = KeyboardActions(onGo = {
                    Browser.load(address)
                    editing = false
                    focus.clearFocus()
                }),
                decorationBox = { inner ->
                    Box(
                        Modifier.fillMaxWidth().clip(RoundedCornerShape(14.dp)).background(Surface2)
                            .padding(horizontal = 14.dp, vertical = 11.dp),
                    ) {
                        if ((editing && address.isEmpty()) || (!editing && (Browser.home || Browser.url.isEmpty()))) {
                            Text(stringResource(R.string.address_hint), color = Muted, fontSize = 15.sp, maxLines = 1)
                        }
                        inner()
                    }
                },
                modifier = Modifier.weight(1f),
            )
            if (editing) {
                IconButton(onClick = { editing = false; address = ""; focus.clearFocus() }) { Icon(Icons.Rounded.Close, null, tint = Muted) }
            } else if (!Browser.home) {
                IconButton(onClick = { Prefs.toggleBookmark(Browser.url, Browser.title) }) {
                    Icon(if (Prefs.isBookmarked(Browser.url)) Icons.Rounded.Bookmark else Icons.Rounded.BookmarkBorder, null, tint = accent)
                }
            }
            if (wide) {
                TabsButton()
                MoreButton()
                Spacer(Modifier.width(4.dp))
                DownloadButton(40)
            }
        }
        if (Browser.progress < 100 && !Browser.home) {
            LinearProgressIndicator(progress = { Browser.progress / 100f }, modifier = Modifier.fillMaxWidth().height(2.dp))
        }

        Box(Modifier.weight(1f).fillMaxWidth().clipToBounds()) {
            AndroidView(
                factory = { ctx -> Browser.create(ctx) },
                onRelease = { web -> Browser.release(web) },
                modifier = Modifier.fillMaxSize(),
            )
            if (Browser.home) {
                BrowserHome(onOpen = { Browser.load(it); panel = null })
            }
            panel?.let { kind ->
                if (kind == "tabs") {
                    TabsPanel(onClose = { panel = null })
                } else {
                    LinkPanel(kind, onOpen = { Browser.load(it); panel = null }, onClose = { panel = null })
                }
            }
            if (finding && !Browser.home && panel == null) {
                Row(
                    Modifier.align(Alignment.TopCenter).fillMaxWidth().background(Surface1).padding(horizontal = 8.dp, vertical = 4.dp),
                    verticalAlignment = Alignment.CenterVertically,
                ) {
                    androidx.compose.material3.OutlinedTextField(
                        value = findText,
                        onValueChange = { findText = it; Browser.find(it) },
                        singleLine = true,
                        placeholder = { Text(stringResource(R.string.find_in_page)) },
                        modifier = Modifier.weight(1f),
                    )
                    Text(
                        if (Browser.findMatches > 0) "${Browser.findActive}/${Browser.findMatches}" else "0",
                        color = Muted, fontSize = 13.sp, modifier = Modifier.padding(horizontal = 6.dp),
                    )
                    IconButton(onClick = { Browser.findNext(false) }) { Icon(Icons.Rounded.KeyboardArrowUp, null, tint = Ink) }
                    IconButton(onClick = { Browser.findNext(true) }) { Icon(Icons.Rounded.KeyboardArrowDown, null, tint = Ink) }
                    IconButton(onClick = { finding = false; findText = ""; Browser.clearFind() }) { Icon(Icons.Rounded.Close, null, tint = Muted) }
                }
            }
            // « Voulez-vous télécharger ce contenu ? »
            val prompt = Browser.prompt
            if (prompt != null && !Browser.home && panel == null && !reels) {
                Row(
                    Modifier.align(Alignment.BottomCenter).padding(12.dp).widthIn(max = 560.dp).fillMaxWidth()
                        .clip(RoundedCornerShape(18.dp)).background(Surface2).padding(start = 14.dp, end = 6.dp, top = 6.dp, bottom = 6.dp),
                    verticalAlignment = Alignment.CenterVertically,
                ) {
                    Icon(Icons.Rounded.Download, null, tint = accent)
                    Spacer(Modifier.width(10.dp))
                    Text(stringResource(R.string.browser_prompt), color = Ink, fontSize = 14.sp, modifier = Modifier.weight(1f))
                    TextButton(onClick = { Browser.dismiss() }) { Text(stringResource(R.string.no), color = Muted) }
                    Button(onClick = { queue(prompt) }) { Text(stringResource(R.string.yes)) }
                }
            }
        }

        // Reels : la barre est sous la page et jamais dessus (compte, légende et boutons du site restent visibles).
        if (reels) ReelBar()

        // Barre d'outils du bas (téléphone seulement)
        if (!wide) {
            Row(
                Modifier.fillMaxWidth().background(Surface1).padding(horizontal = 4.dp),
                horizontalArrangement = Arrangement.SpaceEvenly,
                verticalAlignment = Alignment.CenterVertically,
            ) {
                BackButton()
                ForwardButton()
                DownloadButton(44)
                TabsButton()
                MoreButton()
            }
        }
    }
}

@Composable
private fun BrowserHome(onOpen: (String) -> Unit) {
    val wide = Layout.wide
    Box(Modifier.fillMaxSize().background(Bg).blockTouches(), contentAlignment = Alignment.TopCenter) {
        LazyVerticalGrid(
            GridCells.Adaptive(if (wide) 104.dp else 78.dp),
            Modifier.fillMaxHeight().widthIn(max = 960.dp).fillMaxWidth(),
            contentPadding = PaddingValues(horizontal = 16.dp, vertical = 20.dp),
            horizontalArrangement = Arrangement.spacedBy(12.dp),
            verticalArrangement = Arrangement.spacedBy(14.dp),
        ) {
            item(span = { GridItemSpan(maxLineSpan) }) {
                Text(stringResource(R.string.favorite_sites), color = Ink, fontSize = 18.sp, fontWeight = FontWeight.Bold)
            }
            items(sites, key = { it.name }) { site ->
                Column(
                    Modifier.clip(RoundedCornerShape(16.dp)).clickable { onOpen(site.url) }.padding(vertical = 6.dp),
                    horizontalAlignment = Alignment.CenterHorizontally,
                ) {
                    Box(
                        Modifier.size(if (wide) 64.dp else 56.dp).clip(RoundedCornerShape(16.dp)).background(Brush.linearGradient(site.colors)),
                        contentAlignment = Alignment.Center,
                    ) {
                        Text(site.name.take(1), color = Color.White, fontSize = if (wide) 26.sp else 22.sp, fontWeight = FontWeight.Black)
                        // Icône du site (comme dans un navigateur) par-dessus la tuile de couleur.
                        coil.compose.AsyncImage(
                            model = siteIcon(site.url),
                            contentDescription = site.name,
                            modifier = Modifier.size(if (wide) 40.dp else 34.dp).clip(RoundedCornerShape(9.dp)),
                        )
                    }
                    Spacer(Modifier.height(6.dp))
                    Text(site.name, color = Ink, fontSize = 12.sp, maxLines = 1, overflow = TextOverflow.Ellipsis)
                }
            }
            val bookmarks = Prefs.bookmarks.value
            val recent = Prefs.history.value.take(if (wide) 10 else 8)
            if (wide && bookmarks.isNotEmpty() && recent.isNotEmpty()) {
                // Tablette : favoris et pages récentes côte à côte.
                item(span = { GridItemSpan(maxLineSpan) }) {
                    Row(Modifier.padding(top = 8.dp), horizontalArrangement = Arrangement.spacedBy(16.dp)) {
                        Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(8.dp)) {
                            Text(stringResource(R.string.bookmarks), color = Ink, fontSize = 18.sp, fontWeight = FontWeight.Bold)
                            bookmarks.take(10).forEach { link -> LinkRow(link, onOpen) { Prefs.removeBookmark(link.url) } }
                        }
                        Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(8.dp)) {
                            Text(stringResource(R.string.recent_pages), color = Ink, fontSize = 18.sp, fontWeight = FontWeight.Bold)
                            recent.forEach { link -> LinkRow(link, onOpen, null) }
                        }
                    }
                }
            } else {
                if (bookmarks.isNotEmpty()) {
                    item(span = { GridItemSpan(maxLineSpan) }) {
                        Text(stringResource(R.string.bookmarks), color = Ink, fontSize = 18.sp, fontWeight = FontWeight.Bold, modifier = Modifier.padding(top = 8.dp))
                    }
                    items(bookmarks, key = { "b-" + it.url }, span = { GridItemSpan(maxLineSpan) }) { link -> LinkRow(link, onOpen) { Prefs.removeBookmark(link.url) } }
                }
                if (recent.isNotEmpty()) {
                    item(span = { GridItemSpan(maxLineSpan) }) {
                        Text(stringResource(R.string.recent_pages), color = Ink, fontSize = 18.sp, fontWeight = FontWeight.Bold, modifier = Modifier.padding(top = 8.dp))
                    }
                    items(recent, key = { "h-" + it.url }, span = { GridItemSpan(maxLineSpan) }) { link -> LinkRow(link, onOpen, null) }
                }
            }
        }
    }
}

@Composable
private fun LinkRow(link: WebLink, onOpen: (String) -> Unit, onRemove: (() -> Unit)?) {
    Row(
        Modifier.fillMaxWidth().clip(RoundedCornerShape(12.dp)).clickable { onOpen(link.url) }.background(Surface1).padding(12.dp),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        val host = runCatching { android.net.Uri.parse(link.url).host }.getOrNull().orEmpty()
        Box(
            Modifier.size(32.dp).clip(RoundedCornerShape(9.dp)).background(Brush.linearGradient(siteColors(host))),
            contentAlignment = Alignment.Center,
        ) { Text(siteLetter(host), color = Color.White, fontSize = 15.sp, fontWeight = FontWeight.Bold) }
        Spacer(Modifier.width(12.dp))
        Column(Modifier.weight(1f)) {
            Text(link.title, color = Ink, fontSize = 14.sp, maxLines = 1, overflow = TextOverflow.Ellipsis)
            Text(link.url, color = Muted, fontSize = 12.sp, maxLines = 1, overflow = TextOverflow.Ellipsis)
        }
        if (onRemove != null) IconButton(onClick = onRemove) { Icon(Icons.Rounded.Close, null, tint = Muted) }
    }
}

@Composable
private fun LinkPanel(kind: String, onOpen: (String) -> Unit, onClose: () -> Unit) {
    var showing by remember { mutableStateOf(kind) }
    Column(Modifier.fillMaxSize().background(Bg).blockTouches()) {
        Row(Modifier.fillMaxWidth().padding(8.dp), verticalAlignment = Alignment.CenterVertically) {
            Chip(stringResource(R.string.history), showing == "history") { showing = "history" }
            Spacer(Modifier.width(8.dp))
            Chip(stringResource(R.string.bookmarks), showing == "bookmarks") { showing = "bookmarks" }
            Spacer(Modifier.weight(1f))
            if (showing == "history") TextButton(onClick = { Prefs.clearHistory() }) { Text(stringResource(R.string.clear)) }
            IconButton(onClick = onClose) { Icon(Icons.Rounded.Close, null, tint = Muted) }
        }
        var query by remember { mutableStateOf("") }
        androidx.compose.material3.OutlinedTextField(
            value = query,
            onValueChange = { query = it },
            singleLine = true,
            leadingIcon = { Icon(Icons.Rounded.Search, null, tint = Muted) },
            placeholder = { Text(stringResource(R.string.search_bookmarks_history)) },
            modifier = Modifier.fillMaxWidth().padding(horizontal = 12.dp),
        )
        val all = if (showing == "history") Prefs.history.value else Prefs.bookmarks.value
        val links = if (query.isBlank()) all else all.filter {
            it.title.contains(query, ignoreCase = true) || it.url.contains(query, ignoreCase = true)
        }
        if (links.isEmpty()) EmptyState(stringResource(R.string.nothing_here))
        androidx.compose.foundation.lazy.LazyColumn(
            contentPadding = PaddingValues(12.dp), verticalArrangement = Arrangement.spacedBy(8.dp),
        ) {
            items(links.size, key = { showing + links[it].url }) { i ->
                val link = links[i]
                LinkRow(link, onOpen, if (showing == "bookmarks") ({ Prefs.removeBookmark(link.url) }) else null)
            }
        }
    }
}

/** Vue des onglets : grille d'aperçus, comme Chrome ou Safari. */
@Composable
private fun TabsPanel(onClose: () -> Unit) {
    Column(Modifier.fillMaxSize().background(Bg).blockTouches()) {
        Row(Modifier.fillMaxWidth().padding(horizontal = 12.dp, vertical = 8.dp), verticalAlignment = Alignment.CenterVertically) {
            Text(stringResource(R.string.tabs_count, Browser.tabs.size), color = Ink, fontSize = 17.sp, fontWeight = FontWeight.Bold, modifier = Modifier.weight(1f))
            TextButton(onClick = { Browser.closeAllTabs(); onClose() }) { Text(stringResource(R.string.close_all_tabs), color = Color(0xFFFF596C)) }
            IconButton(onClick = { Browser.newTab(); onClose() }) { Icon(Icons.Rounded.Add, null, tint = accent) }
            IconButton(onClick = onClose) { Icon(Icons.Rounded.Close, null, tint = Muted) }
        }
        LazyVerticalGrid(
            GridCells.Adaptive(150.dp),
            contentPadding = PaddingValues(12.dp),
            horizontalArrangement = Arrangement.spacedBy(12.dp),
            verticalArrangement = Arrangement.spacedBy(14.dp),
        ) {
            items(Browser.tabs.size, key = { Browser.tabs[it].id }) { index ->
                val tab = Browser.tabs[index]
                val selected = index == Browser.current
                val host = runCatching { android.net.Uri.parse(tab.url).host }.getOrNull().orEmpty()
                Column(Modifier.clickable { Browser.selectTab(index); onClose() }) {
                    Box(
                        Modifier.fillMaxWidth().height(210.dp).clip(RoundedCornerShape(16.dp))
                            .background(Brush.linearGradient(siteColors(host))),
                    ) {
                        val thumb = tab.thumb
                        if (thumb != null) {
                            androidx.compose.foundation.Image(
                                thumb, null,
                                contentScale = androidx.compose.ui.layout.ContentScale.Crop,
                                alignment = Alignment.TopCenter,
                                modifier = Modifier.fillMaxSize(),
                            )
                        } else {
                            Text(
                                siteLetter(host), color = Color.White, fontSize = 40.sp, fontWeight = FontWeight.Black,
                                modifier = Modifier.align(Alignment.Center),
                            )
                        }
                        if (selected) {
                            Box(Modifier.matchParentSize().border(3.dp, accent, RoundedCornerShape(16.dp)))
                        }
                        Box(
                            Modifier.align(Alignment.TopEnd).padding(6.dp).size(28.dp).clip(CircleShape)
                                .background(Color.Black.copy(alpha = 0.6f)).clickable { Browser.closeTab(index) },
                            contentAlignment = Alignment.Center,
                        ) { Icon(Icons.Rounded.Close, null, tint = Color.White, modifier = Modifier.size(16.dp)) }
                    }
                    Spacer(Modifier.height(6.dp))
                    Text(
                        tab.title.ifBlank { host.ifBlank { stringResource(R.string.new_tab) } },
                        color = Ink, fontSize = 13.sp, fontWeight = FontWeight.SemiBold, maxLines = 1, overflow = TextOverflow.Ellipsis,
                    )
                    if (host.isNotBlank()) Text(host, color = Muted, fontSize = 11.sp, maxLines = 1, overflow = TextOverflow.Ellipsis)
                }
            }
        }
    }
}

private fun siteLetter(host: String): String {
    var clean = host
    listOf("www.", "m.", "mobile.").forEach { if (clean.startsWith(it)) clean = clean.removePrefix(it) }
    return clean.firstOrNull()?.uppercase() ?: "+"
}

private fun siteColors(host: String): List<Color> {
    val palette = listOf(
        listOf(Color(0xFFFF453A), Color(0xFFFF9F0A)), listOf(Color(0xFF0A84FF), Color(0xFF64D2FF)),
        listOf(Color(0xFFBF5AF2), Color(0xFFFF375F)), listOf(Color(0xFF30D158), Color(0xFF66D4CF)),
        listOf(Color(0xFF5E5CE6), Color(0xFF0A84FF)), listOf(Color(0xFFFF9F0A), Color(0xFFFFD60A)),
    )
    if (host.isBlank()) return listOf(Surface2, Surface1)
    return palette[(host.hashCode() and 0x7fffffff) % palette.size]
}


/** Barre des reels : enchaîner, sans pub, précédent, suivant (le bouton magique). */
@Composable
private fun ReelBar() {
    val context = LocalContext.current
    fun say(text: Int) = android.widget.Toast.makeText(context, context.getString(text), android.widget.Toast.LENGTH_SHORT).show()
    Box(Modifier.fillMaxWidth().background(Surface1).padding(horizontal = 8.dp, vertical = 4.dp), contentAlignment = Alignment.Center) {
        Row(Modifier.widthIn(max = 520.dp).fillMaxWidth(), horizontalArrangement = Arrangement.spacedBy(4.dp)) {
            ReelItem(Icons.Rounded.AllInclusive, stringResource(R.string.reel_auto_short), Modifier.weight(1f), on = Browser.reelAuto) {
                Browser.changeReelAuto(!Browser.reelAuto)
                say(if (Browser.reelAuto) R.string.reel_auto_on else R.string.reel_auto_off)
            }
            ReelItem(Icons.Rounded.Block, stringResource(R.string.reel_ads_short), Modifier.weight(1f), on = Browser.reelSkipAds) {
                Browser.changeReelSkipAds(!Browser.reelSkipAds)
                say(if (Browser.reelSkipAds) R.string.reel_ads_on else R.string.reel_ads_off)
            }
            ReelItem(Icons.Rounded.KeyboardArrowUp, stringResource(R.string.reel_prev_short), Modifier.weight(1f)) { Browser.reelStep(-1) }
            ReelItem(Icons.Rounded.AutoAwesome, stringResource(R.string.g_next), Modifier.weight(1f), magic = true) { Browser.reelStep(1) }
        }
    }
}

@Composable
private fun ReelItem(
    icon: androidx.compose.ui.graphics.vector.ImageVector,
    title: String,
    modifier: Modifier = Modifier,
    on: Boolean = false,
    magic: Boolean = false,
    action: () -> Unit,
) {
    val tint = if (magic) Color.White else if (on) accent else Ink
    val fill = when {
        magic -> Brush.linearGradient(listOf(accent, Color(0xFF8B5CF6)))
        on -> Brush.linearGradient(listOf(accent.copy(alpha = 0.18f), accent.copy(alpha = 0.18f)))
        else -> Brush.linearGradient(listOf(Color.Transparent, Color.Transparent))
    }
    Column(
        modifier.height(46.dp).clip(RoundedCornerShape(13.dp)).background(fill).clickable(onClick = action),
        verticalArrangement = Arrangement.Center,
        horizontalAlignment = Alignment.CenterHorizontally,
    ) {
        Icon(icon, null, tint = tint, modifier = Modifier.size(20.dp))
        Text(title, color = tint, fontSize = 11.sp, fontWeight = FontWeight.SemiBold, maxLines = 1)
    }
}
