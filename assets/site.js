// Small screens: when the navigation scrolls out of view, a bar with the
// site title and a "back to top" arrow appears at the top of the screen.
(function () {
  var bar = document.querySelector(".mobile-bar");
  var nav = document.querySelector(".site-nav");
  if (!bar || !nav || !("IntersectionObserver" in window)) return;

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
