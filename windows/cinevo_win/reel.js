(function(dir, auto){
  var R = window.__cinevoReels;
  if (!R) {
    R = window.__cinevoReels = { auto: false, timer: null, last: 0, lastAuto: 0 };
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
    R.tick = function () {
      if (!R.auto || Date.now() - R.lastAuto < 2500) return;
      var cur = R.current(R.videos());
      if (cur && cur.duration > 1 && !cur.paused && cur.currentTime > cur.duration - 0.6) {
        R.lastAuto = Date.now();
        R.step(1);
      }
    };
  }
  if (auto !== null) {
    R.auto = auto;
    if (auto && !R.timer) R.timer = setInterval(R.tick, 400);
    if (!auto && R.timer) { clearInterval(R.timer); R.timer = null; }
    return 'auto:' + auto;
  }
  return R.step(dir);
})(__DIR__, __AUTO__)
