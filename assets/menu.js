/* Touch support for the drop-down menu.
   With a mouse the menu opens on hover and with the keyboard on focus (pure CSS).
   On touch screens, and on narrow screens (the "Menu" button layout), there is no
   hover, so every item that has a sub-menu gets a small arrow button beside it:
   tapping the arrow opens or closes that sub-menu, tapping the words follows the
   link as normal. */
(function () {
  var menu = document.querySelector('.dh-menu');
  if (!menu) { return; }
  document.documentElement.classList.add('dh-js');   /* the sub-menu CSS only applies once this script is running */
  var touchLayout = window.matchMedia('(hover: none), (max-width: 760px)');
  var narrow = window.matchMedia('(max-width: 760px)');

  function setOpen(li, on) {
    li.classList.toggle('open', on);
    var b = li.querySelector(':scope > .dh-sub-toggle');
    if (b) { b.setAttribute('aria-expanded', on ? 'true' : 'false'); }
    if (!on) {                                   /* closing also closes everything inside */
      var inner = li.querySelectorAll('li.open');
      for (var i = 0; i < inner.length; i++) { setOpen(inner[i], false); }
    }
  }
  function closeAll(keep) {
    var open = menu.querySelectorAll('li.open');
    for (var i = 0; i < open.length; i++) {
      if (!keep || !open[i].contains(keep)) { setOpen(open[i], false); }
    }
  }
  function toggle(li) {
    if (!li.classList.contains('open') && !narrow.matches) {
      /* wide screens: only one branch open at a time */
      var sibs = li.parentNode.children;
      for (var i = 0; i < sibs.length; i++) { if (sibs[i] !== li) { setOpen(sibs[i], false); } }
    }
    setOpen(li, !li.classList.contains('open'));
  }

  var items = menu.querySelectorAll('li.has-children');
  for (var i = 0; i < items.length; i++) {
    (function (li) {
      var head = li.querySelector(':scope > a, :scope > .menu-label');
      var name = head ? head.textContent.trim() : 'menu';
      var btn = document.createElement('button');
      btn.type = 'button';
      btn.className = 'dh-sub-toggle';
      btn.setAttribute('aria-expanded', 'false');
      btn.setAttribute('aria-label', 'Show ' + name + ' sub-menu');
      btn.addEventListener('click', function (e) {
        e.preventDefault();
        e.stopPropagation();
        toggle(li);
      });
      if (head) { head.parentNode.insertBefore(btn, head.nextSibling); } else { li.insertBefore(btn, li.firstChild); }
      /* an item with no link of its own (just a label) opens when its words are tapped */
      if (head && head.tagName !== 'A') {
        head.addEventListener('click', function () { if (touchLayout.matches) { toggle(li); } });
      }
    })(items[i]);
  }

  /* on wide touch screens a tap anywhere else closes the open drop-downs */
  document.addEventListener('pointerdown', function (e) {
    if (!narrow.matches && !menu.contains(e.target)) { closeAll(); }
  }, true);
  document.addEventListener('keydown', function (e) {
    if (e.key === 'Escape') { closeAll(); }
  }, true);
})();
