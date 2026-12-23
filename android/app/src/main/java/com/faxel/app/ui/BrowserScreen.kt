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

    fun reelStep(direction: Int) {
        view?.evaluateJavascript(REEL_SCRIPT.replace("__DIR__", direction.toString()).replace("__AUTO__", "null").replace("__ADS__", "null"), null)
    }

    fun changeReelAuto(on: Boolean) {
        reelAuto = on
        Prefs.prefs.edit().putBoolean("reelAuto", on).apply()
        view?.evaluateJavascript(REEL_SCRIPT.replace("__DIR__", "0").replace("__AUTO__", if (on) "true" else "false").replace("__ADS__", "null"), null)
    }

    /** Pubs et vidéos de vente ignorées automatiquement dans les reels. */
    var reelSkipAds by mutableStateOf(false)
        private set

    fun changeReelSkipAds(on: Boolean) {
        reelSkipAds = on
        Prefs.prefs.edit().putBoolean("reelSkipAds", on).apply()
        view?.evaluateJavascript(REEL_SCRIPT.replace("__DIR__", "0").replace("__AUTO__", "null").replace("__ADS__", if (on) "true" else "false"), null)
    }

    /** Page chargée : le mode automatique et le filtre des pubs sont remis en place. */
    private fun restoreReelAuto(web: WebView, address: String) {
        if (!reelAuto && runCatching { Prefs.prefs.getBoolean("reelAuto", false) }.getOrDefault(false)) reelAuto = true
        if (!reelSkipAds && runCatching { Prefs.prefs.getBoolean("reelSkipAds", false) }.getOrDefault(false)) reelSkipAds = true
        if (!isReelSite(address) || (!reelAuto && !reelSkipAds)) return
        web.evaluateJavascript(REEL_SCRIPT.replace("__DIR__", "0").replace("__AUTO__", if (reelAuto) "true" else "null")
            .replace("__ADS__", if (reelSkipAds) "true" else "null"), null)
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

    fun newTab(link: String? = null) {
        storeCurrent(true)
        tabs.add(WebTab(System.nanoTime()))
        current = tabs.lastIndex
        clearHistoryOnLoad = true
        if (link.isNullOrBlank()) { home = true; url = ""; title = "" } else load(link)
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
                restoreReelAuto(view, url)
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

            override fun doUpdateVisitedHistory(view: WebView, url: String, isReload: Boolean) = update(view)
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

    LaunchedEffect(visible) { Browser.setVisible(visible) }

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
            // Bouton magique : reel précédent, reel suivant, enchaînement automatique.
            if (!Browser.home && panel == null && !finding && Browser.isReelSite(Browser.url)) {
                ReelButtons(Modifier.align(Alignment.CenterEnd).padding(end = 8.dp))
            }
            // « Voulez-vous télécharger ce contenu ? »
            val prompt = Browser.prompt
            if (prompt != null && !Browser.home && panel == null) {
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


/** Bouton magique des reels, sur le bord droit de la page. */
@Composable
private fun ReelButtons(modifier: Modifier) {
    Column(modifier, verticalArrangement = Arrangement.spacedBy(10.dp), horizontalAlignment = Alignment.CenterHorizontally) {
        Box(
            Modifier.size(38.dp).clip(CircleShape).background(Color.Black.copy(alpha = 0.45f)).clickable { Browser.reelStep(-1) },
            contentAlignment = Alignment.Center,
        ) { Icon(Icons.Rounded.KeyboardArrowUp, stringResource(R.string.reel_previous), tint = Color.White) }
        Box(
            Modifier.size(54.dp).clip(CircleShape)
                .background(Brush.linearGradient(listOf(accent, Color(0xFF8B5CF6))))
                .clickable { Browser.reelStep(1) },
            contentAlignment = Alignment.Center,
        ) { Icon(Icons.Rounded.AutoAwesome, stringResource(R.string.reel_next), tint = Color.White, modifier = Modifier.size(26.dp)) }
        Box(
            Modifier.size(38.dp).clip(CircleShape)
                .background(if (Browser.reelAuto) accent else Color.Black.copy(alpha = 0.45f))
                .clickable { Browser.changeReelAuto(!Browser.reelAuto) },
            contentAlignment = Alignment.Center,
        ) { Icon(Icons.Rounded.AllInclusive, stringResource(R.string.reel_auto), tint = Color.White, modifier = Modifier.size(20.dp)) }
        Box(
            Modifier.size(38.dp).clip(CircleShape)
                .background(if (Browser.reelSkipAds) accent else Color.Black.copy(alpha = 0.45f))
                .clickable { Browser.changeReelSkipAds(!Browser.reelSkipAds) },
            contentAlignment = Alignment.Center,
        ) { Icon(Icons.Rounded.Block, stringResource(R.string.reel_skip_ads), tint = Color.White, modifier = Modifier.size(20.dp)) }
    }
}
