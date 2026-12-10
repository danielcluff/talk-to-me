
// Appended to integrations/browser/lib/text.js at build time (see
// ios/bundle-preprocess.sh). Safari runs it on the shared page; the app runs
// it in a WKWebView for links shared without the page.
var TalkToMePage = {
  // Mobile sites collapse sections (Wikipedia, docs). Sharing an article
  // means all of it, so open them while reading and put them back after.
  expandCollapsed: function () {
    var undo = [];
    var content = "main, article, [role='main'], #content, #bodyContent";
    function show(el) {
      if (!el.closest(content)) return;
      undo.push(function (hidden, style) {
        return function () {
          if (hidden !== null) el.setAttribute("hidden", hidden);
          if (style === null) el.removeAttribute("style"); else el.setAttribute("style", style);
        };
      }(el.getAttribute("hidden"), el.getAttribute("style")));
      el.removeAttribute("hidden");
      if (getComputedStyle(el).display === "none") el.style.display = "block";
    }
    document.querySelectorAll("details:not([open])").forEach(function (d) {
      if (!d.closest(content)) return;
      d.open = true;
      undo.push(function () { d.open = false; });
    });
    document.querySelectorAll("[hidden='until-found']").forEach(show);
    document.querySelectorAll("[aria-expanded='false'][aria-controls]").forEach(function (h) {
      h.getAttribute("aria-controls").split(/\s+/).forEach(function (id) {
        var el = id && document.getElementById(id);
        if (el) show(el);
      });
    });
    return function () { for (var i = undo.length - 1; i >= 0; i--) undo[i](); };
  },

  read: function () {
    var T = KokoroText;
    var sel = "";
    try { sel = String(window.getSelection() || "").trim(); } catch (e) {}
    var article = "";
    var restore = function () {};
    try {
      if (!sel) restore = TalkToMePage.expandCollapsed();
      var found = T.documentRoot();
      article = found && found.el ? T.outline(found.el) : "";
      if (!article && found && found.el) article = (found.el.innerText || "").trim();
    } catch (e) {
    } finally {
      try { restore(); } catch (e) {}
    }
    return { title: document.title || "", url: location.href, selection: sel, article: article };
  }
};

var ExtensionPreprocessingJS = {
  run: function (args) { args.completionFunction(TalkToMePage.read()); },
  finalize: function () {}
};
