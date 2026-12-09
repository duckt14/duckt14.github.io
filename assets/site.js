(function () {
  var nav = document.querySelector(".site-nav");
  if (!nav) return;

  // ---- Large screens: the left column scrolls on its own. ----
  // Its scroll position is kept when moving from one page to another
  // of the same list, so the clicked title stays where it was.
  var first = nav.querySelector(".nav-list a");
  var key = "nav-scroll:" + (first ? first.href : location.pathname);
  try {
    var saved = sessionStorage.getItem(key);
    if (saved !== null) {
      nav.scrollTop = parseInt(saved, 10) || 0;
    } else {
      var active = nav.querySelector("a.active");
      if (active) active.scrollIntoView({ block: "nearest" });
    }
  } catch (e) { /* storage unavailable: nothing to restore */ }

  window.addEventListener("pagehide", function () {
    try { sessionStorage.setItem(key, String(nav.scrollTop)); } catch (e) {}
  });

  // ---- Small screens: when the navigation scrolls out of view, a bar ----
  // with the site title and a "back to top" arrow appears at the top.
  var bar = document.querySelector(".mobile-bar");
  if (!bar || !("IntersectionObserver" in window)) return;

  var watcher = new IntersectionObserver(function (entries) {
    var hidden = !entries[0].isIntersecting;
    bar.classList.toggle("visible", hidden);
    bar.setAttribute("aria-hidden", hidden ? "false" : "true");
  });
  watcher.observe(nav);

  var up = bar.querySelector(".to-top");
  if (up) {
    up.addEventListener("click", function () {
      var reduce = window.matchMedia("(prefers-reduced-motion: reduce)").matches;
      window.scrollTo({ top: 0, behavior: reduce ? "auto" : "smooth" });
    });
  }
})();
